extends Node
## User settings: load/save JSON, apply window / audio / performance options.
## The settings *screen* lives in src/ui/. Quality toggles are read by the modules that own them
## (GI, shadows, particles) through Settings.get_value() and the "settings_changed" event.

const PATH := "user://settings.json"

const DEFAULTS := {
	"gfx_preset": "High",       # Low | Medium | High | Ultra | Custom
	"gi": true,                 # radiance-cascade global illumination
	"shadows": true,
	"glow": true,
	"particles": 1.0,           # 0..1 density multiplier
	"debris": true,
	"res_scale": 1.0,           # world render resolution scale (0.5..1)
	"window_mode": "windowed",  # windowed | maximized | fullscreen | exclusive
	"vsync": true,
	"fps_cap": 0,               # 0 = uncapped
	"vol_master": 0.8,
	"vol_music": 0.6,
	"vol_sfx": 0.9,
	"screen_shake": 1.0,
	"auto_pause_aim": true,     # pause again after each queued action in pause-and-aim
	"flight_assist": true,
	"pilot_turrets_follow_mouse": true,  # player-piloted ship weapons track the mouse cursor
	"view_25d": true,           # 2.5D depth pass: extruded ship hulls, drop shadows, layered lighting
	"auto_perf": true,          # adaptive performance safety net (drops optional effects under load)
	"show_perf_overlay": false, # live FPS / frame-time monitor overlay (F3 toggles)
	"crt_effects": true,        # amber CRT tube behind menus / modal screens + UI scanlines
	"reduce_motion": false,     # no CRT roll/flicker, backdrop drift or typing/boot animations
	"ray_tracing": false,       # high-density software 2D ray-traced GI (radiance cascades)
	"path_tracing": false,      # highest-density 2D light-transport mode (experimental, slow)
	"upscaler": "off",          # off | fsr1 (2D spatial EASU+RCAS); FSR 2.2/3/4 & DLSS are not exposed by Godot 2D
	"render_api": "vulkan",     # vulkan | d3d12 | opengl3 (Windows; applied on next launch/restart)
	"keybinds": {},             # action -> {key: int} or {mouse: int}; see Keys
}

# --- adaptive performance safety net ---------------------------------------------------------
# A lightweight frame-time watchdog. It never changes gameplay or saved settings: it only raises
# a runtime "performance tier" (0 normal .. 3 critical) that optional-effect modules read
# (GI, FX, BaseView lamps/redraw rate, ...). Rising is quick (about a second of sustained slow
# frames); falling is deliberately slow so quality does not oscillate.
const PERF_TIER_MAX := 3
const PERF_EMA_ALPHA := 0.12
const PERF_WARMUP_MS := 2500.0
const PERF_RISE_SECONDS := 1.2
const PERF_FALL_SECONDS := 7.0
const PERF_SAMPLE_CLAMP_MS := 500.0
## Upper EMA frame-time bounds (ms) used to pick a target tier.
const PERF_TIER_MS: Array[float] = [24.0, 40.0, 70.0]

var _perf_tier: int = 0
var _perf_ema_ms: float = 16.7
var _perf_elapsed: float = 0.0
var _perf_over: float = 0.0
var _perf_under: float = 0.0
var _perf_frames: int = 0

const PRESETS := {
	"Low": {"gi": false, "shadows": false, "glow": false, "particles": 0.4, "debris": false, "res_scale": 0.75},
	"Medium": {"gi": false, "shadows": true, "glow": true, "particles": 0.7, "debris": true, "res_scale": 1.0},
	"High": {"gi": true, "shadows": true, "glow": true, "particles": 1.0, "debris": true, "res_scale": 1.0},
	"Ultra": {"gi": true, "shadows": true, "glow": true, "particles": 1.0, "debris": true, "res_scale": 1.0},
}

var data: Dictionary = {}

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	load_settings()
	apply()
	call_deferred("_auto_apply_render_api")

# --- rendering backend selection (applied across a restart) ---------------------------------

const RENDER_API_ORDER: Array[String] = ["vulkan", "d3d12", "opengl3"]

## Active Godot rendering backend for this process: "vulkan", "d3d12" or "opengl3".
func current_render_api() -> String:
	var drv := ""
	if RenderingServer.has_method("get_current_rendering_driver_name"):
		drv = str(RenderingServer.get_current_rendering_driver_name()).to_lower()
	if drv == "d3d12":
		return "d3d12"
	if drv == "opengl3" or drv.begins_with("opengl3"):
		return "opengl3"
	return "vulkan"

static func render_api_label(api: String) -> String:
	match api:
		"d3d12":
			return "DirectX 12 (Forward+)"
		"opengl3":
			return "OpenGL (Compatibility)"
		_:
			return "Vulkan (Forward+)"

## True when this OS/build can launch with the requested rendering backend.
static func render_api_available(api: String) -> bool:
	if not RENDER_API_ORDER.has(api):
		return false
	if api == "d3d12" and OS.get_name() != "Windows":
		return false
	return true

