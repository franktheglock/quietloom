class_name Gadgets
extends Node
## On-foot gadgets: thrown frag / EMP / smoke grenades, placed breach charges and their delayed
## effects (explosions, hull breaches, EMP room effects, timed relights and power restore).
##
## Grenades travel in vessel-local space toward the aim point (up to 140 px), stop at walls and
## detonate after a short fuse. Breach charges are placed against a wall or door in front of the
## character, tick down a 3 s fuse (shown in the HUD prompt) and then blow the target apart.
## The manager is a child of Player and pauses with the tree.

const GADGET_ORDER: Array[String] = ["frag", "emp", "smoke", "breach"]
const START_COUNTS: Dictionary = {"frag": 3, "emp": 3, "smoke": 2, "breach": 2}
const NAMES: Dictionary = {"frag": "Frag", "emp": "EMP", "smoke": "Smoke", "breach": "Breach charge"}
const ICONS: Dictionary = {"frag": "grenade_frag", "emp": "grenade_emp", "smoke": "grenade_smoke", "breach": "breach_charge"}

const THROW_RANGE := 140.0
const THROW_SPEED := 420.0
const FUSE_FRAG := 1.5
const FUSE_EMP := 1.3
const FUSE_SMOKE := 1.1
const FUSE_BREACH := 3.0
const BREACH_REACH := 12.0
const BREACH_CAST := 16.0

const FRAG_RADIUS := 44.0
const FRAG_CHAR_DMG := 70.0
const FRAG_PART_DMG := 25.0
const FRAG_DOOR_DMG := 60.0
const FRAG_FALLOFF_MIN := 0.45
const EMP_RADIUS := 70.0
const EMP_STUN := 6.0
const EMP_LIGHT_SECONDS := 20.0
const SMOKE_SECONDS := 14.0
const BREACH_RADIUS := 30.0
const BREACH_CHAR_DMG := 40.0
const EXPLOSION_NOISE := 500.0

var player: Player = null

## Grenades in flight / waiting on their fuse:
##   {kind, vessel, pos (local px), dir, remaining, fuse, travelling, actor}
var active: Array[Dictionary] = []
## Placed breach charges:
##   {vessel, pos (local px, on the surface), room, target (see find_breach_target), fuse, actor, marker}
var charges: Array[Dictionary] = []
## Delayed world effects: {kind: "relight" | "power", vessel, room, left}
var timers: Array[Dictionary] = []

# --- throwing / placing ------------------------------------------------------------------------

## Throws a grenade of `kind` ("frag" | "emp" | "smoke") from `from_local` along `dir_local`, up to
## `dist` px (clamped to THROW_RANGE). Stops early at the first solid tile / closed door.
func throw_grenade(kind: String, vessel: Vessel, actor: Character, from_local: Vector2, dir_local: Vector2, dist: float) -> bool:
	if vessel == null or not is_instance_valid(vessel) or vessel.design == null:
		return false
	if not GADGET_ORDER.has(kind) or kind == "breach":
		return false
	var inter: ShipInterior = vessel.get_interior()
	if inter == null:
		return false
	var dir := dir_local
	if dir.length_squared() < 1e-6:
		dir = Vector2.RIGHT
	else:
		dir = dir.normalized()
	var total: float = clampf(dist, 6.0, THROW_RANGE)
	var start: Vector2 = from_local + dir * 5.0
	var fuse := FUSE_FRAG
	if kind == "emp":
		fuse = FUSE_EMP
	elif kind == "smoke":
		fuse = FUSE_SMOKE
	active.append({
		"kind": kind, "vessel": vessel, "pos": start, "dir": dir,
		"remaining": maxf(total - 5.0, 0.0), "fuse": fuse, "travelling": total - 5.0 > 0.01,
		"actor": actor,
	})
	Sfx.play_at("grenade", vessel.to_global(start), 0.6)
	return true

