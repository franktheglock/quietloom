## HudIcons (preloaded by hud.gd)
extends RefCounted
## Tiny vector glyphs for the HUD, drawn with canvas primitives (no textures, no allocations
## beyond a few small point arrays). Every icon is centred on `c` and fits a box of
## 2*s x 2*s, so callers lay them out like a character of text.

const W := 1.6   # stroke width

static func draw(ci: CanvasItem, icon: String, c: Vector2, s: float, col: Color) -> void:
	match icon:
		"shield":
			_poly_line(ci, [Vector2(-0.85, -0.8), Vector2(0.0, -1.0), Vector2(0.85, -0.8), Vector2(0.8, 0.1), Vector2(0.0, 1.0), Vector2(-0.8, 0.1)], c, s, col, true)
			_fill(ci, [Vector2(0.0, -0.55), Vector2(0.45, -0.45), Vector2(0.42, 0.05), Vector2(0.0, 0.55)], c, s, Color(col.r, col.g, col.b, col.a * 0.55))
		"power":
			_fill(ci, [Vector2(0.25, -1.0), Vector2(-0.65, 0.15), Vector2(-0.05, 0.15), Vector2(-0.3, 1.0), Vector2(0.65, -0.18), Vector2(0.05, -0.18)], c, s, col)
		"heat":
			ci.draw_circle(c + Vector2(0.0, 0.32) * s, 0.62 * s, col)
			_fill(ci, [Vector2(-0.6, 0.22), Vector2(0.0, -1.0), Vector2(0.6, 0.22)], c, s, col)
			ci.draw_circle(c + Vector2(0.0, 0.42) * s, 0.26 * s, Color(0, 0, 0, 0.55 * col.a))
		"fuel":
			_rect_line(ci, Rect2(c + Vector2(-0.65, -0.55) * s, Vector2(1.3, 1.55) * s), col)
			ci.draw_line(c + Vector2(-0.35, -0.55) * s, c + Vector2(-0.05, -0.95) * s, col, W)
			ci.draw_line(c + Vector2(-0.05, -0.95) * s, c + Vector2(0.4, -0.95) * s, col, W)
			ci.draw_rect(Rect2(c + Vector2(-0.4, 0.05) * s, Vector2(0.8, 0.7) * s), Color(col.r, col.g, col.b, col.a * 0.6), true)
		"hull":
			_poly_line(ci, [Vector2(0.0, -1.0), Vector2(0.87, -0.5), Vector2(0.87, 0.5), Vector2(0.0, 1.0), Vector2(-0.87, 0.5), Vector2(-0.87, -0.5)], c, s, col, true)
			_fill(ci, [Vector2(0.0, -0.45), Vector2(0.4, -0.22), Vector2(0.4, 0.22), Vector2(0.0, 0.45), Vector2(-0.4, 0.22), Vector2(-0.4, -0.22)], c, s, col)
		"health":
			ci.draw_rect(Rect2(c + Vector2(-0.28, -0.9) * s, Vector2(0.56, 1.8) * s), col, true)
			ci.draw_rect(Rect2(c + Vector2(-0.9, -0.28) * s, Vector2(1.8, 0.56) * s), col, true)
		"oxygen":
			# Gas bottle: rounded body, valve cap, fill level.
			ci.draw_arc(c + Vector2(0.0, -0.25) * s, 0.55 * s, PI, TAU, 10, col, W, true)
			ci.draw_line(c + Vector2(-0.55, -0.25) * s, c + Vector2(-0.55, 1.0) * s, col, W)
			ci.draw_line(c + Vector2(0.55, -0.25) * s, c + Vector2(0.55, 1.0) * s, col, W)
			ci.draw_line(c + Vector2(-0.55, 1.0) * s, c + Vector2(0.55, 1.0) * s, col, W)
			ci.draw_rect(Rect2(c + Vector2(-0.2, -1.05) * s, Vector2(0.4, 0.3) * s), col, true)
			ci.draw_rect(Rect2(c + Vector2(-0.3, 0.2) * s, Vector2(0.6, 0.6) * s), Color(col.r, col.g, col.b, col.a * 0.6), true)
		"hazard":
			_poly_line(ci, [Vector2(0.0, -1.0), Vector2(1.0, 0.85), Vector2(-1.0, 0.85)], c, s, col, true)
			ci.draw_line(c + Vector2(0.0, -0.4) * s, c + Vector2(0.0, 0.25) * s, col, W)
			ci.draw_circle(c + Vector2(0.0, 0.55) * s, 0.12 * s + 0.6, col)
		"cargo":
			_rect_line(ci, Rect2(c + Vector2(-0.9, -0.75) * s, Vector2(1.8, 1.6) * s), col)
			ci.draw_line(c + Vector2(-0.9, -0.2) * s, c + Vector2(0.9, -0.2) * s, col, W * 0.8)
			ci.draw_rect(Rect2(c + Vector2(-0.22, -0.2) * s, Vector2(0.44, 0.4) * s), col, true)
		"credits":
			ci.draw_arc(c, 0.9 * s, 0.0, TAU, 20, col, W, true)
			ci.draw_line(c + Vector2(0.0, -0.55) * s, c + Vector2(0.0, 0.55) * s, col, W)
			ci.draw_line(c + Vector2(-0.3, -0.3) * s, c + Vector2(0.3, -0.3) * s, col, W * 0.8)
			ci.draw_line(c + Vector2(-0.3, 0.3) * s, c + Vector2(0.3, 0.3) * s, col, W * 0.8)
		"ship":
			_fill(ci, [Vector2(1.0, 0.0), Vector2(-0.8, -0.75), Vector2(-0.4, 0.0), Vector2(-0.8, 0.75)], c, s, col)
		"drone":
			_poly_line(ci, [Vector2(0.0, -0.9), Vector2(0.9, 0.0), Vector2(0.0, 0.9), Vector2(-0.9, 0.0)], c, s, col, true)
			ci.draw_circle(c, 0.28 * s, col)
		"crew":
			ci.draw_circle(c + Vector2(0.0, -0.45) * s, 0.36 * s, col)
			ci.draw_arc(c + Vector2(0.0, 0.95) * s, 0.8 * s, PI, TAU, 12, col, W * 1.3, true)
		"contract":
			_rect_line(ci, Rect2(c + Vector2(-0.7, -0.95) * s, Vector2(1.4, 1.9) * s), col)
			for k in 3:
				var ly := -0.45 + float(k) * 0.4
				ci.draw_line(c + Vector2(-0.4, ly) * s, c + Vector2(0.4 - (0.25 if k == 2 else 0.0), ly) * s, col, 1.0)
		"speed":
			for k in 2:
				var ox := -0.55 + float(k) * 0.7
				_poly_line(ci, [Vector2(ox - 0.15, -0.7), Vector2(ox + 0.45, 0.0), Vector2(ox - 0.15, 0.7)], c, s, col, false)
		"tactical":
			ci.draw_arc(c, 0.9 * s, 0.0, TAU, 18, col, W * 0.8, true)
			ci.draw_line(c + Vector2(-1.0, 0.0) * s, c + Vector2(1.0, 0.0) * s, col, 1.0)
			ci.draw_line(c + Vector2(0.0, -1.0) * s, c + Vector2(0.0, 1.0) * s, col, 1.0)
			ci.draw_circle(c + Vector2(0.4, -0.35) * s, 0.18 * s + 0.5, col)
		_:
			ci.draw_circle(c, 0.3 * s, col)

static func _pts(pts: Array, c: Vector2, s: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	for p_v: Variant in pts:
		out.append(c + (p_v as Vector2) * s)
	return out

static func _fill(ci: CanvasItem, pts: Array, c: Vector2, s: float, col: Color) -> void:
	ci.draw_colored_polygon(_pts(pts, c, s), col)

static func _poly_line(ci: CanvasItem, pts: Array, c: Vector2, s: float, col: Color, closed: bool) -> void:
	var p := _pts(pts, c, s)
	if closed:
		p.append(p[0])
	ci.draw_polyline(p, col, W, true)

static func _rect_line(ci: CanvasItem, r: Rect2, col: Color) -> void:
	ci.draw_rect(r, col, false, W)
