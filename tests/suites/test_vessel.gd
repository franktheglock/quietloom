extends RefCounted
## Vessel tests: flight model, power, heat, shields, damage, splitting, logic, docking, performance.

var _orig_assist: Variant = true

func run(t: TestCtx) -> void:
	await t.step(1) # let the root finish its initial setup before adding test nodes
	_orig_assist = Settings.get_value("flight_assist")
	Settings.set_value("flight_assist", true, false)
	await _test_setup_before_tree(t)
	await _test_flight_and_brake(t)
	await _test_off_centre_assist(t)
	await _test_boost_and_fuel(t)
	await _test_brownout(t)
	await _test_overheat(t)
	await _test_shield_repair_power(t)
	await _test_split_two_lobes(t)
	await _test_cockpit_loss(t)
	await _test_drone_fragment(t)
	await _test_emp(t)
	await _test_burn(t)
	await _test_cargo(t)
	await _test_logic_sensor(t)
	await _test_logic_timer_gate(t)
	await _test_docking(t)
	await _test_collision_damage(t)
	await _test_large(t)
	Settings.set_value("flight_assist", _orig_assist, false)

func _world(t: TestCtx) -> Node2D:
	var w := Node2D.new()
	w.name = "TestWorld"
	t.tree.root.add_child(w)
	return w

func _free_world(t: TestCtx, w: Node) -> void:
	if w != null and is_instance_valid(w):
		w.queue_free()
		await t.step(2)

func _spawn(world: Node, design: ShipDesign, opts: Dictionary = {}) -> Vessel:
	var v := Vessel.new()
	world.add_child(v)
	v.setup(design, opts)
	return v

func _cell_uid(d: ShipDesign, x: int, y: int) -> int:
	return d.part_at(Vector2i(x, y))

func _straight_ship(include_fuel: bool) -> ShipDesign:
	# thruster_m(0,0) hull(1,0) reactor_s(2,0) radiator(3,0) cockpit(4,0) [fuel_tank(2,1)]
	var d := ShipDesign.new()
	d.name = "Straight"
	d.add_part("thruster_m", Vector2i(0, 0), 0)
	d.add_part("hull", Vector2i(1, 0), 0)
	d.add_part("reactor_s", Vector2i(2, 0), 0)
	d.add_part("radiator", Vector2i(3, 0), 0)
	d.add_part("cockpit", Vector2i(4, 0), 0)
	if include_fuel:
		d.add_part("fuel_tank", Vector2i(2, 1), 0)
	return d

# --- setup ----------------------------------------------------------------------------------

func _test_setup_before_tree(t: TestCtx) -> void:
	var w := _world(t)
	var ship := ExampleDesigns.starter_ship()
	var v := Vessel.new()
	# setup() before adding the node to the tree must work, and _ready rebuilds again.
	v.setup(ship, {"pos": Vector2(1234, 567), "rot": 0.25, "team": C.TEAM_PLAYER})
	t.eq(v.design.part_count(), ship.part_count(), "pre-tree setup copies the design")
	t.gt(float(v.stats.get("mass", 0.0)), 0.0, "pre-tree setup computes stats")
	t.gt(float(v.shape_count()), 0.0, "pre-tree setup creates shapes")
	var com: Vector2 = v.stats["com"]
	t.approx(v.global_position.distance_to(Vector2(1234, 567) - com.rotated(0.25)), 0.0, 0.01, "pos is the world position of the centre of mass")
	t.approx(v.shield, float(v.stats["shield_cap"]), 1e-5, "pre-tree setup fills shield")
	t.approx(v.fuel, float(v.stats["fuel_cap"]), 1e-5, "pre-tree setup fills fuel")
	t.approx(v.energy, float(v.stats["battery"]), 1e-5, "pre-tree setup fills energy")
	w.add_child(v)
	t.gt(float(v.shape_count()), 0.0, "shapes exist after entering the tree")
	await t.step(2)
	t.eq(v.get_parent(), w, "vessel added to world")
	t.eq(v.team, C.TEAM_PLAYER, "team set")
	t.eq(v.kind, "ship", "kind set from design")
	# _ready rebuild must not duplicate visual or shape nodes.
	t.eq(v.shape_count(), v._shape_nodes.size(), "shape count tracked")
	var cs_nodes := 0
	for c: Node in v.get_children():
		if c is CollisionShape2D:
			cs_nodes += 1
	t.eq(cs_nodes, v.shape_count(), "every tracked shape is a direct child of the body")
	# It flies after the deferred _ready rebuild.
	v.control["thrust"] = Vector2(1, 0)
	await t.step(40)
	t.gt(v.linear_velocity.x, 10.0, "pre-tree setup vessel flies once added")
	# opts.xform is used verbatim.
	var xf := Transform2D(0.7, Vector2(900, -40))
	var v2 := Vessel.new()
	w.add_child(v2)
	v2.setup(ship, {"xform": xf, "team": C.TEAM_NEUTRAL})
	t.approx(v2.global_transform.origin.distance_to(xf.origin), 0.0, 0.001, "xform origin used verbatim")
	t.approx(absf(angle_difference(v2.global_transform.get_rotation(), 0.7)), 0.0, 0.0001, "xform rotation used verbatim")
	# Losing every core makes the vessel derelict; a fresh setup with a core is active again.
	t.eq(v.is_derelict, false, "ship with cockpit is active")
	v.destroy_part(v.design.part_at(Vector2i(3, 1)), "test")
	await t.step(2)
	t.eq(v.is_derelict, true, "destroying cockpit sets derelict")
	v.setup(ExampleDesigns.starter_ship(), {"pos": Vector2(-500, 0), "team": C.TEAM_PLAYER})
	t.eq(v.is_derelict, false, "re-setup resets derelict flag")
	await _free_world(t, w)

# --- flight ---------------------------------------------------------------------------------

func _test_flight_and_brake(t: TestCtx) -> void:
	var w := _world(t)
	var ship := ExampleDesigns.starter_ship()
	var v := _spawn(w, ship, {"pos": Vector2(1000, 500), "team": C.TEAM_PLAYER})
	t.eq(v.collision_layer, C.L_VESSEL, "collision layer")
	t.eq(v.collision_mask, C.L_VESSEL | C.L_STATIC, "collision mask")
	t.ok(v.contact_monitor, "contact monitor on")
	t.gt(float(v.max_contacts_reported), 0.0, "contacts reported")
	t.approx(v.gravity_scale, 0.0, 1e-6, "no gravity")
	t.approx(v.linear_damp, 0.3, 1e-4, "linear damp")
	t.approx(v.angular_damp, 1.5, 1e-4, "angular damp")
	t.eq(v.linear_damp_mode, RigidBody2D.DAMP_MODE_REPLACE, "linear damp replace mode")
	t.eq(v.angular_damp_mode, RigidBody2D.DAMP_MODE_REPLACE, "angular damp replace mode")
	t.approx(float(v.stats["mass"]), v.mass, 1e-3, "mass from stats")
	t.ok(v.center_of_mass_mode == RigidBody2D.CENTER_OF_MASS_MODE_CUSTOM, "custom centre of mass")
	t.approx(v.center_of_mass.x, (v.stats["com"] as Vector2).x, 1e-4, "center_of_mass matches com")
	t.approx(v.inertia, float(v.stats["inertia"]), 1.0, "inertia matches stats")
	# part queries
	var hull_uid := v.design.part_at(Vector2i(1, 1))
	t.gt(float(hull_uid), 0.0, "starter ship hull uid")
	var wp := v.part_world_pos(hull_uid)
	t.eq(v.part_at_world(wp), hull_uid, "part_at_world finds part centre")
	t.eq(v.part_at_world(Vector2(99999, 99999)), 0, "part_at_world empty far away")
	t.eq(v.living_parts().size(), v.design.part_count(), "living_parts lists all parts")

	v.control["thrust"] = Vector2(1, 0)
	await t.step(60)
	t.gt(v.linear_velocity.x, 30.0, "forward thrust gains forward velocity")
	t.lt(absf(v.linear_velocity.y), 5.0, "straight thrust does not drift sideways")
	# brake: release thrust and brake to a stop
	v.control["thrust"] = Vector2.ZERO
	var v_before_brake := v.linear_velocity.length()
	t.gt(v_before_brake, 20.0, "ship is moving before brake test")
	v.control["brake"] = true
	await t.step(180)
	t.lt(v.linear_velocity.length(), 8.0, "brake cancels velocity")
	v.control["brake"] = false
	# turning: positive turn spins clockwise (positive angular velocity)
	var before_rot := v.rotation
	v.control["turn"] = 1.0
	await t.step(20)
	t.gt(v.angular_velocity, 0.5, "turn input applies positive torque")
	t.gt(v.rotation, before_rot, "positive turn rotates clockwise")
	v.control["turn"] = 0.0
	await _free_world(t, w)

