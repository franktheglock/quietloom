class_name UiTheme
extends RefCounted
## Shared palette, styleboxes and control factories for the custom-drawn HUD and UI screens.
## Salvager's instrument / diegetic datapad: warm ink & umber plates, bone text, amber primary
## accent, teal reserved for friendly/interact/positive, red danger, cream fuel and blue shield.

# --- palette --------------------------------------------------------------------------------
const INK := Color(0.090, 0.075, 0.059, 1.0)              # #17130f
const PLATE := Color(0.133, 0.106, 0.078, 1.0)            # #221b14
const PLATE_EDGE := Color(0.024, 0.019, 0.014, 0.92)      # stamped bottom/right drop edge

const BG_PANEL := Color(0.090, 0.075, 0.059, 0.88)
const BG_PANEL_SOLID := Color(0.102, 0.082, 0.063, 0.985)
const BG_DEEP := Color(0.050, 0.040, 0.031, 0.95)
const BG_TRACK := Color(0.95, 0.88, 0.72, 0.09)
const BG_SLOT := Color(0.114, 0.092, 0.067, 0.86)
const BG_SLOT_ACTIVE := Color(0.30, 0.205, 0.085, 0.94)
const BORDER := Color(0.74, 0.58, 0.38, 0.42)
const BORDER_STRONG := Color(1.0, 0.70, 0.28, 0.92)
const BORDER_SOFT := Color(0.95, 0.86, 0.70, 0.13)

const TEAL := Color(0.286, 0.827, 0.752, 1.0)             # #49d3c0 friendly / interact / positive
const TEAL_SOFT := Color(0.286, 0.827, 0.752, 0.62)
const TEAL_DARK := Color(0.075, 0.20, 0.18, 1.0)
const CYAN := Color(0.62, 0.82, 0.94, 1.0)
const GREEN := Color(0.50, 0.88, 0.63, 1.0)               # #7fe0a0
const AMBER := Color(1.0, 0.702, 0.278, 1.0)              # #ffb347 primary accent
const AMBER_DEEP := Color(0.910, 0.584, 0.180, 1.0)       # #e8952e
const AMBER_DIM := Color(0.38, 0.265, 0.105, 0.96)
const HEAT := Color(1.0, 0.56, 0.24, 1.0)
const RED := Color(1.0, 0.416, 0.361, 1.0)                # #ff6a5c danger
const RED_DIM := Color(0.26, 0.090, 0.078, 0.96)
const FUEL := Color(0.95, 0.87, 0.63, 1.0)                # cream fuel
const SHIELD := Color(0.50, 0.73, 0.92, 1.0)              # blue shield
const HULL := Color(0.45, 0.85, 0.72, 1.0)

const TEXT := Color(0.949, 0.918, 0.847, 1.0)             # #f2ead8 ivory / bone
const TEXT_DIM := Color(0.725, 0.671, 0.576, 1.0)         # #b9ab93
const TEXT_FAINT := Color(0.49, 0.443, 0.369, 0.92)       # #7d715e
const TEXT_DARK := Color(0.090, 0.075, 0.059, 1.0)

const FOCUS_RING := Color(1.0, 0.82, 0.54, 0.95)
const DIM_OVERLAY := Color(0.035, 0.026, 0.018, 0.72)

const FONT_STACK: Array[String] = ["Cascadia Mono", "Consolas", "Lucida Console", "Courier New"]

static var _short_names: Dictionary = {}
static var _font_regular: SystemFont = null
static var _font_bold: SystemFont = null

# --- helpers --------------------------------------------------------------------------------

## Shared monospace datapad font (regular or bold). Used by make_theme and by custom-drawn screens.
static func font(bold: bool = false) -> Font:
	if _font_regular == null:
		_font_regular = _make_system_font(400)
	if bold:
		if _font_bold == null:
			_font_bold = _make_system_font(700)
		return _font_bold
	return _font_regular

static func _make_system_font(weight: int) -> SystemFont:
	var f := SystemFont.new()
	f.font_names = PackedStringArray(FONT_STACK)
	f.font_weight = weight
	f.allow_system_fallback = true
	return f

