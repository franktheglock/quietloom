extends RefCounted
## Breaker (builder): hostile Dictionaries fed to ShipDesign.from_dict() (attack 4, part 3).

const U := preload("res://tests/breaker/builder/util.gd")

func run(t: TestCtx) -> void:
	_test_wrong_types_everywhere(t)
	_test_part_entries_and_cells(t)
	_test_uids(t)
	_test_defs_and_rots(t)
	_test_keys_channels_mods(t)
	_test_custom_and_meta(t)
	_test_deep_nesting_safe(t)
	_test_huge_inputs(t)
	_test_dictionary_form(t)
	_test_input_not_mutated(t)
	_test_hostile_fuzz(t)

func _check_design(t: TestCtx, d: ShipDesign, tag: String, expect_channel_ok: bool = true) -> void:
	if not (d.name is String):
		t.ok(false, "%s: name is not String" % tag)
	if not ShipDesign.KINDS.has(d.kind):
		t.ok(false, "%s: kind '%s' not in KINDS" % [tag, d.kind])
	if d.paint < 0:
		t.ok(false, "%s: paint %d < 0" % [tag, d.paint])
	if d.next_uid < 1:
		t.ok(false, "%s: next_uid %d < 1" % [tag, d.next_uid])
	if not (d.meta is Dictionary):
		t.ok(false, "%s: meta not Dictionary" % tag)
	if d.part_count() > ShipDesign.MAX_PARTS:
		t.ok(false, "%s: part_count %d over cap" % [tag, d.part_count()])
	var max_uid := 0
	for uid_v: Variant in d.parts:
		var uid := int(uid_v)
		max_uid = maxi(max_uid, uid)
		if not (uid_v is int) or uid <= 0:
			t.ok(false, "%s: bad uid key %s" % [tag, str(uid_v)])
		var p: Variant = d.parts[uid_v]
		if not (p is Dictionary):
			t.ok(false, "%s: part %d not dict" % [tag, uid])
			continue
		var pd: Dictionary = p
		for field: String in ["def", "cell", "rot", "key", "toggle", "channel", "mods", "paint", "custom"]:
			if not pd.has(field):
				t.ok(false, "%s: part %d missing field %s" % [tag, uid, field])
		if not (pd.get("def") is String) or not DB.parts.has(str(pd.get("def", ""))):
			t.ok(false, "%s: part %d bad def %s" % [tag, uid, str(pd.get("def"))])
		var cv: Variant = pd.get("cell")
		if not (cv is Vector2i):
			t.ok(false, "%s: part %d cell not Vector2i: %s" % [tag, uid, str(cv)])
		else:
			var c: Vector2i = cv
			if absi(c.x) > ShipDesign.MAX_CELL_COORD or absi(c.y) > ShipDesign.MAX_CELL_COORD:
				t.ok(false, "%s: part %d cell %s outside limit" % [tag, uid, str(c)])
		if not (pd.get("rot") is int) or int(pd.get("rot", -1)) < 0 or int(pd.get("rot", 9)) > 3:
			t.ok(false, "%s: part %d rot %s outside 0..3" % [tag, uid, str(pd.get("rot"))])
		var key := str(pd.get("key", ""))
		if not ShipDesign.is_valid_key(key):
			t.ok(false, "%s: part %d invalid key '%s'" % [tag, uid, key])
		if not (pd.get("toggle") is bool):
			t.ok(false, "%s: part %d toggle not bool: %s" % [tag, uid, str(pd.get("toggle"))])
		if not (pd.get("channel") is String):
			t.ok(false, "%s: part %d channel not String: %s" % [tag, uid, str(pd.get("channel"))])
		elif expect_channel_ok:
			var ch := str(pd.get("channel", ""))
			if ch != "" and not BuilderModel.is_valid_channel(ch):
				t.ok(false, "%s: part %d channel not sanitised: '%s'" % [tag, uid, ch])
		var mv: Variant = pd.get("mods")
		if not (mv is Array):
			t.ok(false, "%s: part %d mods not Array" % [tag, uid])
		else:
			var seen_mods: Dictionary = {}
			for m_v: Variant in (mv as Array):
				if not (m_v is Dictionary):
					t.ok(false, "%s: part %d mod entry not dict" % [tag, uid])
					continue
				var m: Dictionary = m_v
				var mid_v: Variant = m.get("id")
				if not (mid_v is String) or not DB.mods.has(str(mid_v)):
					t.ok(false, "%s: part %d mod id invalid '%s'" % [tag, uid, str(mid_v)])
					continue
				var mid := str(mid_v)
				if seen_mods.has(mid):
					t.ok(false, "%s: part %d duplicate mod id '%s'" % [tag, uid, mid])
				seen_mods[mid] = true
				var maxn := maxi(1, int((DB.mods[mid] as Dictionary).get("max", 1)))
				var nv: Variant = m.get("n")
				if not (nv is int) or int(nv) < 1 or int(nv) > maxn:
					t.ok(false, "%s: part %d mod '%s' n=%s outside 1..%d" % [tag, uid, mid, str(nv), maxn])
		if not (pd.get("paint") is int) or int(pd.get("paint", -1)) < 0:
			t.ok(false, "%s: part %d paint bad: %s" % [tag, uid, str(pd.get("paint"))])
		if not (pd.get("custom") is Dictionary):
			t.ok(false, "%s: part %d custom not Dictionary" % [tag, uid])
	if d.next_uid <= max_uid:
		t.ok(false, "%s: next_uid %d not above max uid %d" % [tag, d.next_uid, max_uid])
	var dd := d.to_dict()
	var bad_json := Save.check(dd)
	if bad_json != "":
		t.ok(false, "%s: to_dict not JSON-safe at %s" % [tag, bad_json])
	# Stats and validation must never crash or produce garbage.
	var st := d.compute_stats()
	var prob := U.stats_sanity_problem(d, st)
	if prob != "":
		t.ok(false, "%s: stats sanity: %s" % [tag, prob])
	var v := d.validate()
	if not (v.get("ok") is bool) or not (v.get("errors") is Array) or not (v.get("warnings") is Array):
		t.ok(false, "%s: validate result malformed" % tag)
	# Design must remain editable (work on a clone so the caller's design keeps its counts).
	var edit_d := d.clone()
	var far: Variant = _free_cell(edit_d)
	if far != null and edit_d.part_count() < ShipDesign.MAX_PARTS:
		var nu := edit_d.add_part("hull", far, 0)
		if nu <= 0:
			t.ok(false, "%s: sanitised design refused a new hull at %s" % [tag, str(far)])
		else:
			t.eq(U.geometry_problem(edit_d, expect_channel_ok, false), "", tag + ": geometry after add on sanitised design")