## Finds the wall / door surface the character is facing within BREACH_REACH px.
## Returns {} when there is none. Otherwise:
##   {"type": "door", "door": Door, "pos": Vector2 (local px on the door), "hit": Vector2}
##   {"type": "wall", "tiles": [4 x Vector2i 2x2 block], "hit_tile": Vector2i, "pos": Vector2, "hit": Vector2}
static func find_breach_target(inter: ShipInterior, from_local: Vector2, dir_local: Vector2) -> Dictionary:
	if inter == null:
		return {}
	var dir := dir_local
	if dir.length_squared() < 1e-6:
		dir = Vector2.RIGHT
	else:
		dir = dir.normalized()
	var eye: Vector2 = from_local + dir * 1.5
	var far: Vector2 = from_local + dir * BREACH_CAST
	var ih_v: Variant = inter.raycast(eye, far)
	if not (ih_v is Dictionary):
		return {}
	var ih: Dictionary = ih_v
	if not bool(ih.get("hit", false)):
		return {}
	var hit_v: Variant = ih.get("pos", from_local)
	var hit_pos: Vector2 = hit_v if hit_v is Vector2 else from_local
	var door_v: Variant = ih.get("door", null)
	if door_v != null and door_v is Object and is_instance_valid(door_v) and not bool(door_v.get("broken")):
		var dpos_v: Variant = door_v.get("pos")
		if not (dpos_v is Vector2):
			dpos_v = hit_pos
		var dpos: Vector2 = dpos_v if dpos_v is Vector2 else hit_pos
		return {"type": "door", "door": door_v, "pos": dpos, "hit": hit_pos}
	var tile_v: Variant = ih.get("tile", null)
	if not (tile_v is Vector2i):
		return {}
	var tile: Vector2i = tile_v
	if not inter.is_solid(tile):
		return {}
	# 2x2 block of tiles aligned to even tile coordinates, containing the hit tile.
	var ax: int = tile.x - posmod(tile.x, 2)
	var ay: int = tile.y - posmod(tile.y, 2)
	var block: Array[Vector2i] = [Vector2i(ax, ay), Vector2i(ax + 1, ay), Vector2i(ax, ay + 1), Vector2i(ax + 1, ay + 1)]
	var cpos := Vector2((float(tile.x) + 0.5) * float(C.ITILE), (float(tile.y) + 0.5) * float(C.ITILE))
	return {"type": "wall", "tiles": block, "hit_tile": tile, "pos": cpos, "hit": hit_pos}

## Places a breach charge against the wall / door the actor is facing. Returns true on success.
func place_breach(vessel: Vessel, actor: Character, from_local: Vector2, dir_local: Vector2, room_id: int) -> bool:
	if vessel == null or not is_instance_valid(vessel) or vessel.design == null:
		return false
	var inter: ShipInterior = vessel.get_interior()
	if inter == null:
		return false
	var target := find_breach_target(inter, from_local, dir_local)
	if target.is_empty():
		return false
	var pos: Vector2 = target.get("pos", from_local)
	charges.append({
		"vessel": vessel, "pos": pos, "room": room_id, "target": target, "fuse": FUSE_BREACH,
		"actor": actor, "total": FUSE_BREACH,
	})
	Sfx.play_at("place", vessel.to_global(pos), 0.7)
	return true

## Time left (s) on the oldest armed breach charge in `vessel`, or -1.0 when none is placed.
func breach_countdown(vessel: Vessel) -> float:
	var best := -1.0
	for c_v: Variant in charges:
		var c: Dictionary = c_v
		if c.get("vessel") == vessel:
			var f := float(c.get("fuse", 0.0))
			if best < 0.0 or f < best:
				best = f
	return best

func schedule_relight(vessel: Vessel, room: int, seconds: float) -> void:
	timers.append({"kind": "relight", "vessel": vessel, "room": room, "left": maxf(seconds, 0.0)})

func schedule_power_restore(vessel: Vessel, seconds: float) -> void:
	timers.append({"kind": "power", "vessel": vessel, "room": -1, "left": maxf(seconds, 0.0)})

## Drops everything still pending (respawn / teardown).
func clear_all() -> void:
	active.clear()
	charges.clear()
	timers.clear()

# --- simulation --------------------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	if delta <= 0.0:
		return
	if not active.is_empty():
		_tick_active(delta)
	if not charges.is_empty():
		_tick_charges(delta)
	if not timers.is_empty():
		_tick_timers(delta)

