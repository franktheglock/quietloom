extends RefCounted
## Breaker: volatile reactor chains, docking link release on reactor/clamp loss, and
## simultaneous overheat deaths while splitting. Attack 3 of the physics brief plus extras.

const H := preload("res://tests/breaker/physics/helpers.gd")
const SEED := 77123

func _count_parts(w: Node) -> Dictionary:
	var total := 0
	var vessels := 0
	var dead_in_design := 0
	for c: Node in w.get_children():
		if c is Vessel and is_instance_valid(c) and c.design != null and not c.is_queued_for_deletion():
			vessels += 1
			total += c.design.part_count()
			for uid_v: Variant in c.design.parts:
				if float(c.hp.get(int(uid_v), 0.0)) <= 0.0:
					dead_in_design += 1
	return {"vessels": vessels, "parts": total, "dead_in_design": dead_in_design}

func _reactor_block(d: ShipDesign, count: int, cols: int, origin: Vector2i = Vector2i.ZERO) -> void:
	for i in count:
		var x := origin.x + (i % cols)
		var y := origin.y + (i / cols)
		d.add_part("reactor_s", Vector2i(x, y), 0)

func _fresh_chain_case(t: TestCtx, w: Node, start_cell: Vector2i) -> void:
	var label := "volatile fresh 50 reactors start=%s seed=%d" % [str(start_cell), SEED]
	var d := ShipDesign.new()
	d.name = "ReactorBlockFresh"
	_reactor_block(d, 50, 5)
	var v := H.spawn(w, d, {"pos": Vector2(0, 0), "team": C.TEAM_PIRATE})
	await t.step(2)
	var start_uid := v.design.part_at(start_cell)
	t.gt(float(start_uid), 0.0, "%s: start reactor exists" % label)
	v.destroy_part(start_uid, "breaker")
	for i in 10:
		await t.step(1)
	var counts := _count_parts(w)
	t.eq(int(counts["parts"]), 0, "%s: all 50 reactors detonate within a few frames (remaining parts=%d, vessels=%d)" % [label, int(counts["parts"]), int(counts["vessels"])])
	for c: Node in w.get_children():
		if c is Vessel and is_instance_valid(c) and c.design != null:
			c.queue_free()
	await t.step(2)

func _weak_chain_case(t: TestCtx, w: Node, start_cell: Vector2i) -> void:
	var label := "volatile weakened 50 reactors start=%s seed=%d" % [str(start_cell), SEED]
	var d := ShipDesign.new()
	d.name = "ReactorBlockWeak"
	_reactor_block(d, 50, 5)
	var hp_opts: Dictionary = {}
	for uid_v: Variant in d.parts:
		hp_opts[int(uid_v)] = 50.0
	var v := H.spawn(w, d, {"pos": Vector2(0, 0), "team": C.TEAM_PIRATE, "hp": hp_opts})
	await t.step(2)
	var start_uid := v.design.part_at(start_cell)
	v.destroy_part(start_uid, "breaker")
	for i in 10:
		await t.step(1)
	var counts := _count_parts(w)
	t.eq(int(counts["parts"]), 0, "%s: all weakened reactors detonate (remaining parts=%d, vessels=%d)" % [label, int(counts["parts"]), int(counts["vessels"])])
	for c: Node in w.get_children():
		if c is Vessel and is_instance_valid(c) and c.design != null:
			c.queue_free()
	await t.step(2)

