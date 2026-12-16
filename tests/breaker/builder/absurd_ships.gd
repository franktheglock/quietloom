extends RefCounted
## Breaker (builder): absurd ships and validation (attacks 1 and 3 of the brief).

const U := preload("res://tests/breaker/builder/util.gd")

func run(t: TestCtx) -> void:
	_test_single_parts(t)
	_test_cap_and_solid_block(t)
	_test_coordinate_limits(t)
	_test_long_lines(t)
	_test_checkerboard_and_islands(t)
	_test_every_part_every_rotation(t)
	_test_packed_3x3(t)
	_test_only_cockpits(t)
	_test_validation(t)
	_test_examples(t)
	_test_clone_extract(t)
	_test_misc_api(t)

func _stats_ok(t: TestCtx, d: ShipDesign, tag: String) -> void:
	var got := d.compute_stats()
	var exp := U.expected_stats(d)
	U.check_stats(t, got, exp, tag)
	var prob := U.stats_sanity_problem(d, got)
	t.eq(prob, "", tag + ": stats sanity")
	var gprob := U.geometry_problem(d)
	t.eq(gprob, "", tag + ": geometry")

func _test_single_parts(t: TestCtx) -> void:
	var ids := U.part_ids()
	t.gt(float(ids.size()), 50.0, "DB has part defs")
	for def_id: String in ids:
		for rot in 4:
			var d := ShipDesign.new()
			var uid := d.add_part(def_id, Vector2i(0, 0), rot)
			t.ok(uid > 0, "single part %s rot %d places" % [def_id, rot])
			var cells := d.part_cells(uid)
			var size := DB.part_size(def_id, rot)
			t.eq(cells.size(), size.x * size.y, "single %s rot %d footprint area" % [def_id, rot])
			t.eq(d.bounds(), Rect2i(0, 0, size.x, size.y), "single %s rot %d bounds" % [def_id, rot])
			t.eq(U.geometry_problem(d), "", "single %s rot %d geometry" % [def_id, rot])
			var v := d.validate()
			t.ok(v.has("ok") and v.has("errors") and v.has("warnings"), "single %s rot %d validate keys" % [def_id, rot])
			var st := d.compute_stats()
			U.check_stats(t, st, U.expected_stats(d), "single %s rot %d" % [def_id, rot])
			t.eq(U.stats_sanity_problem(d, st), "", "single %s rot %d stats sane" % [def_id, rot])
			t.ok(d.remove_part(uid), "single %s rot %d removes" % [def_id, rot])
			t.eq(d.part_count(), 0, "single %s rot %d empty after remove" % [def_id, rot])
			t.eq(d.part_at(Vector2i(0, 0)), 0, "single %s rot %d cell cleared" % [def_id, rot])
	# Unknown def names are refused and change nothing.
	for bad: String in ["", "ghost", "Hull", "HULL", "hull ", "st_core2", "cockpit\t"]:
		var d2 := ShipDesign.new()
		t.eq(d2.add_part(bad, Vector2i(0, 0), 0), -1, "unknown def '%s' refused" % bad)
		t.eq(d2.part_count(), 0, "unknown def '%s' leaves design empty" % bad)
	# Empty design stats.
	var e := ShipDesign.new()
	var es := e.compute_stats()
	t.eq(U.stats_sanity_problem(e, es), "", "empty design stats sane")
	t.eq(float(es.get("mass", -1.0)), 0.0, "empty design mass 0")
	t.eq(int(es.get("part_count", -1)), 0, "empty design part_count 0")
	t.eq(es.get("weapons", ["x"]), [], "empty design weapons []")
	t.eq(es.get("cost", {"x": 1}), {}, "empty design cost {}")
	U.check_stats(t, es, U.expected_stats(e), "empty design")
	t.eq(e.bounds(), Rect2i(0, 0, 0, 0), "empty bounds zero rect")
	t.eq(e.connected_groups().size(), 0, "empty connected_groups 0")
	t.eq(e.core_uids(), [] as Array[int], "empty core_uids")
	t.eq(e.part_cells(1), [] as Array[Vector2i], "missing uid part_cells []")
	t.eq(e.get_part(1), {}, "missing uid get_part {}")
	t.ok(not e.remove_part(1), "remove missing uid false")
	t.ok(not e.move_part(1, Vector2i.ZERO, 0), "move missing uid false")

