extends RefCounted
## Breaker: determinism across two fresh worlds with the same inputs (attack 10).

const H := preload("res://tests/breaker/physics/helpers.gd")
const SCENARIO_SEEDS: Array[int] = [101, 202, 303]
const SCENARIO_FRAMES := 480

func _design_a() -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "DetA"
	d.next_uid = 1
	d.add_part("cockpit", Vector2i(0, 0), 0)
	d.add_part("thruster_m", Vector2i(0, 1), 0)
	d.add_part("hull", Vector2i(1, 0), 0)
	d.add_part("reactor_s", Vector2i(1, 1), 0)
	d.add_part("fuel_tank", Vector2i(1, 2), 0)
	d.add_part("hull", Vector2i(2, 0), 0) # bridge (burned during the scenario)
	d.add_part("armor", Vector2i(3, 0), 0)
	d.add_part("hull", Vector2i(3, 1), 0)
	d.add_part("hull", Vector2i(4, 1), 0)
	d.add_part("radiator", Vector2i(5, 1), 0)
	d.add_part("cargo_s", Vector2i(5, 2), 0)
	return d

func _design_b(prefix: int = 1000) -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "DetB"
	d.next_uid = prefix
	d.add_part("cockpit", Vector2i(1, 1), 0)
	d.add_part("thruster_m", Vector2i(0, 1), 0)
	d.add_part("reactor_s", Vector2i(1, 0), 0)
	d.add_part("radiator", Vector2i(1, 2), 0)
	d.add_part("fuel_tank", Vector2i(2, 0), 0)
	d.add_part("hull", Vector2i(2, 1), 0)
	d.add_part("hull", Vector2i(2, 2), 0)
	d.add_part("armor", Vector2i(3, 1), 0)
	d.add_part("armor", Vector2i(3, 0), 0)
	d.add_part("armor", Vector2i(3, 2), 0)
	return d

func _design_d() -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "DetD"
	d.next_uid = 2000
	d.add_part("cockpit", Vector2i(1, 0), 0)
	d.add_part("armor", Vector2i(2, 0), 0)
	d.add_part("armor", Vector2i(2, 1), 0)
	d.add_part("hull", Vector2i(0, 0), 0)
	return d

func _run_collision_only(t: TestCtx, seed_val: int) -> Dictionary:
	# Two ships collide head-on with no damage/burn/fire involvement.
	var w := Node2D.new()
	w.name = "DetCollide%d" % seed_val
	t.tree.root.add_child(w)
	Game.world = w
	var a := H.spawn(w, _design_b(1000), {"pos": Vector2(-220, 0), "rot": 0.0, "team": C.TEAM_PLAYER, "vel": Vector2(180, 0)})
	var b := H.spawn(w, _design_b(1500), {"pos": Vector2(220, 0), "rot": PI, "team": C.TEAM_MERIDIAN, "vel": Vector2(-180, 0)})
	var frames_snaps: Array = [_snapshot(w)]
	for f in 240:
		await t.step(1)
		frames_snaps.append(_snapshot(w))
	var snap := _snapshot(w)
	Game.world = null
	w.queue_free()
	await t.step(3)
	return {"final": snap, "frames": frames_snaps}

func _snapshot(w: Node) -> Dictionary:
	var vessels: Array = []
	for c: Node in w.get_children():
		if not (c is Vessel and is_instance_valid(c) and c.design != null and not c.is_queued_for_deletion()):
			continue
		var v := c as Vessel
		var uids: Array[int] = []
		for uid_v: Variant in v.design.parts:
			uids.append(int(uid_v))
		uids.sort()
		var key := ",".join(uids.map(func(x: int) -> String: return str(x)))
		var hp_list: Array = []
		for uid in uids:
			hp_list.append([uid, v.part_hp(uid)])
		vessels.append({
			"key": key,
			"pos": v.global_position,
			"rot": v.rotation,
			"vel": v.linear_velocity,
			"ang": v.angular_velocity,
			"hp": hp_list,
			"derelict": v.is_derelict,
		})
	vessels.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a["key"]) < str(b["key"]))
	return {"vessels": vessels}

