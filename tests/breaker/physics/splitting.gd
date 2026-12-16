extends RefCounted
## Breaker: splitting / part destruction invariants on many random designs.
## Attack 2 of the physics brief.

const H := preload("res://tests/breaker/physics/helpers.gd")
const MASTER_SEED := 424242
const PARTS_POOL: Array[String] = [
	"hull", "hull", "hull", "armor", "hull_wedge", "strut", "glass",
	"reactor_s", "reactor_s", "reactor_l", "thruster_s", "thruster_m", "thruster_l",
	"rcs", "gyro", "battery", "capacitor", "radiator", "radiator",
	"shield_s", "shield_l", "fuel_tank", "fuel_tank_l", "cargo_s", "cargo_l",
	"docking_clamp", "sensor", "sensor_l", "logic_sensor", "logic_timer", "logic_gate",
	"wpn_pulse", "wpn_railgun", "wpn_scatter", "quarters", "medbay", "lab",
	"drone_core", "drone_bay",
]

var _ev_log: Array = []
var _ev_cb: Callable

func _n_from_args(default_n: int) -> int:
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--n="):
			return maxi(1, int(a.substr(4)))
	return default_n

func _vessels(w: Node) -> Array[Vessel]:
	var out: Array[Vessel] = []
	for c: Node in w.get_children():
		if c is Vessel and is_instance_valid(c) and c.design != null and not c.is_queued_for_deletion():
			out.append(c as Vessel)
	return out

func _part_def(d: ShipDesign, uid: int) -> Dictionary:
	if d == null or not d.parts.has(uid):
		return {}
	return DB.parts.get(str((d.parts[uid] as Dictionary).get("def", "")), {})

func _core_kind(d: ShipDesign, uid: int) -> String:
	return str(_part_def(d, uid).get("core", ""))

func _has_core(d: ShipDesign) -> bool:
	if d == null:
		return false
	for uid_v: Variant in d.parts:
		if not _core_kind(d, int(uid_v)).is_empty():
			return true
	return false

func _has_drone_core(d: ShipDesign) -> bool:
	if d == null:
		return false
	for uid_v: Variant in d.parts:
		if _core_kind(d, int(uid_v)) == "drone":
			return true
	return false

func _uid_set(d: ShipDesign) -> Dictionary:
	var s: Dictionary = {}
	if d == null:
		return s
	for uid_v: Variant in d.parts:
		s[int(uid_v)] = true
	return s

func _expected_keeper(temp: ShipDesign, pilot_valid: bool) -> Dictionary:
	var groups: Array = temp.connected_groups()
	if groups.is_empty():
		return {}
	var keeper_idx := -1
	if pilot_valid:
		for i in groups.size():
			for u_v: Variant in (groups[i] as Array):
				if _core_kind(temp, int(u_v)) == "pilot":
					keeper_idx = i
					break
			if keeper_idx >= 0:
				break
	if keeper_idx < 0:
		var best := -1
		for i in groups.size():
			var grp: Array = groups[i]
			var has_core := false
			for u_v: Variant in grp:
				if not _core_kind(temp, int(u_v)).is_empty():
					has_core = true
					break
			if has_core and grp.size() > best:
				best = grp.size()
				keeper_idx = i
	if keeper_idx < 0:
		var best2 := -1
		for i in groups.size():
			var grp2: Array = groups[i]
			if grp2.size() > best2:
				best2 = grp2.size()
				keeper_idx = i
	var out: Dictionary = {}
	for u_v: Variant in (groups[keeper_idx] as Array):
		out[int(u_v)] = true
	return out

# --- random design generator ----------------------------------------------------------------