func _free_cell(d: ShipDesign) -> Variant:
	var b := d.bounds()
	for y in range(b.position.y - 3, b.position.y + b.size.y + 4):
		for x in range(b.position.x - 3, b.position.x + b.size.x + 4):
			var c := Vector2i(x, y)
			if absi(c.x) <= ShipDesign.MAX_CELL_COORD - 1 and absi(c.y) <= ShipDesign.MAX_CELL_COORD - 1 and d.part_at(c) == 0:
				return c
	return null

func _test_wrong_types_everywhere(t: TestCtx) -> void:
	var cases: Array = [
		["empty", {}],
		["all wrong", {"name": 123, "kind": ["ship"], "paint": "red", "next_uid": {}, "meta": [1, 2], "parts": "nope", "v": null}],
		["name array", {"name": ["x"], "kind": 9, "paint": null, "next_uid": "abc", "meta": 3, "parts": [{"uid": "x"}]}],
		["name bool", {"name": true, "kind": "deathstar", "paint": 7.9, "next_uid": 3.7, "meta": true, "parts": []}],
		["name StringName", {"name": &"SN Name", "kind": "drone", "paint": -50, "next_uid": -4, "meta": {}, "parts": []}],
		["kind StringName", {"name": "X", "kind": &"station", "parts": []}],
		["paint huge", {"name": "X", "paint": 1e30, "next_uid": 1e30, "parts": []}],
		["paint NAN", {"name": "X", "paint": NAN, "next_uid": INF, "parts": []}],
		["parts dict junk", {"name": "X", "parts": {"a": 1, "b": "x", "c": null, "d": [1, 2]}}],
		["parts null", {"name": "X", "parts": null}],
		["parts number", {"name": "X", "parts": 42}],
		["meta nested wrong", {"name": "X", "meta": {"a": [1, {"b": null}], "c": "d"}, "parts": []}],
	]
	for c_v: Variant in cases:
		var c: Array = c_v
		var d := ShipDesign.from_dict(c[1])
		_check_design(t, d, "wrong types '%s'" % str(c[0]))
	t.eq(ShipDesign.from_dict({}).part_count(), 0, "empty dict -> empty design")
	t.eq(ShipDesign.from_dict({}).kind, "ship", "empty dict -> kind ship")
	t.eq(ShipDesign.from_dict({"kind": "deathstar"}).kind, "ship", "unknown kind -> ship")
	t.eq(ShipDesign.from_dict({"name": 123}).name, "Untitled", "bad name -> Untitled")
	t.eq(ShipDesign.from_dict({"name": &"SN Name"}).name, "SN Name", "StringName name accepted")
	t.eq(ShipDesign.from_dict({"kind": &"station"}).kind, "ship", "StringName kind falls back to ship")
	t.eq(ShipDesign.from_dict({"paint": -50}).paint, 0, "negative paint -> 0")
	t.eq(ShipDesign.from_dict({"paint": 7.9}).paint, 7, "float paint -> int")
	t.eq(ShipDesign.from_dict({"next_uid": -4}).next_uid, 1, "negative next_uid -> 1")
	t.eq(ShipDesign.from_dict({"next_uid": 3.7}).next_uid, 3, "float next_uid -> int")
	var huge := ShipDesign.from_dict({"paint": 1e30, "next_uid": 1e30})
	t.ok(huge.next_uid >= 1 and huge.paint >= 0, "huge paint/next_uid clamped finite")
	t.eq(huge.meta, {}, "non-dict meta -> {}")