func _run_scenario(t: TestCtx, seed_val: int, collect_frames: bool = true) -> Dictionary:
	var w := Node2D.new()
	w.name = "DetWorld%d" % seed_val
	t.tree.root.add_child(w)
	Game.world = w
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val
	# Schedule of inputs, toggled every 30 frames for A and B.
	var schedule: Array = []
	for i in 20:
		schedule.append({
			"thrust": Vector2.RIGHT.rotated(rng.randf_range(-PI, PI)) * rng.randf_range(0.0, 1.0),
			"turn": rng.randf_range(-1.0, 1.0),
			"boost": rng.randf() < 0.3,
			"brake": rng.randf() < 0.15,
		})
	# Static asteroid.
	var ast := StaticBody2D.new()
	ast.collision_layer = C.L_STATIC
	ast.collision_mask = C.L_VESSEL
	var cs := CollisionShape2D.new()
	var circle := CircleShape2D.new()
	circle.radius = 70.0
	cs.shape = circle
	ast.add_child(cs)
	w.add_child(ast)
	ast.global_position = Vector2(0, 300)
	# Ships.
	var a := H.spawn(w, _design_a(), {"pos": Vector2(-260, 0), "rot": 0.0, "team": C.TEAM_PLAYER, "vel": Vector2(110, 0)})
	var b := H.spawn(w, _design_b(), {"pos": Vector2(260, 0), "rot": PI, "team": C.TEAM_MERIDIAN, "vel": Vector2(-110, 0)})
	var d_ship := H.spawn(w, _design_d(), {"pos": Vector2(-760, 300), "rot": 0.0, "team": C.TEAM_PIRATE, "vel": Vector2(560, 0)})
	# Pilot on A.
	var pilot := Node.new()
	w.add_child(pilot)
	a.pilot = pilot
	# Deterministic damage: burn A's bridge at frame 30 (splits A around frame 120).
	var bridge_uid := a.design.part_at(Vector2i(2, 0))
	a.apply_burn(bridge_uid, 40.0, 3.0)
	# Also damage B at frame 150 if it still exists (non-volatile hull near front) to exercise damage during sim.
	var b_damaged := false
	var frames_snaps: Array = []
	if collect_frames:
		frames_snaps.append(_snapshot(w))
	for f in SCENARIO_FRAMES:
		if f % 30 == 0 and f / 30 < schedule.size():
			var s: Dictionary = schedule[f / 30]
			for vv: Vessel in [a, b]:
				if is_instance_valid(vv):
					vv.control["thrust"] = s["thrust"]
					vv.control["turn"] = s["turn"]
					vv.control["boost"] = s["boost"]
					vv.control["brake"] = s["brake"]
		if f == 150 and not b_damaged and is_instance_valid(b):
			b_damaged = true
			for uid_v: Variant in b.design.parts:
				if str(b.design.parts[uid_v]["def"]) == "hull":
					b.apply_burn(int(uid_v), 35.0, 2.5)
					break
		await t.step(1)
		if collect_frames:
			frames_snaps.append(_snapshot(w))
	var snap := _snapshot(w)
	# Free world and wait until everything is gone.
	Game.world = null
	w.queue_free()
	await t.step(3)
	return {"final": snap, "frames": frames_snaps}

func _run_flight_only(t: TestCtx, seed_val: int) -> Dictionary:
	# Single ship, no collisions or damage: isolates physics/input determinism from collision chaos.
	var w := Node2D.new()
	w.name = "DetFlight%d" % seed_val
	t.tree.root.add_child(w)
	Game.world = w
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val
	var v := H.spawn(w, _design_b(), {"pos": Vector2(0, 0), "rot": 0.4, "team": C.TEAM_PLAYER})
	await t.step(1)
	for f in 240:
		if f % 30 == 0:
			v.control["thrust"] = Vector2.RIGHT.rotated(rng.randf_range(-PI, PI)) * rng.randf_range(0.0, 1.0)
			v.control["turn"] = rng.randf_range(-1.0, 1.0)
			v.control["boost"] = rng.randf() < 0.3
			v.control["brake"] = rng.randf() < 0.15
		await t.step(1)
	var snap := _snapshot(w)
	Game.world = null
	w.queue_free()
	await t.step(3)
	return snap