func _test_cap_and_solid_block(t: TestCtx) -> void:
	# 6000-part cap: try to fill a solid 100x100 block; only 6000 may fit.
	var d := ShipDesign.new()
	d.add_part("cockpit", Vector2i(0, 0), 0)
	for y in 100:
		for x in 100:
			if x == 0 and y == 0:
				continue
			d.add_part("hull", Vector2i(x, y), 0)
	t.eq(d.part_count(), ShipDesign.MAX_PARTS, "solid 100x100 block stops at 6000 parts")
	t.eq(d.bounds(), Rect2i(0, 0, 100, 60), "first 6000 cells fill 100x60 rows")
	t.eq(int(d.part_at(Vector2i(99, 59)) != 0), 1, "last cell of row 59 filled")
	t.eq(d.part_at(Vector2i(0, 60)), 0, "cell past cap left empty")
	t.eq(d.part_at(Vector2i(99, 99)), 0, "far cell past cap left empty")
	var before_uid := d.next_uid
	t.eq(d.add_part("hull", Vector2i(0, 60), 0), -1, "6001st part refused")
	t.eq(d.add_part("hangar", Vector2i(0, 60), 0), -1, "6001st multi-cell part refused")
	t.eq(d.part_count(), 6000, "cap holds after refused adds")
	t.eq(d.next_uid, before_uid, "refused add does not consume a uid")
	t.eq(U.geometry_problem(d), "", "6000-part block geometry")
	var gp := Time.get_ticks_msec()
	var groups := d.connected_groups()
	var grp_ms := Time.get_ticks_msec() - gp
	t.eq(groups.size(), 1, "6000-part block is one group")
	t.eq((groups[0] as Array).size(), 6000, "6000-part block group has 6000 uids")
	var vp := Time.get_ticks_msec()
	var v := d.validate()
	var val_ms := Time.get_ticks_msec() - vp
	t.ok(bool(v.get("ok", false)), "6000-part solid block with cockpit validates")
	t.eq((v.get("errors", []) as Array).size(), 0, "no errors on 6000-part block")
	t.ok((v.get("warnings", []) as Array).size() >= 1, "over-5000 warning present")
	print("   [absurd] 6000-part block: connected_groups %d ms, validate %d ms" % [grp_ms, val_ms])
	var sp := Time.get_ticks_msec()
	var st := d.compute_stats()
	print("   [absurd] 6000-part block: compute_stats %d ms" % (Time.get_ticks_msec() - sp))
	t.eq(int(st.get("part_count", 0)), 6000, "stats part_count 6000")
	t.eq(U.stats_sanity_problem(d, st), "", "6000-part block stats sane")
	t.eq(U.geometry_problem(d), "", "6000-part block geometry after stats")
	# Removing one frees a slot, adding the 6001st now succeeds.
	var victim := d.part_at(Vector2i(50, 50))
	t.ok(d.remove_part(victim), "remove one part from a full design")
	t.ok(d.add_part("hull", Vector2i(50, 50), 0) > 0, "slot reused after remove")
	t.eq(d.add_part("hull", Vector2i(0, 61), 0), -1, "full again after refill")
	# from_dict caps too.
	var arr: Array = []
	for i in 7000:
		arr.append({"uid": i + 1, "def": "hull", "cell": [i % 100, i / 100]})
	var loaded := ShipDesign.from_dict({"parts": arr})
	t.eq(loaded.part_count(), 6000, "from_dict caps at 6000 parts")
	t.eq(U.geometry_problem(loaded), "", "capped from_dict geometry")
	# BuilderModel refuses placement at the cap.
	var m := BuilderModel.new(d)
	t.ok(not m.can_place("hull", Vector2i(0, 99), 0), "can_place false at cap")
	t.ok(not m.place("hull", Vector2i(0, 99), 0), "model place refused at cap")
	t.eq(m.undo_depth(), 0, "refused cap placement adds no history")
	t.eq(U.geometry_problem(m.design), "", "model design geometry unchanged")