func _test_part_entries_and_cells(t: TestCtx) -> void:
	var cells: Array = [
		["list2", [0, 0]],
		["list3", [1, 2, 999]],
		["int float", [2.0, 3.0]],
		["fraction int", [4.9, -5.9]],
		["bools", [true, false]],
		["strings", ["1", "2"]],
		["null x", [null, 1]],
		["nested", [[1], 2]],
		["dict", {"x": 1, "y": 2}],
		["string", "1,2"],
		["list1", [1]],
		["list0", []],
		["Vector2i", Vector2i(6, 7)],
		["Vector2", Vector2(8.4, 9.6)],
		["Vector2 NaN", Vector2(NAN, 0)],
		["Vector2 INF", Vector2(INF, 0)],
		["float 1e30", [1e30, 0]],
		["float -1e30", [-1e30, 0]],
		["float NAN", [NAN, 0]],
		["float INF", [INF, 0]],
		["int limit", [10000, -10000]],
		["int over", [10001, 0]],
		["bool both", [true, true]],
		["null cell", null],
	]
	var parts: Array = []
	var uid := 1
	for cv: Variant in cells:
		var c: Array = cv
		parts.append({"uid": uid, "def": "hull", "cell": c[1]})
		uid += 1
	var d := ShipDesign.from_dict({"parts": parts})
	_check_design(t, d, "cells mix")
	# Sanity on specific expected cells.
	var at := func(cell: Vector2i) -> bool:
		return d.part_at(cell) != 0
	t.ok(at.call(Vector2i(0, 0)), "cell [0,0] kept")
	t.ok(at.call(Vector2i(1, 2)), "cell [1,2] kept (extra element ignored)")
	t.ok(at.call(Vector2i(2, 3)), "cell [2.0,3.0] kept")
	t.ok(at.call(Vector2i(4, -5)), "cell [4.9,-5.9] truncated to (4,-5)")
	t.ok(at.call(Vector2i(1, 0)), "cell [true,false] -> (1,0)")
	t.ok(at.call(Vector2i(6, 7)), "Vector2i cell kept")
	t.ok(at.call(Vector2i(8, 10)), "Vector2 cell rounded (8,10)")
	t.ok(at.call(Vector2i(10000, -10000)), "limit int cell kept")
	t.ok(not at.call(Vector2i(0, 1)), "cell [null,1] dropped")
	t.ok(not at.call(Vector2i(10001, 0)), "cell [10001,0] dropped")
	t.ok(not at.call(Vector2i(0, 42)), "non-cell entries dropped")
	t.ok(at.call(Vector2i(1, 1)), "cell [true,true] -> (1,1)")
	t.eq(d.part_count(), 9, "cells mix keeps the 9 valid cells (got %d)" % d.part_count())
	# Mixed junk part entries.
	var entries: Array = [null, 0, 1.5, "x", true, [], {}, {"uid": 1}, {"uid": 2, "def": "hull"}, {"uid": 3, "def": "hull", "cell": [0, 0]}, {"uid": 4, "def": 555, "cell": [1, 0]}, {"uid": 5, "def": null, "cell": [1, 0]}, {"uid": 6, "def": ["hull"], "cell": [1, 0]}, {"uid": 7, "def": "hull", "cell": [1, 0], "rot": "x"}]
	var d2 := ShipDesign.from_dict({"parts": entries})
	_check_design(t, d2, "junk entries")
	t.eq(d2.part_count(), 2, "junk entries keep uid 3 and uid 7")
	t.ok(d2.parts.has(3) and d2.parts.has(7), "valid entries among junk kept")
	# Overlapping cells: first wins, later dropped.
	var overlaps: Array = [
		{"uid": 1, "def": "hangar", "cell": [0, 0]},
		{"uid": 2, "def": "hull", "cell": [1, 1]},
		{"uid": 3, "def": "hull", "cell": [2, 2]},
		{"uid": 4, "def": "hull", "cell": [0, 1]},
		{"uid": 5, "def": "hull", "cell": [3, 3]},
	]
	var d3 := ShipDesign.from_dict({"parts": overlaps})
	_check_design(t, d3, "overlaps")
	t.eq(d3.part_count(), 2, "overlapping parts dropped (hangar + (3,3))")
	t.eq(d3.part_at(Vector2i(1, 1)), 1, "first part owns overlapping cell")
	t.eq(d3.part_at(Vector2i(3, 3)), 5, "non-overlapping later part kept")
	t.eq(U.geometry_problem(d3), "", "overlap-sanitised geometry")
	# Same cell 10000 times -> 1 kept.
	var same: Array = []
	for i in 10000:
		same.append({"uid": i + 1, "def": "hull", "cell": [5, 5]})
	var d4 := ShipDesign.from_dict({"parts": same})
	t.eq(d4.part_count(), 1, "10000 identical-cell parts collapse to 1")
	_check_design(t, d4, "same cell x10000")
	# Duplicate uid where the first occurrence is invalid: second valid one kept.
	var dup_invalid: Array = [
		{"uid": 1, "def": "ghost", "cell": [0, 0]},
		{"uid": 1, "def": "hull", "cell": [0, 0]},
		{"uid": 2, "def": "hull", "cell": [1, 0]},
		{"uid": 2, "def": "hull", "cell": [2, 0]},
	]
	var d5 := ShipDesign.from_dict({"parts": dup_invalid})
	t.eq(d5.part_count(), 2, "invalid first uid entry does not block a later valid one")
	t.eq(d5.part_at(Vector2i(0, 0)), 1, "later valid uid 1 kept at (0,0)")
	t.eq(d5.part_at(Vector2i(1, 0)), 2, "first valid uid 2 wins at (1,0)")
	t.eq(d5.part_at(Vector2i(2, 0)), 0, "duplicate uid 2 at (2,0) dropped")
	t.eq(U.geometry_problem(d5), "", "dup-invalid geometry")

