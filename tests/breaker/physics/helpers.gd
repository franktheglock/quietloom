extends RefCounted
## Shared helpers for the physics breaker suites (no class_name on purpose).

static func make_world(t: TestCtx, wname: String = "BreakerWorld") -> Node2D:
	var w := Node2D.new()
	w.name = wname
	t.tree.root.add_child(w)
	Game.world = w
	return w

static func free_world(t: TestCtx, w: Node) -> void:
	if w != null and is_instance_valid(w):
		if Game.world == w:
			Game.world = null
		w.queue_free()
		await t.step(2)

static func spawn(w: Node, d: ShipDesign, opts: Dictionary = {}) -> Vessel:
	var v := Vessel.new()
	w.add_child(v)
	v.setup(d, opts)
	return v

static func is_finite_vec(v: Vector2) -> bool:
	return is_finite(v.x) and is_finite(v.y)

static func state_finite(v: Vessel) -> bool:
	if v == null or not is_instance_valid(v):
		return false
	if not is_finite_vec(v.global_position) or not is_finite_vec(v.linear_velocity):
		return false
	if not is_finite(v.rotation) or not is_finite(v.angular_velocity):
		return false
	if not is_finite(v.energy) or not is_finite(v.fuel) or not is_finite(v.shield) or not is_finite(v.heat) or not is_finite(v.power_ratio):
		return false
	for k_v: Variant in v.hp:
		if not is_finite(float(v.hp[k_v])):
			return false
	return true

## World-space cell rectangles of a vessel's current design (32 px cells, rotated/translated).
static func cell_rects(v: Vessel) -> Array[Rect2]:
	var out: Array[Rect2] = []
	if v == null or not is_instance_valid(v) or v.design == null:
		return out
	var xf: Transform2D = v.global_transform
	var is_axis := absf(xf.basis_xform(Vector2.RIGHT).y) < 1e-6 and absf(xf.basis_xform(Vector2.RIGHT).x - 1.0) < 1e-6
	for uid_v: Variant in v.design.parts:
		var p: Dictionary = v.design.parts[uid_v]
		var def_id := str(p.get("def", ""))
		if not DB.parts.has(def_id):
			continue
		var cell: Vector2i = p.get("cell", Vector2i.ZERO)
		var size: Vector2i = DB.part_size(def_id, int(p.get("rot", 0)))
		if is_axis:
			var p0: Vector2 = xf * Vector2(float(cell.x * C.PART), float(cell.y * C.PART))
			out.append(Rect2(p0, Vector2(float(size.x * C.PART), float(size.y * C.PART))))
		else:
			for dy in size.y:
				for dx in size.x:
					var c0: Vector2 = xf * Vector2(float((cell.x + dx) * C.PART), float((cell.y + dy) * C.PART))
					var c1: Vector2 = xf * Vector2(float((cell.x + dx + 1) * C.PART), float((cell.y + dy) * C.PART))
					var c2: Vector2 = xf * Vector2(float((cell.x + dx + 1) * C.PART), float((cell.y + dy + 1) * C.PART))
					var c3: Vector2 = xf * Vector2(float((cell.x + dx) * C.PART), float((cell.y + dy + 1) * C.PART))
					var minx := minf(minf(c0.x, c1.x), minf(c2.x, c3.x))
					var miny := minf(minf(c0.y, c1.y), minf(c2.y, c3.y))
					var maxx := maxf(maxf(c0.x, c1.x), maxf(c2.x, c3.x))
					var maxy := maxf(maxf(c0.y, c1.y), maxf(c2.y, c3.y))
					out.append(Rect2(minx, miny, maxx - minx, maxy - miny))
	return out

static func vessel_aabb(v: Vessel) -> Rect2:
	var rs := cell_rects(v)
	if rs.is_empty():
		return Rect2(v.global_position, Vector2.ZERO)
	var r := rs[0]
	for i in range(1, rs.size()):
		r = r.merge(rs[i])
	return r

## Max penetration depth (px) between two axis-aligned vessels, 0 if separated.
static func ship_ship_penetration(a: Vessel, b: Vessel) -> float:
	var worst := 0.0
	var ra := cell_rects(a)
	var rb := cell_rects(b)
	for x in ra:
		for y in rb:
			if x.intersects(y):
				var ox := minf(x.end.x, y.end.x) - maxf(x.position.x, y.position.x)
				var oy := minf(x.end.y, y.end.y) - maxf(x.position.y, y.position.y)
				worst = maxf(worst, minf(ox, oy))
	return worst

## Max penetration depth (px) of any cell of v into a circle obstacle, 0 if outside.
## Exact for rotated vessels: tests the circle centre against each cell rectangle in local space.
static func ship_circle_penetration(v: Vessel, centre: Vector2, radius: float) -> float:
	var worst := 0.0
	if v == null or not is_instance_valid(v) or v.design == null:
		return 0.0
	var local_c: Vector2 = v.global_transform.affine_inverse() * centre
	for uid_v: Variant in v.design.parts:
		var p: Dictionary = v.design.parts[uid_v]
		var def_id := str(p.get("def", ""))
		if not DB.parts.has(def_id):
			continue
		var cell: Vector2i = p.get("cell", Vector2i.ZERO)
		var size: Vector2i = DB.part_size(def_id, int(p.get("rot", 0)))
		for dy in size.y:
			for dx in size.x:
				var x0 := float((cell.x + dx) * C.PART)
				var y0 := float((cell.y + dy) * C.PART)
				var x1 := x0 + float(C.PART)
				var y1 := y0 + float(C.PART)
				var q := Vector2(clampf(local_c.x, x0, x1), clampf(local_c.y, y0, y1))
				var d := local_c.distance_to(q)
				if d < radius:
					worst = maxf(worst, radius - d)
	return worst

static func total_hp(v: Vessel) -> float:
	var s := 0.0
	for uid_v: Variant in v.design.parts:
		s += v.part_hp(int(uid_v))
	return s

static func part_hp_map(v: Vessel) -> Dictionary:
	var out: Dictionary = {}
	for uid_v: Variant in v.design.parts:
		out[int(uid_v)] = v.part_hp(int(uid_v))
	return out
