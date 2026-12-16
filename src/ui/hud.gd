class_name Hud
extends Control
## Custom-drawn flight HUD: ship status (hull, shield, power, heat, fuel), speed + velocity
## direction indicator, 12-slot binding bar, toast stack, aim cursor and a compact controls hint.
## Lives in the HUD layer (root viewport). Reads live vessel values every frame; ship panels are
## hidden when there is no piloted vessel.

const EV_TOAST := "toast"

const MARGIN := 24.0
const STATUS_W := 392.0
const STATUS_H := 204.0
const SPEED_W := 240.0
const SPEED_H := 122.0
const SLOT_W := 58.0
const SLOT_H := 70.0
const SLOT_GAP := 6.0
const HINT_W := 268.0
const HINT_LINE_H := 20.0
const HINT_FONT := 13
const HULL_SEGMENTS := 24
const TOAST_W := 360.0
const TOAST_FONT := 15
const TOAST_MAX := 6

var speed: float = 0.0
var show_hint: bool = true
var toasts: Array[Toast] = []

var _time: float = 0.0
var _font: Font = null
var _styles_ready: bool = false
var _panel_style: StyleBoxFlat = null
var _hint_style: StyleBoxFlat = null
var _slot_style: StyleBoxFlat = null
var _slot_active_style: StyleBoxFlat = null
var _slot_pressed_style: StyleBoxFlat = null
var _toast_style: StyleBoxFlat = null
var _cursor_hidden: bool = false
var _slot_parts: Array = []        # slot index -> Array[Dictionary] {def, toggle}
var _slot_scratch: Array = []      # reusable per-slot arrays

func _init() -> void:
	for i in C.BIND_SLOTS:
		_slot_scratch.append([])
		_slot_parts.append([])

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	_font = ThemeDB.fallback_font
	_ensure_styles()
	Ev.on(EV_TOAST, _on_toast)

func _exit_tree() -> void:
	Ev.off(EV_TOAST, _on_toast)
	if _cursor_hidden:
		_cursor_hidden = false
		if DisplayServer.get_name() != "headless":
			Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)

func _ensure_styles() -> void:
	if _styles_ready:
		return
	_styles_ready = true
	_panel_style = UiTheme.panel_style(UiTheme.BG_PANEL, UiTheme.BORDER, 8, 1)
	_hint_style = UiTheme.panel_style(Color(0.027, 0.047, 0.066, 0.66), Color(UiTheme.BORDER.r, UiTheme.BORDER.g, UiTheme.BORDER.b, 0.22), 7, 1)
	_slot_style = UiTheme.panel_style(UiTheme.BG_SLOT, Color(UiTheme.BORDER.r, UiTheme.BORDER.g, UiTheme.BORDER.b, 0.26), 6, 1)
	_slot_active_style = UiTheme.panel_style(UiTheme.BG_SLOT_ACTIVE, UiTheme.BORDER_STRONG, 6, 2)
	_slot_pressed_style = UiTheme.panel_style(Color(0.08, 0.26, 0.25, 0.95), UiTheme.TEAL, 6, 2)
	_toast_style = UiTheme.panel_style(Color(0.03, 0.055, 0.075, 0.88), Color(UiTheme.TEAL.r, UiTheme.TEAL.g, UiTheme.TEAL.b, 0.5), 6, 1)

# --- events / public helpers ----------------------------------------------------------------

func _on_toast(data: Dictionary) -> void:
	add_toast(str(data.get("text", "")), str(data.get("kind", "info")))

func add_toast(text: String, kind: String = "info") -> void:
	if text.strip_edges() == "":
		return
	toasts.append(Toast.new(text, kind))
	while toasts.size() > 24:
		toasts.remove_at(0)

func toggle_hint() -> void:
	show_hint = not show_hint

