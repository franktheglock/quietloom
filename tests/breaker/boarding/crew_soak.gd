extends RefCounted
## Breaker: crew soak (attack 4 of the boarding / transitions brief) in the real main scene.
## Pirate gunship and ExampleDesigns.station(): simulated minutes with an intruder teleporting
## between rooms, firing, alarms and hull breaches; per-frame invariants on crew, brains, detection
## events, room state and part hp. Then: destroy the part a crew member stands on while crew are
## inside (occupant_lost handling), and kill every crew member -> helm offers Claim vessel.
## User arg: --n=<seconds> (default 180; 3 simulated minutes at fixed 60 fps).

const Harness := preload("res://tests/breaker/boarding/harness.gd")
const ITILE := 8
const DT := 1.0 / 60.0
const VALID_STATES: Dictionary = {"patrol": true, "guard": true, "investigate": true, "combat": true, "search": true, "flee": true, "down": true}
const VALID_DET: Dictionary = {"unaware": true, "suspicious": true, "alert": true}

var h: Harness
var det_events: Array = []
var lost_events: Array = []
var claimed_ev: Array = []
var seconds: int = 180

func _on_detection(d: Dictionary) -> void:
	var lvl_v: Variant = d.get("level", 0.0)
	var lvl: float = float(lvl_v) if (lvl_v is float or lvl_v is int) else NAN
	det_events.append({"level": lvl, "state": str(d.get("state", "")), "kind": str(d.get("state", ""))})

func _on_occupant_lost(d: Dictionary) -> void:
	lost_events.append(d)

func _on_claimed(d: Dictionary) -> void:
	claimed_ev.append(d)

func run(t: TestCtx) -> void:
	h = Harness.new(t, "crew_soak")
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--n="):
			seconds = maxi(2, int(a.substr(4)))
	Ev.on("detection", _on_detection)
	Ev.on("occupant_lost", _on_occupant_lost)
	Ev.on("vessel_claimed", _on_claimed)
	await h.boot()
	print("   [crew_soak] simulating %d s per vessel" % seconds)
	var spawn: Vector2 = Vector2.ZERO
	if Game.world != null and Game.world.get("spawn_point") is Vector2:
		spawn = Game.world.get("spawn_point")
	await _soak_vessel("pirate gunship", ExampleDesigns.gunship(), spawn + Vector2(420.0, 0.0))
	await _soak_vessel("station", ExampleDesigns.station(), spawn + Vector2(0.0, 430.0))
	await _case_breach_closes_door_on_crew(spawn)
	await _case_part_destroy_with_crew_inside(spawn)
	await _case_kill_all_crew_helm_claim(spawn)
	Ev.off("detection", _on_detection)
	Ev.off("occupant_lost", _on_occupant_lost)
	Ev.off("vessel_claimed", _on_claimed)
	await h.shutdown()

func _tile_of(p: Vector2) -> Vector2i:
	return Vector2i(floori(p.x / float(ITILE)), floori(p.y / float(ITILE)))

func _random_room_point(inter: ShipInterior, rng: RandomNumberGenerator) -> Vector2:
	if inter == null or inter.rooms.is_empty():
		return Vector2.ZERO
	var ids: Array = inter.rooms.keys()
	for attempt in 32:
		var rid: int = int(ids[rng.randi_range(0, ids.size() - 1)])
		var pt: Vector2 = inter.random_point_in_room(rid, rng)
		if inter.is_walkable(_tile_of(pt)):
			return pt
	for rid_v: Variant in ids:
		var pt2: Vector2 = inter.random_point_in_room(int(rid_v), rng)
		if inter.is_walkable(_tile_of(pt2)):
			return pt2
	return Vector2.ZERO

func _brain_of(c: Character) -> CrewBrain:
	if c == null or not is_instance_valid(c):
		return null
	for ch: Node in c.get_children():
		if ch is CrewBrain:
			return ch as CrewBrain
	return null

