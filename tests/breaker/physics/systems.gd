extends RefCounted
## Breaker: power, heat, fuel, cargo and logic abuse (attacks 7 and 8 of the physics brief).

const H := preload("res://tests/breaker/physics/helpers.gd")
const SEED := 88117

func _straight_ship(include_fuel: bool = true, include_shield: bool = false) -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "SystemsShip"
	d.add_part("thruster_m", Vector2i(0, 0), 0)
	d.add_part("hull", Vector2i(1, 0), 0)
	d.add_part("reactor_s", Vector2i(2, 0), 0)
	d.add_part("radiator", Vector2i(3, 0), 0)
	d.add_part("cockpit", Vector2i(4, 0), 0)
	if include_fuel:
		d.add_part("fuel_tank", Vector2i(2, 1), 0)
	if include_shield:
		d.add_part("shield_s", Vector2i(3, 1), 0)
	return d

# --- attack 7: boost, overheat, draw_power, cargo ------------------------------------------

func _test_boost_and_fuel(t: TestCtx, w: Node) -> void:
	var v := H.spawn(w, _straight_ship(true), {"pos": Vector2(0, 0), "team": C.TEAM_PLAYER})
	var ref := H.spawn(w, _straight_ship(true), {"pos": Vector2(0, 2000), "team": C.TEAM_PLAYER})
	await t.step(2)
	v.fuel = 100.0
	ref.fuel = 0.0
	ref.control["boost"] = false
	v.control["thrust"] = Vector2(1, 0)
	v.control["boost"] = true
	ref.control["thrust"] = Vector2(1, 0)
	var min_fuel := INF
	for i in 30:
		await t.step(1)
		min_fuel = minf(min_fuel, v.fuel)
	t.approx(v.fuel, 100.0 - 0.8 * 0.5, 0.02, "boost drains 0.8 fuel/s (got %.3f after 0.5 s)" % v.fuel)
	t.gt(v.linear_velocity.x, ref.linear_velocity.x * 1.5, "boost accelerates much harder while fuel lasts")
	# Run to empty; boost must stop at 0 and never go negative.
	v.fuel = 0.30
	var reached_zero := false
	var zero_frame_vel := 0.0
	var min_after := INF
	for i in 60:
		await t.step(1)
		min_fuel = minf(min_fuel, v.fuel)
		if v.fuel <= 1e-9 and not reached_zero:
			reached_zero = true
			zero_frame_vel = v.linear_velocity.x
		if reached_zero:
			min_after = minf(min_after, v.fuel)
	t.ok(reached_zero, "boost fuel drains to zero")
	t.ok(min_fuel >= -1e-9, "fuel never goes negative during boost (min %.6f)" % min_fuel)
	t.approx(v.fuel, 0.0, 1e-6, "fuel stays at exactly zero while boost held")
	t.approx(v.fuel, 0.0, 1e-6, "fuel remains zero after empty boost")
	# Once empty, acceleration over 30 frames must match a non-boosting reference (within tolerance).
	var empty_v := v.linear_velocity.x
	ref.linear_velocity = Vector2(empty_v, 0)
	ref.control["boost"] = false
	await t.step(30)
	var boost_gain := v.linear_velocity.x - empty_v
	var normal_gain := ref.linear_velocity.x - empty_v
	t.approx(boost_gain, normal_gain, maxf(1.0, absf(normal_gain) * 0.05), "after fuel is 0 boosting stops (empty gain %.2f vs normal gain %.2f)" % [boost_gain, normal_gain])
	v.queue_free()
	ref.queue_free()
	await t.step(2)

