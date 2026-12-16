class_name BuilderPartButton
extends Button
## Palette entry: part sprite, name and cost drawn in one custom _draw (greyed out when locked).

var part_id: String = ""
var part_def: Dictionary = {}
var locked: bool = false
var lock_reason: String = ""
var selected: bool = false

func _init() -> void:
	focus_mode = Control.FOCUS_NONE
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	custom_minimum_size = Vector2(0, 48)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	clip_contents = true
	text = ""

func configure(def_id: String, def: Dictionary) -> void:
	part_id = def_id
	part_def = def
	_restyle()

func set_locked(on: bool, reason: String = "") -> void:
	if locked == on and lock_reason == reason:
		return
	locked = on
	lock_reason = reason
	_restyle()
	queue_redraw()

func set_selected(on: bool) -> void:
	if selected == on:
		return
	selected = on
	_restyle()
	queue_redraw()

func _restyle() -> void:
	var bg := Color(0.067, 0.092, 0.133, 0.88)
	var border := Color(0.14, 0.2, 0.28, 0.95)
	if selected:
		bg = Color(0.10, 0.2, 0.22, 0.95)
		border = BuilderTheme.ACCENT
	elif locked:
		bg = Color(0.05, 0.062, 0.08, 0.7)
		border = Color(0.1, 0.13, 0.17, 0.8)
	var hover_border := BuilderTheme.ACCENT_HOVER if not locked else Color(0.35, 0.3, 0.25, 0.8)
	add_theme_stylebox_override("normal", BuilderTheme.box(bg, border, 1 if not selected else 2, 5, 0, 0))
	add_theme_stylebox_override("hover", BuilderTheme.box(bg.lightened(0.06), hover_border, 1 if not selected else 2, 5, 0, 0))
	add_theme_stylebox_override("pressed", BuilderTheme.box(bg.lightened(0.1), BuilderTheme.ACCENT, 2, 5, 0, 0))
	add_theme_stylebox_override("focus", BuilderTheme.box(Color(0, 0, 0, 0), BuilderTheme.ACCENT, 1, 5, 0, 0))
	add_theme_stylebox_override("disabled", BuilderTheme.box(bg, border, 1, 5, 0, 0))

func _draw() -> void:
	var font: Font = get_theme_default_font()
	if font == null or part_def.is_empty():
		return
	var icon_rect := Rect2(8.0, 8.0, 32.0, 32.0)
	var tex: Texture2D = Art.part_tex(part_id, 0)
	if tex != null:
		var tint := Color(0.5, 0.54, 0.6, 0.4) if locked else Color.WHITE
		draw_texture_rect_region(tex, icon_rect, Art.part_rect(part_id, 0), tint)
		draw_rect(icon_rect, Color(0.1, 0.14, 0.2, 0.7), false, 1.0)
	var x := 50.0
	var w := size.x - x - 10.0
	if selected:
		draw_rect(Rect2(0.0, 4.0, 4.0, size.y - 8.0), BuilderTheme.ACCENT)
	var name_col := Color(0.5, 0.56, 0.63) if locked else (Color(1, 1, 1) if selected else BuilderTheme.TEXT)
	var nm := BuilderTheme.fit_text(font, str(part_def.get("name", part_id)), 14, w)
	draw_string(font, Vector2(x, 20.0), nm, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, name_col)
	var cost: Dictionary = part_def.get("cost", {})
	if cost is Dictionary:
		var cost_str := BuilderTheme.format_cost(cost, 2)
		if locked:
			var reason := lock_reason if lock_reason != "" else "Unavailable"
			draw_string(font, Vector2(x, 37.0), BuilderTheme.fit_text(font, reason, 12, w), HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(BuilderTheme.AMBER, 0.9))
		else:
			var cc := BuilderTheme.TEXT_DIM if not selected else Color(0.75, 0.92, 0.9)
			draw_string(font, Vector2(x, 37.0), BuilderTheme.fit_text(font, cost_str, 12, w), HORIZONTAL_ALIGNMENT_LEFT, -1, 12, cc)
	# Tier marker in the top-right corner.
	var tier := int(part_def.get("tier", 1))
	for i in tier:
		var c := Color(0.36, 0.45, 0.55, 0.8) if locked else Color(BuilderTheme.ACCENT, 0.75)
		draw_circle(Vector2(size.x - 11.0 - float(tier - 1 - i) * 7.0, 10.0), 2.2, c)
