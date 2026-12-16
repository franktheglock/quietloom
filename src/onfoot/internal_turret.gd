class_name InternalTurret
extends Node
## Ceiling gun inside a room (one per `prop_turret` prop). Shoots hostile characters in its own
## room that it has line of sight to: 6 damage per shot, 3 shots per second. Only works while the
## room is lit and the vessel has power (`vessel.power_ratio > 0.2`).
##
## Events consumed:
##   "room_emp"    {vessel, room, seconds}  - disables turrets in that room for the duration.
##   "turret_hack" {vessel, prop, seconds}  - flips the turret to fight for the player's team.
## Events emitted:
##   "fx_tracer"   {from, to, color}

const FIRE_INTERVAL := 1.0 / 3.0
const DAMAGE := 6.0
const POWER_MIN := 0.2
const TRACER_COLOR := Color(1.0, 0.62, 0.32, 1.0)

var vessel: Vessel = null
var room: int = -1
var prop_tile: Vector2i = Vector2i.ZERO
var part_uid: int = 0
var prop_key: String = ""
var muzzle_local: Vector2 = Vector2.ZERO
var emp_left: float = 0.0
var hack_left: float = 0.0
var shots_fired: int = 0

var _cooldown: float = 0.0
var _bound: bool = false

func _enter_tree() -> void:
	_bind()

func _exit_tree() -> void:
	_unbind()

func _bind() -> void:
	if _bound:
		return
	_bound = true
	Ev.on("room_emp", _on_room_emp)
	Ev.on("turret_hack", _on_turret_hack)

func _unbind() -> void:
	if not _bound:
		return
	_bound = false
	Ev.off("room_emp", _on_room_emp)
	Ev.off("turret_hack", _on_turret_hack)

## Initial configuration (also binds events when called before the node enters the tree).
func setup(p_vessel: Vessel, p_room: int, p_tile: Vector2i, p_uid: int) -> void:
	vessel = p_vessel
	room = p_room
	prop_tile = p_tile
	part_uid = p_uid
	prop_key = "%d,%d|%d" % [p_tile.x, p_tile.y, p_uid]
	_bind()
	_refresh_muzzle()

## Re-applies prop details after an interior rebuild; keeps EMP / hack timers and shot cooldown.
func configure(p_vessel: Vessel, p_room: int, p_tile: Vector2i, p_uid: int) -> void:
	vessel = p_vessel
	room = p_room
	prop_tile = p_tile
	part_uid = p_uid
	prop_key = "%d,%d|%d" % [p_tile.x, p_tile.y, p_uid]
	_refresh_muzzle()

func is_hacked() -> bool:
	return hack_left > 0.0

func is_emped() -> bool:
	return emp_left > 0.0

func _refresh_muzzle() -> void:
	muzzle_local = Vector2((float(prop_tile.x) + 0.5) * float(C.ITILE), (float(prop_tile.y) + 0.5) * float(C.ITILE))
	if vessel == null or not is_instance_valid(vessel) or vessel.design == null:
		return
	var interior: ShipInterior = vessel.get_interior()
	if interior == null or not interior.rooms.has(room):
		return
	# The prop tile itself is a solid console, so the muzzle sits in the nearest open floor tile
	# of the same room (otherwise the sight ray starts inside a solid tile).
	var t: Vector2i = find_open_tile(interior, prop_tile, room)
	if t.x == 2147483647:
		return
	muzzle_local = Vector2((float(t.x) + 0.5) * float(C.ITILE), (float(t.y) + 0.5) * float(C.ITILE))

## Nearest walkable room tile to `from_tile` (orthogonal neighbours first), or (INT_MAX, INT_MAX).
static func find_open_tile(interior: ShipInterior, from_tile: Vector2i, room_id: int, max_ring: int = 6) -> Vector2i:
	var invalid := Vector2i(2147483647, 2147483647)
	if interior == null:
		return invalid
	for r in range(1, max_ring + 1):
		var ortho: Array[Vector2i] = [Vector2i(0, -r), Vector2i(0, r), Vector2i(-r, 0), Vector2i(r, 0)]
		for d: Vector2i in ortho:
			var t: Vector2i = from_tile + d
			if interior.is_walkable(t) and (room_id < 0 or interior.tile_room_id(t) == room_id):
				return t
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if absi(dx) != r and absi(dy) != r:
					continue
				if dx == 0 or dy == 0:
					continue
				var t2: Vector2i = from_tile + Vector2i(dx, dy)
				if interior.is_walkable(t2) and (room_id < 0 or interior.tile_room_id(t2) == room_id):
					return t2
	return invalid

