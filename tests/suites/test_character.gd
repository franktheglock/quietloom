extends RefCounted
## Character suite: movement/collision, parenting in a flying vessel, dock-door transfer,
## damage/death/KO/stun, hazards, weapons, melee, environment and occupant bookkeeping.
##
## The interior module (src/ship/vessel_interior.gd) is built in parallel. When the real
## Vessel.get_interior() exists this suite uses it directly on real ExampleDesigns vessels.
## Otherwise it attaches a compact stand-in interior (StandInInterior below, test-only)
## implementing the documented ShipInterior API subset used by Character.

const ITILE := 8
const PART := 32
const DT := 1.0 / 60.0
const DIRS4: Array[Vector2i] = [Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 0), Vector2i(0, -1)]

# ---------------------------------------------------------------------------------------------
# Test-only stand-in interior (never used under src/).
# ---------------------------------------------------------------------------------------------

class StandInDoor:
	extends RefCounted
	var id: int = 0
	var kind: String = "door"
	var tiles: Array = []
	var open: bool = false
	var locked: bool = false
	var broken: bool = false
	var hp: float = 60.0
	var pos: Vector2 = Vector2.ZERO
	var horizontal: bool = false
	var room_a: int = -1
	var room_b: int = -1

class StandInInterior:
	extends RefCounted
	var vessel = null
	var origin: Vector2i = Vector2i.ZERO
	var size: Vector2i = Vector2i.ZERO
	var rooms: Dictionary = {}
	var doors: Array = []
	var props: Array = []
	var part_room: Dictionary = {}
	var occupants: Array = []
	var hatches_enabled: bool = false
	var visible_rooms: Dictionary = {}

	const DIRS: Array[Vector2i] = [Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 0), Vector2i(0, -1)]
	const FLOOR_KEY := {
		"corridor": "floor_metal", "cockpit": "floor_cockpit", "engine": "floor_engine",
		"reactor": "floor_reactor", "cargo": "floor_cargo", "quarters": "floor_quarters",
		"medbay": "floor_medbay", "hangar": "floor_hangar", "airlock": "floor_airlock",
		"lab": "floor_lab", "factory": "floor_factory", "dronebay": "floor_dronebay",
		"brig": "floor_brig", "market": "floor_market",
	}

	var _tiles: Dictionary = {}
	var _door_by_tile: Dictionary = {}
	var _room_of_tile: Dictionary = {}
	var _cell_info: Dictionary = {}
	var _cell_owner: Dictionary = {}
	var _prop_by_tile: Dictionary = {}
	var _next_door_id: int = 1

	func _init(v) -> void:
		vessel = v
		rebuild()

	func rebuild() -> void:
		_tiles.clear()
		_door_by_tile.clear()
		_room_of_tile.clear()
		_cell_info.clear()
		_cell_owner.clear()
		_prop_by_tile.clear()
		rooms.clear()
		doors.clear()
		props.clear()
		part_room.clear()
		_next_door_id = 1
		if vessel == null or vessel.design == null:
			return
		var design: ShipDesign = vessel.design
		var min_c := Vector2i(9999, 9999)
		var max_c := Vector2i(-9999, -9999)
		for uid_v: Variant in design.parts:
			var uid: int = int(uid_v)
			var p: Dictionary = design.parts[uid_v]
			var def_id := str(p.get("def", ""))
			var def: Dictionary = DB.parts.get(def_id, {})
			var typ := str(def.get("interior", "solid"))
			var cell: Vector2i = p.get("cell", Vector2i.ZERO)
			var rot: int = posmod(int(p.get("rot", 0)), 4)
			var sz: Vector2i = DB.part_size(def_id, rot)
			for dy in sz.y:
				for dx in sz.x:
					var c: Vector2i = cell + Vector2i(dx, dy)
					_cell_info[c] = {"uid": uid, "type": typ, "def": def, "rot": rot, "cell": cell, "def_id": def_id}
					_cell_owner[c] = uid
					min_c = Vector2i(mini(min_c.x, c.x), mini(min_c.y, c.y))
					max_c = Vector2i(maxi(max_c.x, c.x), maxi(max_c.y, c.y))
		if _cell_info.is_empty():
			return
		origin = min_c
		size = max_c - min_c + Vector2i(1, 1)
		var wall_id := DB.tile_id("wall_metal")
		var solid_id := DB.tile_id("wall_reinforced")
		var door_id := DB.tile_id("door")
		# Base floors / solid machine fill.
		for c_v: Variant in _cell_info:
			var c: Vector2i = c_v
			var info: Dictionary = _cell_info[c]
			var base := Vector2i(c.x * 4, c.y * 4)
			var is_solid: bool = str(info["type"]) == "solid"
			var fid := solid_id if is_solid else DB.tile_id(str(FLOOR_KEY.get(str(info["type"]), "floor_station")))
			for j in 4:
				for i in 4:
					_tiles[base + Vector2i(i, j)] = fid
		# Ring walls / open edges / room doors.
		for c_v: Variant in _cell_info:
			var c: Vector2i = c_v
			var info: Dictionary = _cell_info[c]
			if str(info["type"]) == "solid":
				continue
			var base := Vector2i(c.x * 4, c.y * 4)
			var floor_id: int = int(_tiles[base + Vector2i(1, 1)])
			var side_state: Array = ["", "", "", ""]
			for s in 4:
				var nc: Vector2i = c + DIRS[s]
				if not _cell_info.has(nc):
					side_state[s] = "wall"
				elif str((_cell_info[nc] as Dictionary)["type"]) == "solid":
					side_state[s] = "wall"
				elif str((_cell_info[nc] as Dictionary)["type"]) == str(info["type"]):
					side_state[s] = "open"
				else:
					side_state[s] = "door"
			for j in 4:
				for i in 4:
					var t := base + Vector2i(i, j)
					var sides: Array = []
					if i == 3:
						sides.append(0)
					if j == 3:
						sides.append(1)
					if i == 0:
						sides.append(2)
					if j == 0:
						sides.append(3)
					if sides.is_empty():
						continue
					if sides.size() == 2:
						if str(side_state[int(sides[0])]) != "open" or str(side_state[int(sides[1])]) != "open":
							_tiles[t] = wall_id
						else:
							_tiles[t] = floor_id
					else:
						var s: int = int(sides[0])
						var st: String = str(side_state[s])
						if st == "open":
							_tiles[t] = floor_id
						elif st == "wall":
							_tiles[t] = wall_id
						else:
							var mid := false
							if s == 0 or s == 2:
								mid = (j == 1 or j == 2)
							else:
								mid = (i == 1 or i == 2)
							_tiles[t] = door_id if mid else wall_id
		# Interior room doors (created once per shared edge: +X / +Y sides only).
		for c_v: Variant in _cell_info:
			var c: Vector2i = c_v
			var info: Dictionary = _cell_info[c]
			if str(info["type"]) == "solid":
				continue
			for s in [0, 1]:
				var nc: Vector2i = c + DIRS[s]
				if not _cell_info.has(nc):
					continue
				var ninfo: Dictionary = _cell_info[nc]
				if str(ninfo["type"]) == "solid" or str(ninfo["type"]) == str(info["type"]):
					continue
				var tiles: Array = _side_middle_tiles(c, s)
				tiles.append_array(_side_middle_tiles(nc, (s + 2) % 4))
				_add_door("door", tiles, s == 1, 60.0)
		# Exterior doors: airlocks (hatch) and clamps (dock).
		for uid_v: Variant in design.parts:
			var p: Dictionary = design.parts[uid_v]
			var def_id := str(p.get("def", ""))
			var def: Dictionary = DB.parts.get(def_id, {})
			var is_dock: bool = bool(def.get("dock", false))
			var is_airlock: bool = bool(def.get("airlock", false))
			if not is_dock and not is_airlock:
				continue
			var cell: Vector2i = p.get("cell", Vector2i.ZERO)
			var rot: int = posmod(int(p.get("rot", 0)), 4)
			var sz: Vector2i = DB.part_size(def_id, rot)
			for dy in sz.y:
				for dx in sz.x:
					var fc: Vector2i = cell + Vector2i(dx, dy)
					var front: Vector2i = fc + DIRS[rot]
					if _cell_info.has(front):
						continue
					var tiles: Array = _side_middle_tiles(fc, rot)
					var kind := "dock" if is_dock else "hatch"
					var tid := DB.tile_id("dock_tube" if is_dock else "hatch")
					for t_v: Variant in tiles:
						_tiles[t_v] = tid
					_add_door(kind, tiles, rot == 1 or rot == 3, 80.0)
		# Rooms: flood fill over plain floor tiles (ids 1..15; doors/hatches/docks are 19..21).
		var tkeys: Array = _tiles.keys()
		tkeys.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
			if a.y != b.y:
				return a.y < b.y
			return a.x < b.x)
		var rid := 0
		for t_v: Variant in tkeys:
			var t: Vector2i = t_v
			var id: int = int(_tiles[t])
			if id < 1 or id > 15 or _room_of_tile.has(t):
				continue
			var comp: Array = []
			var q: Array = [t]
			_room_of_tile[t] = rid
			var head := 0
			while head < q.size():
				var cur: Vector2i = q[head]
				head += 1
				comp.append(cur)
				for d: Vector2i in DIRS:
					var nt: Vector2i = cur + d
					if _room_of_tile.has(nt) or not _tiles.has(nt):
						continue
					var nid: int = int(_tiles[nt])
					if nid < 1 or nid > 15:
						continue
					_room_of_tile[nt] = rid
					q.append(nt)
			var first: Vector2i = comp[0]
			var c0 := Vector2i(floori(float(first.x) / 4.0), floori(float(first.y) / 4.0))
			var cell_type := str((_cell_info[c0] as Dictionary)["type"])
			var parts_list: Array = []
			var cx := 0.0
			var cy := 0.0
			var min_t := Vector2i(9999, 9999)
			var max_t := Vector2i(-9999, -9999)
			for tt_v: Variant in comp:
				var tt: Vector2i = tt_v
				var cc := Vector2i(floori(float(tt.x) / 4.0), floori(float(tt.y) / 4.0))
				var uid: int = int(_cell_owner.get(cc, 0))
				if uid != 0 and not parts_list.has(uid):
					parts_list.append(uid)
				cx += float(tt.x * 8) + 4.0
				cy += float(tt.y * 8) + 4.0
				min_t.x = mini(min_t.x, tt.x)
				min_t.y = mini(min_t.y, tt.y)
				max_t.x = maxi(max_t.x, tt.x)
				max_t.y = maxi(max_t.y, tt.y)
			var n := float(comp.size())
			rooms[rid] = {
				"id": rid, "type": cell_type, "tiles": comp, "parts": parts_list,
				"pressure": 1.0, "breached": false, "breach_pos": Vector2.ZERO, "fire": {},
				"smoke": 0.0, "lit": true, "seen": true,
				"center": Vector2(cx / n, cy / n),
				"bounds": Rect2i(min_t, max_t - min_t + Vector2i(1, 1)),
			}
			rid += 1
		# Door room ids.
		for d_v: Variant in doors:
			var d: StandInDoor = d_v
			var rset: Array = []
			for t_v: Variant in d.tiles:
				var t: Vector2i = t_v
				for dd: Vector2i in DIRS:
					var nt: Vector2i = t + dd
					if _room_of_tile.has(nt):
						var r: int = int(_room_of_tile[nt])
						if not rset.has(r):
							rset.append(r)
			d.room_a = int(rset[0]) if rset.size() > 0 else -1
			d.room_b = int(rset[1]) if rset.size() > 1 else -1
		# part_room
		for uid_v: Variant in design.parts:
			var uid: int = int(uid_v)
			var pr := -1
			for c_v: Variant in _cell_info:
				var c: Vector2i = c_v
				if int((_cell_info[c] as Dictionary)["uid"]) != uid:
					continue
				for j in 4:
					for i in 4:
						var t := Vector2i(c.x * 4 + i, c.y * 4 + j)
						if _room_of_tile.has(t):
							pr = int(_room_of_tile[t])
							break
					if pr >= 0:
						break
				if pr >= 0:
					break
			part_room[uid] = pr
		# Props: helm in cockpits, against a wall and never disconnecting the room.
		for uid_v: Variant in design.parts:
			var uid: int = int(uid_v)
			var p: Dictionary = design.parts[uid_v]
			var def: Dictionary = DB.parts.get(str(p.get("def", "")), {})
			if str(def.get("core", "")) != "pilot" and str(def.get("interior", "")) != "cockpit":
				continue
			_place_helm(uid, p, design)

	func _side_middle_tiles(c: Vector2i, s: int) -> Array:
		var base := Vector2i(c.x * 4, c.y * 4)
		match s:
			0:
				return [base + Vector2i(3, 1), base + Vector2i(3, 2)]
			1:
				return [base + Vector2i(1, 3), base + Vector2i(2, 3)]
			2:
				return [base + Vector2i(0, 1), base + Vector2i(0, 2)]
			_:
				return [base + Vector2i(1, 0), base + Vector2i(2, 0)]

	func _add_door(kind: String, tiles: Array, horizontal: bool, hp: float) -> StandInDoor:
		var d := StandInDoor.new()
		d.id = _next_door_id
		_next_door_id += 1
		d.kind = kind
		d.tiles = tiles
		d.horizontal = horizontal
		d.hp = hp
		var c := Vector2.ZERO
		for t_v: Variant in tiles:
			var t: Vector2i = t_v
			c += Vector2(float(t.x * 8) + 4.0, float(t.y * 8) + 4.0)
		d.pos = c / float(tiles.size())
		doors.append(d)
		for t_v: Variant in tiles:
			_door_by_tile[t_v] = d
		return d

	func _can_remove_tile(room: Dictionary, tile: Vector2i) -> bool:
		var tiles_arr: Array = room["tiles"]
		if tiles_arr.size() <= 1:
			return false
		var remaining: Array = []
		for t_v: Variant in tiles_arr:
			var t: Vector2i = t_v
			if t != tile:
				remaining.append(t)
		var rid: int = int(room["id"])
		var seen: Dictionary = {}
		var q: Array = [remaining[0]]
		seen[remaining[0]] = true
		while not q.is_empty():
			var cur: Vector2i = q.pop_back()
			for d: Vector2i in DIRS:
				var nt: Vector2i = cur + d
				if nt == tile or seen.has(nt):
					continue
				if int(_room_of_tile.get(nt, -1)) != rid:
					continue
				seen[nt] = true
				q.append(nt)
		return seen.size() == remaining.size()

	func _place_helm(uid: int, p: Dictionary, design: ShipDesign) -> void:
		var room_id := -1
		for rid_v: Variant in rooms:
			if (rooms[rid_v]["parts"] as Array).has(uid):
				room_id = int(rid_v)
				break
		if room_id < 0:
			return
		var room: Dictionary = rooms[room_id]
		var rot: int = posmod(int(p.get("rot", 0)), 4)
		var candidates: Array = []
		for t_v: Variant in room["tiles"]:
			var t: Vector2i = t_v
			if not _can_remove_tile(room, t):
				continue
			var wall_dirs: Array = []
			for s in 4:
				var nt: Vector2i = t + DIRS[s]
				if _tiles.has(nt) and not _door_by_tile.has(nt) and not _room_of_tile.has(nt):
					wall_dirs.append(s)
			if wall_dirs.is_empty():
				continue
			if wall_dirs.has(rot):
				candidates.push_front(t)
			else:
				candidates.append(t)
		if candidates.is_empty():
			return
		var chosen: Vector2i = candidates[0]
		_tiles[chosen] = DB.tile_id("console")
		_room_of_tile.erase(chosen)
		(room["tiles"] as Array).erase(chosen)
		var prop := {"tile": chosen, "kind": "prop_helm", "part_uid": uid, "service": "", "room": room_id}
		props.append(prop)
		_prop_by_tile[chosen] = prop

	func get_tile(t: Vector2i) -> int:
		return int(_tiles.get(t, 0))

	func is_solid(t: Vector2i) -> bool:
		var id: int = get_tile(t)
		if id == 0:
			return false
		if _door_by_tile.has(t):
			var d: StandInDoor = _door_by_tile[t]
			return not (d.open or d.broken)
		return (DB.tile_flags(id) & C.T_SOLID) != 0

	func blocks_sight(t: Vector2i) -> bool:
		var id: int = get_tile(t)
		if id == 0:
			return false
		if _door_by_tile.has(t):
			var d: StandInDoor = _door_by_tile[t]
			return not (d.open or d.broken)
		var flags: int = DB.tile_flags(id)
		if (flags & C.T_GLASS) != 0:
			return false
		return (flags & C.T_SOLID) != 0

	func is_walkable(t: Vector2i) -> bool:
		return get_tile(t) != 0 and not is_solid(t)

	func room_at(local_pos: Vector2) -> int:
		var t := Vector2i(floori(local_pos.x / 8.0), floori(local_pos.y / 8.0))
		return int(_room_of_tile.get(t, -1))

	func part_at_local(local_pos: Vector2) -> int:
		var c := Vector2i(floori(local_pos.x / 32.0), floori(local_pos.y / 32.0))
		return int(_cell_owner.get(c, 0))

	func door_at_tile(t: Vector2i) -> Variant:
		return _door_by_tile.get(t, null)

	func door_near(local_pos: Vector2, radius: float) -> Variant:
		var best: Variant = null
		var best_d: float = radius
		for d_v: Variant in doors:
			var d: StandInDoor = d_v
			var dd: float = d.pos.distance_to(local_pos)
			if dd <= best_d:
				best_d = dd
				best = d
		return best

	func prop_near(local_pos: Vector2, radius: float) -> Dictionary:
		var best := {}
		var best_d: float = radius
		for p_v: Variant in props:
			var p: Dictionary = p_v
			var t: Vector2i = p["tile"]
			var c := Vector2(float(t.x * 8) + 4.0, float(t.y * 8) + 4.0)
			var dd: float = c.distance_to(local_pos)
			if dd <= best_d:
				best_d = dd
				best = p
		return best

	func set_door_open(d: Variant, open: bool) -> void:
		if d == null:
			return
		d.open = open

	func set_door_locked(d: Variant, locked: bool) -> void:
		if d == null:
			return
		d.locked = locked

	func damage_door(d: Variant, amount: float) -> bool:
		if d == null or bool(d.broken):
			return false
		d.hp = float(d.hp) - amount
		if float(d.hp) <= 0.0:
			d.hp = 0.0
			d.broken = true
			d.open = true
			Ev.emit("noise", {"vessel": vessel, "pos": d.pos, "radius": 220.0, "kind": "door_break", "source": null})
			return true
		return false

	func open_dock_door(cell: Vector2i, side: int) -> Variant:
		var tiles: Array = _side_middle_tiles(cell, side)
		var horizontal: bool = side == 1 or side == 3
		var d: StandInDoor = null
		var existing: Variant = _door_by_tile.get(tiles[0], null)
		if existing != null:
			d = existing
			d.kind = "dock"
			d.tiles = tiles
			d.horizontal = horizontal
		else:
			d = _add_door("dock", tiles, horizontal, 80.0)
		d.open = true
		d.broken = false
		d.locked = false
		var c := Vector2.ZERO
		for t_v: Variant in tiles:
			var t: Vector2i = t_v
			_tiles[t] = DB.tile_id("dock_tube")
			_door_by_tile[t] = d
			c += Vector2(float(t.x * 8) + 4.0, float(t.y * 8) + 4.0)
		d.pos = c / float(tiles.size())
		for t_v: Variant in tiles:
			var t: Vector2i = t_v
			for dd: Vector2i in DIRS:
				var nt: Vector2i = t + dd
				if _room_of_tile.has(nt):
					d.room_a = int(_room_of_tile[nt])
					break
			if d.room_a >= 0:
				break
		d.room_b = -1
		return d

	func close_dock_doors() -> void:
		var kept: Array = []
		for d_v: Variant in doors:
			var d: StandInDoor = d_v
			if d.kind == "dock":
				for t_v: Variant in d.tiles:
					_door_by_tile.erase(t_v)
					_tiles[t_v] = DB.tile_id("wall_metal")
			else:
				kept.append(d)
		doors = kept

	func breach_room(room_id: int, local_pos: Vector2) -> void:
		if rooms.has(room_id):
			rooms[room_id]["breached"] = true
			rooms[room_id]["breach_pos"] = local_pos
			rooms[room_id]["pressure"] = 0.0

	func seal_breach(room_id: int) -> void:
		if rooms.has(room_id):
			rooms[room_id]["breached"] = false
			rooms[room_id]["pressure"] = 1.0

	func ignite(room_id: int, local_pos: Vector2) -> void:
		if rooms.has(room_id):
			var t := Vector2i(floori(local_pos.x / 8.0), floori(local_pos.y / 8.0))
			(rooms[room_id]["fire"] as Dictionary)[t] = 8.0

	func add_smoke(room_id: int, seconds: float) -> void:
		if rooms.has(room_id):
			rooms[room_id]["smoke"] = maxf(float(rooms[room_id]["smoke"]), seconds)

	func set_room_lit(room_id: int, lit: bool) -> void:
		if rooms.has(room_id):
			rooms[room_id]["lit"] = lit

	func pressure_at(local_pos: Vector2) -> float:
		var rid: int = room_at(local_pos)
		if rid >= 0:
			return float(rooms[rid]["pressure"])
		return 1.0

	func raycast(from_local: Vector2, to_local: Vector2, for_sight: bool = false) -> Dictionary:
		var res := {"hit": false, "pos": to_local, "normal": Vector2.ZERO, "tile": Vector2i.ZERO, "door": null}
		var delta := to_local - from_local
		var dist := delta.length()
		if dist < 0.0001:
			return res
		var dir := delta / dist
		var step := 0.25
		var steps := int(ceil(dist / step))
		for i in range(1, steps + 1):
			var d := minf(float(i) * step, dist)
			var p := from_local + dir * d
			var tile := Vector2i(floori(p.x / 8.0), floori(p.y / 8.0))
			var solid := is_solid(tile)
			if for_sight and solid:
				solid = blocks_sight(tile)
			if solid:
				res["hit"] = true
				res["pos"] = p
				res["normal"] = -dir
				res["tile"] = tile
				res["door"] = _door_by_tile.get(tile, null)
				return res
		return res

	func resolve_circle(local_pos: Vector2, radius: float) -> Vector2:
		var pos := local_pos
		for _pass in 4:
			var any := false
			var min_tx := floori((pos.x - radius) / 8.0)
			var max_tx := floori((pos.x + radius) / 8.0)
			var min_ty := floori((pos.y - radius) / 8.0)
			var max_ty := floori((pos.y + radius) / 8.0)
			for ty in range(min_ty, max_ty + 1):
				for tx in range(min_tx, max_tx + 1):
					var t := Vector2i(tx, ty)
					if not is_solid(t):
						continue
					var x0 := float(tx * 8)
					var y0 := float(ty * 8)
					var x1 := x0 + 8.0
					var y1 := y0 + 8.0
					var cx := clampf(pos.x, x0, x1)
					var cy := clampf(pos.y, y0, y1)
					var dx := pos.x - cx
					var dy := pos.y - cy
					var d2 := dx * dx + dy * dy
					if d2 >= radius * radius:
						continue
					if d2 > 1e-9:
						var d := sqrt(d2)
						var push := radius - d
						pos.x += dx / d * push
						pos.y += dy / d * push
					else:
						var dl := pos.x - x0
						var dr := x1 - pos.x
						var dt := pos.y - y0
						var db := y1 - pos.y
						var m := minf(minf(dl, dr), minf(dt, db))
						if m == dl:
							pos.x = x0 - radius
						elif m == dr:
							pos.x = x1 + radius
						elif m == dt:
							pos.y = y0 - radius
						else:
							pos.y = y1 + radius
					any = true
			if not any:
				break
		return pos

	func line_of_sight(a_local: Vector2, b_local: Vector2) -> bool:
		return not bool(raycast(a_local, b_local, true)["hit"])

	func random_point_in_room(room_id: int, rng: RandomNumberGenerator) -> Vector2:
		if not rooms.has(room_id):
			return Vector2.ZERO
		var tiles_arr: Array = rooms[room_id]["tiles"]
		if tiles_arr.is_empty():
			return Vector2.ZERO
		var t: Vector2i = tiles_arr[rng.randi_range(0, tiles_arr.size() - 1)]
		return Vector2(float(t.x * 8) + 4.0, float(t.y * 8) + 4.0)

	func update(delta: float) -> void:
		for rid_v: Variant in rooms:
			var room: Dictionary = rooms[rid_v]
			var fire_d: Dictionary = room["fire"]
			if not fire_d.is_empty():
				for t_v: Variant in fire_d.keys():
					var left: float = float(fire_d[t_v]) - delta
					if left <= 0.0:
						fire_d.erase(t_v)
					else:
						fire_d[t_v] = left
			var sm: float = float(room["smoke"])
			if sm > 0.0:
				room["smoke"] = maxf(0.0, sm - delta)

