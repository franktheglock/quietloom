class_name PerfOverlay
extends Control
## Live performance monitor overlay (toggle with F3 or Settings -> Graphics -> Performance overlay).
## Displays real-time FPS, avg / p95 / 1% low frame times, a rolling frame-time sparkline graph,
## CPU process/physics breakdown, render draw calls/objects, memory, world counts, GI and perf tier.
## Zero per-frame rendering cost when hidden.

const HISTORY_SIZE := 180
const REFRESH_INTERVAL := 0.12
const PANEL_W := 312.0
const PANEL_H := 188.0
const GRAPH_H := 42.0

var _samples_ms: PackedFloat32Array = PackedFloat32Array()
var _sample_idx: int = 0
var _sample_count: int = 0
var _last_usec: int = 0
var _refresh_accum: float = 0.0

var _avg_ms: float = 16.67
var _p95_ms: float = 16.67
var _low1_fps: float = 60.0
var _max_ms: float = 16.67
var _fps: float = 60.0
var _proc_ms: float = 0.0
var _phys_ms: float = 0.0
var _draw_calls: int = 0
var _render_objs: int = 0
var _mem_mb: float = 0.0
var _vessels: int = 0
var _projs: int = 0
var _fx_live: int = 0
var _gi_text: String = "OFF"
var _perf_tier: int = 0

func _ready() -> void:
	name = "PerfOverlay"
	process_mode = Node.PROCESS_MODE_ALWAYS
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_samples_ms.resize(HISTORY_SIZE)
	_samples_ms.fill(16.67)
	_last_usec = Time.get_ticks_usec()
	visible = bool(Settings.get_value("show_perf_overlay"))
	Ev.on("settings_changed", _on_settings_changed)

func _exit_tree() -> void:
	Ev.off("settings_changed", _on_settings_changed)

func _on_settings_changed(_data: Dictionary = {}) -> void:
	var want := bool(Settings.get_value("show_perf_overlay"))
	if visible != want:
		set_overlay_visible(want)

func set_overlay_visible(on: bool) -> void:
	visible = on
	if on:
		_last_usec = Time.get_ticks_usec()
		_refresh_stats()
		queue_redraw()

func toggle() -> void:
	var next := not visible
	Settings.set_value("show_perf_overlay", next)
	set_overlay_visible(next)

func _input(event: InputEvent) -> void:
	if event is InputEventKey:
		var ke := event as InputEventKey
		if ke.pressed and not ke.echo and ke.keycode == KEY_F3:
			toggle()
			if get_viewport() != null:
				get_viewport().set_input_as_handled()

func _process(delta: float) -> void:
	if not visible:
		return
	var now: int = Time.get_ticks_usec()
	var dt_ms: float = clampf(float(now - _last_usec) / 1000.0, 0.1, 500.0)
	_last_usec = now
	if dt_ms <= 0.0:
		dt_ms = delta * 1000.0
	_samples_ms[_sample_idx] = dt_ms
	_sample_idx = (_sample_idx + 1) % HISTORY_SIZE
	if _sample_count < HISTORY_SIZE:
		_sample_count += 1
	_refresh_accum += delta
	if _refresh_accum >= REFRESH_INTERVAL:
		_refresh_accum = 0.0
		_refresh_stats()
		queue_redraw()

## Returns the latest performance snapshot as a Dictionary (used by tests and tooling).
func snapshot() -> Dictionary:
	return {
		"fps": _fps,
		"avg_ms": _avg_ms,
		"p95_ms": _p95_ms,
		"low1_fps": _low1_fps,
		"max_ms": _max_ms,
		"process_ms": _proc_ms,
		"physics_ms": _phys_ms,
		"draw_calls": _draw_calls,
		"objects": _render_objs,
		"mem_mb": _mem_mb,
		"vessels": _vessels,
		"projectiles": _projs,
		"fx_live": _fx_live,
		"gi": _gi_text,
		"perf_tier": _perf_tier,
		"samples": _sample_count,
	}

func _refresh_stats() -> void:
	var n := maxi(1, _sample_count)
	var arr: PackedFloat32Array = PackedFloat32Array()
	arr.resize(n)
	var sum := 0.0
	for i in n:
		var v := _samples_ms[i]
		arr[i] = v
		sum += v
	arr.sort()
	_avg_ms = sum / float(n)
	_fps = 1000.0 / maxf(_avg_ms, 0.001)
	_p95_ms = arr[mini(n - 1, int(float(n) * 0.95))]
	var p99_ms := arr[mini(n - 1, int(float(n) * 0.99))]
	_low1_fps = 1000.0 / maxf(p99_ms, 0.001)
	_max_ms = arr[n - 1]

	_proc_ms = float(Performance.get_monitor(Performance.TIME_PROCESS)) * 1000.0
	_phys_ms = float(Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS)) * 1000.0
	_draw_calls = int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))
	_render_objs = int(Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME))
	_mem_mb = float(Performance.get_monitor(Performance.MEMORY_STATIC)) / 1048576.0

	if is_inside_tree():
		_vessels = get_tree().get_nodes_in_group("vessels").size()
	else:
		_vessels = 0
	var pv: Variant = Game.projectiles
	if pv != null and is_instance_valid(pv) and pv.has_method("live_count"):
		_projs = int(pv.call("live_count"))
	else:
		_projs = 0
	var fxv: Variant = Game.fx
	if fxv != null and is_instance_valid(fxv) and fxv.has_method("live_count"):
		_fx_live = int(fxv.call("live_count"))
	else:
		_fx_live = 0
	var gi_v: Variant = Game.get_meta("gi") if Game.has_meta("gi") else null
	if gi_v is GI and is_instance_valid(gi_v):
		var g := gi_v as GI
		if g.is_active():
			_gi_text = "HI" if g.quality >= GI.QUALITY_HIGH else "LO"
		else:
			_gi_text = "OFF"
	else:
		_gi_text = "OFF"
	_perf_tier = Settings.get_perf_tier()