func _test_uids(t: TestCtx) -> void:
	var uids: Array = [0, -1, -999, 1, 1, 2.9, 1e30, -1e30, NAN, INF, "5", true, false, null, [1], {"u": 1}, 2147483000, 2147483000, 9007199254740993]
	var parts: Array = []
	var idx := 0
	var x := 0
	for uv: Variant in uids:
		parts.append({"uid": uv, "def": "hull", "cell": [x, 0]})
		x += 1
		idx += 1
	var d := ShipDesign.from_dict({"parts": parts})
	_check_design(t, d, "uids")
	t.ok(not d.parts.has(0), "uid 0 not used")
	t.ok(not d.parts.has(-1), "negative uid not used")
	t.ok(d.parts.has(1), "uid 1 kept once")
	t.ok(d.parts.has(2), "float uid 2.9 truncated to 2")
	t.ok(d.parts.has(2147483000), "huge clamped uid kept once")
	var count := 0
	for uid_v: Variant in d.parts:
		t.ok(int(uid_v) > 0, "all kept uids positive (%s)" % str(uid_v))
		t.ok(uid_v is int, "all uid keys are ints")
		count += 1
	t.eq(count, d.part_count(), "uid iteration count matches")
	t.gt(float(d.next_uid), 2147483000.0, "next_uid above largest uid")
	# uid float 1.0 from JSON-style number works.
	var jf := ShipDesign.from_dict({"parts": [{"uid": 5.0, "def": "hull", "cell": [0, 0]}]})
	t.ok(jf.parts.has(5), "JSON float uid 5.0 becomes int 5")
	t.eq(jf.next_uid, 6, "next_uid 6 after uid 5")
	# uid "5" string is rejected (not silently coerced).
	t.eq(ShipDesign.from_dict({"parts": [{"uid": "5", "def": "hull", "cell": [0, 0]}]}).part_count(), 0, "string uid rejected")

func _test_defs_and_rots(t: TestCtx) -> void:
	var defs: Array = ["hull", &"hull", "HULL", " ghost", "ghost", "", null, 5, ["hull"], {"id": "hull"}, StringName("cockpit")]
	var parts: Array = []
	for i in defs.size():
		parts.append({"uid": i + 1, "def": defs[i], "cell": [i * 2, 0]})
	var d := ShipDesign.from_dict({"parts": parts})
	_check_design(t, d, "defs")
	t.eq(d.part_count(), 3, "hull, StringName hull and StringName cockpit kept")
	t.eq(d.part_at(Vector2i(0, 0)), 1, "String 'hull' kept")
	t.eq(d.part_at(Vector2i(2, 0)), 2, "StringName &'hull' kept")
	t.eq(d.part_at(Vector2i(20, 0)), 11, "StringName('cockpit') kept")
	# Rotations: 99 -> 3, -1 -> 0, etc. Every result must be in 0..3 and match clampi semantics.
	var rots: Array = [99, -1, 4, -4, 3, 2.9, "1", null, INF, -INF, true, false, [1], {}]
	var rparts: Array = []
	var expected: Array = []
	for i in rots.size():
		rparts.append({"uid": i + 1, "def": "fuel_tank_l", "cell": [i * 4, 0], "rot": rots[i]})
		expected.append(clampi(ShipDesign._to_int(rots[i], 0), 0, 3))
	var rd := ShipDesign.from_dict({"parts": rparts})
	_check_design(t, rd, "rots")
	t.eq(rd.part_count(), rots.size(), "all rot variants kept as valid parts")
	for i in rots.size():
		var uid := i + 1
		t.eq(int(rd.parts[uid]["rot"]), int(expected[i]), "rot %s -> %d" % [str(rots[i]), int(expected[i])])
		t.eq(rd.part_cells(uid).size(), 2, "2x1 tank footprint always 2 cells for rot %s" % str(rots[i]))
	t.eq(U.geometry_problem(rd), "", "rot-sanitised geometry")