## Current speed of the piloted vessel in px/s (0 when there is no vessel).
func current_speed() -> float:
	return speed

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey:
		var ke := event as InputEventKey
		if ke.pressed and not ke.echo and ke.physical_keycode == KEY_H:
			if is_inside_tree() and not get_tree().paused:
				toggle_hint()
				if get_viewport() != null:
					get_viewport().set_input_as_handled()

# --- per-frame ------------------------------------------------------------------------------

func _process(delta: float) -> void:
	_time += delta
	var v := _current_vessel()
	for i in range(toasts.size() - 1, -1, -1):
		toasts[i].age += delta
		if toasts[i].is_expired():
			toasts.remove_at(i)
	if v != null:
		speed = v.linear_velocity.length()
	else:
		speed = 0.0
	_update_os_cursor(v)
	queue_redraw()

func _update_os_cursor(v: Vessel) -> void:
	if DisplayServer.get_name() == "headless":
		return
	var want_hidden: bool = v != null and Game.player_mode == C.PM_PILOT and is_inside_tree() and not get_tree().paused
	if want_hidden != _cursor_hidden:
		_cursor_hidden = want_hidden
		Input.set_mouse_mode(Input.MOUSE_MODE_HIDDEN if want_hidden else Input.MOUSE_MODE_VISIBLE)

func _current_vessel() -> Vessel:
	if Game.player == null or not is_instance_valid(Game.player):
		return null
	var pv: Variant = Game.player.get("vessel")
	if pv != null and is_instance_valid(pv) and pv is Vessel:
		return pv as Vessel
	return null

func _hull_fraction(v: Vessel) -> float:
	if v.design == null:
		return 0.0
	var cur := 0.0
	var mx := 0.0
	for uid_v: Variant in v.design.parts:
		var uid: int = int(uid_v)
		mx += v.part_hp_max(uid)
		cur += maxf(v.part_hp(uid), 0.0)
	if mx <= 0.0:
		return 0.0
	return clampf(cur / mx, 0.0, 1.0)

# --- drawing --------------------------------------------------------------------------------

func _draw() -> void:
	_ensure_styles()
	if _font == null:
		_font = ThemeDB.fallback_font
	var v := _current_vessel()
	if v != null:
		_draw_status(v)
		_draw_speed(v)
		_draw_bindings(v)
	_draw_hint()
	_draw_toasts()
	if v != null:
		_draw_cursor()

