extends RefCounted
## Breaker: breach and fire spread (attack 5 of the boarding / transitions brief).
## Breaches every room of a gunship and a station in turn (drain, seal, recover), fire next to doors
## and reactor cores, sealing while burning, fire inside a breached room, rebuild while breached,
## and per-frame cost under a busy station.

const Harness := preload("res://tests/breaker/boarding/harness.gd")
const ITILE := 8

var h: Harness

func run(t: TestCtx) -> void:
	h = Harness.new(t, "breach_fire")
	await h.boot()
	await _case_breach_and_seal_every_room()
	await _case_prelocked_door_survives_breach_seal()
	await _case_fire_near_door_and_reactor()
	await _case_seal_while_burning()
	await _case_fire_in_breached_room_and_rebuild()
	await _case_frame_time_bounded()
	await h.shutdown()

func _gallery() -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "Test Gallery"
	d.kind = "ship"
	for x in 6:
		d.add_part("hull", Vector2i(x, 0))
	d.add_part("cockpit", Vector2i(6, 0))
	return d

func _tile_of(p: Vector2) -> Vector2i:
	return Vector2i(floori(p.x / float(ITILE)), floori(p.y / float(ITILE)))

func _room_of_tile(inter: ShipInterior, tile: Vector2i) -> int:
	return int(inter.tile_room_id(tile))

func _fire_issue(inter: ShipInterior, rid: int) -> String:
	if not inter.rooms.has(rid):
		return "room %d missing" % rid
	var room: Dictionary = inter.rooms[rid]
	var pr_v: Variant = room.get("pressure", 0.0)
	if not (pr_v is float or pr_v is int) or not is_finite(float(pr_v)):
		return "room %d pressure non-finite (%s)" % [rid, str(pr_v)]
	if float(pr_v) < -0.0001 or float(pr_v) > 1.0001:
		return "room %d pressure out of 0..1 (%f)" % [rid, float(pr_v)]
	var sm_v: Variant = room.get("smoke", 0.0)
	if not (sm_v is float or sm_v is int) or not is_finite(float(sm_v)) or float(sm_v) < -0.0001:
		return "room %d smoke invalid (%s)" % [rid, str(sm_v)]
	var fire: Dictionary = room.get("fire", {})
	if fire.size() > ShipInterior.FIRE_MAX_TILES:
		return "room %d fire exceeds cap (%d)" % [rid, fire.size()]
	for t_v: Variant in fire:
		var ft: Vector2i = t_v
		if not inter._is_fire_floor_tile(rid, ft):
			return "room %d fire on non-fire-floor tile %s" % [rid, str(ft)]
		var val: Variant = fire[t_v]
		if not (val is float or val is int) or not is_finite(float(val)) or float(val) < 0.0 or float(val) > ShipInterior.FIRE_DURATION + 0.001:
			return "room %d fire value invalid at %s (%s)" % [rid, str(ft), str(val)]
	return ""

func _all_rooms_issue(inter: ShipInterior) -> String:
	for rid_v: Variant in inter.rooms:
		var iss := _fire_issue(inter, int(rid_v))
		if iss != "":
			return iss
	return ""

# --- A. breach + seal every room -------------------------------------------------------------

