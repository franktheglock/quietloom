extends RefCounted
## ShipDesign tests: editing, geometry, validation, stats, serialisation, blueprints, examples.

func run(t: TestCtx) -> void:
	_test_editing(t)
	_test_groups(t)
	_test_validate(t)
	_test_stats(t)
	_test_roundtrip(t)
	_test_garbage(t)
	_test_blueprints(t)
	_test_examples(t)
	_test_clone_extract(t)
	_test_large(t)

func _blank() -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "Test"
	return d

func _test_editing(t: TestCtx) -> void:
	var d := _blank()
	t.eq(d.part_count(), 0, "new design is empty")
	t.eq(d.bounds(), Rect2i(0, 0, 0, 0), "empty bounds")
	t.eq(d.part_at(Vector2i(0, 0)), 0, "empty cell has uid 0")
	t.ok(d.get_part(99).is_empty(), "get_part unknown is empty")

	# Multi-cell part and rotation swap of footprint.
	t.eq(d.footprint("hull", Vector2i.ZERO, 0), [Vector2i(0, 0)], "1x1 footprint")
	t.eq(d.footprint("thruster_l", Vector2i(2, 3), 0), [Vector2i(2, 3), Vector2i(3, 3), Vector2i(2, 4), Vector2i(3, 4)], "2x2 footprint")
	var fuel_cells: Array[Vector2i] = d.footprint("fuel_tank_l", Vector2i(0, 0), 0) # [2,1]
	t.eq(fuel_cells, [Vector2i(0, 0), Vector2i(1, 0)], "fuel tank rot 0 is [2,1]")
	t.eq(d.footprint("fuel_tank_l", Vector2i(0, 0), 1), [Vector2i(0, 0), Vector2i(0, 1)], "fuel tank rot 1 is [1,2]")
	t.ok(d.footprint("no_such_part", Vector2i.ZERO, 0).is_empty(), "unknown def footprint empty")

	var a := d.add_part("hull", Vector2i(0, 0))
	t.gt(float(a), 0.0, "add hull returns uid")
	t.eq(d.add_part("nope", Vector2i(5, 5)), -1, "unknown def rejected")
	var f := d.add_part("fuel_tank_l", Vector2i(1, 0), 1) # covers [1,0],[1,1]
	t.gt(float(f), 0.0, "add rotated multi-cell part")
	t.eq(d.part_at(Vector2i(1, 1)), f, "rotated cell maps to part")
	t.eq(d.part_at(Vector2i(2, 1)), 0, "unoccupied cell is 0")
	t.eq(d.part_cells(f), [Vector2i(1, 0), Vector2i(1, 1)], "part_cells matches rotated footprint")
	t.eq(d.add_part("hull", Vector2i(1, 1)), -1, "overlapping add rejected")
	t.eq(d.part_count(), 2, "count after adds")
	t.eq(d.bounds(), Rect2i(0, 0, 2, 2), "bounds cover both parts")

	# move: overlap rejected, own old cells allowed, rotation changes footprint.
	t.eq(d.move_part(f, Vector2i(0, 0), 0), false, "move onto other part rejected")
	t.ok(d.move_part(f, Vector2i(1, 0), 0), "rotation onto own old cells allowed")
	t.eq(d.part_at(Vector2i(1, 1)), 0, "old cell freed after move")
	t.eq(d.part_at(Vector2i(2, 0)), f, "new footprint cell indexed")
	t.eq(d.part_cells(f), [Vector2i(1, 0), Vector2i(2, 0)], "moved part cells")
	t.ok(not d.move_part(999, Vector2i.ZERO, 0), "move unknown uid fails")

	# remove
	t.ok(d.remove_part(f), "remove part")
	t.eq(d.part_at(Vector2i(1, 0)), 0, "removed cells freed")
	t.ok(not d.remove_part(f), "double remove fails")
	t.eq(d.part_count(), 1, "count after remove")

	# core_uids
	var d2 := _blank()
	var c1 := d2.add_part("cockpit", Vector2i(0, 0))
	var c2 := d2.add_part("drone_core", Vector2i(2, 0)) # not adjacent, fine for listing
	var c3 := d2.add_part("hull", Vector2i(1, 0))
	t.eq(d2.core_uids(), [c1, c2], "core_uids lists cockpits and drone cores")

	# 6000 part cap
	var big := _blank()
	for y in 60:
		for x in 100:
			var u := big.add_part("hull", Vector2i(x, y))
			if u < 0:
				t.ok(false, "failed to add part %d,%d" % [x, y])
				return
	t.eq(big.part_count(), 6000, "6000 parts fit")
	t.eq(big.add_part("hull", Vector2i(100, 0)), -1, "6001st part rejected")