func _seed_crew(crew: Array, base: int) -> void:
	for i in crew.size():
		var ci: Character = crew[i]
		ci._rng.seed = base + 100 + i
		var bi: CrewBrain = _brain_of(ci)
		if bi != null:
			bi._rng.seed = base + 1000 + i
			bi._perceive_accum = -bi._rng.randf_range(0.0, CrewBrain.PERCEIVE_INTERVAL)
			bi._detect_accum = -bi._rng.randf_range(0.0, CrewBrain.PERCEIVE_INTERVAL)
			bi._patrol_wait = bi._rng.randf_range(0.05, 0.45)

func _room_state_ok(inter: ShipInterior) -> String:
	for rid_v: Variant in inter.rooms:
		var room: Dictionary = inter.rooms[rid_v]
		var pr_v: Variant = room.get("pressure", 0.0)
		if not (pr_v is float or pr_v is int) or not is_finite(float(pr_v)):
			return "room %s pressure non-finite (%s)" % [str(rid_v), str(pr_v)]
		if float(pr_v) < -0.001 or float(pr_v) > 1.001:
			return "room %s pressure out of 0..1 (%f)" % [str(rid_v), float(pr_v)]
		var sm_v: Variant = room.get("smoke", 0.0)
		if not (sm_v is float or sm_v is int) or not is_finite(float(sm_v)) or float(sm_v) < -0.001:
			return "room %s smoke invalid (%s)" % [str(rid_v), str(sm_v)]
		var fire_v: Variant = room.get("fire", {})
		if not (fire_v is Dictionary):
			return "room %s fire not a dictionary" % str(rid_v)
		for ft_v: Variant in (fire_v as Dictionary):
			var fv: Variant = (fire_v as Dictionary)[ft_v]
			if not (fv is float or fv is int) or not is_finite(float(fv)):
				return "room %s fire value non-finite (%s)" % [str(rid_v), str(fv)]
	return ""

func _vessel_hp_issue(v: Vessel) -> String:
	if v.design == null:
		return ""
	for uid_v: Variant in v.design.parts:
		var uid: int = int(uid_v)
		if not v.hp.has(uid):
			return "part %d has no hp" % uid
		var hv: Variant = v.hp[uid]
		if not (hv is float or hv is int) or not is_finite(float(hv)):
			return "part %d hp non-finite (%s)" % [uid, str(hv)]
		if float(hv) < -0.0001:
			return "part %d hp negative (%f)" % [uid, float(hv)]
	for uid2_v: Variant in v.hp:
		var hv2: Variant = v.hp[uid2_v]
		if not (hv2 is float or hv2 is int) or not is_finite(float(hv2)):
			return "hp[%s] non-finite (%s)" % [str(uid2_v), str(hv2)]
	return ""

# --- soak ------------------------------------------------------------------------------------