func _compare_snaps(a: Dictionary, b: Dictionary) -> String:
	var va: Array = a["vessels"]
	var vb: Array = b["vessels"]
	if va.size() != vb.size():
		return "vessel count %d vs %d" % [va.size(), vb.size()]
	for i in va.size():
		var x: Dictionary = va[i]
		var y: Dictionary = vb[i]
		if str(x["key"]) != str(y["key"]):
			return "vessel[%d] part uids %s vs %s" % [i, str(x["key"]), str(y["key"])]
		if x["pos"] != y["pos"]:
			return "vessel[%d] pos %s vs %s" % [i, str(x["pos"]), str(y["pos"])]
		if x["rot"] != y["rot"]:
			return "vessel[%d] rot %.17g vs %.17g" % [i, float(x["rot"]), float(y["rot"])]
		if x["vel"] != y["vel"]:
			return "vessel[%d] vel %s vs %s" % [i, str(x["vel"]), str(y["vel"])]
		if x["ang"] != y["ang"]:
			return "vessel[%d] ang %.17g vs %.17g" % [i, float(x["ang"]), float(y["ang"])]
		if bool(x["derelict"]) != bool(y["derelict"]):
			return "vessel[%d] derelict %s vs %s" % [i, str(x["derelict"]), str(y["derelict"])]
		var hpa: Array = x["hp"]
		var hpb: Array = y["hp"]
		if hpa.size() != hpb.size():
			return "vessel[%d] hp count %d vs %d" % [i, hpa.size(), hpb.size()]
		for j in hpa.size():
			if int(hpa[j][0]) != int(hpb[j][0]):
				return "vessel[%d] hp uid %d vs %d" % [i, int(hpa[j][0]), int(hpb[j][0])]
			if float(hpa[j][1]) != float(hpb[j][1]):
				return "vessel[%d] uid %d hp %.17g vs %.17g" % [i, int(hpa[j][0]), float(hpa[j][1]), float(hpb[j][1])]
	return ""

func run(t: TestCtx) -> void:
	await t.step(1)
	Game.mode = C.GAME_NORMAL
	var orig_assist: Variant = Settings.get_value("flight_assist")
	Settings.set_value("flight_assist", true, false)
	# Collision-only control: two ships collide head-on with no fire/damage scripts.
	var col1 := await _run_collision_only(t, 7001)
	var col2 := await _run_collision_only(t, 7001)
	var col_f1: Array = col1["frames"]
	var col_f2: Array = col2["frames"]
	var col_first := -1
	var col_msg := ""
	for i in mini(col_f1.size(), col_f2.size()):
		var cd := _compare_snaps(col_f1[i], col_f2[i])
		if cd != "":
			col_first = i
			col_msg = cd
			break
	var col_diff := _compare_snaps(col1["final"], col2["final"])
	print("   [determinism] collision-only seed=7001 first_mismatch_frame=%d (%s) final_diff='%s'" % [col_first, col_msg, col_diff])
	t.eq(col_diff, "", "determinism collision-only seed=7001: two fresh runs end bit-identical (first mismatch frame %d: %s)" % [col_first, (col_msg if col_msg != "" else "none")])
	# Flight-only control: a single moving ship with no contacts.
	var flight1 := await _run_flight_only(t, 9001)
	var flight2 := await _run_flight_only(t, 9001)
	var flight_diff := _compare_snaps(flight1, flight2)
	print("   [determinism] flight-only seed=9001 diff='%s'" % flight_diff)
	t.eq(flight_diff, "", "determinism flight-only seed=9001: two fresh runs end bit-identical%s" % ("" if flight_diff == "" else " first diff: " + flight_diff))
	for seed_val in SCENARIO_SEEDS:
		var run1 := await _run_scenario(t, seed_val)
		var run2 := await _run_scenario(t, seed_val)
		var snap1: Dictionary = run1["final"]
		var snap2: Dictionary = run2["final"]
		var frames1: Array = run1["frames"]
		var frames2: Array = run2["frames"]
		var first_frame_diff := -1
		var first_frame_msg := ""
		for i in mini(frames1.size(), frames2.size()):
			var fd := _compare_snaps(frames1[i], frames2[i])
			if fd != "":
				first_frame_diff = i
				first_frame_msg = fd
				break
		var diff := _compare_snaps(snap1, snap2)
		var vessels1: int = (snap1["vessels"] as Array).size()
		print("   [determinism] seed=%d vessels=%d first_mismatch_frame=%d (%s) final_diff='%s'" % [seed_val, vessels1, first_frame_diff, first_frame_msg, diff])
		t.eq(diff, "", "determinism seed=%d: two fresh runs end bit-identical (%d vessels, %d parts; first mismatch frame %d: %s)%s" % [seed_val, vessels1, _count_parts(snap1), first_frame_diff, first_frame_msg, ("" if diff == "" else " final diff: " + diff)])
	Settings.set_value("flight_assist", orig_assist, false)

func _count_parts(snap: Dictionary) -> int:
	var n := 0
	for v: Dictionary in (snap["vessels"] as Array):
		n += (v["hp"] as Array).size()
	return n