func _test_groups(t: TestCtx) -> void:
	var d := _blank()
	# Two 3-cell lobes joined by a bridge at (2,0)? Layout:
	# (0,0)(1,0)(2,0)(3,0) row 0, plus (0,1) and (4,1) attached, isolated piece at (7,7).
	var u0 := d.add_part("hull", Vector2i(0, 0))
	var u1 := d.add_part("hull", Vector2i(1, 0))
	var u2 := d.add_part("hull", Vector2i(2, 0))
	var u3 := d.add_part("hull", Vector2i(3, 0))
	var u4 := d.add_part("hull", Vector2i(0, 1))
	var u5 := d.add_part("hull", Vector2i(3, 1))
	var u6 := d.add_part("hull", Vector2i(7, 7))
	var groups := d.connected_groups()
	t.eq(groups.size(), 2, "two connected groups")
	var g_main: Array = groups[0]
	var g_iso: Array = groups[1]
	t.eq(g_main.size(), 6, "main group has 6 parts")
	t.eq(g_iso, [u6], "isolated part is its own group")
	for u: int in [u0, u1, u2, u3, u4, u5]:
		t.ok(g_main.has(u), "main group contains uid %d" % u)
	# Diagonal is not a connection.
	var d2 := _blank()
	d2.add_part("hull", Vector2i(0, 0))
	d2.add_part("hull", Vector2i(1, 1))
	t.eq(d2.connected_groups().size(), 2, "diagonal parts are not connected")
	# Multi-cell parts connect across their footprint.
	var d3 := _blank()
	var m1 := d3.add_part("thruster_l", Vector2i(0, 0))
	var m2 := d3.add_part("hull", Vector2i(2, 1))
	t.eq(d3.connected_groups().size(), 1, "multi-cell part connects via any footprint cell")
	t.eq(d3.connected_groups()[0].size(), 2, "group of two multi-cell parts")
	t.ok(m1 != m2, "distinct uids")

func _test_validate(t: TestCtx) -> void:
	# Valid starter-ish design with no warnings.
	var okd := _blank()
	okd.kind = "ship"
	okd.add_part("cockpit", Vector2i(0, 0))
	okd.add_part("hull", Vector2i(1, 0))
	okd.add_part("thruster_m", Vector2i(2, 0))
	okd.add_part("reactor_s", Vector2i(0, 1))
	okd.add_part("fuel_tank", Vector2i(1, 1))
	var v := okd.validate()
	t.ok(v.ok, "valid ship passes: %s" % str(v.errors))
	t.eq((v.errors as Array).size(), 0, "no errors")
	t.eq((v.warnings as Array).size(), 0, "no warnings: %s" % str(v.warnings))

	# No core: ship with only hull.
	var no_core := _blank()
	no_core.add_part("hull", Vector2i(0, 0))
	no_core.add_part("thruster_m", Vector2i(1, 0))
	no_core.add_part("reactor_s", Vector2i(2, 0))
	v = no_core.validate()
	t.ok(not v.ok, "ship without core fails")
	t.ok(_has_msg(v.errors, "core"), "error mentions missing core")
	t.ok(_has_msg(v.errors, "(0,0)"), "error names part cell")

	# Wrong core kind: drone design with pilot cockpit.
	var wrong := _blank()
	wrong.kind = "drone"
	wrong.add_part("cockpit", Vector2i(0, 0))
	wrong.add_part("hull", Vector2i(1, 0))
	wrong.add_part("thruster_s", Vector2i(2, 0))
	wrong.add_part("reactor_s", Vector2i(0, 1))
	v = wrong.validate()
	t.ok(not v.ok, "drone needs drone core, not pilot core")
	t.ok(_has_msg(v.errors, "drone"), "drone core error")
	wrong.kind = "station"
	v = wrong.validate()
	t.ok(not v.ok, "station needs station core")
	wrong.kind = "mothership"
	v = wrong.validate()
	# mothership with cockpit satisfies pilot requirement
	t.ok(v.ok, "mothership with cockpit passes core check")

	# Disconnected part.
	var disc := _blank()
	disc.add_part("cockpit", Vector2i(0, 0))
	disc.add_part("hull", Vector2i(1, 0))
	disc.add_part("thruster_m", Vector2i(2, 0))
	disc.add_part("reactor_s", Vector2i(0, 1))
	disc.add_part("hull", Vector2i(6, 6))
	v = disc.validate()
	t.ok(not v.ok, "disconnected part fails")
	t.ok(_has_msg(v.errors, "not connected"), "disconnected error")
	t.ok(_has_msg(v.errors, "(6,6)"), "disconnected error names cell")

	# Unknown def injected directly.
	var unk := _blank()
	unk.add_part("cockpit", Vector2i(0, 0))
	unk.parts[9999] = {"def": "ghost_part", "cell": Vector2i(4, 4), "rot": 0, "key": "", "toggle": false, "channel": "", "mods": [], "paint": 0, "custom": {}}
	v = unk.validate()
	t.ok(not v.ok, "unknown def fails")
	t.ok(_has_msg(v.errors, "ghost_part"), "unknown def named")
	t.ok(_has_msg(v.errors, "(4,4)"), "unknown def cell named")

	# Drone over 24 parts.
	var drone := _blank()
	drone.kind = "drone"
	drone.add_part("drone_core", Vector2i(0, 0))
	for i in 24:
		drone.add_part("hull", Vector2i(i + 1, 0))
	v = drone.validate()
	t.ok(not v.ok, "drone with 25 parts fails")
	t.ok(_has_msg(v.errors, "24"), "drone limit mentioned")
	drone.remove_part(drone.part_at(Vector2i(24, 0)))
	v = drone.validate()
	t.ok(v.ok, "drone with 24 parts passes")

	# Warnings: no thruster, no power, drive without fuel, unknown mod.
	var warn := _blank()
	warn.add_part("cockpit", Vector2i(0, 0))
	var wuid := warn.add_part("wpn_pulse", Vector2i(1, 0))
	warn.add_part("cruise_drive", Vector2i(2, 0)) # 2x2 at (2,0..1)
	warn.parts[wuid]["mods"] = [{"id": "does_not_exist", "n": 1}]
	v = warn.validate()
	t.ok(v.ok, "warnings do not fail validation")
	t.ok(_has_msg(v.warnings, "thruster"), "warns no thruster")
	t.ok(_has_msg(v.warnings, "power"), "warns no power source")
	t.ok(_has_msg(v.warnings, "fuel"), "warns drive without fuel tank")
	t.ok(_has_msg(v.warnings, "does_not_exist"), "warns unknown mod")
	t.ok(_has_msg(v.warnings, "(1,0)"), "warning names weapon cell")

	# Stations do not get the no-thruster warning.
	var st := _blank()
	st.kind = "station"
	st.add_part("st_core", Vector2i(0, 0))
	v = st.validate()
	t.ok(v.ok, "station with core passes")
	t.ok(not _has_msg(v.warnings, "thruster"), "station has no thruster warning")
	t.ok(_has_msg(v.warnings, "power") == false, "station core is a power source")

	# > 5000 parts warning.
	var many := _blank()
	many.add_part("cockpit", Vector2i(0, 0))
	for x in range(1, 5001):
		many.add_part("hull", Vector2i(x, 0))
	v = many.validate()
	t.ok(v.ok, "5001 part design still ok")
	t.ok(_has_msg(v.warnings, "5000"), "warns over 5000 parts")

