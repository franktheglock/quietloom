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
# Layout: the whole screen is a warm amber CRT showing a live feed of the Loom (lantern lattice,
# drifting dust, the Quiet eating lanterns on the right). On the left, the title flickers on and the
# rows follow. One row is lit at a time, with a block cursor blinking beside it. No other text.

const FEED_SIZE := Vector2i(640, 360)
const ROW_FONT := 34

var _feed: SubViewport = null
var _backdrop: TextureRect = null
var _tube_mat: ShaderMaterial = null
var _cursor: ColorRect = null
var _anim_t: float = 0.0
var _rows: Array[Control] = []

func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.010, 0.008, 0.006, 1.0))

func _process(delta: float) -> void:
	_anim_t += delta
	var mot := UiTheme.motion()
	# Blinking block cursor beside the lit row.
	if _cursor != null:
		var fo := get_viewport().gui_get_focus_owner() if get_viewport() != null else null
		var show_c := fo is Button and _main_panel != null and _main_panel.is_ancestor_of(fo) and (fo as Control).is_visible_in_tree()
		if show_c:
			var r := (fo as Control).get_global_rect()
			_cursor.global_position = Vector2(r.position.x - 26.0, r.position.y + (r.size.y - _cursor.size.y) * 0.5)
			_cursor.visible = mot <= 0.0 or fmod(_anim_t, 1.06) < 0.62
		else:
			_cursor.visible = false

func _build_backdrop() -> void:
	_feed = SubViewport.new()
	_feed.name = "LoomFeed"
	_feed.size = FEED_SIZE
	_feed.disable_3d = true
	_feed.transparent_bg = false
	_feed.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_feed.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(_feed)
	var field := ColorRect.new()
	field.name = "LoomField"
	field.size = Vector2(FEED_SIZE)
	field.color = Color.WHITE
	var fmat := UiTheme.crt_material(UiTheme.SHADER_LOOM_FIELD)
	if fmat != null:
		field.material = fmat
	else:
		field.color = Color(0.03, 0.02, 0.015, 1.0)
	_feed.add_child(field)

	_backdrop = TextureRect.new()
	_backdrop.name = "Backdrop"
	_backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_backdrop.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_backdrop.stretch_mode = TextureRect.STRETCH_SCALE
	_backdrop.texture = _feed.get_texture()
	_backdrop.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	if UiTheme.crt_on():
		_tube_mat = UiTheme.crt_material(UiTheme.SHADER_CRT_TUBE, {
			"src_tex": _feed.get_texture(), "curvature": 0.085, "glow": 0.7, "vignette": 0.7,
			"scan_strength": 0.5, "aberration": 0.0022, "brightness": 1.08})
		if _tube_mat != null:
			_backdrop.material = _tube_mat
	add_child(_backdrop)
	_backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

func _style_row(b: Button) -> void:
	UiTheme.style_menu_row(b, ROW_FONT)
	_rows.append(b)

func _prompt_edit(edit: LineEdit, placeholder: String) -> void:
	edit.placeholder_text = placeholder
	edit.add_theme_font_override("font", UiTheme.font(false))
	edit.add_theme_font_size_override("font_size", 15)
	var sb := UiTheme.row_style(Color(0.03, 0.022, 0.016, 0.55), Color(UiTheme.AMBER.r, UiTheme.AMBER.g, UiTheme.AMBER.b, 0.30), 0, 1, 10.0, 5.0)
	var sbf := UiTheme.row_style(Color(0.06, 0.045, 0.03, 0.8), UiTheme.AMBER, 0, 2, 10.0, 5.0)
	edit.add_theme_stylebox_override("normal", sb)
	edit.add_theme_stylebox_override("focus", sbf)

