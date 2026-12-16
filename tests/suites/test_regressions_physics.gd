extends RefCounted
## Regression tests for the Milestone 1 physics breaker report (tests/reports/physics.md).
## Each test names the bug id it guards.

func _world(t: TestCtx) -> Node2D:
	var w := Node2D.new()
	t.tree.root.add_child(w)
	Game.world = w
	return w

func _free_world(t: TestCtx, w: Node) -> void:
	if w != null and is_instance_valid(w):
		w.queue_free()
		await t.step(2)

func _leader_design() -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "DockLeader"
	d.add_part("thruster_m", Vector2i(0, 0), 0)
	d.add_part("hull", Vector2i(1, 0), 0)
	d.add_part("cockpit", Vector2i(2, 0), 0)
	d.add_part("docking_clamp", Vector2i(3, 0), 0)
	d.add_part("reactor_s", Vector2i(1, 1), 0)
	d.add_part("radiator", Vector2i(2, 1), 0)
	d.add_part("fuel_tank", Vector2i(3, 1), 0)
	return d

func _target_design() -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "DockTargetLine"
	d.add_part("hull", Vector2i(4, 0), 0)
	d.add_part("hull", Vector2i(5, 0), 0)
	d.add_part("cockpit", Vector2i(6, 0), 0)
	return d

func _spawn(w: Node, d: ShipDesign, opts: Dictionary) -> Vessel:
	var v := Vessel.new()
	w.add_child(v)
	v.setup(d, opts)
	return v

func run(t: TestCtx) -> void:
	await t.step(1)
	await _test_b01_mutual_dock(t)
	await _test_b06_clamp_loss_releases(t)
	await _test_b07_inactive_clamp(t)
	await _test_b05_candidate_pose_agrees(t)
	await _test_b11_draw_power_nan(t)
	await _test_b12_channel_types(t)
	await _test_b10_reactor_chain(t)
	await _test_b08_overheat_split(t)

# Bphysics-01: a follower cannot take on targets; mutual dock_to never forms a cycle.
func _test_b01_mutual_dock(t: TestCtx) -> void:
	var w := _world(t)
	var a := _spawn(w, _leader_design(), {"pos": Vector2(0, 0), "team": C.TEAM_PLAYER})
	# The target carries its own clamp at the far end so it could try to dock back.
	var bd := _target_design()
	bd.add_part("docking_clamp", Vector2i(7, 0), 0)
	var b := _spawn(w, bd, {"xform": a.global_transform, "team": C.TEAM_MERIDIAN})
	await t.step(1)
	var c1 := a.can_dock(b)
	t.ok(c1["ok"], "Bphysics-01: first dock check ok (%s)" % str(c1["reason"]))
	a.dock_to(b, int(c1["clamp_uid"]), c1["cell"], c1["side"])
	t.eq(b.docked_to, a, "Bphysics-01: b docked to a")
	# b (a follower) tries to dock a onto itself.
	var b_clamp := b.design.part_at(Vector2i(7, 0))
	b.dock_to(a, b_clamp, Vector2i.ZERO, 0)
	t.eq(a.docked_to, null, "Bphysics-01: follower cannot take on its leader (no cycle)")
	t.eq(b.docked_to, a, "Bphysics-01: link unchanged")
	await t.step(3)
	t.eq(a.docked_to, null, "Bphysics-01: still no cycle after stepping")
	t.eq(b.docked_to, a, "Bphysics-01: b still follows a after stepping")
	a.undock()
	t.eq(b.docked_to, null, "Bphysics-01: undock clears the link")
	await _free_world(t, w)

