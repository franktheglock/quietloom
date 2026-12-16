extends RefCounted
## Breaker (builder): compute_stats() vs an independent recomputation from DB.part (attack 2).

const U := preload("res://tests/breaker/builder/util.gd")
const MASTER_SEED := 0x5A17
const N_DESIGNS := 500

func run(t: TestCtx) -> void:
	_test_500_random(t)
	_test_cache_invalidation(t)
	_test_direction_and_specials(t)
	_test_big_design(t)

func _sorted_keys(d: Dictionary) -> Array:
	var k: Array = d.keys()
	k.sort()
	return k

func _expected_key_list() -> Array:
	var k: Array = U.STAT_KEYS.duplicate()
	k.sort()
	return k

func _test_500_random(t: TestCtx) -> void:
	var kinds: Array[String] = ["ship", "ship", "ship", "mothership", "station", "drone"]
	var fails := 0
	var total_parts := 0
	var total_weapons := 0
	var max_parts := 0
	for i in N_DESIGNS:
		var seed_i := MASTER_SEED * 1009 + i
		var rng := RandomNumberGenerator.new()
		rng.seed = seed_i
		var kind: String = kinds[i % kinds.size()]
		var d := U.random_connected_design(rng, 70, kind, true)
		# Every 25th design is shifted far out to stress coordinate magnitudes.
		if i % 25 == 24 and d.part_count() > 0:
			var far := Vector2i(9000, -9000)
			for uid_v: Variant in d.parts.keys():
				var u := int(uid_v)
				var p: Dictionary = d.parts[u]
				d.move_part(u, (p.get("cell", Vector2i.ZERO) as Vector2i) + far, int(p.get("rot", 0)))
		var tag := "design[%d] seed=%d kind=%s parts=%d" % [i, seed_i, kind, d.part_count()]
		var got := d.compute_stats()
		var exp := U.expected_stats(d)
		var f := U.check_stats(t, got, exp, tag)
		fails += f
		t.eq(U.stats_sanity_problem(d, got), "", tag + ": stats sanity")
		var keys_ok: bool = _sorted_keys(got) == _expected_key_list()
		t.ok(keys_ok, "%s: stats keys exactly the DESIGN 3.2 set (got %s)" % [tag, str(_sorted_keys(got))])
		if i % 10 == 0:
			t.eq(U.geometry_problem(d), "", tag + ": geometry")
		# Second call must be identical (and served from cache).
		var got2 := d.compute_stats()
		t.eq(got2, got, tag + ": repeated compute_stats identical")
		total_parts += d.part_count()
		total_weapons += (exp["weapons"] as Array).size()
		max_parts = maxi(max_parts, d.part_count())
		if fails > 40:
			t.ok(false, "stopping random stats after 40 failed fields (last %s)" % tag)
			break
	print("   [stats] %d random designs, %d parts total, %d weapons, max parts %d" % [N_DESIGNS, total_parts, total_weapons, max_parts])

func _find_free_cell(d: ShipDesign, def_id: String, rot: int, rng: RandomNumberGenerator) -> Variant:
	var b := d.bounds()
	var x0 := b.position.x - 3
	var y0 := b.position.y - 3
	var w := maxi(b.size.x + 6, 8)
	var h := maxi(b.size.y + 6, 8)
	var cells: Array[Vector2i] = d.footprint(def_id, Vector2i.ZERO, rot)
	for attempt in 300:
		var cell := Vector2i(x0 + rng.randi_range(0, w - 1), y0 + rng.randi_range(0, h - 1))
		var ok := true
		for c: Vector2i in cells:
			if d.part_at(cell + c) != 0:
				ok = false
				break
		if ok:
			return cell
	return null