func _case_breach_and_seal_every_room() -> void:
	var label := "breach + seal every room"
	var rng := h.rng(31337)
	for entry_v: Variant in [["gunship", ExampleDesigns.gunship()], ["station", ExampleDesigns.station()]]:
		var entry: Array = entry_v
		var nm := str(entry[0])
		var design: ShipDesign = entry[1]
		await h.fresh_player_ship(ExampleDesigns.starter_ship())
		var v := await h.spawn_vessel(design, Transform2D(0.0, Vector2(4000.0, 4000.0)), C.TEAM_PLAYER, false)
		await h.t.step(2)
		var inter: ShipInterior = v.get_interior()
		var rids: Array = inter.rooms.keys()
		rids.sort()
		var breaches := 0
		var issues: Array[String] = []
		for rid_v: Variant in rids:
			var rid: int = int(rid_v)
			if not inter.rooms.has(rid):
				continue
			var room: Dictionary = inter.rooms[rid]
			var pos: Vector2 = room.get("center", Vector2.ZERO)
			# Move the breach point to a real floor tile of the room so breach_pos is meaningful.
			for t_v: Variant in room.get("tiles", []):
				var t: Vector2i = t_v
				if inter.is_walkable(t):
					pos = Vector2((float(t.x) + 0.5) * 8.0, (float(t.y) + 0.5) * 8.0)
					break
			# Close every door first so the post-breach "closed and locked" state is observable.
			for dr: Door in inter.doors:
				if dr.kind == "door" and not dr.broken:
					inter.set_door_open(dr, false)
					dr.locked = false
			inter.breach_room(rid, pos)
			breaches += 1
			if not bool((inter.rooms[rid] as Dictionary).get("breached", false)):
				issues.append("room %d not marked breached" % rid)
			for dr2: Door in inter.doors:
				if dr2.room_a != rid and dr2.room_b != rid:
					continue
				if dr2.broken:
					continue
				if dr2.open or not dr2.locked:
					issues.append("seed=31337 room %d door %d after breach: open=%s locked=%s" % [rid, dr2.id, str(dr2.open), str(dr2.locked)])
			var p0: float = float((inter.rooms[rid] as Dictionary).get("pressure", 1.0))
			await h.t.step(25)
			var p1: float = float((inter.rooms[rid] as Dictionary).get("pressure", 1.0))
			if not is_finite(p1) or p1 < 0.0 or p1 > 1.0 or not (p1 < p0):
				issues.append("seed=31337 room %d pressure after breach %.4f -> %.4f" % [rid, p0, p1])
			var iss1 := _all_rooms_issue(inter)
			if iss1 != "":
				issues.append("seed=31337 after breach: %s" % iss1)
			inter.seal_breach(rid)
			await h.t.step(190)
			var room_after: Dictionary = inter.rooms[rid]
			var p2: float = float(room_after.get("pressure", 0.0))
			if bool(room_after.get("breached", true)):
				issues.append("room %d still breached after seal" % rid)
			if not is_finite(p2) or p2 < 0.0 or p2 > 1.0:
				issues.append("seed=31337 room %d pressure after seal invalid (%.4f)" % [rid, p2])
			elif absf(p2 - 1.0) > 0.01:
				issues.append("seed=31337 room %d pressure not recovered after seal+3.2 s (%.4f)" % [rid, p2])
			var iss2 := _all_rooms_issue(inter)
			if iss2 != "":
				issues.append("seed=31337 after seal: %s" % iss2)
		print("   [%s %s] rooms=%d breached_in_turn=%d issues=%d" % [label, nm, rids.size(), breaches, issues.size()])
		h.t.gt(float(breaches), 0.0, "%s %s: breached rooms" % [label, nm])
		h.t.eq(issues.size(), 0, "%s %s: every room breaches, drains, seals and recovers cleanly (seed=31337 first: %s)" % [label, nm, str(issues.slice(0, 3))])
		await h.cleanup_extras()

# --- B. a pre-locked door across a breach/seal cycle -----------------------------------------

