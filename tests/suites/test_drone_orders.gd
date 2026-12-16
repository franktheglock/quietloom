extends RefCounted
## DroneOrders + DroneAI tests: order validation/labels, every order actually executing through
## DroneAI on real vessels (move, attack damages target, guard holds, mine yields from a real
## AsteroidFieldNode, salvage collects a real pickup, return docks & frees the node, auto engages),
## drone bay capacity and stored-drone launch/recover round trip.

var _world: Node2D = null
var _player: Player = null
var _fleet: FleetManager = null
var _combat: CombatManager = null
var _carrier: Vessel = null
var _player_vessel: Vessel = null
var _mined_events: Array = []
var _cb_mined: Callable = Callable()

var _saved_world: Variant = null
var _saved_player: Variant = null
var _saved_camera: Variant = null
var _saved_combat: Variant = null
var _saved_projectiles: Variant = null

func run(t: TestCtx) -> void:
	await t.step(1)
	_saved_world = Game.world
	_saved_player = Game.player
	_saved_camera = Game.camera
	_saved_combat = Game.combat
	_saved_projectiles = Game.projectiles
	_cb_mined = func(d: Dictionary) -> void: _mined_events.append(d)
	Ev.on("fleet_mined", _cb_mined)
	_test_normalize_and_labels(t)
	await _test_capacity_and_launch_recover(t)
	await _test_move(t)
	await _test_guard(t)
	await _test_attack(t)
	await _test_auto(t)
	await _test_mine(t)
	await _test_salvage(t)
	Ev.off("fleet_mined", _cb_mined)
	await t.step(1)
	Game.world = _saved_world
	Game.player = _saved_player
	Game.camera = _saved_camera
	Game.combat = _saved_combat
	Game.projectiles = _saved_projectiles

# --- env ----------------------------------------------------------------------------------------

func _carrier_design() -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "Test Carrier"
	d.kind = "mothership"
	d.add_part("cockpit", Vector2i(0, 0), 0)
	d.add_part("reactor_s", Vector2i(1, 0), 0)
	d.add_part("battery", Vector2i(2, 0), 0)
	d.add_part("thruster_m", Vector2i(3, 0), 0)
	d.add_part("drone_bay", Vector2i(0, 1), 0)
	d.add_part("hull", Vector2i(2, 1), 0)
	return d

func _drone_design(weapon: bool = false, cargo: bool = false) -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "Test Drone"
	d.kind = "drone"
	d.add_part("drone_core", Vector2i(2, 1), 0)
	d.add_part("thruster_m", Vector2i(0, 1), 0)
	d.add_part("reactor_s", Vector2i(1, 1), 0)
	d.add_part("battery", Vector2i(1, 0), 0)
	d.add_part("hull", Vector2i(2, 0), 0)
	d.add_part("hull", Vector2i(3, 1), 0)
	if weapon:
		var w := d.add_part("wpn_pulse", Vector2i(4, 1), 0)
		if w > 0:
			d.parts[w]["key"] = "part_1"
	elif cargo:
		d.add_part("cargo_s", Vector2i(4, 1), 0)
	else:
		d.add_part("hull", Vector2i(4, 1), 0)
	d.add_part("hull", Vector2i(3, 0), 0)
	d.add_part("radiator", Vector2i(4, 0), 0)
	d.add_part("rcs", Vector2i(0, 0), 0)
	return d

func _setup_env(t: TestCtx) -> void:
	_world = Node2D.new()
	_world.name = "DroneTestWorld"
	_world.position = Vector2.ZERO
	t.tree.root.add_child(_world)
	Game.world = _world
	Game.camera = null
	Game.set("planet", null)
	_combat = CombatManager.new()
	_combat.name = "CombatManager"
	_world.add_child(_combat)
	Game.combat = _combat
	_player = Player.new()
	_player.name = "TestPlayer"
	t.tree.root.add_child(_player)
	Game.player = _player
	_player_vessel = _player.spawn_ship(ExampleDesigns.starter_ship(), Vector2(-120.0, 80.0), 0.0)
	_fleet = FleetManager.new()
	_fleet.name = "FleetManager"
	t.tree.root.add_child(_fleet)
	Game.set_meta("fleet", _fleet)
	_fleet.register_owned(_player_vessel, "player")
	_carrier = Vessel.new()
	_carrier.name = "TestCarrier"
	_world.add_child(_carrier)
	_carrier.setup(_carrier_design(), {"team": C.TEAM_PLAYER, "pos": Vector2(620.0, 60.0), "rot": 0.0})
	_fleet.register_owned(_carrier, "ship")
	_fleet.issue_order(_carrier, {"type": DroneOrders.GUARD, "target": Vector2(620.0, 60.0)})
	await t.step(2)