func _test_off_centre_assist(t: TestCtx) -> void:
	Settings.set_value("flight_assist", true, false)
	var d := ShipDesign.new()
	d.name = "Lopsided"
	# Two heavy engines at the top pushing forward, long spine + reactor and radiators below.
	d.add_part("thruster_l", Vector2i(0, -4), 0)
	d.add_part("thruster_l", Vector2i(0, -2), 0)
	for y in 20:
		d.add_part("hull", Vector2i(0, y), 0)
	d.add_part("cockpit", Vector2i(1, 3), 0)
	d.add_part("reactor_l", Vector2i(1, 4), 0)
	for y in range(10, 15):
		d.add_part("radiator", Vector2i(1, y), 0)
	var vd := d.validate()
	t.ok(vd.ok, "off-centre design is valid (%s)" % str(vd.errors))
	var st := d.compute_stats()
	t.gt(float(st["thrust_fwd"]), 50000.0, "off-centre design has strong thrust")
	# Max reaction torque times the lever arm must be able to overcome the reaction wheel for this test.
	var w := _world(t)
	var v := _spawn(w, d, {"pos": Vector2.ZERO, "team": C.TEAM_PLAYER})
	t.approx(v.power_ratio, 1.0, 0.35, "off-centre ship has power (ratio %f)" % v.power_ratio)
	v.control["thrust"] = Vector2(1, 0)
	await t.step(60)
	t.gt(v.linear_velocity.x, 10.0, "off-centre ship accelerates forward")
	t.gt(absf(v.angular_velocity), 0.12, "flight assist cannot cancel off-centre thrust beyond torque limit (w=%f)" % v.angular_velocity)
	t.gt(absf(v.rotation), 0.05, "off-centre ship has rotated noticeably (%f rad)" % v.rotation)
	var ang_assist_on := v.angular_velocity
	# With flight assist off the spin is stronger.
	await _free_world(t, w)
	Settings.set_value("flight_assist", false, false)
	var w2 := _world(t)
	var v2 := _spawn(w2, d, {"pos": Vector2.ZERO, "team": C.TEAM_PLAYER})
	v2.control["thrust"] = Vector2(1, 0)
	await t.step(60)
	t.gt(absf(v2.angular_velocity), absf(ang_assist_on), "flight assist off spins faster")
	Settings.set_value("flight_assist", true, false)
	await _free_world(t, w2)

func _test_boost_and_fuel(t: TestCtx) -> void:
	var w := _world(t)
	var nofuel_normal := _spawn(w, _straight_ship(false), {"pos": Vector2(0, 0)})
	var nofuel_boost := _spawn(w, _straight_ship(false), {"pos": Vector2(0, 500)})
	var fuel_normal := _spawn(w, _straight_ship(true), {"pos": Vector2(0, 1000)})
	var fuel_boost := _spawn(w, _straight_ship(true), {"pos": Vector2(0, 1500)})
	t.approx(nofuel_boost.fuel, 0.0, 1e-6, "ship without fuel tank starts with no fuel")
	t.approx(fuel_boost.fuel, 100.0, 1e-6, "fuel tank fills fuel pool")
	for v: Vessel in [nofuel_normal, nofuel_boost, fuel_normal, fuel_boost]:
		v.control["thrust"] = Vector2(1, 0)
	nofuel_boost.control["boost"] = true
	fuel_boost.control["boost"] = true
	await t.step(30)
	t.approx(nofuel_boost.linear_velocity.x, nofuel_normal.linear_velocity.x, 0.5, "no fuel means no boost")
	t.gt(nofuel_normal.linear_velocity.x, 1.0, "normal thrust works without fuel")
	t.gt(fuel_boost.linear_velocity.x, fuel_normal.linear_velocity.x * 1.5, "boost with fuel accelerates much harder")
	t.approx(fuel_boost.linear_velocity.x / maxf(fuel_normal.linear_velocity.x, 0.001), 1.8, 0.15, "boost multiplier is 1.8")
	t.lt(fuel_boost.fuel, 100.0 - 0.3, "boosting burns fuel")
	t.approx(fuel_boost.fuel, 100.0 - 0.8 * 0.5, 0.05, "boost burns 0.8 fuel/s")
	t.approx(fuel_normal.fuel, 100.0, 1e-6, "no boost, no fuel burn")
	# Boost stops once fuel runs out.
	fuel_boost.fuel = 0.01
	await t.step(3)
	var v_at_empty := fuel_boost.linear_velocity.x
	t.approx(fuel_boost.fuel, 0.0, 1e-6, "fuel drains to zero")
	await t.step(10)
	t.lt(fuel_boost.linear_velocity.x - v_at_empty, fuel_normal.linear_velocity.x * 0.3, "boost stops when empty")
	await _free_world(t, w)

func _power_ship(solar_count: int) -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "Power Test"
	d.add_part("thruster_l", Vector2i(0, 1), 0) # covers (0..1, 1..2)
	d.add_part("hull", Vector2i(2, 1), 0)
	d.add_part("reactor_s", Vector2i(3, 1), 0)
	d.add_part("radiator", Vector2i(4, 1), 0)
	d.add_part("cockpit", Vector2i(5, 1), 0)
	var xs: Array[int] = [3, 4, 5]
	for i in solar_count:
		d.add_part("solar", Vector2i(xs[i % xs.size()], 0), 0)
	return d

func _test_brownout(t: TestCtx) -> void:
	var w := _world(t)
	var low_design := _power_ship(0)
	t.ok(low_design.validate().ok, "brownout design valid")
	t.approx(float(low_design.compute_stats()["power_gen"]), 40.0, 1e-6, "one reactor gives 40 power")
	var full_design := _power_ship(3)
	var low := _spawn(w, low_design, {"pos": Vector2(0, 0)})
	var full := _spawn(w, full_design, {"pos": Vector2(0, 600)})
	low.control["thrust"] = Vector2(1, 0)
	full.control["thrust"] = Vector2(1, 0)
	await t.step(30)
	# gen 40, passive cockpit 5, thruster_l draws 60 -> ratio 40/65
	t.approx(low.power_ratio, 40.0 / 65.0, 0.03, "brownout power ratio is gen/demand")
	t.approx(full.power_ratio, 1.0, 1e-4, "enough generation keeps ratio at 1")
	t.gt(full.linear_velocity.x, low.linear_velocity.x * 1.2, "brownout lowers acceleration")
	t.lt(low.linear_velocity.x, float(low.stats["thrust_fwd"]) / float(low.stats["mass"]) * 0.8 * 0.5, "low power acceleration well below nominal")
	await _free_world(t, w)