func _test_cache_invalidation(t: TestCtx) -> void:
	var ids := U.part_ids()
	var edits_done := 0
	var moves_done := 0
	for i in 100:
		var seed_i := MASTER_SEED * 7919 + i
		var rng := RandomNumberGenerator.new()
		rng.seed = seed_i
		var d := U.random_connected_design(rng, 50, "ship", true)
		var tag := "cache[%d] seed=%d" % [i, seed_i]
		var prev := d.compute_stats()
		U.check_stats(t, prev, U.expected_stats(d), tag + " initial")
		# --- add
		var added := false
		for attempt in 20:
			var def_id: String = ids[rng.randi_range(0, ids.size() - 1)]
			var rot := rng.randi_range(0, 3)
			var cell_v: Variant = _find_free_cell(d, def_id, rot, rng)
			if cell_v == null:
				continue
			var cell: Vector2i = cell_v
			var uid := d.add_part(def_id, cell, rot)
			t.ok(uid > 0, "%s add %s at %s" % [tag, def_id, str(cell)])
			if uid > 0:
				added = true
				edits_done += 1
				var now := d.compute_stats()
				var f := U.check_stats(t, now, U.expected_stats(d), tag + " after add %s" % def_id)
				t.ne(now, prev, tag + " stats changed after add")
				t.eq(U.stats_sanity_problem(d, now), "", tag + " add stats sanity")
				prev = now
				break
		t.ok(added, "%s could add a part" % tag)
		# --- move/rotate an existing part
		var uids: Array = d.parts.keys()
		var moved := false
		for attempt in 40:
			var uid2 := int(uids[rng.randi_range(0, uids.size() - 1)])
			var p: Dictionary = d.parts[uid2]
			var def2 := str(p.get("def", ""))
			if not DB.parts.has(def2):
				continue
			var rot2 := rng.randi_range(0, 3)
			var cell2_v: Variant = _find_free_cell_ignoring(d, def2, rot2, rng, uid2)
			if cell2_v == null:
				continue
			var cell2: Vector2i = cell2_v
			var old_cell: Vector2i = p.get("cell", Vector2i.ZERO)
			var old_rot := int(p.get("rot", 0))
			if cell2 == old_cell and rot2 == old_rot:
				continue
			if not d.move_part(uid2, cell2, rot2):
				continue
			moved = true
			moves_done += 1
			var now2 := d.compute_stats()
			U.check_stats(t, now2, U.expected_stats(d), tag + " after move uid %d to %s rot %d" % [uid2, str(cell2), rot2])
			# part_count is unchanged by a move: the cache MUST still have been invalidated.
			if d.part_count() > 1 and cell2 != old_cell:
				t.ne(now2, prev, tag + " stats changed after move")
			prev = now2
			break
		t.ok(moved, "%s could move a part" % tag)
		# --- remove
		var uids2: Array = d.parts.keys()
		var ruid := int(uids2[rng.randi_range(0, uids2.size() - 1)])
		t.ok(d.remove_part(ruid), "%s remove uid %d" % [tag, ruid])
		var now3 := d.compute_stats()
		U.check_stats(t, now3, U.expected_stats(d), tag + " after remove")
		t.ne(now3, prev, tag + " stats changed after remove")
		prev = now3
		# --- caller mutation of the returned dictionary must not poison the cache
		now3["mass"] = -12345.0
		now3["com"] = Vector2(9.0e9, -9.0e9)
		(now3["cost"] as Dictionary)["poison"] = 99
		(now3["weapons"] as Array).append(987654)
		now3["inertia"] = NAN
		var clean := d.compute_stats()
		U.check_stats(t, clean, U.expected_stats(d), tag + " after caller mutation")
		t.eq(U.stats_sanity_problem(d, clean), "", tag + " stats sane after caller mutation")
	print("   [stats] cache invalidation: 100 designs, %d adds, %d moves, 100 removes" % [edits_done, moves_done])

func _find_free_cell_ignoring(d: ShipDesign, def_id: String, rot: int, rng: RandomNumberGenerator, ignore_uid: int) -> Variant:
	var b := d.bounds()
	var x0 := b.position.x - 3
	var y0 := b.position.y - 3
	var w := maxi(b.size.x + 6, 8)
	var h := maxi(b.size.y + 6, 8)
	var cells: Array[Vector2i] = d.footprint(def_id, Vector2i.ZERO, rot)
	for attempt in 300:
		var cell := Vector2i(x0 + rng.randi_range(0, w - 1), y0 + rng.randi_range(0, h - 1))
		var ok := true
		for c: Vector2i in cells:
			var at := d.part_at(cell + c)
			if at != 0 and at != ignore_uid:
				ok = false
				break
		if ok:
			return cell
	return null

