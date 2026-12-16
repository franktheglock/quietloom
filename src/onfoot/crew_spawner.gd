class_name CrewSpawner
extends Node
## Puts crews into vessels and stations (Milestone 3).
##
## Listens to "vessel_spawned" / "vessel_destroyed" and scans vessels already in the tree when it
## enters. For every vessel it owns the internal turrets for the vessel's `prop_turret` props, and
## it freezes/hides crew that are far from the camera. Exposes `crew_aware(vessel)` and
## `hostiles_aboard(vessel, team)` for ship AI and other systems.

const TEAM_KINDS: Dictionary = {
	C.TEAM_PLAYER: "player",
	C.TEAM_PIRATE: "pirate",
	C.TEAM_MERIDIAN: "meridian",
	C.TEAM_VAEL: "vael",
	C.TEAM_KORRUN: "korrun",
	C.TEAM_SWARM: "swarm",
	C.TEAM_NEUTRAL: "civilian",
}
const THINK_RADIUS := 3000.0
const MAX_SHIP_CREW := 8
const PARTS_PER_CREW := 8
const STATION_BASE_CREW := 6
const STATION_CREW_PER_SERVICE := 2
const WRECK_SCAVENGERS_MAX := 2
const SMG_CHANCE := 0.3
const DEFAULT_SKILL := 0.6
const PROP_TURRET := "prop_turret"
const PROP_HELM := "prop_helm"

var _rng: RandomNumberGenerator = RandomNumberGenerator.new()
var _records: Dictionary = {}            # Vessel -> record Dictionary
var _bound: bool = false

func _ready() -> void:
	_rng.randomize()
	_bind()
	# Vessels already in the tree when the spawner is created.
	var tree := get_tree()
	if tree != null:
		for n: Node in tree.get_nodes_in_group("vessels"):
			if n is Vessel:
				_ensure_vessel(n as Vessel)

func _exit_tree() -> void:
	_unbind()
	# Turrets are our children; free any we still track (engine normally frees children too).
	for v_v: Variant in _records.keys():
		if not is_instance_valid(v_v):
			continue
		var rec: Dictionary = _records[v_v]
		for t_v: Variant in (rec["turrets"] as Array):
			if is_instance_valid(t_v) and not (t_v as Node).is_queued_for_deletion():
				var tn: Node = t_v
				if tn.get_parent() == self:
					tn.queue_free()
	_records.clear()

func _bind() -> void:
	if _bound:
		return
	_bound = true
	Ev.on("vessel_spawned", _on_vessel_spawned)
	Ev.on("vessel_destroyed", _on_vessel_destroyed)

func _unbind() -> void:
	if not _bound:
		return
	_bound = false
	Ev.off("vessel_spawned", _on_vessel_spawned)
	Ev.off("vessel_destroyed", _on_vessel_destroyed)

func _on_vessel_spawned(data: Dictionary) -> void:
	var v: Variant = data.get("vessel", null)
	if not is_instance_valid(v):
		return
	if v is Vessel:
		_ensure_vessel(v as Vessel)

func _on_vessel_destroyed(data: Dictionary) -> void:
	var v: Variant = data.get("vessel", null)
	if not is_instance_valid(v):
		return
	if v is Vessel:
		_release_vessel(v as Vessel, true)

# =============================================================================================
# Public queries
# =============================================================================================

## True when some crew member of `vessel` is in the combat state.
func crew_aware(vessel: Vessel) -> bool:
	if vessel == null or not is_instance_valid(vessel):
		return false
	if _records.has(vessel):
		var rec: Dictionary = _records[vessel]
		for b_v: Variant in (rec["brains"] as Array):
			if not is_instance_valid(b_v):
				continue
			if not (b_v is CrewBrain):
				continue
			var b: CrewBrain = b_v
			if b.state != "combat":
				continue
			if b.character != null and is_instance_valid(b.character) and b.character.alive and not b.character.knocked_out:
				return true
		# Fall through to the occupant scan for brains not owned by this spawner.
	var iv: Variant = vessel.get("_interior")
	if iv == null or not is_instance_valid(iv):
		return false
	var ov: Variant = (iv as Object).get("occupants")
	if not (ov is Array):
		return false
	for o_v: Variant in (ov as Array):
		if not is_instance_valid(o_v) or not (o_v is Character):
			continue
		var c: Character = o_v
		if not c.alive or c.knocked_out:
			continue
		for ch: Node in c.get_children():
			if ch is CrewBrain and (ch as CrewBrain).state == "combat":
				return true
	return false