func _test_overheat(t: TestCtx) -> void:
	var events: Array = []
	var cb := func(d: Dictionary) -> void: events.append(d)
	Ev.on("overheat", cb)
	var w := _world(t)
	# No radiator: reactor heat raises heat above the 0 heat_cap.
	var hot := ShipDesign.new()
	hot.name = "Hotbox"
	hot.add_part("thruster_m", Vector2i(0, 0), 0)
	hot.add_part("reactor_s", Vector2i(1, 0), 0)
	hot.add_part("cockpit", Vector2i(2, 0), 0)
	var v := _spawn(w, hot, {"pos": Vector2(0, 0)})
	var cockpit_uid := v.design.part_at(Vector2i(2, 0))
	var reactor_uid := v.design.part_at(Vector2i(1, 0))
	var hp0 := v.part_hp(cockpit_uid)
	var hp0r := v.part_hp(reactor_uid)
	await t.step(120)
	t.gt(v.heat, 0.0, "heat builds up")
	t.gt(v.heat, float(v.stats["heat_cap"]), "heat is above heat_cap")
	t.lt(v.part_hp(cockpit_uid), hp0, "overheat damages cockpit")
	t.lt(v.part_hp(reactor_uid), hp0r, "overheat damages reactor")
	t.approx(hp0 - v.part_hp(cockpit_uid), 3.0 * 2.0, 1.2, "overheat is about 3 dps")
	t.gt(float(events.size()), 0.0, "overheat event emitted")
	t.ok(events.size() <= 2, "overheat event throttled to at most once per 2 s (got %d)" % events.size())
	if not events.is_empty():
		t.ok(events[0] is Dictionary, "overheat payload is a Dictionary")
	# Power ratio halves while overheating (against a full-power reference).
	await t.step(30)
	t.ok(v.power_ratio <= 0.51, "power ratio halves while overheating (got %f)" % v.power_ratio)
	v.queue_free()
	await t.step(1)
	events.clear()
	# Cooled variant with a radiator does not overheat.
	var cool := ShipDesign.new()
	cool.name = "Cool"
	cool.add_part("thruster_m", Vector2i(0, 0), 0)
	cool.add_part("reactor_s", Vector2i(1, 0), 0)
	cool.add_part("cockpit", Vector2i(2, 0), 0)
	cool.add_part("radiator", Vector2i(2, 1), 0)
	var vc := _spawn(w, cool, {"pos": Vector2(0, 600)})
	var c_uid := vc.design.part_at(Vector2i(2, 0))
	var c_hp := vc.part_hp(c_uid)
	await t.step(120)
	t.approx(vc.heat, 0.0, 1e-3, "radiator keeps heat at zero when idle")
	t.approx(vc.part_hp(c_uid), c_hp, 1e-3, "cool ship takes no heat damage")
	t.eq(events.size(), 0, "cool ship emits no overheat event")
	Ev.off("overheat", cb)
	await _free_world(t, w)

# --- shields / damage -----------------------------------------------------------------------

func _test_shield_repair_power(t: TestCtx) -> void:
	var w := _world(t)
	var v := _spawn(w, ExampleDesigns.starter_ship(), {"pos": Vector2(0, 0), "team": C.TEAM_PLAYER})
	var hull_uid := v.design.part_at(Vector2i(1, 1))
	var hp0 := v.part_hp(hull_uid)
	var scap := float(v.stats["shield_cap"])
	t.approx(v.shield, scap, 1e-6, "shield starts full")
	t.gt(scap, 0.0, "starter ship has shield capacity")
	var hit := v.part_world_pos(hull_uid)
	var res := v.damage_part(hull_uid, 50.0, "kinetic", hit)
	t.eq(res["shield"], true, "shield absorbs hit first")
	t.eq(res["destroyed"], false, "part survives shielded hit")
	t.approx(float(res["dealt"]), 50.0, 1e-4, "dealt reports shield damage")
	t.approx(v.shield, scap - 50.0, 1e-4, "shield pool reduced")
	t.approx(v.part_hp(hull_uid), hp0, 1e-4, "hull hp untouched while shield holds")
	# Shield regen waits 2 s after a hit.
	await t.step(60) # 1 s
	t.approx(v.shield, scap - 50.0, 0.05, "no shield regen within 2 s of hit")
	await t.step(75) # total 2.25 s -> ~0.25 s regen
	t.gt(v.shield, scap - 50.0 + 0.5, "shield regenerates after 2 s without hits")
	t.lt(v.shield, scap + 0.001, "shield never exceeds capacity")
	# EMP bypasses the shield.
	var sh_before := v.shield
	var res_emp := v.damage_part(hull_uid, 1.5, "emp", hit)
	t.eq(res_emp["shield"], false, "EMP ignores shield")
	t.eq(res_emp["destroyed"], false, "EMP does no damage")
	t.approx(v.shield, sh_before, 1e-5, "EMP leaves shield untouched")
	t.approx(v.part_hp(hull_uid), hp0, 1e-4, "EMP leaves hp untouched")
	t.ok(v.is_part_disabled(hull_uid), "EMP disables the part via damage_part")
	# Armor reduces damage: armor plate has 0.5 armor.
	var armored_uid := -1
	var d2 := ShipDesign.new()
	d2.add_part("cockpit", Vector2i(0, 0))
	d2.add_part("armor", Vector2i(1, 0))
	var w2 := _world(t)
	var va := _spawn(w2, d2, {"pos": Vector2(5000, 5000)})
	armored_uid = va.design.part_at(Vector2i(1, 0))
	var ahp := va.part_hp(armored_uid)
	var r2 := va.damage_part(armored_uid, 40.0, "kinetic", va.part_world_pos(armored_uid))
	t.approx(va.part_hp(armored_uid), ahp - 20.0, 0.01, "armor halves damage")
	t.approx(float(r2["dealt"]), 20.0, 0.01, "dealt reflects post-armor damage")
	# repair_part caps at max hp.
	va.repair_part(armored_uid, 999.0)
	t.approx(va.part_hp(armored_uid), va.part_hp_max(armored_uid), 1e-4, "repair caps at max hp")
	# repair_part cannot revive or affect unknown uids.
	va.repair_part(12345, 10.0)
	t.ok(va.part_hp(12345) == 0.0, "repair on unknown uid is ignored")
	# draw_power drains the energy pool and returns the granted fraction.
	v.energy = 100.0
	t.approx(v.draw_power(40.0), 1.0, 1e-5, "draw_power grants full when energy covers it")
	t.approx(v.energy, 60.0, 1e-4, "draw_power subtracts energy")
	t.approx(v.draw_power(120.0), 0.5, 1e-4, "draw_power returns granted fraction")
	t.approx(v.energy, 0.0, 1e-5, "energy drained to zero")
	t.approx(v.draw_power(10.0), 0.0, 1e-5, "no energy grants nothing")
	# part_damaged / fx events are emitted.
	var dmgs: Array = []
	var dcb := func(dd: Dictionary) -> void: dmgs.append(dd)
	Ev.on("part_damaged", dcb)
	v.damage_part(hull_uid, 5.0, "energy", hit, Vector2(10, 0))
	t.eq(dmgs.size(), 1, "part_damaged event emitted")
	if dmgs.size() == 1:
		var evd: Dictionary = dmgs[0]
		t.eq(evd.get("vessel"), v, "part_damaged carries vessel")
		t.eq(int(evd.get("uid", 0)), hull_uid, "part_damaged carries uid")
		t.eq(str(evd.get("type", "")), "energy", "part_damaged carries type")
		t.approx(float(evd.get("amount", 0.0)), 5.0, 1e-4, "part_damaged carries amount")
		t.ok(evd.get("pos") is Vector2, "part_damaged carries pos")
	Ev.off("part_damaged", dcb)
	# Creative mode invulnerability for the player's vessel.
	Game.mode = C.GAME_CREATIVE
	var hp_cre := v.part_hp(hull_uid)
	var r_cre := v.damage_part(hull_uid, 999.0, "kinetic", hit)
	t.approx(v.part_hp(hull_uid), hp_cre, 1e-5, "creative player vessel takes no damage")
	t.eq(r_cre["destroyed"], false, "creative hit destroys nothing")
	Game.mode = C.GAME_NORMAL
	await _free_world(t, w)
	await _free_world(t, w2)

func _two_lobe_design(with_drone_core: bool = false) -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "TwoLobes"
	# cockpit lobe
	d.add_part("cockpit", Vector2i(0, 0), 0)
	d.add_part("cargo_s", Vector2i(0, 1), 0)
	d.add_part("hull", Vector2i(1, 0), 0)
	d.add_part("shield_s", Vector2i(1, 1), 0)
	# bridge
	d.add_part("hull", Vector2i(2, 0), 0)
	# right lobe
	if with_drone_core:
		d.add_part("drone_core", Vector2i(3, 0), 0)
		d.add_part("reactor_s", Vector2i(4, 0), 0)
		d.add_part("thruster_s", Vector2i(5, 0), 0)
	else:
		d.add_part("hull", Vector2i(3, 0), 0)
		d.add_part("hull", Vector2i(4, 0), 0)
		d.add_part("hull", Vector2i(5, 0), 0)
	return d