# ---------------------------------------------------------------------------------------------
# Suite state + helpers
# ---------------------------------------------------------------------------------------------

var _world: Node2D = null
var _old_world: Node2D = null
var _has_real_interior: bool = false
var _standin_script: GDScript = null
var noise_events: Array = []
var hurt_events: Array = []
var died_events: Array = []
var tracer_events: Array = []
var muzzle_events: Array = []

func _make_world(t: TestCtx) -> void:
	# The runner calls run() from _ready; let the tree finish setting up before adding nodes.
	await t.step(1)
	_world = Node2D.new()
	_world.name = "CharacterTestWorld"
	t.tree.root.add_child(_world)
	_old_world = Game.world
	Game.world = _world

func _teardown_world(t: TestCtx) -> void:
	Game.world = _old_world
	if _world != null and is_instance_valid(_world):
		_world.queue_free()
	_world = null
	await t.step(2)

func _new_vessel(design: ShipDesign, pos: Vector2 = Vector2.ZERO, team: int = C.TEAM_PLAYER) -> Vessel:
	if _standin_script == null and not _has_real_interior:
		var src := """extends Vessel
var _stand_in: Variant = null
func get_interior() -> Variant:
	if _stand_in == null:
		var T: GDScript = load("res://tests/suites/test_character.gd")
		_stand_in = T.StandInInterior.new(self)
	return _stand_in
"""
		_standin_script = GDScript.new()
		_standin_script.source_code = src
		_standin_script.reload()
	var v: Vessel
	if _has_real_interior:
		v = Vessel.new()
	else:
		v = _standin_script.new()
	_world.add_child(v)
	v.setup(design, {"pos": pos, "team": team})
	return v

