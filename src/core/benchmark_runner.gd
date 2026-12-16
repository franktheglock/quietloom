class_name BenchmarkRunner
extends Node
## Built-in performance benchmark engine for QUIETLOOM.
## Runs four standardized in-world stages against the live game scene without mutating
## the player's campaign save or damaging the player's vessel:
##   1. space_flight   - Star system flight, parallax backdrop, station & vessels
##   2. combat_fx      - Multi-vessel skirmish, explosions, lightning, sparks & dynamic lights
##   3. interior_gi    - Ship interior cutaway close-up & 2D radiance-cascade GI
##   4. planet_surface - Streamed planet surface terrain, flora, weather & terrain GI
##
## Reports per-stage and overall FPS, 1% low, avg/p50/p95/p99/max ms, CPU process/physics,
## draw calls, render objects, and peak memory. Saves timestamped JSON reports to
## user://benchmarks/ and loads the latest prior run for delta comparison.

signal stage_started(index: int, total: int, stage: Dictionary)
signal stage_progress(index: int, total: int, phase: String, progress: float, live_fps: float, live_ms: float)
signal stage_finished(index: int, result: Dictionary)
signal benchmark_finished(report: Dictionary)
signal benchmark_cancelled()

const REPORT_DIR := "user://benchmarks"
const REPORT_DIR_TEST := "user://benchmarks_test"
const SPARKLINE_BINS := 96

const PRESETS: Dictionary = {
	"quick": {"label": "Quick (~10 s)", "settle_s": 0.5, "duration_s": 2.0},
	"standard": {"label": "Standard (~19 s)", "settle_s": 0.75, "duration_s": 4.0},
	"extended": {"label": "Extended (~36 s)", "settle_s": 1.0, "duration_s": 8.0},
}

const STAGES: Array[Dictionary] = [
	{
		"id": "space_flight",
		"name": "Space Flight & Star System",
		"desc": "Open system pan across starfield, parallax nebulae, station and ships.",
	},
	{
		"id": "combat_fx",
		"name": "Heavy Combat & FX Storm",
		"desc": "Multi-vessel skirmish with explosions, debris, arcs and dynamic FX lights.",
	},
	{
		"id": "interior_gi",
		"name": "Ship Interior & GI Lighting",
		"desc": "Close-up cut-away ship interior with rooms, doors, props and 2D GI.",
	},
	{
		"id": "planet_surface",
		"name": "Planet Surface & Terrain",
		"desc": "Streamed planetary surface chunks, flora, weather and terrain occluders.",
	},
]

var running: bool = false
var _cancelled: bool = false
var _preset_id: String = "standard"
var _settle_s: float = 0.75
var _duration_s: float = 4.0
var _fixed_settle_frames: int = 0   # > 0 only when explicitly requested by tests
var _fixed_measure_frames: int = 0  # > 0 only when explicitly requested by tests
var _uncap_fps: bool = true
var _disable_auto_perf: bool = true

# Saved runtime state restored on finish/cancel
var _saved_vsync: int = DisplayServer.VSYNC_ENABLED
var _saved_max_fps: int = 0
var _saved_auto_perf: bool = true
var _saved_perf_tier: int = 0
var _saved_cam_target: Node2D = null
var _saved_cam_zoom_ctx: float = 0.0
var _saved_cam_pos: Vector2 = Vector2.ZERO
var _saved_hud_visible: bool = true
var _saved_cutaway_vessels: Array[Vessel] = []

# Temporary benchmark objects (always cleaned up)
var _anchor: Node2D = null
var _temp_vessels: Array[Vessel] = []
var _fx_timer: float = 0.0
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_rng.seed = 0xB34C4001

## Starts the full benchmark sequence. Safe to call both windowed and headless.
func start(opts: Dictionary = {}) -> void:
	if running:
		return
	_preset_id = str(opts.get("preset", "standard"))
	var pcfg: Dictionary = PRESETS.get(_preset_id, PRESETS["standard"])
	_settle_s = maxf(0.05, float(opts.get("settle_s", pcfg["settle_s"])))
	_duration_s = maxf(0.25, float(opts.get("duration_s", pcfg["duration_s"])))
	_fixed_settle_frames = maxi(0, int(opts.get("settle", 0)))
	_fixed_measure_frames = maxi(0, int(opts.get("frames", 0)))
	_uncap_fps = bool(opts.get("uncap_fps", true))
	_disable_auto_perf = bool(opts.get("disable_auto_perf", true))
	running = true
	_cancelled = false
	_rng.seed = 0xB34C4001
	_run_all()