func _test_split_two_lobes(t: TestCtx) -> void:
	var w := _world(t)
	var d := _two_lobe_design(false)
	var valid := d.validate()
	t.ok(valid.ok, "two-lobe design valid (%s)" % str(valid.errors))
	var cockpit_uid := d.part_at(Vector2i(0, 0))
	var b1 := d.part_at(Vector2i(3, 0))
	var b2 := d.part_at(Vector2i(4, 0))
	var b3 := d.part_at(Vector2i(5, 0))
	var bridge := d.part_at(Vector2i(2, 0))
	var hp_opts := {b1: 17.0, b2: 33.0, b3: 41.0, bridge: 5.0}
	var v := _spawn(w, d, {"pos": Vector2(300, 200), "rot": 0.4, "team": C.TEAM_PIRATE, "hp": hp_opts})
	var pilot := Node.new()
	w.add_child(pilot)
	v.pilot = pilot
	t.eq(v.add_cargo("ferrite_plate", 7), 7, "cargo loaded before split")
	v.shield = 120.0
	v.control["thrust"] = Vector2(1, 0)
	var world_b1 := v.part_world_pos(b1)
	var world_b2 := v.part_world_pos(b2)
	var world_b3 := v.part_world_pos(b3)
	var world_bridge := v.part_world_pos(bridge)
	var xf_before := v.global_transform
	var vel_before := v.linear_velocity

	var splits: Array = []
	var parts_lost: Array = []
	var spawned: Array = []
	var drops: Array = []
	var booms: Array = []
	var destroyed_ev: Array = []
	var scb := func(sv: Vessel, frag: Vessel) -> void: splits.append([sv, frag])
	var pcb := func(sv: Vessel, uid: int, pos: Vector2) -> void: parts_lost.append([sv, uid, pos])
	var dcb := func(dd: Dictionary) -> void: destroyed_ev.append(dd)
	var scb2 := func(dd: Dictionary) -> void: spawned.append(dd)
	var dcb2 := func(dd: Dictionary) -> void: drops.append(dd)
	var bcb := func(dd: Dictionary) -> void: booms.append(dd)
	v.vessel_split.connect(scb)
	v.part_destroyed.connect(pcb)
	v.vessel_destroyed.connect(dcb)
	Ev.on("vessel_spawned", scb2)
	Ev.on("part_destroyed", dcb)
	Ev.on("salvage_drop", dcb2)
	Ev.on("fx_explosion", bcb)

	v.destroy_part(bridge, "test")
	t.eq(v.design.part_count(), 4, "survivor keeps its lobe")
	t.eq(v.part_at_world(world_bridge), 0, "bridge removed from survivor")
	t.ok(not v.design.parts.has(bridge), "bridge gone from design")
	t.eq(v.design.part_at(Vector2i(0, 0)), cockpit_uid, "survivor keeps cockpit")
	t.eq(v.pilot, pilot, "survivor keeps pilot node")
	t.eq(v.cargo.get("ferrite_plate", 0), 7, "survivor keeps cargo")
	t.approx(v.shield, 120.0, 1e-5, "survivor keeps shield pool")
	t.eq(v.control.get("thrust"), Vector2(1, 0), "survivor keeps control")
	t.eq(v.is_derelict, false, "survivor with cockpit is not derelict")
	t.ok(not v.hp.has(b1), "fragment hp removed from survivor")

	var frags: Array[Vessel] = []
	for c: Node in w.get_children():
		if c is Vessel and c != v:
			frags.append(c)
	t.eq(frags.size(), 1, "one fragment vessel created in the same parent")
	if frags.size() == 1:
		var f := frags[0]
		t.eq(f.team, C.TEAM_PIRATE, "fragment keeps team")
		t.eq(f.is_derelict, true, "fragment without drone core is derelict")
		t.eq(f.design.part_count(), 3, "fragment has the right parts")
		t.eq(f.design.part_at(Vector2i(3, 0)), b1, "fragment keeps cell and uid b1")
		t.eq(f.design.part_at(Vector2i(4, 0)), b2, "fragment keeps cell and uid b2")
		t.eq(f.design.part_at(Vector2i(5, 0)), b3, "fragment keeps cell and uid b3")
		t.eq(f.global_transform, xf_before, "fragment has the exact same global transform")
		t.approx(f.part_world_pos(b1).distance_to(world_b1), 0.0, 0.001, "fragment b1 stays at the same world pos")
		t.approx(f.part_world_pos(b2).distance_to(world_b2), 0.0, 0.001, "fragment b2 stays at the same world pos")
		t.approx(f.part_world_pos(b3).distance_to(world_b3), 0.0, 0.001, "fragment b3 stays at the same world pos")
		t.approx(f.part_hp(b1), 17.0, 1e-4, "fragment keeps hp b1")
		t.approx(f.part_hp(b2), 33.0, 1e-4, "fragment keeps hp b2")
		t.approx(f.part_hp(b3), 41.0, 1e-4, "fragment keeps hp b3")
		t.eq(f.pilot, null, "fragment has no pilot")
		t.eq(f.cargo.is_empty(), true, "fragment has no cargo")
		t.gt(f.linear_velocity.x, vel_before.x, "fragment gets a separating impulse")
		t.approx(f.linear_velocity.length(), 25.0, 1.0, "fragment separating impulse is small")
		t.eq(splits.size(), 1, "vessel_split signal emitted once")
		if splits.size() == 1:
			t.eq(splits[0][0], v, "vessel_split carries survivor")
			t.eq(splits[0][1], f, "vessel_split carries fragment")
	t.eq(parts_lost.size(), 1, "part_destroyed signal emitted")
	if parts_lost.size() == 1:
		t.eq(int(parts_lost[0][1]), bridge, "part_destroyed carries bridge uid")
		t.approx((parts_lost[0][2] as Vector2).distance_to(world_bridge), 0.001, 0.001, "part_destroyed carries bridge pos")
	t.eq(destroyed_ev.size(), 1, "Ev part_destroyed emitted")
	if destroyed_ev.size() == 1:
		t.eq(destroyed_ev[0].get("vessel"), v, "Ev part_destroyed carries vessel")
		t.eq(int(destroyed_ev[0].get("uid", -1)), bridge, "Ev part_destroyed carries uid")
	t.eq(booms.size(), 1, "Ev fx_explosion emitted")
	if booms.size() == 1:
		t.ok(booms[0].has("pos") and booms[0].has("size"), "fx_explosion has pos and size")
	t.eq(drops.size(), 1, "Ev salvage_drop emitted")
	if drops.size() == 1:
		t.eq(str(drops[0].get("part_def", "")), "hull", "salvage_drop carries part def")
		t.eq(int(drops[0].get("team", -1)), C.TEAM_PIRATE, "salvage_drop carries team")
	t.eq(spawned.size(), 1, "derelict fragment emits vessel_spawned once (managers attach to every vessel)")

	# Batching: the survivor rebuilds at the start of the next physics tick, then works.
	var rebuilds: Array = []
	var rcb := func() -> void: rebuilds.append(1)
	v.structure_changed.connect(rcb)
	await t.step(2)
	t.gt(float(rebuilds.size()), 0.0, "structure_changed emitted on tick rebuild")
	t.eq(v.design.part_count(), 4, "survivor design remains the cockpit lobe")
	# Fragment simulates as a derelict: control is ignored.
	var f2: Vessel = null
	for c2: Node in w.get_children():
		if c2 is Vessel and c2 != v:
			f2 = c2
	if f2 != null:
		var fv0 := f2.linear_velocity.length()
		f2.control["thrust"] = Vector2(1, 0)
		await t.step(20)
		t.lt(f2.linear_velocity.length(), fv0 + 0.01, "derelict fragment ignores control")
	Ev.off("vessel_spawned", scb2)
	Ev.off("part_destroyed", dcb)
	Ev.off("salvage_drop", dcb2)
	Ev.off("fx_explosion", bcb)
	await _free_world(t, w)