static func kind_color(kind: String) -> Color:
	match kind:
		"good":
			return GREEN
		"warn":
			return AMBER
		"bad":
			return RED
		_:
			return TEAL

## Stamped instrument plate: square corners (clamped to 0-2), hard edges and a dark drop lip.
static func panel_style(bg: Color = BG_PANEL, border: Color = BORDER, radius: int = 1, border_w: int = 1) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(border_w)
	sb.set_corner_radius_all(clampi(radius, 0, 2))
	sb.anti_aliasing = false
	sb.shadow_color = PLATE_EDGE
	sb.shadow_size = 0
	sb.shadow_offset = Vector2(2.0, 2.0)
	return sb

static func button_style(bg: Color, border: Color, border_w: int = 1, pad_h: float = 16.0, pad_v: float = 8.0) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(border_w)
	sb.set_corner_radius_all(1)
	sb.anti_aliasing = false
	sb.shadow_color = PLATE_EDGE
	sb.shadow_size = 0
	sb.shadow_offset = Vector2(2.0, 2.0)
	sb.content_margin_left = pad_h
	sb.content_margin_right = pad_h
	sb.content_margin_top = pad_v
	sb.content_margin_bottom = pad_v
	return sb

## Short label for a part in the binding bar: the head noun, upper-cased, at most 8 chars.
static func short_part_name(def_id: String) -> String:
	if _short_names.has(def_id):
		return str(_short_names[def_id])
	var pname := str(DB.part(def_id).get("name", def_id))
	var words := pname.split(" ", false)
	var short := pname
	if words.size() > 1:
		var last := str(words[words.size() - 1])
		short = last if last.length() >= 4 else str(words[0])
	if short.length() > 8:
		short = short.substr(0, 8)
	short = short.to_upper()
	_short_names[def_id] = short
	return short

## Human label for an input action ("thrust_fwd" -> "Thrust forward").
static func action_label(action: String) -> String:
	return action.replace("_", " ").capitalize()

# --- theme / widgets ------------------------------------------------------------------------