func _has_msg(arr: Variant, needle: String) -> bool:
	if not (arr is Array):
		return false
	for m_v: Variant in (arr as Array):
		if str(m_v).to_lower().contains(needle.to_lower()):
			return true
	return false

func _test_stats(t: TestCtx) -> void:
	var d := _blank()
	d.name = "Hand Computed"
	d.add_part("cockpit", Vector2i(0, 0))
	d.add_part("hull", Vector2i(1, 0))
	d.add_part("hull", Vector2i(2, 0))
	d.add_part("thruster_m", Vector2i(3, 0), 0)
	d.add_part("thruster_m", Vector2i(3, 1), 2)
	d.add_part("rcs", Vector2i(2, 1), 0)
	d.add_part("reactor_s", Vector2i(0, 1))
	d.add_part("battery", Vector2i(1, 1))
	var s := d.compute_stats()
	var want_keys := ["mass", "com", "inertia", "thrust_fwd", "thrust_back", "thrust_left", "thrust_right",
		"torque", "power_gen", "power_draw", "battery", "fuel_cap", "heat_cap", "heat_diss",
		"shield_cap", "shield_regen", "cargo_cap", "sensor_range", "hp_total", "part_count", "cost",
		"weapons", "dps", "accel_fwd", "turn_accel"]
	t.eq(s.size(), want_keys.size(), "stats has exactly the contract keys (count)")
	for k: String in want_keys:
		t.ok(s.has(k), "stats has key " + k)
	# Hand-computed values (see masses/centres in the test notes above).
	var exp_mass := 45.0
	var exp_com := Vector2(2928.0 / 45.0, 1456.0 / 45.0)
	var exp_inertia := 322048.0 - 45.0 * exp_com.length_squared() + 45.0 * (2.0 * 1024.0 / 12.0)
	t.approx(float(s["mass"]), exp_mass, 1e-6, "mass")
	t.approx((s["com"] as Vector2).x, exp_com.x, 1e-4, "com.x")
	t.approx((s["com"] as Vector2).y, exp_com.y, 1e-4, "com.y")
	t.approx(float(s["inertia"]), exp_inertia, 1e-2, "inertia")
	t.approx(float(s["inertia"]), 92103.111, 1.0, "inertia hard-coded value")
	t.approx(float(s["thrust_fwd"]), 10200.0, 1e-6, "thrust_fwd includes omni")
	t.approx(float(s["thrust_back"]), 8000.0 + 2200.0, 1e-6, "thrust_back includes omni")
	t.approx(float(s["thrust_left"]), 2200.0, 1e-6, "thrust_left is omni only")
	t.approx(float(s["thrust_right"]), 2200.0, 1e-6, "thrust_right is omni only")
	t.approx(float(s["torque"]), 2500000.0, 1e-6, "torque sum")
	t.approx(float(s["power_gen"]), 40.0, 1e-6, "power_gen")
	t.approx(float(s["power_draw"]), 45.0, 1e-6, "power_draw")
	t.approx(float(s["battery"]), 200.0, 1e-6, "battery")
	t.approx(float(s["fuel_cap"]), 0.0, 1e-6, "fuel_cap zero present")
	t.approx(float(s["heat_cap"]), 0.0, 1e-6, "heat_cap zero present")
	t.approx(float(s["heat_diss"]), 0.0, 1e-6, "heat_diss zero present")
	t.approx(float(s["shield_cap"]), 0.0, 1e-6, "shield_cap zero present")
	t.approx(float(s["shield_regen"]), 0.0, 1e-6, "shield_regen zero present")
	t.approx(float(s["cargo_cap"]), 0.0, 1e-6, "cargo_cap zero present")
	t.approx(float(s["sensor_range"]), 0.0, 1e-6, "sensor_range zero present")
	t.approx(float(s["hp_total"]), 490.0, 1e-6, "hp_total")
	t.eq(int(s["part_count"]), 8, "part_count")
	var cost: Dictionary = s["cost"]
	t.eq(int(cost.get("ferrite_plate", 0)), 35, "cost ferrite_plate")
	t.eq(int(cost.get("glass", 0)), 4, "cost glass")
	t.eq(int(cost.get("circuits", 0)), 7, "cost circuits")
	t.eq(int(cost.get("copper_wire", 0)), 20, "cost copper_wire")
	t.eq((s["weapons"] as Array).size(), 0, "no weapons")
	t.approx(float(s["dps"]), 0.0, 1e-6, "dps zero")
	t.approx(float(s["accel_fwd"]), 10200.0 / 45.0, 1e-4, "accel_fwd")
	t.approx(float(s["turn_accel"]), 2500000.0 * ShipDesign.torque_scale_for(45.0) / exp_inertia, 1e-4, "turn_accel")

	# Weapons, shield, sensor max, cargo, fuel, heat, rotation-aware footprint centre.
	var d2 := _blank()
	d2.add_part("cockpit", Vector2i(0, 0))
	var w1 := d2.add_part("wpn_pulse", Vector2i(1, 0), 0)
	var w2 := d2.add_part("wpn_scatter", Vector2i(2, 0), 0)
	d2.add_part("sensor", Vector2i(3, 0), 0)
	d2.add_part("sensor_l", Vector2i(4, 0), 0) # 2x1 at rot0 -> covers (4,0),(5,0)
	d2.add_part("shield_s", Vector2i(0, 1), 0)
	d2.add_part("cargo_s", Vector2i(1, 1), 0)
	d2.add_part("fuel_tank_l", Vector2i(2, 1), 1) # rotated -> 1x2 at (2,1),(2,2)
	d2.add_part("radiator", Vector2i(0, 2), 0)
	var s2 := d2.compute_stats()
	t.eq(s2["weapons"], [w1, w2], "weapons lists uids in order")
	t.approx(float(s2["dps"]), 9.0 * 5.0 * 1.0 + 8.0 * 1.3 * 7.0, 1e-5, "dps estimate")
	t.approx(float(s2["sensor_range"]), 3500.0, 1e-6, "sensor_range is max")
	t.approx(float(s2["shield_cap"]), 150.0, 1e-6, "shield_cap")
	t.approx(float(s2["shield_regen"]), 10.0, 1e-6, "shield_regen")
	t.approx(float(s2["cargo_cap"]), 24.0, 1e-6, "cargo_cap")
	t.approx(float(s2["fuel_cap"]), 450.0, 1e-6, "fuel_cap")
	t.approx(float(s2["heat_cap"]), 40.0, 1e-6, "heat_cap")
	t.approx(float(s2["heat_diss"]), 12.0, 1e-6, "heat_diss")
	t.approx(float(s2["power_gen"]), 0.0, 1e-6, "power_gen zero when no source")
	# Check the rotated fuel tank's mass contributes at the right centre:
	# compute expected com independently using footprint centres.
	var mass := 0.0
	var mx := 0.0
	var my := 0.0
	for uid_v: Variant in d2.parts:
		var p: Dictionary = d2.parts[uid_v]
		var def: Dictionary = DB.part(p["def"])
		var sz: Vector2i = DB.part_size(p["def"], int(p["rot"]))
		var c: Vector2i = p["cell"]
		var m := float(def["mass"])
		mass += m
		mx += m * (float(c.x) + float(sz.x) * 0.5) * 32.0
		my += m * (float(c.y) + float(sz.y) * 0.5) * 32.0
	var exp_com2 := Vector2(mx / mass, my / mass)
	t.approx((s2["com"] as Vector2).x, exp_com2.x, 1e-3, "rotated com.x")
	t.approx((s2["com"] as Vector2).y, exp_com2.y, 1e-3, "rotated com.y")

	# Empty design: all keys present, zero numbers, no nulls.
	var empty := _blank()
	var se := empty.compute_stats()
	for k: String in want_keys:
		t.ok(se.has(k), "empty stats has " + k)
		t.ok(se[k] != null, "empty stats " + k + " not null")
	t.approx(float(se["mass"]), 0.0, 1e-6, "empty mass")
	t.eq(se["com"], Vector2.ZERO, "empty com")
	t.approx(float(se["accel_fwd"]), 0.0, 1e-6, "empty accel_fwd")
	t.approx(float(se["turn_accel"]), 0.0, 1e-6, "empty turn_accel")

	# Stats cache stays in sync after edits.
	var u := d.add_part("hull", Vector2i(5, 5))
	t.eq(int(d.compute_stats()["part_count"]), 9, "stats update after add")
	d.remove_part(u)
	t.eq(int(d.compute_stats()["part_count"]), 8, "stats update after remove")