func _test_cockpit_loss(t: TestCtx) -> void:
	var w := _world(t)
	var d := _straight_ship(false)
	var v := _spawn(w, d, {"pos": Vector2(0, 0), "team": C.TEAM_PLAYER})
	var cockpit_uid := v.design.part_at(Vector2i(4, 0))
	var lost: Array = []
	var vd: Array = []
	var cb := func(sv: Vessel, uid: int, pos: Vector2) -> void: lost.append(uid)
	var cb2 := func(sv: Vessel) -> void: vd.append(sv)
	v.part_destroyed.connect(cb)
	v.vessel_destroyed.connect(cb2)
	v.destroy_part(cockpit_uid, "test")
	t.eq(lost.size(), 1, "cockpit destroyed signal")
	t.eq(v.is_derelict, true, "destroying the cockpit makes the vessel derelict")
	t.eq(v.design.part_count(), 4, "remaining hull stays in one group")
	t.eq(vd.size(), 0, "vessel not destroyed while parts remain")
	v.control["thrust"] = Vector2(1, 0)
	await t.step(30)
	t.lt(v.linear_velocity.length(), 0.5, "derelict vessel ignores control input")
	# Destroy everything: vessel_destroyed fires, Ev fires, node is freed.
	var evd: Array = []
	var dcb := func(dd: Dictionary) -> void: evd.append(dd)
	Ev.on("vessel_destroyed", dcb)
	for u: int in v.design.parts.keys():
		v.destroy_part(int(u), "test")
	t.eq(vd.size(), 1, "vessel_destroyed signal emitted when empty")
	t.ok(evd.size() >= 1, "Ev vessel_destroyed emitted")
	if evd.size() >= 1:
		t.eq(evd[0].get("vessel"), v, "Ev vessel_destroyed carries vessel")
	Ev.off("vessel_destroyed", dcb)
	await t.step(2)
	t.ok(not is_instance_valid(v), "destroyed vessel is freed")
	await _free_world(t, w)

func _test_drone_fragment(t: TestCtx) -> void:
	var w := _world(t)
	var d := _two_lobe_design(true)
	# Make the drone lobe small and the pilot lobe small too; pilot node decides the keeper.
	var bridge := d.part_at(Vector2i(2, 0))
	var cockpit := d.part_at(Vector2i(0, 0))
	var drone_core := d.part_at(Vector2i(3, 0))
	var v := _spawn(w, d, {"pos": Vector2(100, 100), "rot": 0.0, "team": C.TEAM_PLAYER})
	var pilot := Node.new()
	w.add_child(pilot)
	v.pilot = pilot
	var spawned: Array = []
	var cb := func(dd: Dictionary) -> void: spawned.append(dd)
	Ev.on("vessel_spawned", cb)
	v.destroy_part(bridge, "test")
	t.eq(v.design.part_count(), 4, "pilot's core lobe keeps the vessel")
	t.eq(v.design.part_at(Vector2i(0, 0)), cockpit, "survivor has the cockpit")
	t.eq(v.is_derelict, false, "survivor with cockpit is active")
	var frags: Array[Vessel] = []
	for c: Node in w.get_children():
		if c is Vessel and c != v:
			frags.append(c)
	t.eq(frags.size(), 1, "one drone fragment")
	if frags.size() == 1:
		var f := frags[0]
		t.eq(f.design.part_at(Vector2i(3, 0)), drone_core, "fragment has the drone core")
		t.eq(f.is_derelict, false, "fragment with a drone core is not derelict")
		t.eq(f.design.part_count(), 3, "fragment has its own part group")
		t.eq(spawned.size(), 1, "active drone fragment emits vessel_spawned")
		if spawned.size() == 1:
			t.eq(spawned[0].get("vessel"), f, "vessel_spawned carries the fragment")
		# The drone fragment can be controlled.
		var vx0 := f.linear_velocity.x
		f.control["thrust"] = Vector2(1, 0)
		await t.step(10)
		t.gt(f.linear_velocity.x, vx0 + 5.0, "drone fragment responds to control")
	Ev.off("vessel_spawned", cb)
	await _free_world(t, w)

func _test_emp(t: TestCtx) -> void:
	var w := _world(t)
	var d := _straight_ship(false)
	var v := _spawn(w, d, {"pos": Vector2(0, 0), "team": C.TEAM_PLAYER})
	var thr_uid := v.design.part_at(Vector2i(0, 0))
	var hp0 := v.part_hp(thr_uid)
	var res := v.damage_part(thr_uid, 0.5, "emp", v.part_world_pos(thr_uid))
	t.eq(res["dealt"], 0.0, "EMP deals no damage")
	t.eq(res["destroyed"], false, "EMP does not destroy")
	t.approx(v.part_hp(thr_uid), hp0, 1e-5, "EMP leaves hp unchanged")
	t.ok(v.is_part_disabled(thr_uid), "EMP disables thruster")
	v.control["thrust"] = Vector2(1, 0)
	await t.step(12) # 0.2 s < 0.5 s
	t.lt(v.linear_velocity.length(), 0.5, "disabled thruster produces no thrust")
	await t.step(30) # total 0.7 s > 0.5 s
	t.ok(not v.is_part_disabled(thr_uid), "thruster re-enables after EMP duration")
	var v_after := v.linear_velocity.x
	await t.step(20)
	t.gt(v.linear_velocity.x, v_after + 1.0, "thruster works again after EMP expires")
	# set_disabled does not stack forever / handles unknown uids.
	v.set_disabled(99999, 5.0)
	t.ok(not v.is_part_disabled(99999), "unknown uid ignored by set_disabled")
	await _free_world(t, w)

func _test_burn(t: TestCtx) -> void:
	var w := _world(t)
	var d := ShipDesign.new()
	d.name = "Burner"
	var cockpit := d.add_part("cockpit", Vector2i(0, 0), 0)
	var hull := d.add_part("hull", Vector2i(1, 0), 0)
	var strut := d.add_part("strut", Vector2i(0, 1), 0) # 20 hp
	var v := _spawn(w, d, {"pos": Vector2(0, 0), "team": C.TEAM_PLAYER})
	var destroyed_uids: Array = []
	var cb := func(sv: Vessel, uid: int, pos: Vector2) -> void: destroyed_uids.append(uid)
	v.part_destroyed.connect(cb)
	var hp0 := v.part_hp(strut)
	t.approx(hp0, 20.0, 1e-5, "strut starts at 20 hp")
	v.apply_burn(strut, 10.0, 3.0)
	await t.step(30)
	t.lt(v.part_hp(strut), hp0, "burn damages over time")
	t.gt(v.part_hp(strut), 0.0, "strut still alive after 0.5 s")
	await t.step(105) # total 2.25 s -> 22.5 damage
	t.ok(not v.design.parts.has(strut), "burned part is destroyed")
	t.ok(destroyed_uids.has(strut), "burn destroyed signal emitted")
	t.ok(v.design.parts.has(cockpit) and v.design.parts.has(hull), "other parts survive the burn")
	await _free_world(t, w)
	# Volatile reactor explosion damages adjacent parts.
	var w2 := _world(t)
	var dv := ShipDesign.new()
	dv.name = "Volatile"
	dv.add_part("reactor_s", Vector2i(0, 0), 0)
	dv.add_part("hull", Vector2i(1, 0), 0)
	dv.add_part("cockpit", Vector2i(2, 0), 0)
	var vv := _spawn(w2, dv, {"pos": Vector2(0, 0), "team": C.TEAM_PLAYER})
	var reactor_uid := vv.design.part_at(Vector2i(0, 0))
	var neighbour_uid := vv.design.part_at(Vector2i(1, 0))
	var far_uid := vv.design.part_at(Vector2i(2, 0))
	var far_hp := vv.part_hp(far_uid)
	vv.destroy_part(reactor_uid, "test")
	t.ok(not vv.design.parts.has(neighbour_uid), "volatile explosion destroys an adjacent weak part")
	t.approx(vv.part_hp(far_uid), far_hp, 1e-4, "non-adjacent part is not hit by the volatile blast")
	await _free_world(t, w2)