func _soak_vessel(label: String, design: ShipDesign, at: Vector2) -> void:
	var p := h.player()
	await h.fresh_player_ship(ExampleDesigns.starter_ship(), Transform2D(0.0, at - Vector2(420.0, 0.0)))
	await h.t.step(2)
	# Seed every RNG involved so the soak is reproducible: CrewSpawner._rng picks crew count, kinds,
	# weapons and spawn points; each CrewBrain and Character randomizes itself in _init/_ready.
	# (Note for the report: the game itself calls randomize() in CrewSpawner/CrewBrain/Character.)
	var base_seed: int = 0x5EA500 + seconds * 131
	(Game.crew as CrewSpawner)._rng.seed = base_seed
	var target := await h.spawn_vessel(design, Transform2D(0.0, at), C.TEAM_PIRATE, true)
	# Spawner spawns crew synchronously on vessel_spawned; seed every crew RNG BEFORE the first
	# physics tick runs any of their brains.
	var spawner := Game.crew as CrewSpawner
	var crew: Array = spawner.crew_of(target)
	var inter: ShipInterior = target.get_interior()
	inter._rng.seed = base_seed + 7
	_seed_crew(crew, base_seed)
	await h.t.step(3)
	h.t.gt(float(crew.size()), 0.0, "%s: CrewSpawner put crew aboard (%d)" % [label, crew.size()])
	print("   [%s] parts=%d rooms=%d crew=%d seed=%d" % [label, target.design.part_count(), inter.rooms.size(), crew.size(), base_seed])
	det_events.clear()
	var rng := h.rng(0xC0FFEE + seconds)
	var intruder := Character.new()
	intruder.setup("player", C.TEAM_PLAYER, target, _random_room_point(inter, rng))
	intruder.is_player = true
	intruder.weapon = "smg"
	intruder.ammo["smg"] = 90
	intruder._rng.seed = base_seed + 5555
	h.extra_chars.append(intruder)
	var total_frames: int = seconds * 60
	var min_x := float(inter.origin.x * ITILE)
	var min_y := float(inter.origin.y * ITILE)
	var max_x := float((inter.origin.x + inter.size.x) * ITILE)
	var max_y := float((inter.origin.y + inter.size.y) * ITILE)
	var outside_hull := 0
	var nonwalkable := 0
	var nw_samples: Array[String] = []
	var nan_positions := 0
	var bad_states := 0
	var bad_chars := 0
	var bad_awareness := 0
	var room_issues: Array[String] = []
	var hp_issues: Array[String] = []
	var hud_issues := 0
	var states_seen: Dictionary = {}
	var combat_frames := 0
	var investigate_frames := 0
	var search_frames := 0
	var flee_frames := 0
	var moved: Dictionary = {}
	var start_pos: Dictionary = {}
	for c_v: Variant in crew:
		start_pos[c_v] = (c_v as Character).interior_pos
		moved[c_v] = false
	var intruder_deaths := 0
	var intruder_kos := 0
	var crew_deaths := 0
	var was_ko := false
	var ko_frames := 0
	var breaches := 0
	var alarms := 0
	var shots := 0
	var melees := 0
	var teleports := 0
	var action_timer := 0
	var fire_timer := 0
	var t0 := Time.get_ticks_msec()

	for frame in total_frames:
		# --- intruder: respawn/teleport/fire/melee, keep it in the fight ---
		if not intruder.alive:
			intruder_deaths += 1
			intruder.setup("player", C.TEAM_PLAYER, target, _random_room_point(inter, rng))
			intruder.is_player = true
			intruder.weapon = "smg"
			intruder.ammo["smg"] = 90
			intruder._rng.seed = base_seed + 5555 + intruder_deaths * 17
			action_timer = 0
			fire_timer = 0
		if intruder.knocked_out:
			if not was_ko:
				was_ko = true
				ko_frames = 0
				intruder_kos += 1
			ko_frames += 1
			if ko_frames > 90:
				intruder.knocked_out = false
				intruder.ko_until = 0.0
				intruder.hp = intruder.max_hp
				was_ko = false
		else:
			was_ko = false
		if intruder.hp < 25.0:
			intruder.hp = 100.0
		if int(intruder.ammo.get("smg", 0)) < 5:
			intruder.ammo["smg"] = 90
		if frame % 150 == 0 and frame > 0:
			# Teleport to another room.
			intruder.set_vessel(target, _random_room_point(inter, rng))
			teleports += 1
		action_timer -= 1
		if action_timer <= 0:
			action_timer = rng.randi_range(20, 70)
			fire_timer = rng.randi_range(4, 16)
		if fire_timer > 0:
			fire_timer -= 1
		if intruder.can_act() and inter.occupants.size() > 0:
			# Nearest living crew target.
			var nearest: Character = null
			var nd := INF
			for c2_v: Variant in crew:
				if not is_instance_valid(c2_v):
					continue
				var c2: Character = c2_v
				if not c2.alive or c2.vessel != target:
					continue
				var d2: float = intruder.interior_pos.distance_squared_to(c2.interior_pos)
				if d2 < nd:
					nd = d2
					nearest = c2
			if nearest != null:
				var to_n: Vector2 = nearest.interior_pos - intruder.interior_pos
				if to_n.length() <= 12.0 and fire_timer <= 0:
					if intruder.melee_attack() != null:
						melees += 1
				elif fire_timer > 0:
					var aim_ang: float = to_n.angle() + rng.randf_range(-0.12, 0.12)
					var res: Dictionary = intruder.fire_weapon(Vector2.RIGHT.rotated(aim_ang))
					if bool(res.get("fired", false)):
						shots += 1
		# --- scripted events: ship alarms and hull breaches ---
		if frame > 0 and frame % 900 == 0:
			target.set_meta("_crew_alarm_pos", intruder.interior_pos if intruder.alive else Vector2.ZERO)
			Ev.emit("ship_alarm", {"vessel": target})
			alarms += 1
		if frame > 0 and frame % 1500 == 0 and not inter.rooms.is_empty():
			var ids: Array = inter.rooms.keys()
			var rid: int = int(ids[rng.randi_range(0, ids.size() - 1)])
			var bp: Vector2 = _random_room_point(inter, rng)
			inter.breach_room(rid, bp)
			breaches += 1
		# --- tick + advance one physics frame ---
		intruder.tick(DT)
		await h.t.step(1)
		# --- invariants every frame ---
		for c_v3: Variant in crew:
			if not is_instance_valid(c_v3):
				bad_chars += 1
				continue
			var c3: Character = c_v3
			if c3.vessel != target:
				# crew moved to another vessel only if freed; target never splits in this soak
				if not is_instance_valid(c3.vessel):
					bad_chars += 1
				continue
			var pos: Vector2 = c3.interior_pos
			if not is_finite(pos.x) or not is_finite(pos.y):
				nan_positions += 1
				continue
			if pos.x < min_x or pos.y < min_y or pos.x > max_x or pos.y > max_y:
				outside_hull += 1
			elif c3.alive and not inter.is_walkable(_tile_of(pos)):
				nonwalkable += 1
				var nw_tile := _tile_of(pos)
				var nw_brain := _brain_of(c3)
				if nw_samples.size() < 8:
					nw_samples.append("f=%d id=%d pos=%s tileid=%d solid=%s room=%d door=%s prop=%s state=%s can_act=%s ko=%s dlocked=%s dopen=%s" % [
						frame, c3.get_instance_id() % 10000, str(pos), inter.get_tile(nw_tile), str(inter.is_solid(nw_tile)), inter.tile_room_id(nw_tile),
						str(inter.door_at_tile(nw_tile) != null), inter.prop_kind_at(nw_tile), str(nw_brain.state if nw_brain != null else "?"),
						str(c3.can_act()), str(c3.knocked_out),
						str(bool((inter.door_at_tile(nw_tile) as Door).locked) if inter.door_at_tile(nw_tile) != null else false),
						str(bool((inter.door_at_tile(nw_tile) as Door).open) if inter.door_at_tile(nw_tile) != null else false)])
			if not bool(moved.get(c3, false)) and pos.distance_to(start_pos.get(c3, pos)) > 16.0:
				moved[c3] = true
			var b := _brain_of(c3)
			if b == null or not VALID_STATES.has(b.state) or b.character != c3:
				bad_states += 1
			else:
				states_seen[b.state] = true
				if b.state == "combat":
					combat_frames += 1
				elif b.state == "investigate":
					investigate_frames += 1
				elif b.state == "search":
					search_frames += 1
				elif b.state == "flee":
					flee_frames += 1
				if not is_finite(b.player_awareness) or b.player_awareness < -0.0001 or b.player_awareness > 1.0001:
					bad_awareness += 1
				for k_v: Variant in b.awareness:
					var av: Variant = b.awareness[k_v]
					if not (av is float or av is int) or not is_finite(float(av)) or float(av) < -0.0001 or float(av) > 1.0001:
						bad_awareness += 1
		# --- sampled invariants (room state, part hp, HUD detection) ---
		if frame % 30 == 0:
			var room_issue := _room_state_ok(inter)
			if room_issue != "" and room_issues.size() < 6:
				room_issues.append("frame %d: %s" % [frame, room_issue])
			var hp_issue := _vessel_hp_issue(target)
			if hp_issue != "" and hp_issues.size() < 6:
				hp_issues.append("frame %d: %s" % [frame, hp_issue])
			if Game.hud != null and is_instance_valid(Game.hud):
				var hud_v: Variant = Game.hud
				if hud_v is Hud:
					var dl: float = (hud_v as Hud).detection_level
					if not is_finite(dl) or dl < 0.0 or dl > 1.0:
						hud_issues += 1
	# --- end of soak: evaluate ---
	var elapsed_ms := Time.get_ticks_msec() - t0
	var moved_count := 0
	for k_v2: Variant in moved:
		if bool(moved[k_v2]):
			moved_count += 1
	for c_v4: Variant in crew:
		if is_instance_valid(c_v4) and not (c_v4 as Character).alive:
			crew_deaths += 1
	var det_bad := 0
	var det_first_bad := ""
	for e_v: Variant in det_events:
		var e: Dictionary = e_v
		var lv: float = float(e.get("level", NAN))
		if not is_finite(lv) or lv < 0.0 or lv > 1.0 or not VALID_DET.has(str(e.get("state", ""))):
			det_bad += 1
			if det_first_bad == "":
				det_first_bad = str(e)
	var states_list: Array = states_seen.keys()
	states_list.sort()
	print("   [%s] %d frames in %d ms (%.2f ms/frame): crew=%d moved=%d states=%s combat=%d investigate=%d search=%d flee=%d detections=%d shots=%d melees=%d teleports=%d alarms=%d breaches=%d crew_deaths=%d intruder_deaths=%d kos=%d" % [
		label, total_frames, elapsed_ms, float(elapsed_ms) / float(maxi(1, total_frames)), crew.size(), moved_count, str(states_list),
		combat_frames, investigate_frames, search_frames, flee_frames, det_events.size(), shots, melees, teleports, alarms, breaches, crew_deaths, intruder_deaths, intruder_kos])
	print("   [%s] violations: outside=%d nonwalkable=%d nan=%d bad_states=%d bad_chars=%d bad_awareness=%d bad_det=%d room_issues=%d hp_issues=%d hud_issues=%d" % [
		label, outside_hull, nonwalkable, nan_positions, bad_states, bad_chars, bad_awareness, det_bad, room_issues.size(), hp_issues.size(), hud_issues])
	if not nw_samples.is_empty():
		print("   [%s] non-walkable samples: %s" % [label, str(nw_samples)])
	h.t.eq(nan_positions, 0, "%s: no NaN/infinite crew positions" % label)
	h.t.eq(outside_hull, 0, "%s: no crew member outside the hull (bad frames %d)" % [label, outside_hull])
	h.t.eq(nonwalkable, 0, "BUG %s: living crew member(s) stand on non-walkable tiles (seed=%d bad crew-frames %d; first: %s)" % [label, base_seed, nonwalkable, str(nw_samples.slice(0, 2))])
	h.t.eq(bad_chars, 0, "%s: crew characters stay valid and aboard the vessel (bad %d)" % [label, bad_chars])
	h.t.eq(bad_states, 0, "%s: every crew brain has a valid state and points at its character (bad %d)" % [label, bad_states])
	h.t.eq(bad_awareness, 0, "%s: awareness values stay finite in 0..1 (bad %d)" % [label, bad_awareness])
	h.t.eq(det_bad, 0, "%s: detection events stay in 0..1 with valid states (bad %d, first %s; events %d)" % [label, det_bad, det_first_bad, det_events.size()])
	h.t.eq(room_issues.size(), 0, "%s: room pressure/smoke/fire stay finite and consistent (%s)" % [label, str(room_issues)])
	h.t.eq(hp_issues.size(), 0, "%s: vessel part hp stays finite and non-negative (%s)" % [label, str(hp_issues)])
	h.t.eq(hud_issues, 0, "%s: HUD detection level stays in 0..1 (bad samples %d)" % [label, hud_issues])
	h.t.gt(float(det_events.size()), 0.0, "%s: crew emitted detection events" % label)
	h.t.gt(float(combat_frames + investigate_frames + search_frames + flee_frames), 0.0, "%s: crew reacted to the intruder (combat/investigate/search/flee frames %d)" % [label, combat_frames + investigate_frames + search_frames + flee_frames])
	if crew.size() > 1:
		h.t.gt(float(moved_count), 0.0, "%s: crew moved around the vessel (%d crew moved > 16 px)" % [label, moved_count])
	h.t.eq(h.t.tree.paused, false, "%s: tree unpaused after the soak" % label)
	await h.cleanup_extras()