static func make_theme() -> Theme:
	var th := Theme.new()
	var reg := font(false)
	th.default_font = reg
	th.default_font_size = 17

	# Labels
	th.set_font("font", "Label", reg)
	th.set_color("font_color", "Label", TEXT)
	th.set_color("font_shadow_color", "Label", Color(0.0, 0.0, 0.0, 0.35))
	th.set_constant("shadow_offset_x", "Label", 0)
	th.set_constant("shadow_offset_y", "Label", 1)

	# Panels: chunky umber stamped plates
	th.set_stylebox("panel", "PanelContainer", panel_style(BG_PANEL_SOLID, BORDER, 1, 1))
	th.set_stylebox("panel", "Panel", panel_style(BG_PANEL_SOLID, BORDER, 1, 1))

	# Buttons
	th.set_font("font", "Button", reg)
	th.set_font("font", "OptionButton", reg)
	th.set_font("font", "MenuButton", reg)
	th.set_color("font_color", "Button", TEXT)
	th.set_color("font_hover_color", "Button", Color(1.0, 0.90, 0.72, 1.0))
	th.set_color("font_pressed_color", "Button", Color(1.0, 0.94, 0.82, 1.0))
	th.set_color("font_focus_color", "Button", Color(1.0, 0.90, 0.72, 1.0))
	th.set_color("font_hover_pressed_color", "Button", Color(1.0, 0.94, 0.82, 1.0))
	th.set_color("font_disabled_color", "Button", TEXT_FAINT)
	for btype: String in ["Button", "OptionButton", "MenuButton"]:
		th.set_stylebox("normal", btype, button_style(Color(0.118, 0.095, 0.070, 0.94), Color(0.74, 0.58, 0.38, 0.40), 1))
		th.set_stylebox("hover", btype, button_style(Color(0.22, 0.16, 0.085, 0.97), AMBER_DEEP, 1))
		th.set_stylebox("pressed", btype, button_style(Color(0.30, 0.205, 0.085, 0.98), AMBER, 2))
		th.set_stylebox("hover_pressed", btype, button_style(Color(0.34, 0.235, 0.10, 0.98), AMBER, 2))
		th.set_stylebox("focus", btype, button_style(Color(0.0, 0.0, 0.0, 0.0), FOCUS_RING, 2))
		th.set_stylebox("disabled", btype, button_style(Color(0.075, 0.062, 0.050, 0.70), Color(0.95, 0.86, 0.70, 0.09), 1))

	# Line edits
	th.set_font("font", "LineEdit", reg)
	th.set_color("font_color", "LineEdit", TEXT)
	th.set_color("font_placeholder_color", "LineEdit", TEXT_FAINT)
	th.set_color("caret_color", "LineEdit", AMBER)
	th.set_color("selection_color", "LineEdit", Color(AMBER.r, AMBER.g, AMBER.b, 0.30))
	th.set_stylebox("normal", "LineEdit", button_style(Color(0.062, 0.050, 0.038, 0.96), Color(0.74, 0.58, 0.38, 0.45), 1, 10.0, 5.0))
	th.set_stylebox("focus", "LineEdit", button_style(Color(0.075, 0.060, 0.045, 0.98), AMBER, 2, 10.0, 5.0))
	th.set_stylebox("read_only", "LineEdit", button_style(Color(0.070, 0.058, 0.046, 0.90), Color(0.95, 0.86, 0.70, 0.10), 1, 10.0, 5.0))

	# Check boxes / toggles
	for cb_type: String in ["CheckBox", "CheckButton"]:
		th.set_font("font", cb_type, reg)
		th.set_color("font_color", cb_type, TEXT)
		th.set_color("font_hover_color", cb_type, Color(1.0, 0.90, 0.72, 1.0))
		th.set_color("font_pressed_color", cb_type, AMBER)
		th.set_color("font_hover_pressed_color", cb_type, Color(1.0, 0.82, 0.54, 1.0))
		th.set_color("font_focus_color", cb_type, Color(1.0, 0.90, 0.72, 1.0))
		th.set_color("font_disabled_color", cb_type, TEXT_FAINT)

	# Popup menus
	th.set_font("font", "PopupMenu", reg)
	th.set_stylebox("panel", "PopupMenu", panel_style(Color(0.11, 0.09, 0.067, 0.985), BORDER, 1, 1))
	th.set_stylebox("hover", "PopupMenu", button_style(Color(0.30, 0.205, 0.085, 0.98), AMBER, 1, 8.0, 4.0))
	th.set_color("font_color", "PopupMenu", TEXT)
	th.set_color("font_hover_color", "PopupMenu", Color(1.0, 0.94, 0.82, 1.0))
	th.set_color("font_disabled_color", "PopupMenu", TEXT_FAINT)
	th.set_constant("v_separation", "PopupMenu", 4)

	# Sliders
	for sl_type: String in ["HSlider", "VSlider"]:
		th.set_stylebox("slider", sl_type, panel_style(BG_TRACK, BORDER_SOFT, 0, 1))
		th.set_stylebox("grabber_area", sl_type, panel_style(Color(AMBER_DEEP.r, AMBER_DEEP.g, AMBER_DEEP.b, 0.85), Color(0, 0, 0, 0), 0, 0))
		th.set_stylebox("grabber_area_highlight", sl_type, panel_style(AMBER, Color(0, 0, 0, 0), 0, 0))

	# Rich text
	th.set_font("font", "RichTextLabel", reg)
	th.set_color("default_color", "RichTextLabel", TEXT)
	th.set_font_size("normal_font_size", "RichTextLabel", 15)
	th.set_font_size("bold_font_size", "RichTextLabel", 16)

	# Separators
	th.set_stylebox("separator", "HSeparator", panel_style(Color(BORDER.r, BORDER.g, BORDER.b, 0.30), Color(0, 0, 0, 0), 0, 0))
	th.set_stylebox("separator", "VSeparator", panel_style(Color(BORDER.r, BORDER.g, BORDER.b, 0.30), Color(0, 0, 0, 0), 0, 0))
	th.set_constant("separation", "HSeparator", 8)

	# Scroll
	th.set_stylebox("panel", "ScrollContainer", StyleBoxEmpty.new())
	th.set_stylebox("scroll", "VScrollBar", panel_style(Color(0.05, 0.04, 0.031, 0.75), Color(0, 0, 0, 0), 0, 0))
	th.set_stylebox("scroll", "HScrollBar", panel_style(Color(0.05, 0.04, 0.031, 0.75), Color(0, 0, 0, 0), 0, 0))
	for sb_type: String in ["VScrollBar", "HScrollBar"]:
		th.set_stylebox("grabber", sb_type, _grabber_style(0.55))
		th.set_stylebox("grabber_highlight", sb_type, _grabber_style(0.85))
		th.set_stylebox("grabber_pressed", sb_type, _grabber_style(1.0))
	return th

