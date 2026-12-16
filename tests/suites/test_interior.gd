extends RefCounted
## Interior suite: deterministic generation, rooms, props, doors, hatches/docks, atmosphere,
## breaches, fire, smoke, raycast/collision, pathfinding, example designs and performance.

class Occ:
	var interior_pos: Vector2 = Vector2.ZERO
	func _init(p: Vector2 = Vector2.ZERO) -> void:
		interior_pos = p

var _noises: Array = []
var _noise_cb: Callable

func run(t: TestCtx) -> void:
	await t.step(1)
	_noise_cb = func(d: Dictionary) -> void: _noises.append(d)
	Ev.on("noise", _noise_cb)
	await _test_generation_rules(t)
	await _test_rooms_and_props(t)
	await _test_doors(t)
	await _test_dock_doors(t)
	await _test_breach_and_seal(t)
	await _test_outside_damage(t)
	await _test_fire_smoke(t)
	await _test_raycast_resolve(t)
	await _test_pathfinding(t)
	await _test_examples(t)
	Ev.off("noise", _noise_cb)

func _make_v(design: ShipDesign, opts: Dictionary = {}) -> Vessel:
	var v := Vessel.new()
	v.setup(design, opts)
	return v

func _free_v(v: Vessel) -> void:
	if v != null and is_instance_valid(v):
		if v.is_inside_tree():
			v.queue_free()
		else:
			v.free()

func _tile_centre(t: Vector2i) -> Vector2:
	return Vector2((float(t.x) + 0.5) * 8.0, (float(t.y) + 0.5) * 8.0)

func _find_room_by_type(inter: ShipInterior, rtype: String) -> int:
	for rid_v: Variant in inter.rooms:
		if str((inter.rooms[rid_v] as Dictionary)["type"]) == rtype:
			return int(rid_v)
	return -1

# --- 1. generation rules ---------------------------------------------------------------------

