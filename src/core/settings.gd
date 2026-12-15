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
	"keybinds": {},             # action -> {key: int} or {mouse: int}; see Keys
}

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
