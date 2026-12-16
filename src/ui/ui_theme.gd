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
## Bundled phosphor-terminal display face (SIL OFL, see assets/fonts/VT323-OFL.txt). Used for titles,
## menu rows and big instrument numbers. Needs ~1.35x the point size of the body mono to match.
const DISPLAY_FONT_PATH := "res://assets/fonts/VT323-Regular.ttf"

const SHADER_CRT_FEED := "res://src/ui/shaders/crt_feed.gdshader"
const SHADER_CRT_TUBE := "res://src/ui/shaders/crt_tube.gdshader"
const SHADER_LOOM_FIELD := "res://src/ui/shaders/loom_field.gdshader"
const SHADER_UI_SCAN := "res://src/ui/shaders/ui_scan.gdshader"

const SCAN_LINE := Color(0.0, 0.0, 0.0, 0.22)               # plate scanline stripe
const BRACKET := Color(1.0, 0.702, 0.278, 0.88)              # plate corner bracket

static var _short_names: Dictionary = {}
static var _font_regular: SystemFont = null
static var _font_bold: SystemFont = null
static var _display_font: Font = null
static var _icon_cache: Dictionary = {}
static var _shader_cache: Dictionary = {}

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

## Phosphor-terminal display face (VT323). Falls back to the bold body mono if not imported.
static func display_font() -> Font:
	if _display_font == null:
		if ResourceLoader.exists(DISPLAY_FONT_PATH):
			var fv: Variant = load(DISPLAY_FONT_PATH)
			if fv is Font:
				_display_font = fv as Font
		if _display_font == null:
			_display_font = font(true)
	return _display_font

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

# --- CRT tube, plates & motion ----------------------------------------------------------------

## True when the menu CRT effects are enabled (Settings > Interface > CRT screen effects).
## Also off while the adaptive performance safety net reports a struggling GPU (tier >= 2).
static func crt_on() -> bool:
	var v: Variant = Settings.get_value("crt_effects")
	if v != null and not bool(v):
		return false
	return Settings.get_perf_tier() < 2

## 1.0 normally, 0.0 with Settings > Display > Reduce motion (no roll, flicker, drift or typing).
static func motion() -> float:
	var v: Variant = Settings.get_value("reduce_motion")
	return 0.0 if (v != null and bool(v)) else 1.0

static func shader(path: String) -> Shader:
	if not _shader_cache.has(path):
		var sv: Variant = load(path) if ResourceLoader.exists(path) else null
		_shader_cache[path] = sv
	var out: Variant = _shader_cache[path]
	return out as Shader if out is Shader else null

static func crt_material(path: String, params: Dictionary = {}) -> ShaderMaterial:
	var sh := shader(path)
	if sh == null:
		return null
	var mat := ShaderMaterial.new()
	mat.shader = sh
	mat.set_shader_parameter("motion", motion())
	for k: Variant in params:
		mat.set_shader_parameter(str(k), params[k])
	return mat

## Full-rect backdrop for a modal screen: the paused game behind it, re-shown on a warm phosphor
## tube (rolling hum bar, scanlines, slight barrel) that warms up when the screen opens. Falls back
## to the flat DIM_OVERLAY when CRT effects are off. Named "Dim" (older screens/tests use that name);
## it stops mouse input like the old dim rect did. Add it as the screen's first child.
static func add_crt_backdrop(parent: Control, params: Dictionary = {}, warm_up: bool = true) -> ColorRect:
	var r := ColorRect.new()
	r.name = "Dim"
	r.color = DIM_OVERLAY
	r.mouse_filter = Control.MOUSE_FILTER_STOP
	if crt_on():
		var mat := crt_material(SHADER_CRT_FEED, params)
		if mat != null:
			r.material = mat
			r.color = Color.WHITE
			if warm_up and motion() > 0.0:
				mat.set_shader_parameter("power_on", 0.0)
				r.ready.connect(func() -> void: tube_warm_up(r, mat), CONNECT_ONE_SHOT)
	parent.add_child(r)
	r.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	return r