func _test_generation_rules(t: TestCtx) -> void:
	var wall := DB.tile_id("wall_metal")
	var floor_metal := DB.tile_id("floor_metal")
	var door_id := DB.tile_id("door")
	var hatch_id := DB.tile_id("hatch")
	var dock_id := DB.tile_id("dock_tube")

	# Single corridor hull cell: wall ring, 2x2 floor inside.
	var d1 := ShipDesign.new()
	var uid_a := d1.add_part("hull", Vector2i(0, 0), 0)
	var v1 := _make_v(d1)
	var i1 := v1.get_interior()
	t.eq(i1.origin, Vector2i.ZERO, "single cell origin")
	t.eq(i1.size, Vector2i(4, 4), "single cell size 4x4 tiles")
	t.eq(i1.get_tile(Vector2i(0, 0)), wall, "outer corner is wall")
	t.eq(i1.get_tile(Vector2i(3, 0)), wall, "top-right corner is wall")
	t.eq(i1.get_tile(Vector2i(0, 3)), wall, "bottom-left corner is wall")
	t.eq(i1.get_tile(Vector2i(3, 3)), wall, "bottom-right corner is wall")
	t.eq(i1.get_tile(Vector2i(1, 0)), wall, "top edge middle is wall")
	t.eq(i1.get_tile(Vector2i(0, 1)), wall, "left edge middle is wall")
	t.eq(i1.get_tile(Vector2i(3, 2)), wall, "right edge middle is wall")
	t.eq(i1.get_tile(Vector2i(2, 3)), wall, "bottom edge middle is wall")
	for ty in range(1, 3):
		for tx in range(1, 3):
			t.eq(i1.get_tile(Vector2i(tx, ty)), floor_metal, "interior floor at (%d,%d)" % [tx, ty])
			t.ok(not i1.is_solid(Vector2i(tx, ty)), "interior floor not solid")
			t.ok(i1.is_walkable(Vector2i(tx, ty)), "interior floor walkable")
	t.ok(i1.is_solid(Vector2i(0, 0)), "wall solid")
	t.ok(i1.blocks_sight(Vector2i(0, 0)), "wall blocks sight")
	t.ok(not i1.is_walkable(Vector2i(0, 0)), "wall not walkable")
	t.eq(i1.get_tile(Vector2i(-1, 0)), 0, "out of bounds tile is 0 (space)")
	t.ok(not i1.is_solid(Vector2i(-1, 0)), "space is not solid")
	t.ok(not i1.is_walkable(Vector2i(-1, 0)), "space is not walkable")
	t.eq(i1.doors.size(), 0, "no doors in a single cell")
	t.eq(i1.rooms.size(), 1, "one room in a single cell")
	t.eq(i1.part_at_local(Vector2(16, 16)), uid_a, "part_at_local returns owner uid")
	t.eq(i1.part_at_local(Vector2(2, 2)), uid_a, "part_at_local on wall returns owner uid")
	t.eq(i1.part_at_local(Vector2(-4, 4)), 0, "part_at_local outside returns 0")
	t.eq(int(i1.part_room[uid_a]), 0, "part_room maps part to its room")
	_free_v(v1)

	# Same room type neighbours stay open (no wall, no door).
	var d2 := ShipDesign.new()
	d2.add_part("hull", Vector2i(0, 0), 0)
	d2.add_part("hull", Vector2i(1, 0), 0)
	var v2 := _make_v(d2)
	var i2 := v2.get_interior()
	t.eq(i2.size, Vector2i(8, 4), "two-cell grid size")
	t.eq(i2.get_tile(Vector2i(3, 1)), floor_metal, "shared edge open (left side)")
	t.eq(i2.get_tile(Vector2i(4, 1)), floor_metal, "shared edge open (right side)")
	t.eq(i2.get_tile(Vector2i(3, 2)), floor_metal, "shared edge open lower")
	t.ok(i2.is_walkable(Vector2i(3, 1)) and i2.is_walkable(Vector2i(4, 1)), "open boundary is walkable")
	t.eq(i2.get_tile(Vector2i(0, 0)), wall, "outer corner still wall with same-type neighbour")
	t.eq(i2.get_tile(Vector2i(7, 0)), wall, "far outer corner wall")
	t.eq(i2.doors.size(), 0, "same room type creates no doors")
	t.eq(i2.rooms.size(), 1, "same room type is one room")
	t.eq((i2.rooms[0] as Dictionary)["tiles"].size(), 12, "two-cell room has 12 floor tiles")
	_free_v(v2)

	# Different room type neighbours share a 4-tile door.
	var d3 := ShipDesign.new()
	var hull_uid := d3.add_part("hull", Vector2i(0, 0), 0)
	var cock_uid := d3.add_part("cockpit", Vector2i(1, 0), 0)
	var v3 := _make_v(d3)
	var i3 := v3.get_interior()
	t.eq(i3.doors.size(), 1, "different room types create one shared door")
	var door: Door = i3.doors[0]
	t.eq(door.kind, "door", "interior door kind")
	t.eq(door.tiles.size(), 4, "interior door is 4 tiles")
	var want_tiles: Array[Vector2i] = [Vector2i(3, 1), Vector2i(3, 2), Vector2i(4, 1), Vector2i(4, 2)]
	for wt: Vector2i in want_tiles:
		t.ok(door.tiles.has(wt), "door covers tile %s" % str(wt))
		t.eq(i3.get_tile(wt), door_id, "door tile id at %s" % str(wt))
		t.eq(i3.door_at_tile(wt), door, "door_at_tile finds door at %s" % str(wt))
	t.eq(door.horizontal, false, "door between left/right cells is vertical (not horizontal)")
	t.approx(door.pos.x, 32.0, 0.001, "door pos x centre")
	t.approx(door.pos.y, 16.0, 0.001, "door pos y centre")
	t.eq(i3.get_tile(Vector2i(3, 0)), wall, "corner above door is wall")
	t.eq(i3.get_tile(Vector2i(3, 3)), wall, "corner below door is wall")
	t.eq(i3.get_tile(Vector2i(4, 0)), wall, "neighbour corner above door is wall")
	t.eq(i3.get_tile(Vector2i(4, 3)), wall, "neighbour corner below door is wall")
	t.eq(i3.rooms.size(), 2, "two different room types are two rooms")
	var r_corr := _find_room_by_type(i3, "corridor")
	var r_cock := _find_room_by_type(i3, "cockpit")
	t.ok(r_corr >= 0 and r_cock >= 0, "corridor and cockpit rooms exist")
	t.eq(door.room_a, r_corr, "door.room_a is the left corridor")
	t.eq(door.room_b, r_cock, "door.room_b is the right cockpit")
	t.eq(int(i3.part_room[hull_uid]), r_corr, "hull part maps to corridor room")
	t.eq(int(i3.part_room[cock_uid]), r_cock, "cockpit part maps to cockpit room")
	var r_corr_d: Dictionary = i3.rooms[r_corr]
	var r_cock_d: Dictionary = i3.rooms[r_cock]
	t.eq((r_corr_d["tiles"] as Array).size(), 4, "corridor room has its 4 interior tiles")
	t.ok(not (r_corr_d["tiles"] as Array).has(Vector2i(3, 1)), "door tiles are not part of the room")
	t.eq((r_cock_d["parts"] as Array).size(), 1, "cockpit room knows its part")
	t.eq(i3.room_at(Vector2(16, 16)), r_corr, "room_at finds corridor")
	t.eq(i3.room_at(Vector2(48, 16)), r_cock, "room_at finds cockpit")
	t.eq(i3.room_at(Vector2(2, 2)), -1, "room_at on a wall is -1")
	t.eq(i3.room_at(Vector2(-50, 16)), -1, "room_at outside is -1")
	_free_v(v3)

	# Vertical neighbour: door line runs along local X (horizontal = true).
	var d4 := ShipDesign.new()
	d4.add_part("hull", Vector2i(0, 0), 0)
	d4.add_part("medbay", Vector2i(0, 1), 0)
	var v4 := _make_v(d4)
	var i4 := v4.get_interior()
	t.eq(i4.doors.size(), 1, "vertical neighbour creates one door")
	var door4: Door = i4.doors[0]
	var want4: Array[Vector2i] = [Vector2i(1, 3), Vector2i(2, 3), Vector2i(1, 4), Vector2i(2, 4)]
	for wt2: Vector2i in want4:
		t.ok(door4.tiles.has(wt2), "horizontal door covers %s" % str(wt2))
	t.eq(door4.horizontal, true, "door between above/below cells runs along X")
	t.approx(door4.pos.x, 16.0, 0.001, "horizontal door pos x")
	t.approx(door4.pos.y, 32.0, 0.001, "horizontal door pos y")
	t.eq(door4.room_a, _find_room_by_type(i4, "corridor"), "horizontal door room_a is upper room")
	t.eq(door4.room_b, _find_room_by_type(i4, "medbay"), "horizontal door room_b is lower room")
	_free_v(v4)

	# Corners inside a 2x2 same-room block are floor, outer corners wall.
	var d5 := ShipDesign.new()
	for cy in 2:
		for cx in 2:
			d5.add_part("hull", Vector2i(cx, cy), 0)
	var v5 := _make_v(d5)
	var i5 := v5.get_interior()
	for jt: Vector2i in [Vector2i(3, 3), Vector2i(4, 3), Vector2i(3, 4), Vector2i(4, 4)]:
		t.eq(i5.get_tile(jt), floor_metal, "inner junction corner %s is floor" % str(jt))
		t.ok(i5.is_walkable(jt), "inner junction corner %s walkable" % str(jt))
	t.eq(i5.get_tile(Vector2i(0, 0)), wall, "outer corner wall in 2x2 block")
	t.eq(i5.get_tile(Vector2i(7, 7)), wall, "far outer corner wall in 2x2 block")
	t.eq(i5.rooms.size(), 1, "2x2 same-type block is one room")
	t.eq((i5.rooms[0] as Dictionary)["tiles"].size(), 36, "2x2 hull block has 36 floor tiles (6x6)")
	_free_v(v5)

	# Airlock hatch on its facing side (rot 0 = +X).
	var d6 := ShipDesign.new()
	d6.add_part("hull", Vector2i(1, 0), 0)
	var air_uid := d6.add_part("airlock", Vector2i(2, 0), 0)
	var v6 := _make_v(d6)
	var i6 := v6.get_interior()
	t.eq(i6.doors.size(), 2, "airlock cell has one interior door and one hatch")
	var hatch: Door = null
	var idoor: Door = null
	for dr: Door in i6.doors:
		if dr.kind == "hatch":
			hatch = dr
		else:
			idoor = dr
	t.ok(hatch != null, "airlock creates a hatch door")
	t.ok(idoor != null, "airlock has interior door to different room")
	if hatch != null:
		t.eq(hatch.tiles.size(), 2, "exterior hatch is 2 tiles")
		t.ok(hatch.tiles.has(Vector2i(11, 1)) and hatch.tiles.has(Vector2i(11, 2)), "hatch on facing (+X) ring middle two tiles")
		t.eq(hatch.horizontal, false, "right-side hatch line is vertical")
		t.eq(hatch.room_b, -1, "hatch leads outside (room_b = -1)")
		t.eq(hatch.room_a, _find_room_by_type(i6, "airlock"), "hatch room_a is the airlock room")
		t.eq(hatch.open, false, "hatch starts closed")
		t.eq(i6.get_tile(Vector2i(11, 1)), hatch_id, "hatch tile id on ring")
		t.ok(i6.is_solid(Vector2i(11, 1)), "closed hatch is solid")
		t.eq(i6.get_tile(Vector2i(12, 1)), 0, "outside hatch is space")
		t.eq(i6.part_room[air_uid], _find_room_by_type(i6, "airlock"), "airlock part room")
		t.eq(hatch.room_b, -1, "hatch room_b outside")
	_free_v(v6)
	# Hatch on bottom facing side (rot 1 = +Y).
	var d7 := ShipDesign.new()
	d7.add_part("airlock", Vector2i(0, 0), 1)
	var v7 := _make_v(d7)
	var i7 := v7.get_interior()
	t.eq(i7.doors.size(), 1, "isolated airlock has only its hatch")
	var hatch7: Door = i7.doors[0]
	t.eq(hatch7.kind, "hatch", "rot 1 airlock hatch kind")
	t.ok(hatch7.tiles.has(Vector2i(1, 3)) and hatch7.tiles.has(Vector2i(2, 3)), "rot 1 hatch on bottom ring middle tiles")
	t.eq(hatch7.horizontal, true, "bottom hatch runs along X")
	_free_v(v7)
	# Airlock blocked in front: no hatch, just a normal wall/door to the neighbour.
	var d8 := ShipDesign.new()
	d8.add_part("airlock", Vector2i(0, 0), 0)
	d8.add_part("hull", Vector2i(1, 0), 0)
	var v8 := _make_v(d8)
	var i8 := v8.get_interior()
	for dr8: Door in i8.doors:
		t.eq(dr8.kind, "door", "blocked airlock has no hatch")
	_free_v(v8)

	# Dock tube door: docking_clamp and st_dock (dock takes priority over airlock).
	var d9 := ShipDesign.new()
	var clamp_uid := d9.add_part("docking_clamp", Vector2i(0, 0), 0)
	var v9 := _make_v(d9)
	var i9 := v9.get_interior()
	t.eq(i9.doors.size(), 1, "docking clamp creates a dock door")
	var dock9: Door = i9.doors[0]
	t.eq(dock9.kind, "dock", "clamp door kind is dock")
	t.eq(dock9.tiles.size(), 2, "dock door is 2 tiles")
	t.ok(dock9.tiles.has(Vector2i(3, 1)) and dock9.tiles.has(Vector2i(3, 2)), "dock tube tiles on facing ring")
	t.eq(i9.get_tile(Vector2i(3, 1)), dock_id, "dock tube tile id")
	t.eq(dock9.room_b, -1, "dock door leads outside")
	t.eq(int(i9.part_room[clamp_uid]), dock9.room_a, "clamp part room matches dock room")
	_free_v(v9)
	var d10 := ShipDesign.new()
	d10.add_part("st_dock", Vector2i(0, 0), 2)
	var v10 := _make_v(d10)
	var i10 := v10.get_interior()
	t.eq(i10.doors.size(), 1, "st_dock creates one exterior door")
	t.eq(i10.doors[0].kind, "dock", "st_dock with airlock+dock gets dock kind")
	t.ok(i10.doors[0].tiles.has(Vector2i(0, 1)) and i10.doors[0].tiles.has(Vector2i(0, 2)), "st_dock rot 2 dock on left ring")
	_free_v(v10)

	# Solid parts become machine tiles and are solid + sight-blocking with part_room = -1.
	var d11 := ShipDesign.new()
	var thr_uid := d11.add_part("thruster_m", Vector2i(0, 0), 0)
	var arm_uid := d11.add_part("armor", Vector2i(1, 0), 0)
	var v11 := _make_v(d11)
	var i11 := v11.get_interior()
	t.eq(int(i11.part_room[thr_uid]), -1, "solid part part_room -1")
	t.eq(int(i11.part_room[arm_uid]), -1, "solid armor part_room -1")
	t.eq(i11.rooms.size(), 0, "solid-only design has no rooms")
	var all_solid := true
	var all_sight := true
	for ty in range(0, 4):
		for tx in range(0, 8):
			var tile := i11.get_tile(Vector2i(tx, ty))
			if tile == 0:
				all_solid = false
			if not i11.is_solid(Vector2i(tx, ty)):
				all_solid = false
			if not i11.blocks_sight(Vector2i(tx, ty)):
				all_sight = false
	t.ok(all_solid, "all 16 tiles of each solid part cell are solid")
	t.ok(all_sight, "machine tiles block sight")
	var m_thr := i11.get_tile(Vector2i(0, 0))
	var m_arm := i11.get_tile(Vector2i(4, 0))
	t.ok(m_thr >= ShipInterior.MACHINE_ID_BASE and m_thr <= ShipInterior.MACHINE_ID_BASE + 3, "thruster uses a machine tile id")
	t.ok(m_arm >= ShipInterior.MACHINE_ID_BASE and m_arm <= ShipInterior.MACHINE_ID_BASE + 3, "armor uses a machine tile id")
	t.ne(m_thr, m_arm, "machine variant picked by part category")
	t.eq(i11.tile_key(m_thr), "machine_%d" % (m_thr - ShipInterior.MACHINE_ID_BASE), "machine tile key")
	t.eq(i11.part_at_local(Vector2(4, 4)), thr_uid, "solid part_at_local owner")
	_free_v(v11)

	# Negative origin: dense grid over the design bounding box.
	var d12 := ShipDesign.new()
	d12.add_part("hull", Vector2i(-2, -1), 0)
	d12.add_part("cockpit", Vector2i(-1, -1), 0)
	var v12 := _make_v(d12)
	var i12 := v12.get_interior()
	t.eq(i12.origin, Vector2i(-8, -4), "negative origin in tile space")
	t.eq(i12.size, Vector2i(8, 4), "size for negative-origin design")
	t.eq(i12.doors.size(), 1, "negative-origin door")
	t.eq(i12.doors[0].pos, Vector2(-32.0, -16.0), "door pos computed in local px with negative coords")
	t.eq(i12.get_tile(Vector2i(-8, -4)), wall, "wall at negative tile coords")
	t.eq(i12.get_tile(Vector2i(-6, -3)), floor_metal, "floor at negative tile coords")
	t.eq(i12.room_at(Vector2(-48, -12)), _find_room_by_type(i12, "corridor"), "room_at with negative local px")
	_free_v(v12)

func _valid_props(inter: ShipInterior) -> bool:
	for p_v: Variant in inter.props:
		var p: Dictionary = p_v
		var tile: Vector2i = p["tile"]
		if inter.door_at_tile(tile) != null:
			return false
		if inter.get_tile(tile) == 0:
			return false
	return true

func _room_tiles_connected(inter: ShipInterior, room_id: int) -> bool:
	var room: Dictionary = inter.rooms.get(room_id, {})
	if room.is_empty():
		return false
	var tiles: Array = room["tiles"]
	var free_tiles: Array[Vector2i] = []
	for t_v: Variant in tiles:
		var t: Vector2i = t_v
		if not inter.is_solid(t):
			free_tiles.append(t)
	if free_tiles.size() <= 1:
		return true
	var visited: Dictionary = {}
	var stack: Array[Vector2i] = [free_tiles[0]]
	visited[free_tiles[0]] = true
	while not stack.is_empty():
		var cur: Vector2i = stack.pop_back()
		for dv: Vector2i in ShipInterior.DIRS:
			var nb := cur + dv
			if visited.has(nb):
				continue
			if inter.room_at(_tile_centre(nb)) != room_id or inter.is_solid(nb):
				continue
			visited[nb] = true
			stack.append(nb)
	return visited.size() == free_tiles.size()

