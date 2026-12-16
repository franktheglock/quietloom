extends RefCounted
## Breaker: docking candidate/pose agreement, rigid follow, link lifecycle and abuse.
## Attack 9 of the physics brief.

const H := preload("res://tests/breaker/physics/helpers.gd")
const SEED := 24680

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

func _target_design(variant: int = 0) -> ShipDesign:
	var d := ShipDesign.new()
	if variant == 0:
		d.name = "DockTargetLine"
		d.add_part("hull", Vector2i(4, 0), 0)
		d.add_part("hull", Vector2i(5, 0), 0)
		d.add_part("cockpit", Vector2i(6, 0), 0)
	else:
		d.name = "DockTargetBlock"
		d.add_part("hull", Vector2i(4, 0), 0)
		d.add_part("hull", Vector2i(5, 0), 0)
		d.add_part("hull", Vector2i(4, 1), 0)
		d.add_part("hull", Vector2i(5, 1), 0)
		d.add_part("cockpit", Vector2i(6, 0), 0)
	return d

func _targets_of(v: Vessel) -> Array[Vessel]:
	var out: Array[Vessel] = []
	if v == null or not is_instance_valid(v):
		return out
	for t: Vessel in v._docked_targets:
		if t != null and is_instance_valid(t):
			out.append(t)
	return out

func _check_no_dangling(t: TestCtx, label: String, vessels: Array) -> void:
	for c_v: Variant in vessels:
		if not is_instance_valid(c_v):
			continue
		var v: Vessel = c_v
		var list_ok := true
		for t_v: Variant in v._docked_targets:
			if t_v == null or not is_instance_valid(t_v):
				list_ok = false
			elif (t_v as Vessel).docked_to != v:
				list_ok = false
		t.ok(list_ok, "%s: %s._docked_targets has no null/freed/mismatched entries" % [label, v.name])
		if v.docked_to != null:
			t.ok(is_instance_valid(v.docked_to) and v._docked_targets.has(v.docked_to), "%s: %s.docked_to back-reference is valid" % [label, v.name])

# --- random candidate poses ----------------------------------------------------------------

func _attack_candidate_poses(t: TestCtx, w: Node) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED
	var a := H.spawn(w, _leader_design(), {"pos": Vector2(0, 0), "team": C.TEAM_PLAYER})
	var b := H.spawn(w, _target_design(0), {"pos": Vector2(9000, 9000), "team": C.TEAM_MERIDIAN})
	for variant in 2:
		var bd := _target_design(variant)
		b.setup(bd, {"pos": Vector2(9000, 9000), "team": C.TEAM_MERIDIAN})
		var ok_count := 0
		var disagree := 0
		var first_bad := ""
		for i in 150:
			var a_rot := rng.randf_range(-PI, PI)
			var a_pos := Vector2(rng.randf_range(-500, 500), rng.randf_range(-500, 500))
			a.global_transform = Transform2D(a_rot, a_pos)
			a.linear_velocity = Vector2.ZERO
			a.angular_velocity = 0.0
			var b_rot := a_rot + rng.randf_range(-0.5, 0.5)
			var offset := Vector2(rng.randf_range(-36.0, 36.0), rng.randf_range(-36.0, 36.0))
			var mouth_world: Vector2 = a.global_transform * Vector2(4.0 * C.PART + 16.0, 16.0)
			var b_origin: Vector2 = mouth_world + offset - Transform2D(b_rot, Vector2.ZERO) * Vector2(4.0 * C.PART + 16.0, 16.0)
			b.global_transform = Transform2D(b_rot, b_origin)
			b.linear_velocity = Vector2.ZERO
			b.angular_velocity = 0.0
			var cd := a.dock_candidate(b)
			if not bool(cd.get("ok", false)):
				continue
			ok_count += 1
			var pose: Transform2D = cd["pose"]
			var saved := a.global_transform
			a.global_transform = pose
			var cc := a.can_dock(b)
			a.global_transform = saved
			if not bool(cc.get("ok", false)):
				disagree += 1
				if first_bad == "":
					first_bad = "seed=%d variant=%d case=%d cd=%s pose=%s can_dock_after=%s" % [SEED, variant, i, str(cd), str(pose), str(cc)]
		print("   [docking] candidate poses variant=%d: ok=%d disagree=%d" % [variant, ok_count, disagree])
		t.gt(float(ok_count), 0.0, "dock_candidate variant=%d seed=%d finds at least one valid pose" % [variant, SEED])
		t.eq(disagree, 0, "dock_candidate pose agrees with can_dock variant=%d seed=%d (%d/%d failed; first: %s)" % [variant, SEED, disagree, ok_count, first_bad])
	a.queue_free()
	b.queue_free()
	await t.step(2)

# --- rigid follow ---------------------------------------------------------------------------