func _test_roundtrip(t: TestCtx) -> void:
	var d := _blank()
	d.name = "Round Trip"
	d.kind = "ship"
	d.paint = 5
	d.meta = {"author": "tester", "n": 7, "tags": ["a", "b"]}
	var c := d.add_part("cockpit", Vector2i(0, 0), 0)
	d.parts[c]["key"] = "part_3"
	d.parts[c]["toggle"] = true
	d.parts[c]["channel"] = "go"
	d.parts[c]["custom"] = {"type": "always", "channel": "go"}
	var h := d.add_part("hull", Vector2i(1, 0), 0)
	d.parts[h]["paint"] = 2
	var w := d.add_part("wpn_pulse", Vector2i(2, 0), 0)
	d.parts[w]["mods"] = [{"id": "overcharge", "n": 2}, {"id": "homing", "n": 1}]
	d.add_part("thruster_l", Vector2i(3, 0), 1) # rotated 2x2 -> covers (3..4,0..1)

	var dict := d.to_dict()
	t.eq(Save.check(dict), "", "to_dict is JSON-safe")
	var text := JSON.stringify(dict)
	var parsed: Variant = JSON.parse_string(text)
	t.ok(parsed is Dictionary, "to_dict JSON parses")
	var back := ShipDesign.from_dict(parsed)
	t.eq(back.name, d.name, "name round-trip")
	t.eq(back.kind, d.kind, "kind round-trip")
	t.eq(back.paint, 5, "paint round-trip")
	t.eq(int(back.meta.get("n", 0)), 7, "meta round-trip")
	t.eq(back.part_count(), d.part_count(), "part count round-trip")
	t.eq(back.part_at(Vector2i(0, 0)), c, "uid preserved on cell")
	t.eq(back.get_part(c).get("key", ""), "part_3", "key round-trip")
	t.eq(back.get_part(c).get("toggle", false), true, "toggle round-trip")
	t.eq(back.get_part(c).get("channel", ""), "go", "channel round-trip")
	t.eq(back.get_part(c).get("custom", {}).get("type", ""), "always", "custom round-trip")
	t.eq(back.get_part(h).get("paint", -1), 2, "part paint round-trip")
	t.eq(back.get_part(w).get("mods", []), [{"id": "overcharge", "n": 2}, {"id": "homing", "n": 1}], "mods round-trip")
	t.eq(back.part_cells(back.part_at(Vector2i(4, 1))).size(), 4, "rotated multi-cell footprint restored")
	t.gt(float(back.next_uid), float(back.part_count()), "next_uid remains above existing uids")
	# Added part after load does not collide with loaded uids.
	var new_uid := back.add_part("hull", Vector2i(10, 10))
	t.ok(new_uid >= d.next_uid, "new uid after load is fresh")

	# Blueprint round trip.
	var bp := d.to_blueprint()
	t.ok(bp.begins_with("QL1:"), "blueprint prefix")
	var parts_split := bp.split("-")
	t.eq(parts_split.size(), 2, "blueprint has one '-' separator")
	t.eq(str(parts_split[1]).length(), 4, "checksum is 4 hex digits")
	var b := ShipDesign.from_blueprint(bp)
	t.ok(b != null, "blueprint decodes")
	if b != null:
		t.eq(b.to_dict(), d.to_dict(), "blueprint round-trip dict equality")
		t.eq(b.to_blueprint(), bp, "blueprint is deterministic")