func _props_of_kind(inter: ShipInterior, kind: String) -> Array:
	var out: Array = []
	for p_v: Variant in inter.props:
		if str((p_v as Dictionary)["kind"]) == kind:
			out.append(p_v)
	return out

# --- 2. rooms and props ----------------------------------------------------------------------

func _test_rooms_and_props(t: TestCtx) -> void:
	# Starter ship: rooms, props, cockpit helm against front wall.
	var starter := ExampleDesigns.starter_ship()
	var vs := _make_v(starter)
	var ist := vs.get_interior()
	t.ok(ist.rooms.size() >= 5, "starter ship has several rooms (%d)" % ist.rooms.size())
	var rid_cock := _find_room_by_type(ist, "cockpit")
	t.ok(rid_cock >= 0, "starter ship has a cockpit room")
	var helms := _props_of_kind(ist, "prop_helm")
	t.eq(helms.size(), 1, "cockpit has exactly one helm")
	if helms.size() == 1:
		var helm: Dictionary = helms[0]
		var htile: Vector2i = helm["tile"]
		t.eq(str(helm["kind"]), "prop_helm", "helm prop kind")
		t.eq(int(helm["room"]), rid_cock, "helm belongs to cockpit room")
		# Cockpit at cell (3,1) faces +X: front wall ring x=15, helm tile against it is x=14.
		t.eq(htile.x, 14, "helm tile sits against the front wall")
		t.ok(htile.y == 5 or htile.y == 6, "helm tile is on the front wall middle rows")
		t.ok(ist.is_solid(htile), "prop tile is solid")
		t.eq(ist.prop_near(_tile_centre(htile), 2.0), helm, "prop_near finds the helm")
		t.ok(ist.prop_near(Vector2(-500, -500), 10.0).is_empty(), "prop_near far away is empty")
	var cock_uid: int = starter.part_at(Vector2i(3, 1))
	if helms.size() == 1:
		t.eq(int((helms[0] as Dictionary)["part_uid"]), cock_uid, "helm remembers cockpit part uid")
	# Rotated cockpit: helm moves to the front side for each rotation.
	for rot_i in 4:
		var dr := ShipDesign.new()
		dr.add_part("cockpit", Vector2i(0, 0), rot_i)
		var vr := _make_v(dr)
		var ir := vr.get_interior()
		var hs := _props_of_kind(ir, "prop_helm")
		t.eq(hs.size(), 1, "rot %d cockpit has a helm" % rot_i)
		if hs.size() == 1:
			var ht: Vector2i = (hs[0] as Dictionary)["tile"]
			match rot_i:
				0:
					t.eq(ht, Vector2i(2, 1), "rot 0 helm against +X wall")
				1:
					t.eq(ht, Vector2i(1, 2), "rot 1 helm against +Y wall")
				2:
					t.eq(ht, Vector2i(1, 1), "rot 2 helm against -X wall")
				3:
					t.eq(ht, Vector2i(1, 1), "rot 3 helm against -Y wall")
		_free_v(vr)
	_free_v(vs)

	# Station: every service room has 1..3 terminals remembering its service id; core/crates/bunks etc.
	var st := ExampleDesigns.station()
	var vst := _make_v(st)
	var istt := vst.get_interior()
	t.ok(_valid_props(istt), "station props never sit on door tiles or space")
	var terminals := _props_of_kind(istt, "prop_terminal")
	t.gt(float(terminals.size()), 0.0, "station has service terminals")
	var service_room_type: Dictionary = {"market": "market", "missions": "missions", "shipyard": "shipyard", "hangar": "hangar", "crew": "crew_office", "bar": "bar"}
	for svc: String in ["market", "missions", "shipyard", "hangar", "crew", "bar"]:
		var count := 0
		for p_v: Variant in terminals:
			var pd: Dictionary = p_v
			if str(pd["service"]) == svc:
				count += 1
				var rid := int(pd["room"])
				t.ok(istt.rooms.has(rid), "terminal room exists for service %s" % svc)
				if istt.rooms.has(rid):
					t.eq(str((istt.rooms[rid] as Dictionary)["type"]), str(service_room_type[svc]), "terminal for %s sits in the right room type" % svc)
				t.ok(istt.is_solid(pd["tile"] as Vector2i), "terminal tile is solid")
		t.ok(count >= 1 and count <= 3, "service %s has 1..3 terminals (got %d)" % [svc, count])
	t.eq(_props_of_kind(istt, "prop_core").size(), 1, "reactor room has a core prop")
	var cores := _props_of_kind(istt, "prop_core")
	if cores.size() == 1:
		t.eq(int((cores[0] as Dictionary)["room"]), _find_room_by_type(istt, "reactor"), "core prop in reactor room")
	var crates := _props_of_kind(istt, "prop_crate")
	t.gt(float(crates.size()), 0.0, "cargo room has crate props")
	for cr_v: Variant in crates:
		var cr: Dictionary = cr_v
		t.eq(str((istt.rooms[int(cr["room"])] as Dictionary)["type"]), "cargo", "crates belong to cargo room")
	t.ok(_all_doors_accessible(istt), "station: every door remains reachable past props (crates never block doors)")
	t.eq(_props_of_kind(istt, "prop_medbed").size(), 1, "medbay has a medbed")
	t.eq(_props_of_kind(istt, "prop_counter").size(), 1, "bar has a counter")
	t.eq(_props_of_kind(istt, "prop_bench").size(), 0, "station has no lab bench")
	_free_v(vst)

	# Mothership: lab bench, bunks in quarters, crates, core, hangar terminals.
	var ms := ExampleDesigns.mothership()
	var vms := _make_v(ms)
	var ims := vms.get_interior()
	t.ok(_valid_props(ims), "mothership props valid")
	t.ok(_props_of_kind(ims, "prop_bench").size() >= 1, "lab has a bench")
	var bunks := _props_of_kind(ims, "prop_bunk")
	t.gt(float(bunks.size()), 0.0, "quarters have bunks")
	for bk_v: Variant in bunks:
		t.eq(str((ims.rooms[int((bk_v as Dictionary)["room"])] as Dictionary)["type"]), "quarters", "bunk in quarters room")
	t.gt(float(_props_of_kind(ims, "prop_core").size()), 0.0, "mothership reactors have core props")
	t.gt(float(_props_of_kind(ims, "prop_crate").size()), 0.0, "mothership cargo has crates")
	_free_v(vms)

	# Interior turret: solid turret_internal part adjacent to a hull room places a prop_turret in that room.
	var dt := ShipDesign.new()
	var tur_uid := dt.add_part("turret_internal", Vector2i(0, 0), 0)
	dt.add_part("hull", Vector2i(1, 0), 0)
	var vt := _make_v(dt)
	var it := vt.get_interior()
	var turs := _props_of_kind(it, "prop_turret")
	t.eq(turs.size(), 1, "interior turret places one turret prop in the adjacent room")
	if turs.size() == 1:
		var tp: Dictionary = turs[0]
		t.eq(int(tp["part_uid"]), tur_uid, "turret prop remembers turret part uid")
		t.eq(int(tp["room"]), _find_room_by_type(it, "corridor"), "turret prop in adjacent corridor room")
		t.eq(int(it.part_room[tur_uid]), -1, "turret part itself stays solid (part_room -1)")
		t.ok(it.is_solid(tp["tile"] as Vector2i), "turret prop tile is solid")
	_free_v(vt)

	# Determinism: rebuilding the same design yields identical props/doors/rooms.
	var vdet := _make_v(ExampleDesigns.hauler())
	var idet := vdet.get_interior()
	var sig1 := _interior_signature(idet)
	idet.rebuild()
	var sig2 := _interior_signature(idet)
	t.eq(sig1, sig2, "rebuild is deterministic (props, doors, rooms identical)")
	_free_v(vdet)

	# Props never disconnect a room in any example design.
	for key: String in ExampleDesigns.all():
		var dm: ShipDesign = ExampleDesigns.all()[key]
		var vm := _make_v(dm)
		var im := vm.get_interior()
		t.ok(_valid_props(im), "%s props avoid doors and space" % key)
		var all_connected := true
		for rid_v: Variant in im.rooms:
			if not _room_tiles_connected(im, int(rid_v)):
				all_connected = false
		t.ok(all_connected, "%s: props never disconnect a room" % key)
		t.ok(_all_doors_accessible(im), "%s: props never block a door" % key)
		_free_v(vm)

## Every door of every room still has at least one free room floor tile in front of it.
func _all_doors_accessible(inter: ShipInterior) -> bool:
	for dr: Door in inter.doors:
		for room_v: int in [dr.room_a, dr.room_b]:
			if room_v < 0:
				continue
			var ok := false
			for ot: Vector2i in dr.tiles:
				for dv: Vector2i in ShipInterior.DIRS:
					var nb := ot + dv
					if inter.tile_room_id(nb) != room_v:
						continue
					if inter.get_tile(nb) == 0 or inter.is_solid(nb):
						continue
					ok = true
			if not ok:
				return false
	return true

func _interior_signature(inter: ShipInterior) -> String:
	var parts: Array[String] = []
	for p_v: Variant in inter.props:
		var p: Dictionary = p_v
		var t: Vector2i = p["tile"]
		parts.append("%s@%d,%d:%d:%s" % [str(p["kind"]), t.x, t.y, int(p["part_uid"]), str(p["service"])])
	for dr: Door in inter.doors:
		parts.append("%s@%.1f,%.1f:%d" % [dr.kind, dr.pos.x, dr.pos.y, dr.tiles.size()])
	for rid_v: Variant in inter.rooms:
		var r: Dictionary = inter.rooms[rid_v]
		parts.append("r%d:%s:%d:%d" % [int(rid_v), str(r["type"]), (r["parts"] as Array).size(), (r["tiles"] as Array).size()])
	return "|".join(parts)

# --- 3. doors --------------------------------------------------------------------------------

func _two_room_interior() -> Array:
	var d := ShipDesign.new()
	d.add_part("hull", Vector2i(0, 0), 0)
	d.add_part("cockpit", Vector2i(1, 0), 0)
	var v := _make_v(d)
	return [v, v.get_interior()]

