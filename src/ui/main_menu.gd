class_name MainMenu
extends Control
## Title screen and save-slot menu (opened through ScreenManager as "main_menu").
## Continue / New Game / Load Game / Settings / Quit. Pauses the world while open; closing
## returns to play or starts/loads a campaign through the running main scene.

signal closed(data: Dictionary)

var pause_world: bool = true
var _args: Dictionary = {}
var _opened_frame: int = -1
var _built: bool = false
var _seed_edit: LineEdit = null
var _system_edit: LineEdit = null
var _continue_btn: Button = null
var _slots_panel: PanelContainer = null
var _slots_list: VBoxContainer = null
var _notice: Label = null
var _main_panel: VBoxContainer = null
var _loading: bool = false

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	theme = UiTheme.make_theme()
	_opened_frame = Engine.get_process_frames()
	_build()
	focus.call_deferred()

func setup(args: Dictionary) -> void:
	_args = args

func focus() -> void:
	if not is_inside_tree():
		return
	if _continue_btn != null and is_instance_valid(_continue_btn) and _continue_btn.visible and not _continue_btn.disabled:
		_continue_btn.grab_focus()
	elif _continue_btn != null and is_instance_valid(_continue_btn):
		_continue_btn.grab_focus()

func _unhandled_input(event: InputEvent) -> void:
	if Engine.get_process_frames() <= _opened_frame:
		return
	if event.is_action_pressed("pause") or event.is_action_pressed("ui_cancel"):
		if _slots_panel != null and _slots_panel.visible:
			_slots_panel.visible = false
			if get_viewport() != null:
				get_viewport().set_input_as_handled()
			return
		close_menu()
		if get_viewport() != null:
			get_viewport().set_input_as_handled()

func close_menu(data: Dictionary = {}) -> void:
	closed.emit(data)

func _latest_slot() -> String:
	if Save.has_save(Save.AUTOSAVE_SLOT):
		return Save.AUTOSAVE_SLOT
	for sl: Dictionary in Save.list_slots():
		var id := str(sl.get("slot", ""))
		if id != "" and Save.has_save(id):
			return id
	return ""

func _main() -> Node:
	var mv: Variant = Game.main
	if mv != null and is_instance_valid(mv):
		return mv as Node
	return null

# --- build ------------------------------------------------------------------------------------

func _draw() -> void:
	# Deep galaxy backdrop with a subtle starfield and the Quiet's violet glow on the rim.
	var sz := size
	if sz.x < 10.0 or sz.y < 10.0:
		return
	draw_rect(Rect2(Vector2.ZERO, sz), Color(0.035, 0.026, 0.020, 1.0))
	# soft vertical gradient bands (warm ink horizon)
	for i in 12:
		var t := float(i) / 11.0
		draw_rect(Rect2(0.0, sz.y * t, sz.x, sz.y / 11.0 + 1.0), Color(0.045 + 0.035 * (1.0 - t), 0.032 + 0.022 * (1.0 - t), 0.024 + 0.014 * (1.0 - t), 0.5))
	var gs := Vector2(sz.x * 0.74, sz.y * 0.46)
	for k in 7:
		draw_circle(gs, 330.0 - float(k) * 42.0, Color(0.95, 0.62, 0.24, 0.012 + 0.006 * float(k)))
	# the Quiet: violet vortex on the right horizon
	var qp := Vector2(sz.x * 0.86, sz.y * 0.30)
	for k2 in 9:
		var rr := 70.0 + float(k2) * 34.0
		draw_arc(qp, rr, 0.0, TAU, 72, Color(0.56, 0.34, 0.88, 0.20 - 0.018 * float(k2)), 2.0, true)
	draw_circle(qp, 36.0, Color(0.04, 0.02, 0.08, 0.9))
	# deterministic star dust
	var rng := RandomNumberGenerator.new()
	rng.seed = 0x51A7F1E1
	for i in 220:
		var p := Vector2(rng.randf() * sz.x, rng.randf() * sz.y)
		var r := rng.randf_range(0.6, 1.8)
		var a := rng.randf_range(0.18, 0.70)
		var tint := [Color(1.0, 0.93, 0.80), Color(1.0, 0.82, 0.62), Color(0.92, 0.86, 0.74)][rng.randi_range(0, 2)] as Color
		draw_circle(p, r, Color(tint.r, tint.g, tint.b, a))
	# dormant Loom thread lines: faint amber/bone arcs
	for i3 in 5:
		var t3 := float(i3) / 4.0
		var a0 := -0.55 + t3 * 0.85
		var rad := sz.y * (0.9 + t3 * 0.55)
		draw_arc(Vector2(-sz.x * 0.05, sz.y * 0.95), rad, a0, a0 + 0.55, 48, Color(1.0, 0.702, 0.278, 0.055), 1.2, true)
		draw_arc(Vector2(-sz.x * 0.05, sz.y * 0.95), rad + 10.0, a0 + 0.05, a0 + 0.5, 48, Color(0.949, 0.918, 0.847, 0.04), 1.0, true)
	# bottom vignette
	draw_rect(Rect2(0.0, sz.y * 0.86, sz.x, sz.y * 0.14), Color(0.020, 0.014, 0.010, 0.62))

