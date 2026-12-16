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