func _test_coordinate_limits(t: TestCtx) -> void:
	var lim := ShipDesign.MAX_CELL_COORD
	t.eq(lim, 10000, "MAX_CELL_COORD is 10000")
	var inside: Array[Vector2i] = [
		Vector2i(lim, 0), Vector2i(-lim, 0), Vector2i(0, lim), Vector2i(0, -lim),
		Vector2i(lim, lim), Vector2i(-lim, lim), Vector2i(lim, -lim), Vector2i(-lim, -lim),
	]
	for c: Vector2i in inside:
		var d := ShipDesign.new()
		var uid := d.add_part("hull", c, 0)
		t.ok(uid > 0, "add at limit %s accepted" % str(c))
		t.eq(d.part_at(c), uid, "part_at at limit %s" % str(c))
		t.eq(d.bounds(), Rect2i(c.x, c.y, 1, 1), "bounds at limit %s" % str(c))
		t.eq(d.move_part(uid, -c, 0), true, "move across origin from %s" % str(c))
		t.eq(d.part_at(-c), uid, "moved to opposite limit %s" % str(-c))
		t.eq(U.geometry_problem(d), "", "geometry at limit %s" % str(c))
		var rb := ShipDesign.from_dict(d.to_dict())
		t.eq(rb.to_dict(), d.to_dict(), "roundtrip at limit %s" % str(c))
	var outside: Array[Vector2i] = [
		Vector2i(lim + 1, 0), Vector2i(-lim - 1, 0), Vector2i(0, lim + 1), Vector2i(0, -lim - 1),
		Vector2i(lim + 1, lim + 1), Vector2i(-lim - 1, -lim - 1), Vector2i(1000000000, 0), Vector2i(-1000000000, 0),
		Vector2i(0, 1000000000), Vector2i(2147483647, 2147483647),
	]
	for c: Vector2i in outside:
		var d2 := ShipDesign.new()
		t.eq(d2.add_part("hull", c, 0), -1, "add beyond limit %s refused" % str(c))
		t.eq(d2.part_count(), 0, "nothing placed beyond limit %s" % str(c))
	# move beyond limit refused, part unchanged
	var dm := ShipDesign.new()
	var u := dm.add_part("hull", Vector2i(lim, 0), 0)
	var snap := dm.to_dict()
	t.ok(not dm.move_part(u, Vector2i(lim + 1, 0), 0), "move beyond limit refused")
	t.eq(dm.to_dict(), snap, "refused move leaves design unchanged")
	t.eq(dm.part_at(Vector2i(lim, 0)), u, "part still at limit after refused move")
	# from_dict accepts limit cells and drops cells beyond.
	var entries: Array = [
		{"uid": 1, "def": "hull", "cell": [lim, lim]},
		{"uid": 2, "def": "hull", "cell": [-lim, -lim]},
		{"uid": 3, "def": "hull", "cell": [lim + 1, 0]},
		{"uid": 4, "def": "hull", "cell": [0, -lim - 1]},
		{"uid": 5, "def": "hull", "cell": [1 << 40, 0]},
		{"uid": 6, "def": "hull", "cell": [-(1 << 40), 0]},
	]
	var fd := ShipDesign.from_dict({"parts": entries})
	t.eq(fd.part_count(), 2, "from_dict keeps only cells within the limit")
	t.ok(fd.part_at(Vector2i(lim, lim)) == 1, "from_dict kept +limit")
	t.ok(fd.part_at(Vector2i(-lim, -lim)) == 2, "from_dict kept -limit")
	# BUG: integer coordinates beyond int32 range wrap inside Vector2i instead of being rejected.
	var wrap := ShipDesign.from_dict({"parts": [{"uid": 1, "def": "hull", "cell": [4294967296, 7]}]})
	t.eq(wrap.part_count(), 0, "BUG from_dict rejects cell x=2^32 (wrapped to (0,7) instead)")
	t.eq(wrap.part_at(Vector2i(0, 7)), 0, "BUG no wrapped part at (0,7) for cell [2^32,7]")
	var wrap2 := ShipDesign.from_dict({"parts": [{"uid": 1, "def": "hull", "cell": Vector2(4294967296.0, 0.0)}]})
	t.eq(wrap2.part_count(), 0, "BUG from_dict rejects Vector2 cell x=2^32")
	# Multi-cell part anchored at the limit: anchor rule holds, bounds cover the full footprint.
	var db := ShipDesign.new()
	var bu := db.add_part("hangar", Vector2i(lim, lim), 0)
	t.ok(bu > 0, "3x3 part anchored at the limit accepted")
	t.eq(db.bounds(), Rect2i(lim, lim, 3, 3), "bounds include the 3x3 footprint past the anchor limit")
	t.eq(db.part_cells(bu).size(), 9, "3x3 cells past limit counted")
	var backb := ShipDesign.from_dict(db.to_dict())
	t.eq(backb.to_dict(), db.to_dict(), "blueprint-style roundtrip of limit-anchored 3x3")
	# Model agrees on limits.
	var mm := BuilderModel.new(ShipDesign.new())
	t.ok(mm.place("hull", Vector2i(-lim, lim), 0), "model places at limit")
	t.ok(not mm.place("hull", Vector2i(0, lim + 1), 0), "model refuses beyond limit")
	t.ok(not mm.move(1, Vector2i(lim + 1, lim + 1), 0), "model move beyond limit refused")

func _test_long_lines(t: TestCtx) -> void:
	# 1 x 3000 horizontal line.
	var h := ShipDesign.new()
	var cu := h.add_part("cockpit", Vector2i(1500, 0), 0)
	for x in 3000:
		if x == 1500:
			continue
		if h.add_part("hull", Vector2i(x, 0), 0) < 0:
			t.ok(false, "horizontal line: add failed at x=%d" % x)
			break
	t.eq(h.part_count(), 3000, "1x3000 line has 3000 parts")
	t.eq(h.bounds(), Rect2i(0, 0, 3000, 1), "1x3000 bounds")
	t.eq(h.connected_groups().size(), 1, "1x3000 is one connected group")
	var vh := h.validate()
	t.ok(bool(vh.get("ok", false)), "1x3000 line with cockpit validates")
	t.eq(U.geometry_problem(h), "", "1x3000 geometry")
	var sh := h.compute_stats()
	t.eq(int(sh.get("part_count", 0)), 3000, "1x3000 stats part_count")
	U.check_stats(t, sh, U.expected_stats(h), "1x3000 stats")
	t.ok(bool(sh.get("com") is Vector2) and absf((sh["com"] as Vector2).x - 1500.0 * C.PART) < 0.1, "1x3000 com near line centre (got %s)" % str(sh.get("com")))
	var bph := h.to_blueprint()
	var h2 := ShipDesign.from_blueprint(bph)
	t.ok(h2 != null, "1x3000 blueprint decodes")
	if h2 != null:
		t.eq(h2.to_dict(), h.to_dict(), "1x3000 blueprint roundtrips exactly")
	# 3000 x 1 vertical line.
	var v := ShipDesign.new()
	v.add_part("cockpit", Vector2i(0, 1500), 0)
	for y in 3000:
		if y == 1500:
			continue
		if v.add_part("hull", Vector2i(0, y), 0) < 0:
			t.ok(false, "vertical line: add failed at y=%d" % y)
			break
	t.eq(v.part_count(), 3000, "3000x1 line has 3000 parts")
	t.eq(v.bounds(), Rect2i(0, 0, 1, 3000), "3000x1 bounds")
	t.eq(v.connected_groups().size(), 1, "3000x1 is one connected group")
	t.ok(bool(v.validate().get("ok", false)), "3000x1 line with cockpit validates")
	t.eq(U.geometry_problem(v), "", "3000x1 geometry")
	U.check_stats(t, v.compute_stats(), U.expected_stats(v), "3000x1 stats")