func _test_cargo(t: TestCtx) -> void:
	var w := _world(t)
	var v := _spawn(w, ExampleDesigns.starter_ship(), {"pos": Vector2.ZERO})
	var cap := int(v.stats["cargo_cap"])
	t.gt(float(cap), 0.0, "starter ship has cargo capacity")
	t.eq(v.add_cargo("ferrite_plate", cap - 4), cap - 4, "cargo fits")
	t.eq(v.cargo_used(), cap - 4, "cargo used tracks")
	t.eq(v.add_cargo("ferrite_plate", 10), 4, "cargo limited by capacity")
	t.eq(v.cargo_used(), cap, "cargo full")
	t.eq(v.add_cargo("glass", 5), 0, "full hold accepts nothing")
	t.eq(v.take_cargo("ferrite_plate", cap + 50), cap, "take returns available amount")
	t.eq(v.cargo_used(), 0, "cargo empty after take")
	t.eq(v.take_cargo("ferrite_plate", 1), 0, "taking missing resource returns 0")
	t.eq(v.add_cargo("glass", 10), 10, "add another resource")
	t.eq(v.take_cargo("glass", 4), 4, "partial take")
	t.eq(int(v.cargo.get("glass", 0)), 6, "remaining quantity")
	t.eq(v.add_cargo("glass", -3), 0, "negative add ignored")
	t.eq(v.take_cargo("glass", -3), 0, "negative take ignored")
	# Losing cargo capacity trims the hold.
	var cargo_uid := v.design.part_at(Vector2i(4, 2))
	t.eq(v.add_cargo("glass", 30), 18, "fill remaining capacity")
	t.eq(v.cargo_used(), 24, "hold full again")
	v.destroy_part(cargo_uid, "test")
	await t.step(2)
	t.eq(int(v.stats["cargo_cap"]), 0, "cargo capacity dropped to zero")
	t.eq(v.cargo_used(), 0, "cargo trimmed to new capacity")
	await _free_world(t, w)

# --- logic ----------------------------------------------------------------------------------

func _logic_ship() -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "LogicShip"
	d.add_part("thruster_m", Vector2i(0, 0), 0)
	d.add_part("hull", Vector2i(1, 0), 0)
	d.add_part("reactor_s", Vector2i(2, 0), 0)
	d.add_part("radiator", Vector2i(3, 0), 0)
	d.add_part("cockpit", Vector2i(4, 0), 0)
	d.add_part("logic_sensor", Vector2i(1, 1), 0)
	var sensor_uid := d.part_at(Vector2i(1, 1))
	d.parts[sensor_uid]["custom"] = {"type": "enemy_in_range", "op": "<", "value": 500, "channel": "go"}
	var thr_uid := d.part_at(Vector2i(0, 0))
	d.parts[thr_uid]["channel"] = "go"
	return d

func _test_logic_sensor(t: TestCtx) -> void:
	var w := _world(t)
	var d := _logic_ship()
	t.ok(d.validate().ok, "logic ship design valid (%s)" % str(d.validate().errors))
	var v := _spawn(w, d, {"pos": Vector2(0, 0), "team": C.TEAM_PLAYER})
	var enemy_d := _straight_ship(false)
	var enemy := _spawn(w, enemy_d, {"pos": Vector2(3000, 0), "team": C.TEAM_PIRATE})
	v.control["thrust"] = Vector2(1, 0)
	await t.step(25)
	t.eq(v.channels.get("go", true), false, "gated channel starts off with no enemy in range")
	t.lt(v.linear_velocity.length(), 0.5, "thruster is disabled while its channel is false")
	# Move the enemy within 500 px -> channel goes true on the next logic tick.
	enemy.global_position = Vector2(300, 0)
	await t.step(15)
	t.eq(v.channels.get("go", false), true, "sensor turns channel on when enemy is in range")
	var vx0 := v.linear_velocity.x
	await t.step(20)
	t.gt(v.linear_velocity.x, vx0 + 2.0, "channel lets the thruster fire")
	# Move the enemy far away -> channel goes false and the thruster stops.
	enemy.global_position = Vector2(5000, 0)
	await t.step(25)
	t.eq(v.channels.get("go", true), false, "sensor channel goes false when enemy leaves range")
	var vx_before := v.linear_velocity.x
	await t.step(25)
	t.lt(v.linear_velocity.x, vx_before, "gated-off thruster stops accelerating")
	# Destroying the sensor keeps the channel false without crashing.
	var sup := v.design.part_at(Vector2i(1, 1))
	v.destroy_part(sup, "test")
	await t.step(15)
	t.eq(bool(v.channels.get("go", false)), false, "channel without sensor evaluates false")
	await _free_world(t, w)

func _test_logic_timer_gate(t: TestCtx) -> void:
	var w := _world(t)
	var d := ShipDesign.new()
	d.name = "LogicTimer"
	d.add_part("cockpit", Vector2i(0, 0), 0)
	d.add_part("hull", Vector2i(1, 0), 0)
	d.add_part("reactor_s", Vector2i(2, 0), 0)
	d.add_part("radiator", Vector2i(3, 0), 0)
	d.add_part("logic_timer", Vector2i(0, 1), 0)
	d.add_part("logic_gate", Vector2i(1, 1), 0)
	d.add_part("logic_sensor", Vector2i(2, 1), 0)
	d.add_part("logic_sensor", Vector2i(3, 1), 0)
	var timer_uid := d.part_at(Vector2i(0, 1))
	d.parts[timer_uid]["custom"] = {"channel": "blink", "interval": 0.4, "duty": 0.5}
	var gate_uid := d.part_at(Vector2i(1, 1))
	d.parts[gate_uid]["custom"] = {"gate": "and", "in_a": "blink", "in_b": "always_on", "channel": "pulse"}
	var s1 := d.part_at(Vector2i(2, 1))
	d.parts[s1]["custom"] = {"type": "always", "channel": "always_on"}
	var s2 := d.part_at(Vector2i(3, 1))
	d.parts[s2]["custom"] = {"type": "bogus_type", "op": "??", "value": "nan", "channel": 5} # nonsense: skipped
	var v := _spawn(w, d, {"pos": Vector2.ZERO, "team": C.TEAM_PLAYER})
	var seen_true := false
	var seen_false := false
	for i in 80:
		await t.step(1)
		if bool(v.channels.get("pulse", false)):
			seen_true = true
		elif bool(v.channels.get("always_on", false)):
			seen_false = true
	t.eq(v.channels.get("always_on", false), true, "always sensor sets its channel")
	t.ok(not v.channels.has("5") and not v.channels.has(""), "nonsense sensor skipped without setting a channel")
	t.ok(seen_true, "gate output goes true during the timer duty cycle")
	t.ok(seen_false, "gate output goes false during the timer off phase")
	# Fix nonsense config into NOT/XOR gates and check they evaluate without crashing.
	var gate2 := Vessel.new()
	w.add_child(gate2)
	var d2 := ShipDesign.new()
	d2.add_part("cockpit", Vector2i(0, 0))
	d2.add_part("reactor_s", Vector2i(1, 0))
	var g1 := d2.add_part("logic_gate", Vector2i(0, 1))
	var g2 := d2.add_part("logic_gate", Vector2i(1, 1))
	d2.parts[g1]["custom"] = {"gate": "not", "in_a": "missing_channel", "channel": "inv"} # NOT false = true
	d2.parts[g2]["custom"] = {"gate": "xor", "in_a": "inv", "in_b": "missing_channel", "channel": "x"}
	gate2.setup(d2, {"pos": Vector2(0, 500)})
	await t.step(12)
	t.eq(gate2.channels.get("inv", false), true, "NOT gate inverts a missing channel to true")
	t.eq(gate2.channels.get("x", false), true, "XOR gate combines channels")
	# Broken configs never crash.
	var gd: ShipDesign = gate2.design
	gd.parts[g1]["custom"] = {"gate": "nand", "channel": "bad"}
	gd.parts[g2]["custom"] = {"gate": "and", "in_a": 5, "in_b": null, "channel": "ok"}
	gate2.rebuild()
	await t.step(12)
	t.ok(not gate2.channels.has("bad"), "unknown gate type skipped")
	t.eq(gate2.channels.get("ok", true), false, "gate with nonsense inputs evaluates false")
	await _free_world(t, w)

# --- docking --------------------------------------------------------------------------------

func _dock_leader_design() -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "Docker"
	d.add_part("thruster_m", Vector2i(0, 0), 0)
	d.add_part("hull", Vector2i(1, 0), 0)
	d.add_part("cockpit", Vector2i(2, 0), 0)
	d.add_part("docking_clamp", Vector2i(3, 0), 0) # faces +X, front cell (4,0)
	d.add_part("reactor_s", Vector2i(1, 1), 0)
	d.add_part("radiator", Vector2i(2, 1), 0)
	d.add_part("fuel_tank", Vector2i(3, 1), 0)
	return d

