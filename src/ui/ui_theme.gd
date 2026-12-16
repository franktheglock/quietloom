class_name UiTheme
extends RefCounted
## Shared palette, styleboxes and control factories for the custom-drawn HUD and UI screens.
## Dark translucent panels, teal accent, amber warnings, red danger.

# --- palette --------------------------------------------------------------------------------
const BG_PANEL := Color(0.027, 0.047, 0.066, 0.84)
const BG_PANEL_SOLID := Color(0.035, 0.058, 0.080, 0.97)
const BG_DEEP := Color(0.014, 0.026, 0.038, 0.94)
const BG_TRACK := Color(1.0, 1.0, 1.0, 0.075)
const BG_SLOT := Color(0.035, 0.062, 0.085, 0.80)
const BG_SLOT_ACTIVE := Color(0.065, 0.22, 0.215, 0.92)
const BORDER := Color(0.20, 0.78, 0.74, 0.36)
const BORDER_STRONG := Color(0.24, 0.86, 0.80, 0.90)
const BORDER_SOFT := Color(1.0, 1.0, 1.0, 0.10)

const TEAL := Color(0.24, 0.86, 0.80, 1.0)
const TEAL_SOFT := Color(0.24, 0.86, 0.80, 0.55)
const TEAL_DARK := Color(0.07, 0.24, 0.24, 1.0)
const CYAN := Color(0.38, 0.76, 0.98, 1.0)
const GREEN := Color(0.42, 0.90, 0.56, 1.0)
const AMBER := Color(1.0, 0.70, 0.24, 1.0)
const HEAT := Color(1.0, 0.56, 0.22, 1.0)
const RED := Color(0.98, 0.33, 0.30, 1.0)
const FUEL := Color(0.56, 0.73, 1.0, 1.0)
const SHIELD := Color(0.36, 0.78, 1.0, 1.0)
const HULL := Color(0.28, 0.86, 0.72, 1.0)

const TEXT := Color(0.87, 0.94, 0.96, 1.0)
const TEXT_DIM := Color(0.57, 0.68, 0.74, 1.0)
const TEXT_FAINT := Color(0.42, 0.52, 0.58, 0.85)
const TEXT_DARK := Color(0.03, 0.06, 0.08, 1.0)

const FOCUS_RING := Color(1.0, 0.78, 0.36, 0.95)
const DIM_OVERLAY := Color(0.010, 0.018, 0.030, 0.66)

static var _short_names: Dictionary = {}

# --- helpers --------------------------------------------------------------------------------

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

static func panel_style(bg: Color = BG_PANEL, border: Color = BORDER, radius: int = 8, border_w: int = 1) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(border_w)
	sb.set_corner_radius_all(radius)
	sb.anti_aliasing = true
	return sb

static func button_style(bg: Color, border: Color, border_w: int = 1, pad_h: float = 18.0, pad_v: float = 10.0) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(border_w)
	sb.set_corner_radius_all(6)
	sb.anti_aliasing = true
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
	th.default_font_size = 19

	th.set_color("font_color", "Label", TEXT)
	th.set_color("font_shadow_color", "Label", Color(0, 0, 0, 0.45))

	th.set_stylebox("panel", "PanelContainer", panel_style(BG_PANEL_SOLID, BORDER, 12, 1))
	th.set_stylebox("panel", "Panel", panel_style(BG_PANEL_SOLID, BORDER, 12, 1))

	th.set_color("font_color", "Button", TEXT)
	th.set_color("font_hover_color", "Button", Color(1, 1, 1, 1))
	th.set_color("font_pressed_color", "Button", Color(1, 1, 1, 1))
	th.set_color("font_focus_color", "Button", Color(1, 1, 1, 1))
	th.set_color("font_hover_pressed_color", "Button", Color(1, 1, 1, 1))
	th.set_color("font_disabled_color", "Button", TEXT_FAINT)
	th.set_stylebox("normal", "Button", button_style(Color(0.06, 0.098, 0.128, 0.92), Color(TEAL.r, TEAL.g, TEAL.b, 0.28), 1))
	th.set_stylebox("hover", "Button", button_style(Color(0.085, 0.185, 0.205, 0.96), Color(TEAL.r, TEAL.g, TEAL.b, 0.85), 1))
	th.set_stylebox("pressed", "Button", button_style(Color(0.05, 0.135, 0.145, 0.98), TEAL, 2))
	th.set_stylebox("hover_pressed", "Button", button_style(Color(0.06, 0.16, 0.17, 0.98), TEAL, 2))
	th.set_stylebox("focus", "Button", button_style(Color(0, 0, 0, 0), FOCUS_RING, 2))
	th.set_stylebox("disabled", "Button", button_style(Color(0.05, 0.07, 0.09, 0.7), Color(1, 1, 1, 0.08), 1))

	th.set_stylebox("panel", "ScrollContainer", StyleBoxEmpty.new())
	th.set_stylebox("scroll", "VScrollBar", StyleBoxFlat.new())
	th.set_stylebox("grabber", "VScrollBar", _grabber_style(0.55))
	th.set_stylebox("grabber_highlight", "VScrollBar", _grabber_style(0.85))
	th.set_stylebox("grabber_pressed", "VScrollBar", _grabber_style(1.0))
	return th

static func _grabber_style(a: float) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(TEAL.r, TEAL.g, TEAL.b, 0.35 * a)
	sb.set_corner_radius_all(3)
	sb.content_margin_left = 3.0
	sb.content_margin_right = 3.0
	return sb

## Creates a themed menu button. Primary buttons get the bright teal accent.
static func make_button(text: String, primary: bool = false) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, 52)
	b.focus_mode = Control.FOCUS_ALL
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.add_theme_font_size_override("font_size", 20)
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	if primary:
		b.add_theme_stylebox_override("normal", button_style(Color(0.06, 0.17, 0.175, 0.96), Color(TEAL.r, TEAL.g, TEAL.b, 0.80), 1))
		b.add_theme_stylebox_override("hover", button_style(Color(0.09, 0.25, 0.25, 0.98), TEAL, 2))
		b.add_theme_color_override("font_color", Color(0.92, 1.0, 0.99, 1.0))
	return b

static func make_label(text: String, font_size: int = 18, color: Color = TEXT) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_color", color)
	return l