func cancel() -> void:
	if not running:
		return
	_cancelled = true

func _exit_tree() -> void:
	if running:
		_cancelled = true
		_cleanup_stage()
		_restore_state()
		running = false

# --- main async sequence --------------------------------------------------------------------

func _run_all() -> void:
	_snapshot_state()
	_apply_bench_overrides()

	var stage_results: Array[Dictionary] = []
	var total := STAGES.size()
	var t_start_unix := Time.get_unix_time_from_system()

	for i in total:
		if _cancelled or not is_inside_tree():
			break
		var stage: Dictionary = STAGES[i]
		stage_started.emit(i, total, stage)
		_setup_stage(str(stage["id"]))
		var res := await _measure_stage(i, total, stage)
		_cleanup_stage()
		if _cancelled or not is_inside_tree():
			break
		stage_results.append(res)
		stage_finished.emit(i, res)

	_restore_state()
	running = false

	if _cancelled:
		benchmark_cancelled.emit()
		return

	var report := _build_report(stage_results, t_start_unix)
	benchmark_finished.emit(report)

# --- state snapshot / restore ---------------------------------------------------------------

func _snapshot_state() -> void:
	if DisplayServer.get_name() != "headless":
		_saved_vsync = DisplayServer.window_get_vsync_mode()
	_saved_max_fps = Engine.max_fps
	_saved_auto_perf = bool(Settings.get_value("auto_perf"))
	_saved_perf_tier = Settings.get_perf_tier()

	var cam := Game.camera as CameraRig
	if cam != null and is_instance_valid(cam):
		_saved_cam_target = cam.get("_target") as Node2D
		_saved_cam_zoom_ctx = cam.zoom_context
		_saved_cam_pos = cam.global_position
	var hud := Game.hud
	if hud is CanvasItem and is_instance_valid(hud):
		_saved_hud_visible = (hud as CanvasItem).visible
		(hud as CanvasItem).visible = false

	var world_node := Game.world as Node2D
	if world_node != null and is_instance_valid(world_node):
		_anchor = Node2D.new()
		_anchor.name = "BenchmarkAnchor"
		world_node.add_child(_anchor)

func _apply_bench_overrides() -> void:
	if _uncap_fps and DisplayServer.get_name() != "headless":
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
		Engine.max_fps = 0
	if _disable_auto_perf:
		Settings.data["auto_perf"] = false
		Settings.set_perf_tier(0, "benchmark")

func _restore_state() -> void:
	_cleanup_stage()
	if _anchor != null and is_instance_valid(_anchor):
		_anchor.queue_free()
		_anchor = null
	var cam := Game.camera as CameraRig
	if cam != null and is_instance_valid(cam):
		cam.zoom_context = _saved_cam_zoom_ctx
		if _saved_cam_target != null and is_instance_valid(_saved_cam_target):
			cam.set_target(_saved_cam_target)
		else:
			var p := Game.player as Player
			if p != null and is_instance_valid(p) and p.vessel != null and is_instance_valid(p.vessel):
				cam.set_target(p.vessel)
			else:
				cam.global_position = _saved_cam_pos
	var hud := Game.hud
	if hud is CanvasItem and is_instance_valid(hud):
		(hud as CanvasItem).visible = _saved_hud_visible
	if _disable_auto_perf:
		Settings.data["auto_perf"] = _saved_auto_perf
		Settings.set_perf_tier(_saved_perf_tier, "benchmark_restore")
	if _uncap_fps and DisplayServer.get_name() != "headless":
		DisplayServer.window_set_vsync_mode(_saved_vsync)
		Engine.max_fps = _saved_max_fps

# --- stage setup / tick / cleanup -----------------------------------------------------------