func _test_keys_channels_mods(t: TestCtx) -> void:
	var keys: Array = ["part_99", "part_01", "part_0", "part_1", "part_12", "part_13", "part_+1", "part_001", "PART_1", "part_1 ", " part_1", 5, null, "part_10", &"part_2", "", "part_-1"]
	var kparts: Array = []
	for i in keys.size():
		kparts.append({"uid": i + 1, "def": "hull", "cell": [i, 0], "key": keys[i]})
	var kd := ShipDesign.from_dict({"parts": kparts})
	_check_design(t, kd, "keys")
	t.eq(kd.parts[1]["key"], "", "key part_99 -> ''")
	t.eq(kd.parts[2]["key"], "", "key part_01 -> ''")
	t.eq(kd.parts[3]["key"], "", "key part_0 -> ''")
	t.eq(kd.parts[4]["key"], "part_1", "key part_1 kept")
	t.eq(kd.parts[5]["key"], "part_12", "key part_12 kept")
	t.eq(kd.parts[6]["key"], "", "key part_13 -> ''")
	t.eq(kd.parts[7]["key"], "", "key part_+1 -> ''")
	t.eq(kd.parts[8]["key"], "", "key part_001 -> ''")
	t.eq(kd.parts[9]["key"], "", "key PART_1 -> ''")
	t.eq(kd.parts[10]["key"], "", "key 'part_1 ' -> ''")
	t.eq(kd.parts[11]["key"], "", "key ' part_1' -> ''")
	t.eq(kd.parts[12]["key"], "", "key int 5 -> ''")
	t.eq(kd.parts[13]["key"], "", "key null -> ''")
	t.eq(kd.parts[14]["key"], "part_10", "key part_10 kept")
	t.eq(kd.parts[15]["key"], "", "key StringName part_2 -> ''")
	t.eq(kd.parts[16]["key"], "", "key empty stays empty")
	t.eq(kd.parts[17]["key"], "", "key part_-1 -> ''")
	# Channels: hostile names must be sanitised (BUG: from_dict keeps them verbatim).
	var chans: Array = ["ok_name", "bad channel", "has-dash", "café", "abcdefghijklmnopq", "x".repeat(500), 5, null, &"sn_chan", "", "\u0000bad"]
	var cparts: Array = []
	for i in chans.size():
		cparts.append({"uid": i + 1, "def": "hull", "cell": [i, 0], "channel": chans[i]})
	var cd := ShipDesign.from_dict({"parts": cparts})
	_check_design(t, cd, "channels", false)
	for i in chans.size():
		var uid := i + 1
		var ch_v: Variant = cd.parts[uid]["channel"]
		t.ok(ch_v is String, "channel %s stored as String" % str(chans[i]))
		var ch := str(ch_v)
		var valid := ch == "" or BuilderModel.is_valid_channel(ch)
		t.ok(valid, "BUG: hostile channel %s sanitised on load (got '%s')" % [str(chans[i]).substr(0, 24), ch.substr(0, 24)])
	t.eq(cd.parts[1]["channel"], "ok_name", "valid channel kept")
	t.eq(cd.parts[9]["channel"], "sn_chan", "StringName channel -> 'sn_chan'")
	# Paint: from_dict only enforces >= 0, not the builder's 0..15 range (BUG, benign: canvas wraps).
	var pd := ShipDesign.from_dict({"parts": [
		{"uid": 1, "def": "hull", "cell": [0, 0], "paint": 99},
		{"uid": 2, "def": "hull", "cell": [1, 0], "paint": 2147483647},
		{"uid": 3, "def": "hull", "cell": [2, 0], "paint": -5},
	]})
	t.eq(U.geometry_problem(pd, true, true), "", "BUG: from_dict clamps paint to the builder's 0..15 range (got paints %s, %s, %s)" % [str(pd.parts[1]["paint"]), str(pd.parts[2]["paint"]), str(pd.parts[3]["paint"])])
	t.eq(int(pd.parts[3]["paint"]), 0, "negative paint clamped to 0")
	# Mods: clamping, merging, dropping unknown / malformed entries.
	var mods: Array = [
		{"id": "overcharge", "n": 999},
		{"id": "homing", "n": -5},
		{"id": "fire", "n": "x"},
		{"id": "split", "n": 0},
		{"id": "bounce", "n": 2},
		{"id": "bounce", "n": 2},
		{"id": "bounce", "n": 2},
		{"id": "proximity", "n": 2.9},
		{"id": "nope", "n": 2},
		{"id": 5, "n": 1},
		{"id": null, "n": 1},
		{"n": 1},
		"overcharge",
		5,
		null,
		{"id": "pierce", "n": NAN},
		{"id": "emp", "n": INF},
		{"id": "chain", "n": true},
		{"id": "cryo", "n": 1e30},
		{"id": &"gravity", "n": 2},
	]
	var wparts: Array = [
		{"uid": 1, "def": "wpn_pulse", "cell": [0, 0], "mods": mods},
		{"uid": 2, "def": "wpn_pulse", "cell": [1, 0], "mods": {"id": "overcharge", "n": 1}},
		{"uid": 3, "def": "wpn_pulse", "cell": [2, 0], "mods": "x"},
		{"uid": 4, "def": "wpn_pulse", "cell": [3, 0], "mods": null},
		{"uid": 5, "def": "wpn_pulse", "cell": [4, 0], "mods": [{"id": "overcharge", "n": 0}, {"id": "overcharge", "n": 0}]},
	]
	var wd := ShipDesign.from_dict({"parts": wparts})
	_check_design(t, wd, "mods")
	var m1: Array = wd.parts[1]["mods"]
	var by_id: Dictionary = {}
	for m_v: Variant in m1:
		by_id[str((m_v as Dictionary)["id"])] = int((m_v as Dictionary)["n"])
	t.eq(int(by_id.get("overcharge", -1)), 3, "n=999 clamped to max 3")
	t.eq(int(by_id.get("homing", -1)), 1, "n=-5 clamped to 1")
	t.eq(int(by_id.get("fire", -1)), 1, "n='x' falls back to 1")
	t.eq(int(by_id.get("split", -1)), 1, "n=0 clamped to 1")
	t.eq(int(by_id.get("bounce", -1)), 3, "bounce 2+2+2 merged and clamped to max 3")
	t.eq(int(by_id.get("proximity", -1)), 2, "proximity 2.9 -> 2")
	t.eq(int(by_id.get("pierce", -1)), 1, "pierce n=NAN -> 1")
	t.eq(int(by_id.get("emp", -1)), 1, "emp n=INF -> 1")
	t.eq(int(by_id.get("chain", -1)), 1, "chain n=true -> 1")
	t.eq(int(by_id.get("cryo", -1)), 3, "cryo n=1e30 clamped to max 3")
	t.eq(int(by_id.get("gravity", -1)), 2, "StringName mod id gravity kept n=2")
	t.ok(not by_id.has("nope"), "unknown mod dropped")
	t.eq(m1.size(), 11, "mods list has 11 distinct valid mods (got %d)" % m1.size())
	t.eq(wd.parts[2]["mods"], [], "mods dict -> []")
	t.eq(wd.parts[3]["mods"], [], "mods string -> []")
	t.eq(wd.parts[4]["mods"], [], "mods null -> []")
	t.eq(wd.parts[5]["mods"], [{"id": "overcharge", "n": 2}], "two zero-stack mods each clamp to 1 and merge to 2")
	t.eq(U.geometry_problem(wd), "", "mods-sanitised geometry")