# --- breach closes a door on a crew member standing in the doorway ---------------------------

func _case_breach_closes_door_on_crew(spawn: Vector2) -> void:
	var label := "breach closes door on crew in doorway"
	await h.fresh_player_ship(ExampleDesigns.starter_ship(), Transform2D(0.0, spawn))
	await h.t.step(2)
	var v := await h.spawn_vessel(ExampleDesigns.gunship(), Transform2D(0.0, spawn + Vector2(420.0, 0.0)), C.TEAM_PLAYER, false)
	await h.t.step(2)
	var inter: ShipInterior = v.get_interior()
	var door: Door = null
	for dr: Door in inter.doors:
		if dr.kind == "door" and dr.room_a >= 0 and dr.room_b >= 0 and not dr.broken and dr.tiles.size() >= 4:
			door = dr
			break
	h.t.ok(door != null, "%s: found a 2x2 interior door" % label)
	if door == null:
		await h.cleanup_extras()
		return
	var rid: int = door.room_a
	inter.set_door_open(door, false)
	var dpos: Vector2 = h.room_tile_center(inter, door.tiles[0])
	# A guard posted in the doorway (as crew walking through a door are when a breach happens).
	var crew := Character.new()
	crew.name = "DoorwayGuard"
	crew.setup("pirate", C.TEAM_PIRATE, v, dpos)
	crew.alive_crew = true
	var brain := CrewBrain.new()
	brain.name = "CrewBrain"
	brain.character = crew
	brain.is_guard = true
	brain.has_post = true
	brain.post_pos = dpos
	brain.post_face = 0.0
	brain.state = "guard"
	crew.add_child(brain)
	brain._rng.seed = 5151
	brain._perceive_accum = -0.1
	brain._detect_accum = -0.1
	h.extra_chars.append(crew)
	await h.t.step(3)
	# The door opens automatically for the occupant standing in it.
	inter.set_door_open(door, true)
	await h.t.step(2)
	var open_before: bool = door.open
	var walk_before: bool = inter.is_walkable(_tile_of(crew.interior_pos))
	var near_occ: bool = inter._occupant_near_door(door, 16.0)
	# Breach the room: blast doors close and lock.
	inter.breach_room(rid, (inter.rooms[rid] as Dictionary).get("center", Vector2.ZERO))
	await h.t.step(2)
	var tile_now := _tile_of(crew.interior_pos)
	var closed_on_crew: bool = (not door.open) and door.locked and (not inter.is_walkable(tile_now))
	print("   [%s] door open before=%s locked=%s occupant_near=%s | after breach: open=%s locked=%s crew pos=%s tile=%s walkable=%s solid=%s state=%s" % [
		label, str(open_before), str(door.locked), str(near_occ), str(door.open), str(door.locked), str(crew.interior_pos), str(tile_now), str(inter.is_walkable(tile_now)), str(inter.is_solid(tile_now)), brain.state])
	h.t.eq(near_occ, true, "%s: guard is within the door's occupant radius before the breach" % label)
	h.t.eq(closed_on_crew, false, "BUG %s: breach_room closes and locks the door on a crew member standing in the doorway (seed=5150 door open=%s locked=%s tile=%s walkable=%s)" % [label, str(door.open), str(door.locked), str(tile_now), str(inter.is_walkable(tile_now))])
	# Watch the guard for 3 s: a body sealed inside a closed door tile has no walkable tile to path from.
	var bad_frames := 0
	var moved := 0.0
	var p0: Vector2 = crew.interior_pos
	for i in 180:
		await h.t.step(1)
		if crew.alive and not inter.is_walkable(_tile_of(crew.interior_pos)):
			bad_frames += 1
	moved = crew.interior_pos.distance_to(p0)
	print("   [%s] guard after 3 s: state=%s pos=%s walkable=%s moved=%.2f px nonwalkable_frames=%d/180" % [label, brain.state, str(crew.interior_pos), str(inter.is_walkable(_tile_of(crew.interior_pos))), moved, bad_frames])
	h.t.eq(bad_frames, 0, "BUG %s: guard stays inside the closed door tile for %d of 180 frames (state=%s moved=%.2f px)" % [label, bad_frames, brain.state, moved])
	await h.cleanup_extras()

