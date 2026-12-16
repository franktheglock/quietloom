class_name BuilderTabButton
extends Button
## Compact category tab: category icon (Art.icon("cat_<cat>")) above a 3-letter code.

var cat_key: String = ""
var cat_label: String = ""
var code: String = "ALL"
var active: bool = false

func _init() -> void:
	focus_mode = Control.FOCUS_NONE
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	custom_minimum_size = Vector2(44, 40)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL

func configure(key: String, label: String, short_code: String) -> void:
	cat_key = key
	cat_label = label
	code = short_code
	_restyle()

func set_active(on: bool) -> void:
	if active == on:
		return
	active = on
	_restyle()
	queue_redraw()

func _restyle() -> void:
	var bg := Color(0.063, 0.086, 0.125, 0.85)
	var border := Color(0.14, 0.2, 0.28, 0.9)
	if active:
		bg = Color(0.09, 0.27, 0.26, 0.95)
		border = BuilderTheme.ACCENT
	add_theme_stylebox_override("normal", BuilderTheme.box(bg, border, 2 if active else 1, 4, 0, 0))
	add_theme_stylebox_override("hover", BuilderTheme.box(bg.lightened(0.08), BuilderTheme.ACCENT_HOVER, 1, 4, 0, 0))
	add_theme_stylebox_override("pressed", BuilderTheme.box(bg.lightened(0.12), BuilderTheme.ACCENT, 2, 4, 0, 0))
	add_theme_stylebox_override("focus", BuilderTheme.box(Color(0, 0, 0, 0), BuilderTheme.ACCENT, 1, 4, 0, 0))

func _draw() -> void:
	var font: Font = get_theme_default_font()
	var icon_name := "cat_" + cat_key if cat_key != "" else "cat_all"
	var tex: Texture2D = Art.icon(icon_name)
	if tex != null:
		var isz := 16.0
		var irect := Rect2((size.x - isz) * 0.5, 3.0, isz, isz)
		draw_texture_rect(tex, irect, false, Color(1, 1, 1, 1.0 if active else 0.72))
	if font != null:
		var tw := font.get_string_size(code, HORIZONTAL_ALIGNMENT_LEFT, -1, 9).x
		var col := Color(0.85, 1.0, 0.97) if active else Color(0.55, 0.64, 0.73)
		draw_string(font, Vector2((size.x - tw) * 0.5, size.y - 4.0), code, HORIZONTAL_ALIGNMENT_LEFT, -1, 9, col)