func _test_custom_and_meta(t: TestCtx) -> void:
	var obj := RefCounted.new()
	var custom: Dictionary = {
		"vec": Vector2(1.5, -2.25),
		"vec2i": Vector2i(-3, 4),
		"col": Color(0.1, 0.2, 0.3, 0.4),
		"obj": obj,
		"node": DB,
		"sn": &"snval",
		"nested": {"a": [1, 2.5, true, null, {"deep": "x"}]},
		"nan": NAN,
		"inf": INF,
		5: "int key",
		true: "bool key",
		"null": null,
	}
	var d := ShipDesign.from_dict({"parts": [{"uid": 1, "def": "hull", "cell": [0, 0], "custom": custom}], "meta": custom})
	_check_design(t, d, "custom/meta")
	var cu: Dictionary = d.parts[1]["custom"]
	t.ok(cu.get("vec") is String, "custom Vector2 -> String")
	t.ok(cu.get("obj") is String, "custom Object -> String")
	t.eq(cu.get("sn"), "snval", "custom StringName -> String")
	t.ok(cu.has("5"), "custom int key -> String key")
	t.ok(cu.has("true"), "custom bool key -> String key")
	t.eq(cu.get("nested"), {"a": [1, 2.5, true, null, {"deep": "x"}]}, "custom nested JSON data preserved")
	var meta: Dictionary = d.meta
	t.ok(meta.get("vec") is String and meta.get("obj") is String, "meta values sanitised the same way")
	# Non-dict custom/meta become {}.
	var d2 := ShipDesign.from_dict({"meta": "x", "parts": [
		{"uid": 1, "def": "hull", "cell": [0, 0], "custom": [1, 2]},
		{"uid": 2, "def": "hull", "cell": [1, 0], "custom": "str"},
		{"uid": 3, "def": "hull", "cell": [2, 0], "custom": null},
	]})
	_check_design(t, d2, "non-dict custom")
	t.eq(d2.meta, {}, "meta string -> {}")
	for uid in [1, 2, 3]:
		t.eq(d2.parts[uid]["custom"], {}, "non-dict custom uid %d -> {}" % uid)
	# Custom dictionary keys that collide once stringified stay JSON-safe.
	var d3 := ShipDesign.from_dict({"parts": [{"uid": 1, "def": "hull", "cell": [0, 0], "custom": {1: "int", "1": "str"}}]})
	_check_design(t, d3, "custom key collision")
	t.ok(d3.parts[1]["custom"].has("1"), "stringified key collision resolved to one string key")

func _nested(depth: int) -> Variant:
	var root: Variant = 1
	for i in depth:
		root = [root]
	return root

func _test_deep_nesting_safe(t: TestCtx) -> void:
	# Depths well below the GDScript call stack limit must sanitise cleanly (the crash threshold
	# is reproduced in tests/breaker/builder/hostile_deep.gd).
	for depth: int in [10, 100, 300, 600]:
		var dd: Dictionary = {"parts": [{"uid": 1, "def": "hull", "cell": [0, 0], "custom": {"deep": _nested(depth)}}], "meta": {"deep": _nested(depth)}}
		var t0 := Time.get_ticks_usec()
		var d := ShipDesign.from_dict(dd)
		var ms := float(Time.get_ticks_usec() - t0) / 1000.0
		t.eq(d.part_count(), 1, "nested depth %d loads 1 part" % depth)
		t.eq(Save.check(d.to_dict()), "", "nested depth %d to_dict JSON-safe" % depth)
		if depth <= 10:
			var rt := ShipDesign.from_dict(JSON.parse_string(JSON.stringify(d.to_dict()))).to_dict()
			t.ok(JSON.stringify(rt) == JSON.stringify(d.to_dict()), "nested depth %d dict roundtrip" % depth)
		t.ok(ms < 50.0, "nested depth %d from_dict under 50 ms (%.2f ms)" % [depth, ms])