func _test_doors(t: TestCtx) -> void:
	var pair := _two_room_interior()
	var v: Vessel = pair[0]
	var inter: ShipInterior = pair[1]
	var door: Door = inter.doors[0]
	var r_corr := _find_room_by_type(inter, "corridor")
	var r_cock := _find_room_by_type(inter, "cockpit")

	# Auto-open when an occupant is within 16 px, quiet noise, auto-close 0.8 s after leaving.
	_noises.clear()
	var occ := Occ.new(door.pos + Vector2(-10, 0))
	inter.occupants.append(occ)
	inter.update(0.016)
	t.eq(door.open, true, "auto door opens for an occupant within 16 px")
	t.ok(not inter.is_solid(door.tiles[0]), "open door is not solid")
	t.ok(not inter.blocks_sight(door.tiles[0]), "open door does not block sight")
	t.gt(float(_noises.size()), 0.0, "opening emits a noise")
	if not _noises.is_empty():
		t.eq(str((_noises[0] as Dictionary)["kind"]), "door", "door noise kind")
		t.approx(float((_noises[0] as Dictionary)["radius"]), 40.0, 0.001, "door noise radius 40")
		t.eq((_noises[0] as Dictionary)["vessel"], v, "door noise carries vessel")
		t.ok(is_equal_approx((_noises[0] as Dictionary)["pos"].x, door.pos.x), "door noise carries door pos")
	occ.interior_pos = Vector2(-500, 50)
	_noises.clear()
	for i in 7:
		inter.update(0.1)
	t.eq(door.open, true, "door stays open 0.7 s after occupant leaves")
	inter.update(0.11)
	t.eq(door.open, false, "door closes 0.8 s after last occupant leaves")
	t.ok(inter.is_solid(door.tiles[0]), "closed door is solid")
	t.gt(float(_noises.size()), 0.0, "closing emits a noise")
	if not _noises.is_empty():
		t.eq(str((_noises[0] as Dictionary)["kind"]), "door", "closing noise kind door")
		t.approx(float((_noises[0] as Dictionary)["radius"]), 40.0, 0.0001, "closing noise radius 40")
	inter.occupants.clear()

	# Locked doors do not auto-open.
	inter.set_door_locked(door, true)
	inter.occupants.append(occ)
	occ.interior_pos = door.pos + Vector2(4, 0)
	inter.update(0.2)
	t.eq(door.open, false, "locked door does not auto-open")
	t.ok(inter.is_solid(door.tiles[1]), "locked door is solid")
	inter.set_door_open(door, true)
	t.eq(door.open, false, "set_door_open refuses a locked door")
	inter.set_door_locked(door, false)
	inter.update(0.016)
	t.eq(door.open, true, "unlocked door opens again for nearby occupant")
	# Locking an open door closes it immediately.
	inter.set_door_locked(door, true)
	t.eq(door.open, false, "locking closes an open door")
	inter.set_door_locked(door, false)
	inter.occupants.clear()
	inter.update(0.9)
	t.eq(door.open, false, "empty ship closes doors")

	# Hatches open only when hatches_enabled.
	var dh := ShipDesign.new()
	dh.add_part("airlock", Vector2i(0, 0), 0)
	var vh := _make_v(dh)
	var ih := vh.get_interior()
	var hatch: Door = ih.doors[0]
	var occ_h := Occ.new(hatch.pos + Vector2(-6, 0))
	ih.occupants.append(occ_h)
	ih.hatches_enabled = false
	ih.update(0.1)
	t.eq(hatch.open, false, "hatch refuses to open while hatches_enabled is false")
	ih.set_door_open(hatch, true)
	t.eq(hatch.open, false, "set_door_open refuses hatch when hatches disabled")
	ih.hatches_enabled = true
	ih.update(0.016)
	t.eq(hatch.open, true, "hatch opens for nearby occupant when hatches_enabled")
	t.ok(not ih.is_solid(hatch.tiles[0]), "open hatch is not solid")
	ih.hatches_enabled = false
	ih.update(0.016)
	t.eq(hatch.open, false, "hatch closes when hatches become disabled")
	ih.hatches_enabled = true
	ih.update(0.016)
	t.eq(hatch.open, true, "hatch reopens when enabled again")
	occ_h.interior_pos = Vector2(500, 500)
	for i in 9:
		ih.update(0.1)
	t.eq(hatch.open, false, "hatch auto-closes 0.8 s after occupant leaves")
	ih.occupants.clear()
	_free_v(vh)

	# Built-in dock doors open only while docked (set_door_open enforces it).
	var dd := ShipDesign.new()
	dd.add_part("docking_clamp", Vector2i(0, 0), 0)
	var vd := _make_v(dd)
	var idd := vd.get_interior()
	var dock_door: Door = idd.doors[0]
	t.eq(dock_door.kind, "dock", "clamp door is dock")
	idd.set_door_open(dock_door, true)
	t.eq(dock_door.open, false, "dock door refuses to open while not docked")
	var other := _make_v(ExampleDesigns.starter_ship())
	vd.docked_to = other
	idd.set_door_open(dock_door, true)
	t.eq(dock_door.open, true, "dock door opens while docked")
	vd.docked_to = null
	idd.update(0.016)
	t.eq(dock_door.open, false, "dock door closes after undocking")
	_free_v(other)
	_free_v(vd)

	# damage_door: hp, break stays open, emits loud "noise" with kind door_break.
	_noises.clear()
	t.eq(inter.damage_door(door, 40.0), false, "partial door damage does not break")
	t.approx(door.hp, 60.0, 0.001, "door hp reduced")
	t.eq(door.broken, false, "door not broken yet")
	t.eq(inter.damage_door(door, 500.0), true, "damage_door returns true when it breaks")
	t.eq(door.broken, true, "door broken flag")
	t.eq(door.open, true, "broken door stays open")
	t.eq(door.locked, false, "broken door is unlocked")
	t.ok(not inter.is_solid(door.tiles[0]), "broken door is not solid")
	t.eq(inter.damage_door(door, 500.0), false, "already broken door does not break again")
	var break_noise: Dictionary = {}
	for n_v: Variant in _noises:
		if str((n_v as Dictionary)["kind"]) == "door_break":
			break_noise = n_v
	t.ok(not break_noise.is_empty(), "door break emits noise kind door_break")
	if not break_noise.is_empty():
		t.approx(float(break_noise["radius"]), 220.0, 0.001, "door break noise radius 220")
		t.eq(break_noise["vessel"], v, "door break noise vessel")
		t.eq(break_noise["source"], null, "door break noise source null")
		t.approx((break_noise["pos"] as Vector2).distance_to(door.pos), 0.0, 0.001, "door break noise pos")
	inter.occupants.append(occ)
	occ.interior_pos = door.pos + Vector2(-8, 0)
	inter.update(0.016)
	occ.interior_pos = Vector2(-400, 0)
	inter.update(2.0)
	t.eq(door.open, true, "broken door never auto-closes")
	inter.occupants.clear()

	# door_near / door_at_tile.
	t.eq(inter.door_at_tile(Vector2i(0, 0)), null, "door_at_tile null on a wall")
	t.eq(inter.door_near(door.pos + Vector2(5, 0), 8.0), door, "door_near finds nearby door")
	t.eq(inter.door_near(Vector2(-300, 0), 8.0), null, "door_near null far away")
	t.eq(door.room_a, r_corr, "corridor room id kept")
	t.eq(door.room_b, r_cock, "cockpit room id kept")
	_free_v(v)

func _test_dock_doors(t: TestCtx) -> void:
	var d := ShipDesign.new()
	d.add_part("hull", Vector2i(0, 0), 0)
	var v := _make_v(d)
	var inter := v.get_interior()
	var wall := DB.tile_id("wall_metal")
	var dock_tile := DB.tile_id("dock_tube")
	var corridor := _find_room_by_type(inter, "corridor")
	t.eq(inter.get_tile(Vector2i(3, 1)), wall, "exterior wall before cutting dock door")
	# Invalid requests.
	t.eq(inter.open_dock_door(Vector2i(5, 5), 0), null, "cannot cut dock door on empty cell")
	t.eq(inter.open_dock_door(Vector2i(0, 0), 7), null, "cannot cut dock door on invalid side")
	# Cut a dock door on the +X exterior side of hull cell (0,0).
	var dr := inter.open_dock_door(Vector2i(0, 0), 0)
	t.ok(dr != null, "open_dock_door creates a door")
	if dr != null:
		t.eq(dr.kind, "dock", "dynamic dock door kind")
		t.eq(dr.dynamic, true, "dynamic dock door flagged")
		t.eq(dr.open, true, "dynamic dock door starts open")
		t.eq(dr.tiles.size(), 2, "dynamic dock door is 2 tiles")
		t.ok(dr.tiles.has(Vector2i(3, 1)) and dr.tiles.has(Vector2i(3, 2)), "dynamic dock door on cell side middle tiles")
		t.eq(dr.room_a, corridor, "dynamic dock door knows inside room")
		t.eq(dr.room_b, -1, "dynamic dock door leads outside")
		t.eq(dr.horizontal, false, "right-side dynamic dock door is vertical")
		t.eq(inter.get_tile(Vector2i(3, 1)), dock_tile, "cut dock door uses dock_tube tile")
		t.eq(inter.door_at_tile(Vector2i(3, 1)), dr, "door_at_tile finds dynamic dock door")
		t.ok(inter.doors.has(dr), "dynamic dock door registered in doors")
		t.ok(not inter.is_solid(Vector2i(3, 1)), "open dock door is not solid")
		var again := inter.open_dock_door(Vector2i(0, 0), 0)
		t.eq(again, dr, "open_dock_door on the same edge reuses the door")
		t.eq(inter.doors.size(), 1, "no duplicate door created")
	# Dock doors survive a rebuild (part destruction / design change).
	inter.rebuild()
	var dr2: Door = null
	for drx: Door in inter.doors:
		if drx.kind == "dock":
			dr2 = drx
	t.ok(dr2 != null, "dynamic dock door is restored after rebuild")
	if dr2 != null:
		t.eq(dr2.open, true, "restored dynamic dock door stays open")
		t.eq(inter.get_tile(Vector2i(3, 1)), dock_tile, "restored dynamic dock door tiles")
	# close_dock_doors removes it and restores the exterior wall.
	inter.close_dock_doors()
	t.eq(inter.doors.size(), 0, "close_dock_doors removes the cut door")
	t.eq(inter.door_at_tile(Vector2i(3, 1)), null, "no door tile after close_dock_doors")
	t.eq(inter.get_tile(Vector2i(3, 1)), wall, "wall restored after close_dock_doors")
	t.eq(inter.get_tile(Vector2i(3, 2)), wall, "both wall tiles restored")
	t.ok(inter.is_solid(Vector2i(3, 1)), "restored wall is solid")
	t.eq(inter.open_dock_door(Vector2i(0, 0), 2), inter.doors[0] if inter.doors.size() > 0 else null, "cut dock door on -X side")
	t.eq(inter.doors.size(), 1, "one -X dock door")
	if inter.doors.size() == 1:
		t.ok(inter.doors[0].horizontal == false, "-X dock door is vertical")
		t.ok(inter.doors[0].tiles.has(Vector2i(0, 1)) and inter.doors[0].tiles.has(Vector2i(0, 2)), "-X dock door tiles")
		t.eq(inter.get_tile(Vector2i(0, 1)), dock_tile, "-X dock tile id")
	# Bottom side makes a horizontal dock door.
	var dr_b := inter.open_dock_door(Vector2i(0, 0), 1)
	t.ok(dr_b != null, "bottom dock door created")
	if dr_b != null:
		t.eq(dr_b.horizontal, true, "bottom dock door runs along X")
		t.ok(dr_b.tiles.has(Vector2i(1, 3)) and dr_b.tiles.has(Vector2i(2, 3)), "bottom dock door tiles")
	inter.close_dock_doors()
	_free_v(v)

	# A cell side facing another part cell is not exterior: refuse to cut.
	var d2 := ShipDesign.new()
	d2.add_part("hull", Vector2i(0, 0), 0)
	d2.add_part("hull", Vector2i(1, 0), 0)
	var v2 := _make_v(d2)
	var i2 := v2.get_interior()
	t.eq(i2.open_dock_door(Vector2i(0, 0), 0), null, "cannot cut dock door into an occupied neighbour cell")
	t.eq(i2.open_dock_door(Vector2i(0, 0), 2), i2.doors[0], "can cut dock door on an exterior side of the same cell")
	_free_v(v2)

	# open_dock_door on an existing built-in dock/hatch edge reuses that door.
	var d3 := ShipDesign.new()
	d3.add_part("docking_clamp", Vector2i(0, 0), 0)
	var v3 := _make_v(d3)
	var i3 := v3.get_interior()
	var builtin: Door = i3.doors[0]
	var reused := i3.open_dock_door(Vector2i(0, 0), 0)
	t.eq(reused, builtin, "open_dock_door reuses a built-in dock door on the same edge")
	t.eq(builtin.open, true, "reused built-in dock door opens")
	t.eq(i3.doors.size(), 1, "no extra door created for built-in edge")
	i3.close_dock_doors()
	t.eq(builtin.open, false, "close_dock_doors closes reused built-in door")
	t.eq(i3.doors.size(), 1, "built-in door remains after close_dock_doors")
	_free_v(v3)