## Living hostile characters aboard `vessel` relative to `team`.
func hostiles_aboard(vessel: Vessel, team: int) -> int:
	if vessel == null or not is_instance_valid(vessel):
		return 0
	var iv: Variant = vessel.get("_interior")
	if iv == null or not is_instance_valid(iv):
		return 0
	var ov: Variant = (iv as Object).get("occupants")
	if not (ov is Array):
		return 0
	var n := 0
	for o_v: Variant in (ov as Array):
		if not is_instance_valid(o_v) or not (o_v is Character):
			continue
		var c: Character = o_v
		if not c.alive or c.vessel != vessel:
			continue
		if C.hostile(team, c.team):
			n += 1
	return n

## Crew characters currently spawned for `vessel` (empty when none).
func crew_of(vessel: Vessel) -> Array:
	if vessel == null or not is_instance_valid(vessel) or not _records.has(vessel):
		return []
	var rec: Dictionary = _records[vessel]
	var out: Array = []
	for c_v: Variant in (rec["crew"] as Array):
		if is_instance_valid(c_v):
			out.append(c_v)
	return out

# =============================================================================================
# Physics tick: sync turrets, freeze / hide far crew
# =============================================================================================

func _physics_process(_delta: float) -> void:
	var cam_pos := _camera_pos()
	var active_all: bool = cam_pos == Vector2.INF
	for v_v: Variant in _records.keys():
		if not is_instance_valid(v_v):
			_records.erase(v_v)
			continue
		var v: Vessel = v_v
		var rec: Dictionary = _records.get(v, {})
		if rec.is_empty():
			continue
		if v.is_queued_for_deletion():
			# The vessel is going away: its crew are its children and go with it; free our turrets.
			_release_vessel(v, false)
			continue
		if not v.is_inside_tree():
			if bool(rec.get("was_in_tree", false)):
				_release_vessel(v, true)
			continue
		rec["was_in_tree"] = true
		if v.design == null:
			continue
		# Keep one turret per prop_turret prop of the current interior.
		var turrets_now: Array = rec["turrets"] as Array
		if _design_has_turret(v) or not turrets_now.is_empty():
			var interior: ShipInterior = v.get_interior()
			if interior != null and interior.revision != int(rec.get("interior_rev", -1)):
				_sync_turrets(v, rec, interior)
		# Freeze / hide crew far from the camera.
		for b_v: Variant in (rec["brains"] as Array):
			if not is_instance_valid(b_v) or not (b_v is CrewBrain):
				continue
			var brain: CrewBrain = b_v
			var c: Character = brain.character
			if c == null or not is_instance_valid(c):
				continue
			var active := true
			if not active_all:
				var d2: float = c.world_pos().distance_squared_to(cam_pos)
				active = d2 <= THINK_RADIUS * THINK_RADIUS
			var want_frozen: bool = not active
			if brain.frozen != want_frozen:
				brain.frozen = want_frozen
			if c.visible != active:
				c.visible = active

func _camera_pos() -> Vector2:
	var cam: Variant = Game.camera
	if cam == null or not is_instance_valid(cam):
		return Vector2.INF
	if cam is Object and (cam as Object).has_method("get_screen_center_position"):
		var cp: Variant = (cam as Object).call("get_screen_center_position")
		if cp is Vector2:
			return cp as Vector2
	if cam is Node2D:
		return (cam as Node2D).global_position
	return Vector2.INF

func _release_vessel(v: Vessel, free_crew: bool) -> void:
	if not _records.has(v):
		return
	var rec: Dictionary = _records[v]
	_records.erase(v)
	if free_crew:
		for c_v: Variant in (rec["crew"] as Array):
			if not is_instance_valid(c_v):
				continue
			var c: Character = c_v
			if c.is_queued_for_deletion():
				continue
			if c.is_inside_tree():
				c.queue_free()
			else:
				c.free()
		(rec["crew"] as Array).clear()
		(rec["brains"] as Array).clear()
	for t_v: Variant in (rec["turrets"] as Array):
		if not is_instance_valid(t_v):
			continue
		var t: InternalTurret = t_v
		if t.is_queued_for_deletion():
			continue
		if t.is_inside_tree():
			t.queue_free()
		else:
			t.free()
	(rec["turrets"] as Array).clear()

# =============================================================================================
# Vessel bookkeeping & crew spawning
# =============================================================================================

func _ensure_vessel(v: Vessel) -> void:
	if v == null or not is_instance_valid(v):
		return
	if v.design == null:
		return
	if _records.has(v):
		return
	var rec := {
		"vessel": v,
		"crew": [],
		"brains": [],
		"turrets": [],
		"interior_rev": -1,
		"was_in_tree": v.is_inside_tree(),
	}
	_records[v] = rec
	if v.team != C.TEAM_PLAYER:
		_spawn_crew(v, rec)
	if v.team != C.TEAM_PLAYER or _design_has_turret(v):
		var interior: ShipInterior = v.get_interior()
		if interior != null and interior.revision != int(rec["interior_rev"]):
			_sync_turrets(v, rec, interior)