func _build() -> void:
	if _built:
		return
	_built = true
	var center := CenterContainer.new()
	center.name = "Center"
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)

	var col := VBoxContainer.new()
	col.name = "Column"
	col.custom_minimum_size = Vector2(640, 0)
	col.add_theme_constant_override("separation", 10)
	center.add_child(col)

	var tag := UiTheme.make_label("■  A QUIET GALAXY REMEMBERS  ■", 14, UiTheme.AMBER_DEEP)
	tag.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	col.add_child(tag)

	var title := UiTheme.make_label("QUIETLOOM", 86, UiTheme.TEXT)
	title.name = "Title"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_override("font", UiTheme.font(true))
	title.add_theme_color_override("font_shadow_color", Color(0.91, 0.58, 0.18, 0.42))
	title.add_theme_constant_override("shadow_offset_x", 0)
	title.add_theme_constant_override("shadow_offset_y", 4)
	col.add_child(title)

	var sub := UiTheme.make_label("Chart a seed-born galaxy.  Build.  Board.  Follow the signal the Lanternkeepers left burning.", 16, UiTheme.TEXT_DIM)
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	sub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	col.add_child(sub)

	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0, 18)
	col.add_child(gap)

	_main_panel = VBoxContainer.new()
	_main_panel.name = "MainPanel"
	_main_panel.add_theme_constant_override("separation", 8)
	col.add_child(_main_panel)

	_continue_btn = UiTheme.make_button("Continue", true)
	_continue_btn.name = "ContinueButton"
	_continue_btn.pressed.connect(_on_continue)
	var latest := _latest_slot()
	_continue_btn.disabled = latest == ""
	if latest != "":
		var summary := _slot_summary(latest)
		if summary != "" and summary != latest:
			_continue_btn.text = "Continue  (%s)" % summary
		else:
			_continue_btn.text = "Continue"
	_main_panel.add_child(_continue_btn)

	var new_btn := UiTheme.make_button("New Game")
	new_btn.name = "NewGameButton"
	new_btn.pressed.connect(_on_new_game_pressed)
	_main_panel.add_child(new_btn)

	# New-game options (seed / starting system) tucked under New Game.
	var opt_row := HBoxContainer.new()
	opt_row.name = "NewGameOptions"
	opt_row.add_theme_constant_override("separation", 8)
	_main_panel.add_child(opt_row)
	_seed_edit = LineEdit.new()
	_seed_edit.name = "SeedEdit"
	_seed_edit.placeholder_text = "Seed (blank = 20261215)"
	_seed_edit.custom_minimum_size = Vector2(280, 36)
	_seed_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_seed_edit.add_theme_font_size_override("font_size", 14)
	opt_row.add_child(_seed_edit)
	_system_edit = LineEdit.new()
	_system_edit.name = "SystemEdit"
	_system_edit.placeholder_text = "Start system id (blank = home)"
	_system_edit.custom_minimum_size = Vector2(220, 36)
	_system_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_system_edit.add_theme_font_size_override("font_size", 14)
	opt_row.add_child(_system_edit)

	var load_btn := UiTheme.make_button("Load Game")
	load_btn.name = "LoadButton"
	load_btn.pressed.connect(_on_load_pressed)
	_main_panel.add_child(load_btn)

	var settings_btn := UiTheme.make_button("Settings")
	settings_btn.name = "SettingsButton"
	settings_btn.pressed.connect(_on_settings)
	_main_panel.add_child(settings_btn)

	var bench_btn := UiTheme.make_button("Benchmark")
	bench_btn.name = "BenchmarkButton"
	bench_btn.pressed.connect(_on_benchmark)
	_main_panel.add_child(bench_btn)

	var quit_btn := UiTheme.make_button("Quit to Desktop")
	quit_btn.name = "QuitButton"
	quit_btn.add_theme_color_override("font_hover_color", Color(1.0, 0.86, 0.82, 1.0))
	quit_btn.add_theme_stylebox_override("hover", UiTheme.button_style(UiTheme.RED_DIM, Color(UiTheme.RED.r, UiTheme.RED.g, UiTheme.RED.b, 0.9), 1))
	quit_btn.add_theme_stylebox_override("pressed", UiTheme.button_style(Color(0.19, 0.06, 0.05, 0.98), UiTheme.RED, 2))
	quit_btn.pressed.connect(func() -> void: get_tree().quit())
	_main_panel.add_child(quit_btn)

	_notice = UiTheme.make_label("", 14, UiTheme.AMBER)
	_notice.name = "Notice"
	_notice.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_notice.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_main_panel.add_child(_notice)

	# Load-game slot list (hidden until "Load Game" is pressed).
	_slots_panel = PanelContainer.new()
	_slots_panel.name = "SlotsPanel"
	_slots_panel.visible = false
	_slots_panel.add_theme_stylebox_override("panel", UiTheme.panel_style(UiTheme.BG_DEEP, UiTheme.BORDER, 1, 1))
	_main_panel.add_child(_slots_panel)
	var sm := MarginContainer.new()
	sm.add_theme_constant_override("margin_left", 16)
	sm.add_theme_constant_override("margin_right", 16)
	sm.add_theme_constant_override("margin_top", 12)
	sm.add_theme_constant_override("margin_bottom", 12)
	_slots_panel.add_child(sm)
	_slots_list = VBoxContainer.new()
	_slots_list.name = "SlotsList"
	_slots_list.add_theme_constant_override("separation", 6)
	sm.add_child(_slots_list)

	var footer := UiTheme.make_label("WASD move  ·  LMB fire  ·  RMB aim  ·  F interact  ·  R scan  ·  J logbook  ·  I inventory  ·  M galaxy map  ·  T tactical  ·  Esc pause", 12, UiTheme.TEXT_FAINT)
	footer.name = "Footer"
	footer.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	footer.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	footer.offset_top = -34.0
	add_child(footer)
	queue_redraw()