func _test_overheat(t: TestCtx, w: Node) -> void:
	var hot := ShipDesign.new()
	hot.name = "HotboxBreaker"
	hot.add_part("thruster_m", Vector2i(0, 0), 0)
	hot.add_part("reactor_s", Vector2i(1, 0), 0)
	hot.add_part("cockpit", Vector2i(2, 0), 0)
	var events: Array = []
	var frames: Array[int] = []
	var cb := func(d: Dictionary) -> void:
		events.append(d)
		frames.append(Engine.get_physics_frames())
	Ev.on("overheat", cb)
	var v := H.spawn(w, hot, {"pos": Vector2(0, 4000), "team": C.TEAM_PLAYER})
	await t.step(1)
	var cockpit_uid := v.design.part_at(Vector2i(2, 0))
	var reactor_uid := v.design.part_at(Vector2i(1, 0))
	var cp0 := v.part_hp(cockpit_uid)
	var rx0 := v.part_hp(reactor_uid)
	for i in 600: # 10 s
		await t.step(1)
	Ev.off("overheat", cb)
	t.gt(float(events.size()), 0.0, "overheating emits overheat events")
	var bad_interval := ""
	var min_gap := 1000000
	for i in range(1, frames.size()):
		var gap := frames[i] - frames[i - 1]
		min_gap = mini(min_gap, gap)
		if gap < 120:
			bad_interval = "frames[%d]=%d frames[%d]=%d gap=%d (<120)" % [i - 1, frames[i - 1], i, frames[i], gap]
	t.eq(bad_interval, "", "overheat event at most once per 2 s (events=%d frames=%s min_gap=%d)" % [events.size(), str(frames), min_gap])
	if not events.is_empty():
		t.ok(events[0] is Dictionary, "overheat event payload is a Dictionary")
	t.lt(v.part_hp(cockpit_uid), cp0, "overheat damages cockpit (hp %.2f -> %.2f)" % [cp0, v.part_hp(cockpit_uid)])
	t.lt(v.part_hp(reactor_uid), rx0, "overheat damages reactor (hp %.2f -> %.2f)" % [rx0, v.part_hp(reactor_uid)])
	# Expect ~3 dps over the time spent above cap; heat crossed cap within the first 0.2 s.
	var loss_cp := cp0 - v.part_hp(cockpit_uid)
	t.gt(loss_cp, 20.0, "overheat damage over 10 s is substantial (cockpit loss %.2f)" % loss_cp)
	t.lt(loss_cp, 34.0, "overheat damage is around 3 dps (cockpit loss %.2f <= 34)" % loss_cp)
	v.queue_free()
	await t.step(2)

