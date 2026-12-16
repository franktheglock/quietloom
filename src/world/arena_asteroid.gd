class_name Asteroid
extends StaticBody2D
## A static, procedurally drawn asteroid: irregular rocky silhouette with fake top-left lighting,
## craters and a few ore-coloured flecks. Collision is a convex polygon on layer C.L_STATIC.

const ORE_COLORS: Array[Color] = [
	Color(1.00, 0.72, 0.30),   # amber ore
	Color(1.00, 0.85, 0.42),   # pale gold
	Color(0.34, 0.86, 0.92),   # teal crystal
	Color(0.92, 0.52, 0.33),   # copper
]

var radius: float = 100.0
var rock_seed: int = 1
var points: PackedVector2Array = PackedVector2Array()

var _lit: PackedVector2Array = PackedVector2Array()
var _outline: PackedVector2Array = PackedVector2Array()
var _base_col: Color = Color(0.22, 0.23, 0.28, 1.0)
var _lit_col: Color = Color(0.31, 0.33, 0.39, 1.0)
var _craters: Array[Dictionary] = []
var _flecks: Array[Dictionary] = []

func _init() -> void:
	collision_layer = C.L_STATIC
	collision_mask = 0
	add_to_group("asteroids")
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR

func setup(p_radius: float, p_seed: int) -> void:
	radius = maxf(p_radius, 8.0)
	rock_seed = p_seed
	var rng := RandomNumberGenerator.new()
	rng.seed = p_seed
	_build_visuals(rng)
	_build_shape()
	queue_redraw()

func _build_visuals(rng: RandomNumberGenerator) -> void:
	var n := clampi(int(radius * 0.055) + 12, 12, 20)
	var ang0 := rng.randf_range(0.0, TAU)
	points.clear()
	_outline.clear()
	_lit.clear()
	for i in n:
		var ang := ang0 + (float(i) / float(n)) * TAU + rng.randf_range(-0.08, 0.08)
		var rr := radius * rng.randf_range(0.87, 1.0)
		points.append(Vector2(cos(ang), sin(ang)) * rr)
	_outline = points.duplicate()
	_outline.append(points[0])
	var warm := rng.randf() < 0.34
	var shade := rng.randf_range(-0.03, 0.035)
	if warm:
		_base_col = Color(0.245 + shade, 0.215 + shade, 0.205 + shade, 1.0)
	else:
		_base_col = Color(0.195 + shade, 0.215 + shade, 0.265 + shade, 1.0)
	_lit_col = _base_col.lightened(0.20)
	var lit_off := Vector2(-radius * 0.075, -radius * 0.085)
	for p: Vector2 in points:
		_lit.append(p * 0.82 + lit_off)

	# Craters
	_craters.clear()
	var nc := 2 + int(radius / 85.0) + rng.randi_range(0, 1)
	for i in nc:
		var a := rng.randf_range(0.0, TAU)
		var d := radius * rng.randf_range(0.12, 0.56)
		var cp := Vector2(cos(a), sin(a)) * d
		var cr := clampf(radius * rng.randf_range(0.055, 0.13), 4.0, 26.0)
		_craters.append({"pos": cp, "r": cr})

	# Ore flecks: a few small clusters on the sunlit part of the rock.
	_flecks.clear()
	var nf := 3 + rng.randi_range(0, 2)
	for i in nf:
		var oc: Color = ORE_COLORS[rng.randi_range(0, ORE_COLORS.size() - 1)]
		var a := rng.randf_range(0.0, TAU)
		var d := radius * rng.randf_range(0.10, 0.62)
		var centre := Vector2(cos(a), sin(a)) * d
		var base_r := clampf(radius * rng.randf_range(0.022, 0.04), 1.7, 6.5)
		var dots := rng.randi_range(2, 4)
		for j in dots:
			var off := Vector2(rng.randf_range(-1.0, 1.0), rng.randf_range(-1.0, 1.0)) * base_r * 2.1
			var fr := base_r * rng.randf_range(0.55, 1.0) * (1.0 if j == 0 else 0.65)
			_flecks.append({"pos": centre + off, "r": fr, "color": oc, "core": j == 0})

func _build_shape() -> void:
	var shape := ConvexPolygonShape2D.new()
	shape.set_point_cloud(points)
	var cs := CollisionShape2D.new()
	cs.name = "Shape"
	cs.shape = shape
	add_child(cs)

func _draw() -> void:
	if points.size() < 3:
		return
	draw_colored_polygon(points, _base_col)
	draw_colored_polygon(_lit, _lit_col)

	# Craters: dark bowl with a soft rim.
	var bowl := _base_col.darkened(0.34)
	var floor_col := _base_col.darkened(0.16)
	var rim := Color(1.0, 1.0, 1.0, 0.075)
	for c: Dictionary in _craters:
		var cp: Vector2 = c["pos"]
		var cr: float = float(c["r"])
		draw_circle(cp, cr, bowl)
		draw_circle(cp + Vector2(-cr * 0.14, -cr * 0.16), cr * 0.76, floor_col)
		draw_arc(cp, cr * 0.94, 0.35, 2.5, 14, rim, maxf(1.2, cr * 0.12), true)

	# Ore flecks, glowing slightly against the rock.
	for fl: Dictionary in _flecks:
		var fp: Vector2 = fl["pos"]
		var fr: float = float(fl["r"])
		var fc: Color = fl["color"]
		draw_circle(fp, fr, fc)
		draw_circle(fp + Vector2(-fr * 0.22, -fr * 0.24), fr * 0.42, Color(1.0, 1.0, 1.0, 0.55))

	# Dark outline and a faint sunlit rim on the upper-left edge.
	draw_polyline(_outline, Color(0.035, 0.045, 0.07, 0.95), maxf(1.6, radius * 0.014), true)