func _random_design(rng: RandomNumberGenerator, idx: int) -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "RandomSplit%03d" % idx
	var start_cockpit := rng.randf() < 0.78
	var start_def := "cockpit" if start_cockpit else "drone_core"
	if start_def == "drone_core":
		d.kind = "drone"
	var sx := rng.randi_range(1, 4)
	var sy := rng.randi_range(1, 3)
	d.add_part(start_def, Vector2i(sx, sy), rng.randi_range(0, 3))
	var target_parts := rng.randi_range(6, 15)
	var want_extra_drone := start_cockpit and rng.randf() < 0.25
	var want_extra_cockpit := not start_cockpit and rng.randf() < 0.35
	var tries := 0
	while d.part_count() < target_parts and tries < 200:
		tries += 1
		# Gather frontier cells: empty cells inside the 9x7 box adjacent to an occupied cell.
		var frontier: Array[Vector2i] = []
		for y in 7:
			for x in 9:
				var c := Vector2i(x, y)
				if d.part_at(c) != 0:
					continue
				for dir: Vector2i in ShipDesign.DIRS4:
					var n := c + dir
					if n.x >= 0 and n.x < 9 and n.y >= 0 and n.y < 7 and d.part_at(n) != 0:
						frontier.append(c + dir * 0) # c
						break
		if frontier.is_empty():
			break
		var cell: Vector2i = frontier[rng.randi_range(0, frontier.size() - 1)]
		var def_id: String
		if want_extra_drone and d.part_count() >= 2:
			def_id = "drone_core"
			want_extra_drone = false
		elif want_extra_cockpit and d.part_count() >= 2:
			def_id = "cockpit"
			want_extra_cockpit = false
		else:
			def_id = PARTS_POOL[rng.randi_range(0, PARTS_POOL.size() - 1)]
		# Keep the 3x3 hangar from dominating tiny ships: allow all defs, the grid bounds reject most.
		var rots: Array[int] = [0, 1, 2, 3]
		var r0 := rng.randi_range(0, 3)
		for ri in 4:
			var rot: int = (r0 + ri) % 4
			var uid := d.add_part(def_id, cell, rot)
			if uid >= 0:
				if def_id == "logic_sensor":
					d.parts[uid]["custom"] = {"type": "always", "channel": "c%d" % uid}
				elif def_id == "logic_timer":
					d.parts[uid]["custom"] = {"channel": "t%d" % uid, "interval": 0.5, "duty": 0.5}
				elif def_id == "logic_gate":
					d.parts[uid]["custom"] = {"gate": "and", "in_a": "c1", "in_b": "t1", "channel": "g%d" % uid}
				break
	return d

# --- shape verification ---------------------------------------------------------------------

## Keep splitting tests free of background heat damage: heat-generating parts stay present
## (and destructible / volatile) but are EMP-disabled so the 2-frame settle wait changes no hp.
func _disable_heat(v: Vessel) -> void:
	if v == null or not is_instance_valid(v) or v.design == null:
		return
	for uid_v: Variant in v.design.parts:
		var uid := int(uid_v)
		var def := _part_def(v.design, uid)
		if float(def.get("heat", 0.0)) > 0.0:
			v.set_disabled(uid, 1000000000.0)

func _check_shapes(t: TestCtx, v: Vessel, label: String) -> void:
	if v == null or not is_instance_valid(v) or v.design == null:
		return
	var expected_rects := v._greedy_rects()
	var expected_count := expected_rects.size()
	var direct_shapes := 0
	var area := 0.0
	for c: Node in v.get_children():
		if c is CollisionShape2D:
			direct_shapes += 1
			var cs := c as CollisionShape2D
			if cs.shape is RectangleShape2D:
				var sz := (cs.shape as RectangleShape2D).size
				area += sz.x * sz.y
	t.ok(v.shape_count() == expected_count, "%s: shape_count=%d matches greedy rects=%d" % [label, v.shape_count(), expected_count])
	t.ok(direct_shapes == expected_count, "%s: direct CollisionShape2D children=%d match greedy rects=%d" % [label, direct_shapes, expected_count])
	var cells := 0
	for uid_v: Variant in v.design.parts:
		var p: Dictionary = v.design.parts[uid_v]
		var def_id := str(p.get("def", ""))
		if DB.parts.has(def_id):
			var sz2: Vector2i = DB.part_size(def_id, int(p.get("rot", 0)))
			cells += sz2.x * sz2.y
	t.approx(area, float(cells * C.PART * C.PART), 0.01, "%s: total shape area %.0f matches %d cells" % [label, area, cells])

# --- one random design ----------------------------------------------------------------------