func _chain_with_lobes(t: TestCtx, w: Node) -> void:
	# 50 weakened reactors plus attached cockpit and drone-core lobes that must survive as fragments.
	var label := "volatile chain with cockpit+drone fragments seed=%d" % SEED
	var d := ShipDesign.new()
	d.name = "ReactorBlockLobes"
	_reactor_block(d, 50, 5) # occupies (0..4, 0..9)
	d.add_part("armor", Vector2i(5, 0), 0)
	d.add_part("cockpit", Vector2i(6, 0), 0)
	d.add_part("armor", Vector2i(-1, 9), 0)
	d.add_part("drone_core", Vector2i(-2, 9), 0)
	var hp_opts: Dictionary = {}
	for uid_v: Variant in d.parts:
		var def_id := str(d.parts[uid_v]["def"])
		if def_id == "reactor_s":
			hp_opts[int(uid_v)] = 50.0
	var initial_lobe_uids: Array[int] = []
	for uid_v2: Variant in d.parts:
		var def_id2 := str(d.parts[uid_v2]["def"])
		if def_id2 != "reactor_s":
			initial_lobe_uids.append(int(uid_v2))
	var v := H.spawn(w, d, {"pos": Vector2(0, 0), "team": C.TEAM_PIRATE, "hp": hp_opts})
	await t.step(2)
	var start_uid := v.design.part_at(Vector2i(2, 5))
	v.destroy_part(start_uid, "breaker")
	for i in 12:
		await t.step(1)
	# Reactors should be gone; lobe uids survive exactly once (except armour adjacent to reactors may take blast).
	var seen: Dictionary = {}
	var dup := false
	var reactor_left := 0
	for c: Node in w.get_children():
		if not (c is Vessel and is_instance_valid(c) and c.design != null and not c.is_queued_for_deletion()):
			continue
		var vv := c as Vessel
		for uid_v3: Variant in vv.design.parts:
			var uid3 := int(uid_v3)
			if seen.has(uid3):
				dup = true
			seen[uid3] = vv
			if str(vv.design.parts[uid_v3]["def"]) == "reactor_s":
				reactor_left += 1
	t.eq(reactor_left, 0, "%s: no reactors remain" % label)
	t.ok(not dup, "%s: no duplicate parts across fragments" % label)
	# Cockpit and drone-core lobe parts must exist (armour adjacent to reactors takes 60 blast and survives at 180).
	var missing: Array[int] = []
	for uid4: int in initial_lobe_uids:
		if not seen.has(uid4):
			missing.append(uid4)
	t.ok(missing.is_empty(), "%s: non-reactor lobe parts survive in fragments (missing=%s)" % [label, str(missing)])
	# Check derelict flag: fragment with drone core must be active, cockpit-only fragment is a derelict unless drone core shares its vessel.
	var drone_ok := false
	var cockpit_vessel: Vessel = null
	var drone_vessel: Vessel = null
	for uid5: int in initial_lobe_uids:
		if not seen.has(uid5):
			continue
		var vv5: Vessel = seen[uid5]
		var def_id5 := str(vv5.design.parts[uid5]["def"])
		if def_id5 == "drone_core":
			drone_vessel = vv5
		elif def_id5 == "cockpit":
			cockpit_vessel = vv5
	if drone_vessel != null:
		drone_ok = not drone_vessel.is_derelict
	t.ok(drone_ok, "%s: fragment holding the drone core is not derelict" % label)
	if cockpit_vessel != null:
		if is_instance_valid(v) and cockpit_vessel == v:
			# The original vessel identity keeps the pilot core and stays active.
			t.ok(not cockpit_vessel.is_derelict, "%s: original vessel keeping the pilot cockpit stays active" % label)
		else:
			t.ok(cockpit_vessel.is_derelict, "%s: detached cockpit-only fragment is a derelict (derelict=%s)" % [label, str(cockpit_vessel.is_derelict)])
	for c2: Node in w.get_children():
		if c2 is Vessel and is_instance_valid(c2) and c2.design != null:
			c2.queue_free()
	await t.step(2)