func _dock_target_design() -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "Dockee"
	# Cells occupy (4,0),(5,0) in the leader's grid; cockpit further out.
	d.add_part("hull", Vector2i(4, 0), 0)
	d.add_part("hull", Vector2i(5, 0), 0)
	d.add_part("cockpit", Vector2i(6, 0), 0)
	return d

func _test_docking(t: TestCtx) -> void:
	var w := _world(t)
	var ad := _dock_leader_design()
	t.ok(ad.validate().ok, "docker design valid (%s)" % str(ad.validate().errors))
	var a := _spawn(w, ad, {"pos": Vector2(400, 300), "rot": 0.2, "team": C.TEAM_PLAYER})
	var b := _spawn(w, _dock_target_design(), {"xform": a.global_transform, "team": C.TEAM_MERIDIAN})
	var clamp_uid := a.design.part_at(Vector2i(3, 0))
	# Not aligned target fails.
	b.global_position += Vector2(10, 0)
	var bad1 := a.can_dock(b)
	t.eq(bad1["ok"], false, "misaligned target cannot dock")
	t.ok(str(bad1["reason"]) != "", "misaligned reason given")
	b.global_transform = a.global_transform
	# Vessel without clamps cannot dock.
	var c := _spawn(w, _straight_ship(false), {"xform": a.global_transform, "team": C.TEAM_NEUTRAL})
	var bad2 := c.can_dock(b)
	t.eq(bad2["ok"], false, "no clamp means no docking")
	t.ok(str(bad2["reason"]).to_lower().contains("clamp"), "no clamp reason mentions clamp")
	c.queue_free()
	await t.step(1)
	# Target with a part in front but not on the exterior edge fails.
	var b2 := _spawn(w, _dock_target_design(), {"xform": a.global_transform, "team": C.TEAM_NEUTRAL})
	b2.global_transform = a.global_transform.translated(Vector2(0, 0))
	# Put a hull at (3,0) on b2: easier to build a design for this.
	b2.queue_free()
	await t.step(1)
	var d_edge := ShipDesign.new()
	d_edge.add_part("hull", Vector2i(3, 0), 0) # overlaps clamp cell
	d_edge.add_part("hull", Vector2i(4, 0), 0)
	d_edge.add_part("cockpit", Vector2i(5, 0), 0)
	var b_edge := _spawn(w, d_edge, {"xform": a.global_transform, "team": C.TEAM_NEUTRAL})
	var bad3 := a.can_dock(b_edge)
	t.eq(bad3["ok"], false, "clamp overlapping target or non-exterior edge rejected")
	t.ok(str(bad3["reason"]) != "", "edge failure reason given")
	b_edge.queue_free()
	await t.step(1)
	# The overlapping b_edge above nudged `a` by a few pixels while it existed; restore the exact
	# alignment of the dockee with the leader before the valid-docking checks.
	b.global_transform = a.global_transform
	b.linear_velocity = Vector2.ZERO
	b.angular_velocity = 0.0

	# Valid docking.
	var res := a.can_dock(b)
	t.eq(res["ok"], true, "clamp facing exterior target edge can dock (%s)" % str(res["reason"]))
	t.eq(res["cell"], Vector2i(4, 0), "can_dock gives target cell")
	t.eq(res["side"], 2, "can_dock gives target side facing the clamp")
	t.eq(int(res.get("clamp_uid", 0)), clamp_uid, "can_dock names the clamp uid")
	t.eq(b.freeze, false, "target starts unfrozen")
	t.eq(b.docked_to, null, "target not docked initially")
	a.dock_to(b, int(res["clamp_uid"]), res["cell"], res["side"])
	t.eq(b.docked_to, a, "docked_to points at leader")
	t.eq(b.freeze, true, "docked target is frozen")
	t.eq(b.freeze_mode, RigidBody2D.FREEZE_MODE_KINEMATIC, "docked target freezes in kinematic mode")
	var rel: Transform2D = a.global_transform.affine_inverse() * b.global_transform
	# Leader flies and turns while towing.
	a.control["thrust"] = Vector2(1, 0)
	a.control["turn"] = 0.3
	var rigid_ok := true
	for i in 30:
		await t.step(1)
		var want: Transform2D = a.global_transform * rel
		if b.global_transform.origin.distance_to(want.origin) > 0.05 or absf(angle_difference(b.global_transform.get_rotation(), want.get_rotation())) > 0.0005:
			rigid_ok = false
			break
	t.ok(rigid_ok, "docked target follows the flying leader rigidly")
	t.eq(b.freeze, true, "target stays frozen while docked")
	# Teleport/rotate leader directly; target still follows within a tick.
	a.control["thrust"] = Vector2.ZERO
	a.control["turn"] = 0.0
	a.global_position += Vector2(140, -60)
	a.rotation += 0.4
	await t.step(2)
	var want2: Transform2D = a.global_transform * rel
	t.lt(b.global_transform.origin.distance_to(want2.origin), 0.2, "docked target follows leader teleport")
	t.lt(absf(angle_difference(b.global_transform.get_rotation(), want2.get_rotation())), 0.002, "docked target follows leader rotation")
	# can_dock refuses an already-docked target.
	var res_docked := a.can_dock(b)
	t.eq(res_docked["ok"], false, "cannot dock an already docked target")

	# Undock restores the target's previous freeze state and releases it.
	a.undock()
	t.eq(b.docked_to, null, "undock clears docked_to")
	t.eq(b.freeze, false, "undock restores unfrozen state")
	t.eq(b.freeze_mode, RigidBody2D.FREEZE_MODE_STATIC, "undock restores freeze mode")
	var b_xf_after: Transform2D = b.global_transform
	var a_pos_before := a.global_position
	# Move the leader away from the target (local -X is away from the cells in front of the clamp).
	a.linear_velocity = -(a.global_transform.basis_xform(Vector2.RIGHT)).normalized() * 80.0
	await t.step(30)
	t.gt(a.global_position.distance_to(a_pos_before), 5.0, "leader drifts after undock")
	# The two hulls were flush while docked; a ~1 px settling nudge when contact is restored is fine.
	t.lt(b.global_transform.origin.distance_to(b_xf_after.origin), 2.0, "released target stays put")
	# Docking a previously frozen (static) target restores freeze=true on undock.
	a.linear_velocity = Vector2.ZERO
	b.global_transform = a.global_transform * rel
	var res2 := a.can_dock(b)
	t.eq(res2["ok"], true, "can dock again after realigning (%s)" % str(res2["reason"]))
	b.freeze_mode = RigidBody2D.FREEZE_MODE_STATIC
	b.freeze = true
	a.dock_to(b, int(res2.get("clamp_uid", 0)), res2["cell"], res2["side"])
	t.eq(b.freeze_mode, RigidBody2D.FREEZE_MODE_KINEMATIC, "previously frozen target becomes kinematic follower")
	t.eq(b.freeze, true, "previously frozen target stays frozen")
	a.undock()
	t.eq(b.freeze, true, "previous freeze=true restored")
	t.eq(b.freeze_mode, RigidBody2D.FREEZE_MODE_STATIC, "previous static freeze mode restored")
	await _free_world(t, w)

# --- collision damage -----------------------------------------------------------------------