func _build() -> void:
	if _built:
		return
	_built = true
	_build_backdrop()

	var center := MarginContainer.new()
	center.name = "Center"
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	center.add_theme_constant_override("margin_left", 168)
	center.add_theme_constant_override("margin_top", 70)
	center.add_theme_constant_override("margin_bottom", 70)
	add_child(center)
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var col := VBoxContainer.new()
	col.name = "Column"
	col.custom_minimum_size = Vector2(600, 0)
	col.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	col.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	col.add_theme_constant_override("separation", 6)
	center.add_child(col)

	var title := UiTheme.make_title("QUIETLOOM", 156, Color(1.0, 0.83, 0.58, 1.0))
	title.name = "Title"
	title.add_theme_constant_override("line_spacing", -18)
	col.add_child(title)

	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0, 26)
	col.add_child(gap)

	_main_panel = VBoxContainer.new()
	_main_panel.name = "MainPanel"
	_main_panel.custom_minimum_size = Vector2(560, 0)
	_main_panel.add_theme_constant_override("separation", 4)
	col.add_child(_main_panel)

	_continue_btn = UiTheme.make_button("CONTINUE", true)
	_continue_btn.name = "ContinueButton"
	_continue_btn.pressed.connect(_on_continue)
	var latest := _latest_slot()
	_continue_btn.disabled = latest == ""
	if latest != "":
		var summary := _slot_summary(latest)
		if summary != "" and summary != latest:
			_continue_btn.text = "CONTINUE   %s" % summary
	_style_row(_continue_btn)
	_main_panel.add_child(_continue_btn)

	var new_btn := UiTheme.make_button("NEW GAME")
	new_btn.name = "NewGameButton"
	new_btn.pressed.connect(_on_new_game_pressed)
	_style_row(new_btn)
	_main_panel.add_child(new_btn)

	# New-game options (seed / starting system) as terminal prompts tucked under New Game.
	var opt_row := HBoxContainer.new()
	opt_row.name = "NewGameOptions"
	opt_row.add_theme_constant_override("separation", 10)
	_main_panel.add_child(opt_row)
	var indent := Control.new()
	indent.custom_minimum_size = Vector2(18, 0)
	opt_row.add_child(indent)
	_seed_edit = LineEdit.new()
	_seed_edit.name = "SeedEdit"
	_prompt_edit(_seed_edit, "seed > %d" % Galaxy.DEFAULT_SEED)
	_seed_edit.custom_minimum_size = Vector2(250, 32)
	_seed_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	opt_row.add_child(_seed_edit)
	_system_edit = LineEdit.new()
	_system_edit.name = "SystemEdit"
	_prompt_edit(_system_edit, "start system > home")
	_system_edit.custom_minimum_size = Vector2(220, 32)
	_system_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	opt_row.add_child(_system_edit)
	_rows.append(opt_row)

	var load_btn := UiTheme.make_button("LOAD GAME")
	load_btn.name = "LoadButton"
	load_btn.pressed.connect(_on_load_pressed)
	_style_row(load_btn)
	_main_panel.add_child(load_btn)

	var settings_btn := UiTheme.make_button("SETTINGS")
	settings_btn.name = "SettingsButton"
	settings_btn.pressed.connect(_on_settings)
	_style_row(settings_btn)
	_main_panel.add_child(settings_btn)

	var bench_btn := UiTheme.make_button("BENCHMARK")
	bench_btn.name = "BenchmarkButton"
	bench_btn.pressed.connect(_on_benchmark)
	_style_row(bench_btn)
	_main_panel.add_child(bench_btn)

	var quit_btn := UiTheme.make_button("QUIT TO DESKTOP")
	quit_btn.name = "QuitButton"
	quit_btn.pressed.connect(func() -> void: get_tree().quit())
	_style_row(quit_btn)
	UiTheme.make_danger(quit_btn)
	_main_panel.add_child(quit_btn)

	_notice = UiTheme.make_label("", 14, UiTheme.AMBER)
	_notice.name = "Notice"
	_notice.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_main_panel.add_child(_notice)

	# Load-game slot list (hidden until "Load Game" is pressed).
	_slots_panel = PanelContainer.new()
	_slots_panel.name = "SlotsPanel"
	_slots_panel.visible = false
	_slots_panel.add_theme_stylebox_override("panel", UiTheme.panel_style(Color(0.035, 0.027, 0.020, 0.92), UiTheme.BORDER, 0, 1))
	UiTheme.decorate(_slots_panel)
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

	_cursor = ColorRect.new()
	_cursor.name = "Cursor"
	_cursor.color = UiTheme.AMBER
	_cursor.size = Vector2(12, 30)
	_cursor.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_cursor.visible = false
	add_child(_cursor)

	UiTheme.add_scan_overlay(self, 0.10)
	_play_boot(title)
	queue_redraw()

## Tube warm-up, boot log typing, title flicker-on and staggered rows. Skipped with reduce motion.
func _play_boot(title: Label) -> void:
	if UiTheme.motion() <= 0.0:
		return
	if _tube_mat != null:
		_tube_mat.set_shader_parameter("power_on", 0.0)
	var tw := create_tween()
	tw.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	if _tube_mat != null:
		tw.tween_method(func(v: float) -> void: _tube_mat.set_shader_parameter("power_on", v), 0.0, 1.0, 0.55).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
	title.modulate.a = 0.0
	for a: float in [0.9, 0.1, 0.7, 0.25, 1.0]:
		tw.tween_property(title, "modulate:a", a, 0.045)
	var rows_tw := create_tween()
	rows_tw.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	rows_tw.set_parallel(true)
	var delay := 0.7
	for r: Control in _rows:
		r.modulate.a = 0.0
		rows_tw.tween_property(r, "modulate:a", 1.0, 0.16).set_delay(delay)
		delay += 0.05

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
		var label := "%s   seed %s  ·  %s" % [slot.to_upper(), str(meta.get("seed", "?")), str(meta.get("reason", "save"))]
		var b := UiTheme.make_button(label)
		b.custom_minimum_size = Vector2(0, 36)
		b.add_theme_font_size_override("font_size", 15)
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