func _case_prelocked_door_survives_breach_seal() -> void:
	var label := "pre-locked door across breach + seal"
	await h.fresh_player_ship(ExampleDesigns.starter_ship())
	var v := await h.spawn_vessel(ExampleDesigns.gunship(), Transform2D(0.0, Vector2(4200.0, 4000.0)), C.TEAM_PLAYER, false)
	await h.t.step(2)
	var inter: ShipInterior = v.get_interior()
	var door: Door = null
	for dr: Door in inter.doors:
		if dr.kind == "door" and dr.room_a >= 0 and dr.room_b >= 0 and not dr.broken:
			door = dr
			break
	h.t.ok(door != null, "%s: found an interior door" % label)
	if door == null:
		await h.cleanup_extras()
		return
	var rid: int = door.room_a
	inter.set_door_open(door, false)
	inter.set_door_locked(door, true)
	h.t.eq(door.locked, true, "%s: door locked before the breach" % label)
	var room: Dictionary = inter.rooms[rid]
	var pos: Vector2 = room.get("center", Vector2.ZERO)
	inter.breach_room(rid, pos)
	await h.t.step(2)
	h.t.eq(door.locked, true, "%s: door stays locked while the room is breached" % label)
	await h.t.step(30)
	inter.seal_breach(rid)
	await h.t.step(190)
	print("   [%s] room %d recovered pressure=%.3f door.locked=%s door.open=%s" % [label, rid, float(inter.rooms[rid]["pressure"]), str(door.locked), str(door.open)])
	h.t.eq(door.locked, true, "BUG %s: seal_breach unlocks a door that was locked before the breach (door %d locked=false after the room is sealed)" % [label, door.id])
	await h.cleanup_extras()

# --- C. fire near doors and reactor cores ----------------------------------------------------

func _find_floor_near(inter: ShipInterior, rid: int, near: Vector2, max_r: float = 40.0) -> Vector2:
	var best := Vector2.INF
	var best_d := INF
	var room: Dictionary = inter.rooms.get(rid, {})
	for t_v: Variant in room.get("tiles", []):
		var t: Vector2i = t_v
		if not inter._is_fire_floor_tile(rid, t):
			continue
		var c := Vector2((float(t.x) + 0.5) * 8.0, (float(t.y) + 0.5) * 8.0)
		var d: float = c.distance_to(near)
		if d <= max_r and d < best_d:
			best_d = d
			best = c
	return best

