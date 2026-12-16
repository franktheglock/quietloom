class_name Salvage
extends Node2D
## Salvage pickups dropped when a ship part is destroyed. Each pickup carries about half of the
## part's resource cost (at least one unit of its most valuable resource) plus a 20% chance of the
## part itself as "part:<def_id>". Pickups drift, expire after 90 s, get pulled in by vessels with
## an active tractor part and are collected into `vessel.cargo` when there is free cargo space.
## Without a tractor a vessel must touch the pickup (within 40 px of its hull).

const PICKUP_LIFETIME := 90.0
const PART_CHANCE := 0.2
const TOUCH_RADIUS := 40.0
const TRACTOR_GRAB_RADIUS := 26.0
const TRACTOR_PULL_SPEED := 420.0
const DRIFT_DAMP := 0.5
const MAX_PICKUPS := 500

var pickups: Array[Dictionary] = []
var rng: RandomNumberGenerator = RandomNumberGenerator.new()
var _glow_tex: Texture2D = null
var _glow_mat: CanvasItemMaterial = null

func _ready() -> void:
	rng.randomize()
	_ensure_visuals()

func _ensure_visuals() -> void:
	if _glow_mat == null:
		_glow_mat = CanvasItemMaterial.new()
		_glow_mat.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	if _glow_tex == null:
		_glow_tex = Art.fx("glow")

func pickup_count() -> int:
	return pickups.size()

## Spawns a pickup for a destroyed part definition at world position `pos`.
## Returns the pickup dictionary (with keys pos, prev, vel, age, items, team, sprite, color).
func spawn(pos: Vector2, part_def: String, team: int = C.TEAM_NEUTRAL) -> Dictionary:
	_ensure_visuals()
	var items: Dictionary = {}
	var best_res: String = ""
	var best_value: int = -1
	var def: Dictionary = DB.part(part_def)
	var cost_v: Variant = def.get("cost", {})
	if cost_v is Dictionary:
		var cost: Dictionary = cost_v
		for r_v: Variant in cost.keys():
			var rid: String = str(r_v)
			var qty: int = int(cost[r_v])
			if qty <= 0:
				continue
			var value: int = int(DB.res(rid).get("value", 0))
			if value > best_value:
				best_value = value
				best_res = rid
			var half: int = qty / 2
			if half > 0:
				items[rid] = half
	if best_res != "" and int(items.get(best_res, 0)) < 1:
		items[best_res] = 1
	if part_def != "" and rng.randf() < PART_CHANCE:
		var pid: String = "part:" + part_def
		items[pid] = int(items.get(pid, 0)) + 1
	var dir: float = rng.randf_range(0.0, TAU)
	var speed: float = rng.randf_range(10.0, 34.0)
	var col: Color = Color(0.8, 0.85, 0.9, 1.0)
	if best_res != "":
		var rv: Dictionary = DB.res(best_res)
		var cv: Variant = rv.get("color", null)
		if cv is Array and (cv as Array).size() >= 3:
			col = Color(float((cv as Array)[0]), float((cv as Array)[1]), float((cv as Array)[2]), 1.0)
	var pk: Dictionary = {
		"pos": pos,
		"prev": pos,
		"vel": Vector2.from_angle(dir) * speed,
		"age": 0.0,
		"items": items,
		"team": team,
		"sprite": null,
		"color": col,
	}
	var spr := Sprite2D.new()
	spr.name = "Pickup"
	spr.texture = _glow_tex
	spr.material = _glow_mat
	spr.modulate = Color(col.r * 1.6 + 0.15, col.g * 1.6 + 0.15, col.b * 1.6 + 0.15, 1.0)
	spr.scale = Vector2(0.34, 0.34)
	spr.position = pos
	spr.z_index = 5
	add_child(spr)
	pk["sprite"] = spr
	pickups.append(pk)
	# Cap absurd pile-ups: drop the oldest pickups.
	while pickups.size() > MAX_PICKUPS:
		_remove_at(0)
	return pk

## Removes every pickup.
func clear() -> void:
	for i in range(pickups.size() - 1, -1, -1):
		_remove_at(i)

func _remove_at(i: int) -> void:
	if i < 0 or i >= pickups.size():
		return
	var pk: Dictionary = pickups[i]
	var spr: Variant = pk.get("sprite", null)
	if spr != null and is_instance_valid(spr):
		var spr_node: Node = spr as Node
		if spr_node.get_parent() == self:
			remove_child(spr_node)
		spr_node.queue_free()
	pickups.remove_at(i)

