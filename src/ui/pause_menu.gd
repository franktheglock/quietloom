class_name PauseMenu
extends Control
## Pause menu screen, opened through the ScreenManager as "pause". Pauses the world while open.
## Resume, Open Builder (free editing of the current ship), Controls (live bindings from Keys),
## Quit to Desktop.

signal closed(data: Dictionary)

var pause_world: bool = true
var _args: Dictionary = {}
var _opened_frame: int = -1
var _built: bool = false
var _main_col: VBoxContainer = null
var _controls_panel: PanelContainer = null
var _controls_list: VBoxContainer = null
var _controls_btn: Button = null
var _resume_btn: Button = null
var _notice: Label = null
var _bindings_shown: bool = false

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
	if _resume_btn != null and is_instance_valid(_resume_btn) and _resume_btn.is_inside_tree():
		_resume_btn.grab_focus()

# --- input ----------------------------------------------------------------------------------

func _unhandled_input(event: InputEvent) -> void:
	if Engine.get_process_frames() <= _opened_frame:
		return
	if event.is_action_pressed("pause") or event.is_action_pressed("ui_cancel"):
		if get_viewport() != null:
			get_viewport().set_input_as_handled()
		_resume()

# --- build ----------------------------------------------------------------------------------

func _build() -> void:
	if _built:
		return
	_built = true

	UiTheme.add_crt_backdrop(self)

	var center := MarginContainer.new()
	center.name = "Center"
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	center.add_theme_constant_override("margin_left", 168)
	center.add_theme_constant_override("margin_top", 60)
	center.add_theme_constant_override("margin_bottom", 60)
	add_child(center)
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var panel := PanelContainer.new()
	panel.name = "Panel"
	panel.custom_minimum_size = Vector2(560, 0)
	panel.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	panel.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	center.add_child(panel)

	_main_col = VBoxContainer.new()
	_main_col.name = "Column"
	_main_col.add_theme_constant_override("separation", 4)
	panel.add_child(_main_col)

	# Header
	var title := UiTheme.make_title("PAUSED", 112, Color(1.0, 0.83, 0.58, 1.0))
	title.add_theme_constant_override("line_spacing", -12)
	_main_col.add_child(title)

	var ship_name := "No ship"
	if Game.player != null and is_instance_valid(Game.player):
		var v: Variant = Game.player.vessel
		if v != null and is_instance_valid(v) and v is Vessel:
			var d: ShipDesign = (v as Vessel).design
			if d != null:
				ship_name = d.name
	var subtitle := UiTheme.make_label("%s  ·  free flight suspended" % ship_name, 16, UiTheme.TEXT_DIM)
	_main_col.add_child(subtitle)

	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0, 22)
	_main_col.add_child(gap)

	# Buttons
	_resume_btn = UiTheme.make_button("RESUME", true)
	_resume_btn.name = "ResumeButton"
	_resume_btn.pressed.connect(_resume)
	UiTheme.style_menu_row(_resume_btn, 32, 44)
	_main_col.add_child(_resume_btn)

	var builder_btn := UiTheme.make_button("OPEN BUILDER")
	builder_btn.name = "BuilderButton"
	builder_btn.pressed.connect(_on_builder_pressed)
	UiTheme.style_menu_row(builder_btn, 32, 44)
	_main_col.add_child(builder_btn)

	_controls_btn = UiTheme.make_button("CONTROLS")
	_controls_btn.name = "ControlsButton"
	_controls_btn.pressed.connect(_on_controls_pressed)
	UiTheme.style_menu_row(_controls_btn, 32, 44)
	_main_col.add_child(_controls_btn)

	var settings_btn := UiTheme.make_button("SETTINGS")
	settings_btn.name = "SettingsButton"
	settings_btn.pressed.connect(_on_settings_pressed)
	UiTheme.style_menu_row(settings_btn, 32, 44)
	_main_col.add_child(settings_btn)

	var bench_btn := UiTheme.make_button("BENCHMARK")
	bench_btn.name = "BenchmarkButton"
	bench_btn.pressed.connect(_on_benchmark_pressed)
	UiTheme.style_menu_row(bench_btn, 32, 44)
	_main_col.add_child(bench_btn)

	var menu_btn := UiTheme.make_button("MAIN MENU")
	menu_btn.name = "MainMenuButton"
	menu_btn.pressed.connect(_on_main_menu_pressed)
	UiTheme.style_menu_row(menu_btn, 32, 44)
	_main_col.add_child(menu_btn)

	var quit_btn := UiTheme.make_button("QUIT TO DESKTOP")
	quit_btn.name = "QuitButton"
	UiTheme.make_danger(quit_btn)
	quit_btn.pressed.connect(_on_quit_pressed)
	UiTheme.style_menu_row(quit_btn, 32, 44)
	_main_col.add_child(quit_btn)

	_notice = UiTheme.make_label("", 15, UiTheme.AMBER)
	_notice.name = "Notice"
	_notice.visible = false
	_notice.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_main_col.add_child(_notice)

	# Controls panel (hidden until "Controls" is pressed)
	_controls_panel = PanelContainer.new()
	_controls_panel.name = "ControlsPanel"
	_controls_panel.visible = false
	_controls_panel.add_theme_stylebox_override("panel", UiTheme.panel_style(Color(0.035, 0.027, 0.020, 0.92), UiTheme.BORDER_SOFT, 0, 1))
	UiTheme.decorate(_controls_panel)
	_main_col.add_child(_controls_panel)

	var cm := MarginContainer.new()
	cm.add_theme_constant_override("margin_left", 16)
	cm.add_theme_constant_override("margin_right", 12)
	cm.add_theme_constant_override("margin_top", 12)
	cm.add_theme_constant_override("margin_bottom", 12)
	_controls_panel.add_child(cm)

	var ccol := VBoxContainer.new()
	ccol.add_theme_constant_override("separation", 8)
	cm.add_child(ccol)

	var chead := HBoxContainer.new()
	ccol.add_child(chead)
	var clabel := UiTheme.make_section_label("CURRENT BINDINGS", 13, UiTheme.AMBER)
	clabel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	chead.add_child(clabel)
	chead.add_child(UiTheme.make_label("rebindable in Settings", 12, UiTheme.TEXT_FAINT))

	var scroll := ScrollContainer.new()
	scroll.name = "BindingsScroll"
	scroll.custom_minimum_size = Vector2(0, 284)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	ccol.add_child(scroll)

	_controls_list = VBoxContainer.new()
	_controls_list.name = "Bindings"
	_controls_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_controls_list.add_theme_constant_override("separation", 2)
	scroll.add_child(_controls_list)

	var footer := Control.new()
	footer.custom_minimum_size = Vector2(0, 2)
	_main_col.add_child(footer)

	UiTheme.add_scan_overlay(self, 0.10)