func _case_fire_near_door_and_reactor() -> void:
	var label := "fire near door / reactor"
	await h.fresh_player_ship(ExampleDesigns.starter_ship())
	var v := await h.spawn_vessel(ExampleDesigns.gunship(), Transform2D(0.0, Vector2(4400.0, 4000.0)), C.TEAM_PLAYER, false)
	await h.t.step(2)
	var inter: ShipInterior = v.get_interior()
	inter._rng.seed = 424242
	# --- fire next to a door ---
	var door: Door = null
	for dr: Door in inter.doors:
		if dr.kind == "door" and dr.room_a >= 0 and dr.room_b >= 0 and not dr.broken:
			door = dr
			break
	h.t.ok(door != null, "%s: found a door" % label)
	var issues: Array[String] = []
	if door != null:
		var rid: int = door.room_a
		var dpos: Vector2 = door.pos
		var spot: Vector2 = _find_floor_near(inter, rid, dpos, 24.0)
		if spot == Vector2.INF:
			spot = _find_floor_near(inter, rid, dpos, 80.0)
		h.t.ok(spot != Vector2.INF, "%s: found a floor tile next to the door" % label)
		var door_hp0: float = door.hp
		inter.ignite(rid, spot)
		var fire: Dictionary = (inter.rooms[rid] as Dictionary)["fire"]
		h.t.gt(float(fire.size()), 0.0, "%s: fire ignites next to the door" % label)
		h.t.eq(fire.has(_tile_of(dpos)), false, "%s: never ignites on the door's own tile" % label)
		for f in 900:
			await h.t.step(1)
			if f % 15 == 0:
				var iss := _all_rooms_issue(inter)
				if iss != "":
					issues.append("frame %d: %s" % [f, iss])
					break
				# Fire never crosses into the neighbouring room while the door is closed.
				var other: int = door.room_b
				if other >= 0 and inter.rooms.has(other) and not ((inter.rooms[other] as Dictionary)["fire"] as Dictionary).is_empty():
					issues.append("frame %d: fire spread into room %d across the closed door" % [f, other])
					break
		h.t.eq(door.broken, false, "%s: fire does not break the door" % label)
		h.t.approx(door.hp, door_hp0, 0.001, "%s: fire does not damage the door" % label)
		print("   [%s] after 15 s near door %d: room %d fire=%d pressure=%.4f issues=%d" % [label, door.id, rid, ((inter.rooms[rid] as Dictionary)["fire"] as Dictionary).size(), float((inter.rooms[rid] as Dictionary)["pressure"]), issues.size()])
		h.t.eq(issues.size(), 0, "%s: fire next to a door keeps room state consistent (seed=424242 first: %s)" % [label, str(issues.slice(0, 3))])
	# --- fire next to the reactor core prop ---
	var core_prop: Dictionary = {}
	for pr_v: Variant in inter.props:
		if pr_v is Dictionary and str((pr_v as Dictionary).get("kind", "")) == "prop_core":
			core_prop = pr_v
	h.t.ok(not core_prop.is_empty(), "%s: found the reactor core prop" % label)
	if not core_prop.is_empty():
		var crid: int = int(core_prop.get("room", -1))
		var ctile: Vector2i = core_prop.get("tile", Vector2i.ZERO)
		var cpos: Vector2 = Vector2((float(ctile.x) + 0.5) * 8.0, (float(ctile.y) + 0.5) * 8.0)
		h.t.ok(crid >= 0 and inter.rooms.has(crid), "%s: reactor core prop is inside a room" % label)
		inter.ignite(crid, cpos)
		var cfire: Dictionary = (inter.rooms[crid] as Dictionary)["fire"]
		h.t.gt(float(cfire.size()), 0.0, "%s: fire ignites on the floor next to the reactor core" % label)
		h.t.eq(cfire.has(ctile), false, "%s: the core prop tile itself never burns" % label)
		var cissues: Array[String] = []
		for f2 in 600:
			await h.t.step(1)
			if f2 % 15 == 0:
				var iss2 := _fire_issue(inter, crid)
				if iss2 != "":
					cissues.append("frame %d: %s" % [f2, iss2])
					break
		print("   [%s] after 10 s near reactor core: room %d fire=%d pressure=%.4f issues=%d" % [label, crid, ((inter.rooms[crid] as Dictionary)["fire"] as Dictionary).size(), float((inter.rooms[crid] as Dictionary)["pressure"]), cissues.size()])
		h.t.eq(cissues.size(), 0, "%s: fire next to the reactor keeps room state consistent (seed=424242 first: %s)" % [label, str(cissues.slice(0, 3))])
	await h.cleanup_extras()

# --- D. sealing while burning ----------------------------------------------------------------