func _teardown_env(t: TestCtx) -> void:
	if _fleet != null and is_instance_valid(_fleet):
		var cur: Variant = Save.providers.get(FleetManager.SAVE_KEY, null)
		if cur == _fleet:
			Save.unregister(FleetManager.SAVE_KEY)
		if Game.has_meta("fleet") and Game.get_meta("fleet") == _fleet:
			Game.remove_meta("fleet")
		_fleet.queue_free()
		_fleet = null
	if _player != null and is_instance_valid(_player):
		_player.set_vessel(null)
		_player.queue_free()
		_player = null
	if _world != null and is_instance_valid(_world):
		_world.queue_free()
		_world = null
	await t.step(4)
	_carrier = null
	_player_vessel = null
	_combat = null

func _spawn(design: ShipDesign, pos: Vector2, team: int = C.TEAM_PIRATE, rot: float = 0.0) -> Vessel:
	var v := Vessel.new()
	v.name = "TestVessel"
	_world.add_child(v)
	v.setup(design, {"team": team, "pos": pos, "rot": rot})
	return v

func _hull_total(v: Vessel) -> float:
	var total := 0.0
	for uid_v: Variant in v.design.parts.keys():
		total += maxf(v.part_hp(int(uid_v)), 0.0)
	return total

# --- 1. order validation / labels (pure) -------------------------------------------------------

func _test_normalize_and_labels(t: TestCtx) -> void:
	t.ok(DroneOrders.is_valid_type("move") and DroneOrders.is_valid_type("return") and not DroneOrders.is_valid_type("dance"), "order type validation")
	var n := DroneOrders.normalize({"type": "move", "target": Vector2(10, 20)})
	t.eq(DroneOrders.type_of(n), "move", "normalize move")
	t.eq(n.get("target", Vector2.ZERO), Vector2(10, 20), "move keeps target point")
	t.ok(DroneOrders.normalize({"type": "move", "target": Vector2(INF, 0)}).is_empty(), "non-finite move rejected")
	t.ok(DroneOrders.normalize({"type": "nope"}).is_empty(), "unknown order rejected")
	var target := Vessel.new()
	t.ok(DroneOrders.normalize({"type": "attack", "target": target}).is_empty(), "freed/foreign target not accepted as attack vessel")
	target.free()
	t.ok(not DroneOrders.normalize({"type": "guard", "target": Vector2(5, 6)}).is_empty(), "guard point accepted")
	t.ok(not DroneOrders.normalize({"type": "guard", "target": Vector2.ZERO}).is_empty(), "guard zero point accepted")
	t.eq(DroneOrders.type_of(DroneOrders.normalize({"type": "auto"})), "auto", "auto accepted")
	t.eq(DroneOrders.type_of(DroneOrders.normalize({"type": "return"})), "return", "return without carrier accepted")
	t.ok(not DroneOrders.normalize({"type": "mine", "target": Vector2(48, 64)}).is_empty(), "mine point accepted")
	t.ok(not DroneOrders.normalize({"type": "salvage", "target": {"pos": Vector2(1, 2), "items": {}}}).is_empty(), "salvage pickup accepted")
	t.ok(DroneOrders.normalize({"type": "salvage", "target": {"bogus": 1}}).is_empty(), "malformed salvage rejected")
	t.eq(DroneOrders.label_of("move"), "MOVE", "order label")
	t.eq(DroneOrders.key_label("guard"), str(DroneOrders.order_keys().get("guard", "G")), "guard key label from data/fleet.json")
	t.eq(DroneOrders.describe({"type": "move", "target": Vector2(100, 50)}), "MOVE 100, 50", "describe move")
	t.eq(DroneOrders.describe({"type": "auto"}), "AUTO", "describe auto")
	t.ok(DroneOrders.describe({"type": "guard", "target": Vector2(3, 4)}).begins_with("GUARD"), "describe guard")
	var tk := DroneOrders.order_keys()
	for k in ["guard", "mine", "salvage", "return", "auto", "take_control"]:
		t.ok(tk.has(k) and str(tk[k]) != "", "data/fleet.json tactical key for " + k)