func _test_checkerboard_and_islands(t: TestCtx) -> void:
	# Checkerboard: 6000 pairwise-disconnected single cells.
	var cb := ShipDesign.new()
	var cockpit_cell := Vector2i(0, 0)
	cb.add_part("cockpit", cockpit_cell, 0)
	var count := 1
	var y := 0
	while count < 6000:
		for x in 141:
			if (x + y) % 2 != 0:
				continue
			if x == 0 and y == 0:
				continue
			if cb.add_part("hull", Vector2i(x, y), 0) > 0:
				count += 1
				if count >= 6000:
					break
		y += 1
		if y > 200:
			break
	t.eq(cb.part_count(), 6000, "checkerboard 6000 parts")
	var t0 := Time.get_ticks_msec()
	var groups := cb.connected_groups()
	var grp_ms := Time.get_ticks_msec() - t0
	t.eq(groups.size(), 6000, "checkerboard has 6000 groups")
	t.eq(U.geometry_problem(cb), "", "checkerboard geometry")
	t0 = Time.get_ticks_msec()
	var v := cb.validate()
	var val_ms := Time.get_ticks_msec() - t0
	t.ok(not bool(v.get("ok", true)), "checkerboard invalid")
	t.eq((v.get("errors", []) as Array).size(), 5999, "checkerboard reports 5999 disconnected errors")
	print("   [absurd] checkerboard 6000: groups %d ms, validate %d ms" % [grp_ms, val_ms])
	# Core + 4999 disconnected islands (5x1000-ish sparse grid, even spacing).
	var isl := ShipDesign.new()
	isl.add_part("cockpit", Vector2i(0, 0), 0)
	var placed := 1
	var step := 2
	var rows := 0
	while placed < 5000:
		for x in range(0, 250, step):
			if rows == 0 and x == 0:
				continue
			if isl.add_part("hull", Vector2i(x, rows * step), 0) > 0:
				placed += 1
				if placed >= 5000:
					break
		rows += 1
		if rows > 200:
			break
	t.eq(isl.part_count(), 5000, "core + 4999 islands has 5000 parts")
	var t1 := Time.get_ticks_msec()
	var ig := isl.connected_groups()
	var vi := isl.validate()
	var island_ms := Time.get_ticks_msec() - t1
	t.eq(ig.size(), 5000, "core + 4999 islands -> 5000 groups")
	t.ok(not bool(vi.get("ok", true)), "core + islands invalid")
	t.eq((vi.get("errors", []) as Array).size(), 4999, "4999 disconnected errors for islands")
	print("   [absurd] 5000 islands: groups+validate %d ms" % island_ms)

func _test_every_part_every_rotation(t: TestCtx) -> void:
	# Every def in every rotation, including all multi-cell parts, placed next to a core so the
	# design is valid and stats match.
	var ids := U.part_ids()
	var multi := U.multi_cell_ids()
	t.gt(float(multi.size()), 5.0, "there are multi-cell parts")
	for def_id: String in ids:
		for rot in 4:
			var d := ShipDesign.new()
			d.add_part("cockpit", Vector2i(0, 0), 0)
			var cell := Vector2i(1, 0)
			var uid := d.add_part(def_id, cell, rot)
			t.ok(uid > 0, "place %s rot %d next to cockpit" % [def_id, rot])
			if uid < 0:
				continue
			var sz := DB.part_size(def_id, rot)
			var exp_cells: Array[Vector2i] = []
			for dy in sz.y:
				for dx in sz.x:
					exp_cells.append(cell + Vector2i(dx, dy))
			t.eq(d.part_cells(uid), exp_cells, "%s rot %d cells" % [def_id, rot])
			t.eq(d.bounds(), Rect2i(0, 0, 1 + sz.x, maxi(1, sz.y)), "%s rot %d bounds" % [def_id, rot])
			t.eq(U.geometry_problem(d), "", "%s rot %d geometry" % [def_id, rot])
			if def_id != "cockpit":
				var dv := d.validate()
				t.eq((dv.get("errors", []) as Array).size(), 0, "%s rot %d connected to cockpit without errors" % [def_id, rot])
			U.check_stats(t, d.compute_stats(), U.expected_stats(d), "%s rot %d stats" % [def_id, rot])
			# Rotation normalisation: rot + 4k is equivalent, negative rotates backwards.
			var d2 := ShipDesign.new()
			var u2 := d2.add_part(def_id, cell, rot + 8)
			t.eq(d2.part_cells(u2), exp_cells, "%s rot+8 same footprint as rot %d" % [def_id, rot])
			var d3 := ShipDesign.new()
			var u3 := d3.add_part(def_id, cell, -1)
			t.eq(d3.part_cells(u3), d3.footprint(def_id, cell, 3), "%s rot -1 equals rot 3" % def_id)
			t.eq(int(d3.parts[u3]["rot"]), 3, "%s rot -1 stored as 3" % def_id)
	# Move / rotate multi-cell parts through all 4 rotations in a tight space.
	for def_id: String in multi:
		var d := ShipDesign.new()
		var uid := d.add_part(def_id, Vector2i(5, 5), 0)
		var ok_all := true
		for rot in 4:
			if not d.move_part(uid, Vector2i(5, 5), rot):
				ok_all = false
			if U.geometry_problem(d) != "":
				ok_all = false
		t.ok(ok_all, "multi-cell %s moves through all 4 rotations" % def_id)