# --- 4. atmosphere: breaches ------------------------------------------------------------------

func _test_breach_and_seal(t: TestCtx) -> void:
	var d := ShipDesign.new()
	d.add_part("hull", Vector2i(0, 0), 0)
	d.add_part("cockpit", Vector2i(1, 0), 0)
	d.add_part("cargo_s", Vector2i(2, 0), 0)
	var v := _make_v(d)
	var inter := v.get_interior()
	var r_corr := _find_room_by_type(inter, "corridor")
	var r_cock := _find_room_by_type(inter, "cockpit")
	var r_cargo := _find_room_by_type(inter, "cargo")
	var door_a: Door = null
	var door_b: Door = null
	for dr: Door in inter.doors:
		if dr.room_a == r_corr or dr.room_b == r_corr:
			door_a = dr
		if dr.room_a == r_cock or dr.room_b == r_cock:
			door_b = dr
	t.ok(door_a != null and door_b != null, "two doors found around cockpit")
	# Open the cockpit door first.
	inter.occupants.append(Occ.new(door_a.pos + Vector2(-6, 0)))
	inter.update(0.016)
	t.eq(door_a.open, true, "door_a auto-opened before breach")
	inter.occupants.clear()

	# Breach the cockpit: doors slam and lock, pressure drains at 0.25/s down to 0.
	inter.breach_room(r_cock, Vector2(48, 16))
	var room: Dictionary = inter.rooms[r_cock]
	t.eq(room["breached"], true, "room flagged breached")
	t.approx((room["breach_pos"] as Vector2).x, 48.0, 0.001, "breach_pos stores local position")
	t.eq(room["pressure"], 1.0, "pressure does not drop until update")
	t.eq(door_a.open, false, "breach slams adjacent door shut")
	t.eq(door_a.locked, true, "breach locks adjacent door")
	t.eq(door_b.locked, true, "breach locks the other adjacent door")
	t.ok(inter.is_solid(door_a.tiles[0]), "slammed door is solid")
	# Doors not adjacent to the breached room stay unlocked.
	var other_room: Dictionary = inter.rooms[r_corr]
	t.eq(other_room["breached"], false, "other rooms stay pressurised")
	inter.update(1.0)
	t.approx(float(room["pressure"]), 0.75, 0.001, "pressure drains 0.25/s (1 s)")
	inter.update(1.0)
	t.approx(float(room["pressure"]), 0.5, 0.001, "pressure drains 0.25/s (2 s)")
	inter.update(3.0)
	t.approx(float(room["pressure"]), 0.0, 0.0001, "pressure drains to 0 and stops")
	t.approx(inter.pressure_at(Vector2(48, 16)), 0.0, 0.0001, "pressure_at breached room is 0")
	t.gt(inter.pressure_at(Vector2(16, 16)), 0.9, "pressure_at intact room still high")

	# Locked-by-breach door does not auto-open for an occupant.
	inter.occupants.append(Occ.new(door_a.pos + Vector2(4, 0)))
	inter.update(0.2)
	t.eq(door_a.open, false, "breach-locked door refuses to auto-open")
	inter.occupants.clear()

	# Seal: unlocks doors and restores pressure over 3 s.
	inter.set_door_locked(door_b, false)
	t.eq(door_b.locked, false, "manual unlock works")
	inter.seal_breach(r_cock)
	t.eq(room["breached"], false, "seal clears breached flag")
	t.eq(door_a.locked, false, "seal unlocks adjacent doors")
	t.eq(door_b.locked, false, "all adjacent doors unlocked after seal")
	inter.update(1.5)
	t.approx(float(room["pressure"]), 0.5, 0.05, "seal restores pressure over 3 s (half way ~0.5)")
	inter.update(1.6)
	t.approx(float(room["pressure"]), 1.0, 0.001, "pressure fully restored after 3 s")
	inter.update(1.0)
	t.approx(float(room["pressure"]), 1.0, 0.001, "pressure stays at 1.0")

	# Broken doors stay open when their room breaches.
	var door_c: Door = null
	for dr2: Door in inter.doors:
		if (dr2.room_a == r_cock and dr2.room_b == r_cargo) or (dr2.room_b == r_cock and dr2.room_a == r_cargo):
			door_c = dr2
	t.ok(door_c != null, "door between cockpit and cargo exists")
	if door_c != null:
		inter.damage_door(door_c, 999.0)
		t.eq(door_c.broken, true, "door_c broken")
		inter.breach_room(r_cock, Vector2(48, 16))
		t.eq(door_c.open, true, "broken door stays open when room breaches")
		t.eq(door_c.locked, false, "broken door is not locked by breach")
		inter.seal_breach(r_cock)
		inter.update(3.5)
	_free_v(v)

# --- 5. outside damage -> breach, part destruction -> hole + occupant_lost -------------------