## Tube warm-up animation on a CRT material (power_on 0 -> 1). Runs while the tree is paused.
static func tube_warm_up(node: Node, mat: ShaderMaterial, seconds: float = 0.34) -> void:
	if node == null or not node.is_inside_tree() or mat == null:
		if mat != null:
			mat.set_shader_parameter("power_on", 1.0)
		return
	var tw := node.create_tween()
	tw.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	tw.tween_method(func(v: float) -> void: mat.set_shader_parameter("power_on", v), 0.0, 1.0, seconds).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)

## Light scanline + hum-bar pass drawn over everything in `parent` (z above siblings, ignores the
## mouse). Returns null when CRT effects are off. Add it last.
static func add_scan_overlay(parent: Control, strength: float = 0.14) -> ColorRect:
	if not crt_on():
		return null
	var mat := crt_material(SHADER_UI_SCAN, {"strength": strength})
	if mat == null:
		return null
	var r := ColorRect.new()
	r.name = "ScanOverlay"
	r.material = mat
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	r.z_index = 90
	parent.add_child(r)
	r.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	return r

## Instrument-plate dressing drawn on top of a plate background: faint phosphor scanlines inside
## and amber corner brackets. Works on any CanvasItem (Controls' draw signal or custom _draw HUDs).
static func draw_plate_deco(ci: CanvasItem, r: Rect2, accent: Color = BRACKET, scan: bool = true, bracket: float = 10.0) -> void:
	if r.size.x < 6.0 or r.size.y < 6.0:
		return
	if scan and r.size.y > 10.0:
		var pts := PackedVector2Array()
		var y := r.position.y + 2.5
		var x0 := r.position.x + 1.0
		var x1 := r.end.x - 1.0
		while y < r.end.y - 1.0:
			pts.append(Vector2(x0, y))
			pts.append(Vector2(x1, y))
			y += 3.0
		if pts.size() >= 2:
			ci.draw_multiline(pts, SCAN_LINE, -1.0)
	var L := minf(bracket, minf(r.size.x, r.size.y) * 0.32)
	var th := 2.0
	var a := r.position
	var b := r.end
	ci.draw_rect(Rect2(a.x, a.y, L, th), accent)
	ci.draw_rect(Rect2(a.x, a.y, th, L), accent)
	ci.draw_rect(Rect2(b.x - L, a.y, L, th), accent)
	ci.draw_rect(Rect2(b.x - th, a.y, th, L), accent)
	ci.draw_rect(Rect2(a.x, b.y - th, L, th), accent)
	ci.draw_rect(Rect2(a.x, b.y - L, th, L), accent)
	ci.draw_rect(Rect2(b.x - L, b.y - th, L, th), accent)
	ci.draw_rect(Rect2(b.x - th, b.y - L, th, L), accent)

## Adds plate dressing to a Control (drawn after its own stylebox, under its children).
static func decorate(c: Control, accent: Color = BRACKET, scan: bool = true, bracket: float = 10.0) -> void:
	if c == null:
		return
	c.draw.connect(func() -> void: draw_plate_deco(c, Rect2(Vector2.ZERO, c.size), accent, scan, bracket))
	c.queue_redraw()

## Big phosphor title: VT323 with a faint horizontal phosphor ghost (CRT double image).
static func make_title(text: String, font_size: int = 44, color: Color = AMBER) -> Label:
	var l := make_label(text, font_size, color)
	l.add_theme_font_override("font", display_font())
	l.add_theme_color_override("font_shadow_color", Color(color.r, color.g * 0.75, color.b * 0.5, 0.20))
	l.add_theme_constant_override("shadow_offset_x", maxi(2, font_size / 40))
	l.add_theme_constant_override("shadow_offset_y", 0)
	l.add_theme_constant_override("shadow_outline_size", 0)
	return l

## Turns a make_button() row into a big VT323 terminal menu row (title / pause menus).
static func style_menu_row(b: Button, font_size: int = 34, height: float = 46.0) -> void:
	b.add_theme_font_override("font", display_font())
	b.add_theme_font_size_override("font_size", font_size)
	b.custom_minimum_size = Vector2(b.custom_minimum_size.x, height)
	for st: String in ["normal", "hover", "focus", "pressed", "hover_pressed", "disabled"]:
		var sbv: Variant = b.get_theme_stylebox(st)
		if sbv is StyleBoxFlat:
			var sb := (sbv as StyleBoxFlat).duplicate() as StyleBoxFlat
			sb.content_margin_top = 2.0
			sb.content_margin_bottom = 2.0
			sb.content_margin_left = 18.0
			if st == "normal":
				sb.bg_color = Color(0.03, 0.022, 0.016, 0.55)
				sb.border_width_bottom = 0
			b.add_theme_stylebox_override(st, sb)