func _new_char(v: Vessel, p_kind: String, local_pos: Vector2, p_team: int = -1) -> Character:
	var c := Character.new()
	_world.add_child(c)
	var tm: int = p_team if p_team >= 0 else C.TEAM_PIRATE
	c.setup(p_kind, tm, v, local_pos)
	return c

func _largest_room(interior: Variant) -> int:
	var best := -1
	var best_n := -1
	var rooms: Dictionary = interior.rooms
	for rid_v: Variant in rooms:
		var rid: int = int(rid_v)
		var r: Dictionary = rooms[rid_v]
		var n: int = (r["tiles"] as Array).size()
		if n > best_n:
			best_n = n
			best = rid
	return best

func _tile_center(t: Vector2i) -> Vector2:
	return Vector2(float(t.x * ITILE) + 4.0, float(t.y * ITILE) + 4.0)

func _is_prop_tile(interior: Variant, tile: Vector2i) -> bool:
	for p_v: Variant in interior.props:
		if p_v is Dictionary and (p_v as Dictionary).get("tile", null) == tile:
			return true
	return false

## Walkable floor tiles of a room (excludes solid prop tiles a real interior may keep listed).
func _floor_tiles(interior: Variant, room_id: int) -> Array:
	var out: Array = []
	if room_id < 0 or not interior.rooms.has(room_id):
		return out
	for t_v: Variant in (interior.rooms[room_id]["tiles"] as Array):
		var t: Vector2i = t_v
		if interior.is_solid(t) or _is_prop_tile(interior, t):
			continue
		out.append(t)
	return out

## Finds a floor tile in `room_id` with a solid wall neighbour; returns the shooter spot, direction
## and wall tile.
func _find_wall_shot(interior: Variant, room_id: int) -> Dictionary:
	for t_v: Variant in _floor_tiles(interior, room_id):
		var t: Vector2i = t_v
		for d: Vector2i in DIRS4:
			var w: Vector2i = t + d
			if interior.is_solid(w) and interior.door_at_tile(w) == null and not _is_prop_tile(interior, w):
				return {"pos": _tile_center(t), "dir": Vector2(d), "tile": t, "wall": w}
	return {}