func _test_draw_power(t: TestCtx, w: Node) -> void:
	var v := H.spawn(w, _straight_ship(true), {"pos": Vector2(0, 6000), "team": C.TEAM_PLAYER})
	await t.step(1)
	# Deterministic cases.
	for case in [[100.0, 40.0], [100.0, 100.0], [100.0, 150.0], [0.0, 10.0], [50.0, 0.0], [50.0, -5.0], [50.0, 1e12]]:
		v.energy = float(case[0])
		var amt := float(case[1])
		var r := v.draw_power(amt)
		var label := "draw_power(energy=%.1f amount=%.1f)" % [case[0], amt]
		t.ok(is_finite(r) and r >= 0.0 and r <= 1.0, "%s returns fraction in 0..1 (got %s)" % [label, str(r)])
		t.ok(v.energy >= -1e-9, "%s leaves energy non-negative (got %.6f)" % [label, v.energy])
		if amt <= 0.0:
			t.approx(v.energy, float(case[0]), 1e-6, "%s is a no-op on energy" % label)
		elif float(case[0]) >= amt:
			t.approx(r, 1.0, 1e-6, "%s returns 1 when energy covers it" % label)
			t.approx(v.energy, float(case[0]) - amt, 1e-6, "%s subtracts amount" % label)
		else:
			t.approx(v.energy, 0.0, 1e-6, "%s drains energy to zero" % label)
	if true:
		pass
	# Random positive amounts and energies.
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED
	var bad := ""
	for i in 300:
		v.energy = rng.randf_range(0.0, 1500.0)
		var e0 := v.energy
		var amt2 := rng.randf_range(0.0001, 2000.0)
		if i % 17 == 0:
			amt2 = 0.0000001
		var r2 := v.draw_power(amt2)
		if not (is_finite(r2) and r2 >= 0.0 and r2 <= 1.0):
			bad = "case %d seed %d energy=%.4f amount=%.4f r=%s" % [i, SEED, e0, amt2, str(r2)]
			break
		if v.energy < -1e-9 or v.energy > e0 + 1e-9:
			bad = "case %d seed %d energy before=%.4f after=%.4f" % [i, SEED, e0, v.energy]
			break
		var expect_r := 1.0 if e0 >= amt2 else e0 / amt2
		if absf(r2 - expect_r) > 1e-4:
			bad = "case %d seed %d energy=%.4f amount=%.4f r=%.6f want=%.6f" % [i, SEED, e0, amt2, r2, expect_r]
			break
	t.eq(bad, "", "draw_power 300 random cases: fraction in 0..1, energy non-negative and exact%s" % ("" if bad == "" else " (" + bad + ")"))
	# Non-finite amount abuse: must still return a finite fraction in 0..1 without negative energy.
	for amt3 in [INF, NAN]:
		v.energy = 25.0
		var r3 := v.draw_power(amt3)
		t.ok(is_finite(r3) and r3 >= 0.0 and r3 <= 1.0, "draw_power(amount=%s) seed=%d returns finite fraction in 0..1 (got %s)" % [str(amt3), SEED, str(r3)])
		t.ok(v.energy >= -1e-9, "draw_power(amount=%s) seed=%d leaves energy non-negative (got %.4f)" % [str(amt3), SEED, v.energy])
	v.queue_free()
	await t.step(2)