func _run_design(t: TestCtx, w: Node, idx: int, rng: RandomNumberGenerator) -> void:
	var design := _random_design(rng, idx)
	var init_uids: Array[int] = []
	var init_set: Dictionary = {}
	for uid_v: Variant in design.parts:
		init_uids.append(int(uid_v))
		init_set[int(uid_v)] = true
	# Random initial damage on some parts.
	var hp_opts: Dictionary = {}
	for uid: int in init_uids:
		if rng.randf() < 0.35:
			hp_opts[uid] = maxf(1.0, float(_part_def(design, uid).get("hp", 10.0)) * rng.randf_range(0.35, 0.95))
	var v := H.spawn(w, design, {
		"pos": Vector2(rng.randf_range(-200.0, 200.0), rng.randf_range(-200.0, 200.0)),
		"rot": rng.randf_range(-3.0, 3.0),
		"team": rng.randi_range(0, 5),
		"hp": hp_opts,
	})
	var pilot: Node = null
	if rng.randf() < 0.55:
		pilot = Node.new()
		w.add_child(pilot)
		v.pilot = pilot
	_disable_heat(v)
	await t.step(2)
	var tag := "split[seed=%d idx=%d pilot=%s parts=%d]" % [MASTER_SEED, idx, str(pilot != null), init_uids.size()]
	t.ok(H.state_finite(v), "%s: initial vessel state finite" % tag)
	_check_shapes(t, v, tag + " initial")

	var destroyed: Dictionary = {}
	var destroyed_order: Array[int] = []
	var step_idx := 0
	var aborted := false
	while not aborted:
		var vessels := _vessels(w)
		if vessels.is_empty():
			break
		# Pick a random vessel with parts.
		var candidates: Array[Vessel] = []
		for vv: Vessel in vessels:
			if vv.design.part_count() > 0:
				candidates.append(vv)
		if candidates.is_empty():
			break
		var target_v: Vessel = candidates[rng.randi_range(0, candidates.size() - 1)]
		var uids: Array[int] = []
		for uid_v: Variant in target_v.design.parts:
			uids.append(int(uid_v))
		var kill_uid: int = uids[rng.randi_range(0, uids.size() - 1)]
		var volatile_kill := float(_part_def(target_v.design, kill_uid).get("volatile", 0.0)) > 0.0
		var connected_before := target_v.design.connected_groups().size() <= 1
		var pilot_before: Node = target_v.pilot
		var pilot_valid_before := pilot_before != null and is_instance_valid(pilot_before)
		var derelict_before := target_v.is_derelict
		var temp: ShipDesign = null
		if connected_before and not volatile_kill:
			temp = target_v.design.clone()
			temp.remove_part(kill_uid)
		var hp_before: Dictionary = {}
		for vv2: Vessel in vessels:
			for uid_v2: Variant in vv2.design.parts:
				hp_before[int(uid_v2)] = vv2.part_hp(int(uid_v2))
		var vessels_before_ids: Dictionary = {}
		for vv3: Vessel in vessels:
			vessels_before_ids[vv3.get_instance_id()] = true
		var count_before := target_v.design.part_count()
		var pos_before := target_v.global_transform

		# Unknown uid calls are harmless no-ops.
		if step_idx % 4 == 0:
			var ev_n0 := _ev_log.size()
			var r_unknown := target_v.damage_part(987654321, 999.0, "kinetic", Vector2.ZERO)
			target_v.destroy_part(987654322, "test")
			t.ok(bool(r_unknown.get("destroyed", true)) == false and float(r_unknown.get("dealt", 1.0)) == 0.0, "%s step %d: damage_part unknown uid is a no-op" % [tag, step_idx])
			t.ok(target_v.design.part_count() == count_before and _ev_log.size() == ev_n0, "%s step %d: destroy_part unknown uid is a no-op" % [tag, step_idx])
			t.ok(is_instance_valid(target_v) and target_v.design.part_count() == count_before, "%s step %d: vessel still valid after unknown uid calls" % [tag, step_idx])

		var ev_start := _ev_log.size()
		var method := rng.randi_range(0, 1)
		var res := {}
		if method == 0:
			target_v.destroy_part(kill_uid, "breaker")
		else:
			res = target_v.damage_part(kill_uid, 1000000000.0, "kinetic", target_v.part_world_pos(kill_uid))
			t.ok(bool(res.get("destroyed", false)), "%s step %d: damage_part huge destroys the part" % [tag, step_idx])
		var was_last := count_before == 1
		if was_last:
			# Vessel is queued for deletion but still valid: repeat calls must be harmless no-ops.
			var ev_mid := _ev_log.size()
			target_v.destroy_part(kill_uid, "again")
			target_v.damage_part(kill_uid, 50.0, "kinetic", Vector2.ZERO)
			target_v.destroy_part(987654323, "again")
			t.ok(_ev_log.size() == ev_mid, "%s step %d: destroying an already dead/queued-free vessel part is a no-op" % [tag, step_idx])
		# New fragments get fresh disabled maps; keep heat sources disabled before frames run.
		for vv_heat: Vessel in _vessels(w):
			_disable_heat(vv_heat)
		await t.step(2)

		# Record events emitted by this destruction.
		var new_events: Array = _ev_log.slice(ev_start)
		for e_v: Variant in new_events:
			var ed: Dictionary = e_v
			var duid := int(ed.get("uid", 0))
			t.ok(init_set.has(duid), "%s step %d: destroyed uid %d belongs to the original design" % [tag, step_idx, duid])
			t.ok(not destroyed.has(duid), "%s step %d: uid %d destroyed exactly once" % [tag, step_idx, duid])
			destroyed[duid] = true
			destroyed_order.append(duid)
		t.ok(destroyed.has(kill_uid), "%s step %d: chosen uid %d was destroyed" % [tag, step_idx, kill_uid])

		# Collect all surviving vessels and parts.
		var vessels_after := _vessels(w)
		var present: Dictionary = {}
		var dup := false
		for vv4: Vessel in vessels_after:
			for uid_v4: Variant in vv4.design.parts:
				var uid4 := int(uid_v4)
				if present.has(uid4):
					dup = true
				present[uid4] = vv4
		var missing: Array[int] = []
		for uid5: int in init_uids:
			if not destroyed.has(uid5) and not present.has(uid5):
				missing.append(uid5)
		var extra: Array[int] = []
		for uid6_v: Variant in present:
			var uid6 := int(uid6_v)
			if not init_set.has(uid6) or destroyed.has(uid6):
				extra.append(uid6)
		var union_ok := not dup and missing.is_empty() and extra.is_empty()
		t.ok(union_ok, "%s step %d: surviving parts exactly cover remaining uids (dup=%s missing=%s extra=%s)" % [tag, step_idx, str(dup), str(missing), str(extra)])
		if not union_ok:
			aborted = true
			break

		# Per-vessel invariants.
		for vv5: Vessel in vessels_after:
			t.ok(vv5.is_inside_tree(), "%s step %d: vessel is inside the tree" % [tag, step_idx])
			t.ok(H.is_finite_vec(vv5.global_position) and is_finite(vv5.rotation) and H.is_finite_vec(vv5.linear_velocity) and is_finite(vv5.angular_velocity), "%s step %d: vessel transform/velocity finite" % [tag, step_idx])
			t.ok(vv5.design.part_count() > 0, "%s step %d: surviving vessel has at least one part" % [tag, step_idx])
			var groups := vv5.design.connected_groups()
			t.ok(groups.size() <= 1, "%s step %d: vessel parts form one connected group (got %d groups)" % [tag, step_idx, groups.size()])
			_check_shapes(t, vv5, "%s step %d" % [tag, step_idx])
			var hp_keys_ok := vv5.hp.size() == vv5.design.parts.size()
			for uid_v7: Variant in vv5.design.parts:
				var uid7 := int(uid_v7)
				if not vv5.hp.has(uid7):
					hp_keys_ok = false
					continue
				var cur_hp := float(vv5.hp[uid7])
				if not is_finite(cur_hp) or cur_hp <= 0.0 or cur_hp > vv5.part_hp_max(uid7) + 1e-4:
					hp_keys_ok = false
				if hp_before.has(uid7):
					var prev_hp := float(hp_before[uid7])
					if cur_hp > prev_hp + 1e-4:
						hp_keys_ok = false
					if not volatile_kill and absf(cur_hp - prev_hp) > 1e-4:
						hp_keys_ok = false
			t.ok(hp_keys_ok, "%s step %d: hp keys/values valid and carried over without healing%s" % [tag, step_idx, ("" if not volatile_kill else " (volatile chain)")])

		# New fragments: tree/derelict rules.
		for vv6: Vessel in vessels_after:
			if vessels_before_ids.has(vv6.get_instance_id()):
				continue
			var frag_has_drone := _has_drone_core(vv6.design)
			t.ok(frag_has_drone and not vv6.is_derelict or (not frag_has_drone and vv6.is_derelict), "%s step %d: new fragment derelict=%s matches drone_core=%s" % [tag, step_idx, str(vv6.is_derelict), str(frag_has_drone)])
			t.ok(vv6.is_inside_tree() and H.is_finite_vec(vv6.global_position) and is_finite(vv6.rotation), "%s step %d: new fragment in tree with finite transform" % [tag, step_idx])
			t.ok(vv6.pilot == null, "%s step %d: fragment has no pilot" % [tag, step_idx])

		# Keeper identity rule for a clean single-part, non-volatile destruction on a connected vessel.
		if temp != null and is_instance_valid(target_v):
			var expected_keeper := _expected_keeper(temp, pilot_valid_before)
			if expected_keeper.is_empty():
				t.ok(not is_instance_valid(target_v) or target_v.is_queued_for_deletion(), "%s step %d: vessel freed when no parts remain" % [tag, step_idx])
			else:
				var got_set := _uid_set(target_v.design)
				var keeper_ok := got_set.size() == expected_keeper.size()
				if keeper_ok:
					for k_v: Variant in expected_keeper:
						if not got_set.has(k_v):
							keeper_ok = false
							break
				t.ok(keeper_ok, "%s step %d: keeper keeps the right group (pilot=%s got=%s want=%s)" % [tag, step_idx, str(pilot_valid_before), str(got_set.keys()), str(expected_keeper.keys())])
				if is_instance_valid(target_v) and target_v.design.part_count() > 0:
					var expect_derelict := derelict_before or (not _has_core(target_v.design))
					t.ok(target_v.is_derelict == expect_derelict, "%s step %d: keeper derelict=%s matches expected=%s (was derelict=%s, has core=%s)" % [tag, step_idx, str(target_v.is_derelict), str(expect_derelict), str(derelict_before), str(_has_core(target_v.design))])
				if is_instance_valid(target_v):
					t.ok(target_v.pilot == pilot_before, "%s step %d: survivor keeps its pilot node reference (before=%s after=%s)" % [tag, step_idx, str(pilot_before), str(target_v.pilot)])
		elif volatile_kill:
			# Even through volatile chains, a surviving original vessel with a core must not be derelict.
			if is_instance_valid(target_v) and target_v.design.part_count() > 0 and not target_v.is_queued_for_deletion():
				var expect_derelict2 := derelict_before or (not _has_core(target_v.design))
				t.ok(target_v.is_derelict == expect_derelict2, "%s step %d: keeper after volatile derelict=%s matches expected=%s (was derelict=%s, has core=%s)" % [tag, step_idx, str(target_v.is_derelict), str(expect_derelict2), str(derelict_before), str(_has_core(target_v.design))])

		step_idx += 1
		if step_idx > init_uids.size() + 10:
			t.ok(false, "%s: destruction loop exceeded initial part count (%d steps for %d parts)" % [tag, step_idx, init_uids.size()])
			aborted = true
			break

	if not aborted:
		var left := _vessels(w)
		t.eq(left.size(), 0, "%s: no vessels left after destroying every part" % tag)
		t.eq(destroyed.size(), init_uids.size(), "%s: every original uid destroyed exactly once" % tag)
		var all_destroyed := true
		for uid8: int in init_uids:
			if not destroyed.has(uid8):
				all_destroyed = false
		t.ok(all_destroyed, "%s: destroyed set equals the initial uid set" % tag)

	# Cleanup anything left from an aborted design.
	for vv7: Vessel in _vessels(w):
		if is_instance_valid(vv7):
			vv7.queue_free()
	if pilot != null and is_instance_valid(pilot):
		pilot.queue_free()
	await t.step(2)

func run(t: TestCtx) -> void:
	await t.step(1)
	_ev_cb = func(d: Dictionary) -> void:
		_ev_log.append({"uid": int(d.get("uid", 0)), "vessel": d.get("vessel", null)})
	Ev.on("part_destroyed", _ev_cb)
	var w := await H.make_world(t, "SplitWorld")
	var n := _n_from_args(300)
	print("   [splitting] designs=%d master_seed=%d" % [n, MASTER_SEED])
	for i in n:
		var rng := RandomNumberGenerator.new()
		rng.seed = MASTER_SEED + i * 7919
		_ev_log.clear()
		await _run_design(t, w, i, rng)
	Ev.off("part_destroyed", _ev_cb)
	await H.free_world(t, w)