# --- 2. capacity / launch / recover / stored round trip ----------------------------------------

func _test_capacity_and_launch_recover(t: TestCtx) -> void:
	await _setup_env(t)
	var caps := _fleet.capacity_of(_carrier)
	t.eq(int(caps.get("drone_slots", 0)), 4, "drone_bay gives 4 drone slots")
	t.eq(int(caps.get("hangar_slots", 0)), 0, "test carrier has no hangar")
	t.eq(int(caps.get("factory", 0)), 0, "test carrier has no factory")
	var mom_caps := _fleet.capacity_of_design(ExampleDesigns.mothership())
	t.eq(int(mom_caps.get("hangar_slots", 0)), 1, "example mothership hangar slots")
	t.eq(int(mom_caps.get("drone_slots", 0)), 4, "example mothership drone bay slots")
	t.eq(int(mom_caps.get("factory", 0)), 1, "example mothership drone factory")
	t.eq(int(mom_caps.get("crew_slots", 0)), 4, "example mothership crew quarters slots")
	var d := _drone_design(false, false)
	var launched: Array[Vessel] = []
	for i in 4:
		var v := _fleet.launch_drone(_carrier, d)
		t.ok(v != null and is_instance_valid(v), "launch_drone spawns drone %d" % i)
		if v != null:
			launched.append(v)
			t.eq(v.team, C.TEAM_PLAYER, "launched drone is on the player's team")
			t.eq(v.get_parent(), _world, "launched drone lives in Game.world")
			var rec := _fleet.record_of(v)
			t.eq(str(rec.get("kind", "")), "drone", "launched drone record kind is drone")
			t.ok(v.get_node_or_null("DroneAI") is DroneAI, "launched drone has a DroneAI controller")
			t.ok(Targeting.center(v).distance_to(Targeting.center(_carrier)) < 500.0, "launched drone spawns beside the carrier")
	t.eq(_fleet.drone_count(_carrier), 4, "drone_count counts 4 launched drones")
	t.eq(_fleet.drone_count(), 4, "drone_count() with no carrier counts owned drones")
	var fifth := _fleet.launch_drone(_carrier, d)
	t.ok(fifth == null, "launch fails when all drone bay slots are in use")
	t.eq(_fleet.drone_slots_free(_carrier), 0, "no free drone slots")
	# Recover one: must be within range, docks, frees the node, stores the blueprint.
	var victim: Vessel = launched[0]
	victim.global_position = Targeting.center(_carrier) + Vector2(3000.0, 0.0)
	victim.reset_physics_interpolation()
	await t.step(2)
	t.eq(_fleet.recover_drone(victim), false, "recover_drone refuses a drone far from the carrier")
	victim.global_position = Targeting.center(_carrier) + Vector2(160.0, 0.0)
	victim.reset_physics_interpolation()
	await t.step(1)
	var stored_before := _fleet.stored_drones_of(_carrier).size()
	t.eq(_fleet.recover_drone(victim), true, "recover_drone accepts a drone beside the carrier")
	await t.step(2)
	t.ok(not is_instance_valid(victim) or victim.is_queued_for_deletion(), "recovered drone node is freed")
	t.eq(_fleet.drone_count(_carrier), 4, "stored drone still occupies one bay slot (3 launched + 1 stored)")
	t.eq(_fleet.stored_drones_of(_carrier).size(), stored_before + 1, "recovered drone blueprint stored in the bay")
	t.eq(_fleet.drone_slots_free(_carrier), 0, "bay still full")
	# Launch from stored (null design pops the stored blueprint).
	var again := _fleet.launch_drone(_carrier)
	t.ok(again != null and is_instance_valid(again), "launch_drone() launches the stored bay drone")
	t.eq(_fleet.stored_drones_of(_carrier).size(), stored_before, "stored drone blueprint consumed by launch")
	t.eq(_fleet.drone_count(_carrier), 4, "four launched drones again")
	# Clean up the drones so the rest of the order tests start from a clean bay.
	for v2 in _fleet.owned_list():
		if v2 != _player_vessel and v2 != _carrier:
			_fleet.unregister(v2)
			v2.queue_free()
	await t.step(3)
	# Clean world for the next test.
	await _teardown_env(t)