func _draw() -> void:
	if not visible:
		return
	var vp_sz := get_viewport_rect().size
	if vp_sz.x < 100.0 or vp_sz.y < 100.0:
		return
	# Anchor top-center-right (clear of HUD hull bars on left and objective card on far right).
	var x0: float = clampf((vp_sz.x - PANEL_W) * 0.5, 12.0, maxf(12.0, vp_sz.x - PANEL_W - 12.0))
	var y0: float = 10.0
	var rect := Rect2(x0, y0, PANEL_W, PANEL_H)

	# Drop shadow + stamped plate background
	draw_rect(Rect2(x0 + 2.0, y0 + 2.0, PANEL_W, PANEL_H), UiTheme.PLATE_EDGE)
	draw_rect(rect, Color(UiTheme.INK.r, UiTheme.INK.g, UiTheme.INK.b, 0.88))
	draw_rect(rect, UiTheme.BORDER, false, 1.0)

	var f_reg := UiTheme.font(false)
	var f_bold := UiTheme.font(true)
	var pad := 10.0
	var lx := x0 + pad
	var rx := x0 + PANEL_W - pad
	var y := y0 + 18.0

	# Header: FPS + frame time + F3 hint
	var fps_col := UiTheme.GREEN if _fps >= 55.0 else (UiTheme.AMBER if _fps >= 30.0 else UiTheme.RED)
	draw_string(f_bold, Vector2(lx, y), "%5.1f FPS" % _fps, HORIZONTAL_ALIGNMENT_LEFT, -1, 16, fps_col)
	draw_string(f_reg, Vector2(lx + 102.0, y), "%.2f ms" % _avg_ms, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, UiTheme.TEXT)
	draw_string(f_reg, Vector2(rx - 92.0, y), "PERF [F3]", HORIZONTAL_ALIGNMENT_RIGHT, 92.0, 11, UiTheme.AMBER_DEEP)

	y += 16.0
	draw_string(f_reg, Vector2(lx, y), "1%% LOW: %4.1f  P95: %.1fms  MAX: %.1fms" % [_low1_fps, _p95_ms, _max_ms], HORIZONTAL_ALIGNMENT_LEFT, -1, 11, UiTheme.TEXT_DIM)

	# Sparkline graph box
	y += 8.0
	var gx := lx
	var gy := y
	var gw := PANEL_W - pad * 2.0
	var gh := GRAPH_H
	draw_rect(Rect2(gx, gy, gw, gh), Color(0.035, 0.028, 0.020, 0.92))
	draw_rect(Rect2(gx, gy, gw, gh), UiTheme.BORDER_SOFT, false, 1.0)

	# Reference lines: 16.67ms (60fps) and 33.33ms (30fps) on a 0..50ms scale
	var max_scale := 50.0
	var y60 := gy + gh - (16.67 / max_scale) * gh
	var y30 := gy + gh - (33.33 / max_scale) * gh
	draw_line(Vector2(gx, y60), Vector2(gx + gw, y60), Color(UiTheme.GREEN.r, UiTheme.GREEN.g, UiTheme.GREEN.b, 0.25), 1.0)
	draw_line(Vector2(gx, y30), Vector2(gx + gw, y30), Color(UiTheme.AMBER.r, UiTheme.AMBER.g, UiTheme.AMBER.b, 0.25), 1.0)

	# Bars / polyline from oldest to newest
	var step_x := gw / float(HISTORY_SIZE)
	for i in HISTORY_SIZE:
		var idx := (_sample_idx + i) % HISTORY_SIZE
		var ms := _samples_ms[idx]
		var norm := clampf(ms / max_scale, 0.02, 1.0)
		var bh := norm * (gh - 2.0)
		var col := UiTheme.GREEN if ms <= 18.0 else (UiTheme.AMBER if ms <= 33.4 else UiTheme.RED)
		var bx := gx + float(i) * step_x
		draw_line(Vector2(bx, gy + gh - 1.0), Vector2(bx, gy + gh - 1.0 - bh), col, maxf(1.0, step_x))

	# CPU & Renderer row
	y = gy + gh + 16.0
	draw_string(f_reg, Vector2(lx, y), "CPU  proc %.2fms  phys %.2fms" % [_proc_ms, _phys_ms], HORIZONTAL_ALIGNMENT_LEFT, -1, 11, UiTheme.TEXT)
	y += 15.0
	draw_string(f_reg, Vector2(lx, y), "GPU  draws %d  objs %d  mem %.0fMB" % [_draw_calls, _render_objs, _mem_mb], HORIZONTAL_ALIGNMENT_LEFT, -1, 11, UiTheme.TEXT_DIM)

	# World telemetry row
	y += 15.0
	draw_string(f_reg, Vector2(lx, y), "WLD  ships %d  proj %d  fx %d" % [_vessels, _projs, _fx_live], HORIZONTAL_ALIGNMENT_LEFT, -1, 11, UiTheme.TEXT_DIM)
	y += 15.0
	var tier_col := UiTheme.TEAL if _perf_tier == 0 else (UiTheme.AMBER if _perf_tier == 1 else UiTheme.RED)
	draw_string(f_reg, Vector2(lx, y), "GI: %s   PRESET: %s   TIER: %d" % [_gi_text, str(Settings.get_value("gfx_preset")), _perf_tier], HORIZONTAL_ALIGNMENT_LEFT, -1, 11, tier_col)
