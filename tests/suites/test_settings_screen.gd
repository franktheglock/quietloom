extends RefCounted
## SettingsScreen headless tests: presets, individual toggles, audio sliders, window/FPS options,
## key rebinding capture, persistence and closing.

const SettingsScreenScript := "res://src/ui/settings_screen.gd"

var _saved_path := ""
var _had_file := false
var _saved_text := ""

func _backup() -> void:
	_had_file = FileAccess.file_exists(Settings.PATH)
	if _had_file:
		_saved_text = FileAccess.get_file_as_string(Settings.PATH)

func _restore() -> void:
	if _had_file:
		var f := FileAccess.open(Settings.PATH, FileAccess.WRITE)
		if f != null:
			f.store_string(_saved_text)
			f.close()
	else:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(Settings.PATH))
	Settings.load_settings()
	Settings.apply()

func _step_input(t: TestCtx, ev: InputEvent) -> void:
	t.tree.root.push_input(ev)

func _key(code: Key, pressed: bool = true) -> InputEventKey:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.physical_keycode = code
	ev.pressed = pressed
	return ev

func run(t: TestCtx) -> void:
	await t.step(1)
	_backup()
	Settings.data = Settings.DEFAULTS.duplicate(true)
	Settings.data["gfx_preset"] = "High"
	Settings.apply()
	var scr: Control = (load(SettingsScreenScript) as GDScript).new()
	t.tree.root.add_child(scr)
	await t.step(2)
	t.ok(scr.has_method("setup") and scr.has_signal("closed"), "settings screen has setup() and closed signal")
	t.ok(bool(scr.get("pause_world")), "settings screen pauses the world while open")
	t.ok(scr.get_node_or_null("Center/Panel") != null, "settings panel built")
	t.ok(scr._sliders.has("vol_master") and scr._sliders.has("vol_sfx") and scr._sliders.has("particles") and scr._sliders.has("res_scale"), "audio and graphics sliders exist")
	t.ok(scr._toggles.has("gi") and scr._toggles.has("shadows") and scr._toggles.has("vsync"), "quality and display toggles exist")
	t.eq(scr._preset_opt.selected, 2, "preset option shows current preset (High)")
	# Preset applies individual options.
	scr._preset_opt.item_selected.emit(0)
	t.eq(str(Settings.get_value("gfx_preset")), "Low", "selecting Low sets gfx_preset")
	t.eq(bool(Settings.get_value("gi")), false, "Low disables GI")
	t.eq(bool(Settings.get_value("shadows")), false, "Low disables shadows")
	t.approx(float(Settings.get_value("res_scale")), 0.75, 0.001, "Low sets resolution scale 0.75")
	t.ok(not (scr._toggles["gi"] as CheckBox).button_pressed, "GI checkbox reflects Low preset")
	# Individual toggle switches preset to Custom.
	(scr._toggles["glow"] as CheckBox).button_pressed = true
	(scr._toggles["glow"] as CheckBox).toggled.emit(true)
	t.eq(str(Settings.get_value("gfx_preset")), "Custom", "individual toggle switches preset to Custom")
	t.eq(bool(Settings.get_value("glow")), true, "individual toggle stored")
	# Slider updates.
	(scr._sliders["vol_music"] as HSlider).value = 0.35
	(scr._sliders["vol_music"] as HSlider).value_changed.emit(0.35)
	t.approx(float(Settings.get_value("vol_music")), 0.35, 0.001, "music slider writes setting")
	t.eq((scr._value_labels["vol_music"] as Label).text, "35%", "music slider value label updates")
	(scr._sliders["particles"] as HSlider).value = 0.5
	(scr._sliders["particles"] as HSlider).value_changed.emit(0.5)
	t.approx(float(Settings.get_value("particles")), 0.5, 0.001, "particles slider writes setting")
	# Window mode / vsync / fps cap.
	var wi := SettingsScreen.WINDOW_ORDER.find("fullscreen")
	scr._window_opt.item_selected.emit(wi)
	t.eq(str(Settings.get_value("window_mode")), "fullscreen", "window mode option stored")
	scr._fps_opt.item_selected.emit(2)
	t.eq(int(Settings.get_value("fps_cap")), 60, "FPS cap option stored")
	# Tabs.
	scr._show_tab("Audio")
	t.ok((scr._panels["Audio"] as Control).visible and not (scr._panels["Graphics"] as Control).visible, "tab switch shows Audio panel")
	scr._show_tab("Controls")
	t.eq(scr._bind_buttons.size(), Keys.actions().size(), "all key actions listed for rebinding")
	# Rebind capture: press a key after pressing a bind button.
	var btn: Button = scr._bind_buttons["scan"]
	btn.pressed.emit()
	t.eq(scr._rebind_action, "scan", "clicking a binding enters capture mode")
	t.ok(btn.text.find("Press") >= 0, "binding button shows capture prompt")
	await t.step(1)
	_step_input(t, _key(KEY_F8))
	t.eq(scr._rebind_action, "", "key press finishes capture")
	var spec := Keys.spec("scan")
	t.eq(int(spec.get("key", 0)), int(KEY_F8), "new key stored for action")
	t.eq(btn.text, Keys.label("scan"), "binding button shows the new key")
	# Esc during capture cancels (does not close the screen).
	btn.pressed.emit()
	await t.step(1)
	_step_input(t, _key(KEY_ESCAPE))
	t.eq(scr._rebind_action, "", "Esc cancels capture")
	t.eq(int(Keys.spec("scan").get("key", 0)), int(KEY_F8), "cancel keeps previous binding")
	var closed_data: Array = []
	scr.closed.connect(func(d: Dictionary) -> void: closed_data.append(d))
	await t.step(3)
	_step_input(t, _key(KEY_ESCAPE))
	await t.step(1)
	t.eq(closed_data.size(), 1, "Esc closes the settings screen when not capturing")
	# Reset bindings restores defaults.
	Keys.reset_all()
	t.eq(int(Keys.spec("scan").get("key", 0)), int(KEY_R), "reset restores default scan binding")
	# Persistence: settings file holds the changed values after reload.
	Settings.load_settings()
	t.approx(float(Settings.get_value("vol_music")), 0.35, 0.001, "settings reload keeps slider value")
	t.eq(str(Settings.get_value("window_mode")), "fullscreen", "settings reload keeps window mode")
	t.eq(str(Settings.get_value("gfx_preset")), "Custom", "settings reload keeps Custom preset")
	if scr != null and is_instance_valid(scr):
		scr.queue_free()
	await t.step(2)
	_restore()
	await t.step(1)