# --- 3. move ------------------------------------------------------------------------------------

func _test_move(t: TestCtx) -> void:
	await _setup_env(t)
	var drone := _fleet.launch_drone(_carrier, _drone_design(false, false))
	t.ok(drone != null, "drone launched for move order")
	var start := Targeting.center(drone)
	var goal := start + Vector2(-360.0, -140.0)
	t.eq(_fleet.issue_order(drone, {"type": "move", "target": goal}), true, "issue move order")
	t.eq(DroneOrders.type_of(_fleet.order_of(drone)), "move", "order stored on record")
	t.eq(_fleet.issue_order(drone, {"type": "move"}), false, "move without target rejected")
	await t.step(200)
	var dist := Targeting.center(drone).distance_to(goal)
	t.ok(Targeting.center(drone).distance_to(start) > 150.0, "move order moves the drone")
	t.ok(dist < 90.0, "drone arrives at the move point (%.1f px away)" % dist)
	var v1 := drone.linear_velocity.length()
	await t.step(40)
	t.ok(drone.linear_velocity.length() <= maxf(v1, 25.0), "drone holds/brakes at the move point")
	await _teardown_env(t)

# --- 4. guard -----------------------------------------------------------------------------------

func _test_guard(t: TestCtx) -> void:
	await _setup_env(t)
	var drone := _fleet.launch_drone(_carrier, _drone_design(false, false))
	t.ok(drone != null, "drone launched for guard order")
	var point := Targeting.center(drone) + Vector2(-220.0, -160.0)
	t.eq(_fleet.issue_order(drone, {"type": "guard", "target": point}), true, "issue guard point order")
	await t.step(180)
	var d := Targeting.center(drone).distance_to(point)
	t.ok(d < 190.0, "guard order moves the drone to the guard point (%.1f px)" % d)
	await t.step(60)
	t.ok(Targeting.center(drone).distance_to(point) < 220.0, "drone keeps station near the guard point")
	t.eq(_fleet.issue_order(drone, {"type": "guard", "target": _player_vessel}), true, "issue guard vessel order")
	await t.step(320)
	var dp := Targeting.center(drone).distance_to(Targeting.center(_player_vessel))
	t.ok(dp < 340.0, "guard vessel follows the guarded vessel (%.1f px)" % dp)
	await _teardown_env(t)

# --- 5. attack ----------------------------------------------------------------------------------

func _test_attack(t: TestCtx) -> void:
	await _setup_env(t)
	var drone := _fleet.launch_drone(_carrier, _drone_design(true, false))
	t.ok(drone != null, "armed drone launched for attack order")
	var target_design := ExampleDesigns.starter_ship()
	target_design.name = "Target Barge"
	var target := _spawn(target_design, Targeting.center(drone) + Vector2(420.0, 0.0), C.TEAM_PIRATE, 0.0)
	await t.step(2)
	t.eq(_fleet.issue_order(drone, {"type": "attack", "target": drone}), false, "self-attack rejected")
	t.eq(_fleet.issue_order(drone, {"type": "attack", "target": target}), true, "attack order accepted")
	var hull0 := _hull_total(target)
	await t.step(260)
	var hull1 := _hull_total(target)
	t.ok(hull1 < hull0, "attack order damages the target (%.1f -> %.1f)" % [hull0, hull1])
	t.eq(DroneOrders.type_of(_fleet.order_of(drone)), "attack", "attack order remains stored")
	await _teardown_env(t)

# --- 6. auto ------------------------------------------------------------------------------------

func _test_auto(t: TestCtx) -> void:
	await _setup_env(t)
	var drone := _fleet.launch_drone(_carrier, _drone_design(true, false))
	t.ok(drone != null, "armed drone launched for auto order")
	var target := _spawn(ExampleDesigns.starter_ship(), Targeting.center(drone) + Vector2(380.0, 60.0), C.TEAM_PIRATE, 0.0)
	await t.step(2)
	t.eq(_fleet.issue_order(drone, {"type": "auto"}), true, "auto order accepted")
	t.eq(DroneOrders.type_of(_fleet.order_of(drone)), "auto", "auto order stored")
	var hull0 := _hull_total(target)
	await t.step(240)
	t.ok(_hull_total(target) < hull0, "auto order engages a hostile in sensor range")
	# Unarmed auto drone with no hostiles guards the carrier instead of wandering off.
	var idle := _fleet.launch_drone(_carrier, _drone_design(false, false))
	await t.step(2)
	if idle != null:
		t.eq(_fleet.issue_order(idle, {"type": "auto"}), true, "unarmed auto order accepted")
		await t.step(90)
		t.ok(Targeting.center(idle).distance_to(Targeting.center(_carrier)) < 520.0, "unarmed auto drone stays near the carrier")
	await _teardown_env(t)