func _test_packed_3x3(t: TestCtx) -> void:
	var three: Array[String] = []
	for k: Variant in DB.parts:
		var s: Array = (DB.parts[k] as Dictionary).get("size", [1, 1])
		if int(s[0]) == 3 and int(s[1]) == 3:
			three.append(str(k))
	three.sort()
	t.ok(three.size() >= 4, "at least 4 3x3 part types")
	# 8x8 grid of 3x3 parts packed edge to edge (each rotation), touching a cockpit.
	var d := ShipDesign.new()
	d.add_part("cockpit", Vector2i(-1, 0), 0)
	var idx := 0
	for gy in 8:
		for gx in 8:
			var def_id: String = three[idx % three.size()]
			var rot := (gx + gy) % 4
			var uid := d.add_part(def_id, Vector2i(gx * 3, gy * 3), rot)
			if uid < 0:
				t.ok(false, "packed 3x3 failed at grid (%d,%d) def %s rot %d" % [gx, gy, def_id, rot])
			idx += 1
	t.eq(d.part_count(), 65, "core + 64 packed 3x3 parts")
	t.eq(d.bounds(), Rect2i(-1, 0, 25, 24), "packed 3x3 bounds")
	t.eq(d.connected_groups().size(), 1, "packed 3x3 grid is one connected group")
	t.eq(U.geometry_problem(d), "", "packed 3x3 geometry")
	var v := d.validate()
	t.eq((v.get("errors", []) as Array).size(), 0, "packed 3x3 grid validates")
	U.check_stats(t, d.compute_stats(), U.expected_stats(d), "packed 3x3 stats")
	# Overlap attempts between packed 3x3 parts are refused.
	var dup := d.add_part("hangar", Vector2i(0, 0), 0)
	t.eq(dup, -1, "overlapping 3x3 placement refused")
	t.ok(d.add_part("hull", Vector2i(24, 23), 0) > 0, "cell right after packed grid is free")
	# Station made only of a docked 3x3 ring around a station core.
	var st := ShipDesign.new()
	st.kind = "station"
	st.add_part("st_core", Vector2i(0, 0), 0)
	st.add_part("st_market", Vector2i(2, 0), 0)
	st.add_part("st_shipyard", Vector2i(0, 2), 0)
	var sv := st.validate()
	t.ok(bool(sv.get("ok", false)), "station with packed 3x3 services validates")
	t.eq(st.connected_groups().size(), 1, "station services connected")

func _test_only_cockpits(t: TestCtx) -> void:
	# A ship that is nothing but cockpits: 6000 of them.
	var d := ShipDesign.new()
	d.kind = "ship"
	for y in 60:
		for x in 100:
			d.add_part("cockpit", Vector2i(x, y), 0)
	t.eq(d.part_count(), 6000, "6000 cockpits placed")
	t.eq(d.core_uids().size(), 6000, "core_uids lists all 6000 cockpits")
	t.eq(d.connected_groups().size(), 1, "6000 cockpits one group")
	var v := d.validate()
	t.ok(bool(v.get("ok", false)), "ship of only cockpits is valid")
	t.eq((v.get("errors", []) as Array).size(), 0, "no errors for only-cockpit ship")
	t.ok((v.get("warnings", []) as Array).size() >= 1, "warnings for only-cockpit ship")
	t.eq(U.geometry_problem(d), "", "only-cockpit geometry")
	U.check_stats(t, d.compute_stats(), U.expected_stats(d), "6000 cockpits stats")
	# 6000 drone cores on a "ship" -> no pilot core error.
	var dc := ShipDesign.new()
	for x in 100:
		dc.add_part("drone_core", Vector2i(x, 0), 0)
	var dcv := dc.validate()
	t.ok(not bool(dcv.get("ok", true)), "ship with only drone cores is invalid")
	# Drone 24 vs 25 parts.
	var dr := ShipDesign.new()
	dr.kind = "drone"
	dr.add_part("drone_core", Vector2i(0, 0), 0)
	for x in range(1, 24):
		dr.add_part("hull", Vector2i(x, 0), 0)
	t.eq(dr.part_count(), 24, "drone with 24 parts")
	var v24 := dr.validate()
	t.ok(bool(v24.get("ok", false)), "drone with 24 parts valid")
	dr.add_part("hull", Vector2i(24, 0), 0)
	t.eq(dr.part_count(), 25, "drone with 25 parts")
	var v25 := dr.validate()
	t.ok(not bool(v25.get("ok", true)), "drone with 25 parts invalid")
	var has_limit := false
	for e_v: Variant in v25.get("errors", []):
		if str(e_v).contains("24") or str(e_v).to_lower().contains("drone"):
			has_limit = true
	t.ok(has_limit, "drone 25-part error mentions the limit")
	# Same 25-part connected layout as a ship is fine.
	var sh := ShipDesign.new()
	sh.kind = "ship"
	sh.add_part("cockpit", Vector2i(0, 0), 0)
	for x in range(1, 25):
		sh.add_part("hull", Vector2i(x, 0), 0)
	t.ok(bool(sh.validate().get("ok", false)), "25-part ship valid (limit is drone-only)")