func _test_direction_and_specials(t: TestCtx) -> void:
	# Thrust direction mapping for each rotation and omni parts.
	for rot in 4:
		var d := ShipDesign.new()
		d.add_part("thruster_m", Vector2i(0, 0), rot)
		var s := d.compute_stats()
		var want_fwd := 8000.0 if rot == 0 else 0.0
		var want_right := 8000.0 if rot == 1 else 0.0
		var want_back := 8000.0 if rot == 2 else 0.0
		var want_left := 8000.0 if rot == 3 else 0.0
		t.approx(float(s["thrust_fwd"]), want_fwd, 0.001, "thruster rot %d fwd" % rot)
		t.approx(float(s["thrust_right"]), want_right, 0.001, "thruster rot %d right" % rot)
		t.approx(float(s["thrust_back"]), want_back, 0.001, "thruster rot %d back" % rot)
		t.approx(float(s["thrust_left"]), want_left, 0.001, "thruster rot %d left" % rot)
		U.check_stats(t, s, U.expected_stats(d), "thruster rot %d" % rot)
	for rot in 4:
		var d := ShipDesign.new()
		d.add_part("thruster_s", Vector2i(0, 0), 0)
		d.add_part("rcs", Vector2i(1, 0), rot)
		var s := d.compute_stats()
		t.approx(float(s["thrust_fwd"]), 2500.0 + 2200.0, 0.001, "rcs rot %d adds fwd" % rot)
		t.approx(float(s["thrust_left"]), 2200.0, 0.001, "rcs rot %d adds left" % rot)
		t.approx(float(s["thrust_right"]), 2200.0, 0.001, "rcs rot %d adds right" % rot)
		t.approx(float(s["thrust_back"]), 2200.0, 0.001, "rcs rot %d adds back" % rot)
	# Gyro off-centre: turn_accel uses torque * scale / inertia.
	var g := ShipDesign.new()
	g.add_part("cockpit", Vector2i(0, 0), 0)
	g.add_part("hull", Vector2i(4, 0), 0)
	g.add_part("gyro", Vector2i(4, 1), 0)
	var gs := g.compute_stats()
	t.gt(float(gs["torque"]), 0.0, "gyro + cockpit torque > 0")
	t.gt(float(gs["turn_accel"]), 0.0, "turn_accel > 0 with gyro")
	t.approx(float(gs["turn_accel"]), float(gs["torque"]) * ShipDesign.torque_scale_for(float(gs["mass"])) / float(gs["inertia"]), 1e-6, "turn_accel formula")
	U.check_stats(t, gs, U.expected_stats(g), "gyro design stats")
	# All weapons: weapons list order, dps sum.
	var w := ShipDesign.new()
	var u1 := w.add_part("wpn_pulse", Vector2i(0, 0), 0)
	var u2 := w.add_part("wpn_railgun", Vector2i(1, 0), 0)
	w.add_part("hull", Vector2i(2, 0), 0)
	var u3 := w.add_part("wpn_scatter", Vector2i(3, 0), 0)
	var u4 := w.add_part("wpn_torpedo", Vector2i(4, 0), 0)
	var u5 := w.add_part("wpn_pulse", Vector2i(6, 0), 1)
	var ws := w.compute_stats()
	t.eq(ws["weapons"], [u1, u2, u3, u4, u5], "weapons lists every weapon uid in parts order")
	var exp_dps := 0.0
	for wid: String in ["pulse", "railgun", "scatter", "torpedo", "pulse"]:
		var wd: Dictionary = DB.weapon(wid)
		exp_dps += float(wd.get("dmg", 0.0)) * float(wd.get("rate", 0.0)) * float(wd.get("pellets", 1.0))
	t.approx(float(ws["dps"]), exp_dps, 1e-6, "dps sum")
	U.check_stats(t, ws, U.expected_stats(w), "all-weapons design")
	# Mods do not change compute_stats()'s part cost or dps (raw part stats).
	w.parts[u1]["mods"] = [{"id": "overcharge", "n": 3}]
	var ws2 := w.compute_stats()
	t.eq(ws2["cost"], ws["cost"], "compute_stats cost ignores weapon mods (part cost only)")
	t.approx(float(ws2["dps"]), float(ws["dps"]), 1e-9, "compute_stats dps ignores weapon mods")
	# Stat totals across every part type at once.
	var all := ShipDesign.new()
	var idx := 0
	for def_id: String in U.part_ids():
		var rot := idx % 4
		var cell := Vector2i((idx % 40) * 4, (idx / 40) * 4)
		if all.add_part(def_id, cell, rot) < 0:
			t.ok(false, "all-parts design could not place %s" % def_id)
		idx += 1
	var got_all := all.compute_stats()
	U.check_stats(t, got_all, U.expected_stats(all), "every part type once")
	t.eq(U.stats_sanity_problem(all, got_all), "", "every part type once stats sane")

func _test_big_design(t: TestCtx) -> void:
	# 5000-part mixed design: stats match the independent recomputation.
	var rng := RandomNumberGenerator.new()
	rng.seed = 0xB16B00B5
	var d := ShipDesign.new()
	d.add_part("cockpit", Vector2i(0, 0), 0)
	var ids := U.part_ids()
	var x := 1
	var y := 0
	var k := 0
	while d.part_count() < 5000 and y < 240:
		var def_id: String = ids[rng.randi_range(0, ids.size() - 1)]
		var rot := rng.randi_range(0, 3)
		var uid := d.add_part(def_id, Vector2i(x, y), rot)
		if uid > 0:
			if rng.randf() < 0.2:
				U.decorate_part(rng, d, uid)
			k += 1
		x += 4
		if x > 400:
			x = rng.randi_range(0, 3)
			y += 4
	t.eq(d.part_count(), 5000, "built a 5000-part mixed design")
	var t0 := Time.get_ticks_usec()
	var got := d.compute_stats()
	var ms := (Time.get_ticks_usec() - t0) / 1000.0
	var exp := U.expected_stats(d)
	U.check_stats(t, got, exp, "5000-part mixed design")
	t.eq(U.stats_sanity_problem(d, got), "", "5000-part mixed stats sane")
	print("   [stats] 5000-part mixed compute_stats: %.2f ms" % ms)