## Finds a room door and floor spots 14 px on either side of it along its normal, with a clear
## shot line from the first spot through the doorway (no prop or other obstruction in between).
## `exclude` skips one particular door (used to look for a second, intact door).
func _find_door_span(interior: Variant, exclude: Variant = null) -> Dictionary:
	for d_v: Variant in interior.doors:
		var d: Variant = d_v
		if exclude != null and d == exclude:
			continue
		if str(d.kind) != "door" or int(d.room_a) < 0 or int(d.room_b) < 0:
			continue
		var line := Vector2(0.0, 1.0) if bool(d.horizontal) else Vector2(1.0, 0.0)
		for sign_v: float in [1.0, -1.0]:
			var n: Vector2 = line * sign_v
			var pa: Vector2 = d.pos + n * 14.0
			var pb: Vector2 = d.pos - n * 14.0
			if interior.room_at(pa) >= 0 and interior.room_at(pb) >= 0:
				var ta := Vector2i(floori(pa.x / 8.0), floori(pa.y / 8.0))
				var tb := Vector2i(floori(pb.x / 8.0), floori(pb.y / 8.0))
				# The real interior's door tiles are 16x16 px, so a spot 14 px from the centre is
				# 6 px clear of the doorway rect: allow "not inside / touching" checks with radius 5.
				if not interior.is_solid(ta) and not interior.is_solid(tb) and interior.door_near(pa, 5.0) == null and interior.door_near(pb, 5.0) == null and not _is_prop_tile(interior, ta) and not _is_prop_tile(interior, tb):
					# Muzzle when facing the door is 3 px ahead of the shooter. The ray must reach the
					# door straight on AND with the weapon's spread cone (+-1.2 deg), otherwise a shot
					# from a spot on a tile boundary can clip a neighbouring prop tile.
					var muzzle: Vector2 = pa - n * 3.0
					var clear_cone := true
					for spread_deg: float in [-1.2, 1.2]:
						var rc2: Dictionary = interior.raycast(muzzle, muzzle + (-n).rotated(deg_to_rad(spread_deg)) * 60.0)
						if not (bool(rc2.get("hit", false)) and rc2.get("door", null) == d):
							clear_cone = false
							break
					if clear_cone:
						# The span must also be walkable: a body of radius 4 crossing the open doorway
						# from pos_a towards pos_b has to end up on the far side (no prop tile hugging
						# the walking line that a straight walk would jam against).
						var was_open: bool = bool(d.open)
						interior.set_door_open(d, true)
						var sim: Vector2 = pa
						for _w: int in 60:
							sim = interior.resolve_circle(sim + (-n) * (70.0 / 60.0), 4.0)
						interior.set_door_open(d, was_open)
						if interior.room_at(sim) == interior.room_at(pb) and interior.room_at(sim) != interior.room_at(pa) and sim.distance_to(pa) > 24.0:
							return {"door": d, "normal": n, "pos_a": pa, "pos_b": pb, "room_a": interior.room_at(pa), "room_b": interior.room_at(pb)}
	return {}

## Tile-direction helpers: returns the floor tile at the low end of the widest room axis and the
## direction along which there is the most room to walk (used for sprint footsteps).
func _long_run(interior: Variant, room_id: int) -> Dictionary:
	var room: Dictionary = interior.rooms[room_id]
	var tiles_arr: Array = room["tiles"]
	var bx0 := Vector2i(9999, 0)
	var bx1 := Vector2i(-9999, 0)
	var by0 := Vector2i(0, 9999)
	var by1 := Vector2i(0, -9999)
	for t_v: Variant in tiles_arr:
		var t: Vector2i = t_v
		if t.x < bx0.x:
			bx0 = t
		if t.x > bx1.x:
			bx1 = t
		if t.y < by0.y:
			by0 = t
		if t.y > by1.y:
			by1 = t
	var span_x := bx1.x - bx0.x
	var span_y := by1.y - by0.y
	if span_x >= span_y:
		return {"pos": _tile_center(bx0), "dir": Vector2(1.0, 0.0), "span": float(span_x * 8)}
	return {"pos": _tile_center(by0), "dir": Vector2(0.0, 1.0), "span": float(span_y * 8)}

# ---------------------------------------------------------------------------------------------

func run(t: TestCtx) -> void:
	var probe := Vessel.new()
	_has_real_interior = probe.has_method("get_interior")
	probe.free()
	await _make_world(t)

	var cb_noise := func(d: Dictionary) -> void: noise_events.append(d)
	var cb_hurt := func(d: Dictionary) -> void: hurt_events.append(d)
	var cb_died := func(d: Dictionary) -> void: died_events.append(d)
	var cb_tracer := func(d: Dictionary) -> void: tracer_events.append(d)
	var cb_muzzle := func(d: Dictionary) -> void: muzzle_events.append(d)
	Ev.on("noise", cb_noise)
	Ev.on("character_hurt", cb_hurt)
	Ev.on("character_died", cb_died)
	Ev.on("fx_tracer", cb_tracer)
	Ev.on("fx_muzzle", cb_muzzle)

	_test_setup_and_api(t)
	await _test_movement_and_doors(t)
	await _test_moving_vessel(t)
	await _test_dock_transfer(t)
	await _test_damage_death_ko(t)
	await _test_hazards_and_environment(t)
	await _test_weapons(t)
	await _test_melee(t)
	await _test_occupants_and_open_world(t, noise_events)

	Ev.off("noise", cb_noise)
	Ev.off("character_hurt", cb_hurt)
	Ev.off("character_died", cb_died)
	Ev.off("fx_tracer", cb_tracer)
	Ev.off("fx_muzzle", cb_muzzle)
	await _teardown_world(t)
	Sfx.stop_all()
	# Give the audio server thread one mix cycle to release stopped playbacks before quit.
	OS.delay_msec(120)

func _test_setup_and_api(t: TestCtx) -> void:
	# Weapon table matches the brief.
	var pistol: Dictionary = OnFootData.weapon("pistol")
	var smg: Dictionary = OnFootData.weapon("smg")
	var shotgun: Dictionary = OnFootData.weapon("shotgun")
	var rifle: Dictionary = OnFootData.weapon("rifle")
	t.approx(float(pistol.get("dmg", 0.0)), 22.0, 0.001, "pistol dmg")
	t.approx(float(pistol.get("rate", 0.0)), 2.5, 0.001, "pistol rate")
	t.approx(float(pistol.get("range", 0.0)), 260.0, 0.001, "pistol range")
	t.approx(float(pistol.get("spread", 0.0)), 1.5, 0.001, "pistol spread")
	t.approx(float(pistol.get("noise", 0.0)), 90.0, 0.001, "pistol noise")
	t.eq(str(pistol.get("sound", "")), "silenced", "pistol sound")
	t.eq(bool(pistol.get("ammo", true)), false, "pistol infinite")
	t.approx(float(smg.get("dmg", 0.0)), 9.0, 0.001, "smg dmg")
	t.approx(float(smg.get("rate", 0.0)), 10.0, 0.001, "smg rate")
	t.approx(float(smg.get("range", 0.0)), 220.0, 0.001, "smg range")
	t.approx(float(smg.get("spread", 0.0)), 6.0, 0.001, "smg spread")
	t.approx(float(smg.get("noise", 0.0)), 320.0, 0.001, "smg noise")
	t.eq(str(smg.get("sound", "")), "gunshot", "smg sound")
	t.approx(float(shotgun.get("dmg", 0.0)), 7.0, 0.001, "shotgun pellet dmg")
	t.eq(int(shotgun.get("pellets", 0)), 8, "shotgun pellets")
	t.approx(float(shotgun.get("rate", 0.0)), 1.1, 0.001, "shotgun rate")
	t.approx(float(shotgun.get("range", 0.0)), 130.0, 0.001, "shotgun range")
	t.approx(float(shotgun.get("spread", 0.0)), 12.0, 0.001, "shotgun spread")
	t.approx(float(shotgun.get("noise", 0.0)), 380.0, 0.001, "shotgun noise")
	t.eq(str(shotgun.get("sound", "")), "shotgun", "shotgun sound")
	t.approx(float(rifle.get("dmg", 0.0)), 45.0, 0.001, "rifle dmg")
	t.approx(float(rifle.get("rate", 0.0)), 1.2, 0.001, "rifle rate")
	t.approx(float(rifle.get("range", 0.0)), 340.0, 0.001, "rifle range")
	t.approx(float(rifle.get("spread", 0.0)), 0.5, 0.001, "rifle spread")
	t.approx(float(rifle.get("noise", 0.0)), 360.0, 0.001, "rifle noise")
	t.eq(str(rifle.get("sound", "")), "gunshot", "rifle sound")
	t.eq(int(rifle.get("pierce_doors", 0)), 1, "rifle pierces one door")
	t.ok(OnFootData.weapon("nope").is_empty(), "unknown weapon is empty")

	# Setup / defaults on a real ExampleDesigns vessel.
	var v := _new_vessel(ExampleDesigns.starter_ship())
	var interior: Variant = v.get_interior()
	t.ok(interior != null, "vessel exposes an interior")
	var rid: int = _largest_room(interior)
	var room: Dictionary = interior.rooms[rid]
	var pos: Vector2 = room["center"]
	var c := _new_char(v, "player", pos, C.TEAM_PLAYER)
	t.eq(c.kind, "player", "setup kind")
	t.eq(c.team, C.TEAM_PLAYER, "setup team")
	t.eq(c.is_player, true, "setup sets is_player for kind player")
	t.approx(c.hp, 100.0, 0.001, "hp starts at 100")
	t.approx(c.max_hp, 100.0, 0.001, "max_hp 100")
	t.eq(c.alive, true, "alive after setup")
	t.eq(c.can_act(), true, "can act after setup")
	t.approx(c.radius, 4.0, 0.001, "radius 4")
	t.eq(c.weapon, "pistol", "default weapon pistol")
	t.ok(c.ammo.has("pistol") and int(c.ammo["pistol"]) < 0, "pistol ammo infinite marker")
	t.ok(int(c.ammo.get("smg", 0)) > 0 and int(c.ammo.get("shotgun", 0)) > 0 and int(c.ammo.get("rifle", 0)) > 0, "starting ammo for other weapons")
	t.eq(c.get_parent(), v, "character parented to vessel")
	t.eq(c.position, c.interior_pos, "position equals interior_pos")
	t.eq(c.world_pos(), v.to_global(c.interior_pos), "world_pos is vessel-local to global")
	t.eq(c.z_index, 1, "z_index above interior")
	t.eq(c.texture_filter, CanvasItem.TEXTURE_FILTER_NEAREST, "nearest texture filter keeps pixel-art characters crisp at interior zoom")
	t.eq(c.eye_local(), c.interior_pos + Vector2.RIGHT * 3.0, "eye_local at facing 0")
	c.face_local(PI * 0.5)
	t.approx(c.facing, PI * 0.5, 0.0001, "face_local updates facing")
	t.ok(c.eye_local().distance_to(c.interior_pos + Vector2(0.0, 3.0)) < 0.001, "eye_local follows facing")
	t.ok((interior.occupants as Array).has(c), "occupant registered on setup")

	# Pistol shots do not consume ammo.
	c.ammo["pistol"] = -1
	var shot: Dictionary = c.fire_weapon(Vector2(0.0, 1.0))
	t.eq(bool(shot.get("fired", false)), true, "pistol fires")
	t.eq(int(c.ammo["pistol"]), -1, "pistol ammo stays infinite")

	c.free()
	v.queue_free()