static func _grabber_style(a: float) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(AMBER_DEEP.r, AMBER_DEEP.g, AMBER_DEEP.b, 0.62 * a)
	sb.set_corner_radius_all(0)
	sb.anti_aliasing = false
	sb.content_margin_left = 3.0
	sb.content_margin_right = 3.0
	sb.content_margin_top = 3.0
	sb.content_margin_bottom = 3.0
	return sb

## Creates a themed menu button. Primary buttons get the bright amber instrument accent.
static func make_button(text: String, primary: bool = false) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, 50)
	b.focus_mode = Control.FOCUS_ALL
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.add_theme_font_override("font", font(false))
	b.add_theme_font_size_override("font_size", 19)
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.add_theme_stylebox_override("normal", button_style(Color(0.118, 0.095, 0.070, 0.94), Color(0.74, 0.58, 0.38, 0.40), 1))
	b.add_theme_stylebox_override("hover", button_style(Color(0.22, 0.16, 0.085, 0.97), AMBER_DEEP, 1))
	b.add_theme_stylebox_override("pressed", button_style(Color(0.30, 0.205, 0.085, 0.98), AMBER, 2))
	b.add_theme_stylebox_override("hover_pressed", button_style(Color(0.34, 0.235, 0.10, 0.98), AMBER, 2))
	b.add_theme_stylebox_override("focus", button_style(Color(0.0, 0.0, 0.0, 0.0), FOCUS_RING, 2))
	b.add_theme_stylebox_override("disabled", button_style(Color(0.075, 0.062, 0.050, 0.70), Color(0.95, 0.86, 0.70, 0.09), 1))
	if primary:
		b.add_theme_stylebox_override("normal", button_style(Color(0.285, 0.195, 0.080, 0.97), AMBER, 2))
		b.add_theme_stylebox_override("hover", button_style(Color(0.42, 0.295, 0.115, 0.985), Color(1.0, 0.82, 0.50, 1.0), 2))
		b.add_theme_stylebox_override("pressed", button_style(Color(0.22, 0.15, 0.06, 0.985), AMBER_DEEP, 2))
		b.add_theme_stylebox_override("hover_pressed", button_style(Color(0.26, 0.18, 0.07, 0.985), AMBER, 2))
		b.add_theme_stylebox_override("focus", button_style(Color(0.0, 0.0, 0.0, 0.0), Color(1.0, 0.92, 0.72, 0.95), 2))
		b.add_theme_color_override("font_color", Color(1.0, 0.95, 0.84, 1.0))
		b.add_theme_color_override("font_hover_color", Color(1.0, 1.0, 0.94, 1.0))
		b.add_theme_color_override("font_pressed_color", Color(1.0, 0.95, 0.84, 1.0))
		b.add_theme_color_override("font_focus_color", Color(1.0, 0.95, 0.84, 1.0))
	return b

static func make_label(text: String, font_size: int = 17, color: Color = TEXT) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_override("font", font(false))
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_color", color)
	return l

## Dim uppercase monospace section tag for instrument sub-panels.
static func make_section_label(text: String, font_size: int = 13, color: Color = AMBER) -> Label:
	var l := make_label(text.to_upper(), font_size, color)
	l.add_theme_font_override("font", font(true))
	return l

static func make_divider(color: Color = BORDER_SOFT, thickness: int = 1) -> ColorRect:
	var r := ColorRect.new()
	r.custom_minimum_size = Vector2(0, thickness)
	r.color = color
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return r