func _design_has_turret(v: Vessel) -> bool:
	if v == null or v.design == null:
		return false
	for uid_v: Variant in v.design.parts:
		var p: Dictionary = v.design.parts[uid_v]
		var def: Dictionary = DB.parts.get(str(p.get("def", "")), {})
		if float(def.get("interior_turret", 0.0)) > 0.0:
			return true
	return false

func _spawn_crew(v: Vessel, rec: Dictionary) -> void:
	var design: ShipDesign = v.design
	if design == null or v.team == C.TEAM_PLAYER:
		return
	if v.kind == "drone":
		return
	var has_pilot_core := false
	var has_station_core := false
	for uid_v: Variant in design.parts:
		var p: Dictionary = design.parts[uid_v]
		var def: Dictionary = DB.parts.get(str(p.get("def", "")), {})
		var core := str(def.get("core", ""))
		if core == "pilot":
			has_pilot_core = true
		elif core == "station":
			has_station_core = true
	var scavengers := false
	var count := 0
	if v.is_derelict:
		scavengers = true
		count = _rng.randi_range(0, WRECK_SCAVENGERS_MAX)
	elif has_station_core:
		count = -1          # computed after the interior exists (service props)
	elif has_pilot_core:
		count = clampi(1 + int(design.part_count() / PARTS_PER_CREW), 1, MAX_SHIP_CREW)
	else:
		return
	var interior: ShipInterior = v.get_interior()
	if interior == null or interior.rooms.is_empty():
		return
	if count < 0:
		var services := 0
		for p_v: Variant in interior.props:
			if p_v is Dictionary and str((p_v as Dictionary).get("service", "")) != "":
				services += 1
		count = STATION_BASE_CREW + STATION_CREW_PER_SERVICE * services
	if count <= 0:
		return
	var peaceful: bool = has_station_core and not scavengers and not C.hostile(v.team, C.TEAM_PLAYER)
	var crew_kind: String = str(TEAM_KINDS.get(v.team, "civilian"))
	var pilot_core: bool = has_pilot_core and not has_station_core and not scavengers and not v.is_derelict
	var helm_prop: Dictionary = {}
	if pilot_core:
		for p_v2: Variant in interior.props:
			if p_v2 is Dictionary and str((p_v2 as Dictionary).get("kind", "")) == PROP_HELM:
				helm_prop = p_v2
				break
	var used_pos: Array = []
	for i in count:
		var is_pilot: bool = pilot_core and i == 0
		var pos := Vector2.INF
		var post_pos := Vector2.ZERO
		var post_face := 0.0
		if is_pilot:
			post_pos = _pilot_post(interior, helm_prop)
			if post_pos == Vector2.INF:
				post_pos = _random_point(interior, used_pos)
			if post_pos == Vector2.INF:
				break
			pos = post_pos
			if not helm_prop.is_empty():
				var tv: Variant = helm_prop.get("tile", Vector2i.ZERO)
				if tv is Vector2i:
					var pc := Vector2((float((tv as Vector2i).x) + 0.5) * float(C.ITILE), (float((tv as Vector2i).y) + 0.5) * float(C.ITILE))
					var to_pos: Vector2 = post_pos - pc
					if to_pos.length_squared() > 0.0001:
						post_face = to_pos.angle()
		else:
			pos = _random_point(interior, used_pos)
			if pos == Vector2.INF:
				break
		used_pos.append(pos)
		var c := Character.new()
		c.name = "Crew"
		c.setup(crew_kind, v.team, v, pos)
		c.alive_crew = true
		if is_pilot:
			c.is_pilot = true
			if v.pilot == null or not is_instance_valid(v.pilot):
				v.pilot = c
		var weapon_id: String = "smg" if _rng.randf() < SMG_CHANCE else "pistol"
		c.weapon = weapon_id
		if weapon_id == "smg" and int(c.ammo.get("smg", 0)) < 60:
			c.ammo["smg"] = 90
		var b := CrewBrain.new()
		b.name = "CrewBrain"
		b.character = c
		b.skill = DEFAULT_SKILL
		b.is_guard = is_pilot
		b.is_pilot = is_pilot
		b.is_pacifist = peaceful
		if is_pilot:
			b.has_post = true
			b.post_pos = post_pos
			b.post_face = post_face
		c.add_child(b)
		(rec["crew"] as Array).append(c)
		(rec["brains"] as Array).append(b)