func _draw_status(v: Vessel) -> void:
	var rect := Rect2(MARGIN, size.y - MARGIN - STATUS_H, STATUS_W, STATUS_H)
	draw_style_box(_panel_style, rect)
	var x := rect.position.x + 16.0
	var w := rect.size.x - 32.0
	var y := rect.position.y

	var stats: Dictionary = v.stats
	var hull_frac := _hull_fraction(v)
	var hull_pct := int(round(hull_frac * 100.0))
	var hull_col := UiTheme.HULL
	if hull_frac <= 0.25:
		hull_col = UiTheme.RED.lerp(Color(1, 0.75, 0.7, 1.0), 0.5 + 0.5 * sin(_time * 11.0))
	elif hull_frac <= 0.5:
		hull_col = UiTheme.AMBER

	# Title row: ship name + hull percentage.
	var ship_name := "SHIP"
	if v.design != null and v.design.name != "":
		ship_name = v.design.name.to_upper()
	_text_left(Vector2(x, y + 32.0), ship_name, 17, UiTheme.TEAL)
	var hull_txt := "HULL %d%%" % hull_pct
	if hull_frac <= 0.25:
		hull_txt = "HULL %d%%  !" % hull_pct
	_text_right(x + w, y + 32.0, hull_txt, 18, hull_col)

	# Hull: segmented bar.
	_draw_segmented_bar(Rect2(x, y + 42.0, w, 16.0), hull_frac, hull_col, HULL_SEGMENTS)
	draw_rect(Rect2(x, y + 42.0, w, 16.0), Color(0, 0, 0, 0.35), false, 1.0)

	var row_y := y + 70.0
	var row_step := 31.0

	# Shield
	var sh_cap := float(stats.get("shield_cap", 0.0))
	var sh_frac := 0.0
	var sh_text := "NONE"
	var sh_col := UiTheme.SHIELD
	if sh_cap > 0.0:
		sh_frac = clampf(v.shield / sh_cap, 0.0, 1.0)
		sh_text = "%d / %d" % [roundi(v.shield), roundi(sh_cap)]
		if sh_frac < 0.2:
			sh_col = UiTheme.AMBER
	_draw_meter_row(x, row_y, w, "SHIELD", sh_text, sh_frac, sh_col, UiTheme.TEXT_DIM, UiTheme.TEXT)
	row_y += row_step

	# Power (energy / battery) with brownout warning.
	var bat_cap := float(stats.get("battery", 0.0))
	var pw_frac := 0.0
	var pw_text := "NONE"
	var pw_col := UiTheme.TEAL
	var pw_label := "POWER"
	var pw_label_col := UiTheme.TEXT_DIM
	var pw_text_col := UiTheme.TEXT
	var brownout: bool = float(v.power_ratio) < 0.999
	if bat_cap > 0.0:
		pw_frac = clampf(v.energy / bat_cap, 0.0, 1.0)
		pw_text = "%d / %d" % [roundi(v.energy), roundi(bat_cap)]
	if brownout:
		var pulse := 0.6 + 0.4 * sin(_time * 9.0)
		pw_col = Color(UiTheme.AMBER.r, UiTheme.AMBER.g, UiTheme.AMBER.b, pulse)
		pw_label = "POWER  ·  BROWNOUT"
		pw_label_col = Color(UiTheme.AMBER.r, UiTheme.AMBER.g, UiTheme.AMBER.b, pulse)
		pw_text_col = UiTheme.AMBER
		if bat_cap <= 0.0:
			pw_text = "BROWNOUT"
	_draw_meter_row(x, row_y, w, pw_label, pw_text, pw_frac, pw_col, pw_label_col, pw_text_col)
	if brownout:
		# Thin amber strip under the power bar drives the warning home even at full energy.
		draw_rect(Rect2(x, row_y + 27.0, w * clampf(float(v.power_ratio), 0.05, 1.0), 2.0), Color(UiTheme.AMBER.r, UiTheme.AMBER.g, UiTheme.AMBER.b, 0.75), true)
	row_y += row_step

	# Heat
	var heat_cap := float(stats.get("heat_cap", 0.0))
	var heat := v.heat
	var overheated := (heat > heat_cap and heat_cap > 0.0) or (heat_cap <= 0.0 and heat > 0.0)
	var heat_frac := 0.0
	if heat_cap > 0.0:
		heat_frac = clampf(heat / heat_cap, 0.0, 1.0)
	var heat_col := UiTheme.HEAT
	var heat_text := "NONE"
	var heat_text_col := UiTheme.TEXT
	var heat_label := "HEAT"
	var heat_label_col := UiTheme.TEXT_DIM
	if heat_cap > 0.0:
		heat_text = "%d / %d" % [roundi(heat), roundi(heat_cap)]
	if overheated:
		var hp_pulse := 0.45 + 0.55 * absf(sin(_time * 10.0))
		heat_col = Color(UiTheme.RED.r, UiTheme.RED.g, UiTheme.RED.b, hp_pulse)
		heat_label = "HEAT  ·  OVERHEATED"
		heat_label_col = Color(UiTheme.RED.r, UiTheme.RED.g, UiTheme.RED.b, 0.7 + 0.3 * hp_pulse)
		heat_text = "OVERHEATED"
		heat_text_col = Color(UiTheme.RED.r, UiTheme.RED.g, UiTheme.RED.b, 0.7 + 0.3 * hp_pulse)
		heat_frac = 1.0
	_draw_meter_row(x, row_y, w, heat_label, heat_text, heat_frac, heat_col, heat_label_col, heat_text_col)
	row_y += row_step

	# Fuel
	var fuel_cap := float(stats.get("fuel_cap", 0.0))
	var fuel := v.fuel
	var fuel_frac := 0.0
	var fuel_text := "NONE"
	var fuel_col := UiTheme.FUEL
	var fuel_text_col := UiTheme.TEXT
	if fuel_cap > 0.0:
		fuel_frac = clampf(fuel / fuel_cap, 0.0, 1.0)
		fuel_text = "%d / %d" % [roundi(fuel), roundi(fuel_cap)]
	if fuel_cap > 0.0 and fuel_frac < 0.15:
		fuel_col = UiTheme.AMBER
		fuel_text_col = UiTheme.AMBER
	_draw_meter_row(x, row_y, w, "FUEL", fuel_text, fuel_frac, fuel_col, UiTheme.TEXT_DIM, fuel_text_col)

