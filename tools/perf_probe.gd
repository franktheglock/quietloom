extends Node
## Frame-time probe / hotspot isolator for QUIETLOOM.
##
## Runs the real game (res://src/main.tscn) or a standalone synthetic scene and reports wall-clock
## frame times (avg / p50 / p95 / max) plus engine Performance monitors. Optional `--off=` toggles
## disable individual subsystems for A/B hotspot attribution.
##
##   tools\godot.cmd --path . res://tools/perf_probe.tscn -- --scenario=base --frames=120 --settle=60
##   tools\godot.cmd --headless --path . res://tools/perf_probe.tscn -- --scenario=base --frames=60 --off=gi,lamps
##
## User args (after "--"):
##   --scenario=base|galaxy|arena  base = landed on homeworld with powered outpost (default base)
##   --frames=N                    measured frames (default 120)
##   --settle=N                    warm-up frames after setup (default 90)
##   --off=a,b,c                   comma list: gi,gi_bridge,lamps,baseview,hud,fx,glow,weather,flora,
##                                 planet,creatures,lights,shadows,hudlayer
##   --size=WxH                    window size for non-headless runs (default 1600x900)
##   --list                        print a short node/feature summary and exit
## Also prints a per-subsystem script-time ranking when run headless (`--scenario=base`).

const MAIN_SCENE := "res://src/main.tscn"
const Common := preload("res://tests/scenarios/base_scene_common.gd")

var _frames := 120
var _settle := 90
var _scenario := "base"
var _off: Dictionary = {}
var _size := Vector2i(1600, 900)
var _headless := false
var _burn_ms: float = 0.0

func _process(_delta: float) -> void:
	if _burn_ms > 0.0:
		var until: int = Time.get_ticks_usec() + int(_burn_ms * 1000.0)
		while Time.get_ticks_usec() < until:
			pass

func _ready() -> void:
	_headless = DisplayServer.get_name() == "headless"
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--frames="):
			_frames = maxi(1, int(a.substr(9)))
		elif a.begins_with("--settle="):
			_settle = maxi(0, int(a.substr(9)))
		elif a.begins_with("--scenario="):
			_scenario = a.substr(11)
		elif a.begins_with("--off="):
			for tok: String in a.substr(6).split(",", false):
				_off[tok.strip_edges()] = true
		elif a.begins_with("--size="):
			var parts := a.substr(7).split("x")
			if parts.size() == 2:
				_size = Vector2i(int(parts[0]), int(parts[1]))
		elif a.begins_with("--burn_ms="):
			_burn_ms = float(a.substr(10))
	await _run()

func _run() -> void:
	if not _headless:
		DisplayServer.window_set_size(_size)
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
		Engine.max_fps = 0
	Engine.physics_ticks_per_second = 60
	get_window().size = _size
	var main: Node = (load(MAIN_SCENE) as PackedScene).instantiate()
	main.set("forced_mode", "galaxy" if _scenario != "arena" else "arena")
	add_child(main)
	await get_tree().process_frame
	var wv: SubViewport = main.get("world_viewport")
	if wv != null and wv.size != _size:
		wv.size = _size
		await get_tree().process_frame
	if _scenario == "base":
		var common: RefCounted = Common.new()
		var info: Dictionary = await common.build(main)
		if info.is_empty():
			print("PERF_PROBE: base scenario setup failed")
			get_tree().quit(2)
			return
	else:
		for i in 60:
			await get_tree().process_frame
	_apply_toggles(main)
	_print_summary(main)
	for i in _settle:
		await get_tree().process_frame
	if _frames > 0:
		await _measure(main)
	get_tree().quit(0)