func _attack_rigid_follow(t: TestCtx, w: Node) -> void:
	# Angular follow at ~3 rad/s.
	var a := H.spawn(w, _leader_design(), {"pos": Vector2(0, 0), "team": C.TEAM_PLAYER})
	var b := H.spawn(w, _target_design(0), {"xform": a.global_transform, "team": C.TEAM_MERIDIAN})
	await t.step(1)
	var cc := a.can_dock(b)
	t.eq(cc["ok"], true, "rigid follow: aligned pair can dock (%s)" % str(cc["reason"]))
	var rel := a.global_transform.affine_inverse() * b.global_transform
	var max_ang_err := [0.0, 0.0, 0] # steady max, first-sample, sample count
	var measure := func() -> void:
		if not is_instance_valid(a) or not is_instance_valid(b):
			return
		var want: Transform2D = a.global_transform * rel
		var err := b.global_position.distance_to(want.origin)
		if max_ang_err[2] == 0:
			max_ang_err[1] = err
		else:
			max_ang_err[0] = maxf(max_ang_err[0], err)
		max_ang_err[2] += 1
	t.tree.physics_frame.connect(measure)
	a.dock_to(b, int(cc["clamp_uid"]), cc["cell"], cc["side"])
	for i in 30:
		a.angular_velocity = 3.0
		await t.step(1)
	t.tree.physics_frame.disconnect(measure)
	print("   [docking] rigid angular follow: steady_max_err=%.3f px first_sample_err=%.3f px samples=%d (a_ang=%.3f)" % [max_ang_err[0], max_ang_err[1], max_ang_err[2], a.angular_velocity])
	t.ok(max_ang_err[0] <= 0.5, "rigid follow at 3 rad/s seed=%d: relative transform constant within 0.5 px (steady max_err=%.3f px, first sample=%.3f px, samples=%d)" % [SEED, max_ang_err[0], max_ang_err[1], max_ang_err[2]])
	a.undock()
	await t.step(2)

	# Linear follow at 300 px/s.
	var a2 := H.spawn(w, _leader_design(), {"pos": Vector2(0, 500), "team": C.TEAM_PLAYER})
	var b2 := H.spawn(w, _target_design(0), {"xform": a2.global_transform, "team": C.TEAM_MERIDIAN})
	await t.step(2)
	var cc2 := a2.can_dock(b2)
	var rel2 := a2.global_transform.affine_inverse() * b2.global_transform
	var max_lin_err := [0.0, 0.0, 0] # steady max, first-sample, count
	var measure2 := func() -> void:
		if not is_instance_valid(a2) or not is_instance_valid(b2):
			return
		var want2: Transform2D = a2.global_transform * rel2
		var e2 := b2.global_position.distance_to(want2.origin)
		if max_lin_err[2] == 0:
			max_lin_err[1] = e2
		else:
			max_lin_err[0] = maxf(max_lin_err[0], e2)
		max_lin_err[2] += 1
	t.tree.physics_frame.connect(measure2)
	a2.dock_to(b2, int(cc2["clamp_uid"]), cc2["cell"], cc2["side"])
	for i in 30:
		a2.linear_velocity = Vector2(300.0, 0.0)
		await t.step(1)
	t.tree.physics_frame.disconnect(measure2)
	print("   [docking] rigid linear follow: steady_max_err=%.3f px first_sample_err=%.3f px" % [max_lin_err[0], max_lin_err[1]])
	t.ok(max_lin_err[0] <= 0.5, "rigid follow at 300 px/s seed=%d: relative transform constant within 0.5 px (steady max_err=%.3f px, first sample=%.3f px)" % [SEED, max_lin_err[0], max_lin_err[1]])
	a2.undock()
	a2.queue_free()
	b2.queue_free()
	a.queue_free()
	b.queue_free()
	await t.step(2)

# --- lifecycle / abuse ----------------------------------------------------------------------