func _draw_meter_row(x: float, y: float, w: float, label: String, value_text: String, frac: float, color: Color, label_col: Color, value_col: Color) -> void:
	_text_left(Vector2(x, y + 11.0), label, 13, label_col)
	_text_right(x + w, y + 11.0, value_text, 13, value_col)
	var bar := Rect2(x, y + 16.0, w, 9.0)
	draw_rect(bar, UiTheme.BG_TRACK, true)
	if frac > 0.0:
		draw_rect(Rect2(bar.position.x, bar.position.y, bar.size.x * clampf(frac, 0.0, 1.0), bar.size.y), color, true)

func _draw_segmented_bar(rect: Rect2, frac: float, color: Color, segments: int) -> void:
	var gap := 2.0
	var sw := (rect.size.x - gap * float(segments - 1)) / float(segments)
	var filled_f := clampf(frac, 0.0, 1.0) * float(segments)
	var full := int(floor(filled_f))
	var part := filled_f - float(full)
	for i in segments:
		var sx := rect.position.x + float(i) * (sw + gap)
		draw_rect(Rect2(sx, rect.position.y, sw, rect.size.y), UiTheme.BG_TRACK, true)
		if i < full:
			draw_rect(Rect2(sx, rect.position.y, sw, rect.size.y), color, true)
		elif i == full and part > 0.02:
			draw_rect(Rect2(sx, rect.position.y, sw * part, rect.size.y), color, true)