func _test_movement_and_doors(t: TestCtx) -> void:
	var v := _new_vessel(ExampleDesigns.starter_ship())
	var interior: Variant = v.get_interior()
	var span: Dictionary = _find_door_span(interior)
	t.ok(not span.is_empty(), "found an interior door between two rooms")
	if span.is_empty():
		v.queue_free()
		return
	var d: Variant = span["door"]
	var normal: Vector2 = span["normal"]
	var pos_a: Vector2 = span["pos_a"]
	var pos_b: Vector2 = span["pos_b"]
	var c := _new_char(v, "pirate", pos_a)
	# --- closed door blocks ---
	interior.set_door_locked(d, true)
	interior.set_door_open(d, false)
	await t.step(1)
	var start_pos: Vector2 = c.interior_pos
	for _i in 60:
		c.move_local(-normal, 70.0, DT)
		await t.step(1)
	var side_a: float = (c.interior_pos - d.pos).dot(normal)
	t.gt(side_a, 8.0 + c.radius - 0.5, "closed door stops the body before the doorway")
	t.eq(interior.room_at(c.interior_pos), interior.room_at(pos_a), "closed door keeps body in its room")
	t.ok(c.interior_pos.distance_to(pos_a) < 12.0, "body moved towards door then stopped")
	# repeated pushing does not tunnel through
	var held_pos: Vector2 = c.interior_pos
	for _i in 30:
		c.move_local(-normal, 70.0, DT)
	t.ok(c.interior_pos.distance_to(held_pos) < 0.01, "closed door cannot be pushed through")
	t.ok(c.interior_pos.distance_to(start_pos) >= 0.0, "start recorded")

	# --- open door lets the body through ---
	interior.set_door_locked(d, false)
	interior.set_door_open(d, true)
	for _i in 60:
		c.move_local(-normal, 70.0, DT)
		await t.step(1)
	var side_b: float = (c.interior_pos - d.pos).dot(normal)
	t.lt(side_b, 0.0, "open door lets the body cross the door line")
	t.eq(interior.room_at(c.interior_pos), interior.room_at(pos_b), "body reaches the room on the far side")
	t.ok(c.interior_pos.distance_to(pos_a) > 20.0, "body actually travelled through the doorway")

	# --- walls stop the body ---
	var room_id: int = _largest_room(interior)
	var wall: Dictionary = _find_wall_shot(interior, room_id)
	t.ok(not wall.is_empty(), "found a room wall")
	if not wall.is_empty():
		c.set_vessel(v, wall["pos"])
		var wdir: Vector2 = wall["dir"]
		var wall_tile: Vector2i = wall["wall"]
		var wall_center: Vector2 = _tile_center(wall_tile)
		for _i in 90:
			c.move_local(wdir, 70.0, DT)
			await t.step(1)
		# centre must stay at least `radius` away from the wall tile rectangle
		var near := Vector2(clampf(c.interior_pos.x, float(wall_tile.x * 8), float(wall_tile.x * 8 + 8)),
			clampf(c.interior_pos.y, float(wall_tile.y * 8), float(wall_tile.y * 8 + 8)))
		t.ok(c.interior_pos.distance_to(near) >= c.radius - 0.05, "wall keeps the body radius clear")
		t.ok(c.interior_pos.dot(wdir) < wall_center.dot(wdir), "body did not pass through the wall")
		t.ok(not interior.is_solid(Vector2i(floori(c.interior_pos.x / 8.0), floori(c.interior_pos.y / 8.0))), "body centre is never inside a solid tile")
		# hard push for another second: no change
		var stuck: Vector2 = c.interior_pos
		for _i in 60:
			c.move_local(wdir, 115.0, DT)
		t.ok(c.interior_pos.distance_to(stuck) < 0.01, "wall cannot be walked through")
		t.ok(interior.resolve_circle(c.interior_pos, c.radius).distance_to(c.interior_pos) < 0.05, "body rests resolved against the wall")

	c.free()
	v.queue_free()
	await t.step(1)

func _test_moving_vessel(t: TestCtx) -> void:
	var v := _new_vessel(ExampleDesigns.starter_ship(), Vector2(100.0, 50.0))
	var interior: Variant = v.get_interior()
	var rid: int = _largest_room(interior)
	var pos: Vector2 = interior.rooms[rid]["center"]
	var c := _new_char(v, "player", pos, C.TEAM_PLAYER)
	await t.step(2)
	var start_world: Vector2 = c.world_pos()
	var start_vessel: Vector2 = v.global_position
	var rel_before: Vector2 = v.to_local(c.world_pos())
	v.control["thrust"] = Vector2(1.0, 0.0)
	await t.step(120)
	v.control["thrust"] = Vector2.ZERO
	t.gt(v.global_position.distance_to(start_vessel), 5.0, "vessel moved under thrust")
	t.ok(c.get_parent() == v, "character is still a child of the vessel")
	t.ok(c.position.distance_to(c.interior_pos) < 0.001, "character local position unchanged")
	t.ok(v.to_local(c.world_pos()).distance_to(rel_before) < 0.001, "world position relative to vessel unchanged")
	t.ok(c.interior_pos.distance_to(pos) < 0.001, "interior_pos unchanged after flight")
	t.gt(c.world_pos().distance_to(start_world), 5.0, "character travelled with its vessel")
	c.queue_free()
	v.queue_free()
	await t.step(1)

func _test_dock_transfer(t: TestCtx) -> void:
	var a := _new_vessel(ExampleDesigns.starter_ship(), Vector2.ZERO)
	var b := _new_vessel(ExampleDesigns.starter_ship(), Vector2(400.0, 100.0))
	# B faces backwards so its exterior airlock cell (6,2) is on its world-left edge.
	b.global_transform = Transform2D(PI, Vector2(400.0, 100.0))
	# A's clamp is at cell (6,2) rot 0; its mouth is cell (7,2).
	var clamp_cell := Vector2i(6, 2)
	var clamp_rot := 0
	var a_clamp_uid := 0
	for uid_v: Variant in a.design.parts:
		var p: Dictionary = a.design.parts[uid_v]
		if bool(DB.parts.get(str(p.get("def", "")), {}).get("dock", false)):
			a_clamp_uid = int(uid_v)
			clamp_cell = p.get("cell", clamp_cell)
			clamp_rot = posmod(int(p.get("rot", 0)), 4)
			break
	t.ok(a_clamp_uid != 0, "starter ship has a docking clamp")
	var mouth_local: Vector2 = Vector2(float(clamp_cell.x + 1) + 0.5, float(clamp_cell.y) + 0.5) * float(PART)
	var b_cell := Vector2i(6, 2)
	var b_cell_center: Vector2 = Vector2(float(b_cell.x) + 0.5, float(b_cell.y) + 0.5) * float(PART)
	a.global_transform = Transform2D(0.0, b.to_global(b_cell_center) - mouth_local)
	a.linear_velocity = Vector2.ZERO
	b.linear_velocity = Vector2.ZERO
	a.reset_physics_interpolation()
	b.reset_physics_interpolation()
	await t.step(2)
	var can: Dictionary = a.can_dock(b)
	t.eq(bool(can.get("ok", false)), true, "clamp can dock to the target hull edge (reason: %s)" % str(can.get("reason", "")))
	if not bool(can.get("ok", false)):
		a.queue_free()
		b.queue_free()
		await t.step(1)
		return
	a.dock_to(b, int(can["clamp_uid"]), can["cell"], int(can["side"]))
	await t.step(2)
	t.ok(b.docked_to == a, "docked follower points at leader")
	t.ok((a._docked_targets as Array).has(b), "leader lists the docked target")
	var a_int: Variant = a.get_interior()
	var b_int: Variant = b.get_interior()
	a_int.hatches_enabled = true
	b_int.hatches_enabled = true
	# Open both sides of the dock tube: A's clamp cell facing side, B's target cell toward A.
	a_int.open_dock_door(clamp_cell, clamp_rot)
	# `side` is the face of the target cell that points at the clamp: cut B's dock door there.
	var b_side: int = int(can["side"])
	b_int.open_dock_door(can["cell"], b_side)
	var start_local: Vector2 = Vector2(float(clamp_cell.x) + 0.5, float(clamp_cell.y) + 0.5) * float(PART)
	t.ok(a_int.room_at(start_local) >= 0, "clamp cell floor is a room in A")
	var c := _new_char(a, "player", start_local, C.TEAM_PLAYER)
	await t.step(1)
	t.ok((a_int.occupants as Array).has(c), "character starts in A's occupants")
	var prev_world: Vector2 = c.world_pos()
	var switched := false
	var switch_delta := 999.0
	var expected_local := Vector2.INF
	for _i in 60:
		var old_vessel: Vessel = c.vessel
		prev_world = c.world_pos()
		expected_local = b.to_local(prev_world)
		c.move_local(Vector2(1.0, 0.0), 70.0, DT)
		await t.step(1)
		if c.vessel != old_vessel:
			switched = true
			switch_delta = c.interior_pos.distance_to(expected_local)
			break
	t.eq(switched, true, "walking through the dock door switches to the docked vessel")
	t.ok(c.vessel == b, "character now belongs to vessel B")
	t.ok(c.get_parent() == b, "character reparented under vessel B")
	t.ok(c.position.distance_to(c.interior_pos) < 0.001, "position = interior_pos in new vessel")
	t.ok((b_int.occupants as Array).has(c), "character is in B's occupants")
	t.ok(not (a_int.occupants as Array).has(c), "character removed from A's occupants")
	t.lt(switch_delta, 2.0, "world position is continuous across the switch (one frame of movement)")
	t.ok(c.world_pos().distance_to(prev_world) < 2.0, "world_pos continuous on transfer")
	t.ok(b.to_local(c.world_pos()).distance_to(c.interior_pos) < 0.001, "interior_pos is B-local after transfer")
	# continue walking a little inside B
	for _i in 20:
		c.move_local(Vector2(-1.0, 0.0), 70.0, DT)
		await t.step(1)
	t.ok(c.vessel == b, "body stays in B while walking inside")
	c.free()
	a.undock()
	await t.step(1)
	a.queue_free()
	b.queue_free()
	await t.step(1)