func _stage_origin(stage_id: String) -> Vector2:
	var p := Game.player as Player
	var base_pos := Vector2.ZERO
	if p != null and is_instance_valid(p) and p.vessel != null and is_instance_valid(p.vessel):
		base_pos = p.vessel.global_position
	var sys := Game.system as StarSystem
	match stage_id:
		"space_flight":
			if sys != null and is_instance_valid(sys) and sys.main_station_pos != Vector2.ZERO:
				return sys.main_station_pos + Vector2(-420.0, 180.0)
			return base_pos
		"combat_fx":
			return base_pos + Vector2(2200.0, -1400.0)
		"interior_gi":
			return base_pos
		"planet_surface":
			var planet := _find_planet()
			if planet != null:
				return planet.global_position + Vector2(220.0, -160.0)
			return base_pos + Vector2(900.0, 900.0)
	return base_pos

func _find_planet() -> Planet:
	var sys := Game.system as StarSystem
	if sys == null or not is_instance_valid(sys):
		return null
	for e_v: Variant in sys.body_entries:
		if e_v is Dictionary:
			var n: Variant = (e_v as Dictionary).get("node", null)
			if n is Planet and is_instance_valid(n):
				return n as Planet
	return null

func _setup_stage(stage_id: String) -> void:
	_fx_timer = 0.0
	var origin := _stage_origin(stage_id)
	if _anchor != null and is_instance_valid(_anchor):
		_anchor.global_position = origin
	var cam := Game.camera as CameraRig
	if cam != null and is_instance_valid(cam) and _anchor != null:
		cam.set_target(_anchor, 180.0)
		cam.global_position = origin

	match stage_id:
		"space_flight":
			if cam != null:
				cam.zoom_context = 0.85
		"combat_fx":
			if cam != null:
				cam.zoom_context = 0.72
			_spawn_combat_stage(origin)
		"interior_gi":
			if cam != null:
				cam.zoom_context = 3.2
			_enable_interior_cutaway()
		"planet_surface":
			if cam != null:
				cam.zoom_context = 1.65
			var planet := _find_planet()
			if planet != null and planet.has_method("set_view_mode"):
				planet.call("set_view_mode", "surface")

func _spawn_combat_stage(origin: Vector2) -> void:
	var world_node := Game.world as Node2D
	if world_node == null or not is_instance_valid(world_node):
		return
	var makers: Array[Callable] = [
		Callable(ExampleDesigns, "gunship"),
		Callable(ExampleDesigns, "starter_ship"),
		Callable(ExampleDesigns, "starter_drone"),
		Callable(ExampleDesigns, "hauler"),
	]
	for k in 6:
		var ang := TAU * float(k) / 6.0
		var pos := origin + Vector2(cos(ang), sin(ang)) * 340.0
		var v := Vessel.new()
		v.name = "BenchVessel_%d" % k
		v.team = C.TEAM_PIRATE if (k % 2 == 0) else C.TEAM_MERIDIAN
		world_node.add_child(v)
		_temp_vessels.append(v)
		var design: ShipDesign = makers[k % makers.size()].call()
		v.setup(design)
		v.global_position = pos
		v.global_rotation = ang + PI

func _enable_interior_cutaway() -> void:
	_saved_cutaway_vessels.clear()
	var p := Game.player as Player
	if p != null and is_instance_valid(p) and p.vessel != null and is_instance_valid(p.vessel):
		var v: Vessel = p.vessel
		if v.has_method("set_interior_visible"):
			v.call("set_interior_visible", true)
			_saved_cutaway_vessels.append(v)

func _tick_stage(stage_id: String, elapsed_s: float, dt: float) -> void:
	if _anchor == null or not is_instance_valid(_anchor):
		return
	var origin := _stage_origin(stage_id)
	match stage_id:
		"space_flight":
			var ang := elapsed_s * 0.85
			_anchor.global_position = origin + Vector2(cos(ang) * 420.0, sin(ang) * 240.0)
		"combat_fx":
			var ang := elapsed_s * 1.05
			_anchor.global_position = origin + Vector2(cos(ang) * 140.0, sin(ang) * 90.0)
			_fx_timer -= dt
			if _fx_timer <= 0.0:
				_fx_timer = 0.09
				var p1 := origin + Vector2(_rng.randf_range(-380.0, 380.0), _rng.randf_range(-240.0, 240.0))
				var p2 := origin + Vector2(_rng.randf_range(-380.0, 380.0), _rng.randf_range(-240.0, 240.0))
				Ev.emit("fx_explosion", {"pos": p1, "size": _rng.randf_range(0.7, 1.45)})
				Ev.emit("fx_lightning", {"from": p1, "to": p2})
				Ev.emit("fx_muzzle", {"pos": p2, "dir": (p1 - p2).normalized(), "color": Color(1.0, 0.72, 0.3), "size": 1.1})
		"interior_gi":
			var p := Game.player as Player
			var base := p.vessel.global_position if (p != null and is_instance_valid(p) and p.vessel != null and is_instance_valid(p.vessel)) else origin
			var phase := elapsed_s * 1.15
			_anchor.global_position = base + Vector2(sin(phase) * 140.0, cos(phase) * 55.0)
		"planet_surface":
			var ang := elapsed_s * 0.75
			_anchor.global_position = origin + Vector2(cos(ang) * 520.0, sin(ang) * 360.0)