func _apply_toggles(main: Node) -> void:
	if _off.is_empty():
		return
	var gi: GI = main.get("gi")
	if _off.has("gi") and gi != null:
		gi.enabled = false
		gi.quality = GI.QUALITY_OFF
	if _off.has("gi_bridge"):
		var br: Node = main.get("gi_bridge")
		if br != null:
			br.set_process(false)
			br.set_physics_process(false)
			br.queue_free()
	if _off.has("fx") or _off.has("glow") or _off.has("lights") or _off.has("shadows"):
		var fx: Fx = Game.fx as Fx
		if fx != null:
			if _off.has("fx"):
				fx.set_process(false)
				fx.set_physics_process(false)
				fx.visible = false
			if _off.has("glow"):
				var env := fx.get_environment()
				if env != null:
					env.glow_enabled = false
			if _off.has("shadows"):
				for i in fx.light_count():
					var l := fx.get_light(i)
					if l != null:
						l.shadow_enabled = false
			if _off.has("lights"):
				for i in fx.light_count():
					var l2 := fx.get_light(i)
					if l2 != null:
						l2.enabled = false
	if _off.has("hud") or _off.has("hudlayer"):
		if _off.has("hudlayer"):
			var hl: CanvasLayer = main.get("hud_layer")
			if hl != null:
				hl.visible = false
		else:
			var hud: Node = Game.hud
			if hud is CanvasItem:
				(hud as CanvasItem).visible = false
	var planets := _all_planets(main)
	if _off.has("weather") or _off.has("flora") or _off.has("planet") or _off.has("creatures") or _off.has("lamps") or _off.has("baseview"):
		for p: Planet in planets:
			if _off.has("weather") and p.weather != null:
				p.weather.set_process(false)
				p.weather.set_physics_process(false)
			if _off.has("flora") and p.flora != null:
				p.flora.visible = false
				p.flora.set_process(false)
			if _off.has("creatures"):
				for c_v: Variant in p.get_creatures():
					if c_v is Creature and is_instance_valid(c_v):
						(c_v as Creature).visible = false
						(c_v as Creature).set_process(false)
						(c_v as Creature).set_physics_process(false)
			if _off.has("planet"):
				p.set_process(false)
				p.set_physics_process(false)
				if p.weather != null:
					p.weather.visible = false
				if p.flora != null:
					p.flora.visible = false
	var bases_v: Variant = Game.get_meta("bases") if Game.has_meta("bases") else null
	if bases_v is BaseManager:
		var bm := bases_v as BaseManager
		for b_v: Variant in bm.all_bases():
			var b := b_v as PlayerBase
			if b == null or b.view == null or not is_instance_valid(b.view):
				continue
			if _off.has("lamps"):
				b.view._clear_lamps()
				b.view.set_process(false)
			if _off.has("baseview"):
				b.view.visible = false
				b.view.set_process(false)

func _all_planets(main: Node) -> Array:
	var out: Array = []
	if main == null:
		return out
	var sys: Variant = main.get("system")
	if sys != null and is_instance_valid(sys):
		for e_v: Variant in sys.get("body_entries"):
			if e_v is Dictionary:
				var n: Variant = (e_v as Dictionary).get("node", null)
				if n is Planet:
					out.append(n)
	return out

func _print_summary(main: Node) -> void:
	var lines: Array[String] = []
	lines.append("scenario=%s headless=%s size=%s off=%s" % [_scenario, str(_headless), str(_size), str(_off.keys())])
	var gi: GI = main.get("gi")
	if gi != null:
		lines.append("GI active=%s built=%s q=%s passed=%s irr=%s" % [str(gi.is_active()), str(gi.is_built()), str(gi.quality), str(gi.get_pass_count()), str(gi.get_irradiance_size())])
		if gi._built:
			lines.append("GI occ=%s df=%s pass_root_children=%d" % [str(gi._occ_size), str(gi._df_size), gi._pass_root.get_child_count() if gi._pass_root != null else 0])
	var br: Variant = main.get("gi_bridge")
	if br != null and is_instance_valid(br):
		lines.append("GIBridge occ=%d em=%d terrain_occ=%d vessels=%d cache_builds=%d cache_hits=%d" % [int(br.get("last_occluders")), int(br.get("last_emitters")), int(br.get("last_terrain_occluders")), int(br.get("last_vessels")), int(br.get("terrain_cache_builds")), int(br.get("terrain_cache_hits"))])
	var bases_v: Variant = Game.get_meta("bases") if Game.has_meta("bases") else null
	if bases_v is BaseManager:
		for b_v: Variant in (bases_v as BaseManager).all_bases():
			var b := b_v as PlayerBase
			if b == null:
				continue
			var lamps: int = b.view.lamps.size() if b.view != null and is_instance_valid(b.view) else 0
			lines.append("Base %s modules=%d lamps=%d view=%s" % [b.id, b.modules.size(), lamps, str(b.view != null and is_instance_valid(b.view))])
	var fx: Fx = Game.fx as Fx
	if fx != null:
		lines.append("Fx pool=%d lights=%d shadow=%s env_glow=%s" % [fx.live_count(), fx.light_count(), str(fx.get_light(0).shadow_enabled if fx.light_count() > 0 else false), str(fx.get_environment().glow_enabled if fx.get_environment() != null else false)])
	var planets := _all_planets(main)
	for p_v: Variant in planets:
		var p := p_v as Planet
		if p == null:
			continue
		lines.append("Planet %s mode=%s chunks=%d creatures=%d" % [p.name, p.view_mode, p.store.loaded_count() if p.store != null else 0, p.creatures.size()])
	var all_nodes: int = _count_nodes(get_tree().root)
	lines.append("nodes=%d vp=%s" % [all_nodes, str(Game.world_viewport.size) if Game.world_viewport != null else "?"])
	for l: String in lines:
		print("PERF_PROBE ", l)