func _draw_speed(v: Vessel) -> void:
	var hint_h := _hint_height()
	var panel_y := size.y - MARGIN - hint_h - 12.0 - SPEED_H
	var rect := Rect2(size.x - MARGIN - SPEED_W, panel_y, SPEED_W, SPEED_H)
	draw_style_box(_panel_style, rect)
	var x := rect.position.x + 16.0
	var y := rect.position.y

	_text_left(Vector2(x, y + 24.0), "SPEED", 13, UiTheme.TEXT_DIM)
	var sp := speed
	var num_text := "%d" % roundi(sp)
	var num_col := UiTheme.TEAL
	if sp > 380.0:
		num_col = Color(0.55, 0.95, 1.0, 1.0)
	_text_left(Vector2(x, y + 66.0), num_text, 42, num_col)
	var num_w := _font.get_string_size(num_text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 42).x
	_text_left(Vector2(x + num_w + 7.0, y + 66.0), "px/s", 14, UiTheme.TEXT_DIM)

	# Velocity direction gauge: the dial's "up" is screen/world -Y; the bright arc marks the
	# ship's nose and the arrow points along the velocity vector.
	var c := Vector2(rect.position.x + rect.size.x - 58.0, y + 60.0)
	var r := 32.0
	draw_circle(c, r, Color(0.02, 0.035, 0.052, 0.85))
	draw_arc(c, r, 0.0, TAU, 40, Color(UiTheme.TEAL.r, UiTheme.TEAL.g, UiTheme.TEAL.b, 0.28), 2.0, true)
	# Facing marker (ship nose direction in world space; rotation 0 faces +X).
	var face := v.global_rotation
	draw_arc(c, r + 1.0, face - 0.30, face + 0.30, 10, UiTheme.TEXT, 3.0, true)
	# Faint crosshair ticks.
	for k in 4:
		var ang := float(k) * PI * 0.5
		var dirv := Vector2(cos(ang), sin(ang))
		draw_line(c + dirv * (r - 5.0), c + dirv * (r - 1.0), Color(1, 1, 1, 0.18), 1.0, true)
	# Velocity arrow.
	if sp > 0.5:
		var vel := v.linear_velocity
		var vdir := vel / sp
		var alen := 24.0 * clampf(sp / 320.0, 0.25, 1.0)
		var tip := c + vdir * alen
		var vcol := UiTheme.TEAL
		if bool(v.control.get("brake", false)):
			vcol = UiTheme.AMBER
		draw_line(c, tip, vcol, 2.6, true)
		var perp := Vector2(-vdir.y, vdir.x)
		var base := tip - vdir * 7.0
		draw_colored_polygon(PackedVector2Array([tip + vdir * 2.0, base + perp * 4.5, base - perp * 4.5]), vcol)
		draw_circle(c, 2.4, Color(1, 1, 1, 0.9))
	else:
		draw_circle(c, 2.2, Color(1, 1, 1, 0.35))

	# Status chips along the bottom of the panel.
	var chip_y := y + rect.size.y - 13.0
	var cx := x
	if v.is_derelict:
		_text_left(Vector2(cx, chip_y), "DERELICT", 13, UiTheme.RED)
		cx += 76.0
	else:
		if bool(v.control.get("boost", false)) and v.fuel > 0.0:
			var pulse := 0.65 + 0.35 * sin(_time * 12.0)
			_text_left(Vector2(cx, chip_y), "BOOST", 13, Color(UiTheme.AMBER.r, UiTheme.AMBER.g, UiTheme.AMBER.b, pulse))
			cx += 62.0
		if bool(v.control.get("brake", false)):
			_text_left(Vector2(cx, chip_y), "BRAKE", 13, UiTheme.TEAL)
			cx += 62.0
		if cx <= x + 1.0:
			_text_left(Vector2(cx, chip_y), "THRUSTERS ONLINE", 12, UiTheme.TEXT_FAINT)

