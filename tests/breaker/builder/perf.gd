extends RefCounted
## Breaker (builder): performance numbers (attack 7).

const U := preload("res://tests/breaker/builder/util.gd")

func _build_big(rng: RandomNumberGenerator) -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "Leviathan Perf"
	d.kind = "ship"
	d.add_part("cockpit", Vector2i(0, 0), 0)
	for y in 50:
		for x in 100:
			if x == 0 and y == 0:
				continue
			d.add_part("hull", Vector2i(x, y), 0)
	return d

func run(t: TestCtx) -> void:
	_test_stats_300_edits(t)
	_test_validate_big(t)
	_test_blueprint_cycles(t)

func _test_stats_300_edits(t: TestCtx) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 0x9E4F
	var d := _build_big(rng)
	t.eq(d.part_count(), 5000, "perf: built 5000-part design")
	var swap_defs: Array[String] = ["hull", "armor", "thruster_m", "thruster_s", "reactor_s", "battery", "wpn_pulse", "cargo_s", "solar", "radiator", "gyro", "sensor", "fuel_tank", "shield_s", "strut"]
	var uids: Array = d.parts.keys()
	var worst_ms := 0.0
	var worst_edit := -1
	var total_ms := 0.0
	var first_ms := 0.0
	for i in 300:
		# One random edit: remove a random part, then place a random 1x1 part in the freed cell.
		var uid := int(uids[rng.randi_range(0, uids.size() - 1)])
		var p: Dictionary = d.parts[uid]
		var cell: Vector2i = p.get("cell", Vector2i.ZERO)
		if not d.remove_part(uid):
			t.ok(false, "perf edit %d: remove failed" % i)
			continue
		var def_id: String = swap_defs[rng.randi_range(0, swap_defs.size() - 1)]
		var rot := rng.randi_range(0, 3)
		var new_uid := d.add_part(def_id, cell, rot)
		if new_uid < 0:
			new_uid = d.add_part("hull", cell, 0)
		if new_uid < 0:
			t.ok(false, "perf edit %d: re-add failed" % i)
			continue
		uids[uids.find(uid)] = new_uid
		var t0 := Time.get_ticks_usec()
		var s := d.compute_stats()
		var ms := float(Time.get_ticks_usec() - t0) / 1000.0
		if i == 0:
			first_ms = ms
		total_ms += ms
		if ms > worst_ms:
			worst_ms = ms
			worst_edit = i
		if int(s.get("part_count", 0)) != 5000 or not is_finite(float(s.get("mass", NAN))) or not is_finite(float(s.get("inertia", NAN))):
			t.ok(false, "perf edit %d seed=%d: bad stats part_count=%s mass=%s inertia=%s" % [i, 999, str(s.get("part_count")), str(s.get("mass")), str(s.get("inertia"))])
	t.eq(d.part_count(), 5000, "perf: design still 5000 parts after 300 edits")
	var avg_ms := total_ms / 300.0
	t.ok(worst_ms < 1500.0, "perf: worst compute_stats after an edit on 5000 parts under 1500 ms (%.2f ms at edit %d)" % [worst_ms, worst_edit])
	print("   [perf] compute_stats after 300 random edits on 5000 parts: avg %.2f ms, worst %.2f ms (edit %d), first %.2f ms" % [avg_ms, worst_ms, worst_edit, first_ms])
	# Cache hit (no edit) for reference.
	var t1 := Time.get_ticks_usec()
	var cached := d.compute_stats()
	var cache_ms := float(Time.get_ticks_usec() - t1) / 1000.0
	t.eq(int(cached.get("part_count", 0)), 5000, "perf: cached stats valid")
	print("   [perf] compute_stats cache hit (5000 parts, deep duplicate): %.3f ms" % cache_ms)

func _test_validate_big(t: TestCtx) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 0x9E50
	var d := _build_big(rng)
	# Warm up once, then time 10 calls (each recomputes fresh validation, stats are cached).
	var v0 := d.validate()
	t.ok(bool(v0.get("ok", false)), "perf: 5000-part design validates")
	var worst_ms := 0.0
	var total_ms := 0.0
	for i in 10:
		var t0 := Time.get_ticks_usec()
		var v := d.validate()
		var ms := float(Time.get_ticks_usec() - t0) / 1000.0
		total_ms += ms
		worst_ms = maxf(worst_ms, ms)
		t.ok(bool(v.get("ok", false)), "perf validate call %d ok" % i)
	# Cold validation (stats invalidated).
	d._invalidate()
	var t1 := Time.get_ticks_usec()
	var vc := d.validate()
	var cold_ms := float(Time.get_ticks_usec() - t1) / 1000.0
	t.ok(bool(vc.get("ok", false)), "perf: cold validate ok")
	t.ok(worst_ms < 2000.0, "perf: worst validate on 5000 parts under 2000 ms (%.2f ms)" % worst_ms)
	print("   [perf] validate on 5000 parts: avg %.2f ms, worst %.2f ms, cold %.2f ms" % [total_ms / 10.0, worst_ms, cold_ms])
	# BuilderModel.validate() (adds power-deficit warning + items) on the same design.
	var m := BuilderModel.new(d)
	var t2 := Time.get_ticks_usec()
	var mv := m.validate()
	var model_val_ms := float(Time.get_ticks_usec() - t2) / 1000.0
	t.eq(bool(mv.get("ok", true)), bool(v0.get("ok", false)), "perf: model.validate agrees with design.validate")
	print("   [perf] BuilderModel.validate on 5000 parts: %.2f ms" % model_val_ms)
	# Also a 5000-part checkerboard (worst case for connected_groups: 5000 groups).
	var cb := ShipDesign.new()
	var placed := 1
	cb.add_part("cockpit", Vector2i(0, 0), 0)
	var y := 0
	while placed < 5000:
		for x in range(0, 250, 2):
			if x == 0 and y == 0:
				continue
			if cb.add_part("hull", Vector2i(x, y * 2), 0) > 0:
				placed += 1
				if placed >= 5000:
					break
		y += 1
		if y > 100:
			break
	t.eq(cb.part_count(), 5000, "perf: 5000-part checkerboard built")
	var t3 := Time.get_ticks_usec()
	var vcb := cb.validate()
	var cb_ms := float(Time.get_ticks_usec() - t3) / 1000.0
	t.ok(not bool(vcb.get("ok", true)), "perf: 5000-part checkerboard invalid")
	t.eq((vcb.get("errors", []) as Array).size(), 4999, "perf: checkerboard reports 4999 disconnected errors")
	t.ok(cb_ms < 2000.0, "perf: validate on 5000-island checkerboard under 2000 ms (%.2f ms)" % cb_ms)
	print("   [perf] validate on 5000-island checkerboard (4999 errors): %.2f ms" % cb_ms)