## Danger row (quit / abandon): lights red instead of amber.
static func make_danger(b: Button) -> void:
	var red_lit := row_style(RED, Color(1.0, 0.8, 0.75, 1.0), 6, 1, 18.0, 2.0)
	b.add_theme_stylebox_override("hover", red_lit)
	b.add_theme_stylebox_override("focus", red_lit)

## Terminal list-row button box: a gutter tick on the left and a hairline underline.
static func row_style(bg: Color, edge: Color, left: int = 3, bottom: int = 1, pad_h: float = 16.0, pad_v: float = 8.0) -> StyleBoxFlat:
	var sb := button_style(bg, edge, 0, pad_h, pad_v)
	sb.border_width_left = left
	sb.border_width_bottom = bottom
	sb.shadow_size = 0
	return sb

## Square terminal checkbox glyphs: [ ] / [#].
static func check_icon(checked: bool, disabled: bool = false) -> Texture2D:
	var key := "%s_%s" % [checked, disabled]
	if _icon_cache.has(key):
		return _icon_cache[key]
	var n := 20
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var edge := Color(AMBER.r, AMBER.g, AMBER.b, 0.40 if disabled else 0.85)
	var fill := Color(AMBER.r, AMBER.g, AMBER.b, 0.45 if disabled else 1.0)
	for i in n:
		for w in 2:
			img.set_pixel(i, w, edge)
			img.set_pixel(i, n - 1 - w, edge)
			img.set_pixel(w, i, edge)
			img.set_pixel(n - 1 - w, i, edge)
	img.fill_rect(Rect2i(2, 2, n - 4, n - 4), Color(0.05, 0.04, 0.03, 0.9))
	if checked:
		img.fill_rect(Rect2i(5, 5, n - 10, n - 10), fill)
	var tex := ImageTexture.create_from_image(img)
	_icon_cache[key] = tex
	return tex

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
	th.set_color("font_hover_color", "Button", TEXT_DARK)
	th.set_color("font_pressed_color", "Button", TEXT_DARK)
	th.set_color("font_focus_color", "Button", Color(1.0, 0.90, 0.72, 1.0))
	th.set_color("font_hover_pressed_color", "Button", TEXT_DARK)
	th.set_color("font_disabled_color", "Button", TEXT_FAINT)
	# Terminal rows: gutter tick + hairline at rest, inverse amber video on hover / press.
	for btype: String in ["Button", "OptionButton", "MenuButton"]:
		th.set_stylebox("normal", btype, row_style(Color(0.080, 0.064, 0.048, 0.86), Color(AMBER.r, AMBER.g, AMBER.b, 0.36)))
		th.set_stylebox("hover", btype, row_style(Color(AMBER.r, AMBER.g, AMBER.b, 0.94), AMBER))
		th.set_stylebox("pressed", btype, row_style(AMBER_DEEP, Color(1.0, 0.86, 0.6, 1.0)))
		th.set_stylebox("hover_pressed", btype, row_style(AMBER, Color(1.0, 0.9, 0.7, 1.0)))
		th.set_stylebox("focus", btype, button_style(Color(0.0, 0.0, 0.0, 0.0), FOCUS_RING, 1))
		th.set_stylebox("disabled", btype, row_style(Color(0.060, 0.050, 0.040, 0.60), Color(0.95, 0.86, 0.70, 0.10)))
	th.set_color("font_hover_color", "OptionButton", TEXT_DARK)
	th.set_color("font_hover_pressed_color", "OptionButton", TEXT_DARK)
	th.set_color("font_pressed_color", "OptionButton", TEXT_DARK)

	# Line edits
	th.set_font("font", "LineEdit", reg)
	th.set_color("font_color", "LineEdit", TEXT)
	th.set_color("font_placeholder_color", "LineEdit", TEXT_FAINT)
	th.set_color("caret_color", "LineEdit", AMBER)
	th.set_color("selection_color", "LineEdit", Color(AMBER.r, AMBER.g, AMBER.b, 0.30))
	th.set_stylebox("normal", "LineEdit", button_style(Color(0.062, 0.050, 0.038, 0.96), Color(0.74, 0.58, 0.38, 0.45), 1, 10.0, 5.0))
	th.set_stylebox("focus", "LineEdit", button_style(Color(0.075, 0.060, 0.045, 0.98), AMBER, 2, 10.0, 5.0))
	th.set_stylebox("read_only", "LineEdit", button_style(Color(0.070, 0.058, 0.046, 0.90), Color(0.95, 0.86, 0.70, 0.10), 1, 10.0, 5.0))

	# Check boxes / toggles: bare text with square terminal glyphs (no stretched button plates).
	for cb_type: String in ["CheckBox", "CheckButton"]:
		th.set_font("font", cb_type, reg)
		th.set_color("font_color", cb_type, TEXT_DIM)
		th.set_color("font_hover_color", cb_type, Color(1.0, 0.90, 0.72, 1.0))
		th.set_color("font_pressed_color", cb_type, AMBER)
		th.set_color("font_hover_pressed_color", cb_type, Color(1.0, 0.82, 0.54, 1.0))
		th.set_color("font_focus_color", cb_type, Color(1.0, 0.90, 0.72, 1.0))
		th.set_color("font_disabled_color", cb_type, TEXT_FAINT)
		for st: String in ["normal", "pressed", "hover", "hover_pressed", "disabled"]:
			var e := StyleBoxEmpty.new()
			e.content_margin_left = 4.0
			e.content_margin_right = 8.0
			e.content_margin_top = 4.0
			e.content_margin_bottom = 4.0
			th.set_stylebox(st, cb_type, e)
		th.set_stylebox("focus", cb_type, button_style(Color(0, 0, 0, 0), Color(FOCUS_RING.r, FOCUS_RING.g, FOCUS_RING.b, 0.6), 1, 0.0, 0.0))
		th.set_constant("h_separation", cb_type, 10)
	th.set_icon("checked", "CheckBox", check_icon(true))
	th.set_icon("unchecked", "CheckBox", check_icon(false))
	th.set_icon("checked_disabled", "CheckBox", check_icon(true, true))
	th.set_icon("unchecked_disabled", "CheckBox", check_icon(false, true))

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
	var lit := row_style(Color(AMBER.r, AMBER.g, AMBER.b, 0.95), Color(1.0, 0.9, 0.7, 1.0), 6)
	b.add_theme_stylebox_override("normal", row_style(Color(0.080, 0.064, 0.048, 0.86), Color(AMBER.r, AMBER.g, AMBER.b, 0.36)))
	b.add_theme_stylebox_override("hover", lit)
	b.add_theme_stylebox_override("focus", lit)
	b.add_theme_stylebox_override("pressed", row_style(AMBER_DEEP, Color(1.0, 0.86, 0.6, 1.0), 6))
	b.add_theme_stylebox_override("hover_pressed", row_style(AMBER_DEEP, Color(1.0, 0.86, 0.6, 1.0), 6))
	b.add_theme_stylebox_override("disabled", row_style(Color(0.060, 0.050, 0.040, 0.55), Color(0.95, 0.86, 0.70, 0.10)))
	b.add_theme_color_override("font_color", TEXT)
	b.add_theme_color_override("font_hover_color", TEXT_DARK)
	b.add_theme_color_override("font_focus_color", TEXT_DARK)
	b.add_theme_color_override("font_pressed_color", TEXT_DARK)
	b.add_theme_color_override("font_hover_pressed_color", TEXT_DARK)
	b.add_theme_color_override("font_disabled_color", TEXT_FAINT)
	if primary:
		b.add_theme_stylebox_override("normal", row_style(Color(0.26, 0.175, 0.07, 0.94), AMBER, 6))
		b.add_theme_color_override("font_color", Color(1.0, 0.86, 0.60, 1.0))
	# Menu rows: the mouse moves the selection, so only one row is ever lit.
	b.mouse_entered.connect(func() -> void:
		if not b.is_inside_tree() or b.disabled or not b.is_visible_in_tree():
			return
		var fo := b.get_viewport().gui_get_focus_owner()
		if fo is LineEdit or fo is TextEdit:
			return
		b.grab_focus()
	)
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