func _test_cargo(t: TestCtx, w: Node) -> void:
	var v := H.spawn(w, ExampleDesigns.starter_ship(), {"pos": Vector2(0, 8000), "team": C.TEAM_PLAYER})
	await t.step(1)
	var cap := int(v.stats["cargo_cap"])
	t.gt(float(cap), 0.0, "starter ship has cargo capacity %d" % cap)
	t.eq(v.add_cargo("", 10), 0, "add_cargo with empty id returns 0")
	t.eq(v.add_cargo("ferrite_plate", 0), 0, "add_cargo zero returns 0")
	t.eq(v.add_cargo("ferrite_plate", -5), 0, "add_cargo negative returns 0 and adds nothing")
	t.eq(v.cargo_used(), 0, "cargo still empty after invalid adds")
	# Oversized adds are clamped to capacity.
	t.eq(v.add_cargo("ferrite_plate", 1000000), cap, "add_cargo huge clamped to capacity")
	t.eq(v.cargo_used(), cap, "cargo_used equals capacity after huge add")
	t.eq(v.add_cargo("glass", 1), 0, "full hold rejects more cargo")
	# take_cargo never returns more than present, negatives/zero no-ops, unknown harmless.
	t.eq(v.take_cargo("ferrite_plate", -3), 0, "take_cargo negative returns 0")
	t.eq(v.take_cargo("ferrite_plate", 0), 0, "take_cargo zero returns 0")
	t.eq(v.cargo_used(), cap, "invalid takes leave cargo untouched")
	t.eq(v.take_cargo("unknown_resource_xyz", 5), 0, "take_cargo unknown id returns 0 without error")
	t.eq(v.add_cargo("unknown_resource_xyz", 3), 0, "add_cargo unknown id on full hold adds nothing and does not crash")
	var huge_take := v.take_cargo("ferrite_plate", 1000000000)
	t.eq(huge_take, cap, "take_cargo huge returns only what is present")
	t.eq(v.cargo_used(), 0, "cargo empty after huge take")
	t.eq(v.cargo.has("ferrite_plate"), false, "zero-quantity cargo entry removed")
	# Unknown id on empty hold: either rejected or stored, but must stay within capacity and take correctly.
	var unknown_added := v.add_cargo("unknown_resource_xyz", 5)
	t.ok(unknown_added >= 0 and unknown_added <= 5 and v.cargo_used() <= cap, "add_cargo unknown id harmless (returned %d, used %d)" % [unknown_added, v.cargo_used()])
	if unknown_added > 0:
		var got_unknown := v.take_cargo("unknown_resource_xyz", 100)
		t.eq(got_unknown, unknown_added, "take_cargo returns stored unknown id amount and no more")
	# Random operation soak.
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED ^ 0x5A5A
	var bad := ""
	var ids := ["ferrite_plate", "glass", "copper_wire", "bogus_id", ""]
	for i in 500:
		var id: String = ids[rng.randi_range(0, ids.size() - 1)]
		var n := rng.randi_range(-50, 500)
		if rng.randf() < 0.5:
			var got := v.add_cargo(id, n)
			if n <= 0 or id == "":
				if got != 0:
					bad = "add invalid id='%s' n=%d returned %d" % [id, n, got]
			else:
				if got < 0 or got > maxi(n, 0):
					bad = "add id='%s' n=%d returned %d" % [id, n, got]
		else:
			var before := int(v.cargo.get(id, 0))
			var took := v.take_cargo(id, n)
			if n <= 0 and took != 0:
				bad = "take id='%s' n=%d returned %d" % [id, n, took]
			if took < 0 or took > before:
				bad = "take id='%s' n=%d returned %d > have %d" % [id, n, took, before]
		if v.cargo_used() > cap:
			bad = "case %d seed=%d cargo_used=%d > cap=%d" % [i, SEED ^ 0x5A5A, v.cargo_used(), cap]
		for k_v: Variant in v.cargo:
			if int(v.cargo[k_v]) <= 0:
				bad = "case %d cargo holds non-positive qty for %s: %s" % [i, str(k_v), str(v.cargo[k_v])]
		if bad != "":
			break
	t.eq(bad, "", "cargo 500 random ops stay within capacity with no negative/zero entries%s" % ("" if bad == "" else " (" + bad + ")"))
	# Capacity loss after a rebuild that removes cargo bays.
	v.cargo.clear()
	t.eq(v.add_cargo("ferrite_plate", cap), cap, "refill cargo before removing bay")
	var cargo_uid := v.design.part_at(Vector2i(4, 2))
	t.gt(float(cargo_uid), 0.0, "starter ship cargo_s uid found")
	v.design.remove_part(cargo_uid)
	v.rebuild()
	t.eq(int(v.stats["cargo_cap"]), 0, "removing cargo_s drops cargo_cap to 0")
	t.ok(v.cargo_used() <= 0, "rebuild trims cargo when cargo bay removed (used=%d)" % v.cargo_used())
	v.queue_free()
	# Partial capacity loss on the hauler (two cargo_l bays).
	var h := H.spawn(w, ExampleDesigns.hauler(), {"pos": Vector2(0, 12000), "team": C.TEAM_PLAYER})
	await t.step(1)
	var hcap := int(h.stats["cargo_cap"])
	t.eq(hcap, 320, "hauler has 320 cargo capacity")
	t.eq(h.add_cargo("glass", 300), 300, "hauler accepts 300 cargo")
	h.add_cargo("copper_wire", 20)
	t.eq(h.cargo_used(), 320, "hauler hold full")
	var bay_uid := h.design.part_at(Vector2i(2, 0))
	t.gt(float(bay_uid), 0.0, "hauler cargo_l bay uid found")
	h.design.remove_part(bay_uid)
	h.rebuild()
	t.eq(int(h.stats["cargo_cap"]), 160, "hauler capacity drops to 160 after removing one bay")
	t.ok(h.cargo_used() <= 160, "rebuild trims hauler cargo to new capacity (used=%d)" % h.cargo_used())
	var sum_ok := true
	for k_v2: Variant in h.cargo:
		if int(h.cargo[k_v2]) <= 0:
			sum_ok = false
	t.ok(sum_ok, "hauler cargo has no zero/negative entries after trim")
	h.queue_free()
	await t.step(2)