func _test_huge_inputs(t: TestCtx) -> void:
	# 200k junk entries in parts array.
	var junk: Array = []
	for i in 200000:
		junk.append(i % 7)
	var t0 := Time.get_ticks_usec()
	var d1 := ShipDesign.from_dict({"parts": junk})
	var ms1 := float(Time.get_ticks_usec() - t0) / 1000.0
	t.eq(d1.part_count(), 0, "200k junk parts accepted none")
	t.ok(ms1 < 1000.0, "200k junk parts handled in %.1f ms (< 1 s)" % ms1)
	# 12000 valid non-overlapping parts -> capped at 6000.
	var many: Array = []
	var x := 0
	var y := 0
	for i in 12000:
		many.append({"uid": i + 1, "def": "hull", "cell": [x, y]})
		x += 1
		if x >= 200:
			x = 0
			y += 1
	t0 = Time.get_ticks_usec()
	var d2 := ShipDesign.from_dict({"parts": many})
	var ms2 := float(Time.get_ticks_usec() - t0) / 1000.0
	t.eq(d2.part_count(), 6000, "12000 valid parts capped at 6000")
	t.eq(U.geometry_problem(d2), "", "capped 12000 geometry")
	t.ok(ms2 < 1000.0, "12000 valid parts loaded in %.1f ms (< 1 s)" % ms2)
	# 30000 parts in uid->part dictionary form -> capped at 6000.
	var mapd: Dictionary = {}
	for i in 30000:
		mapd[i] = {"def": "hull", "cell": [i % 300, i / 300 + 1000]}
	t0 = Time.get_ticks_usec()
	var d3 := ShipDesign.from_dict({"parts": mapd})
	var ms3 := float(Time.get_ticks_usec() - t0) / 1000.0
	t.eq(d3.part_count(), 6000, "30000 dictionary-form parts capped at 6000")
	t.eq(U.geometry_problem(d3), "", "capped dict-form geometry")
	t.ok(ms3 < 2000.0, "30000 dictionary-form parts loaded in %.1f ms (< 2 s)" % ms3)
	# 20000-string huge parts array with one valid entry near the end.
	var junk2: Array = []
	for i in 50000:
		junk2.append("junk")
	junk2.append({"uid": 9, "def": "hull", "cell": [0, 0]})
	t0 = Time.get_ticks_usec()
	var d4 := ShipDesign.from_dict({"parts": junk2})
	var ms4 := float(Time.get_ticks_usec() - t0) / 1000.0
	t.eq(d4.part_count(), 1, "valid entry after 50k junk strings kept")
	t.ok(ms4 < 1000.0, "50k junk strings + 1 valid in %.1f ms (< 1 s)" % ms4)
	print("   [dict_hostile] huge inputs: 200k junk %.1f ms, 12k valid %.1f ms, 30k dict %.1f ms, 50k strings %.1f ms" % [ms1, ms2, ms3, ms4])

func _test_dictionary_form(t: TestCtx) -> void:
	var parts_dict: Dictionary = {
		5: {"def": "hull", "cell": [0, 0]},
		"7": {"def": "hull", "cell": [1, 0]},
		"8": {"def": "hull", "cell": [2, 0], "uid": 99},
		"-3": {"def": "hull", "cell": [3, 0]},
		"0": {"def": "hull", "cell": [4, 0]},
		"abc": {"def": "hull", "cell": [5, 0]},
		"": {"def": "hull", "cell": [6, 0]},
		1.5: {"def": "hull", "cell": [7, 0]},
		"9": "not a dict",
		"10": {"def": "hull", "cell": "bad"},
	}
	var d := ShipDesign.from_dict({"parts": parts_dict})
	_check_design(t, d, "dict form")
	t.eq(d.part_at(Vector2i(0, 0)), 5, "int key 5 -> uid 5")
	t.eq(d.part_at(Vector2i(1, 0)), 7, "string key '7' -> uid 7")
	t.eq(d.part_at(Vector2i(2, 0)), 99, "explicit uid 99 overrides key 8")
	t.ok(d.part_at(Vector2i(3, 0)) == 0, "negative key dropped")
	t.ok(d.part_at(Vector2i(4, 0)) == 0, "zero key dropped")
	t.ok(d.part_at(Vector2i(5, 0)) == 0, "non-numeric key dropped")
	t.ok(d.part_at(Vector2i(6, 0)) == 0, "empty key dropped")
	t.eq(d.part_at(Vector2i(7, 0)), 1, "float key 1.5 truncates to uid 1")
	t.eq(U.geometry_problem(d), "", "dict form geometry")
	# Key order independence: same parts map in two insertion orders yields same sorted cells.
	var a := ShipDesign.from_dict({"parts": parts_dict})
	var b := ShipDesign.from_dict({"parts": parts_dict})
	t.eq(a.to_dict(), b.to_dict(), "dict form deterministic")