# --- destroy parts with crew inside ----------------------------------------------------------

func _case_part_destroy_with_crew_inside(spawn: Vector2) -> void:
	var label := "destroy part under crew"
	await h.fresh_player_ship(ExampleDesigns.starter_ship(), Transform2D(0.0, spawn))
	await h.t.step(2)
	(Game.crew as CrewSpawner)._rng.seed = 1234
	var g := await h.spawn_vessel(ExampleDesigns.gunship(), Transform2D(0.0, spawn + Vector2(420.0, 0.0)), C.TEAM_PIRATE, true)
	var spawner := Game.crew as CrewSpawner
	var crew: Array = spawner.crew_of(g)
	var inter: ShipInterior = g.get_interior()
	_seed_crew(crew, 123400)
	await h.t.step(3)
	h.t.gt(float(crew.size()), 0.0, "%s: gunship crewed (%d)" % [label, crew.size()])
	# Pick a living crew member standing on a floor tile owned by a part we can destroy.
	var victim: Character = null
	var part_uid := 0
	var victim_tile := Vector2i.ZERO
	for c_v: Variant in crew:
		var c: Character = c_v
		if not c.alive:
			continue
		var tile := _tile_of(c.interior_pos)
		var uid: int = inter.tile_owner_raw(tile)
		if uid != 0 and g.design.parts.has(uid):
			# Only pick a part whose destruction does not split off the whole rest of the ship in a
			# way that removes the crew's own character: any part is fine, the crew stays in the keeper.
			victim = c
			part_uid = uid
			victim_tile = tile
			break
	if victim == null:
		# No crew happens to stand on an owned floor tile: move one onto a room floor tile and retry.
		var c0: Character = crew[0]
		var pt: Vector2 = _random_room_point(inter, h.rng(1234))
		c0.set_vessel(g, pt)
		await h.t.step(1)
		var tile2 := _tile_of(c0.interior_pos)
		var uid2: int = inter.tile_owner_raw(tile2)
		if uid2 != 0 and g.design.parts.has(uid2):
			victim = c0
			part_uid = uid2
			victim_tile = tile2
	h.t.ok(victim != null and part_uid != 0, "%s: found a crew member standing on part %d tile %s" % [label, part_uid, str(victim_tile)])
	if victim == null or part_uid == 0:
		await h.cleanup_extras()
		return
	lost_events.clear()
	g.destroy_part(part_uid, "test")
	await h.t.step(4)
	var inter2: ShipInterior = g.get_interior()
	var tile_after := _tile_of(victim.interior_pos)
	var walkable_after: bool = inter2.is_walkable(tile_after)
	var in_bounds: bool = inter2._in_grid(tile_after)
	var lost_for_victim := false
	for e_v: Variant in lost_events:
		var e: Dictionary = e_v
		if e.get("occupant") == victim:
			lost_for_victim = true
	print("   [%s] destroyed part %d under crew: occupant_lost=%d (victim=%s) victim alive=%s pos=%s tile=%s in_bounds=%s walkable=%s interior_size=%s room=%d fragments=%d" % [
		label, part_uid, lost_events.size(), str(lost_for_victim), str(victim.alive), str(victim.interior_pos), str(tile_after), str(in_bounds), str(walkable_after), str(inter2.size), inter2.room_at(victim.interior_pos), inter2.props.size()])
	h.t.ok(lost_for_victim, "%s: occupant_lost is emitted for the crew member standing in the destroyed part" % label)
	h.t.ok(is_instance_valid(victim), "%s: victim character stays valid after the part is destroyed" % label)
	if is_instance_valid(victim) and victim.alive:
		h.t.eq(walkable_after, true, "BUG %s: crew member is left on a non-walkable/out-of-bounds tile after the part under them is destroyed (seed=1234 pos=%s tile=%s in_bounds=%s size=%s)" % [label, str(victim.interior_pos), str(tile_after), str(in_bounds), str(inter2.size)])
		# Watch the victim for 3 simulated seconds: an ejected/handled occupant would move (or be removed).
		var p0: Vector2 = victim.interior_pos
		for i in 180:
			await h.t.step(1)
		var moved_d: float = victim.interior_pos.distance_to(p0)
		var b: CrewBrain = _brain_of(victim)
		print("   [%s] victim after 3 s: moved=%.2f px state=%s pos=%s walkable=%s room=%d" % [label, moved_d, str(b.state if b != null else "?"), str(victim.interior_pos), str(inter2.is_walkable(_tile_of(victim.interior_pos))), inter2.room_at(victim.interior_pos)])
		if not walkable_after:
			h.t.eq(moved_d > 1.0, true, "BUG %s: stranded crew member never moves and stays stuck outside the walkable interior (moved %.2f px in 3 s, state %s)" % [label, moved_d, str(b.state if b != null else "?")])
	await h.cleanup_extras()