func _test_garbage(t: TestCtx) -> void:
	# Garbage dictionaries load sanitised, never crash.
	var g: Dictionary = {
		"name": 123,
		"kind": "deathstar",
		"paint": "blue",
		"next_uid": -4,
		"meta": [1, 2],
		"parts": [
			null, 5, "x",
			{"uid": 0, "def": "hull", "cell": [0, 0]},
			{"uid": 1, "def": "ghost", "cell": [1, 0]},
			{"uid": 2, "def": "hull", "cell": [0, 0], "rot": 9, "key": "bogus", "mods": "x"},
			{"uid": 3, "def": "hull", "cell": [0, 0], "rot": 0}, # overlaps uid 2 -> dropped
			{"uid": 4, "def": "wpn_pulse", "cell": [1, 0], "rot": -7, "key": "part_12",
				"mods": [{"id": "overcharge", "n": 99}, {"id": "nope", "n": 2}, {"id": "homing", "n": 0}, 5],
				"custom": {"a": 1}},
			{"uid": 5, "def": "hull", "cell": "bad"},
			{"uid": 6, "def": "hull", "cell": [1e9, 0]},
			{"uid": 7, "def": "hull", "cell": [2, 0], "key": "part_0"},
			{"uid": 8, "def": "hull", "cell": [3, 0], "key": "part_13"},
			{"uid": 2, "def": "hull", "cell": [9, 9]}, # duplicate uid -> dropped
		],
	}
	var d := ShipDesign.from_dict(g)
	t.eq(d.kind, "ship", "invalid kind falls back to ship without crashing")
	t.eq(d.paint, 0, "bad paint sanitised")
	t.gt(float(d.next_uid), 8.0, "next_uid repaired")
	t.eq(d.meta, {}, "bad meta becomes empty")
	t.eq(d.part_count(), 4, "only valid non-overlapping parts kept")
	t.eq(d.part_at(Vector2i(0, 0)), 2, "first part kept on overlap, later dropped")
	t.eq(d.get_part(2).get("rot", -1), 3, "rot clamped to 0..3")
	t.eq(d.get_part(2).get("key", "x"), "", "invalid key becomes empty")
	t.eq(d.get_part(2).get("mods", [1]), [], "bad mods array becomes empty")
	t.eq(d.get_part(4).get("rot", -1), 0, "negative rot clamped to 0")
	t.eq(d.get_part(4).get("key", ""), "part_12", "valid binding slot kept")
	t.eq(d.get_part(4).get("mods", []), [{"id": "overcharge", "n": 3}, {"id": "homing", "n": 1}], "mods filtered and clamped")
	t.eq(d.get_part(4).get("custom", {}), {"a": 1}, "custom kept")
	t.eq(d.part_at(Vector2i(2, 0)), 7, "part with part_0 key loads with empty key")
	t.eq(d.get_part(7).get("key", "x"), "", "part_0 key cleaned")
	t.eq(d.get_part(8).get("key", "x"), "", "part_13 key cleaned")
	t.eq(d.part_at(Vector2i(1, 0)), 4, "weapon part present")

	# Completely bogus shapes.
	var empty := ShipDesign.from_dict({})
	t.eq(empty.part_count(), 0, "empty dict loads as empty design")
	t.eq(empty.kind, "ship", "default kind")
	t.eq(empty.add_part("hull", Vector2i.ZERO), 1, "sanitised empty design is usable")
	var weird := ShipDesign.from_dict({"parts": {"5": {"def": "hull", "cell": {"x": 0}}}})
	t.eq(weird.part_count(), 0, "non-array cell dictionary entry dropped")
	var weird2 := ShipDesign.from_dict({"parts": "not an array"})
	t.eq(weird2.part_count(), 0, "string parts field ignored")
	var map_form := ShipDesign.from_dict({"parts": {"4": {"def": "hull", "cell": [2, 2]}}})
	t.eq(map_form.part_at(Vector2i(2, 2)), 4, "uid->part dictionary form supported")
	# Design that loses parts still loads and can be used.
	t.ok(d.add_part("thruster_m", Vector2i(10, 0)) > 0, "sanitised design accepts new parts")
	var v := d.validate()
	t.ok(v.has("ok") and v.has("errors") and v.has("warnings"), "sanitised design validates")

	# Bad JSON-ish dict types in every field.
	var bad_fields := ShipDesign.from_dict({"name": ["x"], "kind": 9, "paint": null, "next_uid": "abc", "meta": 3, "parts": [{"uid": "x"}]})
	t.eq(bad_fields.part_count(), 0, "bad field types ignored")