func _test_collision_damage(t: TestCtx) -> void:
	var w := _world(t)
	# Static obstacle.
	var obstacle := StaticBody2D.new()
	obstacle.collision_layer = C.L_STATIC
	obstacle.collision_mask = C.L_VESSEL
	var oshape := CollisionShape2D.new()
	var orect := RectangleShape2D.new()
	orect.size = Vector2(64, 200)
	oshape.shape = orect
	obstacle.add_child(oshape)
	obstacle.global_position = Vector2(220, 0)
	w.add_child(obstacle)
	# 3x3 solid block with cockpit in the middle.
	var d := ShipDesign.new()
	d.name = "Blocker"
	for y in 3:
		for x in 3:
			if x == 1 and y == 1:
				d.add_part("cockpit", Vector2i(x, y), 0)
			else:
				d.add_part("hull", Vector2i(x, y), 0)
	var v := _spawn(w, d, {"pos": Vector2(0, 0), "team": C.TEAM_PLAYER})
	t.eq(v.shape_count(), 1, "solid 3x3 block merges to a single collision shape")
	var hp_before: Dictionary = {}
	for uid_v: Variant in v.design.parts:
		hp_before[int(uid_v)] = v.part_hp(int(uid_v))
	v.linear_velocity = Vector2(500, 0)
	await t.step(30)
	var total_loss := 0.0
	for uid_v: Variant in v.design.parts:
		var uid: int = int(uid_v)
		total_loss += float(hp_before[uid]) - v.part_hp(uid)
	t.gt(total_loss, 10.0, "high-speed collision damages the contacting part")
	# At 500 px/s: (500-120)*0.06 = 22.8 per contact (at most a couple of contacts).
	t.lt(total_loss, 60.0, "collision damage is in the expected range (got %f)" % total_loss)
	# Slow collision (< 120 px/s) does no damage.
	var d2 := ShipDesign.new()
	d2.name = "Gentle"
	for y in 3:
		for x in 3:
			d2.add_part("cockpit" if (x == 1 and y == 1) else "hull", Vector2i(x, y), 0)
	var v2 := _spawn(w, d2, {"pos": Vector2(100, 5000), "team": C.TEAM_PLAYER})
	v2.linear_velocity = Vector2(60, 0)
	# Second static obstacle near the slow ship.
	var obstacle2 := StaticBody2D.new()
	obstacle2.collision_layer = C.L_STATIC
	obstacle2.collision_mask = C.L_VESSEL
	var oshape2 := CollisionShape2D.new()
	var orect2 := RectangleShape2D.new()
	orect2.size = Vector2(64, 200)
	oshape2.shape = orect2
	obstacle2.add_child(oshape2)
	w.add_child(obstacle2)
	obstacle2.global_position = Vector2(320, 5000)
	await t.step(120)
	var loss2 := 0.0
	for uid_v: Variant in v2.design.parts:
		loss2 += float(v2.part_hp_max(int(uid_v))) - v2.part_hp(int(uid_v))
	t.approx(loss2, 0.0, 1e-4, "slow contact causes no collision damage")
	# Contact damage that destroys a bridge inside the physics step splits safely.
	await _free_world(t, w)
	var w2 := _world(t)
	var db := ShipDesign.new()
	db.name = "CollisionSplit"
	db.add_part("cockpit", Vector2i(0, 0), 0)
	db.add_part("hull", Vector2i(1, 0), 0)
	db.add_part("hull", Vector2i(2, 0), 0)
	db.add_part("hull", Vector2i(2, 1), 0) # bridge (front centre)
	db.add_part("hull", Vector2i(0, 2), 0)
	db.add_part("hull", Vector2i(1, 2), 0)
	db.add_part("hull", Vector2i(2, 2), 0)
	var bridge_uid := db.part_at(Vector2i(2, 1))
	var vb := _spawn(w2, db, {"pos": Vector2(0, 0), "team": C.TEAM_PLAYER, "hp": {bridge_uid: 5.0}})
	var obstacle3 := StaticBody2D.new()
	obstacle3.collision_layer = C.L_STATIC
	obstacle3.collision_mask = C.L_VESSEL
	var oshape3 := CollisionShape2D.new()
	var orect3 := RectangleShape2D.new()
	orect3.size = Vector2(64, 20)
	oshape3.shape = orect3
	obstacle3.add_child(oshape3)
	w2.add_child(obstacle3)
	# Put a narrow obstacle exactly in front of the bridge cell so only it is hit.
	var bridge_world := vb.part_world_pos(bridge_uid)
	obstacle3.global_position = Vector2(bridge_world.x + 16.0 + 32.0 + 6.0, bridge_world.y)
	vb.linear_velocity = Vector2(500, 0)
	var split_seen := false
	var scb := func(sv: Vessel, frag: Vessel) -> void: split_seen = true
	vb.vessel_split.connect(scb)
	await t.step(40)
	t.ok(not vb.design.parts.has(bridge_uid) or vb.design.part_at(Vector2i(2, 1)) != bridge_uid, "collision destroyed the weak bridge")
	var frag_count := 0
	for c: Node in w2.get_children():
		if c is Vessel and c != vb:
			frag_count += 1
	if not vb.design.parts.has(bridge_uid):
		t.ok(split_seen or frag_count > 0, "collision-caused destruction can split the vessel safely")
	await _free_world(t, w2)

# --- large ships / performance --------------------------------------------------------------

func _large_design(w_cells: int, h_cells: int) -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "Large %dx%d" % [w_cells, h_cells]
	for y in h_cells:
		for x in w_cells:
			var def_id := "hull"
			if y == 0:
				if x == 0:
					def_id = "cockpit"
				elif x == 1:
					def_id = "thruster_m"
				elif x == 2:
					def_id = "reactor_s"
				elif x == 3:
					def_id = "radiator"
				elif x == 4:
					def_id = "fuel_tank"
			d.add_part(def_id, Vector2i(x, y), 0)
	return d

func _test_large(t: TestCtx) -> void:
	# 5000-part solid ship: setup under 1.5 s, rebuild under 0.5 s, 60 frames simulated.
	var d5000 := _large_design(100, 50)
	t.eq(d5000.part_count(), 5000, "5000-part design built")
	var w := _world(t)
	var v := Vessel.new()
	var t0 := Time.get_ticks_usec()
	w.add_child(v)
	v.setup(d5000, {"pos": Vector2(0, 0), "team": C.TEAM_PLAYER})
	var setup_usec := Time.get_ticks_usec() - t0
	print("   [perf] 5000-part setup: %.1f ms" % (float(setup_usec) / 1000.0))
	t.lt(float(setup_usec), 1500000.0, "5000-part setup under 1.5 s")
	t.eq(v.design.part_count(), 5000, "5000-part vessel keeps all parts")
	t.lt(float(v.shape_count()), 10.0, "5000-part solid ship uses a handful of shapes (got %d)" % v.shape_count())
	t.ok(v.stats.has("mass") and float(v.stats["mass"]) > 0.0, "5000-part stats computed")
	v.control["thrust"] = Vector2(1, 0)
	t0 = Time.get_ticks_usec()
	await t.step(60)
	var sim_usec := Time.get_ticks_usec() - t0
	t.ok(is_finite(v.global_position.x) and is_finite(v.global_position.y), "5000-part ship position finite after 60 frames")
	t.gt(v.linear_velocity.x, 0.05, "5000-part ship thrusts forward")
	var pos_after := v.global_position
	t.ok(pos_after.x != 0.0, "5000-part ship moved")
	t0 = Time.get_ticks_usec()
	v.rebuild()
	var rebuild_usec := Time.get_ticks_usec() - t0
	print("   [perf] 5000-part rebuild: %.1f ms, 60 frames wall time %.1f ms" % [float(rebuild_usec) / 1000.0, float(sim_usec) / 1000.0])
	t.lt(float(rebuild_usec), 500000.0, "5000-part rebuild under 0.5 s")
	v.queue_free()
	await _free_world(t, w)

	# 2000-part ship per-tick cost.
	var d2000 := _large_design(50, 40)
	var w2 := _world(t)
	var v2 := Vessel.new()
	w2.add_child(v2)
	v2.setup(d2000, {"pos": Vector2(0, 0), "team": C.TEAM_PLAYER})
	v2.control["thrust"] = Vector2(1, 0)
	await t.step(5)
	var total_usec := 0
	for i in 60:
		await t.step(1)
		total_usec += v2.tick_usec
	var avg_usec := float(total_usec) / 60.0
	print("   [perf] 2000-part per-tick simulation: %.1f us average" % avg_usec)
	t.lt(avg_usec, 1000.0, "2000-part per-tick cost under 1 ms (got %.1f us)" % avg_usec)
	# 30-part ship is far below 1 ms as well.
	await _free_world(t, w2)
	var d30 := ExampleDesigns.gunship()
	var w3 := _world(t)
	var v3 := Vessel.new()
	w3.add_child(v3)
	v3.setup(d30, {"pos": Vector2(0, 0), "team": C.TEAM_PLAYER})
	v3.control["thrust"] = Vector2(1, 0)
	await t.step(5)
	var total30 := 0
	for i in 60:
		await t.step(1)
		total30 += v3.tick_usec
	var avg30 := float(total30) / 60.0
	print("   [perf] %d-part per-tick simulation: %.1f us average" % [d30.part_count(), avg30])
	t.lt(avg30, 500.0, "30-part ship tick cost far below 1 ms (got %.1f us)" % avg30)
	await _free_world(t, w3)