func _test_validation(t: TestCtx) -> void:
	# Required core by kind.
	var cases: Array = [
		["ship", "cockpit", true],
		["ship", "drone_core", false],
		["ship", "st_core", false],
		["mothership", "cockpit", true],
		["mothership", "drone_core", false],
		["drone", "drone_core", true],
		["drone", "cockpit", false],
		["station", "st_core", true],
		["station", "cockpit", false],
	]
	for c_v: Variant in cases:
		var c: Array = c_v
		var d := ShipDesign.new()
		d.kind = str(c[0])
		d.add_part(str(c[1]), Vector2i(0, 0), 0)
		var v := d.validate()
		t.eq(bool(v.get("ok", false)), bool(c[2]), "%s with core %s -> ok=%s" % [str(c[0]), str(c[1]), str(c[2])])
		if not bool(c[2]):
			t.gt(float((v.get("errors", []) as Array).size()), 0.0, "%s with core %s has errors" % [str(c[0]), str(c[1])])
	# Unknown kind falls back to requiring a pilot core.
	var uk := ShipDesign.new()
	uk.kind = "carrier"
	uk.add_part("drone_core", Vector2i(0, 0), 0)
	t.ok(not bool(uk.validate().get("ok", true)), "unknown kind with drone core is invalid")
	uk.add_part("cockpit", Vector2i(1, 0), 0)
	t.ok(bool(uk.validate().get("ok", false)), "unknown kind with cockpit is valid")
	# No parts at all.
	var empty := ShipDesign.new()
	var ev := empty.validate()
	t.ok(not bool(ev.get("ok", true)), "empty design invalid")
	t.gt(float((ev.get("errors", []) as Array).size()), 0.0, "empty design has core error")
	# Disconnected part.
	var disc := ShipDesign.new()
	disc.add_part("cockpit", Vector2i(0, 0), 0)
	disc.add_part("hull", Vector2i(1, 0), 0)
	disc.add_part("hull", Vector2i(5, 5), 0)
	var dv := disc.validate()
	t.ok(not bool(dv.get("ok", true)), "disconnected part invalid")
	var disc_err := ""
	for e_v: Variant in dv.get("errors", []):
		if str(e_v).contains("not connected"):
			disc_err = str(e_v)
	t.ok(disc_err != "", "disconnected error present")
	t.ok(disc_err.contains("(5,5)"), "disconnected error names the offending cell (got '%s')" % disc_err)
	# Diagonal-only touch is NOT connected (4-neighbour adjacency).
	var diag := ShipDesign.new()
	diag.add_part("cockpit", Vector2i(0, 0), 0)
	diag.add_part("hull", Vector2i(1, 1), 0)
	t.ok(not bool(diag.validate().get("ok", true)), "diagonal-only part counts as disconnected")
	# Disconnected multi-cell island reports the whole island's cell.
	var isl := ShipDesign.new()
	isl.add_part("cockpit", Vector2i(0, 0), 0)
	isl.add_part("thruster_l", Vector2i(10, 10), 0)
	isl.add_part("hull", Vector2i(12, 10), 0)
	var iv := isl.validate()
	var ierr := ""
	for e_v: Variant in iv.get("errors", []):
		if str(e_v).contains("not connected"):
			ierr = str(e_v)
	t.ok(ierr.contains("2 part(s)"), "multi-cell island error counts 2 parts (got '%s')" % ierr)
	t.ok(ierr.contains("(10,10)") or ierr.contains("(12,10)"), "island error names a cell in the island (got '%s')" % ierr)
	# Unknown defs via from_dict are dropped.
	var uf := ShipDesign.from_dict({"parts": [
		{"uid": 1, "def": "cockpit", "cell": [0, 0]},
		{"uid": 2, "def": "ghost", "cell": [1, 0]},
		{"uid": 3, "def": "ghost2", "cell": [2, 0]},
	]})
	t.eq(uf.part_count(), 1, "from_dict drops unknown defs")
	t.ok(bool(uf.validate().get("ok", false)), "design from from_dict with only unknown extras validates")
	var ug := ShipDesign.from_dict({"parts": [{"uid": 1, "def": "ghost", "cell": [0, 0]}]})
	t.eq(ug.part_count(), 0, "from_dict with only unknown defs is empty")
	t.ok(not bool(ug.validate().get("ok", true)), "from_dict with only unknown defs invalid (no core)")
	# Unknown def smuggled straight into parts is rejected by validate(), not crashed on.
	var smug := ShipDesign.from_dict({"parts": [{"uid": 1, "def": "cockpit", "cell": [0, 0]}]})
	smug.parts[99] = {"def": "ghost", "cell": Vector2i(5, 5), "rot": 0, "key": "", "toggle": false, "channel": "", "mods": [], "paint": 0, "custom": {}}
	var sv := smug.validate()
	t.ok(not bool(sv.get("ok", true)), "smuggled unknown def makes design invalid")
	var unk_err := false
	for e_v: Variant in sv.get("errors", []):
		if str(e_v).contains("Unknown part") and str(e_v).contains("ghost"):
			unk_err = true
	t.ok(unk_err, "unknown def reported as 'Unknown part'")
	var smug_stats := smug.compute_stats()
	t.eq(U.stats_sanity_problem(smug, smug_stats), "", "compute_stats ignores smuggled unknown def without NaN")
	t.eq(int(smug_stats.get("part_count", 0)), 2, "compute_stats part_count counts raw parts")
	t.eq(smug.bounds(), Rect2i(0, 0, 1, 1), "bounds ignores unknown defs")
	# A design made of unknown parts only has zero-size bounds and empty stats.
	var only_unk := ShipDesign.new()
	only_unk.parts[7] = {"def": "ghost", "cell": Vector2i(3, 3), "rot": 0}
	t.eq(only_unk.bounds(), Rect2i(0, 0, 0, 0), "bounds of only-unknown design is zero rect")
	t.ok(not bool(only_unk.validate().get("ok", true)), "only-unknown design invalid")
	# validate result shape.
	var okd := ShipDesign.new()
	okd.add_part("cockpit", Vector2i(0, 0), 0)
	var ov := okd.validate()
	t.ok(ov.has("ok") and ov.has("errors") and ov.has("warnings"), "validate returns ok/errors/warnings")
	t.ok(ov["ok"] is bool and ov["errors"] is Array and ov["warnings"] is Array, "validate result types")
	for e_v: Variant in ov["errors"]:
		t.ok(e_v is String, "error entries are Strings")
	for w_v: Variant in ov["warnings"]:
		t.ok(w_v is String, "warning entries are Strings")