func _pilot_post(interior: ShipInterior, helm_prop: Dictionary) -> Vector2:
	if helm_prop.is_empty():
		return Vector2.INF
	var tv: Variant = helm_prop.get("tile", null)
	var tile := Vector2i.ZERO
	if tv is Vector2i:
		tile = tv
	else:
		return Vector2.INF
	var room_id: int = int(helm_prop.get("room", -1))
	var stand: Vector2i = _find_open_tile(interior, tile, room_id)
	if stand.x == 2147483647:
		return Vector2.INF
	return Vector2((float(stand.x) + 0.5) * float(C.ITILE), (float(stand.y) + 0.5) * float(C.ITILE))

## Nearest walkable tile in `room_id` around `tile` (orthogonal neighbours first), or INT_MAX pair.
static func _find_open_tile(interior: ShipInterior, tile: Vector2i, room_id: int, max_ring: int = 6) -> Vector2i:
	var invalid := Vector2i(2147483647, 2147483647)
	if interior == null:
		return invalid
	for r in range(1, max_ring + 1):
		var ortho: Array[Vector2i] = [Vector2i(0, -r), Vector2i(0, r), Vector2i(-r, 0), Vector2i(r, 0)]
		for d: Vector2i in ortho:
			var t: Vector2i = tile + d
			if interior.is_walkable(t) and (room_id < 0 or interior.tile_room_id(t) == room_id):
				return t
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if absi(dx) != r and absi(dy) != r:
					continue
				if dx == 0 or dy == 0:
					continue
				var t2: Vector2i = tile + Vector2i(dx, dy)
				if interior.is_walkable(t2) and (room_id < 0 or interior.tile_room_id(t2) == room_id):
					return t2
	return invalid

func _walkable(interior: ShipInterior, p: Vector2) -> bool:
	var tile := Vector2i(floori(p.x / float(C.ITILE)), floori(p.y / float(C.ITILE)))
	return interior.is_walkable(tile)

func _random_point(interior: ShipInterior, avoid: Array = []) -> Vector2:
	if interior == null or interior.rooms.is_empty():
		return Vector2.INF
	var ids: Array = interior.rooms.keys()
	for attempt in 24:
		var rid: int = int(ids[_rng.randi_range(0, ids.size() - 1)])
		var pt: Vector2 = interior.random_point_in_room(rid, _rng)
		if not _walkable(interior, pt):
			continue
		var ok := true
		for a_v: Variant in avoid:
			if a_v is Vector2 and (a_v as Vector2).distance_squared_to(pt) < 64.0:
				ok = false
				break
		if ok:
			return pt
	for rid_v: Variant in ids:
		var pt2: Vector2 = interior.random_point_in_room(int(rid_v), _rng)
		if _walkable(interior, pt2):
			return pt2
	return Vector2.INF

# =============================================================================================
# Internal turrets
# =============================================================================================

func _sync_turrets(v: Vessel, rec: Dictionary, interior: ShipInterior) -> void:
	rec["interior_rev"] = interior.revision
	var current: Dictionary = {}
	for p_v: Variant in interior.props:
		if not (p_v is Dictionary):
			continue
		var p: Dictionary = p_v
		if str(p.get("kind", "")) != PROP_TURRET:
			continue
		var tv: Variant = p.get("tile", Vector2i.ZERO)
		if not (tv is Vector2i):
			continue
		var tile: Vector2i = tv
		var uid: int = int(p.get("part_uid", 0))
		var key: String = "%d,%d|%d" % [tile.x, tile.y, uid]
		current[key] = p
	var kept: Array = []
	for t_v: Variant in (rec["turrets"] as Array):
		if not is_instance_valid(t_v):
			continue
		var t: InternalTurret = t_v
		if current.has(t.prop_key) and t.vessel == v:
			var p2: Dictionary = current[t.prop_key]
			var tv2: Variant = p2.get("tile", Vector2i.ZERO)
			var tile2: Vector2i = tv2 if tv2 is Vector2i else Vector2i.ZERO
			t.configure(v, int(p2.get("room", -1)), tile2, int(p2.get("part_uid", 0)))
			kept.append(t)
			current.erase(t.prop_key)
		else:
			if t.is_inside_tree():
				t.queue_free()
			else:
				t.free()
	var out: Array = kept
	for key2_v: Variant in current.keys():
		var p3: Dictionary = current[key2_v]
		var tv3: Variant = p3.get("tile", Vector2i.ZERO)
		var tile3: Vector2i = tv3 if tv3 is Vector2i else Vector2i.ZERO
		var nt := InternalTurret.new()
		nt.name = "InternalTurret"
		add_child(nt)
		nt.setup(v, int(p3.get("room", -1)), tile3, int(p3.get("part_uid", 0)))
		out.append(nt)
	rec["turrets"] = out
