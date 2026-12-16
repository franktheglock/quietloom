class_name BuilderValidationPanel
extends PanelContainer
## Validation list (right column): errors in red, warnings in amber; clicking an entry
## centres the canvas on the offending part.

signal entry_clicked(cell: Vector2i)

var _list: VBoxContainer
var _scroll: ScrollContainer
var _summary: Label

func _init() -> void:
	name = "ValidationPanel"
	add_theme_stylebox_override("panel", BuilderTheme.panel_box(BuilderTheme.BG_PANEL, BuilderTheme.BORDER, 6, 12))
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var root := VBoxContainer.new()
	root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.add_theme_constant_override("separation", 6)
	add_child(root)
	var header := HBoxContainer.new()
	header.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.add_child(header)
	var title := Label.new()
	title.text = "VALIDATION"
	title.add_theme_color_override("font_color", BuilderTheme.ACCENT)
	title.add_theme_font_size_override("font_size", 14)
	header.add_child(title)
	var sp := Control.new()
	sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(sp)
	_summary = Label.new()
	_summary.name = "ValidationSummary"
	_summary.add_theme_font_size_override("font_size", 12)
	header.add_child(_summary)
	_scroll = ScrollContainer.new()
	_scroll.name = "ValidationScroll"
	_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	root.add_child(_scroll)
	_list = VBoxContainer.new()
	_list.name = "ValidationList"
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override("separation", 3)
	_scroll.add_child(_list)

func _clear_list() -> void:
	for c: Node in _list.get_children():
		_list.remove_child(c)
		c.queue_free()

func update_validation(v: Dictionary) -> void:
	_clear_list()
	var items: Array = v.get("items", [])
	var n_err := int((v.get("errors", []) as Array).size())
	var n_warn := int((v.get("warnings", []) as Array).size())
	if n_err > 0:
		_summary.text = "%d error%s" % [n_err, "" if n_err == 1 else "s"]
		if n_warn > 0:
			_summary.text += ", %d warning%s" % [n_warn, "" if n_warn == 1 else "s"]
		_summary.add_theme_color_override("font_color", BuilderTheme.RED)
	elif n_warn > 0:
		_summary.text = "%d warning%s" % [n_warn, "" if n_warn == 1 else "s"]
		_summary.add_theme_color_override("font_color", BuilderTheme.AMBER)
	else:
		_summary.text = "OK"
		_summary.add_theme_color_override("font_color", BuilderTheme.GREEN)
	if items.is_empty():
		var ok_lbl := Label.new()
		ok_lbl.name = "ValidationOK"
		ok_lbl.text = "All checks passed."
		ok_lbl.add_theme_color_override("font_color", BuilderTheme.GREEN)
		ok_lbl.add_theme_font_size_override("font_size", 13)
		_list.add_child(ok_lbl)
		_scroll.custom_minimum_size = Vector2(0, 22)
		return
	var font: Font = get_theme_default_font()
	for item_v: Variant in items:
		if not (item_v is Dictionary):
			continue
		var it: Dictionary = item_v
		var sev := str(it.get("severity", "warning"))
		var text := str(it.get("text", ""))
		var cell_v: Variant = it.get("cell")
		var clickable := cell_v != null
		var btn := Button.new()
		btn.name = "ValidationItem"
		btn.text = ("▸ " if clickable else "• ") + text
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		btn.focus_mode = Control.FOCUS_NONE
		btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if clickable else Control.CURSOR_ARROW
		btn.clip_text = false
		# Buttons with autowrap do not report their wrapped height before layout, so compute it
		# ourselves from the fixed right-column width; otherwise multi-line warnings get clipped.
		if font != null:
			var wrapped_h := font.get_multiline_string_size(btn.text, HORIZONTAL_ALIGNMENT_LEFT, 360.0, 13).y
			btn.custom_minimum_size.y = maxf(26.0, ceilf(wrapped_h) + 14.0)
		var col := BuilderTheme.RED if sev == "error" else BuilderTheme.AMBER
		btn.add_theme_color_override("font_color", col)
		btn.add_theme_color_override("font_hover_color", col.lightened(0.3))
		btn.add_theme_color_override("font_pressed_color", col.lightened(0.45))
		btn.add_theme_color_override("font_focus_color", col)
		btn.add_theme_font_size_override("font_size", 13)
		var normal_bg := Color(0.38, 0.13, 0.15, 0.25) if sev == "error" else Color(0.4, 0.3, 0.1, 0.22)
		btn.add_theme_stylebox_override("normal", BuilderTheme.box(normal_bg, Color(col, 0.25), 1, 4, 7, 4))
		btn.add_theme_stylebox_override("hover", BuilderTheme.box(Color(col, 0.2), col, 1, 4, 7, 4))
		btn.add_theme_stylebox_override("pressed", BuilderTheme.box(Color(col, 0.3), col, 1, 4, 7, 4))
		btn.add_theme_stylebox_override("focus", BuilderTheme.box(Color(0, 0, 0, 0), col, 1, 4, 7, 4))
		btn.add_theme_stylebox_override("disabled", BuilderTheme.box(normal_bg, Color(col, 0.25), 1, 4, 7, 4))
		if clickable:
			var cell: Vector2i = cell_v
			btn.pressed.connect(func() -> void: entry_clicked.emit(cell))
		_list.add_child(btn)
	# Size the scroll area to its content (capped so stats/inspector stay visible).
	var content_h := 0.0
	for c2: Node in _list.get_children():
		if c2 is Control:
			var cc := c2 as Control
			content_h += maxf(cc.get_combined_minimum_size().y, cc.custom_minimum_size.y) + 3.0
	_scroll.custom_minimum_size = Vector2(0, clampf(content_h, 24.0, 150.0))