func _test_blueprints(t: TestCtx) -> void:
	# Garbage blueprints always return null.
	var bad: Array[String] = [
		"",
		"QL1:",
		"QL0:AAAA-0000",
		"hello",
		"QL1:!!!!-0000",
		"QL1:AAAA",
		"QL1:AAAA-00",
		"QL1:AAAA-zzzz",
		"QL1:AAA=-0000",
		"QL1:AAAA-0000",
		"QL1:-0000",
	]
	for s: String in bad:
		var r := ShipDesign.from_blueprint(s)
		if r != null:
			t.ok(false, "garbage blueprint should be null: " + s)
		else:
			t.ok(true, "garbage blueprint rejected: " + (s if s.length() < 20 else s.substr(0, 12)))

	var d := _blank()
	d.add_part("hull", Vector2i(0, 0))
	var bp := d.to_blueprint()
	# Tampered checksum.
	var tampered := bp.substr(0, bp.length() - 1) + ("0" if bp.substr(bp.length() - 1, 1) != "0" else "1")
	t.ok(ShipDesign.from_blueprint(tampered) == null, "bad checksum rejected")
	# Tampered payload with original checksum.
	var mid := bp.substr(0, 4)
	var rest := bp.substr(4)
	var flipped := mid + ("A" if mid.substr(0, 1) != "A" else "B") + rest.substr(1)
	t.ok(ShipDesign.from_blueprint(flipped) == null, "bad payload checksum rejected")

	# Valid checksum but invalid JSON inside deflate.
	var json_bad := _wrap_blueprint("not json at all".to_utf8_buffer())
	t.ok(ShipDesign.from_blueprint(json_bad) == null, "invalid JSON payload rejected")
	var arr_json := _wrap_blueprint("[1,2,3]".to_utf8_buffer())
	t.ok(ShipDesign.from_blueprint(arr_json) == null, "non-object JSON payload rejected")
	# Valid JSON but unknown defs -> sanitised design, not null.
	var unknown_def := _wrap_blueprint("{\"kind\":\"ship\",\"parts\":[{\"uid\":1,\"def\":\"nope\",\"cell\":[0,0]}]}".to_utf8_buffer())
	var ud := ShipDesign.from_blueprint(unknown_def)
	t.ok(ud != null, "payload with unknown defs still loads sanitised")
	if ud != null:
		t.eq(ud.part_count(), 0, "unknown def dropped from blueprint")
	# Corrupt deflate with valid checksum.
	var raw_bad := "not deflate data".to_utf8_buffer()
	var bad_deflate := _wrap_raw(raw_bad)
	var bd := ShipDesign.from_blueprint(bad_deflate)
	t.ok(bd == null, "corrupt deflate rejected")
	# Bad base64 with valid checksum.
	var bad_b64 := "!!!!"
	var bad_b64_bp := "QL1:" + bad_b64 + "-%04x" % ShipDesign._checksum16(bad_b64)
	t.ok(ShipDesign.from_blueprint(bad_b64_bp) == null, "invalid base64 rejected")
	# Oversized payload (> 400 KB compressed) rejected.
	var big := PackedByteArray()
	big.resize(420 * 1024)
	for i in big.size():
		big[i] = 1 # highly compressible but raw payload itself is > 400 KB after compression? use random-ish
	# raw_compress of 420KB of 1s would be tiny; instead build a base64 string whose decoded size > 400 KB.
	var long_b64 := Marshalls.raw_to_base64(big) # decodes to 430080 bytes > 409600
	t.ok(long_b64.length() > 546136, "oversize payload test string is long enough")
	var oversized := "QL1:" + long_b64 + "-0000"
	t.ok(ShipDesign.from_blueprint(oversized) == null, "oversized blueprint rejected")
	# A QL2 prefix or lowercase prefix rejected.
	t.ok(ShipDesign.from_blueprint("ql1:" + bp.substr(4)) == null, "lowercase prefix rejected")