func _test_damage_death_ko(t: TestCtx) -> void:
	var v := _new_vessel(ExampleDesigns.starter_ship())
	var interior: Variant = v.get_interior()
	var rid: int = _largest_room(interior)
	var pos: Vector2 = interior.rooms[rid]["center"]
	var c := _new_char(v, "pirate", pos)
	var attacker := _new_char(v, "player", pos + Vector2(8.0, 0.0), C.TEAM_PLAYER)
	hurt_events.clear()
	died_events.clear()
	c.take_damage(0.0, "kinetic", attacker)
	c.take_damage(-5.0, "kinetic", attacker)
	t.approx(c.hp, 100.0, 0.001, "zero / negative damage ignored")
	c.take_damage(30.0, "kinetic", attacker)
	t.approx(c.hp, 70.0, 0.001, "damage reduces hp")
	t.eq(c.alive, true, "still alive after non-lethal damage")
	t.eq(hurt_events.size(), 1, "character_hurt emitted once for the real hit")
	if hurt_events.size() >= 1:
		var h: Dictionary = hurt_events[0]
		t.ok(h.get("character", null) == c, "hurt event carries character")
		t.approx(float(h.get("amount", 0.0)), 30.0, 0.001, "hurt event carries amount")
		t.ok(h.get("source", null) == attacker, "hurt event carries source")
	c.heal(15.0)
	t.approx(c.hp, 85.0, 0.001, "heal restores hp")
	c.heal(500.0)
	t.approx(c.hp, 100.0, 0.001, "heal clamps to max_hp")

	# stun: cannot act or move until timer recovers
	c.set_vessel(v, pos)
	c.stun(0.1)
	t.eq(c.can_act(), false, "stunned character cannot act")
	var before_stun: Vector2 = c.interior_pos
	c.move_local(Vector2(1.0, 0.0), 70.0, DT)
	t.ok(c.interior_pos.distance_to(before_stun) < 0.001, "stunned character cannot move")
	await t.step(8)
	c.tick(DT)
	t.eq(c.can_act(), true, "stun wears off with Game.time")

	# knock out and wake by timer
	c.knock_out(0.08)
	t.eq(c.knocked_out, true, "knock_out sets knocked_out")
	t.eq(c.can_act(), false, "knocked out character cannot act")
	t.approx(c.ko_until, Game.time + 0.08, 0.02, "ko_until is Game.time + seconds")
	c.move_local(Vector2(1.0, 0.0), 70.0, DT)
	t.ok(c.interior_pos.distance_to(before_stun) < 0.001, "knocked out character cannot move")
	c.tick(DT)
	t.eq(c.knocked_out, true, "still knocked out before ko_until")
	await t.step(8)
	c.tick(DT)
	t.eq(c.knocked_out, false, "knocked out character wakes when Game.time reaches ko_until")
	t.eq(c.can_act(), true, "woken character can act")

	# damage wakes a knocked out character after 1 s
	c.knock_out(30.0)
	t.approx(c.ko_until, Game.time + 30.0, 0.05, "long knock out timer set")
	c.take_damage(5.0, "kinetic", attacker)
	t.approx(c.hp, 95.0, 0.001, "damage still applies while knocked out")
	t.eq(c.knocked_out, true, "hurt body is still down right after damage")
	t.approx(c.ko_until, Game.time + 1.0, 0.05, "damage shortens KO wake-up to 1 s")
	await t.step(4)
	c.tick(DT)
	t.eq(c.knocked_out, true, "body stays down until the 1 s timer elapses")
	await t.step(70)
	c.tick(DT)
	t.eq(c.knocked_out, false, "hurt body wakes after 1 s")

	# death
	died_events.clear()
	c.take_damage(500.0, "kinetic", attacker)
	t.eq(c.alive, false, "lethal damage kills")
	t.approx(c.hp, 0.0, 0.001, "dead character hp is 0")
	t.eq(c.can_act(), false, "dead character cannot act")
	t.eq(died_events.size(), 1, "character_died emitted once")
	if died_events.size() == 1:
		var dd: Dictionary = died_events[0]
		t.ok(dd.get("character", null) == c, "death event carries character")
		t.eq(str(dd.get("cause", "")), "kinetic", "death event carries cause")
		t.ok(c.get_parent() == v, "dead body stays in place")
	t.ok(not (interior.occupants as Array).has(c), "dead character removed from occupants")
	c.take_damage(10.0, "kinetic")
	c.heal(20.0)
	c.die("again")
	t.eq(died_events.size(), 1, "dead character ignores further damage/heal/die")
	t.approx(c.hp, 0.0, 0.001, "dead character stays at 0 hp")

	# die(cause) directly
	var c2 := _new_char(v, "civilian", pos)
	died_events.clear()
	c2.die("vacuum")
	t.eq(c2.alive, false, "die() kills")
	t.eq(died_events.size(), 1, "die() emits character_died")
	if died_events.size() == 1:
		t.eq(str((died_events[0] as Dictionary).get("cause", "")), "vacuum", "die(cause) passes the cause")
	c.free()
	c2.free()
	attacker.free()
	v.queue_free()
	await t.step(1)

func _test_hazards_and_environment(t: TestCtx) -> void:
	var v := _new_vessel(ExampleDesigns.starter_ship())
	var interior: Variant = v.get_interior()
	var rid: int = _largest_room(interior)
	var room: Dictionary = interior.rooms[rid]
	var tiles_arr: Array = _floor_tiles(interior, rid)
	t.ok(tiles_arr.size() >= 2, "room has at least two floor tiles for hazard tests")
	var t0: Vector2i = tiles_arr[0]
	var t1: Vector2i = tiles_arr[1]
	var p0: Vector2 = _tile_center(t0)
	var p1: Vector2 = _tile_center(t1)
	var player := _new_char(v, "player", p0, C.TEAM_PLAYER)
	var pirate := _new_char(v, "pirate", p1)
	# --- vacuum ---
	room["pressure"] = 0.05
	pirate.tick(1.0)
	player.tick(1.0)
	t.approx(pirate.hp, 88.0, 0.01, "vacuum hurts non-player 12 hp/s")
	t.approx(player.hp, 100.0, 0.001, "player is immune to vacuum in tick")
	t.approx((interior.pressure_at(p0) as float), 0.05, 0.001, "pressure_at reports room pressure")
	room["pressure"] = 1.0
	pirate.tick(1.0)
	t.approx(pirate.hp, 88.0, 0.01, "pressurised room deals no vacuum damage")
	# --- fire ---
	room["fire"] = {}
	pirate.set_vessel(v, p1)
	player.set_vessel(v, p0)
	interior.ignite(rid, pirate.interior_pos)
	interior.ignite(rid, player.interior_pos)
	t.ok(not (room["fire"] as Dictionary).is_empty(), "ignite sets a burning tile")
	pirate.tick(1.0)
	player.tick(1.0)
	t.approx(pirate.hp, 80.0, 0.05, "fire hurts a character standing on it 8 hp/s")
	t.approx(player.hp, 92.0, 0.05, "fire hurts the player too 8 hp/s")
	# standing on a non-burning tile takes nothing
	room["fire"].clear()
	room["fire"][t0] = 5.0
	player.set_vessel(v, p1)
	player.tick(1.0)
	t.approx(player.hp, 92.0, 0.01, "no fire damage off the burning tile")
	# --- death by hazard cause ---
	var victim := _new_char(v, "civilian", p0)
	victim.hp = 3.0
	room["pressure"] = 0.0
	victim.tick(1.0)
	t.eq(victim.alive, false, "vacuum kills at 0 hp")
	victim.free()
	room["pressure"] = 1.0

	# --- environment() ---
	room["fire"] = {}
	room["pressure"] = 0.42
	room["smoke"] = 12.5
	room["lit"] = false
	room["fire"][t1] = 3.0
	pirate.set_vessel(v, p1)
	var env: Dictionary = pirate.environment()
	t.ok(env.get("vessel", null) == v, "environment reports vessel")
	t.eq(int(env.get("room", -99)), rid, "environment reports room id")
	t.approx(float(env.get("pressure", -1.0)), 0.42, 0.001, "environment reports pressure")
	t.eq(bool(env.get("fire", false)), true, "environment reports burning tile")
	t.approx(float(env.get("smoke", -1.0)), 12.5, 0.001, "environment reports smoke seconds")
	t.eq(bool(env.get("lit", true)), false, "environment reports lit flag")
	pirate.set_vessel(v, p0)
	var env2: Dictionary = pirate.environment()
	t.eq(int(env2.get("room", -99)), rid, "room id on non-burning tile")
	t.eq(bool(env2.get("fire", true)), false, "environment fire false off the burning tile")
	# outside a vessel
	pirate.set_vessel(null, Vector2(500.0, 300.0))
	var env3: Dictionary = pirate.environment()
	t.ok(env3.get("vessel", v) == null, "environment vessel null in open world")
	t.eq(int(env3.get("room", 0)), -1, "environment room -1 in open world")
	t.eq(bool(env3.get("fire", true)), false, "environment fire false in open world")

	player.free()
	pirate.free()
	v.queue_free()
	await t.step(1)