func _cleanup_stage() -> void:
	for v: Vessel in _temp_vessels:
		if v != null and is_instance_valid(v):
			v.queue_free()
	_temp_vessels.clear()
	for v2: Vessel in _saved_cutaway_vessels:
		if v2 != null and is_instance_valid(v2) and v2.has_method("set_interior_visible"):
			v2.call("set_interior_visible", false)
	_saved_cutaway_vessels.clear()

# --- measurement loop -----------------------------------------------------------------------

func _measure_stage(idx: int, total: int, stage: Dictionary) -> Dictionary:
	var stage_id := str(stage["id"])
	var stage_elapsed_s := 0.0
	var prev_us := Time.get_ticks_usec()
	var use_fixed_frames := _fixed_measure_frames > 0

	# Warm-up / settle phase (wall-clock seconds, or fixed frames for deterministic tests)
	var settle_elapsed := 0.0
	var settle_count := 0
	var settle_start_us := prev_us
	while true:
		if _cancelled or not is_inside_tree():
			return {}
		if use_fixed_frames:
			if settle_count >= maxi(1, _fixed_settle_frames):
				break
		else:
			if settle_elapsed >= _settle_s and settle_count >= 5:
				break
		await get_tree().process_frame
		var now_us := Time.get_ticks_usec()
		var dt_s := clampf(float(now_us - prev_us) / 1000000.0, 0.0005, 0.25)
		prev_us = now_us
		settle_count += 1
		settle_elapsed = float(now_us - settle_start_us) / 1000000.0
		stage_elapsed_s += dt_s
		_tick_stage(stage_id, stage_elapsed_s, dt_s)
		if (settle_count % 4) == 0:
			var ms := dt_s * 1000.0
			var sp := float(settle_count) / float(maxi(1, _fixed_settle_frames)) if use_fixed_frames else clampf(settle_elapsed / _settle_s, 0.0, 1.0)
			stage_progress.emit(idx, total, "settling", sp, 1000.0 / maxf(ms, 0.001), ms)

	# Measured phase (wall-clock seconds so camera & duration are FPS-independent)
	var samples := PackedFloat32Array()
	var sum_ms := 0.0
	var sum_proc := 0.0
	var sum_phys := 0.0
	var sum_draws := 0.0
	var sum_objs := 0.0
	var peak_mem_mb := 0.0
	var meas_elapsed := 0.0
	var frame_count := 0

	prev_us = Time.get_ticks_usec()
	var meas_start_us := prev_us
	while true:
		if _cancelled or not is_inside_tree():
			return {}
		if use_fixed_frames:
			if frame_count >= _fixed_measure_frames:
				break
		else:
			if meas_elapsed >= _duration_s and frame_count >= 10:
				break
		await get_tree().process_frame
		var now_us := Time.get_ticks_usec()
		var dt_us := maxi(1, now_us - prev_us)
		prev_us = now_us
		var dt_ms := float(dt_us) / 1000.0
		var dt_s := clampf(dt_ms / 1000.0, 0.0005, 0.25)
		samples.append(dt_ms)
		frame_count += 1
		sum_ms += dt_ms
		meas_elapsed = float(now_us - meas_start_us) / 1000000.0
		stage_elapsed_s += dt_s
		sum_proc += float(Performance.get_monitor(Performance.TIME_PROCESS)) * 1000.0
		sum_phys += float(Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS)) * 1000.0
		sum_draws += float(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))
		sum_objs += float(Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME))
		var mem_mb := float(Performance.get_monitor(Performance.MEMORY_STATIC)) / 1048576.0
		if mem_mb > peak_mem_mb:
			peak_mem_mb = mem_mb
		_tick_stage(stage_id, stage_elapsed_s, dt_s)
		if (frame_count % 4) == 0:
			var prog := float(frame_count) / float(_fixed_measure_frames) if use_fixed_frames else clampf(meas_elapsed / _duration_s, 0.0, 1.0)
			var avg_so_far := sum_ms / float(frame_count)
			stage_progress.emit(idx, total, "measuring", prog, 1000.0 / maxf(avg_so_far, 0.001), dt_ms)

	var denom := float(maxi(1, frame_count))
	var stats := compute_stats(samples)
	stats["id"] = stage_id
	stats["name"] = str(stage["name"])
	stats["frames"] = frame_count
	stats["duration_s"] = meas_elapsed
	stats["process_ms"] = sum_proc / denom
	stats["physics_ms"] = sum_phys / denom
	stats["draw_calls"] = sum_draws / denom
	stats["objects"] = sum_objs / denom
	stats["peak_mem_mb"] = peak_mem_mb
	stats["sparkline"] = _downsample(samples, SPARKLINE_BINS)
	return stats