func _rebuild_bindings() -> void:
	if _controls_list == null:
		return
	for c: Node in _controls_list.get_children():
		_controls_list.remove_child(c)
		c.queue_free()
	var actions: Array = Keys.actions()
	for action_v: Variant in actions:
		var action := str(action_v)
		var row := HBoxContainer.new()
		row.custom_minimum_size = Vector2(0, 24)
		row.add_theme_constant_override("separation", 12)
		var nm := UiTheme.make_label(UiTheme.action_label(action), 15, UiTheme.TEXT_DIM)
		nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		nm.clip_text = true
		row.add_child(nm)
		var key_lbl := UiTheme.make_label(Keys.label(action), 15, UiTheme.AMBER)
		key_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		key_lbl.custom_minimum_size = Vector2(110, 0)
		row.add_child(key_lbl)
		_controls_list.add_child(row)

# --- actions --------------------------------------------------------------------------------

func _resume() -> void:
	closed.emit({"action": "resume"})

func _on_settings_pressed() -> void:
	if Game.ui != null and is_instance_valid(Game.ui) and Game.ui.has_method("open"):
		Game.ui.open("settings")

func _on_benchmark_pressed() -> void:
	var ui: Variant = Game.ui
	if ui != null and is_instance_valid(ui) and (ui as Object).has_method("open"):
		(ui as Object).call_deferred("open", "benchmark", {"return_to": "pause"})
	closed.emit({"action": "benchmark"})

func _on_main_menu_pressed() -> void:
	var ui: Variant = Game.ui
	if ui != null and is_instance_valid(ui) and (ui as Object).has_method("open"):
		(ui as Object).call_deferred("open", "main_menu")
	closed.emit({"action": "main_menu"})

## Opens or closes the live bindings list (also used by the screenshot scenario).
func show_controls(on: bool = true) -> void:
	if _bindings_shown == on:
		return
	_on_controls_pressed()

func _on_controls_pressed() -> void:
	_bindings_shown = not _bindings_shown
	if _bindings_shown:
		_rebuild_bindings()
	_controls_panel.visible = _bindings_shown
	if _controls_btn != null:
		_controls_btn.text = "HIDE CONTROLS" if _bindings_shown else "CONTROLS"

func _on_builder_pressed() -> void:
	if Game.ui == null or not is_instance_valid(Game.ui) or Game.player == null or not is_instance_valid(Game.player):
		return
	if not Game.ui.has_screen("builder"):
		_show_notice("The ship builder is not available in this build.")
		return
	var v: Variant = Game.player.vessel
	if v == null or not is_instance_valid(v):
		_show_notice("No ship to edit.")
		return
	if Game.ui.is_open("pause"):
		Game.ui.close(self)
	Game.player.open_builder()

func _on_quit_pressed() -> void:
	get_tree().quit()

func _show_notice(text: String) -> void:
	if _notice == null:
		return
	_notice.text = text
	_notice.visible = true