func _physics_process(delta: float) -> void:
	if pickups.is_empty():
		return
	# Per-tick vessel table: the (expensive) tractor-range part scan and design-bounds lookup run
	# once per vessel per tick, then each pickup rejects vessels by a cheap bounding-circle test
	# before any exact hull-distance test. Cost is O(pickups x vessels) scalar work only.
	var vinfo: Array[Dictionary] = []
	if is_inside_tree():
		for n: Node in get_tree().get_nodes_in_group("vessels"):
			if not (n is Vessel):
				continue
			var v: Vessel = n
			if v.design == null or v.is_derelict or not v.is_inside_tree() or v.is_queued_for_deletion():
				continue
			var cap: int = int(v.stats.get("cargo_cap", 0.0))
			if cap <= 0:
				continue
			var b: Rect2i = v.design.bounds()
			if b.size.x <= 0 or b.size.y <= 0:
				continue
			var rad: float = sqrt(float(b.size.x * b.size.x + b.size.y * b.size.y)) * float(C.PART) * 0.5
			vinfo.append({"v": v, "cap": cap, "trange": _tractor_range(v), "centre": _vessel_centre(v), "radius": rad})
	for i in range(pickups.size() - 1, -1, -1):
		var pk: Dictionary = pickups[i]
		var age: float = float(pk["age"]) + delta
		pk["age"] = age
		if age >= PICKUP_LIFETIME:
			_remove_at(i)
			continue
		var pos: Vector2 = pk["pos"]
		var vel: Vector2 = pk["vel"]
		pk["prev"] = pos
		pos += vel * delta
		var damp: float = maxf(0.0, 1.0 - DRIFT_DAMP * delta)
		vel *= damp
		var collect_for: Vessel = null
		for inf: Dictionary in vinfo:
			var v: Vessel = inf["v"]
			if not is_instance_valid(v) or v.is_queued_for_deletion():
				continue
			if v.cargo_used() >= int(inf["cap"]):
				continue
			var trange: float = float(inf["trange"])
			var reach: float = maxf(trange, TOUCH_RADIUS)
			var c: Vector2 = inf["centre"]
			if c.distance_to(pos) > reach + float(inf["radius"]):
				continue
			var hull_d: float = _hull_distance(v, pos, reach)
			if hull_d == INF:
				continue
			if trange > 0.0 and hull_d <= trange:
				if hull_d <= TRACTOR_GRAB_RADIUS:
					collect_for = v
					break
				var to: Vector2 = c - pos
				if to.length_squared() > 0.0001:
					var dirv: Vector2 = to.normalized()
					vel = dirv * TRACTOR_PULL_SPEED
					pos += vel * delta
				if _hull_distance(v, pos, TRACTOR_GRAB_RADIUS) <= TRACTOR_GRAB_RADIUS:
					collect_for = v
					break
				continue
			if hull_d <= TOUCH_RADIUS:
				collect_for = v
				break
		pk["pos"] = pos
		pk["vel"] = vel
		if collect_for != null:
			var items: Dictionary = pk["items"]
			var got: Dictionary = {}
			var keys: Array = items.keys()
			for id_v: Variant in keys:
				var id: String = str(id_v)
				var qty: int = int(items.get(id_v, 0))
				if qty <= 0:
					continue
				var took: int = collect_for.add_cargo(id, qty)
				if took > 0:
					got[id] = took
					var left: int = qty - took
					if left <= 0:
						items.erase(id_v)
					else:
						items[id_v] = left
			if not got.is_empty():
				Ev.emit("cargo_collected", {"vessel": collect_for, "items": got})
			if items.is_empty():
				_remove_at(i)
				continue
		var spr_v: Variant = pk.get("sprite", null)
		if spr_v != null and is_instance_valid(spr_v):
			(spr_v as Sprite2D).position = pos

# --- helpers ---------------------------------------------------------------------------------

func _vessel_centre(v: Vessel) -> Vector2:
	if v.design == null:
		return v.global_position
	var b: Rect2i = v.design.bounds()
	var lc: Vector2 = (Vector2(b.position) + Vector2(b.size) * 0.5) * float(C.PART)
	return v.global_transform * lc

## Cheapest active (alive, not disabled, channel on) tractor range on the vessel, or 0.
func _tractor_range(v: Vessel) -> float:
	if v.design == null:
		return 0.0
	var best: float = 0.0
	for uid_v: Variant in v.design.parts:
		var p: Dictionary = v.design.parts[uid_v]
		var def: Dictionary = DB.parts.get(str(p.get("def", "")), {})
		var tr: float = float(def.get("tractor", 0.0))
		if tr <= best:
			continue
		var uid: int = int(uid_v)
		if float(v.hp.get(uid, 0.0)) <= 0.0 or v.is_part_disabled(uid):
			continue
		var ch: String = str(p.get("channel", ""))
		if ch != "" and not bool(v.channels.get(ch, false)):
			continue
		best = tr
	return best

## Distance in px from a world point to the vessel's nearest living hull cell (INF if farther
## than max_dist or no living part).
func _hull_distance(v: Vessel, world_pos: Vector2, max_dist: float = 300.0) -> float:
	if v.design == null:
		return INF
	var local: Vector2 = v.global_transform.affine_inverse() * world_pos
	var part_px: float = float(C.PART)
	var b: Rect2i = v.design.bounds()
	if b.size.x <= 0 or b.size.y <= 0:
		return INF
	var bx0: float = float(b.position.x) * part_px
	var by0: float = float(b.position.y) * part_px
	var bx1: float = float(b.position.x + b.size.x) * part_px
	var by1: float = float(b.position.y + b.size.y) * part_px
	var ox: float = local.x - clampf(local.x, bx0, bx1)
	var oy: float = local.y - clampf(local.y, by0, by1)
	if ox * ox + oy * oy > max_dist * max_dist:
		return INF
	var cell := Vector2i(floori(local.x / part_px), floori(local.y / part_px))
	var r: int = int(ceil(max_dist / part_px)) + 1
	var x0: int = maxi(b.position.x, cell.x - r)
	var x1: int = mini(b.position.x + b.size.x - 1, cell.x + r)
	var y0: int = maxi(b.position.y, cell.y - r)
	var y1: int = mini(b.position.y + b.size.y - 1, cell.y + r)
	var best_d2: float = INF
	for cy in range(y0, y1 + 1):
		for cx in range(x0, x1 + 1):
			var uid: int = v.design.part_at(Vector2i(cx, cy))
			if uid == 0 or float(v.hp.get(uid, 0.0)) <= 0.0:
				continue
			var nx: float = clampf(local.x, float(cx) * part_px, float(cx + 1) * part_px)
			var ny: float = clampf(local.y, float(cy) * part_px, float(cy + 1) * part_px)
			var ddx: float = local.x - nx
			var ddy: float = local.y - ny
			var d2: float = ddx * ddx + ddy * ddy
			if d2 < best_d2:
				best_d2 = d2
	if best_d2 == INF:
		return INF
	return sqrt(best_d2)