# --- statistics & scoring -------------------------------------------------------------------

## Pure math helper: computes avg, p50, p95, p99, min/max ms and avg/1%-low/min/max FPS.
static func compute_stats(samples: PackedFloat32Array) -> Dictionary:
	var n := samples.size()
	if n == 0:
		return {
			"avg_ms": 0.0, "p50_ms": 0.0, "p95_ms": 0.0, "p99_ms": 0.0,
			"min_ms": 0.0, "max_ms": 0.0,
			"avg_fps": 0.0, "low1_fps": 0.0, "min_fps": 0.0, "max_fps": 0.0,
		}
	var sum := 0.0
	for v in samples:
		sum += v
	var sorted := samples.duplicate()
	sorted.sort()
	var avg_ms := sum / float(n)
	var min_ms := sorted[0]
	var p50_ms := sorted[int(float(n) * 0.50)]
	var p95_ms := sorted[mini(n - 1, int(float(n) * 0.95))]
	var p99_ms := sorted[mini(n - 1, int(float(n) * 0.99))]
	var max_ms := sorted[n - 1]
	return {
		"avg_ms": avg_ms,
		"p50_ms": p50_ms,
		"p95_ms": p95_ms,
		"p99_ms": p99_ms,
		"min_ms": min_ms,
		"max_ms": max_ms,
		"avg_fps": 1000.0 / maxf(avg_ms, 0.001),
		"low1_fps": 1000.0 / maxf(p99_ms, 0.001),
		"min_fps": 1000.0 / maxf(max_ms, 0.001),
		"max_fps": 1000.0 / maxf(min_ms, 0.001),
	}

static func _downsample(samples: PackedFloat32Array, bins: int) -> Array[float]:
	var out: Array[float] = []
	var n := samples.size()
	if n == 0 or bins <= 0:
		return out
	var count := mini(bins, n)
	for i in count:
		var a := int(float(i) * float(n) / float(count))
		var b := maxi(a + 1, int(float(i + 1) * float(n) / float(count)))
		b = mini(b, n)
		var peak := 0.0
		for j in range(a, b):
			if samples[j] > peak:
				peak = samples[j]
		out.append(peak)
	return out

static func grade_for(avg_fps: float, low1_fps: float) -> Dictionary:
	if low1_fps >= 60.0 and avg_fps >= 90.0:
		return {"label": "EXCELLENT", "kind": "good"}
	if low1_fps >= 45.0 and avg_fps >= 60.0:
		return {"label": "SMOOTH", "kind": "good"}
	if low1_fps >= 25.0 and avg_fps >= 35.0:
		return {"label": "PLAYABLE", "kind": "warn"}
	return {"label": "HEAVY", "kind": "bad"}