func _attack_lifecycle(t: TestCtx, w: Node) -> void:
	# dock twice / undock twice.
	var a := H.spawn(w, _leader_design(), {"pos": Vector2(200, 0), "team": C.TEAM_PLAYER})
	var b := H.spawn(w, _target_design(0), {"xform": a.global_transform, "team": C.TEAM_MERIDIAN})
	await t.step(1)
	var cc := a.can_dock(b)
	a.dock_to(b, int(cc["clamp_uid"]), cc["cell"], cc["side"])
	a.dock_to(b, int(cc["clamp_uid"]), cc["cell"], cc["side"])
	b.dock_to(a, 0, Vector2i.ZERO, 0) # invalid clamp uid on already-docked target: must be ignored
	await t.step(2)
	t.eq(a._docked_targets.size(), 1, "dock twice: leader keeps exactly one dock entry")
	t.eq(b.docked_to, a, "dock twice: target still docked to leader")
	t.eq(b.freeze, true, "dock twice: target frozen")
	a.undock()
	a.undock()
	b.undock()
	await t.step(2)
	t.eq(b.docked_to, null, "undock twice: target docked_to cleared")
	t.eq(a._docked_targets.size(), 0, "undock twice: leader target list empty")
	t.eq(b.freeze, false, "undock twice: target not left frozen")
	_check_no_dangling(t, "dock/undock twice", [a, b])
	a.queue_free(); b.queue_free()
	await t.step(2)

	# Destroy target while docked (multi-part target splits then is destroyed).
	a = H.spawn(w, _leader_design(), {"pos": Vector2(200, 0), "team": C.TEAM_PLAYER})
	b = H.spawn(w, _target_design(0), {"xform": a.global_transform, "team": C.TEAM_MERIDIAN})
	await t.step(1)
	cc = a.can_dock(b)
	a.dock_to(b, int(cc["clamp_uid"]), cc["cell"], cc["side"])
	# Destroy the middle hull first so the target splits into a fragment while still docked.
	var mid_uid := b.design.part_at(Vector2i(5, 0))
	b.destroy_part(mid_uid, "test")
	await t.step(1)
	var target_frags: Array[Vessel] = []
	for c: Node in w.get_children():
		if c is Vessel and is_instance_valid(c) and c != a and c != b:
			target_frags.append(c as Vessel)
	t.gt(float(target_frags.size()), 0.0, "destroy target while docked: destroying its bridge creates a fragment")
	for frag_v: Vessel in target_frags:
		if is_instance_valid(frag_v):
			for uid_f: Variant in frag_v.design.parts.keys():
				if is_instance_valid(frag_v) and frag_v.design.parts.has(int(uid_f)):
					frag_v.destroy_part(int(uid_f), "test")
		await t.step(1)
	# Now destroy every remaining part of the original docked target.
	var remaining: Array[int] = []
	if is_instance_valid(b):
		for uid_v: Variant in b.design.parts:
			remaining.append(int(uid_v))
	for uid2: int in remaining:
		if is_instance_valid(b) and b.design.parts.has(uid2):
			b.destroy_part(uid2, "test")
		await t.step(1)
	await t.step(3)
	t.eq(a._docked_targets.size(), 0, "destroy target while docked: leader has no dangling targets (%d)" % a._docked_targets.size())
	t.eq(a.freeze, false, "destroy target while docked: leader not left frozen")
	_check_no_dangling(t, "destroy target", [a])
	if is_instance_valid(a):
		a.queue_free()
	await t.step(2)

	# Destroy leader while docked.
	a = H.spawn(w, _leader_design(), {"pos": Vector2(200, 0), "team": C.TEAM_PLAYER})
	b = H.spawn(w, _target_design(0), {"xform": a.global_transform, "team": C.TEAM_MERIDIAN})
	await t.step(1)
	cc = a.can_dock(b)
	a.dock_to(b, int(cc["clamp_uid"]), cc["cell"], cc["side"])
	var leader_parts: Array[int] = []
	for uid_v3: Variant in a.design.parts:
		leader_parts.append(int(uid_v3))
	for uid3: int in leader_parts:
		if is_instance_valid(a) and a.design.parts.has(uid3):
			a.destroy_part(uid3, "test")
		await t.step(1)
	await t.step(3)
	if is_instance_valid(b):
		t.eq(b.docked_to, null, "destroy leader while docked: target docked_to cleared")
		t.eq(b.freeze, false, "destroy leader while docked: target not left frozen")
		t.eq(b.freeze_mode, RigidBody2D.FREEZE_MODE_STATIC, "destroy leader while docked: target freeze mode restored")
		_check_no_dangling(t, "destroy leader", [b])
		b.queue_free()
	await t.step(2)

	# Dock to a fragment of yourself.
	var sd := ShipDesign.new()
	sd.name = "SelfFragmentDock"
	sd.add_part("cockpit", Vector2i(0, 0), 0)
	var clamp_cell := Vector2i(0, 1)
	sd.add_part("docking_clamp", clamp_cell, 0) # faces +X, front cell (1,1)
	var bridge := sd.add_part("hull", Vector2i(1, 0), 0)
	sd.add_part("hull", Vector2i(2, 0), 0)
	sd.add_part("hull", Vector2i(3, 0), 0)
	var sv := H.spawn(w, sd, {"pos": Vector2(-300, 150), "team": C.TEAM_PLAYER})
	await t.step(1)
	var frag: Vessel = null
	sv.destroy_part(bridge, "test")
	await t.step(2)
	for c2: Node in w.get_children():
		if c2 is Vessel and is_instance_valid(c2) and c2 != sv and c2.design != null and c2.design.part_count() > 0:
			frag = c2 as Vessel
	t.ok(frag != null, "self-fragment dock: bridge destruction created a fragment")
	if frag != null and is_instance_valid(sv):
		var scc := sv.can_dock(frag)
		t.eq(scc["ok"], false, "self-fragment dock: can_dock refuses own fragment (%s)" % str(scc["reason"]))
		# Even a forced dock_to on the fragment must leave no dangling/freed/frozen state.
		var clamp_uid := sv.design.part_at(clamp_cell)
		sv.dock_to(frag, clamp_uid, Vector2i(2, 0), 2)
		await t.step(2)
		t.eq(frag.docked_to, sv, "self-fragment dock: forced dock_to attaches the fragment")
		t.eq(frag.freeze, true, "self-fragment dock: fragment frozen as follower")
		sv.undock()
		sv.undock()
		await t.step(2)
		t.eq(frag.docked_to, null, "self-fragment dock: undock clears link")
		t.eq(frag.freeze, false, "self-fragment dock: fragment unfrozen")
		_check_no_dangling(t, "self-fragment dock", [sv, frag])
	if is_instance_valid(sv):
		sv.queue_free()
	if frag != null and is_instance_valid(frag):
		frag.queue_free()
	await t.step(2)

	# Clamp disabled by EMP / gated by channel must not dock.
	for mode in 2:
		a = H.spawn(w, _leader_design(), {"pos": Vector2(200, 0), "team": C.TEAM_PLAYER})
		b = H.spawn(w, _target_design(0), {"xform": a.global_transform, "team": C.TEAM_MERIDIAN})
		await t.step(1)
		var clamp_uid := a.design.part_at(Vector2i(3, 0))
		var mlabel := "EMP-disabled clamp" if mode == 0 else "channel-gated clamp"
		if mode == 0:
			a.damage_part(clamp_uid, 1.0, "emp", Vector2.ZERO)
		else:
			a.design.parts[clamp_uid]["channel"] = "dock_gate"
			a.rebuild()
		var cc_dis := a.can_dock(b)
		t.eq(cc_dis["ok"], false, "%s: can_dock refuses (%s)" % [mlabel, str(cc_dis["reason"])])
		a.dock_to(b, clamp_uid, Vector2i(4, 0), 2)
		await t.step(2)
		t.eq(b.docked_to, null, "%s: dock_to refuses when the clamp is inactive (docked_to=%s)" % [mlabel, str(b.docked_to)])
		t.eq(b.freeze, false, "%s: target not frozen by refused dock" % mlabel)
		t.eq(a._docked_targets.size(), 0, "%s: leader has no dock entries" % mlabel)
		a.queue_free(); b.queue_free()
		await t.step(2)

	# Mutual docking cycle: b docked to a, then b also leads a with its own clamp.
	var ad := _leader_design()
	var bd := _target_design(0)
	bd.add_part("docking_clamp", Vector2i(6, 1), 0)
	a = H.spawn(w, ad, {"pos": Vector2(1000, 1000), "team": C.TEAM_PLAYER})
	b = H.spawn(w, bd, {"xform": a.global_transform, "team": C.TEAM_MERIDIAN})
	await t.step(1)
	cc = a.can_dock(b)
	a.dock_to(b, int(cc["clamp_uid"]), cc["cell"], cc["side"])
	var b_clamp := b.design.part_at(Vector2i(6, 1))
	b.dock_to(a, b_clamp, Vector2i(0, 0), 2)
	var cyclic := is_instance_valid(a) and is_instance_valid(b) and a.docked_to == b and b.docked_to == a
	print("   [docking] mutual dock cycle formed=%s a.freeze=%s b.freeze=%s" % [str(cyclic), str(a.freeze), str(b.freeze)])
	t.ok(not cyclic, "mutual dock_to does not create a dock cycle (a.docked_to==b and b.docked_to==a)")
	await t.step(1)
	t.ok(is_instance_valid(a) and is_instance_valid(b), "mutual dock: vessels still valid after simulation frames")
	if is_instance_valid(a):
		a.undock()
	if is_instance_valid(b):
		b.undock()
	await t.step(2)
	for c3: Node in w.get_children():
		if c3 is Vessel and is_instance_valid(c3) and (c3 == a or c3 == b):
			t.eq(c3.docked_to, null, "mutual dock cleanup: docked_to cleared")
			t.eq(c3.freeze, false, "mutual dock cleanup: not frozen")
		if c3 is Vessel and is_instance_valid(c3):
			c3.queue_free()
	await t.step(2)

func run(t: TestCtx) -> void:
	await t.step(1)
	var w := await H.make_world(t, "DockingWorld")
	await _attack_candidate_poses(t, w)
	await _attack_rigid_follow(t, w)
	await _attack_lifecycle(t, w)
	await H.free_world(t, w)