func _draw_bindings(v: Vessel) -> void:
	var n := C.BIND_SLOTS
	# Clear reusable per-slot lists.
	for i in n:
		(_slot_scratch[i] as Array).clear()
	if v.design != null:
		for uid_v: Variant in v.design.parts:
			var p: Dictionary = v.design.parts[uid_v]
			var key := str(p.get("key", ""))
			if key == "":
				continue
			var idx := Keys.SLOT_ACTIONS.find(key)
			if idx < 0 or idx >= n:
				continue
			(_slot_scratch[idx] as Array).append({"def": str(p.get("def", "")), "toggle": bool(p.get("toggle", false))})

	var total_w := float(n) * SLOT_W + float(n - 1) * SLOT_GAP
	var x0 := (size.x - total_w) * 0.5
	var y0 := size.y - MARGIN - SLOT_H
	for i in n:
		var action: String = str(Keys.SLOT_ACTIONS[i])
		var sx := x0 + float(i) * (SLOT_W + SLOT_GAP)
		var r := Rect2(sx, y0, SLOT_W, SLOT_H)
		var parts: Array = _slot_scratch[i]
		var has_parts := not parts.is_empty()
		var pressed := Input.is_action_pressed(action)
		var active := false
		for e_v: Variant in parts:
			if bool((e_v as Dictionary).get("toggle", false)):
				active = true
				break
		var sb := _slot_style
		if pressed:
			sb = _slot_pressed_style
		elif active:
			sb = _slot_active_style
		draw_style_box(sb, r)

		var key_text := Keys.label(action)
		var key_col := UiTheme.TEAL if has_parts else UiTheme.TEXT_FAINT
		if active or pressed:
			key_col = Color(0.9, 1.0, 0.99, 1.0)
		_text_center(sx + SLOT_W * 0.5, y0 + 20.0, key_text, 15, key_col)

		if has_parts:
			var first: Dictionary = parts[0]
			var def_id := str(first.get("def", ""))
			var icon_name := "icon:" + def_id
			if Art.has(icon_name):
				var icon_tex: Texture2D = Art.tex(icon_name)
				if icon_tex != null:
					var isz := Vector2(28.0, 28.0)
					draw_texture_rect(icon_tex, Rect2(sx + (SLOT_W - isz.x) * 0.5, y0 + 27.0, isz.x, isz.y), false, Color(1, 1, 1, 1.0))
			else:
				var short := UiTheme.short_part_name(def_id)
				var txt_col := Color(0.92, 1.0, 0.99, 1.0) if (active or pressed) else UiTheme.TEXT
				_text_center(sx + SLOT_W * 0.5, y0 + 48.0, short, 12, txt_col)
			if parts.size() > 1:
				var extra := "+%d" % (parts.size() - 1)
				_text_right(sx + SLOT_W - 6.0, y0 + 56.0, extra, 11, UiTheme.AMBER)
		else:
			draw_circle(Vector2(sx + SLOT_W * 0.5, y0 + 41.0), 1.6, UiTheme.TEXT_FAINT)

func _hint_height() -> float:
	return 4.0 * HINT_LINE_H + 18.0

func _draw_hint() -> void:
	if not show_hint:
		return
	var h := _hint_height()
	var rect := Rect2(size.x - MARGIN - HINT_W, size.y - MARGIN - h, HINT_W, h)
	draw_style_box(_hint_style, rect)
	var x := rect.position.x + 14.0
	var y := rect.position.y + 10.0
	var key_col := UiTheme.TEAL
	var d_col := UiTheme.TEXT_DIM
	# Each line: key labels in teal, descriptions in dim grey.
	_hint_line(x, y, [[Keys.label("thrust_fwd") + "/" + Keys.label("thrust_back"), "thrust"], [Keys.label("turn_left") + "/" + Keys.label("turn_right"), "turn"]], key_col, d_col)
	y += HINT_LINE_H
	_hint_line(x, y, [[Keys.label("strafe_left") + "/" + Keys.label("strafe_right"), "strafe"], [Keys.label("boost"), "boost"]], key_col, d_col)
	y += HINT_LINE_H
	_hint_line(x, y, [[Keys.label("brake"), "brake"], [Keys.label("builder"), "builder"]], key_col, d_col)
	y += HINT_LINE_H
	_hint_line(x, y, [[Keys.label("pause"), "pause"], ["H", "hide hints"]], key_col, d_col)

func _hint_line(x: float, y: float, pairs: Array, key_col: Color, desc_col: Color) -> void:
	var cx := x
	var baseline := y + float(HINT_FONT) + 1.0
	for pair_v: Variant in pairs:
		var pair: Array = pair_v
		var key_text := str(pair[0])
		var desc := str(pair[1])
		_text_left(Vector2(cx, baseline), key_text, HINT_FONT, key_col)
		cx += _font.get_string_size(key_text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, HINT_FONT).x + 5.0
		_text_left(Vector2(cx, baseline), desc, HINT_FONT, desc_col)
		cx += _font.get_string_size(desc, HORIZONTAL_ALIGNMENT_LEFT, -1.0, HINT_FONT).x + 16.0