func _tick_active(delta: float) -> void:
	var i := 0
	while i < active.size():
		var g: Dictionary = active[i]
		var vessel_v: Variant = g.get("vessel", null)
		if not is_instance_valid(vessel_v) or not (vessel_v is Vessel) or (vessel_v as Vessel).is_queued_for_deletion() or (vessel_v as Vessel).design == null:
			active.remove_at(i)
			continue
		var vessel: Vessel = vessel_v as Vessel
		var inter: ShipInterior = vessel.get_interior()
		if inter == null:
			active.remove_at(i)
			continue
		var pos: Vector2 = g["pos"]
		var dir: Vector2 = g["dir"]
		if bool(g["travelling"]) and float(g["remaining"]) > 0.0:
			var step: float = minf(float(g["remaining"]), THROW_SPEED * delta)
			var ih_v: Variant = inter.raycast(pos, pos + dir * (step + 1.0))
			if ih_v is Dictionary and bool((ih_v as Dictionary).get("hit", false)):
				var hp_v: Variant = (ih_v as Dictionary).get("pos", pos)
				var hit_pos: Vector2 = hp_v if hp_v is Vector2 else pos
				var back: Vector2 = hit_pos - dir * 1.2
				# Never let the landing point sit inside a solid tile.
				if not inter.is_solid(Vector2i(floori(back.x / float(C.ITILE)), floori(back.y / float(C.ITILE)))):
					pos = back
				g["pos"] = pos
				g["remaining"] = 0.0
				g["travelling"] = false
			else:
				pos += dir * step
				g["pos"] = pos
				g["remaining"] = float(g["remaining"]) - step
				if float(g["remaining"]) <= 0.001:
					g["remaining"] = 0.0
					g["travelling"] = false
		else:
			g["fuse"] = float(g["fuse"]) - delta
			if float(g["fuse"]) <= 0.0:
				var kind := str(g["kind"])
				var actor_v: Variant = g.get("actor", null)
				var actor: Character = actor_v as Character if (is_instance_valid(actor_v) and actor_v is Character) else null
				active.remove_at(i)
				_detonate(kind, vessel, inter, pos, actor)
				continue
		i += 1

func _tick_charges(delta: float) -> void:
	var i := 0
	while i < charges.size():
		var c: Dictionary = charges[i]
		var vessel_v: Variant = c.get("vessel", null)
		if not is_instance_valid(vessel_v) or not (vessel_v is Vessel) or (vessel_v as Vessel).is_queued_for_deletion() or (vessel_v as Vessel).design == null:
			charges.remove_at(i)
			continue
		var vessel: Vessel = vessel_v as Vessel
		c["fuse"] = float(c["fuse"]) - delta
		if float(c["fuse"]) <= 0.0:
			charges.remove_at(i)
			var inter: ShipInterior = vessel.get_interior()
			if inter != null:
				var actor_v: Variant = c.get("actor", null)
				var actor: Character = actor_v as Character if (is_instance_valid(actor_v) and actor_v is Character) else null
				_detonate_breach(vessel, inter, c, actor)
			continue
		i += 1

func _tick_timers(delta: float) -> void:
	var i := 0
	while i < timers.size():
		var t: Dictionary = timers[i]
		var vessel_v: Variant = t.get("vessel", null)
		if not is_instance_valid(vessel_v) or not (vessel_v is Vessel) or (vessel_v as Vessel).is_queued_for_deletion():
			timers.remove_at(i)
			continue
		var vessel: Vessel = vessel_v as Vessel
		t["left"] = float(t["left"]) - delta
		if float(t["left"]) <= 0.0:
			timers.remove_at(i)
			if vessel.design == null:
				continue
			var kind := str(t.get("kind", ""))
			if kind == "relight":
				var inter: ShipInterior = vessel.get_interior()
				if inter != null:
					var room := int(t.get("room", -1))
					if inter.rooms.has(room) and not _room_has_power_timer(vessel, room):
						inter.set_room_lit(room, true)
			elif kind == "power":
				vessel.power_mult = 1.0
			continue
		i += 1

func _room_has_power_timer(vessel: Vessel, room: int) -> bool:
	for tv: Variant in timers:
		var t: Dictionary = tv
		if t.get("vessel") == vessel and str(t.get("kind", "")) == "relight" and int(t.get("room", -1)) == room:
			return true
	return false

# --- detonation --------------------------------------------------------------------------------

func _detonate(kind: String, vessel: Vessel, inter: ShipInterior, pos: Vector2, actor: Character) -> void:
	match kind:
		"frag":
			_detonate_frag(vessel, inter, pos, actor)
		"emp":
			_detonate_emp(vessel, inter, pos, actor)
		"smoke":
			_detonate_smoke(vessel, inter, pos, actor)
		_:
			pass