func _test_blueprint_cycles(t: TestCtx) -> void:
	# 200 encode/decode cycles on a mixed ~150-part design.
	var rng := RandomNumberGenerator.new()
	rng.seed = 0x9E51
	var d := ShipDesign.new()
	d.name = "Cycle Ship"
	d.kind = "ship"
	d.add_part("cockpit", Vector2i(0, 0), 0)
	for x in range(1, 150):
		var def_id := "hull"
		if x % 10 == 0:
			def_id = "wpn_pulse"
		elif x % 15 == 0:
			def_id = "thruster_l"
		if def_id == "thruster_l":
			continue
		var uid := d.add_part(def_id, Vector2i(x, 0), 0)
		if uid > 0:
			U.decorate_part(rng, d, uid)
	d.add_part("thruster_l", Vector2i(0, 2), 0)
	d.add_part("reactor_l", Vector2i(3, 2), 0)
	t.ok(d.part_count() > 140, "perf: ~150-part mixed design built (%d parts)" % d.part_count())
	var dd := d.to_dict()
	var worst_enc := 0.0
	var worst_dec := 0.0
	var total_ms := 0.0
	var ok_cycles := 0
	for i in 200:
		var t0 := Time.get_ticks_usec()
		var bp := d.to_blueprint()
		var enc_ms := float(Time.get_ticks_usec() - t0) / 1000.0
		t0 = Time.get_ticks_usec()
		var back := ShipDesign.from_blueprint(bp)
		var dec_ms := float(Time.get_ticks_usec() - t0) / 1000.0
		worst_enc = maxf(worst_enc, enc_ms)
		worst_dec = maxf(worst_dec, dec_ms)
		total_ms += enc_ms + dec_ms
		if back != null and back.to_dict() == dd:
			ok_cycles += 1
		else:
			t.ok(false, "perf: blueprint cycle %d mismatch" % i)
	t.eq(ok_cycles, 200, "perf: 200 blueprint cycles round-trip exactly (%d parts)" % d.part_count())
	t.ok(worst_enc + worst_dec < 200.0, "perf: worst blueprint cycle on %d parts under 200 ms (enc %.2f + dec %.2f)" % [d.part_count(), worst_enc, worst_dec])
	print("   [perf] 200 blueprint cycles on %d parts: total %.1f ms, worst encode %.2f ms, worst decode %.2f ms" % [d.part_count(), total_ms, worst_enc, worst_dec])
	# 5 cycles on the 5000-part hull grid (to bound run time).
	var big := _build_big(rng)
	var big_dd := big.to_dict()
	var worst_big_enc := 0.0
	var worst_big_dec := 0.0
	var big_ok := true
	for i in 5:
		var t1 := Time.get_ticks_usec()
		var bp2 := big.to_blueprint()
		var enc2 := float(Time.get_ticks_usec() - t1) / 1000.0
		t1 = Time.get_ticks_usec()
		var back2 := ShipDesign.from_blueprint(bp2)
		var dec2 := float(Time.get_ticks_usec() - t1) / 1000.0
		worst_big_enc = maxf(worst_big_enc, enc2)
		worst_big_dec = maxf(worst_big_dec, dec2)
		if back2 == null or back2.to_dict() != big_dd:
			big_ok = false
	t.ok(big_ok, "perf: 5000-part blueprint cycles round-trip exactly")
	t.ok(worst_big_enc + worst_big_dec < 1000.0, "perf: worst 5000-part blueprint cycle under 1000 ms (enc %.2f + dec %.2f)" % [worst_big_enc, worst_big_dec])
	print("   [perf] 5000-part blueprint cycle (x5): worst encode %.2f ms, worst decode %.2f ms, bp length %d" % [worst_big_enc, worst_big_dec, big.to_blueprint().length()])
