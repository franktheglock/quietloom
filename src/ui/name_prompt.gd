class_name NamePrompt
extends Control
## Small centered modal for naming a new discovery. Pre-filled with the generated name,
## 28-character limit, "Keep name" / "Confirm" (Enter confirms, Esc keeps). Pauses the world
## while open (process_mode ALWAYS) and restores the previous pause state when it closes.
##
## Usage:
##   var np := NamePrompt.new()
##   np.configure(entry_id, generated_name, discoveries)
##   host.add_child(np)
## Signals: confirmed(text), cancelled(), closed().

signal confirmed(text: String)
signal cancelled()
signal closed()

const PANEL_W := 640.0
const MAX_LEN := 28

var discovery_id: String = ""
var generated_name: String = ""
var discoveries: Discoveries = null

var field: LineEdit = null
var counter: Label = null
var confirm_button: Button = null
var keep_button: Button = null

var _prev_paused: bool = false
var _did_pause: bool = false
var _done: bool = false
var _panel: PanelContainer = null

func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = true
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_ALL

func configure(p_id: String, p_generated: String, p_discoveries: Discoveries) -> void:
	discovery_id = p_id
	generated_name = p_generated
	discoveries = p_discoveries

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	theme = UiTheme.make_theme()
	if generated_name == "" and discoveries != null:
		generated_name = str(discoveries.entry(discovery_id).get("name", "Unknown"))
	_build_ui()
	_pause_world()
	if field != null:
		field.grab_focus.call_deferred()

func _exit_tree() -> void:
	if _did_pause and is_inside_tree():
		get_tree().paused = _prev_paused
		_did_pause = false

func _pause_world() -> void:
	if not is_inside_tree():
		return
	var tree := get_tree()
	if tree == null:
		return
	_prev_paused = tree.paused
	if not _prev_paused:
		tree.paused = true
		_did_pause = true

func _build_ui() -> void:
	# Dim backdrop.
	var dim := ColorRect.new()
	dim.name = "Dim"
	dim.color = Color(0.01, 0.018, 0.03, 0.72)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(dim)
	var center := CenterContainer.new()
	center.name = "Center"
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)
	_panel = PanelContainer.new()
	_panel.name = "Panel"
	_panel.custom_minimum_size = Vector2(PANEL_W, 0.0)
	_panel.add_theme_stylebox_override("panel", UiTheme.panel_style(Color(0.030, 0.055, 0.080, 0.98), UiTheme.TEAL_SOFT, 12, 1))
	center.add_child(_panel)
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 28)
	margin.add_theme_constant_override("margin_right", 28)
	margin.add_theme_constant_override("margin_top", 22)
	margin.add_theme_constant_override("margin_bottom", 22)
	_panel.add_child(margin)
	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 10)
	margin.add_child(vbox)
	# Header row: amber diamond + caps label.
	var head_row := HBoxContainer.new()
	head_row.add_theme_constant_override("separation", 10)
	vbox.add_child(head_row)
	var gem := ColorRect.new()
	gem.custom_minimum_size = Vector2(10, 10)
	gem.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	gem.color = UiTheme.AMBER
	head_row.add_child(gem)
	var head := UiTheme.make_label("NEW DISCOVERY LOGGED", 14, UiTheme.AMBER)
	head_row.add_child(head)
	var spacer_h := Control.new()
	spacer_h.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head_row.add_child(spacer_h)
	var kind_l := UiTheme.make_label("SURVEY LOG", 12, UiTheme.TEXT_FAINT)
	head_row.add_child(kind_l)
	vbox.add_child(UiTheme.make_label("You discovered:", 17, UiTheme.TEXT_DIM))
	var gen := UiTheme.make_label(generated_name, 30, UiTheme.TEAL)
	gen.name = "GeneratedName"
	gen.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	gen.custom_minimum_size = Vector2(PANEL_W - 56.0, 0.0)
	vbox.add_child(gen)
	vbox.add_child(UiTheme.make_label("Keep it or name it yourself.", 16, UiTheme.TEXT_DIM))
	var field_row := HBoxContainer.new()
	field_row.add_theme_constant_override("separation", 12)
	vbox.add_child(field_row)
	field = LineEdit.new()
	field.name = "NameField"
	field.text = generated_name
	field.max_length = MAX_LEN
	field.placeholder_text = "Enter a name"
	field.custom_minimum_size = Vector2(0, 50)
	field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	field.add_theme_font_size_override("font_size", 22)
	field.add_theme_color_override("font_color", UiTheme.TEXT)
	field.add_theme_color_override("font_placeholder_color", UiTheme.TEXT_FAINT)
	field.add_theme_stylebox_override("normal", UiTheme.button_style(Color(0.02, 0.038, 0.058, 0.96), Color(UiTheme.BORDER.r, UiTheme.BORDER.g, UiTheme.BORDER.b, 0.55), 1, 14.0, 8.0))
	field.add_theme_stylebox_override("focus", UiTheme.button_style(Color(0.03, 0.055, 0.075, 0.98), UiTheme.TEAL, 2, 14.0, 8.0))
	field.add_theme_stylebox_override("read_only", UiTheme.button_style(Color(0.02, 0.038, 0.058, 0.96), Color(UiTheme.BORDER.r, UiTheme.BORDER.g, UiTheme.BORDER.b, 0.3), 1, 14.0, 8.0))
	field.text_changed.connect(_on_text_changed)
	field.text_submitted.connect(_on_text_submitted)
	field_row.add_child(field)
	counter = UiTheme.make_label("%d / %d" % [generated_name.length(), MAX_LEN], 15, UiTheme.TEXT_DIM)
	counter.custom_minimum_size = Vector2(58, 0)
	counter.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	field_row.add_child(counter)
	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0, 4)
	vbox.add_child(gap)
	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 12)
	buttons.alignment = BoxContainer.ALIGNMENT_END
	vbox.add_child(buttons)
	keep_button = Button.new()
	keep_button.name = "KeepButton"
	keep_button.text = "Keep name"
	keep_button.focus_mode = Control.FOCUS_ALL
	keep_button.custom_minimum_size = Vector2(168, 46)
	keep_button.add_theme_font_size_override("font_size", 18)
	keep_button.pressed.connect(keep)
	buttons.add_child(keep_button)
	confirm_button = UiTheme.make_button("Confirm", true)
	confirm_button.name = "ConfirmButton"
	confirm_button.alignment = HORIZONTAL_ALIGNMENT_CENTER
	confirm_button.focus_mode = Control.FOCUS_ALL
	confirm_button.custom_minimum_size = Vector2(168, 46)
	confirm_button.add_theme_font_size_override("font_size", 18)
	confirm_button.pressed.connect(_confirm)
	buttons.add_child(confirm_button)
	var tip := UiTheme.make_label("Enter  Confirm     Esc  Keep generated name", 13, UiTheme.TEXT_FAINT)
	tip.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	vbox.add_child(tip)
	_on_text_changed(generated_name)