func _detonate_frag(vessel: Vessel, inter: ShipInterior, pos: Vector2, actor: Character) -> void:
	var world_pos: Vector2 = vessel.to_global(pos)
	# Doors inside the blast radius (gather first: damage_door never rebuilds, but be safe).
	var doors_hit: Array = []
	for dr_v: Variant in inter.doors.duplicate():
		if dr_v == null or not (dr_v is Object) or not is_instance_valid(dr_v):
			continue
		if bool(dr_v.get("broken")):
			continue
		if Hacking.door_dist(dr_v, pos) <= FRAG_RADIUS:
			doors_hit.append(dr_v)
	for dr_v2: Variant in doors_hit:
		inter.damage_door(dr_v2, FRAG_DOOR_DMG)
	_blast_characters(inter, vessel, pos, FRAG_RADIUS, FRAG_CHAR_DMG, true, "explosive", actor)
	_blast_parts(vessel, pos, FRAG_RADIUS, FRAG_PART_DMG, actor)
	_emit_noise(vessel, pos, EXPLOSION_NOISE, "explosion", actor)
	_ring(world_pos, FRAG_RADIUS, Color(1.0, 0.62, 0.28), "frag")
	Ev.emit("fx_explosion", {"pos": world_pos, "size": 1.0})
	Sfx.play_at("explode_m", world_pos)

func _detonate_emp(vessel: Vessel, inter: ShipInterior, pos: Vector2, actor: Character) -> void:
	var world_pos: Vector2 = vessel.to_global(pos)
	for o_v: Variant in inter.occupants.duplicate():
		if not is_instance_valid(o_v) or not (o_v is Character):
			continue
		var c: Character = o_v as Character
		if not c.alive or c.vessel != vessel:
			continue
		if c.interior_pos.distance_to(pos) <= EMP_RADIUS:
			c.stun(EMP_STUN)
	var room: int = int(inter.room_at(pos))
	if room >= 0 and inter.rooms.has(room):
		inter.set_room_lit(room, false)
		schedule_relight(vessel, room, EMP_LIGHT_SECONDS)
		Ev.emit("room_emp", {"vessel": vessel, "room": room, "seconds": EMP_LIGHT_SECONDS})
	_emit_noise(vessel, pos, 180.0, "emp", actor)
	_ring(world_pos, EMP_RADIUS, Color(0.52, 0.78, 1.0), "emp")
	Ev.emit("fx_explosion", {"pos": world_pos, "size": 0.45})
	Sfx.play_at("explode_s", world_pos, 0.8, 1.25)

func _detonate_smoke(vessel: Vessel, inter: ShipInterior, pos: Vector2, actor: Character) -> void:
	var world_pos: Vector2 = vessel.to_global(pos)
	var room: int = int(inter.room_at(pos))
	if room >= 0 and inter.rooms.has(room):
		inter.add_smoke(room, SMOKE_SECONDS)
		var ov: OnFootFx = fx_overlay()
		if ov != null:
			ov.track_smoke(vessel)
	_ring(world_pos, 40.0, Color(0.66, 0.68, 0.72), "smoke", 0.5)
	Sfx.play_at("explode_s", world_pos, 0.45, 0.65)

func _detonate_breach(vessel: Vessel, inter: ShipInterior, c: Dictionary, actor: Character) -> void:
	var pos: Vector2 = c.get("pos", Vector2.ZERO)
	var world_pos: Vector2 = vessel.to_global(pos)
	var target: Dictionary = c.get("target", {})
	var type := str(target.get("type", ""))
	if type == "door":
		var door_v: Variant = target.get("door", null)
		if door_v != null and door_v is Object and is_instance_valid(door_v) and inter.doors.has(door_v):
			inter.damage_door(door_v, 500.0)
	elif type == "wall":
		var tiles_v: Variant = target.get("tiles", [])
		if tiles_v is Array:
			_blow_wall_tiles(inter, tiles_v as Array)
		var room: int = int(c.get("room", -1))
		if room < 0:
			room = int(inter.room_at(pos))
		if room >= 0 and inter.rooms.has(room):
			inter.breach_room(room, pos)
	_blast_characters(inter, vessel, pos, BREACH_RADIUS, BREACH_CHAR_DMG, false, "explosive", actor)
	_emit_noise(vessel, pos, EXPLOSION_NOISE, "explosion", actor)
	_ring(world_pos, BREACH_RADIUS, Color(1.0, 0.74, 0.42), "breach", 0.42)
	Ev.emit("fx_explosion", {"pos": world_pos, "size": 1.5})
	Sfx.play_at("breach", world_pos)
	Ev.emit("vessel_breached", {"vessel": vessel, "pos": pos})