# Bphysics-06: losing the clamp (directly or through a reactor blast) releases the follower.
func _test_b06_clamp_loss_releases(t: TestCtx) -> void:
	var w := _world(t)
	# reactor_s at (2,0) sits right next to the clamp at (3,0).
	var ad := ShipDesign.new()
	ad.name = "FragileDocker"
	ad.add_part("cockpit", Vector2i(0, 0), 0)
	ad.add_part("thruster_m", Vector2i(1, 0), 0)
	ad.add_part("reactor_s", Vector2i(2, 0), 0)
	ad.add_part("docking_clamp", Vector2i(3, 0), 0)
	var a := _spawn(w, ad, {"pos": Vector2(0, 0), "team": C.TEAM_PLAYER})
	var b := _spawn(w, _target_design(), {"xform": a.global_transform, "team": C.TEAM_MERIDIAN})
	await t.step(1)
	var cc := a.can_dock(b)
	t.ok(cc["ok"], "Bphysics-06: pair aligned (%s)" % str(cc["reason"]))
	a.dock_to(b, int(cc["clamp_uid"]), cc["cell"], cc["side"])
	t.eq(b.docked_to, a, "Bphysics-06: docked before the blast")
	var reactor_uid := a.design.part_at(Vector2i(2, 0))
	# Weaken the clamp so the neighbouring reactor blast destroys it.
	var clamp_uid := int(cc["clamp_uid"])
	a.hp[clamp_uid] = 10.0
	a.destroy_part(reactor_uid, "test")
	await t.step(3)
	t.ok(not a.design.parts.has(clamp_uid), "Bphysics-06: clamp destroyed by the blast")
	t.eq(b.docked_to, null, "Bphysics-06: destroying the clamp releases the docked target")
	t.eq(b.freeze, false, "Bphysics-06: released target is not left frozen")
	t.eq(a._docked_targets.size(), 0, "Bphysics-06: leader holds no stale target")
	await _free_world(t, w)

# Bphysics-07: dock_to refuses EMP-disabled or channel-gated clamps.
func _test_b07_inactive_clamp(t: TestCtx) -> void:
	var w := _world(t)
	var a := _spawn(w, _leader_design(), {"pos": Vector2(0, 0), "team": C.TEAM_PLAYER})
	var b := _spawn(w, _target_design(), {"xform": a.global_transform, "team": C.TEAM_MERIDIAN})
	await t.step(1)
	var clamp_uid := a.design.part_at(Vector2i(3, 0))
	a.damage_part(clamp_uid, 1.0, "emp", a.global_position, Vector2.ZERO, null)
	a.dock_to(b, clamp_uid, Vector2i(4, 0), 2)
	t.eq(b.docked_to, null, "Bphysics-07: EMP-disabled clamp cannot dock")
	t.eq(b.freeze, false, "Bphysics-07: target not frozen by a refused dock")
	# Channel-gated clamp with an undriven channel.
	a.set_disabled(clamp_uid, 0.0)
	var gate_design := _leader_design()
	gate_design.parts[gate_design.part_at(Vector2i(3, 0))]["channel"] = "dock_gate"
	var c := _spawn(w, gate_design, {"pos": Vector2(4000, 0), "team": C.TEAM_PLAYER})
	var d := _spawn(w, _target_design(), {"xform": c.global_transform, "team": C.TEAM_MERIDIAN})
	await t.step(1)
	var cc2 := c.can_dock(d)
	t.eq(cc2["ok"], false, "Bphysics-07: gated clamp fails can_dock")
	c.dock_to(d, c.design.part_at(Vector2i(3, 0)), Vector2i(4, 0), 2)
	t.eq(d.docked_to, null, "Bphysics-07: channel-gated clamp cannot dock")
	t.eq(d.freeze, false, "Bphysics-07: target not frozen by a gated clamp")
	await _free_world(t, w)

# Bphysics-05: whenever dock_candidate says ok, moving to its pose makes can_dock agree.
func _test_b05_candidate_pose_agrees(t: TestCtx) -> void:
	var w := _world(t)
	var rng := RandomNumberGenerator.new()
	rng.seed = 24680
	var a := _spawn(w, _leader_design(), {"pos": Vector2(0, 0), "team": C.TEAM_PLAYER})
	var b := _spawn(w, _target_design(), {"pos": Vector2(9000, 9000), "team": C.TEAM_MERIDIAN})
	var ok_count := 0
	var bad := 0
	for i in 80:
		var a_rot := rng.randf_range(-PI, PI)
		var a_pos := Vector2(rng.randf_range(-400, 400), rng.randf_range(-400, 400))
		a.global_transform = Transform2D(a_rot, a_pos)
		a.linear_velocity = Vector2.ZERO
		a.angular_velocity = 0.0
		var b_rot := a_rot + rng.randf_range(-0.5, 0.5)
		var offset := Vector2(rng.randf_range(-34.0, 34.0), rng.randf_range(-34.0, 34.0))
		var mouth_world: Vector2 = a.global_transform * Vector2(4.0 * 32.0 + 16.0, 16.0)
		var b_origin: Vector2 = mouth_world + offset - Transform2D(b_rot, Vector2.ZERO) * Vector2(4.0 * 32.0 + 16.0, 16.0)
		b.global_transform = Transform2D(b_rot, b_origin)
		var cd := a.dock_candidate(b)
		if not bool(cd.get("ok", false)):
			continue
		ok_count += 1
		a.global_transform = cd["pose"]
		if not bool(a.can_dock(b).get("ok", false)):
			bad += 1
	t.gt(float(ok_count), 10.0, "Bphysics-05: dock_candidate finds poses")
	t.eq(bad, 0, "Bphysics-05: every dock_candidate pose passes can_dock")
	await _free_world(t, w)