## Pure helper (tested headless): builds the engine + user argument list for relaunching this
## process with another rendering backend, preserving the project path, scene and user args.
static func build_relaunch_args(api: String, engine_args: PackedStringArray, user_args: PackedStringArray) -> PackedStringArray:
	var out := PackedStringArray()
	var drv := "vulkan"
	var method := "forward_plus"
	match api:
		"d3d12":
			drv = "d3d12"
			method = "forward_plus"
		"opengl3":
			drv = "opengl3"
			method = "gl_compatibility"
	# Put the rendering flags first so Godot parses them before the scene path.
	out.append("--rendering-driver")
	out.append(drv)
	out.append("--rendering-method")
	out.append(method)
	var i := 0
	while i < engine_args.size():
		var a := engine_args[i]
		if a == "--":
			break
		if a == "--rendering-driver" or a == "--rendering-method":
			i += 2
			continue
		if a.begins_with("--rendering-driver=") or a.begins_with("--rendering-method=") or a == "--render-api-applied":
			i += 1
			continue
		out.append(a)
		i += 1
	out.append("--")
	for ua: String in user_args:
		if ua == "--render-api-applied":
			continue
		out.append(ua)
	out.append("--render-api-applied")
	return out

func _cmdline_has_render_override() -> bool:
	for a: String in OS.get_cmdline_args():
		if a == "--rendering-driver" or a == "--rendering-method" or a.begins_with("--rendering-driver=") or a.begins_with("--rendering-method="):
			return true
	return false

## When running from a project (editor binary) OS.get_cmdline_args() can omit `--path`; make
## sure the relaunched process still finds project.godot. Exported games need no path.
static func ensure_project_path_args(engine_args: PackedStringArray, is_editor: bool, project_dir: String) -> PackedStringArray:
	var out := PackedStringArray()
	if not is_editor:
		out.append_array(engine_args)
		return out
	var has_path := false
	for a: String in engine_args:
		if a == "--path" or a.begins_with("--path="):
			has_path = true
			break
	if has_path:
		out.append_array(engine_args)
		return out
	var dir := project_dir.trim_suffix("/").trim_suffix("\\")
	if dir != "":
		out.append("--path")
		out.append(dir)
	out.append_array(engine_args)
	return out

## Relaunches the game with another rendering backend. Returns false in headless/tests or if
## spawning fails. The current process quits once the replacement starts.
func relaunch_with_render_api(api: String, force: bool = true) -> bool:
	if DisplayServer.get_name() == "headless":
		return false
	if not render_api_available(api):
		return false
	if not force and api == current_render_api():
		return false
	var eng_args := ensure_project_path_args(OS.get_cmdline_args(), OS.has_feature("editor"), ProjectSettings.globalize_path("res://"))
	var args := build_relaunch_args(api, eng_args, OS.get_cmdline_user_args())
	var pid := OS.create_process(OS.get_executable_path(), args)
	if pid <= 0:
		return false
	call_deferred("_quit_for_render_api_relaunch")
	return true

func _quit_for_render_api_relaunch() -> void:
	if is_inside_tree():
		get_tree().quit()

func _auto_apply_render_api() -> void:
	if DisplayServer.get_name() == "headless":
		return
	if OS.get_cmdline_user_args().has("--render-api-applied"):
		return
	if _cmdline_has_render_override():
		return
	var want := str(get_value("render_api"))
	if want == "" or want == "auto" or not render_api_available(want):
		return
	if want == current_render_api():
		return
	relaunch_with_render_api(want, true)

func _process(delta: float) -> void:
	# The watchdog runs only in a real windowed game: headless tests run with fixed frame steps
	# and should never see adaptive degradation.
	if DisplayServer.get_name() == "headless":
		return
	if not bool(get_value("auto_perf")):
		return
	feed_frame_ms(delta * 1000.0, delta)

## Current runtime performance tier (0 normal, 1 mild, 2 heavy, 3 critical).
func get_perf_tier() -> int:
	return _perf_tier

## Forces a performance tier immediately (guard, tests, debug). Emits "perf_tier_changed".
func set_perf_tier(tier: int, reason: String = "manual") -> void:
	var t: int = clampi(tier, 0, PERF_TIER_MAX)
	if t == _perf_tier:
		return
	var prev: int = _perf_tier
	_perf_tier = t
	_perf_over = 0.0
	_perf_under = 0.0
	if is_inside_tree() and has_node("/root/Ev"):
		Ev.emit("perf_tier_changed", {"tier": _perf_tier, "prev": prev, "reason": reason, "ema_ms": _perf_ema_ms})

## Clears the adaptive state back to tier 0 without touching saved settings.
func reset_perf() -> void:
	_perf_ema_ms = 16.7
	_perf_elapsed = 0.0
	_perf_over = 0.0
	_perf_under = 0.0
	_perf_frames = 0
	set_perf_tier(0, "reset")