func _reactor_next_to_dock(t: TestCtx, w: Node) -> void:
	var label := "reactor next to docking clamp seed=%d" % SEED
	var ad := ShipDesign.new()
	ad.add_part("cockpit", Vector2i(0, 0), 0)
	ad.add_part("hull", Vector2i(1, 0), 0)
	ad.add_part("reactor_s", Vector2i(2, 0), 0)
	ad.add_part("docking_clamp", Vector2i(3, 0), 0)
	ad.add_part("thruster_m", Vector2i(0, 1), 0)
	ad.add_part("radiator", Vector2i(1, 1), 0)
	ad.add_part("fuel_tank", Vector2i(2, 1), 0)
	ad.add_part("hull", Vector2i(3, 1), 0)
	var bd := ShipDesign.new()
	bd.add_part("hull", Vector2i(4, 0), 0)
	bd.add_part("hull", Vector2i(5, 0), 0)
	bd.add_part("cockpit", Vector2i(6, 0), 0)
	var a := H.spawn(w, ad, {"pos": Vector2(300, 400), "team": C.TEAM_PLAYER})
	var b := H.spawn(w, bd, {"xform": a.global_transform, "team": C.TEAM_MERIDIAN})
	await t.step(1)
	var cc := a.can_dock(b)
	t.eq(cc["ok"], true, "%s: pair can dock (%s)" % [label, str(cc["reason"])])
	var clamp_uid := int(cc.get("clamp_uid", 0))
	var reactor_uid := a.design.part_at(Vector2i(2, 0))
	# Pre-damage the clamp so the reactor blast destroys it (clamp hp 90, blast 60).
	a.hp[clamp_uid] = 30.0
	a.dock_to(b, clamp_uid, cc["cell"], cc["side"])
	t.eq(b.docked_to, a, "%s: docked" % label)
	t.eq(b.freeze, true, "%s: docked target frozen" % label)
	a.destroy_part(reactor_uid, "breaker")
	for i in 4:
		await t.step(1)
	var clamp_gone := true
	for c: Node in w.get_children():
		if c is Vessel and is_instance_valid(c) and c.design != null and c.design.parts.has(clamp_uid):
			clamp_gone = false
	t.ok(clamp_gone, "%s: blast destroyed the docking clamp next to the reactor" % label)
	if is_instance_valid(b):
		t.eq(b.docked_to, null, "%s: destroying the clamp/link releases the docked target (docked_to=%s)" % [label, str(b.docked_to)])
		t.eq(b.freeze, false, "%s: released target is not left frozen forever (freeze=%s)" % [label, str(b.freeze)])
	t.eq(a._docked_targets.size(), 0, "%s: leader has no dangling docked targets (count=%d)" % [label, a._docked_targets.size()])
	a.undock()
	for c2: Node in w.get_children():
		if c2 is Vessel and is_instance_valid(c2) and c2.design != null:
			c2.queue_free()
	await t.step(2)

func _overheat_multi_death_split(t: TestCtx, w: Node) -> void:
	var label := "overheat simultaneous deaths across a split seed=%d" % SEED
	var d := ShipDesign.new()
	d.name = "OverheatSplit"
	# reactor_s at 0 and 6, cockpit 2, three hulls at 3 (bridge), 4, 5 with equal hp that die on the same overheat tick.
	d.add_part("reactor_s", Vector2i(0, 0), 0)
	d.add_part("thruster_m", Vector2i(1, 0), 0)
	d.add_part("cockpit", Vector2i(2, 0), 0)
	var bridge := d.add_part("hull", Vector2i(3, 0), 0)
	var lobe1 := d.add_part("hull", Vector2i(4, 0), 0)
	var lobe2 := d.add_part("hull", Vector2i(5, 0), 0)
	d.add_part("reactor_s", Vector2i(6, 0), 0)
	var v := H.spawn(w, d, {"pos": Vector2(0, 0), "team": C.TEAM_PIRATE})
	await t.step(1)
	for uid_v: Variant in v.design.parts:
		v.hp[int(uid_v)] = 100.0
	v.hp[bridge] = 0.001
	v.hp[lobe1] = 0.001
	v.hp[lobe2] = 0.001
	v.heat = 500.0
	for i in 4:
		await t.step(1)
	var dead_parts := 0
	for c: Node in w.get_children():
		if c is Vessel and is_instance_valid(c) and c.design != null and not c.is_queued_for_deletion():
			var vv := c as Vessel
			for uid_v2: Variant in vv.design.parts:
				if float(vv.hp.get(int(uid_v2), 0.0)) <= 0.0:
					dead_parts += 1
					print("   [overheat-split] vessel keeps dead part uid=%d def=%s hp=%s" % [int(uid_v2), str(vv.design.parts[uid_v2]["def"]), str(vv.hp.get(int(uid_v2), 0.0))])
	t.eq(dead_parts, 0, "%s: no vessel design keeps a part whose hp reached 0 (dead parts lingering=%d)" % [label, dead_parts])
	for c2: Node in w.get_children():
		if c2 is Vessel and is_instance_valid(c2) and c2.design != null:
			c2.queue_free()
	await t.step(2)

func run(t: TestCtx) -> void:
	await t.step(1)
	var w := await H.make_world(t, "VolatileWorld")
	# Fresh reactors per the brief.
	await _fresh_chain_case(t, w, Vector2i(0, 0))
	await _fresh_chain_case(t, w, Vector2i(2, 5))
	# Forced chains (pre-damaged so one 60 blast kills the next reactor).
	await _weak_chain_case(t, w, Vector2i(0, 0))
	await _weak_chain_case(t, w, Vector2i(2, 5))
	await _weak_chain_case(t, w, Vector2i(4, 9))
	await _chain_with_lobes(t, w)
	await _reactor_next_to_dock(t, w)
	await _overheat_multi_death_split(t, w)
	await H.free_world(t, w)