func _on_room_emp(data: Dictionary) -> void:
	if vessel == null or not is_instance_valid(vessel):
		return
	if data.get("vessel") != vessel:
		return
	var rv: Variant = data.get("room", -1)
	if not (rv is int or rv is float):
		return
	if int(rv) != room:
		return
	var sv: Variant = data.get("seconds", 0.0)
	if not (sv is int or sv is float):
		return
	var seconds := float(sv)
	if seconds <= 0.0:
		return
	emp_left = maxf(emp_left, seconds)

func _on_turret_hack(data: Dictionary) -> void:
	if vessel == null or not is_instance_valid(vessel):
		return
	if data.get("vessel") != vessel:
		return
	var prv: Variant = data.get("prop", null)
	var matched := false
	if prv is Dictionary:
		var d: Dictionary = prv
		var tv: Variant = d.get("tile", null)
		if tv is Vector2i and tv == prop_tile:
			matched = true
		else:
			var uv: Variant = d.get("part_uid", null)
			if part_uid != 0 and (uv is int or uv is float) and int(uv) == part_uid:
				matched = true
	elif prv is Vector2i:
		if (prv as Vector2i) == prop_tile:
			matched = true
	elif prv is int or prv is float:
		if part_uid != 0 and int(prv) == part_uid:
			matched = true
	if not matched:
		return
	var sv: Variant = data.get("seconds", 0.0)
	if not (sv is int or sv is float):
		return
	var seconds := float(sv)
	if seconds <= 0.0:
		return
	hack_left = maxf(hack_left, seconds)

func _physics_process(delta: float) -> void:
	if vessel == null or not is_instance_valid(vessel) or vessel.is_queued_for_deletion():
		return
	if vessel.design == null:
		return
	if emp_left > 0.0:
		emp_left = maxf(0.0, emp_left - delta)
	if hack_left > 0.0:
		hack_left = maxf(0.0, hack_left - delta)
	if _cooldown > 0.0:
		_cooldown = maxf(0.0, _cooldown - delta)
	if emp_left > 0.0:
		return
	if vessel.power_ratio <= POWER_MIN:
		return
	var interior: ShipInterior = vessel.get_interior()
	if interior == null or not interior.rooms.has(room):
		return
	var rv: Variant = interior.rooms[room]
	if not (rv is Dictionary):
		return
	var rdict: Dictionary = rv
	if not bool(rdict.get("lit", true)):
		return
	if _cooldown > 0.0:
		return
	var target: Character = _pick_target(interior)
	if target == null:
		return
	var from_world: Vector2 = vessel.to_global(muzzle_local)
	var to_world: Vector2 = vessel.to_global(target.interior_pos)
	Ev.emit("fx_tracer", {"from": from_world, "to": to_world, "color": TRACER_COLOR})
	_cooldown += FIRE_INTERVAL
	target.take_damage(DAMAGE, "energy", vessel, muzzle_local)
	shots_fired += 1

func _pick_target(interior: ShipInterior) -> Character:
	var eff_team: int = C.TEAM_PLAYER if hack_left > 0.0 else vessel.team
	var occ: Array = interior.occupants
	var best: Character = null
	var best_d := INF
	var best_id := 0
	for o_v: Variant in occ:
		if not is_instance_valid(o_v):
			continue
		if not (o_v is Character):
			continue
		var c: Character = o_v
		if c.vessel != vessel:
			continue
		if not c.alive or c.knocked_out:
			continue
		if not C.hostile(eff_team, c.team):
			continue
		if interior.room_at(c.interior_pos) != room:
			continue
		if not interior.line_of_sight(muzzle_local, c.interior_pos):
			continue
		var d: float = muzzle_local.distance_squared_to(c.interior_pos)
		var id: int = c.get_instance_id()
		if best == null or d < best_d - 1e-4 or (absf(d - best_d) <= 1e-4 and id < best_id):
			best = c
			best_d = d
			best_id = id
	return best