func _wrap_blueprint(json_bytes: PackedByteArray) -> String:
	return _wrap_raw(json_bytes.compress(FileAccess.COMPRESSION_DEFLATE))

func _wrap_raw(payload: PackedByteArray) -> String:
	var b64 := Marshalls.raw_to_base64(payload)
	return "QL1:" + b64 + "-%04x" % ShipDesign._checksum16(b64)

func _test_examples(t: TestCtx) -> void:
	var designs: Dictionary = {
		"starter_ship": ExampleDesigns.starter_ship(),
		"starter_drone": ExampleDesigns.starter_drone(),
		"gunship": ExampleDesigns.gunship(),
		"hauler": ExampleDesigns.hauler(),
		"mothership": ExampleDesigns.mothership(),
		"station": ExampleDesigns.station(),
	}
	for nm: String in designs:
		var d: ShipDesign = designs[nm]
		t.gt(float(d.part_count()), 0.0, nm + " has parts")
		var v := d.validate()
		t.ok(v.ok, "%s validates (%s)" % [nm, str(v.errors)])
		t.ok((v.warnings as Array).is_empty(), "%s has no warnings (%s)" % [nm, str(v.warnings)])
		t.ok(d.to_blueprint().length() < 200 * 1024, nm + " blueprint is compact")
		var b := ShipDesign.from_blueprint(d.to_blueprint())
		t.ok(b != null, nm + " blueprint decodes")
		if b != null:
			t.eq(b.part_count(), d.part_count(), nm + " blueprint keeps all parts")
			t.eq(b.validate().ok, true, nm + " blueprint validates")
	# Content checks.
	var ship := designs["starter_ship"] as ShipDesign
	t.eq(ship.kind, "ship", "starter_ship kind")
	var ss := ship.compute_stats()
	t.gt(float(ss["thrust_fwd"]), 0.0, "starter ship has forward thrust")
	t.gt(float(ss["power_gen"]), 0.0, "starter ship generates power")
	t.gt(float(ss["fuel_cap"]), 0.0, "starter ship has fuel")
	t.gt(float(ss["shield_cap"]), 0.0, "starter ship has a shield")
	var dr := designs["starter_drone"] as ShipDesign
	t.eq(dr.kind, "drone", "starter_drone kind")
	t.eq(dr.core_uids().size(), 1, "drone has one core")
	t.ok(dr.part_count() <= 24, "drone within part limit")
	var ms := designs["mothership"] as ShipDesign
	t.eq(ms.kind, "mothership", "mothership kind")
	var services: Dictionary = {}
	for uid_v: Variant in ms.parts:
		var def: Dictionary = DB.part(ms.parts[uid_v]["def"])
		if def.has("hangar"):
			services["hangar"] = true
		if def.has("drones"):
			services["drones"] = true
		if def.has("factory"):
			services["factory"] = true
		if def.has("weapon"):
			services["weapon"] = true
		if def.get("interior", "") == "quarters":
			services["quarters"] = true
		if def.get("interior", "") == "medbay":
			services["medbay"] = true
	for k: String in ["hangar", "drones", "factory", "weapon", "quarters", "medbay"]:
		t.ok(services.has(k), "mothership has " + k)
	var st := designs["station"] as ShipDesign
	t.eq(st.kind, "station", "station kind")
	var st_services: Dictionary = {}
	var st_docks := 0
	var st_turrets := 0
	for uid_v: Variant in st.parts:
		var def: Dictionary = DB.part(st.parts[uid_v]["def"])
		if def.has("service"):
			st_services[str(def["service"])] = true
		if def.get("dock", false):
			st_docks += 1
		if def.has("weapon"):
			st_turrets += 1
		if str(def.get("core", "")) == "station":
			st_services["core"] = true
	for k: String in ["market", "missions", "shipyard", "hangar", "crew", "bar", "core"]:
		t.ok(st_services.has(k), "station has service " + k)
	t.ok(st_docks >= 2, "station has docking ports")
	t.ok(st_turrets >= 2, "station has turrets")
	t.gt(float(st.compute_stats()["sensor_range"]), 0.0, "station has sensors")
	# Wreck is intentionally broken.
	var wreck := ExampleDesigns.wreck()
	t.ok(not wreck.validate().ok, "wreck is intentionally invalid")
	t.eq(wreck.core_uids().size(), 0, "wreck has no working core")
	t.gt(float(wreck.part_count()), 0.0, "wreck still has hull pieces")
	var wr := wreck.bounds()
	var holes := 0
	for y in range(wr.position.y, wr.end.y):
		for x in range(wr.position.x, wr.end.x):
			if wreck.part_at(Vector2i(x, y)) == 0:
				holes += 1
	t.gt(float(holes), 0.0, "wreck has holes in its bounding box")
	var allfx := ExampleDesigns.all()
	t.eq(allfx.size(), 8, "ExampleDesigns.all has 8 designs (including the roomy Pathfinder)")