## Turns the solid wall tiles among `tiles` into open space (tile id 0). Floor tiles, doors and
## tiles outside the interior grid are left alone. Returns the tiles actually opened.
func _blow_wall_tiles(inter: ShipInterior, tiles: Array) -> Array[Vector2i]:
	var opened: Array[Vector2i] = []
	var tiles_obj: Variant = inter.get("_tiles")
	if not (tiles_obj is PackedByteArray):
		return opened
	var arr: PackedByteArray = tiles_obj
	var uid_obj: Variant = inter.get("_tile_uid")
	var uids: PackedInt32Array = uid_obj if (uid_obj is PackedInt32Array) else PackedInt32Array()
	var origin: Vector2i = inter.origin
	var size: Vector2i = inter.size
	if size.x <= 0 or size.y <= 0:
		return opened
	for t_v: Variant in tiles:
		if not (t_v is Vector2i):
			continue
		var t: Vector2i = t_v
		var lx: int = t.x - origin.x
		var ly: int = t.y - origin.y
		if lx < 0 or ly < 0 or lx >= size.x or ly >= size.y:
			continue
		var idx: int = ly * size.x + lx
		if idx < 0 or idx >= arr.size():
			continue
		if int(arr[idx]) == 0:
			continue
		if inter.door_at_tile(t) != null:
			continue
		if not inter.is_solid(t):
			continue
		if inter.tile_room_id(t) >= 0:
			continue
		arr[idx] = 0
		if uids.size() == arr.size():
			uids[idx] = 0
		opened.append(t)
	if not opened.is_empty():
		inter.set("_tiles", arr)
		if uids.size() == arr.size():
			inter.set("_tile_uid", uids)
		if inter.has_method("_notify_tiles_dirty"):
			inter.call("_notify_tiles_dirty", opened)
		else:
			inter.mark_dirty()
	return opened

# --- shared blast helpers ----------------------------------------------------------------------

func _blast_characters(inter: ShipInterior, vessel: Vessel, pos: Vector2, radius: float, dmg: float, falloff: bool, dmg_type: String, actor: Character) -> void:
	var victims: Array[Character] = []
	var amounts: Array[float] = []
	for o_v: Variant in inter.occupants.duplicate():
		if not is_instance_valid(o_v) or not (o_v is Character):
			continue
		var c: Character = o_v as Character
		if not c.alive or c.vessel != vessel:
			continue
		var d: float = c.interior_pos.distance_to(pos)
		if d > radius:
			continue
		var amount := dmg
		if falloff:
			amount = dmg * lerpf(1.0, FRAG_FALLOFF_MIN, clampf(d / maxf(radius, 0.001), 0.0, 1.0))
		victims.append(c)
		amounts.append(amount)
	for i in victims.size():
		var v: Character = victims[i]
		if is_instance_valid(v) and v.alive:
			v.take_damage(amounts[i], dmg_type, actor, pos)

func _blast_parts(vessel: Vessel, pos: Vector2, radius: float, dmg: float, actor: Character) -> void:
	if vessel.design == null:
		return
	var world_pos: Vector2 = vessel.to_global(pos)
	var hits: Array = []
	for uid_v: Variant in vessel.design.parts.keys():
		var uid: int = int(uid_v)
		var cells: Array[Vector2i] = vessel.design.part_cells(uid)
		var best := INF
		for cell: Vector2i in cells:
			var r := Rect2(float(cell.x) * float(C.PART), float(cell.y) * float(C.PART), float(C.PART), float(C.PART))
			var d: float = Hacking.point_rect_dist(pos, r)
			if d < best:
				best = d
		if best <= radius:
			hits.append([uid, best])
	for h_v: Variant in hits:
		var hit: Array = h_v
		var uid2: int = int(hit[0])
		if vessel.design == null or not vessel.design.parts.has(uid2):
			continue
		var d2: float = float(hit[1])
		var amount: float = dmg * lerpf(1.0, 0.5, clampf(d2 / maxf(radius, 0.001), 0.0, 1.0))
		vessel.damage_part(uid2, amount, "explosive", world_pos, Vector2.ZERO, actor)

func _emit_noise(vessel: Vessel, pos: Vector2, radius: float, kind: String, actor: Character) -> void:
	Ev.emit("noise", {"vessel": vessel, "pos": pos, "radius": radius, "kind": kind, "source": actor})

func fx_overlay() -> OnFootFx:
	if player == null or not is_instance_valid(player):
		return null
	return player.fx_overlay()

func _ring(world_pos: Vector2, radius: float, col: Color, kind: String, life: float = 0.36) -> void:
	var ov: OnFootFx = fx_overlay()
	if ov != null:
		ov.add_burst(world_pos, radius, col, kind, life)