func _test_examples(t: TestCtx) -> void:
	var all := ExampleDesigns.all()
	t.ok(all.has("wreck"), "ExampleDesigns has wreck")
	t.ok(all.has("starter_ship"), "ExampleDesigns has starter_ship")
	for key_v: Variant in all:
		var key := str(key_v)
		var ex_v: Variant = all[key_v]
		t.ok(ex_v is ShipDesign, "example %s is a ShipDesign" % key)
		if not (ex_v is ShipDesign):
			continue
		var ex: ShipDesign = ex_v
		var v := ex.validate()
		if key == "wreck":
			t.ok(not bool(v.get("ok", true)), "example wreck is invalid")
			t.gt(float((v.get("errors", []) as Array).size()), 0.0, "wreck has validation errors")
			continue
		t.ok(bool(v.get("ok", false)), "example %s validates (errors=%s)" % [key, str(v.get("errors", []))])
		t.eq(U.geometry_problem(ex), "", "example %s geometry" % key)
		U.check_stats(t, ex.compute_stats(), U.expected_stats(ex), "example %s stats" % key)
		t.eq(U.stats_sanity_problem(ex, ex.compute_stats()), "", "example %s stats sane" % key)
		var d := ex.to_dict()
		t.eq(Save.check(d), "", "example %s to_dict JSON-safe" % key)
		var parsed: Variant = JSON.parse_string(JSON.stringify(d))
		t.ok(parsed is Dictionary, "example %s JSON parses" % key)
		if parsed is Dictionary:
			var back := ShipDesign.from_dict(parsed)
			t.eq(back.to_dict(), d, "example %s dict roundtrip" % key)
		var bp := ex.to_blueprint()
		var b2 := ShipDesign.from_blueprint(bp)
		t.ok(b2 != null, "example %s blueprint decodes" % key)
		if b2 != null:
			t.eq(b2.to_dict(), d, "example %s blueprint roundtrip" % key)

func _test_clone_extract(t: TestCtx) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 0xB0A7D
	var d := U.random_connected_design(rng, 80, "ship", true)
	# Make sure there is at least one weapon with mods.
	var wuid := d.add_part("wpn_pulse", Vector2i(-3, -3), 0)
	d.parts[wuid]["mods"] = [{"id": "overcharge", "n": 2}, {"id": "homing", "n": 1}]
	d.compute_stats()
	var snap := d.to_dict()
	var c := d.clone()
	t.eq(c.to_dict(), snap, "clone equals original")
	t.eq(U.geometry_problem(c), "", "clone geometry")
	U.check_stats(t, c.compute_stats(), U.expected_stats(c), "clone stats")
	# Mutating the clone must not touch the original.
	c.remove_part(wuid)
	c.parts[int(c.parts.keys()[0])]["def"] = "hull"
	t.eq(d.to_dict(), snap, "original unchanged after mutating clone")
	U.check_stats(t, d.compute_stats(), U.expected_stats(d), "original stats after clone mutation")
	t.eq(U.geometry_problem(c), "", "mutated clone geometry")
	# Mutating returned stats must not poison the cache.
	var st1 := d.compute_stats()
	(st1["cost"] as Dictionary)["ferrite_plate"] = -999
	st1["mass"] = -1.0
	st1["weapons"].append(123456)
	var st2 := d.compute_stats()
	t.eq(U.stats_sanity_problem(d, st2), "", "stats cache not poisoned by caller mutation")
	U.check_stats(t, st2, U.expected_stats(d), "stats cache after caller mutation")
	# Extract a subset (never the core, so the remaining source still validates).
	var uids: Array = d.parts.keys()
	var subset: Array = []
	for i in range(0, uids.size(), 2):
		var u_i := int(uids[i])
		if str((d.parts[u_i] as Dictionary).get("def", "")) != "cockpit":
			subset.append(u_i)
	if not subset.has(wuid):
		subset.append(wuid)
	var sub := d.extract(subset)
	t.eq(sub.part_count(), subset.size(), "extract keeps the requested parts")
	t.eq(d.part_count(), uids.size() - subset.size(), "extract removes them from the source")
	t.eq(U.geometry_problem(sub), "", "extract result geometry")
	t.eq(U.geometry_problem(d), "", "extract source geometry")
	for u_v: Variant in subset:
		var u := int(u_v)
		t.ok(not d.parts.has(u), "extracted uid %d gone from source" % u)
		t.ok(sub.parts.has(u), "extracted uid %d present in result" % u)
		t.eq(sub.part_at(sub.parts[u]["cell"]), u, "extracted uid %d at its cell" % u)
		if u == wuid:
			t.eq(sub.parts[u]["mods"], [{"id": "overcharge", "n": 2}, {"id": "homing", "n": 1}], "extract preserves ordered mods")
	U.check_stats(t, sub.compute_stats(), U.expected_stats(sub), "extract result stats")
	U.check_stats(t, d.compute_stats(), U.expected_stats(d), "extract source stats")
	t.ok(d.add_part("hull", Vector2i(-5, -5), 0) > 0, "source usable after extract")
	t.ok(sub.add_part("hull", Vector2i(-5, -5), 0) > 0, "extracted design usable after extract")
	# Extracting everything empties the source.
	var all2: Array = d.parts.keys()
	var everything := d.extract(all2)
	t.eq(d.part_count(), 0, "extract(all) empties source")
	t.eq(everything.part_count(), all2.size(), "extract(all) moves all parts")
	t.eq(U.geometry_problem(everything), "", "extract(all) geometry")
	t.ok(not bool(d.validate().get("ok", true)), "emptied source has no core")
	t.ok(everything.core_uids().size() >= 1, "extract(all) keeps the cockpit core")
	t.eq(U.geometry_problem(everything), "", "extract(all) geometry")
	# Unknown / duplicate / bogus uids are ignored.
	var before := everything.to_dict()
	var nothing := everything.extract([987654, -3, 0, "x", null])
	t.eq(nothing.part_count(), 0, "extract of unknown uids returns empty design")
	t.eq(everything.to_dict(), before, "extract of unknown uids leaves source unchanged")
	var some_uid: int = int(all2[0])
	var dup := everything.extract([some_uid, some_uid, float(some_uid)])
	t.eq(dup.part_count(), 1, "extract dedupes repeated uids")
	t.eq(everything.part_count(), all2.size() - 1, "extract with duplicate uid removes it once")
	t.eq(dup.to_dict().get("kind", ""), everything.to_dict().get("kind", ""), "extract keeps kind")
	t.eq((dup.to_dict()["parts"][0] as Dictionary).get("uid", 0), some_uid, "extract keeps uid")