func _case_seal_while_burning() -> void:
	var label := "seal while burning"
	await h.fresh_player_ship(ExampleDesigns.starter_ship())
	var v := await h.spawn_vessel(ExampleDesigns.gunship(), Transform2D(0.0, Vector2(4600.0, 4000.0)), C.TEAM_PLAYER, false)
	await h.t.step(2)
	var inter: ShipInterior = v.get_interior()
	inter._rng.seed = 424242
	# Pick the room with the most fire floor tiles.
	var best_rid := -1
	var best_tiles: Array = []
	for rid_v: Variant in inter.rooms:
		var rid: int = int(rid_v)
		var list: Array = []
		for t_v: Variant in (inter.rooms[rid] as Dictionary).get("tiles", []):
			var t: Vector2i = t_v
			if inter._is_fire_floor_tile(rid, t):
				list.append(t)
		if list.size() > best_tiles.size():
			best_tiles = list
			best_rid = rid
	h.t.gt(float(best_tiles.size()), 8.0, "%s: found a room with floor tiles (%d)" % [label, best_tiles.size()])
	if best_rid < 0:
		await h.cleanup_extras()
		return
	var room: Dictionary = inter.rooms[best_rid]
	# Ignite 8 distinct tiles.
	var n_ign := mini(8, best_tiles.size())
	for i in n_ign:
		var t: Vector2i = best_tiles[i]
		inter.ignite(best_rid, Vector2((float(t.x) + 0.5) * 8.0, (float(t.y) + 0.5) * 8.0))
	h.t.eq(((room["fire"]) as Dictionary).size(), n_ign, "%s: %d fire tiles burning" % [label, n_ign])
	# Breach, let it vent for a second, then seal while the fire is still burning.
	inter.breach_room(best_rid, room.get("center", Vector2.ZERO))
	var issues: Array[String] = []
	await h.t.step(60)
	var p_before_seal: float = float(room["pressure"])
	var fire_before_seal: int = (room["fire"] as Dictionary).size()
	inter.seal_breach(best_rid)
	var min_p := 1.0
	var max_p := 0.0
	var neg_or_nan := 0
	var max_fire := fire_before_seal
	for f in 240:
		await h.t.step(1)
		var pv: float = float(room["pressure"])
		if not is_finite(pv) or pv < -0.0001 or pv > 1.0001:
			neg_or_nan += 1
			if issues.size() < 4:
				issues.append("frame %d pressure=%s" % [f, str(pv)])
		min_p = minf(min_p, pv)
		max_p = maxf(max_p, pv)
		max_fire = maxi(max_fire, (room["fire"] as Dictionary).size())
		if f % 20 == 0:
			var iss := _fire_issue(inter, best_rid)
			if iss != "" and issues.size() < 6:
				issues.append("frame %d: %s" % [f, iss])
	var p_mid: float = float(room["pressure"])
	var fire_mid: int = (room["fire"] as Dictionary).size()
	print("   [%s] room %d: before seal pressure=%.3f fire=%d; +4 s: pressure=%.3f fire=%d min_p=%.3f max_p=%.3f neg_or_nan=%d issues=%d" % [label, best_rid, p_before_seal, fire_before_seal, p_mid, fire_mid, min_p, max_p, neg_or_nan, issues.size()])
	h.t.eq(neg_or_nan, 0, "%s: pressure never goes NaN, negative or above 1 while sealing and burning (first: %s)" % [label, str(issues.slice(0, 3))])
	h.t.eq(issues.size(), 0, "%s: room/fire state stays consistent while sealing and burning (first: %s)" % [label, str(issues.slice(0, 3))])
	h.t.ok(not bool(room.get("breached", true)), "%s: sealed room is no longer breached" % label)
	# Let it finish: either the fire dies out and pressure recovers, or it keeps burning consistently.
	for f2 in 900:
		await h.t.step(1)
		if f2 % 30 == 0:
			var iss2 := _fire_issue(inter, best_rid)
			if iss2 != "" and issues.size() < 8:
				issues.append("late frame %d: %s" % [f2, iss2])
	var p_end: float = float(room["pressure"])
	var fire_end: int = (room["fire"] as Dictionary).size()
	var sealing_end: bool = inter._sealing.has(best_rid)
	print("   [%s] +19 s: pressure=%.3f fire=%d sealing=%s breached=%s issues=%d" % [label, p_end, fire_end, str(sealing_end), str(room["breached"]), issues.size()])
	h.t.eq(issues.size(), 0, "%s: late state stays consistent (first: %s)" % [label, str(issues.slice(0, 3))])
	h.t.ok(is_finite(p_end) and p_end >= -0.0001 and p_end <= 1.0001, "%s: final pressure finite in 0..1 (%.4f)" % [label, p_end])
	if fire_end == 0:
		h.t.approx(p_end, 1.0, 0.01, "%s: once the fire is out the sealed room finishes repressurising" % label)
	else:
		h.t.ok(p_end >= ShipInterior.FIRE_MIN_PRESSURE - 0.001, "%s: fire only burns while pressure is above the minimum (pressure %.3f)" % [label, p_end])
	await h.cleanup_extras()