func _test_clone_extract(t: TestCtx) -> void:
	var d := _blank()
	d.name = "Orig"
	d.paint = 4
	d.meta = {"k": [1, 2]}
	var c := d.add_part("cockpit", Vector2i(0, 0))
	var h1 := d.add_part("hull", Vector2i(1, 0))
	var h2 := d.add_part("hull", Vector2i(2, 0))
	d.parts[h1]["custom"] = {"x": 1}
	d.parts[h1]["mods"] = [{"id": "fire", "n": 2}]
	var cl := d.clone()
	t.eq(cl.to_dict(), d.to_dict(), "clone equals original")
	# Deep copy: mutate clone's nested data, original unaffected.
	cl.parts[h1]["custom"]["x"] = 99
	(cl.parts[h1]["mods"] as Array)[0]["n"] = 1
	cl.meta["k"].append(3)
	cl.remove_part(h2)
	t.eq(int(d.parts[h1]["custom"]["x"]), 1, "clone custom is deep")
	t.eq(int((d.parts[h1]["mods"] as Array)[0]["n"]), 2, "clone mods are deep")
	t.eq((d.meta["k"] as Array).size(), 2, "clone meta is deep")
	t.eq(d.part_count(), 3, "removing from clone leaves original")
	t.eq(d.part_at(Vector2i(2, 0)), h2, "original cell index intact")
	t.eq(cl.part_at(Vector2i(2, 0)), 0, "clone cell index updated")

	# extract removes parts and keeps the same cells/uids/hp mapping.
	var ex: ShipDesign = d.extract([h1, h2])
	t.eq(d.part_count(), 1, "extract removed parts from original")
	t.eq(d.part_at(Vector2i(1, 0)), 0, "original cell index cleared by extract")
	t.eq(ex.part_count(), 2, "extracted design has the parts")
	t.eq(ex.part_at(Vector2i(1, 0)), h1, "extracted keeps uid and cell")
	t.eq(ex.part_cells(h2), [Vector2i(2, 0)], "extracted keeps cell coordinates")
	t.eq(int(ex.parts[h1]["custom"]["x"]), 1, "extracted parts keep custom data")
	t.eq(ex.name, "Orig", "extracted copies name")
	t.eq(ex.paint, 4, "extracted copies paint")
	var new_original_uid := d.add_part("hull", Vector2i(5, 5))
	t.ok(new_original_uid != h1 and new_original_uid != h2, "new uid does not collide after extract")
	var new_extract_uid := ex.add_part("hull", Vector2i(5, 5))
	t.ok(new_extract_uid != h1 and new_extract_uid != h2, "extracted design continues uids")

func _test_large(t: TestCtx) -> void:
	var d := _blank()
	d.name = "Leviathan"
	var w := 100
	var h := 50
	for y in h:
		for x in w:
			var def_id := "hull"
			if x == 0 and y == 0:
				def_id = "cockpit"
			elif x == 1 and y == 0:
				def_id = "thruster_m"
			elif x == 2 and y == 0:
				def_id = "reactor_s"
			elif x == 3 and y == 0:
				def_id = "radiator"
			elif x == 4 and y == 0:
				def_id = "fuel_tank"
			var u := d.add_part(def_id, Vector2i(x, y), 0)
			if u < 0:
				t.ok(false, "failed to add 5000-part cell %d,%d" % [x, y])
				return
	t.eq(d.part_count(), 5000, "5000 parts built")
	t.eq(d.bounds(), Rect2i(0, 0, w, h), "5000-part bounds")
	var t0 := Time.get_ticks_usec()
	var bp := d.to_blueprint()
	var t_bp := Time.get_ticks_usec() - t0
	var bp_bytes := bp.length()
	t.lt(float(bp_bytes), 200.0 * 1024.0, "5000-part blueprint under 200 KB (got %d bytes)" % bp_bytes)
	t0 = Time.get_ticks_usec()
	var back := ShipDesign.from_blueprint(bp)
	var t_dec := Time.get_ticks_usec() - t0
	t.ok(back != null, "5000-part blueprint decodes")
	if back != null:
		t.eq(back.part_count(), 5000, "5000 parts round-trip")
		t.eq(back.bounds(), Rect2i(0, 0, w, h), "bounds round-trip")
		t.eq(back.part_at(Vector2i(99, 49)), d.part_at(Vector2i(99, 49)), "sample uid round-trip")
		t.eq(back.part_at(Vector2i(2, 0)), d.part_at(Vector2i(2, 0)), "reactor uid round-trip")
		t.eq(back.kind, "ship", "kind round-trip")
	print("   [ship_design] 5000-part blueprint: %d bytes, encode %.1f ms, decode %.1f ms" % [bp_bytes, float(t_bp) / 1000.0, float(t_dec) / 1000.0])
	# A 5000-part solid ship's connected group is one group of 5000.
	var groups := d.connected_groups()
	t.eq(groups.size(), 1, "5000-part solid ship is one connected group")
	if groups.size() == 1:
		t.eq((groups[0] as Array).size(), 5000, "single group holds every part")