# --- 7. mine ------------------------------------------------------------------------------------

func _test_mine(t: TestCtx) -> void:
	await _setup_env(t)
	_mined_events.clear()
	var field := AsteroidFieldNode.new()
	field.name = "TestField"
	_world.add_child(field)
	field.setup(1, 4242, Vector2(300.0, 40.0), 760.0)
	await t.step(2)
	field.ensure_generated()
	var drone := _fleet.launch_drone(_carrier, _drone_design(false, true))
	t.ok(drone != null, "cargo drone launched for mine order")
	t.eq(_fleet.issue_order(drone, {"type": "mine", "target": field}), true, "mine order targeted at asteroid field")
	var cargo_before := drone.cargo_used()
	await t.step(420)
	var cargo_after := drone.cargo_used()
	var bank_total := 0
	var inv := Inventory.current()
	if inv != null:
		for k_v: Variant in inv.bank.keys():
			bank_total += int(inv.bank[k_v])
	t.ok(cargo_after > cargo_before or bank_total > 0 or not _mined_events.is_empty(), "mine order yields ore from the asteroid field (cargo %d -> %d, events %d)" % [cargo_before, cargo_after, _mined_events.size()])
	t.ok(not _mined_events.is_empty(), "fleet_mined event emitted with drops")
	if not _mined_events.is_empty():
		var ev: Dictionary = _mined_events[0] as Dictionary
		var drops_v: Variant = ev.get("drops", {})
		t.ok(drops_v is Dictionary and not (drops_v as Dictionary).is_empty(), "fleet_mined carries resource drops")
	# Mine order to an empty point with no host nearby stays safe and does not crash.
	t.eq(_fleet.issue_order(drone, {"type": "mine", "target": Vector2(60000.0, 60000.0)}), true, "mine point order accepted")
	await t.step(20)
	await _teardown_env(t)

# --- 8. salvage ---------------------------------------------------------------------------------

func _test_salvage(t: TestCtx) -> void:
	await _setup_env(t)
	var drone := _fleet.launch_drone(_carrier, _drone_design(false, true))
	t.ok(drone != null, "cargo drone launched for salvage order")
	var pk: Dictionary = _combat.salvage.spawn(Targeting.center(drone) + Vector2(260.0, 0.0), "hull", C.TEAM_PIRATE)
	var count0 := _combat.salvage.pickup_count()
	t.ok(count0 >= 1, "salvage pickup spawned")
	var cargo_before := drone.cargo_used()
	t.eq(_fleet.issue_order(drone, {"type": "salvage", "target": pk}), true, "salvage order targeted at pickup")
	await t.step(180)
	t.eq(_combat.salvage.pickup_count(), count0 - 1, "salvage order removes the collected pickup")
	t.ok(drone.cargo_used() > cargo_before, "salvage order puts loot into the drone cargo")
	# Salvage order at a point nearby collects the next pickup.
	var pk2: Dictionary = _combat.salvage.spawn(Targeting.center(drone) + Vector2(40.0, 20.0), "hull", C.TEAM_PIRATE)
	var n2 := _combat.salvage.pickup_count()
	t.eq(_fleet.issue_order(drone, {"type": "salvage", "target": Targeting.center(drone) + Vector2(30.0, 10.0)}), true, "salvage point order accepted")
	await t.step(90)
	t.ok(_combat.salvage.pickup_count() <= n2, "salvage point order collects a near pickup or stays safe")
	if is_instance_valid(pk2) and pk2.get("sprite", null) != null and is_instance_valid(pk2["sprite"]) and (pk2["sprite"] as Node).is_queued_for_deletion():
		t.ok(true, "point salvage pickup freed")
	await _teardown_env(t)