func _slot_summary(slot: String) -> String:
	for sl: Dictionary in Save.list_slots():
		if str(sl.get("slot", "")) == slot:
			var meta_v: Variant = sl.get("meta", {})
			var reason := str((meta_v as Dictionary).get("reason", "")) if meta_v is Dictionary else ""
			var seed_s := str((meta_v as Dictionary).get("seed", "")) if meta_v is Dictionary else ""
			var when := float((meta_v as Dictionary).get("saved_unix", 0.0)) if meta_v is Dictionary else 0.0
			var ts := "" if when <= 0.0 else Time.get_datetime_string_from_unix_time(int(when), true)
			if ts != "":
				ts = ts.substr(11, 5)
			var bits: Array[String] = []
			if ts != "":
				bits.append(ts)
			if seed_s != "":
				bits.append("seed " + seed_s)
			if reason != "":
				bits.append(reason)
			return ", ".join(bits)
	return slot

func _on_load_pressed() -> void:
	_slots_panel.visible = not _slots_panel.visible
	if not _slots_panel.visible:
		return
	_rebuild_slots()

func _rebuild_slots() -> void:
	for ch: Node in _slots_list.get_children():
		ch.queue_free()
	var slots: Array = Save.list_slots()
	if slots.is_empty():
		_slots_list.add_child(UiTheme.make_label("No saves yet. Start a New Game; the game autosaves at stations and warps.", 14, UiTheme.TEXT_DIM))
		return
	for sl_v: Variant in slots:
		var sl: Dictionary = sl_v
		var slot := str(sl.get("slot", ""))
		var meta_v: Variant = sl.get("meta", {})
		var meta: Dictionary = meta_v if meta_v is Dictionary else {}
		var label := "%s   —   seed %s, %s" % [slot.capitalize(), str(meta.get("seed", "?")), str(meta.get("reason", "save"))]
		var b := UiTheme.make_button(label)
		b.custom_minimum_size = Vector2(0, 40)
		b.add_theme_font_size_override("font_size", 16)
		var slot_cap := slot
		b.pressed.connect(func() -> void: _load_slot(slot_cap))
		_slots_list.add_child(b)

func _load_slot(slot: String) -> void:
	if _loading:
		return
	if not Save.has_save(slot):
		_notice.text = "That save no longer exists."
		return
	_loading = true
	# Leave the menu first so the tree is not paused while the save is applied.
	close_menu({"action": "load", "slot": slot})

func _on_continue() -> void:
	var sl := _latest_slot()
	if sl == "":
		_notice.text = "No save to continue. Start a New Game."
		return
	_load_slot(sl)

func _on_new_game_pressed() -> void:
	if _loading:
		return
	var m := _main()
	if m == null or not m.has_method("new_game"):
		_notice.text = "New Game is only available in the galaxy campaign."
		return
	var seed_v := 0
	var stext := _seed_edit.text.strip_edges() if _seed_edit != null else ""
	if stext != "":
		if not stext.is_valid_int():
			_notice.text = "Seed must be a whole number (or blank for the default galaxy)."
			return
		seed_v = int(stext)
	var sid := -1
	var stext2 := _system_edit.text.strip_edges() if _system_edit != null else ""
	if stext2 != "":
		if not stext2.is_valid_int():
			_notice.text = "Start system must be a whole number (or blank for home)."
			return
		sid = int(stext2)
	_loading = true
	close_menu({"action": "new_game", "seed": seed_v if seed_v != 0 else Galaxy.DEFAULT_SEED, "system": sid})

func _on_settings() -> void:
	if Game.ui != null and is_instance_valid(Game.ui) and Game.ui.has_method("open"):
		Game.ui.open("settings")

func _on_benchmark() -> void:
	close_menu({"action": "benchmark"})
