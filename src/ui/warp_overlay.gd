class_name WarpOverlay
extends Node
## Full-screen overlay owned by main.gd (always processes, even while the tree is paused):
##  - a light full-viewport atmospheric tint (CanvasLayer 0, below the HUD) driven by the player
##    while flying inside a planet's atmosphere, with a short sheen when "fx_atmo_entry" fires;
##  - the warp transition drawn above everything (CanvasLayer 6): accelerating radial streaks, a
##    white midpoint flash, then the system name card ("<SYSTEM NAME> — <faction> space") fading
##    back into the new system.

const TINT_LAYER := 0
const FX_LAYER := 6
const FONT_FALLBACK_SIZE := 56

var _tint_layer: CanvasLayer = null
var _atmo_rect: ColorRect = null
var _fx_layer: CanvasLayer = null
var _fx: WarpFxView = null

var _atmo_color: Color = Color(0.42, 0.68, 1.0)
var _atmo_alpha: float = 0.0
var _entry_pulse: float = 0.0

var _warp_active: bool = false
var _warp_elapsed: float = 0.0
var _warp_duration: float = 2.2
var _warp_title: String = ""
var _warp_subtitle: String = ""

func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_tint_layer = CanvasLayer.new()
	_tint_layer.name = "AtmoTintLayer"
	_tint_layer.layer = TINT_LAYER
	_tint_layer.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(_tint_layer)
	_atmo_rect = ColorRect.new()
	_atmo_rect.name = "AtmoTint"
	_atmo_rect.color = Color(0.0, 0.0, 0.0, 0.0)
	_atmo_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tint_layer.add_child(_atmo_rect)
	_atmo_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	_fx_layer = CanvasLayer.new()
	_fx_layer.name = "WarpFxLayer"
	_fx_layer.layer = FX_LAYER
	_fx_layer.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(_fx_layer)
	_fx = WarpFxView.new()
	_fx.name = "WarpFx"
	_fx.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fx.process_mode = Node.PROCESS_MODE_ALWAYS
	_fx_layer.add_child(_fx)
	_fx.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_fx.visible = false

	Ev.on("fx_atmo_entry", _on_fx_atmo_entry)

func _exit_tree() -> void:
	Ev.off("fx_atmo_entry", _on_fx_atmo_entry)

# --- atmosphere tint -------------------------------------------------------------------------

## Sets the full-viewport atmosphere tint (alpha is clamped to a subtle 0..0.24).
func set_atmo_tint(col: Color, alpha: float) -> void:
	_atmo_color = col
	_atmo_alpha = clampf(alpha, 0.0, 0.24)
	_apply_tint()

## Current alpha of the atmospheric tint overlay (0 = no tint).
func atmo_alpha() -> float:
	if _atmo_rect == null or not is_instance_valid(_atmo_rect):
		return 0.0
	return _atmo_rect.color.a

func _apply_tint() -> void:
	if _atmo_rect == null or not is_instance_valid(_atmo_rect):
		return
	var a := clampf(_atmo_alpha + _entry_pulse * 0.13, 0.0, 0.36)
	if a <= 0.0005:
		_atmo_rect.color = Color(0.0, 0.0, 0.0, 0.0)
	else:
		_atmo_rect.color = Color(_atmo_color.r, _atmo_color.g, _atmo_color.b, a)

func _on_fx_atmo_entry(data: Dictionary) -> void:
	_entry_pulse = 1.0
	var c_v: Variant = data.get("color", null)
	if c_v is Color:
		_atmo_color = c_v as Color
	elif c_v is Array and (c_v as Array).size() >= 3:
		var arr: Array = c_v as Array
		_atmo_color = Color(float(arr[0]), float(arr[1]), float(arr[2]))
	_apply_tint()

# --- warp transition -------------------------------------------------------------------------

func begin_warp(duration: float, title: String, subtitle: String) -> void:
	_warp_active = true
	_warp_elapsed = 0.0
	_warp_duration = maxf(duration, 0.2)
	_warp_title = title
	_warp_subtitle = subtitle
	if _fx != null and is_instance_valid(_fx):
		_fx.visible = true
		_fx.set_card(_warp_title, _warp_subtitle)
		_fx.set_progress(0.0, _warp_duration)
		_fx.queue_redraw()