## Feeds one frame-time sample (milliseconds) into the watchdog; returns the resulting tier.
## `dt` is the frame delta in seconds (defaults to ms / 1000). Called once per process frame in a
## real game and directly by tests for deterministic behaviour.
func feed_frame_ms(ms: float, dt: float = -1.0) -> int:
	if dt <= 0.0:
		dt = ms / 1000.0
	if ms < 0.0 or dt <= 0.0:
		return _perf_tier
	var sample: float = clampf(ms, 0.0, PERF_SAMPLE_CLAMP_MS)
	# An intentional FPS cap (e.g. 30 fps) is not slowness: measure the frame cost above the cap.
	var cap: int = int(get_value("fps_cap"))
	if cap > 0:
		var cap_ms: float = 1000.0 / float(cap)
		if sample > cap_ms:
			sample = 16.0 + (sample - cap_ms)
	_perf_frames += 1
	_perf_ema_ms = lerpf(_perf_ema_ms, sample, PERF_EMA_ALPHA)
	_perf_elapsed += dt
	if _perf_elapsed < PERF_WARMUP_MS / 1000.0:
		return _perf_tier
	var target: int = 0
	if _perf_ema_ms > PERF_TIER_MS[2]:
		target = 3
	elif _perf_ema_ms > PERF_TIER_MS[1]:
		target = 2
	elif _perf_ema_ms > PERF_TIER_MS[0]:
		target = 1
	if target > _perf_tier:
		_perf_over += dt
		_perf_under = 0.0
		if _perf_over >= PERF_RISE_SECONDS:
			set_perf_tier(target, "guard")
	elif target < _perf_tier:
		_perf_under += dt
		_perf_over = 0.0
		if _perf_under >= PERF_FALL_SECONDS:
			set_perf_tier(_perf_tier - 1, "recover")
	else:
		_perf_over = 0.0
		_perf_under = 0.0
	return _perf_tier

## Snapshot for tests / tooling.
func perf_stats() -> Dictionary:
	return {
		"tier": _perf_tier,
		"ema_ms": _perf_ema_ms,
		"elapsed": _perf_elapsed,
		"frames": _perf_frames,
		"over": _perf_over,
		"under": _perf_under,
		"auto_perf": bool(get_value("auto_perf")),
	}

func get_value(key: String) -> Variant:
	return data.get(key, DEFAULTS.get(key))

func set_value(key: String, value: Variant, apply_now: bool = true) -> void:
	data[key] = value
	if apply_now:
		apply()
		save_settings()

## Applies a named preset; individual options can then be changed (which switches preset to Custom).
func set_preset(preset: String) -> void:
	if not PRESETS.has(preset):
		return
	data["gfx_preset"] = preset
	for k: String in PRESETS[preset]:
		data[k] = PRESETS[preset][k]
	apply()
	save_settings()

func load_settings() -> void:
	data = DEFAULTS.duplicate(true)
	if FileAccess.file_exists(PATH):
		var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(PATH))
		if parsed is Dictionary:
			for k: String in parsed:
				if DEFAULTS.has(k) and typeof(parsed[k]) == typeof(DEFAULTS[k]):
					data[k] = parsed[k]
		else:
			push_warning("Settings: could not parse " + PATH + ", using defaults")

func save_settings() -> void:
	var f := FileAccess.open(PATH, FileAccess.WRITE)
	if f == null:
		push_warning("Settings: cannot write " + PATH)
		return
	f.store_string(JSON.stringify(data, "\t"))
	f.close()

func apply() -> void:
	_apply_window()
	_apply_audio()
	Ev.emit("settings_changed", {})

func _apply_window() -> void:
	var w := get_window()
	if w == null:
		return
	var mode := str(get_value("window_mode"))
	var wm := DisplayServer.WINDOW_MODE_WINDOWED
	match mode:
		"maximized":
			wm = DisplayServer.WINDOW_MODE_MAXIMIZED
		"fullscreen":
			wm = DisplayServer.WINDOW_MODE_FULLSCREEN
		"exclusive":
			wm = DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN
	if DisplayServer.window_get_mode() != wm:
		DisplayServer.window_set_mode(wm)
	DisplayServer.window_set_vsync_mode(
		DisplayServer.VSYNC_ENABLED if bool(get_value("vsync")) else DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = clampi(int(get_value("fps_cap")), 0, 1000)

func _apply_audio() -> void:
	_ensure_bus("Music")
	_ensure_bus("SFX")
	_set_bus("Master", float(get_value("vol_master")))
	_set_bus("Music", float(get_value("vol_music")))
	_set_bus("SFX", float(get_value("vol_sfx")))

func _ensure_bus(bus: String) -> void:
	if AudioServer.get_bus_index(bus) == -1:
		AudioServer.add_bus()
		var idx := AudioServer.bus_count - 1
		AudioServer.set_bus_name(idx, bus)
		AudioServer.set_bus_send(idx, "Master")

func _set_bus(bus: String, linear: float) -> void:
	var idx := AudioServer.get_bus_index(bus)
	if idx == -1:
		return
	AudioServer.set_bus_mute(idx, linear <= 0.001)
	AudioServer.set_bus_volume_db(idx, linear_to_db(clampf(linear, 0.0, 1.0)))