# --- E. fire inside a breached room + rebuild while breached ---------------------------------

func _case_fire_in_breached_room_and_rebuild() -> void:
	var label := "fire in breached room + rebuild"
	await h.fresh_player_ship(ExampleDesigns.starter_ship())
	var v := await h.spawn_vessel(_gallery(), Transform2D(0.0, Vector2(4800.0, 4000.0)), C.TEAM_PLAYER, false)
	await h.t.step(2)
	var inter: ShipInterior = v.get_interior()
	inter._rng.seed = 424242
	# Long corridor room breached and ignited: fire must die once pressure drops below 0.2.
	var rid := -1
	var tiles: Array = []
	for rid_v: Variant in inter.rooms:
		var r: int = int(rid_v)
		var list: Array = []
		for t_v: Variant in (inter.rooms[r] as Dictionary).get("tiles", []):
			var t: Vector2i = t_v
			if inter._is_fire_floor_tile(r, t):
				list.append(t)
		if list.size() > tiles.size():
			tiles = list
			rid = r
	h.t.gt(float(tiles.size()), 4.0, "%s: found a room to burn (%d floor tiles)" % [label, tiles.size()])
	if rid < 0:
		await h.cleanup_extras()
		return
	for i in mini(6, tiles.size()):
		var t: Vector2i = tiles[i]
		inter.ignite(rid, Vector2((float(t.x) + 0.5) * 8.0, (float(t.y) + 0.5) * 8.0))
	inter.breach_room(rid, (inter.rooms[rid] as Dictionary).get("center", Vector2.ZERO))
	var issues: Array[String] = []
	await h.t.step(260)  # ~4.3 s: pressure hits 0 (fire must be gone before/at 0.2)
	var p1: float = float((inter.rooms[rid] as Dictionary)["pressure"])
	var f1: int = ((inter.rooms[rid] as Dictionary)["fire"] as Dictionary).size()
	print("   [%s] breached + ignited room after 4.3 s: pressure=%.4f fire=%d issues=%d" % [label, p1, f1, issues.size()])
	h.t.lt(p1, 0.2, "%s: breached room drains below the fire minimum pressure (%.3f)" % [label, p1])
	h.t.eq(f1, 0, "BUG %s: fire still burning in a breached room at pressure %.3f (fire should clear below FIRE_MIN_PRESSURE 0.2)" % [label, p1])
	# Seal it and rebuild the interior (destroy the cockpit core, which does not split the hull)
	# mid-repressurisation.
	inter.seal_breach(rid)
	await h.t.step(30)
	var p_seal_0: float = float((inter.rooms[rid] as Dictionary)["pressure"])
	var cockpit_uid: int = v.design.part_at(Vector2i(6, 0))
	var rebuilt := false
	if cockpit_uid != 0:
		v.destroy_part(cockpit_uid, "test")
		await h.t.step(2)
		inter = v.get_interior()
		rebuilt = true
		var rid2 := rid
		if not inter.rooms.has(rid2):
			rid2 = -1
			for r_v: Variant in inter.rooms:
				if str((inter.rooms[r_v] as Dictionary).get("type", "")) == "corridor":
					rid2 = int(r_v)
					break
		rid = rid2
		if rid >= 0:
			var q0: float = float((inter.rooms[rid] as Dictionary)["pressure"])
			var b0: bool = bool((inter.rooms[rid] as Dictionary)["breached"])
			print("   [%s] after rebuild (rebuilt=%s): room %d pressure %.3f -> %.3f breached=%s sealing=%s" % [label, str(rebuilt), rid, p_seal_0, q0, str(b0), str(inter._sealing.has(rid))])
			h.t.eq(b0, false, "%s: rebuilt sealed room stays unbreached" % label)
			h.t.gt(q0, 0.0, "%s: repressurisation state survives the rebuild" % label)
			var iss := _fire_issue(inter, rid)
			h.t.eq(iss, "", "%s: rebuilt room state consistent (%s)" % [label, iss])
			await h.t.step(260)
			var q1: float = float((inter.rooms[rid] as Dictionary)["pressure"])
			print("   [%s] +290 frames after rebuild: pressure=%.4f" % [label, q1])
			h.t.approx(q1, 1.0, 0.01, "%s: sealed room finishes repressurising after the rebuild (%.4f)" % [label, q1])
	await h.cleanup_extras()