func finish_warp() -> void:
	_warp_active = false
	_warp_elapsed = 0.0
	if _fx != null and is_instance_valid(_fx):
		_fx.visible = false
		_fx.queue_redraw()

func is_warping() -> bool:
	return _warp_active

func _process(delta: float) -> void:
	if _entry_pulse > 0.0:
		_entry_pulse = maxf(0.0, _entry_pulse - delta * 1.6)
		_apply_tint()
	if _warp_active:
		_warp_elapsed += delta
		if _warp_elapsed >= _warp_duration:
			finish_warp()
		elif _fx != null and is_instance_valid(_fx):
			_fx.set_progress(_warp_elapsed, _warp_duration)
			_fx.queue_redraw()

## Custom-drawn warp visuals. All data is precomputed in _init; _draw does no allocations beyond
## the draw calls themselves.
class WarpFxView extends Control:
	const STREAKS := 180
	const MAX_RAYS := 1.0

	var _ang: PackedFloat32Array = PackedFloat32Array()
	var _off: PackedFloat32Array = PackedFloat32Array()
	var _spd: PackedFloat32Array = PackedFloat32Array()
	var _len: PackedFloat32Array = PackedFloat32Array()
	var _wid: PackedFloat32Array = PackedFloat32Array()
	var _cr: PackedFloat32Array = PackedFloat32Array()
	var _cg: PackedFloat32Array = PackedFloat32Array()
	var _cb: PackedFloat32Array = PackedFloat32Array()
	var _elapsed: float = 0.0
	var _duration: float = 2.2
	var _title: String = ""
	var _subtitle: String = ""

	func _init() -> void:
		var rng := RandomNumberGenerator.new()
		rng.seed = 0x51A4F1E5
		for i in STREAKS:
			_ang.append(rng.randf_range(0.0, TAU))
			_off.append(rng.randf_range(0.0, 1.0))
			_spd.append(rng.randf_range(0.55, 1.45))
			_len.append(rng.randf_range(18.0, 120.0))
			_wid.append(rng.randf_range(1.2, 3.4))
			var tint := rng.randf()
			var r := 1.0
			var g := 0.68 + 0.26 * tint
			var b := 0.34 + 0.46 * tint
			_cr.append(r)
			_cg.append(g)
			_cb.append(b)

	func set_card(title: String, subtitle: String) -> void:
		_title = title
		_subtitle = subtitle

	func set_progress(elapsed: float, duration: float) -> void:
		_elapsed = elapsed
		_duration = maxf(duration, 0.05)

	func _draw_streaks(center: Vector2, ws: float, hs: float, phase: float, speed_f: float, alpha_mul: float) -> void:
		var max_r := maxf(ws, hs) * 0.96
		for i in _ang.size():
			var cyc := fposmod(_off[i] + phase * _spd[i] * speed_f, 1.0)
			var r := pow(cyc, 2.3) * max_r
			var length := 14.0 + _len[i] * (0.35 + phase * 2.4)
			var inner := maxf(0.0, r - length)
			var a := clampf(cyc * 2.0, 0.0, 1.0) * alpha_mul
			if a <= 0.01:
				continue
			var ca := cos(_ang[i])
			var sa := sin(_ang[i])
			draw_line(center + Vector2(ca, sa) * inner, center + Vector2(ca, sa) * r,
				Color(_cr[i], _cg[i], _cb[i], a), _wid[i] * (0.6 + phase * 0.8), true)

	func _draw_text_centered(font: Font, text: String, y: float, fsize: int, col: Color, ws: float) -> void:
		var tw := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize).x
		draw_string(font, Vector2((ws - tw) * 0.5, y), text, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize, col)

	func _draw() -> void:
		var sz := size
		if sz.x < 8.0 or sz.y < 8.0:
			return
		var ws := sz.x
		var hs := sz.y
		var ctr := Vector2(ws * 0.5, hs * 0.5)
		var t := clampf(_elapsed / _duration, 0.0, 1.0)
		var font := UiTheme.font(false)

		# --- entry: darkening, accelerating radial streaks, bright core -------------------------
		if t < 0.60:
			var pre := clampf(t / 0.46, 0.0, 1.0)
			var dim := smoothstep(0.0, 0.42, pre) * 0.84
			draw_rect(Rect2(0.0, 0.0, ws, hs), Color(0.045, 0.032, 0.020, dim))
			# soft blue tunnel haze
			for k in 4:
				var rr := 110.0 + 160.0 * float(k) * (0.5 + pre)
				draw_circle(ctr, rr, Color(1.0, 0.702, 0.278, 0.030 * pre))
			_draw_streaks(ctr, ws, hs, pre * pre, 1.7, 0.34 + 0.66 * pre)
			var core_r := 18.0 + 150.0 * pre * pre
			draw_circle(ctr, core_r, Color(1.0, 0.72, 0.34, 0.10 + 0.22 * pre))
			draw_circle(ctr, core_r * 0.36, Color(1.0, 0.95, 0.84, 0.35 + 0.45 * pre))
			if pre > 0.08 and pre < 0.96:
				var ta := clampf((pre - 0.08) * 4.0, 0.0, 1.0) * (1.0 - smoothstep(0.82, 0.97, pre))
				_draw_text_centered(font, "ENTERING WARP", hs * 0.86, 20, Color(1.0, 0.82, 0.54, 0.85 * ta), ws)

		# --- midpoint white flash --------------------------------------------------------------
		if t > 0.34 and t < 0.64:
			var f := 1.0 - absf((t - 0.47) / 0.14)
			if f > 0.0:
				var a := clampf(f, 0.0, 1.0)
				draw_rect(Rect2(0.0, 0.0, ws, hs), Color(1.0, 0.94, 0.82, a))
				if a > 0.55:
					draw_rect(Rect2(0.0, 0.0, ws, hs), Color(1.0, 1.0, 1.0, (a - 0.55) * 1.2))

		# --- exit: navy veil, fast fading streaks, system name card -----------------------------
		if t >= 0.5:
			var post := clampf((t - 0.5) / 0.5, 0.0, 1.0)
			var veil := 0.95 * (1.0 - smoothstep(0.74, 1.0, post))
			if veil > 0.002:
				draw_rect(Rect2(0.0, 0.0, ws, hs), Color(0.045, 0.032, 0.020, veil))
			var exit_fade := clampf(1.0 - post * 2.2, 0.0, 1.0)
			if exit_fade > 0.01:
				_draw_streaks(ctr, ws, hs, 0.35 + post * 0.55, 1.9, 0.65 * exit_fade)
				draw_circle(ctr, 140.0 * exit_fade, Color(1.0, 0.72, 0.34, 0.30 * exit_fade))

			var card_a := smoothstep(0.02, 0.15, post) * (1.0 - smoothstep(0.76, 0.96, post))
			if card_a > 0.005:
				var title := _title.to_upper()
				var line_w := minf(ws * 0.42, 620.0)
				# accent rules either side of the title
				var rule_y := ctr.y - 8.0
				var half := line_w * 0.5
				var rule_col := Color(1.0, 0.702, 0.278, 0.70 * card_a)
				draw_line(Vector2(ctr.x - half, rule_y), Vector2(ctr.x - half + 120.0, rule_y), rule_col, 2.0, true)
				draw_line(Vector2(ctr.x + half - 120.0, rule_y), Vector2(ctr.x + half, rule_y), rule_col, 2.0, true)
				_draw_text_centered(font, "WARP COMPLETE", ctr.y - 58.0, 18, Color(1.0, 0.702, 0.278, 0.88 * card_a), ws)
				_draw_text_centered(font, title, ctr.y + 30.0, FONT_FALLBACK_SIZE, Color(0.949, 0.918, 0.847, card_a), ws)
				_draw_text_centered(font, _subtitle, ctr.y + 78.0, 24, Color(0.725, 0.671, 0.576, 0.92 * card_a), ws)
				draw_line(Vector2(ctr.x - 90.0, ctr.y + 104.0), Vector2(ctr.x + 90.0, ctr.y + 104.0), Color(1.0, 0.702, 0.278, 0.55 * card_a), 2.0, true)