func _draw_toasts() -> void:
	if toasts.is_empty():
		return
	var x := size.x - MARGIN - TOAST_W
	var y := MARGIN
	var shown := 0
	var text_w := TOAST_W - 34.0
	for i in range(toasts.size() - 1, -1, -1):
		if shown >= TOAST_MAX:
			break
		var t: Toast = toasts[i]
		var a := t.alpha()
		if a <= 0.01:
			continue
		var col := t.color()
		var measured: Vector2 = _font.get_multiline_string_size(t.text, HORIZONTAL_ALIGNMENT_LEFT, text_w, TOAST_FONT, 3)
		var text_h := maxf(measured.y, float(TOAST_FONT) + 4.0)
		var h := text_h + 18.0
		var slide := (1.0 - t.slide_in()) * 34.0
		var r := Rect2(x + slide, y, TOAST_W, h)
		_toast_style.bg_color = Color(0.03, 0.055, 0.075, 0.88 * a)
		_toast_style.border_color = Color(UiTheme.BORDER.r, UiTheme.BORDER.g, UiTheme.BORDER.b, 0.5 * a)
		draw_style_box(_toast_style, r)
		draw_rect(Rect2(r.position.x + 3.0, r.position.y + 6.0, 4.0, h - 12.0), Color(col.r, col.g, col.b, a), true)
		draw_multiline_string(_font, Vector2(r.position.x + 18.0, r.position.y + 9.0 + float(TOAST_FONT)), t.text, HORIZONTAL_ALIGNMENT_LEFT, text_w, TOAST_FONT, 3, Color(UiTheme.TEXT.r, UiTheme.TEXT.g, UiTheme.TEXT.b, a))
		y += h + 8.0
		shown += 1

func _draw_cursor() -> void:
	if Game.player_mode != C.PM_PILOT or not is_inside_tree() or get_tree().paused:
		return
	var sp := Game.world_to_screen(Game.world_mouse())
	if Art.has("cursor_aim"):
		var tex: Texture2D = Art.tex("cursor_aim")
		if tex != null and tex.get_width() > 0 and tex.get_height() > 0:
			var tsz := Vector2(float(tex.get_width()), float(tex.get_height()))
			var m := maxf(tsz.x, tsz.y)
			var sc := 1.0
			if m > 48.0:
				sc = 40.0 / m
			elif m < 20.0:
				sc = 28.0 / m
			var dsz := tsz * sc
			draw_texture_rect(tex, Rect2(sp - dsz * 0.5, dsz), false, Color(1, 1, 1, 0.95))
			return
	# Fallback reticle (used until the art atlas is present).
	var shadow := Color(0.0, 0.02, 0.03, 0.6)
	var teal := Color(0.30, 0.94, 0.88, 0.95)
	draw_arc(sp, 10.5, 0.0, TAU, 36, shadow, 4.5, true)
	draw_arc(sp, 10.5, 0.0, TAU, 36, teal, 2.0, true)
	var dirs: Array[Vector2] = [Vector2.RIGHT, Vector2.LEFT, Vector2.UP, Vector2.DOWN]
	for d: Vector2 in dirs:
		draw_line(sp + d * 12.5, sp + d * 18.5, shadow, 4.0, true)
		draw_line(sp + d * 12.5, sp + d * 18.5, teal, 2.0, true)
	draw_circle(sp, 2.4, shadow)
	draw_circle(sp, 1.6, teal)

# --- text helpers ---------------------------------------------------------------------------

func _text_left(pos: Vector2, text: String, font_size: int, color: Color) -> void:
	draw_string(_font, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, font_size, color)

func _text_right(right_x: float, baseline_y: float, text: String, font_size: int, color: Color) -> void:
	var w := _font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, font_size).x
	draw_string(_font, Vector2(right_x - w, baseline_y), text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, font_size, color)

func _text_center(cx: float, baseline_y: float, text: String, font_size: int, color: Color) -> void:
	var w := _font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, font_size).x
	draw_string(_font, Vector2(cx - w * 0.5, baseline_y), text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, font_size, color)