# --- F. per-frame cost under a busy station ---------------------------------------------------

func _case_frame_time_bounded() -> void:
	var label := "frame time under breaches + fires"
	var p := h.player()
	var spawn = Vector2.ZERO
	if Game.world != null and Game.world.get("spawn_point") is Vector2:
		spawn = Game.world.get("spawn_point")
	await h.fresh_player_ship(ExampleDesigns.starter_ship(), Transform2D(0.0, spawn))
	await h.t.step(2)
	var st := await h.spawn_vessel(ExampleDesigns.station(), Transform2D(0.0, spawn + Vector2(420.0, 0.0)), C.TEAM_PIRATE, true)
	await h.t.step(3)
	var inter: ShipInterior = st.get_interior()
	var rng := h.rng(777)
	var rids: Array = inter.rooms.keys()
	rids.sort()
	var breached := 0
	var ignited := 0
	for i in rids.size():
		if i % 6 == 0 and breached < 4:
			inter.breach_room(int(rids[i]), (inter.rooms[int(rids[i])] as Dictionary).get("center", Vector2.ZERO))
			breached += 1
		elif i % 7 == 0 and ignited < 4:
			var rid := int(rids[i])
			var room: Dictionary = inter.rooms[rid]
			for k in 4:
				var tiles: Array = room.get("tiles", [])
				if tiles.is_empty():
					break
				var t: Vector2i = tiles[rng.randi_range(0, tiles.size() - 1)]
				inter.ignite(rid, Vector2((float(t.x) + 0.5) * 8.0, (float(t.y) + 0.5) * 8.0))
			ignited += 1
	var crew_n: int = (Game.crew as CrewSpawner).crew_of(st).size()
	var frames := 900
	var times: Array[float] = []
	var issues: Array[String] = []
	for f in frames:
		var t0 := Time.get_ticks_usec()
		await h.t.step(1)
		var ms := float(Time.get_ticks_usec() - t0) / 1000.0
		times.append(ms)
		if f % 30 == 0:
			var iss := _all_rooms_issue(inter)
			if iss != "" and issues.size() < 5:
				issues.append("frame %d: %s" % [f, iss])
	times.sort()
	var sum := 0.0
	for x: float in times:
		sum += x
	var mean := sum / float(frames)
	var p95: float = times[int(float(frames) * 0.95)]
	var max_ms: float = times[frames - 1]
	var min_ms: float = times[0]
	print("   [%s] frames=%d crew=%d breaches=%d burning_rooms=%d frame ms: mean=%.2f min=%.2f p95=%.2f max=%.2f issues=%d" % [label, frames, crew_n, breached, ignited, mean, min_ms, p95, max_ms, issues.size()])
	h.t.eq(issues.size(), 0, "%s: room states stay consistent under load (%s)" % [label, str(issues.slice(0, 3))])
	h.t.lt(mean, 16.0, "%s: average frame cost stays under 16 ms (%.2f ms)" % [label, mean])
	h.t.lt(p95, 40.0, "%s: p95 frame cost stays under 40 ms (%.2f ms)" % [label, p95])
	h.t.lt(max_ms, 120.0, "%s: worst frame cost stays under 120 ms (%.2f ms)" % [label, max_ms])
	await h.cleanup_extras()