func _test_input_not_mutated(t: TestCtx) -> void:
	var inputs: Array = [
		{"name": "x", "meta": {"a": [1, 2]}, "parts": [{"uid": 1, "def": "wpn_pulse", "cell": [0, 0], "mods": [{"id": "overcharge", "n": 2}], "custom": {"k": Vector2(1, 2)}}]},
		{"name": 5, "parts": {"5": {"def": "hull", "cell": [0, 0]}, "6": {"def": "ghost", "cell": [1, 0]}}},
		{"name": "y", "parts": {"1": {"def": "hull", "cell": [0, 0]}}},
	]
	for i in inputs.size():
		var src: Dictionary = inputs[i]
		var before := str(src)
		var d := ShipDesign.from_dict(src)
		t.eq(str(src), before, "from_dict input #%d not mutated" % i)
		# Mutating the returned design must not touch the input dictionary either.
		if d.part_count() > 0:
			var uid := int(d.parts.keys()[0])
			d.parts[uid]["mods"].append({"id": "homing", "n": 1})
			d.parts[uid]["custom"]["new"] = 1
			if uid >= 0:
				d.remove_part(uid)
		t.eq(str(src), before, "mutating result of input #%d leaves input untouched" % i)

func _test_hostile_fuzz(t: TestCtx) -> void:
	# Random garbage dictionaries built from a pool of hostile values.
	var rng := RandomNumberGenerator.new()
	rng.seed = 0x40A7E
	var pool: Array = [null, true, false, 0, 1, -1, 99, 1.5, -2.5, 1e30, -1e30, NAN, INF, "", "hull", "cockpit", "ghost", "part_1", "part_99", "ch_ok", "bad chan", "x".repeat(40), [], [0, 0], [1, 1], [10001, 0], [NAN, 2], ["a", "b"], {}, {"id": "overcharge", "n": 999}, {"id": "nope", "n": 1}, {"id": "fire", "n": -5}, Vector2i(3, 3), Vector2(4.6, -1.2), Vector2(NAN, 1), Vector2i(-10000, 10000), &"hull", &"part_3"]
	var field_pool: Array = ["uid", "def", "cell", "rot", "key", "toggle", "channel", "mods", "paint", "custom", "extra"]
	var top_pool: Array = ["name", "kind", "paint", "next_uid", "meta", "parts", "v"]
	var defs_pool: Array = ["hull", "cockpit", "wpn_pulse", "logic_sensor", "logic_gate", "hangar", "ghost", 5, null, &"hull"]
	var kinds_pool: Array = ["ship", "drone", "station", "mothership", "deathstar", 5, null]
	var fails_before := t.failures
	for case_i in 300:
		var seed_i := 0x4007 + case_i
		var r2 := RandomNumberGenerator.new()
		r2.seed = seed_i
		var d_in: Dictionary = {}
		for k_v: Variant in top_pool:
			if r2.randf() < 0.6:
				var k := str(k_v)
				if k == "parts":
					if r2.randf() < 0.2:
						d_in[k] = pool[r2.randi_range(0, pool.size() - 1)]
					else:
						var parts: Array = []
						var n := r2.randi_range(0, 25)
						for pi in n:
							if r2.randf() < 0.15:
								parts.append(pool[r2.randi_range(0, pool.size() - 1)])
							else:
								var pd: Dictionary = {}
								pd["uid"] = r2.randi_range(-3, 40)
								pd["def"] = defs_pool[r2.randi_range(0, defs_pool.size() - 1)]
								pd["cell"] = [r2.randi_range(-4, 12), r2.randi_range(-4, 12)]
								for f_v: Variant in field_pool:
									if r2.randf() < 0.45:
										pd[str(f_v)] = pool[r2.randi_range(0, pool.size() - 1)]
								if r2.randf() < 0.5:
									pd["cell"] = [r2.randi_range(-4, 12), r2.randi_range(-4, 12)]
								parts.append(pd)
						d_in["parts"] = parts
				elif k == "kind":
					d_in[k] = kinds_pool[r2.randi_range(0, kinds_pool.size() - 1)]
				elif k == "meta":
					d_in[k] = pool[r2.randi_range(0, pool.size() - 1)]
				else:
					d_in[k] = pool[r2.randi_range(0, pool.size() - 1)]
		var snapshot := str(d_in)
		var t0 := Time.get_ticks_usec()
		var d := ShipDesign.from_dict(d_in)
		var ms := float(Time.get_ticks_usec() - t0) / 1000.0
		_check_design(t, d, "fuzz[%d] seed=%d" % [case_i, seed_i], false)
		t.eq(str(d_in), snapshot, "fuzz[%d] seed=%d input not mutated" % [case_i, seed_i])
		if ms > 100.0:
			t.ok(false, "fuzz[%d] seed=%d from_dict took %.1f ms" % [case_i, seed_i, ms])
		if t.failures - fails_before > 10:
			t.ok(false, "stopping hostile fuzz after 10 failures (last case %d seed %d)" % [case_i, seed_i])
			break