# --- attack 8: logic abuse ------------------------------------------------------------------

func _logic_base() -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "LogicAbuse"
	d.add_part("cockpit", Vector2i(0, 0), 0)
	d.add_part("reactor_s", Vector2i(1, 0), 0)
	d.add_part("radiator", Vector2i(2, 0), 0)
	d.add_part("thruster_m", Vector2i(3, 0), 0)
	return d

func _check_channels_clean(t: TestCtx, v: Vessel, label: String) -> void:
	var bad := ""
	for k_v: Variant in v.channels:
		if not (k_v is String):
			bad = "non-string channel key %s" % str(k_v)
			break
		var val: Variant = v.channels[k_v]
		if not (val is bool):
			bad = "channel '%s' has non-bool value %s (%s)" % [str(k_v).substr(0, 20), str(val), type_string(typeof(val))]
			break
	t.eq(bad, "", "%s: all channel keys are strings and values are bools%s" % [label, ("" if bad == "" else " (" + bad + ")")])
	t.ok(H.state_finite(v), "%s: vessel state finite after logic evaluation" % label)

func _place_logic_grid(d: ShipDesign, defs: Array, x0: int, y0: int, cols: int, customs: Array) -> void:
	for i in defs.size():
		var x := x0 + (i % cols)
		var y := y0 + (i / cols)
		var uid := d.add_part(str(defs[i]), Vector2i(x, y), 0)
		if uid > 0 and i < customs.size():
			d.parts[uid]["custom"] = customs[i]

func _odd_channel() -> String:
	return "odd " + String.chr(1) + "\n\t" + String.chr(0x1F600) + " |/\\\"'"

func _long_channel(letter: String, n: int = 500) -> String:
	return ("ch_" + letter.repeat(n)).substr(0, 3 + n)