func _test_outside_damage(t: TestCtx) -> void:
	# Find a part uid whose deterministic roll breaches (< 25 %), and one that does not.
	var pass_uid := -1
	var fail_uid := -1
	for u in range(1, 40):
		var roll := ShipInterior.breach_roll(u)
		if roll < 0.25 and pass_uid < 0:
			pass_uid = u
		if roll >= 0.25 and fail_uid < 0:
			fail_uid = u
	t.ok(pass_uid > 0, "found a part uid with breach roll < 0.25 (uid %d)" % pass_uid)
	t.ok(fail_uid > 0, "found a part uid with breach roll >= 0.25 (uid %d)" % fail_uid)
	var d := ShipDesign.new()
	# Place medbay parts at non-touching cells so each is its own room, in uid order 1..N.
	var count := 24
	for i in count:
		d.add_part("medbay", Vector2i(i * 2, 0), 0)
	var v := _make_v(d)
	var inter := v.get_interior()
	t.ok(pass_uid <= count and fail_uid <= count, "test uids fit the design")
	var hp_max := v.part_hp_max(pass_uid)
	var hit_world := v.part_world_pos(pass_uid)
	var res := v.damage_part(pass_uid, hp_max * 0.55, "kinetic", hit_world)
	t.eq(res["destroyed"], false, "target part survives the hit")
	var room_id := int(inter.part_room[pass_uid])
	t.ok(inter.rooms.has(room_id), "target part has a room")
	if inter.rooms.has(room_id):
		var room: Dictionary = inter.rooms[room_id]
		t.eq(room["breached"], true, "outside hit below 50%% hp breaches the room (uid %d)" % pass_uid)
		var want_local := v.global_transform.affine_inverse() * hit_world
		t.approx((room["breach_pos"] as Vector2).distance_to(want_local), 0.0, 0.01, "breach at hit position in local px")
		# Decided once per part: seal, hit again below 50 %: no second breach.
		inter.seal_breach(room_id)
		inter.update(3.5)
		t.eq(room["breached"], false, "room sealed")
		v.repair_part(pass_uid, hp_max)
		v.damage_part(pass_uid, hp_max * 0.55, "kinetic", hit_world)
		t.eq(room["breached"], false, "breach chance decided once per part")
	# A uid with roll >= 0.25 never breaches from outside damage.
	var rid_fail := int(inter.part_room[fail_uid])
	var fail_hit := v.part_world_pos(fail_uid)
	v.damage_part(fail_uid, v.part_hp_max(fail_uid) * 0.55, "kinetic", fail_hit)
	t.eq((inter.rooms[rid_fail] as Dictionary)["breached"], false, "part with failing roll does not breach its room")
	# A hit above 50 % hp left does not breach.
	var high_uid := -1
	for u2 in range(1, count + 1):
		if u2 != pass_uid and u2 != fail_uid and ShipInterior.breach_roll(u2) < 0.25:
			high_uid = u2
			break
	if high_uid > 0:
		var hmax := v.part_hp_max(high_uid)
		v.damage_part(high_uid, hmax * 0.2, "kinetic", v.part_world_pos(high_uid))
		t.eq((inter.rooms[int(inter.part_room[high_uid])] as Dictionary)["breached"], false, "hit above 50%% hp does not breach yet")
	_free_v(v)

	# Outside hit before the interior was ever built: Vessel lazily builds it on a breaching hit.
	var world := Node2D.new()
	world.name = "InteriorPreBuildWorld"
	t.tree.root.add_child(world)
	var dpre := ShipDesign.new()
	for i2 in count:
		dpre.add_part("medbay", Vector2i(i2 * 2, 0), 0)
	var vp := Vessel.new()
	world.add_child(vp)
	vp.setup(dpre, {"pos": Vector2(777, -333), "team": C.TEAM_PLAYER})
	vp.damage_part(pass_uid, vp.part_hp_max(pass_uid) * 0.55, "kinetic", vp.part_world_pos(pass_uid))
	var ip := vp.get_interior()
	var pre_rid := int(ip.part_room.get(pass_uid, -1))
	t.ok(pre_rid >= 0, "lazily built interior maps the damaged part to a room")
	if pre_rid >= 0:
		t.eq((ip.rooms[pre_rid] as Dictionary)["breached"], true, "hit before first get_interior still breaches the room")
	world.queue_free()
	await t.step(2)

	# Part destruction: tiles become space, occupant standing there reported via occupant_lost.
	var d2 := ShipDesign.new()
	var hull_uid := d2.add_part("hull", Vector2i(0, 0), 0)
	var med_uid := d2.add_part("medbay", Vector2i(1, 0), 0)
	var v2 := _make_v(d2)
	v2.interior_visible = true
	var i2 := v2.get_interior()
	var r_corr := int(i2.part_room[hull_uid])
	var r_med := int(i2.part_room[med_uid])
	t.ok(r_corr >= 0 and r_med >= 0 and r_corr != r_med, "corridor and medbay are distinct rooms")
	var occupant := Occ.new(Vector2(48, 16))   # medbay cell centre
	i2.occupants.append(occupant)
	var lost: Array = []
	var lost_cb := func(ev: Dictionary) -> void: lost.append(ev)
	Ev.on("occupant_lost", lost_cb)
	v2.destroy_part(med_uid, "test")
	t.eq(lost.size(), 1, "occupant_lost emitted once for occupant on destroyed part")
	if lost.size() == 1:
		var evd: Dictionary = lost[0]
		t.eq(evd["vessel"], v2, "occupant_lost carries vessel")
		t.eq(evd["occupant"], occupant, "occupant_lost carries occupant")
		t.ok(evd["pos"] is Vector2, "occupant_lost carries local pos")
		t.approx((evd["pos"] as Vector2).distance_to(Vector2(48, 16)), 0.0, 0.01, "occupant_lost pos is occupant local pos")
	Ev.off("occupant_lost", lost_cb)
	# Tiles of the destroyed part are now space (tile 0), not walkable, no part owner.
	var all_space := true
	for ty in range(4, 8):
		for tx in range(4, 8):
			if i2.get_tile(Vector2i(tx, ty)) != 0:
				all_space = false
			if i2.is_walkable(Vector2i(tx, ty)):
				all_space = false
			if i2.part_at_local(Vector2(tx * 8 + 4, ty * 8 + 4)) != 0:
				all_space = false
	t.ok(all_space, "destroyed part tiles are open space after rebuild")
	t.eq(i2.room_at(Vector2(48, 16)), -1, "room_at destroyed cell is -1")
	# Surviving corridor room remains, now with a wall where the door used to be.
	t.ok(i2.rooms.has(r_corr), "surviving corridor room still exists")
	t.eq(i2.get_tile(Vector2i(3, 1)), DB.tile_id("wall_metal"), "door edge becomes exterior wall after neighbour destroyed")
	t.ok(i2.is_solid(Vector2i(3, 1)), "new exterior wall is solid")
	var doors_left := 0
	for dr: Door in i2.doors:
		doors_left += 1
	t.eq(doors_left, 0, "door to destroyed part is gone")
	# Occupant elsewhere (on the surviving part) is not reported.
	var d3 := ShipDesign.new()
	d3.add_part("hull", Vector2i(0, 0), 0)
	var med3_uid := d3.add_part("medbay", Vector2i(1, 0), 0)
	var v3 := _make_v(d3)
	var i3 := v3.get_interior()
	var occ_ok := Occ.new(Vector2(16, 16))
	i3.occupants.append(occ_ok)
	var lost2: Array = []
	var lost_cb2 := func(ev2: Dictionary) -> void: lost2.append(ev2)
	Ev.on("occupant_lost", lost_cb2)
	v3.destroy_part(med3_uid, "test")
	Ev.off("occupant_lost", lost_cb2)
	t.eq(lost2.size(), 0, "occupant on a surviving part is not reported lost")
	t.ok(i3.rooms.has(0), "surviving hull room still exists")
	t.eq(i3.room_at(Vector2(16, 16)), 0, "occupant still on surviving room floor")
	t.eq(i2.get_tile(Vector2i(4, 4)), 0, "destroyed medbay tile stays space")
	_free_v(v3)
	_free_v(v2)

# --- 6. fire and smoke -----------------------------------------------------------------------

func _test_fire_smoke(t: TestCtx) -> void:
	# 3x3 hull cells = one big corridor room, 10x10 floor tiles (px 8..88).
	var d := ShipDesign.new()
	for cy in 3:
		for cx in 3:
			d.add_part("hull", Vector2i(cx, cy), 0)
	var v := _make_v(d)
	var inter := v.get_interior()
	t.eq(inter.rooms.size(), 1, "3x3 hull is one room")
	var rid := 0
	var room: Dictionary = inter.rooms[rid]
	var fire: Dictionary = room["fire"]
	var t0 := Vector2i(3, 3)
	var p0 := _tile_centre(t0)
	inter.ignite(rid, p0)
	t.ok(fire.has(t0), "ignite starts fire on the floor tile")
	t.approx(float(fire[t0]), 8.0, 0.001, "fire lasts 8 s")
	t.ok(inter.is_walkable(t0), "burning floor tile stays walkable")
	# Fire lowers pressure by 0.02/s per burning tile.
	inter.update(1.0)
	var p_after := float(room["pressure"])
	t.lt(p_after, 1.0, "fire lowers room pressure")
	t.ok(p_after <= 1.0 - 0.02 + 0.0001, "pressure dropped by at least 0.02 for one burning tile second")
	t.ok(fire.has(t0) and float(fire[t0]) < 7.1, "burning tile timer counts down")
	# Fire dies in vacuum: breaching drops pressure under 0.2 and extinguishes fire.
	inter.breach_room(rid, p0)
	for i in 20:
		inter.update(0.2)
	t.lt(float(room["pressure"]), 0.2, "breach drains pressure below 0.2 within 4 s")
	t.eq(fire.size(), 0, "fire dies when pressure < 0.2")
	inter.seal_breach(rid)
	for i in 18:
		inter.update(0.2)
	t.approx(float(room["pressure"]), 1.0, 0.001, "sealed room repressurises")
	# Ignite near a wall snaps to the nearest room floor tile.
	var wall_p := Vector2(2.0, 2.0)
	inter.ignite(rid, wall_p)
	t.gt(float(fire.size()), 0.0, "ignite on wall snaps to nearest floor tile")
	for tv: Variant in fire.keys():
		t.eq(inter.room_at(_tile_centre(tv as Vector2i)), rid, "snapped fire tile is in the room")
	# Single fire burns out on its own in about 8 s.
	inter.update(8.3)
	t.eq(fire.size(), 0, "single fire tile burns out after 8 s")
	t.lt(float(room["pressure"]), 1.0, "burning lowered pressure")

	# Fire spreads to 4-neighbour floor tiles (seeded 3x3 cluster, repeated to make it robust).
	var spread_seen := false
	for attempt in 6:
		# Pick a fresh room each attempt via rebuild? Reuse the room after sealing/repressurising.
		if float(room["pressure"]) < 0.5:
			inter.set_room_lit(rid, true)
			inter.rooms[rid]["pressure"] = 1.0
		var initial: Dictionary = {}
		for off: Vector2i in [Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, -1), Vector2i(0, 1)]:
			var tt := Vector2i(5, 5) + off
			inter.ignite(rid, _tile_centre(tt))
			initial[tt] = true
		inter.ignite(rid, _tile_centre(Vector2i(5, 5)))
		initial[Vector2i(5, 5)] = true
		for step_i in 70:
			inter.update(0.1)
			for ft_v: Variant in fire.keys():
				if not initial.has(ft_v):
					spread_seen = true
					break
			if spread_seen:
				break
		# Clear up for the next attempt.
		fire.clear()
		room["pressure"] = 1.0
		inter.update(0.05)
		if spread_seen:
			break
	t.ok(spread_seen, "fire spreads to a neighbouring floor tile")
	# Spread never exceeds 40 burning tiles per room (manual ignite respects the cap too).
	var room2: Dictionary = inter.rooms[rid]
	var f2: Dictionary = room2["fire"]
	f2.clear()
	var floor_tiles: Array = room2["tiles"]
	var ignited := 0
	for t_v: Variant in floor_tiles:
		inter.ignite(rid, _tile_centre(t_v as Vector2i))
		ignited += 1
	t.ok(f2.size() <= 40, "at most 40 burning tiles per room (got %d)" % f2.size())
	t.eq(f2.size(), mini(ignited, 40), "fire cap fills up to 40 tiles")
	f2.clear()
	room2["pressure"] = 1.0
	inter.update(0.05)

	# Smoke blocks sight beyond 24 px inside the room.
	var a := Vector2(20, 20)
	var b := Vector2(60, 20)
	t.eq(inter.room_at(a), rid, "smoke test point a in room")
	t.eq(inter.room_at(b), rid, "smoke test point b in room")
	t.eq(inter.line_of_sight(a, b), true, "clear sight in open room")
	t.eq(inter.line_of_sight(a, Vector2(20, 60)), true, "clear sight vertically")
	inter.add_smoke(rid, 2.0)
	t.approx(float(room["smoke"]), 2.0, 0.001, "add_smoke sets smoke seconds")
	t.eq(inter.line_of_sight(a, b), false, "smoke blocks sight beyond 24 px in the room")
	t.eq(inter.line_of_sight(a, Vector2(36, 20)), true, "smoke still allows sight within 24 px")
	t.eq(inter.line_of_sight(a, Vector2(46, 20)), false, "smoke blocks sight just beyond 24 px")
	inter.update(1.0)
	t.approx(float(room["smoke"]), 1.0, 0.001, "smoke counts down")
	t.eq(inter.line_of_sight(a, b), false, "smoke still blocks sight at 1 s")
	inter.update(1.1)
	t.approx(float(room["smoke"]), 0.0, 0.001, "smoke expires")
	t.eq(inter.line_of_sight(a, b), true, "sight returns after smoke clears")
	# add_smoke does not shorten an existing cloud.
	inter.add_smoke(rid, 3.0)
	inter.add_smoke(rid, 1.0)
	t.approx(float(room["smoke"]), 3.0, 0.001, "add_smoke keeps the longer duration")
	# Walls always block sight.
	t.eq(inter.line_of_sight(Vector2(20, 20), Vector2(-20, 20)), false, "wall blocks line_of_sight")
	_free_v(v)