func _test_misc_api(t: TestCtx) -> void:
	# footprint / part_cells / part_at agreement on a rotated multi-cell part.
	var d := ShipDesign.new()
	var u := d.add_part("wpn_railgun", Vector2i(4, 4), 1) # 1x2 -> 2x1 at rot 1
	t.eq(d.footprint("wpn_railgun", Vector2i(4, 4), 1), [Vector2i(4, 4), Vector2i(5, 4)] as Array[Vector2i], "railgun rot 1 footprint")
	t.eq(d.part_cells(u), [Vector2i(4, 4), Vector2i(5, 4)] as Array[Vector2i], "railgun part_cells")
	t.eq(d.footprint("ghost", Vector2i.ZERO, 0), [] as Array[Vector2i], "unknown footprint empty")
	t.eq(d.part_at(Vector2i(5, 4)), u, "part_at non-anchor cell")
	t.eq(d.part_at(Vector2i(6, 4)), 0, "part_at empty cell 0")
	# Keys accepted/rejected.
	for good: String in ["", "part_1", "part_9", "part_10", "part_12"]:
		t.ok(ShipDesign.is_valid_key(good), "is_valid_key accepts '%s'" % good)
	for bad: String in ["part_0", "part_13", "part_01", "part_001", "part_-1", "part_+1", "part_1 ", " part_1", "PART_1", "part", "part_", "part_1.0", "1", "part_99"]:
		t.ok(not ShipDesign.is_valid_key(bad), "is_valid_key rejects '%s'" % bad)
	# remove_part clears the whole multi-cell footprint even when asked mid-footprint.
	var again := d.add_part("hangar", Vector2i(10, 10), 0)
	t.ok(again > 0, "hangar added")
	t.ok(d.remove_part(again), "hangar removed")
	for c: Vector2i in d.footprint("hangar", Vector2i(10, 10), 0):
		t.eq(d.part_at(c), 0, "hangar cell %s cleared" % str(c))
	# move_part onto its own footprint with a rotation change works.
	var mv := ShipDesign.new()
	var mu := mv.add_part("fuel_tank_l", Vector2i(0, 0), 0)
	t.ok(mv.move_part(mu, Vector2i(0, 0), 1), "2x1 tank rotates in place to vertical")
	t.eq(mv.part_at(Vector2i(1, 0)), 0, "old second cell freed on in-place rotation")
	t.eq(mv.part_at(Vector2i(0, 1)), mu, "new second cell indexed")
	t.eq(U.geometry_problem(mv), "", "in-place rotation geometry")
	# Overlapping move refused and nothing moves.
	t.ok(mv.add_part("hull", Vector2i(0, 3), 0) > 0, "blocker added")
	var snap := mv.to_dict()
	t.ok(not mv.move_part(mu, Vector2i(0, 2), 1), "move onto blocker refused")
	t.eq(mv.to_dict(), snap, "refused ship move leaves state unchanged")
	# next_uid stays above all uids after loading.
	var loaded := ShipDesign.from_dict({"next_uid": 1, "parts": [{"uid": 50, "def": "hull", "cell": [0, 0]}]})
	t.gt(float(loaded.next_uid), 50.0, "from_dict raises next_uid above max uid")
	var nu := loaded.add_part("hull", Vector2i(1, 0))
	t.gt(float(nu), 50.0, "add after load allocates a fresh uid")
	t.eq(U.geometry_problem(loaded), "", "geometry after fresh uid add")