func _build_report(stages: Array[Dictionary], started_unix: float) -> Dictionary:
	var sum_avg_ms := 0.0
	var sum_p95_ms := 0.0
	var sum_p99_ms := 0.0
	var worst_max_ms := 0.0
	var sum_proc := 0.0
	var sum_phys := 0.0
	var sum_draws := 0.0
	var peak_mem := 0.0
	for s: Dictionary in stages:
		sum_avg_ms += float(s.get("avg_ms", 0.0))
		sum_p95_ms += float(s.get("p95_ms", 0.0))
		sum_p99_ms += float(s.get("p99_ms", 0.0))
		worst_max_ms = maxf(worst_max_ms, float(s.get("max_ms", 0.0)))
		sum_proc += float(s.get("process_ms", 0.0))
		sum_phys += float(s.get("physics_ms", 0.0))
		sum_draws += float(s.get("draw_calls", 0.0))
		peak_mem = maxf(peak_mem, float(s.get("peak_mem_mb", 0.0)))
	var cnt := maxi(1, stages.size())
	var overall_avg_ms := sum_avg_ms / float(cnt)
	var overall_p95_ms := sum_p95_ms / float(cnt)
	var overall_p99_ms := sum_p99_ms / float(cnt)
	var overall_fps := 1000.0 / maxf(overall_avg_ms, 0.001)
	var overall_low1 := 1000.0 / maxf(overall_p99_ms, 0.001)
	var score := int(round(overall_fps * 10.0 + overall_low1 * 5.0))
	var grade := grade_for(overall_fps, overall_low1)

	var vp_sz := Vector2i.ZERO
	if Game.world_viewport != null and is_instance_valid(Game.world_viewport):
		vp_sz = Game.world_viewport.size
	var gpu_name := "Headless"
	if DisplayServer.get_name() != "headless":
		gpu_name = RenderingServer.get_video_adapter_name()
	var ver := Engine.get_version_info()

	return {
		"timestamp_unix": int(started_unix),
		"timestamp_iso": Time.get_datetime_string_from_unix_time(int(started_unix), true),
		"preset": _preset_id,
		"duration_per_stage_s": _duration_s,
		"system": {
			"os": OS.get_name(),
			"gpu": gpu_name,
			"cpu_count": OS.get_processor_count(),
			"godot": "%d.%d.%d" % [int(ver.get("major", 4)), int(ver.get("minor", 0)), int(ver.get("patch", 0))],
			"viewport": "%dx%d" % [vp_sz.x, vp_sz.y],
			"gfx_preset": str(Settings.get_value("gfx_preset")),
			"gi": bool(Settings.get_value("gi")),
			"shadows": bool(Settings.get_value("shadows")),
			"glow": bool(Settings.get_value("glow")),
			"particles": float(Settings.get_value("particles")),
			"res_scale": float(Settings.get_value("res_scale")),
		},
		"overall": {
			"score": score,
			"grade": str(grade["label"]),
			"grade_kind": str(grade["kind"]),
			"avg_fps": overall_fps,
			"low1_fps": overall_low1,
			"avg_ms": overall_avg_ms,
			"p95_ms": overall_p95_ms,
			"p99_ms": overall_p99_ms,
			"max_ms": worst_max_ms,
			"process_ms": sum_proc / float(cnt),
			"physics_ms": sum_phys / float(cnt),
			"draw_calls": sum_draws / float(cnt),
			"peak_mem_mb": peak_mem,
		},
		"stages": stages,
	}

# --- persistence (save / load previous report) ----------------------------------------------

static func report_dir() -> String:
	if DisplayServer.get_name() == "headless":
		return REPORT_DIR_TEST
	return REPORT_DIR

static func save_report(report: Dictionary) -> String:
	var dir_path := report_dir()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir_path))
	var ts := str(report.get("timestamp_iso", "")).replace(":", "").replace("-", "").replace("T", "_")
	if ts == "":
		ts = str(Time.get_unix_time_from_system())
	var file_path := "%s/bench_%s.json" % [dir_path, ts]
	var f := FileAccess.open(file_path, FileAccess.WRITE)
	if f == null:
		return ""
	f.store_string(JSON.stringify(report, "\t"))
	f.close()
	return file_path

static func load_latest_report() -> Dictionary:
	var dir_path := report_dir()
	var d := DirAccess.open(dir_path)
	if d == null:
		return {}
	var files: Array[String] = []
	d.list_dir_begin()
	var fn := d.get_next()
	while fn != "":
		if not d.current_is_dir() and fn.begins_with("bench_") and fn.ends_with(".json"):
			files.append(fn)
		fn = d.get_next()
	d.list_dir_end()
	if files.is_empty():
		return {}
	files.sort()
	var latest := "%s/%s" % [dir_path, files[files.size() - 1]]
	var txt := FileAccess.get_file_as_string(latest)
	var parsed: Variant = JSON.parse_string(txt)
	return parsed as Dictionary if parsed is Dictionary else {}