# --- 7. raycast and resolve_circle -----------------------------------------------------------

func _test_raycast_resolve(t: TestCtx) -> void:
	# Two rooms without props (brig has no prop rules), separated by one 4-tile door.
	var d := ShipDesign.new()
	d.add_part("hull", Vector2i(0, 0), 0)
	d.add_part("brig", Vector2i(1, 0), 0)
	var v := _make_v(d)
	var inter := v.get_interior()
	var door: Door = inter.doors[0]
	var wall := DB.tile_id("wall_metal")

	# Closed door blocks rays and sight.
	var hit := inter.raycast(Vector2(16, 16), Vector2(48, 16))
	t.eq(hit["hit"], true, "ray hits closed door")
	t.approx((hit["pos"] as Vector2).x, 24.0, 0.01, "ray hit x at door face")
	t.approx((hit["pos"] as Vector2).y, 16.0, 0.01, "ray hit y on line")
	t.ok((hit["normal"] as Vector2).distance_to(Vector2(-1, 0)) < 0.001, "ray normal points back at shooter")
	t.eq(hit["tile"], Vector2i(3, 2), "ray hit tile is the door tile")
	t.eq(hit["door"], door, "ray hit carries the Door object")
	var sight := inter.raycast(Vector2(16, 16), Vector2(48, 16), true)
	t.eq(sight["hit"], true, "sight ray blocked by closed door")
	t.eq(inter.line_of_sight(Vector2(16, 16), Vector2(48, 16)), false, "closed door blocks line_of_sight")
	# Open door lets rays through.
	inter.set_door_open(door, true)
	t.eq(door.open, true, "door opened for ray test")
	var hit2 := inter.raycast(Vector2(16, 16), Vector2(48, 16))
	t.eq(hit2["hit"], false, "ray passes through open door")
	t.approx((hit2["pos"] as Vector2).distance_to(Vector2(48, 16)), 0.0, 0.001, "miss pos is the target point")
	t.eq(hit2["door"], null, "miss has null door")
	t.eq(inter.raycast(Vector2(16, 16), Vector2(48, 16), true)["hit"], false, "sight ray passes through open door")
	t.eq(inter.line_of_sight(Vector2(16, 16), Vector2(48, 16)), true, "open door allows line_of_sight")

	# Wall hit: ray from corridor centre to the left (out through wall tile (0,2)).
	var hitw := inter.raycast(Vector2(16, 16), Vector2(-20, 16))
	t.eq(hitw["hit"], true, "ray hits wall")
	t.approx((hitw["pos"] as Vector2).x, 8.0, 0.01, "wall hit at inner wall face")
	t.ok((hitw["normal"] as Vector2).distance_to(Vector2(1, 0)) < 0.001, "wall normal points into room")
	t.eq(hitw["tile"], Vector2i(0, 2), "wall hit tile")
	t.eq(hitw["door"], null, "wall hit has null door")
	t.eq(inter.get_tile(hitw["tile"] as Vector2i), wall, "wall hit tile is wall_metal")
	# Diagonal ray hits the top wall and has an axis-aligned normal.
	var hitd := inter.raycast(Vector2(16, 16), Vector2(40, -20))
	t.eq(hitd["hit"], true, "diagonal ray hits wall")
	var nrm: Vector2 = hitd["normal"]
	t.ok(is_equal_approx(absf(nrm.x) + absf(nrm.y), 1.0), "diagonal hit normal is axis aligned")
	# Zero-length ray inside a room misses; inside a wall hits.
	t.eq(inter.raycast(Vector2(16, 16), Vector2(16, 16))["hit"], false, "zero-length ray in room misses")
	t.eq(inter.raycast(Vector2(2, 2), Vector2(2, 2))["hit"], true, "zero-length ray in wall hits")
	# Wall blocks sight; open door does not.
	t.eq(inter.blocks_sight(Vector2i(0, 2)), true, "wall blocks sight")
	t.eq(inter.blocks_sight(Vector2i(16, 2)), false, "floor does not block sight")
	t.ok(inter.blocks_sight(Vector2i(3, 2)) == false, "open door does not block sight")

	# resolve_circle: walls push the circle out, open door permits passage, closed/locked door blocks.
	var stay := inter.resolve_circle(Vector2(16, 16), 5.0)
	t.approx(stay.distance_to(Vector2(16, 16)), 0.0, 0.001, "circle in the open room stays put")
	var pushed := inter.resolve_circle(Vector2(10, 16), 5.0)
	t.approx(pushed.x, 13.0, 0.01, "circle pushed out of left wall to wall face + radius")
	t.approx(pushed.y, 16.0, 0.01, "push out of wall keeps y")
	var pushed2 := inter.resolve_circle(Vector2(16, 9), 5.0)
	t.approx(pushed2.y, 13.0, 0.01, "circle pushed out of top wall")
	var through := inter.resolve_circle(Vector2(38, 16), 5.0)
	t.approx(through.distance_to(Vector2(38, 16)), 0.0, 0.001, "circle passes through open door")
	# Close the door: a circle approaching from the cockpit is pushed back into the cockpit.
	inter.set_door_open(door, false)
	var blocked := inter.resolve_circle(Vector2(38, 16), 5.0)
	t.ok(blocked.x >= 45.0 - 0.01, "closed door pushes circle out to the cockpit side (x=%f)" % blocked.x)
	var blocked2 := inter.resolve_circle(Vector2(28, 16), 5.0)
	t.ok(blocked2.x <= 19.0 + 0.01, "closed door pushes circle back to the corridor side (x=%f)" % blocked2.x)
	# Corner: circle near a corner outside the room is pushed out diagonally.
	var pushed_corner := inter.resolve_circle(Vector2(9, 9), 4.0)
	t.ok(not _circle_overlaps_solid(inter, pushed_corner, 4.0), "resolved circle does not overlap any solid tile")
	t.ok(not _circle_overlaps_solid(inter, pushed_corner, 4.0 - 0.001), "resolved circle is outside solid tiles")
	_free_v(v)

func _circle_overlaps_solid(inter: ShipInterior, pos: Vector2, radius: float) -> bool:
	var min_tx := floori((pos.x - radius) / 8.0)
	var max_tx := floori((pos.x + radius) / 8.0)
	var min_ty := floori((pos.y - radius) / 8.0)
	var max_ty := floori((pos.y + radius) / 8.0)
	for ty in range(min_ty, max_ty + 1):
		for tx in range(min_tx, max_tx + 1):
			var t := Vector2i(tx, ty)
			var blocked := inter.is_solid(t) or inter.get_tile(t) == 0
			if not blocked:
				continue
			var cx := clampf(pos.x, float(tx) * 8.0, float(tx) * 8.0 + 8.0)
			var cy := clampf(pos.y, float(ty) * 8.0, float(ty) * 8.0 + 8.0)
			if Vector2(cx, cy).distance_to(pos) < radius - 0.001:
				return true
	return false

# --- 8. pathfinding --------------------------------------------------------------------------

func _path_never_through_walls(inter: ShipInterior, pts: PackedVector2Array) -> bool:
	if pts.size() < 2:
		return false
	for i in range(pts.size() - 1):
		var a := pts[i]
		var b := pts[i + 1]
		var d := a.distance_to(b)
		var steps := maxi(1, int(ceil(d / 2.0)))
		for s in range(steps + 1):
			var p := a.lerp(b, float(s) / float(steps))
			var tile := Vector2i(floori(p.x / 8.0), floori(p.y / 8.0))
			var t_id := inter.get_tile(tile)
			if t_id == 0:
				return false
			if inter.door_at_tile(tile) != null:
				continue
			if inter.is_solid(tile):
				return false
	return true