func _test_logic_sensors(t: TestCtx, w: Node) -> void:
	var d := _logic_base()
	# Move base parts to row 0 left; put sensors in a grid below/right.
	var defs: Array = []
	var customs: Array = []
	var odd_ch := _odd_channel()
	var long_ch := _long_channel("x", 500)
	var cases: Array = [
		{},
		{"channel": "c_missing_type"},
		{"type": "always"},
		{"type": "always", "channel": 12345},
		{"type": "always", "channel": ["a"]},
		{"type": ["always"], "channel": "c_bad_type"},
		{"type": "enemy_in_range", "op": "<", "value": 500.0, "channel": "c_enemy"},
		{"type": "distance", "point": ["x", 1], "op": "<", "value": 10, "channel": "c_point_bad"},
		{"type": "distance", "point": [1e308, -1e308], "op": "<", "value": 10, "channel": "c_point_huge"},
		{"type": "distance", "point": [NAN, INF], "op": "<", "value": 10, "channel": "c_point_nan"},
		{"type": "distance", "op": "<", "value": 10, "channel": "c_point_missing"},
		{"type": "hull_pct", "op": ">=", "value": -999999, "channel": "c_hull_neg"},
		{"type": "hull_pct", "op": "<", "value": 1e308, "channel": "c_hull_huge"},
		{"type": "hull_pct", "op": "bogus", "value": 50, "channel": "c_bad_op"},
		{"type": "hull_pct", "op": "<", "value": "not a number", "channel": "c_bad_value"},
		{"type": "hull_pct", "op": "<", "value": NAN, "channel": "c_nan_value"},
		{"type": "hull_pct", "op": "<", "value": INF, "channel": "c_inf_value"},
		{"type": "shield_pct", "op": ">", "value": -1, "channel": "c_shield"},
		{"type": "heat_pct", "op": ">", "value": -1, "channel": "c_heat"},
		{"type": "cargo_pct", "op": ">", "value": -1, "channel": "c_cargo"},
		{"type": "fuel_pct", "op": ">", "value": -1, "channel": "c_fuel"},
		{"type": "unknown_sensor_kind", "op": "<", "value": 1, "channel": "c_unknown"},
		{"type": "always", "channel": ""},
		{"type": "always", "channel": long_ch},
		{"type": "always", "channel": odd_ch},
		{"type": "always", "channel": "c_gate_in"},
	]
	for c_v: Variant in cases:
		defs.append("logic_sensor")
		customs.append(c_v)
	# Non-dictionary custom field on one sensor part.
	_place_logic_grid(d, defs, 0, 2, 7, customs)
	# Set one sensor's custom to a non-dictionary value after placement.
	var uids: Array = d.parts.keys()
	# find a logic_sensor with uid; pick the last one and corrupt its custom
	for uid_v: Variant in uids:
		if str(d.parts[uid_v]["def"]) == "logic_sensor":
			d.parts[uid_v]["custom"] = "not a dictionary"
			break
	# Add a gate using some abuse channels.
	var g_uid := d.add_part("logic_gate", Vector2i(0, 8), 0)
	d.parts[g_uid]["custom"] = {"gate": "and", "in_a": "c_gate_in", "in_b": long_ch, "channel": "c_and"}
	var v := H.spawn(w, d, {"pos": Vector2(0, -3000), "team": C.TEAM_PLAYER})
	await t.step(150)
	_check_channels_clean(t, v, "sensor abuse")
	t.eq(bool(v.channels.get("c_enemy", true)), false, "enemy_in_range sensor with no enemies (1e9 px) is not < 500 -> false")
	t.ok(v.channels.has(odd_ch), "odd-character channel name is stored verbatim")
	t.eq(bool(v.channels.get(odd_ch, false)), true, "always sensor with odd channel name evaluates true")
	t.eq(v.channels.has(long_ch), true, "500-char channel name is stored")
	t.eq(bool(v.channels.get("c_and", false)), true, "gate reading sensor channels evaluates true")
	t.ok(not v.channels.has(""), "empty channel name is never created")
	v.queue_free()
	await t.step(2)