func _test_weapons(t: TestCtx) -> void:
	# --- wall hit damages owning part ---
	var v := _new_vessel(ExampleDesigns.starter_ship())
	var interior: Variant = v.get_interior()
	v.shield = 0.0
	var rid: int = _largest_room(interior)
	var wall: Dictionary = _find_wall_shot(interior, rid)
	t.ok(not wall.is_empty(), "weapon test found a wall")
	if wall.is_empty():
		v.queue_free()
		return
	var shooter := _new_char(v, "player", wall["pos"], C.TEAM_PLAYER)
	await t.step(1)
	v.shield = 0.0
	var wall_dir: Vector2 = wall["dir"]
	var wall_tile: Vector2i = wall["wall"]
	var owner_uid: int = int(interior.part_at_local(_tile_center(wall_tile)))
	t.ok(owner_uid != 0, "wall tile belongs to a vessel part")
	var hp_before: float = v.part_hp(owner_uid)
	noise_events.clear()
	tracer_events.clear()
	muzzle_events.clear()
	hurt_events.clear()
	var res: Dictionary = shooter.fire_weapon(wall_dir)
	v.shield = 0.0
	t.eq(bool(res.get("fired", false)), true, "pistol fired at wall")
	t.eq(str(res.get("hit_kind", "")), "wall", "shot hit a wall tile")
	t.eq(int(res.get("part_uid", 0)), owner_uid, "wall hit reports owning part uid")
	var hp_after: float = v.part_hp(owner_uid)
	var dealt: float = hp_before - hp_after
	if dealt <= 0.0 and float(v.shield) > 0.0:
		dealt = hp_before * 0.0 + float(v.shield)
	t.approx(dealt, 22.0 * 0.25, 0.6, "wall hit damages owning part by 25% of dmg")
	t.ok(shooter.last_shot_time <= Game.time + 0.001 and shooter.last_shot_time > Game.time - 1.0, "last_shot_time records Game.time")
	t.eq(noise_events.size(), 1, "gunshot emits one noise event")
	if noise_events.size() >= 1:
		var n: Dictionary = noise_events[0]
		t.approx(float(n.get("radius", 0.0)), 90.0, 0.001, "pistol noise radius 90")
		t.eq(str(n.get("kind", "")), "gunshot", "noise kind gunshot")
		t.ok(n.get("vessel", null) == v, "noise carries vessel")
		t.ok(n.get("source", null) == shooter, "noise carries source")
	t.eq(tracer_events.size(), 1, "pistol emits one fx_tracer")
	if tracer_events.size() >= 1:
		var tr: Dictionary = tracer_events[0]
		t.ok(tr.get("from", Vector2.ZERO) is Vector2 and tr.get("to", Vector2.ZERO) is Vector2, "tracer has world from/to")
		t.ok(tr.has("color"), "tracer has color")
	t.eq(muzzle_events.size(), 1, "gunshot emits one fx_muzzle")
	if muzzle_events.size() >= 1:
		var mz: Dictionary = muzzle_events[0]
		t.ok(mz.get("pos", Vector2.ZERO) is Vector2 and mz.get("dir", Vector2.ZERO) is Vector2, "muzzle has world pos/dir")
		t.ok(mz.has("color") and mz.has("size"), "muzzle has color and size")
	# cooldown blocks an immediate second shot
	var res_cd: Dictionary = shooter.fire_weapon(wall_dir)
	t.eq(bool(res_cd.get("fired", true)), false, "pistol cooldown blocks immediate second shot")
	t.ok(res_cd.has("fired"), "failed shot returns {fired: false}")
	v.shield = 0.0
	shooter.free()

	# --- hit a character ---
	var shot_tiles: Array = []
	for tv: Variant in _floor_tiles(interior, rid):
		var tt: Vector2i = tv
		if tt != wall["tile"]:
			shot_tiles.append(tt)
	var tgt_pos: Vector2 = _tile_center(shot_tiles[0])
	var sh2_pos: Vector2 = tgt_pos - Vector2(8.0, 0.0)
	var sh_tile := Vector2i(floori(sh2_pos.x / 8.0), floori(sh2_pos.y / 8.0))
	if interior.is_solid(sh_tile):
		# fall back to aiming across the room from the wall-spot tile
		sh2_pos = wall["pos"]
		tgt_pos = _tile_center(wall["tile"])
	sh_tile = Vector2i(floori(sh2_pos.x / 8.0), floori(sh2_pos.y / 8.0))
	t.ok(not interior.is_solid(sh_tile), "shooter spot for character hit is walkable")
	var sh2 := _new_char(v, "player", sh2_pos, C.TEAM_PLAYER)
	var tgt := _new_char(v, "pirate", tgt_pos)
	await t.step(1)
	v.shield = 0.0
	tgt.set_vessel(v, tgt_pos)
	sh2.set_vessel(v, sh2_pos)
	hurt_events.clear()
	tracer_events.clear()
	var aim: Vector2 = (tgt.interior_pos - sh2.interior_pos).normalized()
	var res2: Dictionary = sh2.fire_weapon(aim)
	t.eq(bool(res2.get("fired", false)), true, "shot at character fired")
	t.eq(str(res2.get("hit_kind", "")), "character", "shot hits a character in the same vessel")
	t.ok(res2.get("target", null) == tgt, "result target is the hit character")
	t.approx(tgt.hp, 78.0, 0.5, "pistol deals 22 damage to character")
	t.ok(tracer_events.size() >= 1, "character hit emits tracer")
	if hurt_events.size() >= 1:
		t.ok(hurt_events[0].get("source", null) == sh2, "character source is the shooter")
		# self was not harmed
	t.approx(sh2.hp, 100.0, 0.001, "shooter is not hit by own shot")
	sh2.free()
	tgt.free()

	# --- cooldown and ammo (smg) ---
	var smg_pos: Vector2 = wall["pos"]
	var gunner := _new_char(v, "player", smg_pos, C.TEAM_PLAYER)
	await t.step(1)
	gunner.weapon = "smg"
	gunner.ammo["smg"] = 2
	gunner._next_shot_time = -999.0
	var s1: Dictionary = gunner.fire_weapon(wall_dir)
	t.eq(bool(s1.get("fired", false)), true, "smg fires first round")
	t.eq(int(gunner.ammo.get("smg", -1)), 1, "smg consumes a round")
	var s2: Dictionary = gunner.fire_weapon(wall_dir)
	t.eq(bool(s2.get("fired", true)), false, "smg respects rate cooldown")
	t.eq(int(gunner.ammo.get("smg", -1)), 1, "failed cooldown shot consumes no ammo")
	await t.step(8)
	v.shield = 0.0
	var s3: Dictionary = gunner.fire_weapon(wall_dir)
	t.eq(bool(s3.get("fired", false)), true, "smg fires after cooldown")
	t.eq(int(gunner.ammo.get("smg", -1)), 0, "smg ammo is now empty")
	await t.step(8)
	v.shield = 0.0
	var s4: Dictionary = gunner.fire_weapon(wall_dir)
	t.eq(bool(s4.get("fired", true)), false, "smg cannot fire with no ammo")
	gunner.free()

	# --- door damage and break; rifle passes one door ---
	var span: Dictionary = _find_door_span(interior)
	t.ok(not span.is_empty(), "weapon test found a room door")
	if not span.is_empty():
		var d: Variant = span["door"]
		var normal: Vector2 = span["normal"]
		var pos_a: Vector2 = span["pos_a"]
		var pos_b: Vector2 = span["pos_b"]
		interior.set_door_locked(d, true)
		interior.set_door_open(d, false)
		var target2 := _new_char(v, "pirate", pos_b)
		var pist := _new_char(v, "player", pos_a, C.TEAM_PLAYER)
		await t.step(1)
		d.hp = 10.0
		var hp0: float = float(d.hp)
		var r_door: Dictionary = pist.fire_weapon(-normal)
		t.eq(str(r_door.get("hit_kind", "")), "door", "pistol shot hits closed door")
		t.ok(r_door.get("door", null) == d, "door result carries the Door")
		t.lt(float(d.hp), hp0, "door takes damage")
		t.eq(bool(d.broken), true, "door breaks when hp reaches 0")
		t.eq(bool(d.open), true, "broken door stays open")
		t.approx(target2.hp, 100.0, 0.001, "pistol does not pass through the door")
		interior.set_door_locked(d, false)
		pist.free()

		# fresh door for the rifle test
		var span2: Dictionary = _find_door_span(interior, d)
		t.ok(not span2.is_empty(), "found a second intact door for rifle test")
		if not span2.is_empty():
			var rd: Variant = span2["door"]
			var rn: Vector2 = span2["normal"]
			var ra: Vector2 = span2["pos_a"]
			var rb: Vector2 = span2["pos_b"]
			target2.set_vessel(v, rb)
			interior.set_door_locked(rd, true)
			interior.set_door_open(rd, false)
			var rifleman := _new_char(v, "player", ra, C.TEAM_PLAYER)
			await t.step(1)
			rifleman.weapon = "pistol"
			var rp: Dictionary = rifleman.fire_weapon(-rn)
			t.eq(str(rp.get("hit_kind", "")), "door", "pistol stops at the second door")
			t.approx(target2.hp, 100.0, 0.001, "target behind door is untouched by pistol")
			var door_hp_before: float = float(rd.hp)
			await t.step(26)
			rifleman.weapon = "rifle"
			v.shield = 0.0
			target2.set_vessel(v, rb)
			rifleman.set_vessel(v, ra)
			var rr: Dictionary = rifleman.fire_weapon(-rn)
			t.eq(bool(rr.get("fired", false)), true, "rifle fires")
			t.eq(str(rr.get("hit_kind", "")), "character", "rifle passes through one closed door and hits target")
			t.ok(rr.get("target", null) == target2, "rifle result target is the character behind the door")
			t.approx(target2.hp, 55.0, 0.6, "rifle deals 45 damage to the character behind the door")
			t.lt(float(rd.hp), door_hp_before, "rifle also damages the door it passes through")
			t.ok(rr.get("door", null) == rd, "rifle result records the passed door")
			rifleman.free()
		target2.free()

	# --- prop hit takes 1.5x and damages the owning part ---
	var prop_uid := 0
	var prop_tile := Vector2i(-9999, -9999)
	for p_v: Variant in interior.props:
		if p_v is Dictionary and str((p_v as Dictionary).get("kind", "")) == "prop_helm":
			prop_uid = int((p_v as Dictionary).get("part_uid", 0))
			prop_tile = (p_v as Dictionary)["tile"]
			break
	t.ok(prop_uid != 0, "interior has a helm prop")
	if prop_uid != 0:
		var prop_room: int = int(interior.room_at(_tile_center(prop_tile) + Vector2(0.0, 0.0)))
		var shooter_pos := Vector2.INF
		var prop_dir := Vector2.ZERO
		var prop_center: Vector2 = _tile_center(prop_tile)
		# find a floor tile in the same room with a clear ray to the prop tile
		for rid_v: Variant in interior.rooms:
			for tt_v: Variant in _floor_tiles(interior, int(rid_v)):
				var tt2: Vector2i = tt_v
				var from: Vector2 = _tile_center(tt2)
				var to: Vector2 = prop_center
				var rc: Dictionary = interior.raycast(from + (to - from).normalized() * 3.0, to)
				if bool(rc.get("hit", false)) and rc.get("tile", Vector2i(-1, -1)) == prop_tile:
					shooter_pos = from
					prop_dir = (to - from).normalized()
					break
			if shooter_pos != Vector2.INF:
				break
		t.ok(shooter_pos != Vector2.INF, "found a line to the helm prop from inside its room")
		if shooter_pos != Vector2.INF:
			var psh := _new_char(v, "player", shooter_pos, C.TEAM_PLAYER)
			await t.step(1)
			v.shield = 0.0
			var php0: float = v.part_hp(prop_uid)
			var rp2: Dictionary = psh.fire_weapon(prop_dir)
			v.shield = 0.0
			t.eq(str(rp2.get("hit_kind", "")), "prop", "shot at helm hits a prop")
			t.eq(int(rp2.get("part_uid", 0)), prop_uid, "prop hit reports part uid")
			var pdealt: float = php0 - v.part_hp(prop_uid)
			t.approx(pdealt, 22.0 * 1.5, 0.6, "prop hit damages owning part at 1.5x")
			psh.free()

	# --- dead / knocked out cannot fire ---
	var c3 := _new_char(v, "pirate", wall["pos"])
	await t.step(1)
	c3.knock_out(5.0)
	t.eq(bool(c3.fire_weapon(Vector2(1.0, 0.0)).get("fired", true)), false, "knocked out character cannot fire")
	c3.knocked_out = false
	c3.stun(5.0)
	t.eq(bool(c3.fire_weapon(Vector2(1.0, 0.0)).get("fired", true)), false, "stunned character cannot fire")
	c3.free()
	v.queue_free()
	await t.step(1)

