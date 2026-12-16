class_name EpilogueScreen
extends Control
## Mystery resolution / epilogue screen (ScreenManager name "epilogue"). Opens when the final
## signal trail step (the Loom Heart) completes; offers the two endings ("rekindle" / "quiet"),
## records the choice through LanguageManager.choose_mystery (emitting Ev "mystery_completed")
## and lets free play continue. Esc closes once the story is complete.

signal closed(data: Dictionary)

var pause_world: bool = true
var language: LanguageManager = null

var _opened_frame: int = -1
var _built: bool = false
var _body_lbl: Label = null
var _hint_lbl: Label = null
var _choice_row: HBoxContainer = null
var _rekindle_btn: Button = null
var _quiet_btn: Button = null
var _continue_btn: Button = null

func setup(args: Dictionary) -> void:
	var lv: Variant = args.get("language", null)
	if lv is LanguageManager:
		language = lv as LanguageManager

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	theme = UiTheme.make_theme()
	_opened_frame = Engine.get_process_frames()
	if language == null and Game.main != null and is_instance_valid(Game.main):
		var lv: Variant = (Game.main as Object).get("language")
		if lv is LanguageManager:
			language = lv as LanguageManager
	if language == null:
		language = LanguageManager.new(false)
	_build()
	refresh()
	focus.call_deferred()

func focus() -> void:
	if _continue_btn != null and is_instance_valid(_continue_btn) and _continue_btn.visible:
		_continue_btn.grab_focus()
	elif _rekindle_btn != null and is_instance_valid(_rekindle_btn) and _rekindle_btn.visible:
		_rekindle_btn.grab_focus()

func _input(event: InputEvent) -> void:
	if Engine.get_process_frames() <= _opened_frame:
		return
	if event.is_action_pressed("pause") or event.is_action_pressed("ui_cancel"):
		get_viewport().set_input_as_handled()
		_close()

func _unhandled_input(event: InputEvent) -> void:
	if Engine.get_process_frames() <= _opened_frame:
		return
	if event.is_action_pressed("pause") or event.is_action_pressed("ui_cancel"):
		get_viewport().set_input_as_handled()
		_close()

func _close() -> void:
	closed.emit({"action": "continue", "choice": language.mystery_choice if language != null else ""})

func _build() -> void:
	if _built:
		return
	_built = true
	var dim := ColorRect.new()
	dim.color = Color(UiTheme.DIM_OVERLAY.r, UiTheme.DIM_OVERLAY.g, UiTheme.DIM_OVERLAY.b, 0.84)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(900, 620)
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.add_theme_stylebox_override("panel", UiTheme.panel_style(UiTheme.BG_PANEL_SOLID, Color(UiTheme.AMBER.r, UiTheme.AMBER.g, UiTheme.AMBER.b, 0.70), 1, 2))
	center.add_child(panel)
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 44)
	margin.add_theme_constant_override("margin_right", 44)
	margin.add_theme_constant_override("margin_top", 36)
	margin.add_theme_constant_override("margin_bottom", 32)
	panel.add_child(margin)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 14)
	margin.add_child(col)
	col.add_child(UiTheme.make_label("■  QUIETLOOM  //  THE LOOM AND THE QUIET", 13, UiTheme.AMBER_DEEP))
	var title := UiTheme.make_label("EPILOGUE", 40, UiTheme.AMBER)
	title.add_theme_font_override("font", UiTheme.font(true))
	col.add_child(title)
	var sub := UiTheme.make_label("The last lighthouse turns at the rim. The thread is in your hand.", 17, UiTheme.TEXT_DIM)
	sub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	col.add_child(sub)
	_body_lbl = UiTheme.make_label("", 20, UiTheme.TEXT)
	_body_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_body_lbl.custom_minimum_size = Vector2(0, 190)
	col.add_child(_body_lbl)
	_hint_lbl = UiTheme.make_label("", 14, UiTheme.AMBER)
	_hint_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	col.add_child(_hint_lbl)
	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	col.add_child(spacer)
	_choice_row = HBoxContainer.new()
	_choice_row.add_theme_constant_override("separation", 14)
	col.add_child(_choice_row)
	_rekindle_btn = UiTheme.make_button("Rekindle the Loom", true)
	_rekindle_btn.name = "RekindleButton"
	_rekindle_btn.custom_minimum_size = Vector2(0, 56)
	_rekindle_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_rekindle_btn.alignment = HORIZONTAL_ALIGNMENT_CENTER
	_rekindle_btn.pressed.connect(_on_rekindle)
	_choice_row.add_child(_rekindle_btn)
	_quiet_btn = UiTheme.make_button("Let It Sleep Quietly", false)
	_quiet_btn.name = "QuietButton"
	_quiet_btn.custom_minimum_size = Vector2(0, 56)
	_quiet_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_quiet_btn.alignment = HORIZONTAL_ALIGNMENT_CENTER
	_quiet_btn.pressed.connect(_on_quiet)
	_choice_row.add_child(_quiet_btn)
	_continue_btn = UiTheme.make_button("Continue in Free Play", true)
	_continue_btn.name = "ContinueButton"
	_continue_btn.custom_minimum_size = Vector2(0, 54)
	_continue_btn.alignment = HORIZONTAL_ALIGNMENT_CENTER
	_continue_btn.pressed.connect(_on_continue)
	col.add_child(_continue_btn)

# --- refresh / actions ------------------------------------------------------------------------

func refresh() -> void:
	if not _built or language == null:
		return
	var prog := language.mystery_progress()
	var complete: bool = language.mystery_complete or bool(prog.get("is_complete", false))
	var choice: String = language.mystery_choice
	_body_lbl.text = language.epilogue_text(choice)
	var chosen := choice != ""
	_choice_row.visible = complete and not chosen
	_continue_btn.visible = chosen or not complete
	if not complete:
		_hint_lbl.text = "The signal trail is not complete yet — follow the clues in the Logbook and Decipher panels. Free play continues."
	elif chosen:
		_hint_lbl.text = "Choice recorded: %s.  Free play continues — the galaxy is yours to explore." % str(LanguageManager.CHOICE_LABELS.get(choice, choice))
	else:
		_hint_lbl.text = "Choose what the Loom becomes. Either choice is remembered in your save; free play continues afterwards."

func choose(choice: String) -> bool:
	if language == null:
		return false
	var ok := language.choose_mystery(choice)
	refresh()
	return ok

func _on_rekindle() -> void:
	choose("rekindle")

func _on_quiet() -> void:
	choose("quiet")

func _on_continue() -> void:
	_close()