func _test_logic_timers_gates(t: TestCtx, w: Node) -> void:
	var d := _logic_base()
	var defs: Array = []
	var customs: Array = []
	var timer_cases: Array = [
		{"channel": "t_zero", "interval": 0.0},
		{"channel": "t_neg", "interval": -1.0},
		{"channel": "t_nan", "interval": NAN},
		{"channel": "t_inf", "interval": INF},
		{"channel": "t_str", "interval": "fast"},
		{"channel": "t_tiny", "interval": 0.000001, "duty": 0.5},
		{"channel": "t_huge", "interval": 1e300, "duty": 0.5},
		{"channel": "t_duty_neg", "interval": 0.4, "duty": -5.0},
		{"channel": "t_duty_big", "interval": 0.4, "duty": 5.0},
		{"channel": "t_duty_nan", "interval": 0.4, "duty": NAN},
		{"interval": 0.4, "duty": 0.5},
		{"channel": 7, "interval": 0.4},
	]
	for c_v: Variant in timer_cases:
		defs.append("logic_timer")
		customs.append(c_v)
	var gate_cases: Array = [
		{"gate": "not", "in_a": "self_not", "channel": "self_not"},
		{"gate": "and", "in_a": "cyc_a", "in_b": "cyc_b", "channel": "cyc_a"},
		{"gate": "or", "in_a": "cyc_b", "in_b": "cyc_a", "channel": "cyc_b"},
		{"gate": "xor", "in_a": "cyc_a", "in_b": "cyc_a", "channel": "cyc_x"},
		{"gate": "not", "in_a": "", "in_b": "", "channel": "g_empty_in"},
		{"gate": "and", "in_a": 5, "in_b": null, "channel": "g_bad_in"},
		{"gate": "nand", "in_a": "a", "in_b": "b", "channel": "g_unknown"},
		{"gate": "OR", "in_a": "a", "in_b": "b", "channel": "g_case"},
		{"gate": "or", "in_a": _long_channel("y", 500), "in_b": "odd " + String.chr(1), "channel": "odd " + String.chr(1)},
		{"in_a": "a", "channel": "g_missing_type"},
		{"gate": "and", "in_a": "t_tiny", "in_b": "self_not", "channel": "g_mix"},
	]
	for c_v2: Variant in gate_cases:
		defs.append("logic_gate")
		customs.append(c_v2)
	_place_logic_grid(d, defs, 0, 2, 6, customs)
	var v := H.spawn(w, d, {"pos": Vector2(0, -6000), "team": C.TEAM_PLAYER})
	var t0 := Time.get_ticks_usec()
	var saw_self_false := false
	var saw_self_true := false
	for i in 180:
		await t.step(1)
		if v.channels.has("self_not"):
			if bool(v.channels["self_not"]):
				saw_self_true = true
			else:
				saw_self_false = true
	var elapsed_ms := float(Time.get_ticks_usec() - t0) / 1000.0
	_check_channels_clean(t, v, "timer/gate abuse")
	t.ok(not v.channels.has("t_zero") and not v.channels.has("t_neg") and not v.channels.has("t_nan") and not v.channels.has("t_inf") and not v.channels.has("t_str"), "invalid timer intervals (0/neg/NaN/Inf/string) produce no channel")
	t.ok(not v.channels.has("g_unknown") and not v.channels.has("g_case") and not v.channels.has("g_missing_type"), "unknown/missing gate types produce no channel")
	t.ok(v.channels.has("g_bad_in") and bool(v.channels["g_bad_in"]) == false, "gate with nonsense inputs evaluates false (present=%s value=%s)" % [str(v.channels.has("g_bad_in")), str(v.channels.get("g_bad_in", "absent"))])
	t.ok(v.channels.has("g_empty_in") and bool(v.channels["g_empty_in"]) == true, "NOT gate with empty input channel evaluates true")
	t.ok(saw_self_true and saw_self_false, "self-referencing NOT gate oscillates deterministically using previous tick (true=%s false=%s)" % [str(saw_self_true), str(saw_self_false)])
	t.lt(elapsed_ms, 2000.0, "timer/gate cycle abuse evaluation stays bounded (180 frames in %.1f ms)" % elapsed_ms)
	v.queue_free()
	await t.step(2)

func _test_logic_many(t: TestCtx, w: Node) -> void:
	# 200 logic parts on one ship plus a few base parts, 16x16 grid region.
	var d := ShipDesign.new()
	d.name = "Logic200"
	# Fill row 0 with base parts and a strip of logic parts; rest of 15x15 grid logic parts.
	d.add_part("cockpit", Vector2i(0, 0), 0)
	d.add_part("reactor_s", Vector2i(1, 0), 0)
	d.add_part("radiator", Vector2i(2, 0), 0)
	d.add_part("thruster_m", Vector2i(3, 0), 0)
	# Add 200 logic parts in rows y=0.. (starting at x=4) using 16 columns.
	var count := 0
	for y in 14:
		for x in 16:
			if count >= 200:
				break
			if d.part_at(Vector2i(x, y)) != 0:
				continue
			var kind := "logic_sensor" if count % 3 == 0 else ("logic_timer" if count % 3 == 1 else "logic_gate")
			var uid := d.add_part(kind, Vector2i(x, y), 0)
			if uid < 0:
				continue
			var ch := "n%d" % count
			if kind == "logic_sensor":
				d.parts[uid]["custom"] = {"type": "always" if count % 2 == 0 else "hull_pct", "op": ">", "value": -10, "channel": "s_" + ch}
			elif kind == "logic_timer":
				d.parts[uid]["custom"] = {"channel": "t_" + ch, "interval": 0.25 + float(count % 5) * 0.1, "duty": 0.5}
			else:
				d.parts[uid]["custom"] = {"gate": "and" if count % 2 == 0 else "xor", "in_a": "s_n%d" % ((count / 3) * 3), "in_b": "t_n%d" % ((count / 3) * 3 + 1), "channel": "g_" + ch}
			count += 1
		if count >= 200:
			break
	t.eq(d.part_count(), 204, "logic ship built with 200 logic parts + 4 base parts (got %d)" % d.part_count())
	var v := H.spawn(w, d, {"pos": Vector2(0, -9000), "team": C.TEAM_PLAYER})
	await t.step(2)
	var t0 := Time.get_ticks_usec()
	for i in 600:
		await t.step(1)
	var elapsed_ms2 := float(Time.get_ticks_usec() - t0) / 1000.0
	_check_channels_clean(t, v, "200 logic parts")
	t.gt(float(v.channels.size()), 100.0, "200 logic parts produce channels (%d)" % v.channels.size())
	t.lt(elapsed_ms2, 3000.0, "200 logic parts evaluation bounded over 600 frames (%.1f ms)" % elapsed_ms2)
	print("   [logic] 200 logic parts: 600 frames in %.2f ms (%.4f ms/frame)" % [elapsed_ms2, elapsed_ms2 / 600.0])
	v.queue_free()
	await t.step(2)