func _test_pathfinding(t: TestCtx) -> void:
	# Three rooms in a row: corridor (0,0) - medbay (1,0) - corridor (2,0); two doors.
	var d := ShipDesign.new()
	var a_uid := d.add_part("hull", Vector2i(0, 0), 0)
	d.add_part("medbay", Vector2i(1, 0), 0)
	var c_uid := d.add_part("hull", Vector2i(2, 0), 0)
	var v := _make_v(d)
	var inter := v.get_interior()
	t.eq(inter.rooms.size(), 3, "three rooms in a row")
	var door_left: Door = null
	var door_right: Door = null
	for dr: Door in inter.doors:
		t.eq(dr.kind, "door", "interior door kind in row")
		if (dr.room_a == int(inter.part_room[a_uid])) or (dr.room_b == int(inter.part_room[a_uid])):
			door_left = dr
		else:
			door_right = dr
	t.ok(door_left != null and door_right != null, "two doors in the row")
	var from := Vector2(16, 16)   # corridor A centre
	var to := Vector2(80, 16)     # corridor C centre
	var p := inter.path(from, to, false)
	t.gt(float(p.size()), 1.0, "path found through closed unlocked doors")
	if p.size() > 1:
		t.approx(p[0].distance_to(from), 0.0, 0.01, "path starts at from")
		t.approx(p[p.size() - 1].distance_to(to), 0.0, 0.01, "path ends at to")
		t.ok(_path_never_through_walls(inter, p), "path never goes through walls or props")
	# Path straight segment through the doorway y=16 (no detour needed).
	t.ok(p.size() <= 4, "path is smoothed to a few waypoints (got %d)" % p.size())

	# Lock the left door: player cannot path through, crew can.
	inter.set_door_locked(door_left, true)
	var p_player := inter.path(from, to, false)
	t.eq(p_player.size(), 0, "locked door blocks the player's path")
	var p_crew := inter.path(from, to, true)
	t.gt(float(p_crew.size()), 1.0, "crew treats locked doors as passable")
	if p_crew.size() > 1:
		t.approx(p_crew[0].distance_to(from), 0.0, 0.01, "crew path starts at from")
		t.approx(p_crew[p_crew.size() - 1].distance_to(to), 0.0, 0.01, "crew path ends at to")
		t.ok(_path_never_through_walls(inter, p_crew), "crew path never goes through walls")
	# A path within the same room still works for the player.
	var p_same := inter.path(from, Vector2(20, 20), false)
	t.ok(p_same.size() >= 1, "short path inside the room works")
	# Lock the right door too: crew still passes, player still blocked.
	inter.set_door_locked(door_right, true)
	t.gt(float(inter.path(from, to, true).size()), 1.0, "crew passes two locked doors")
	t.eq(inter.path(from, to, false).size(), 0, "player still blocked by locked doors")
	# Break the left door: the player can pass through the broken door (right one stays locked).
	inter.damage_door(door_left, 999.0)
	t.eq(door_left.broken, true, "left door broken")
	var p_after := inter.path(from, Vector2(48, 16), false)
	t.gt(float(p_after.size()), 0.0, "player passes a broken door")
	# Unlock the right door -> full path works again for the player.
	inter.set_door_locked(door_right, false)
	var p_full := inter.path(from, to, false)
	t.gt(float(p_full.size()), 1.0, "player paths through unlocked / broken doors")
	t.ok(_path_never_through_walls(inter, p_full), "rebuilt path stays clear of walls")
	# Unreachable / invalid targets.
	t.eq(inter.path(from, Vector2(2, 2), false).size(), 0, "path to a wall tile is empty")
	t.eq(inter.path(from, Vector2(-100, -100), false).size(), 0, "path outside the ship is empty")
	t.eq(inter.path(Vector2(2, 2), to, false).size(), 0, "path from a wall tile is empty")
	# Path never routes through solid parts / props / space.
	var vs := _make_v(ExampleDesigns.station())
	var istt := vs.get_interior()
	var start_room := _find_room_by_type(istt, "station_core")
	t.ok(start_room >= 0, "station core room exists")
	if start_room >= 0:
		var start_p: Vector2 = (istt.rooms[start_room] as Dictionary)["center"]
		var rng := RandomNumberGenerator.new()
		rng.seed = 12345
		var all_clear := true
		var reached := _reachable_rooms(istt, start_room)
		var checked_rooms := 0
		for rid_v: Variant in istt.rooms:
			var rid := int(rid_v)
			if rid == start_room or not reached.has(rid):
				continue
			checked_rooms += 1
			for k in 4:
				var goal := istt.random_point_in_room(rid, rng)
				var pp := istt.path(start_p, goal, false)
				if pp.size() < 1 or not _path_never_through_walls(istt, pp):
					all_clear = false
		t.gt(float(checked_rooms), 5.0, "station: reachable rooms were path-tested (%d)" % checked_rooms)
		t.ok(all_clear, "station: paths from station core to every reachable room avoid walls and props")
	# random_point_in_room returns walkable points inside the room.
	var rr := RandomNumberGenerator.new()
	rr.seed = 99
	var vst := _make_v(ExampleDesigns.station())
	var ist2 := vst.get_interior()
	var pts_ok := true
	for rid_v2: Variant in ist2.rooms:
		for k2 in 6:
			var pt := ist2.random_point_in_room(int(rid_v2), rr)
			if ist2.room_at(pt) != int(rid_v2):
				pts_ok = false
			if ist2.is_solid(Vector2i(floori(pt.x / 8.0), floori(pt.y / 8.0))):
				pts_ok = false
	t.ok(pts_ok, "random_point_in_room returns walkable floor tiles of the room")
	_free_v(vst)
	_free_v(v)
	_free_v(vs)

# --- 9. example designs + performance --------------------------------------------------------

func _reachable_rooms(inter: ShipInterior, start_room: int) -> Dictionary:
	var seen: Dictionary = {start_room: true}
	var stack: Array[int] = [start_room]
	while not stack.is_empty():
		var cur: int = stack.pop_back()
		for dr: Door in inter.doors:
			if dr.room_a < 0 or dr.room_b < 0:
				continue
			var other := -1
			if dr.room_a == cur:
				other = dr.room_b
			elif dr.room_b == cur:
				other = dr.room_a
			if other >= 0 and not seen.has(other):
				seen[other] = true
				stack.append(other)
	return seen

func _room_has_interior_door(inter: ShipInterior, room_id: int) -> bool:
	for dr: Door in inter.doors:
		if dr.room_a >= 0 and dr.room_b >= 0 and (dr.room_a == room_id or dr.room_b == room_id):
			return true
	return false

func _test_examples(t: TestCtx) -> void:
	var all := ExampleDesigns.all()
	var keys: Array = all.keys()
	keys.sort()
	for key_v: Variant in keys:
		var key := str(key_v)
		var dm: ShipDesign = all[key_v]
		var vm := _make_v(dm)
		var im := vm.get_interior()
		var b := dm.bounds()
		t.eq(im.origin, b.position * C.IPART, "%s: interior origin from design bounds" % key)
		t.eq(im.size, b.size * C.IPART, "%s: interior size from design bounds" % key)
		t.gt(float(im.rooms.size()), 0.0, "%s: interior has rooms" % key)
		# Every part is mapped in part_room (walkable -> room id, solid -> -1).
		var mapping_ok := true
		for uid_v: Variant in dm.parts:
			var uid: int = int(uid_v)
			if not im.part_room.has(uid):
				mapping_ok = false
				continue
			var def: Dictionary = DB.parts.get(str((dm.parts[uid_v] as Dictionary).get("def", "")), {})
			if str(def.get("interior", "solid")) == "solid":
				if int(im.part_room[uid]) != -1:
					mapping_ok = false
			elif int(im.part_room[uid]) < 0:
				mapping_ok = false
		t.ok(mapping_ok, "%s: part_room covers every part" % key)
		# Room dict fields.
		var fields_ok := true
		for rid_v: Variant in im.rooms:
			var rr: Dictionary = im.rooms[rid_v]
			for f: String in ["id", "type", "tiles", "parts", "pressure", "breached", "breach_pos", "fire", "smoke", "lit", "seen", "center", "bounds"]:
				if not rr.has(f):
					fields_ok = false
			if (rr["tiles"] as Array).is_empty():
				fields_ok = false
		t.ok(fields_ok, "%s: rooms carry all documented fields" % key)
		# Reachability from the walkable core room (cockpit / station core).
		var start_room := -1
		for uid_v2: Variant in dm.parts:
			var p: Dictionary = dm.parts[uid_v2]
			var def2: Dictionary = DB.parts.get(str(p.get("def", "")), {})
			var core := str(def2.get("core", ""))
			if core == "pilot" or core == "station":
				var pr := int(im.part_room.get(int(uid_v2), -1))
				if pr >= 0:
					start_room = pr
					break
		if start_room >= 0:
			var reached := _reachable_rooms(im, start_room)
			var unreachable: Array[int] = []
			for rid_v2: Variant in im.rooms:
				var rid := int(rid_v2)
				if not reached.has(rid) and _room_has_interior_door(im, rid):
					unreachable.append(rid)
			t.eq(unreachable.size(), 0, "%s: every room with an interior door is reachable from the core room (unreachable: %s)" % [key, str(unreachable)])
			# Rooms with no interior door are sealed pockets (e.g. hull cells boxed in by solid
			# systems, or a docking clamp facing space with solid neighbours); report their count.
			var sealed := 0
			for rid_v3: Variant in im.rooms:
				if not reached.has(int(rid_v3)) and not _room_has_interior_door(im, int(rid_v3)):
					sealed += 1
			if sealed > 0:
				print("   [interior] %s: %d sealed room(s) without an interior door" % [key, sealed])
		else:
			print("   [interior] %s: no walkable core room (kind %s); reachability check skipped" % [key, str(dm.kind)])
		_free_v(vm)

	# 100x100-cell station (2500 2x2 parts, 400x400 = 160,000 tiles) generates under 1.5 s.
	var big := ShipDesign.new()
	big.name = "Huge Station"
	big.kind = "station"
	big.add_part("cockpit", Vector2i(0, 0), 0)
	var defs: Array[String] = ["cargo_l", "reactor_l", "shield_l", "hangar"]
	for by in 50:
		for bx in 50:
			if bx == 0 and by == 0:
				continue
			var kind_i := (bx + by) % 4
			var def_id := defs[kind_i]
			if def_id == "hangar":
				# 3x3 hangar would overlap the 2x2 grid; use drone_bay instead (2x2).
				def_id = "drone_bay"
			big.add_part(def_id, Vector2i(bx * 2, by * 2), 0)
	t.ok(big.part_count() >= 2000, "large station built (%d parts)" % big.part_count())
	var vb := Vessel.new()
	vb.setup(big, {})
	var t0 := Time.get_ticks_usec()
	var ib := vb.get_interior()
	var gen_usec := Time.get_ticks_usec() - t0
	print("   [perf] 100x100-cell station interior (%dx%d tiles, %d parts, %d rooms, %d doors, %d props): %.1f ms" % [
		ib.size.x, ib.size.y, big.part_count(), ib.rooms.size(), ib.doors.size(), ib.props.size(), float(gen_usec) / 1000.0])
	t.lt(float(gen_usec), 1500000.0, "100x100 station interior generates under 1.5 s (%.1f ms)" % (float(gen_usec) / 1000.0))
	t.eq(ib.size, Vector2i(400, 400), "large station interior is 400x400 tiles")
	t.gt(float(ib.rooms.size()), 100.0, "large station has many rooms")
	# Rebuild timing too.
	t0 = Time.get_ticks_usec()
	ib.rebuild()
	var rebuild_usec := Time.get_ticks_usec() - t0
	print("   [perf] large station interior rebuild: %.1f ms" % (float(rebuild_usec) / 1000.0))
	t.lt(float(rebuild_usec), 1500000.0, "large station interior rebuild under 1.5 s")
	# Idle update is cheap (early out).
	t0 = Time.get_ticks_usec()
	for i in 1000:
		ib.update(1.0 / 60.0)
	var idle_usec := float(Time.get_ticks_usec() - t0) / 1000.0
	print("   [perf] large station idle update: %.1f us average" % idle_usec)
	t.lt(idle_usec, 200.0, "idle update is cheap (%.1f us avg)" % idle_usec)
	_free_v(vb)