# Bphysics-11: draw_power with NaN is a harmless no-op.
func _test_b11_draw_power_nan(t: TestCtx) -> void:
	var w := _world(t)
	var v := _spawn(w, ExampleDesigns.starter_ship(), {"pos": Vector2.ZERO, "team": C.TEAM_PLAYER})
	v.energy = 25.0
	var got := v.draw_power(NAN)
	t.ok(is_finite(got) and got >= 0.0 and got <= 1.0, "Bphysics-11: draw_power(NaN) returns a finite fraction")
	t.approx(v.energy, 25.0, 0.0001, "Bphysics-11: draw_power(NaN) leaves energy untouched")
	await _free_world(t, w)

# Bphysics-12: a malformed part channel is ignored (part stays enabled).
func _test_b12_channel_types(t: TestCtx) -> void:
	var d := _leader_design()
	d.parts[d.part_at(Vector2i(0, 0))]["channel"] = 123
	d.parts[d.part_at(Vector2i(2, 0))]["channel"] = ["weird"]
	var w := _world(t)
	var v := _spawn(w, d, {"pos": Vector2.ZERO, "team": C.TEAM_PLAYER})
	t.eq(str(v.design.parts[v.design.part_at(Vector2i(0, 0))]["channel"]), "", "Bphysics-12: numeric channel dropped on clone")
	t.eq(str(v.design.parts[v.design.part_at(Vector2i(2, 0))]["channel"]), "", "Bphysics-12: array channel dropped on clone")
	v.control["thrust"] = Vector2(1, 0)
	await t.step(30)
	t.gt(v.linear_velocity.x, 10.0, "Bphysics-12: ship with malformed channels still thrusts")
	await _free_world(t, w)

# Bphysics-10: a fresh block of reactors chain-detonates from one destroyed reactor.
func _test_b10_reactor_chain(t: TestCtx) -> void:
	var d := ShipDesign.new()
	d.name = "ReactorBlock"
	for y in 10:
		for x in 5:
			d.add_part("reactor_s", Vector2i(x, y), 0)
	var w := _world(t)
	var v := _spawn(w, d, {"pos": Vector2.ZERO, "team": C.TEAM_PLAYER})
	await t.step(1)
	var first := int(v.design.parts.keys()[0])
	v.destroy_part(first, "test")
	var remaining := 0
	for n: Node in w.get_children():
		if n is Vessel and not n.is_queued_for_deletion():
			var fv := n as Vessel
			if fv.design != null:
				for uid_v: Variant in fv.design.parts:
					if float(fv.hp.get(int(uid_v), 0.0)) > 0.0:
						remaining += 1
	t.eq(remaining, 0, "Bphysics-10: all 50 reactors chain-detonate from one loss")
	await t.step(2)
	await _free_world(t, w)

# Bphysics-08: simultaneous overheat deaths across a split leave no 0-hp parts behind.
func _test_b08_overheat_split(t: TestCtx) -> void:
	var d := ShipDesign.new()
	d.name = "OverheatRow"
	var parts := ["reactor_s", "thruster_m", "cockpit", "hull", "hull", "hull", "reactor_s"]
	for i in parts.size():
		d.add_part(parts[i], Vector2i(i, 0), 0)
	var w := _world(t)
	var v := _spawn(w, d, {"pos": Vector2.ZERO, "team": C.TEAM_PLAYER})
	await t.step(1)
	for i in parts.size():
		if parts[i] == "hull":
			v.hp[d.part_at(Vector2i(i, 0))] = 0.0001
		else:
			v.hp[d.part_at(Vector2i(i, 0))] = 50.0
	v.heat = 500.0
	await t.step(6)
	var lingering := 0
	for n: Node in w.get_children():
		if n is Vessel and not n.is_queued_for_deletion():
			var fv := n as Vessel
			if fv.design == null:
				continue
			for uid_v: Variant in fv.design.parts:
				if float(fv.hp.get(int(uid_v), 0.0)) <= 0.0:
					lingering += 1
	t.eq(lingering, 0, "Bphysics-08: no 0-hp part lingers in any vessel after a split (incl. fragments)")
	await _free_world(t, w)