func _test_bad_channel_field(t: TestCtx, w: Node) -> void:
	var d := _logic_base()
	# Corrupt the channel fields of the thruster and cockpit with wrong types.
	var t_uid := d.part_at(Vector2i(3, 0))
	var c_uid := d.part_at(Vector2i(0, 0))
	d.parts[t_uid]["channel"] = 123
	d.parts[c_uid]["channel"] = ["weird"]
	# Add an always sensor driving a weird channel.
	var s_uid := d.add_part("logic_sensor", Vector2i(0, 1), 0)
	d.parts[s_uid]["custom"] = {"type": "always", "channel": "GO"}
	var v := H.spawn(w, d, {"pos": Vector2(0, -12000), "team": C.TEAM_PLAYER})
	var t0 := Time.get_ticks_usec()
	var moved := false
	v.control["thrust"] = Vector2(1, 0)
	for i in 60:
		await t.step(1)
		if v.linear_velocity.length() > 1.0:
			moved = true
	var elapsed_ms := float(Time.get_ticks_usec() - t0) / 1000.0
	_check_channels_clean(t, v, "wrong-type channel fields")
	t.eq(str(v.design.parts[t_uid]["channel"]), "", "wrong-type channel field on thruster is sanitized to empty on setup (got '%s')" % str(v.design.parts[t_uid]["channel"]))
	t.eq(str(v.design.parts[c_uid]["channel"]), "", "wrong-type channel field on cockpit is sanitized to empty on setup (got '%s')" % str(v.design.parts[c_uid]["channel"]))
	t.ok(moved, "wrong-type channel fields are ignored (empty channel = always on, thruster fires)")
	t.lt(elapsed_ms, 1000.0, "wrong-type channel field simulation bounded (%.1f ms)" % elapsed_ms)
	v.queue_free()
	await t.step(2)

func run(t: TestCtx) -> void:
	await t.step(1)
	Game.mode = C.GAME_NORMAL
	var orig_assist: Variant = Settings.get_value("flight_assist")
	Settings.set_value("flight_assist", true, false)
	var w := await H.make_world(t, "SystemsWorld")
	await _test_boost_and_fuel(t, w)
	await _test_overheat(t, w)
	await _test_draw_power(t, w)
	await _test_cargo(t, w)
	await H.free_world(t, w)
	w = await H.make_world(t, "LogicWorld")
	await _test_logic_sensors(t, w)
	await _test_logic_timers_gates(t, w)
	await _test_logic_many(t, w)
	await _test_bad_channel_field(t, w)
	await H.free_world(t, w)
	Settings.set_value("flight_assist", orig_assist, false)