# --- kill every crew -> helm offers claim ----------------------------------------------------

func _case_kill_all_crew_helm_claim(spawn: Vector2) -> void:
	var label := "kill all crew -> claim"
	var p := h.player()
	await h.fresh_player_ship(ExampleDesigns.starter_ship(), Transform2D(0.0, spawn))
	var ch := await h.enter()
	if ch == null:
		return
	var e := await h.spawn_vessel(ExampleDesigns.starter_ship(), Transform2D(0.0, spawn + Vector2(420.0, 0.0)), C.TEAM_PIRATE, true)
	await h.t.step(3)
	var spawner := Game.crew as CrewSpawner
	var crew: Array = spawner.crew_of(e)
	var inter: ShipInterior = e.get_interior()
	h.t.gt(float(crew.size()), 0.0, "%s: enemy starter crewed by CrewSpawner (%d)" % [label, crew.size()])
	await h.place(ch, e, OnFootPlayer.helm_stand_spot(inter))
	await h.t.step(3)
	h.t.eq(p.prompt_text(), "Hold F: Sabotage helm", "%s: crewed enemy helm offers Sabotage (got '%s')" % [label, p.prompt_text()])
	# Kill every crew member: the prompt must switch to Claim.
	for c_v: Variant in crew:
		var c: Character = c_v
		if is_instance_valid(c):
			c.die("test")
	await h.t.step(4)
	h.t.eq(Hacking.has_hostile_crew(e), false, "%s: no living hostile crew left" % label)
	h.t.eq(p.prompt_text(), "Hold F: Claim vessel", "%s: helm offers Claim vessel after every crew member is dead (got '%s')" % [label, p.prompt_text()])
	claimed_ev.clear()
	Input.action_press("interact")
	await h.t.step(128)
	Input.action_release("interact")
	await h.t.step(2)
	h.t.eq(e.team, C.TEAM_PLAYER, "%s: vessel claimed" % label)
	h.t.eq(claimed_ev.size(), 1, "%s: vessel_claimed event emitted" % label)
	h.t.eq(p.prompt_text().find("Sit at helm") >= 0, true, "%s: claimed helm offers Sit at helm (got '%s')" % [label, p.prompt_text()])
	await h.check_invariants(label + " done")
	await h.cleanup_extras()