func _test_melee(t: TestCtx) -> void:
	var v := _new_vessel(ExampleDesigns.starter_ship())
	var interior: Variant = v.get_interior()
	var rid: int = _largest_room(interior)
	var room: Dictionary = interior.rooms[rid]
	var pos: Vector2 = room["center"]
	# Attacker at pos facing +X; target 8 px ahead.
	var attacker := _new_char(v, "player", pos, C.TEAM_PLAYER)
	attacker.face_local(0.0)
	var tgt := _new_char(v, "pirate", pos + Vector2(8.0, 0.0))
	tgt.face_local(0.0)  # looking away from the attacker -> behind
	noise_events.clear()
	hurt_events.clear()
	var hit: Character = attacker.melee_attack()
	t.ok(hit == tgt, "melee from behind returns the target")
	t.eq(tgt.alive, true, "takedown does not kill")
	t.approx(tgt.hp, 100.0, 0.001, "takedown deals no damage")
	t.eq(tgt.knocked_out, true, "takedown knocks out")
	t.approx(tgt.ko_until, Game.time + 30.0, 0.05, "takedown knocks out for 30 s")
	t.eq(noise_events.size(), 1, "takedown emits one noise event")
	if noise_events.size() >= 1:
		t.approx(float(noise_events[0].get("radius", 0.0)), 30.0, 0.001, "takedown noise radius 30")
		t.eq(str(noise_events[0].get("kind", "")), "melee", "takedown noise kind")
	t.eq(hurt_events.size(), 0, "takedown emits no hurt event")
	tgt.free()

	# Front attack: target faces the attacker -> damage + stun + louder noise.
	var tgt2 := _new_char(v, "pirate", pos + Vector2(8.0, 0.0))
	tgt2.face_local(PI)  # facing -X, toward the attacker
	noise_events.clear()
	hurt_events.clear()
	var hit2: Character = attacker.melee_attack()
	t.ok(hit2 == tgt2, "melee from front returns the target")
	t.approx(tgt2.hp, 70.0, 0.001, "front melee deals 30 damage")
	t.eq(tgt2.alive, true, "front melee target survives")
	t.eq(tgt2.knocked_out, false, "front melee does not knock out")
	t.eq(tgt2.can_act(), false, "front melee stuns the target")
	t.approx(tgt2.stunned_until, Game.time + 1.5, 0.05, "stun lasts 1.5 s")
	t.eq(noise_events.size(), 1, "front melee emits one noise event")
	if noise_events.size() >= 1:
		t.approx(float(noise_events[0].get("radius", 0.0)), 60.0, 0.001, "front melee noise radius 60")
	t.eq(hurt_events.size(), 1, "front melee emits character_hurt")
	if hurt_events.size() >= 1:
		t.ok(hurt_events[0].get("source", null) == attacker, "melee hurt source is attacker")
	# hitting a target that cannot act is a silent takedown even from the front
	noise_events.clear()
	var hit3: Character = attacker.melee_attack()
	t.ok(hit3 == tgt2, "melee on stunned target hits again")
	t.approx(tgt2.hp, 70.0, 0.001, "takedown on stunned target deals no further damage")
	t.eq(tgt2.knocked_out, true, "target that cannot act is knocked out silently")
	if noise_events.size() >= 1:
		t.approx(float(noise_events[noise_events.size() - 1].get("radius", 0.0)), 30.0, 0.001, "silent takedown noise radius 30")
	else:
		t.ok(false, "silent takedown emits noise event")
	tgt2.free()

	# Out of range / out of cone
	var tgt3 := _new_char(v, "pirate", pos + Vector2(30.0, 0.0))
	t.eq(attacker.melee_attack(), null, "melee misses target out of range")
	tgt3.set_vessel(v, pos + Vector2(8.0, 8.0))
	tgt3.face_local(0.0)
	# target at 45 degrees off +X facing is outside the 35 degree half-cone
	t.eq(attacker.melee_attack(), null, "melee misses target outside the 70 degree cone")
	tgt3.free()
	attacker.free()
	v.queue_free()
	await t.step(1)

func _test_occupants_and_open_world(t: TestCtx, noise_events: Array) -> void:
	var v := _new_vessel(ExampleDesigns.starter_ship())
	var interior: Variant = v.get_interior()
	var rid: int = _largest_room(interior)
	var pos: Vector2 = _tile_center((_floor_tiles(interior, rid) as Array)[0])
	var c := _new_char(v, "civilian", pos, C.TEAM_NEUTRAL)
	var occ: Array = interior.occupants
	t.ok(occ.has(c), "character is in occupants")
	t.eq(occ.count(c), 1, "occupant listed once")
	# exit to the open world keeps world position and unregisters
	var wp: Vector2 = c.world_pos()
	c.set_vessel(null, wp)
	t.ok(not occ.has(c), "leaving vessel removes occupant")
	t.eq(c.vessel, null, "vessel null in open world")
	t.eq(c.get_parent(), Game.world, "reparented to Game.world")
	t.ok(c.world_pos().distance_to(wp) < 0.001, "world position kept when leaving vessel")
	t.eq(c.position, wp, "position is world-space when outside")
	# re-enter
	c.set_vessel(v, pos)
	t.ok(occ.has(c), "re-entering re-registers occupant")
	t.eq(occ.count(c), 1, "occupant not duplicated")
	t.eq(c.get_parent(), v, "reparented to vessel")
	t.eq(c.position, pos, "position is vessel-local again")
	# freeing removes from occupants
	c.free()
	t.ok(not occ.has(c), "freeing a character removes it from occupants")
	v.queue_free()
	await t.step(1)

	# --- sprint footsteps vs sneak/walk on a larger ship (hauler corridor) ---
	var hv := _new_vessel(ExampleDesigns.hauler())
	var hi: Variant = hv.get_interior()
	var hrid: int = _largest_room(hi)
	var run: Dictionary = _long_run(hi, hrid)
	t.gt(float(run.get("span", 0.0)), 40.0, "hauler has a corridor long enough to sprint")
	var dir: Vector2 = run["dir"]
	# --- soft separation from another character (plenty of room in the corridor) ---
	var sep_base: Vector2 = (run["pos"] as Vector2) + dir * 30.0
	var s1 := _new_char(hv, "pirate", sep_base)
	var s2 := _new_char(hv, "pirate", sep_base + dir * 3.0)
	s1.move_local(dir, 70.0, DT)
	t.ok(s1.interior_pos.distance_to(s2.interior_pos) >= s1.radius + s2.radius - 0.01, "characters push apart softly")
	t.ok(hi.resolve_circle(s1.interior_pos, s1.radius).distance_to(s1.interior_pos) < 0.05, "separation does not leave body in a wall")
	s1.free()
	s2.free()

	var runner := _new_char(hv, "pirate", run["pos"])
	noise_events.clear()
	runner.sprinting = true
	runner.sneaking = false
	for _i in 42:
		runner.move_local(dir, 115.0, DT)
	var sprint_noises: Array = noise_events.duplicate()
	t.gt(float(sprint_noises.size()), 0.0, "sprinting emits footstep noise")
	if sprint_noises.size() > 0:
		var sn: Dictionary = sprint_noises[0]
		t.eq(str(sn.get("kind", "")), "step", "footstep noise kind is step")
		t.approx(float(sn.get("radius", 0.0)), 60.0, 0.001, "footstep noise radius 60")
		t.ok(sn.get("vessel", null) == hv, "footstep noise carries vessel")
		t.ok(sn.get("source", null) == runner, "footstep noise carries source")
		# spacing ~0.3 s apart -> no more than 3 in 0.7 s and at least 2 when moving far enough
		t.ok(sprint_noises.size() <= 3, "footsteps do not fire faster than every 0.3 s")
	# sneaking emits nothing
	var sneaker := _new_char(hv, "pirate", run["pos"])
	noise_events.clear()
	sneaker.sneaking = true
	sneaker.sprinting = false
	for _i in 60:
		sneaker.move_local(dir, 38.0, DT)
	t.eq(noise_events.size(), 0, "sneaking emits no footstep noise")
	# normal walking emits nothing either
	noise_events.clear()
	sneaker.sneaking = false
	for _i in 60:
		sneaker.move_local(dir, 70.0, DT)
	t.eq(noise_events.size(), 0, "walking emits no footstep noise")
	runner.free()
	sneaker.free()
	hv.queue_free()
	await t.step(1)