func _on_text_changed(new_text: String) -> void:
	if counter != null:
		counter.text = "%d / %d" % [new_text.length(), MAX_LEN]
		counter.add_theme_color_override("font_color", UiTheme.AMBER if new_text.length() >= MAX_LEN else UiTheme.TEXT_DIM)

func _on_text_submitted(_text: String) -> void:
	_confirm()

func _input(event: InputEvent) -> void:
	if _done:
		return
	if event is InputEventKey:
		var k := event as InputEventKey
		if k.pressed and not k.echo and (k.keycode == KEY_ESCAPE or k.physical_keycode == KEY_ESCAPE):
			if get_viewport() != null:
				get_viewport().set_input_as_handled()
			keep()

func _confirm() -> void:
	if _done:
		return
	var raw := field.text if field != null else generated_name
	var cleaned := Discoveries.clean_name(raw)
	var final_name := generated_name
	if discoveries != null and discovery_id != "":
		var to_apply := cleaned if cleaned != "" else generated_name
		if discoveries.rename(discovery_id, to_apply):
			var e := discoveries.entry(discovery_id)
			if not e.is_empty():
				final_name = str(e.get("name", to_apply))
			else:
				final_name = to_apply
	else:
		if cleaned != "":
			final_name = cleaned
	_finish(true, final_name)

func keep() -> void:
	if _done:
		return
	_finish(false, generated_name)

## Programmatic confirm (tests / tools): behaves exactly like pressing Confirm with `text`.
func confirm_with(text: String) -> void:
	if _done:
		return
	if field != null:
		field.text = text
		_on_text_changed(text)
	_confirm()

func _finish(was_confirmed: bool, final_name: String) -> void:
	if _done:
		return
	_done = true
	if _did_pause and is_inside_tree():
		get_tree().paused = _prev_paused
		_did_pause = false
	if was_confirmed:
		confirmed.emit(final_name)
	else:
		cancelled.emit()
	closed.emit()
	queue_free()