func _count_nodes(n: Node) -> int:
	var c: int = 1
	for ch: Node in n.get_children():
		c += _count_nodes(ch)
	return c

func _measure(main: Node) -> void:
	var samples: PackedFloat32Array = PackedFloat32Array()
	samples.resize(_frames)
	var t_process: float = 0.0
	var t_physics: float = 0.0
	var t_draw_calls: float = 0.0
	var t_objects: float = 0.0
	var total_us: int = 0
	for i in _frames:
		var t0: int = Time.get_ticks_usec()
		await get_tree().process_frame
		var dt_us: int = Time.get_ticks_usec() - t0
		samples[i] = float(dt_us) / 1000.0
		total_us += dt_us
		t_process += float(Performance.get_monitor(Performance.TIME_PROCESS))
		t_physics += float(Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS))
		t_draw_calls += float(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))
		t_objects += float(Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME))
	var sorted := samples.duplicate()
	sorted.sort()
	var avg: float = float(total_us) / 1000.0 / float(_frames)
	var p50: float = sorted[int(float(_frames) * 0.5)]
	var p95: float = sorted[mini(_frames - 1, int(float(_frames) * 0.95))]
	var mx: float = sorted[_frames - 1]
	print("PERF_RESULT frames=%d avg_ms=%.3f p50_ms=%.3f p95_ms=%.3f max_ms=%.3f fps=%.1f process_ms=%.3f physics_ms=%.3f draw_calls=%.1f objects=%.1f" % [
		_frames, avg, p50, p95, mx, 1000.0 / maxf(avg, 0.001),
		t_process / float(_frames) * 1000.0, t_physics / float(_frames) * 1000.0,
		t_draw_calls / float(_frames), t_objects / float(_frames)])
	if _headless:
		print("PERF_MONITORS time_fps=%.1f static_mem=%.1fMB" % [
			float(Performance.get_monitor(Performance.TIME_FPS)),
			float(Performance.get_monitor(Performance.MEMORY_STATIC)) / 1048576.0])
	var extra: Variant = main.get("gi_bridge")
	if extra != null and is_instance_valid(extra):
		print("PERF_BRIDGE frames_active=%d frames_skipped=%d last_occ=%d last_em=%d cache_builds=%d cache_hits=%d" % [int(extra.get("frames_active")), int(extra.get("frames_skipped")), int(extra.get("last_occluders")), int(extra.get("last_emitters")), int(extra.get("terrain_cache_builds")), int(extra.get("terrain_cache_hits"))])
	var gi_final: GI = main.get("gi")
	var fx_final: Fx = Game.fx as Fx
	print("PERF_GUARD tier=%d ema_ms=%.1f gi_active=%s gi_q=%d fx_lights=%d fx_glow=%s fx_density=%.2f" % [
		Settings.get_perf_tier(), float(Settings.perf_stats().get("ema_ms", 0.0)),
		str(gi_final != null and gi_final.is_active()), int(gi_final.quality) if gi_final != null else -1,
		fx_final.light_count() if fx_final != null else -1,
		str(fx_final.get_environment().glow_enabled) if fx_final != null and fx_final.get_environment() != null else "?",
		fx_final.effective_density() if fx_final != null else 0.0])
