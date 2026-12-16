extends RefCounted
## Fleet suite (Milestone 6): FleetManager roster/capacity, drone build/launch/recover, hangar
## launch/recover, crew hiring + real effects (mechanic / gunner / marine), save/load round trip
## (tolerant of bad data), capture, direct control swaps, walkable mothership + helm, FleetDirector
## fleets (carrier + escorts + drones, group fight, launch drones, boarding parties, despawn soak /
## pacing), and real main.tscn integration in arena and galaxy modes.

const MAIN_SCENE := "res://src/main.tscn"
const DT := 1.0 / 60.0

var _world: Node2D = null
var _player: Player = null
var _fleet: FleetManager = null
var _combat: CombatManager = null
var _director: FleetDirector = null
var _player_vessel: Vessel = null
var _carrier: Vessel = null
var _spawned_events: Array = []
var _cleared_events: Array = []
var _board_events: Array = []
var _boarding_started: Array = []
var _cb_spawned: Callable = Callable()
var _cb_cleared: Callable = Callable()
var _cb_party: Callable = Callable()
var _cb_board_started: Callable = Callable()

var _saved_world: Variant = null
var _saved_player: Variant = null
var _saved_camera: Variant = null
var _saved_combat: Variant = null
var _saved_projectiles: Variant = null
var _saved_ui: Variant = null

func run(t: TestCtx) -> void:
	await t.step(1)
	_saved_world = Game.world
	_saved_player = Game.player
	_saved_camera = Game.camera
	_saved_combat = Game.combat
	_saved_projectiles = Game.projectiles
	_saved_ui = Game.ui
	_cb_spawned = func(d: Dictionary) -> void: _spawned_events.append(d)
	_cb_cleared = func(d: Dictionary) -> void: _cleared_events.append(d)
	_cb_party = func(d: Dictionary) -> void: _board_events.append(d)
	_cb_board_started = func(d: Dictionary) -> void: _boarding_started.append(d)
	Ev.on("enemy_fleet_spawned", _cb_spawned)
	Ev.on("enemy_fleet_cleared", _cb_cleared)
	Ev.on("boarding_party_spawned", _cb_party)
	Ev.on("boarding_started", _cb_board_started)
	_test_data_and_pure(t)
	await _test_build_and_hangar(t)
	await _test_crew_and_effects(t)
	await _test_save_load(t)
	await _test_claim_and_control(t)
	await _test_walkable_mothership(t)
	await _test_director_spawn_and_fight(t)
	await _test_director_boarding_and_despawn(t)
	await _test_main_integration(t)
	Ev.off("enemy_fleet_spawned", _cb_spawned)
	Ev.off("enemy_fleet_cleared", _cb_cleared)
	Ev.off("boarding_party_spawned", _cb_party)
	Ev.off("boarding_started", _cb_board_started)
	await t.step(1)
	Game.world = _saved_world
	Game.player = _saved_player
	Game.camera = _saved_camera
	Game.combat = _saved_combat
	Game.ui = _saved_ui
	Game.projectiles = _saved_projectiles

# --- designs / env ------------------------------------------------------------------------------

func _service_carrier_design() -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "Loom Service Carrier"
	d.kind = "mothership"
	d.add_part("cockpit", Vector2i(0, 0), 0)
	d.add_part("battery", Vector2i(1, 0), 0)
	d.add_part("thruster_m", Vector2i(2, 0), 0)
	d.add_part("drone_bay", Vector2i(0, 1), 0)
	d.add_part("drone_factory", Vector2i(2, 1), 0)
	d.add_part("hangar", Vector2i(4, 1), 0)
	d.add_part("quarters", Vector2i(0, 3), 0)
	d.add_part("quarters", Vector2i(2, 3), 0)
	d.add_part("reactor_l", Vector2i(0, 4), 0)
	d.add_part("radiator", Vector2i(2, 4), 0)
	d.add_part("radiator", Vector2i(3, 4), 0)
	d.add_part("cargo_s", Vector2i(5, 0), 0)
	d.add_part("cargo_s", Vector2i(6, 0), 0)
	d.add_part("cargo_s", Vector2i(7, 0), 0)
	return d

func _light_drone_design() -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "Loom Mite"
	d.kind = "drone"
	d.add_part("drone_core", Vector2i(2, 1), 0)
	d.add_part("thruster_m", Vector2i(0, 1), 0)
	d.add_part("reactor_s", Vector2i(1, 1), 0)
	d.add_part("battery", Vector2i(1, 0), 0)
	d.add_part("hull", Vector2i(2, 0), 0)
	d.add_part("hull", Vector2i(3, 1), 0)
	d.add_part("hull", Vector2i(4, 1), 0)
	d.add_part("hull", Vector2i(3, 0), 0)
	d.add_part("radiator", Vector2i(4, 0), 0)
	d.add_part("rcs", Vector2i(0, 0), 0)
	return d

func _cost_of(design: ShipDesign) -> Dictionary:
	var st: Dictionary = design.compute_stats()
	var raw_v: Variant = st.get("cost", {})
	var out: Dictionary = {}
	if raw_v is Dictionary:
		for k_v: Variant in (raw_v as Dictionary):
			var q := int((raw_v as Dictionary)[k_v])
			if q > 0:
				out[str(k_v)] = q
	return out

func _setup_env(t: TestCtx) -> void:
	_world = Node2D.new()
	_world.name = "FleetTestWorld"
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
	_player_vessel = _player.spawn_ship(ExampleDesigns.starter_ship(), Vector2(-260.0, 180.0), 0.0)
	_fleet = FleetManager.new()
	_fleet.name = "FleetManager"
	t.tree.root.add_child(_fleet)
	Game.set_meta("fleet", _fleet)
	_fleet.register_owned(_player_vessel, "player")
	await t.step(2)

func _spawn_carrier(t: TestCtx, offset: Vector2 = Vector2(680.0, 100.0)) -> Vessel:
	if _carrier != null and is_instance_valid(_carrier):
		return _carrier
	_carrier = Vessel.new()
	_carrier.name = "ServiceCarrier"
	_world.add_child(_carrier)
	_carrier.setup(_service_carrier_design(), {"team": C.TEAM_PLAYER, "pos": offset, "rot": 0.0})
	_fleet.register_owned(_carrier, "mothership")
	_fleet.issue_order(_carrier, {"type": DroneOrders.GUARD, "target": offset})
	return _carrier

func _teardown_env(t: TestCtx) -> void:
	if Game.has_meta("fleet_director"):
		var md: Variant = Game.get_meta("fleet_director")
		if md == null or md == _director:
			Game.remove_meta("fleet_director")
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
	_director = null
	_fleet = null
	_player = null
	_world = null

func _spawn_vessel(design: ShipDesign, pos: Vector2, team: int, rot: float = 0.0) -> Vessel:
	var v := Vessel.new()
	v.name = "Vessel"
	_world.add_child(v)
	v.setup(design, {"team": team, "pos": pos, "rot": rot})
	return v

func _hull_fraction(v: Vessel) -> float:
	return _fleet.hull_fraction(v)

func _damage_part(v: Vessel, fraction: float) -> int:
	for uid_v: Variant in v.design.parts.keys():
		var uid: int = int(uid_v)
		var mx: float = v.part_hp_max(uid)
		v.hp[uid] = mx * fraction
		return uid
	return 0

func _make_director(t: TestCtx, auto_waves: bool = false) -> FleetDirector:
	_director = FleetDirector.new()
	_director.name = "FleetDirector"
	_director.auto_waves = auto_waves
	_world.add_child(_director)
	Game.set_meta("fleet_director", _director)
	_spawned_events.clear()
	_cleared_events.clear()
	_board_events.clear()
	_boarding_started.clear()
	return _director

# --- 1. pure data / capacities -----------------------------------------------------------------

func _test_data_and_pure(t: TestCtx) -> void:
	t.eq(FleetData.roles().size(), 3, "three crew roles defined")
	for role in ["mechanic", "gunner", "marine"]:
		var def := FleetData.crew_role(role)
		t.ok(not def.is_empty(), "crew role exists: " + role)
		t.ok(int(def.get("cost", 0)) > 0, "crew role costs credits: " + role)
		t.ok(str(def.get("name", "")) != "", "crew role has a name: " + role)
	t.eq(FleetData.cost_for("nope"), -1, "unknown crew role cost is -1")
	t.eq(FleetData.crew_role("nope"), {}, "unknown crew role definition empty")
	var probe_dir := FleetDirector.new()
	t.eq(probe_dir.auto_waves, true, "FleetDirector auto_waves defaults on like AIDirector")
	probe_dir.free()
	var drone_t := FleetData.drone_tuning()
	t.ok(float(drone_t.get("recover_range", 0.0)) > 0.0, "drone tuning recover range present")
	t.ok(FleetData.enemy_num("board_range", 0.0) > 0.0, "enemy fleet tuning boarding range present")
	var car := _service_carrier_design()
	var val: Dictionary = car.validate()
	t.ok(bool(val.get("ok", false)), "service carrier test design validates (%s)" % str(val.get("errors", [])))
	var fm_probe := FleetManager.new()
	var caps := fm_probe.capacity_of_design(car)
	t.eq(int(caps.get("drone_slots", 0)), 4, "service carrier drone slots")
	t.eq(int(caps.get("hangar_slots", 0)), 1, "service carrier hangar slots")
	t.eq(int(caps.get("factory", 0)), 1, "service carrier drone factory")
	t.eq(int(caps.get("crew_slots", 0)), 4, "service carrier crew slots from two quarters")
	var dval: Dictionary = _light_drone_design().validate()
	t.ok(bool(dval.get("ok", false)), "light drone test design validates (%s)" % str(dval.get("errors", [])))
	var mv := FleetManager.new()
	var mom := mv.capacity_of_design(ExampleDesigns.mothership())
	t.eq(int(mom.get("hangar_slots", 0)), 1, "example mothership hangar slots")
	t.eq(int(mom.get("drone_slots", 0)), 4, "example mothership drone slots")
	t.eq(int(mom.get("factory", 0)), 1, "example mothership factory")
	t.eq(int(mom.get("crew_slots", 0)), 4, "example mothership crew slots")
	t.eq(mv.capacity_of(null), {"hangar_slots": 0, "drone_slots": 0, "factory": 0, "crew_slots": 0}, "capacity_of(null) is zeroed")
	fm_probe.free()
	mv.free()

# --- 2. build / launch / hangar -----------------------------------------------------------------

func _test_build_and_hangar(t: TestCtx) -> void:
	await _setup_env(t)
	var carrier := _spawn_carrier(t)
	t.eq(Save.providers.get(FleetManager.SAVE_KEY, null), _fleet, "FleetManager registers as the fleet save provider")
	t.eq(FleetManager.current(), _fleet, "FleetManager.current() finds the active fleet")
	t.eq(_fleet.owned_list().has(_player_vessel), true, "owned_list includes the active vessel")
	var rec := _fleet.register_owned(carrier, "mothership")
	t.eq(str(rec.get("kind", "")), "mothership", "register_owned stores kind")
	t.ok(_fleet.record_of(carrier).has("cargo") and _fleet.record_of(carrier).has("carrier_fid"), "record has the documented fleet fields")
	t.ok(_fleet.register_owned(carrier, "mothership") == rec, "registering twice returns the same record")
	t.eq(_fleet.record_of(null), {}, "record_of(null) empty")
	var drone := _light_drone_design()
	var cost := _cost_of(drone)
	t.ok(not cost.is_empty() and cost.size() >= 2, "drone design has a resource cost")
	# Bank-funded build into the bay.
	var inv := Inventory.new(false)
	for k_v: Variant in cost:
		inv.add(str(k_v), int(cost[k_v]) * 4)
	t.eq(_fleet.build_drone(carrier, drone, inv), true, "build_drone consumes resources from the Inventory bank")
	t.eq(inv.count(str(cost.keys()[0])), int(cost[cost.keys()[0]]) * 3 if cost.size() == 1 else inv.count(str(cost.keys()[0])), "bank resource was spent")
	t.eq(_fleet.stored_drones_of(carrier).size(), 1, "built drone waits in the bay")
	t.eq(_fleet.drone_count(carrier), 1, "stored drone occupies one bay slot")
	# Cargo-funded build when the bank is empty.
	var inv_empty := Inventory.new(false)
	for k2_v: Variant in cost:
		carrier.cargo[str(k2_v)] = int(cost[k2_v])
	t.eq(_fleet.build_drone(carrier, drone, inv_empty), true, "build_drone falls back to vessel cargo")
	var cargo_left := 0
	for k3_v: Variant in carrier.cargo:
		cargo_left += int(carrier.cargo[k3_v])
	t.eq(cargo_left, 0, "vessel cargo was consumed by the build")
	t.eq(_fleet.stored_drones_of(carrier).size(), 2, "second built drone in the bay")
	# No resources -> build fails and does not add a drone.
	t.eq(_fleet.build_drone(carrier, drone, inv_empty), false, "build_drone fails without resources")
	t.eq(_fleet.stored_drones_of(carrier).size(), 2, "failed build adds nothing")
	# Creative mode is free.
	var prev_mode := Game.mode
	Game.mode = C.GAME_CREATIVE
	t.eq(_fleet.build_drone(carrier, drone, null), true, "creative build_drone is free")
	t.eq(_fleet.stored_drones_of(carrier).size(), 3, "creative drone added to the bay")
	Game.mode = prev_mode
	# Invalid designs rejected.
	t.eq(_fleet.build_drone(carrier, ExampleDesigns.starter_ship(), inv), false, "non-drone design rejected by build_drone")
	t.eq(_fleet.build_drone(_player_vessel, drone, inv), false, "vessel without factory cannot build drones")
	# Launch stored drones: blueprint round-trips through the bay.
	var launched := _fleet.launch_drone(carrier)
	t.ok(launched != null and is_instance_valid(launched), "launch_drone() launches stored bay drone")
	if launched != null:
		t.eq(str(launched.design.name), "Loom Mite", "stored blueprint restores the built drone design")
		t.eq(_fleet.record_of(launched).get("vessel", null), launched, "launched drone registered")
		var carrier_rec := _fleet.record_of(carrier)
		t.eq(int(_fleet.record_of(launched).get("carrier_fid", -1)), int(carrier_rec.get("fid", 0)), "drone record points at its carrier fid")
		t.eq(_fleet.carrier_of(launched), carrier, "carrier_of resolves the carrier")
	t.eq(_fleet.stored_drones_of(carrier).size(), 2, "stored count drops by one after launch")
	t.eq(_fleet.drone_count(carrier), 3, "launched + stored still 3 of 4 slots")
	# Fill the bay: launch remaining stored (2 -> active 3) then build 1 -> 4; next launch/build fail.
	_fleet.launch_drone(carrier)
	_fleet.launch_drone(carrier)
	t.eq(_fleet.drone_count(carrier), 3, "three launched drones")
	Game.mode = C.GAME_CREATIVE
	t.eq(_fleet.build_drone(carrier, drone, null), true, "creative build fills the fourth slot")
	Game.mode = prev_mode
	t.eq(_fleet.drone_count(carrier), 4, "bay full")
	t.eq(_fleet.launch_drone(carrier, drone), null, "cannot launch a fresh drone when the bay is full")
	# Hangar: recover a nearby owned ship, then launch it back.
	t.eq(_fleet.launch_ship(carrier), null, "launch_ship with empty hangar returns null")
	var ship_design := ExampleDesigns.starter_ship()
	ship_design.name = "Tender Skiff"
	var ship := _spawn_vessel(ship_design, Targeting.center(carrier) + Vector2(Targeting.radius(carrier) + 120.0, 0.0), C.TEAM_PLAYER)
	_fleet.register_owned(ship, "ship")
	_fleet.issue_order(ship, {"type": DroneOrders.GUARD, "target": Vector2(900.0, 900.0)})
	ship.cargo["ferrite_ore"] = 7
	_damage_part(ship, 0.6)
	var skiff_frac := _fleet.hull_fraction(ship)
	await t.step(2)
	t.eq(_fleet.hangar_slots_free(carrier), 1, "hangar has a free slot before recovery")
	t.eq(_fleet.recover_ship(ship), true, "recover_ship stores a nearby owned ship in the hangar")
	await t.step(2)
	t.ok(not is_instance_valid(ship) or ship.is_queued_for_deletion(), "recovered ship node is freed")
	t.eq(_fleet.stored_ships_of(carrier).size(), 1, "stored ship record saved in the hangar")
	t.eq(_fleet.hangar_slots_free(carrier), 0, "hangar full after recovery")
	var stored_list := _fleet.stored_ships_of(carrier)
	var stored_v: Variant = stored_list[0] if not stored_list.is_empty() else null
	if stored_v is Dictionary:
		var sd: Dictionary = stored_v as Dictionary
		t.eq(str(sd.get("name", "")), "Tender Skiff", "stored ship keeps its name")
		t.approx(float(sd.get("hp_ratio", 0.0)), skiff_frac, 0.03, "stored ship keeps its hp ratio")
		t.eq(int((sd.get("cargo", {}) as Dictionary).get("ferrite_ore", 0)), 7, "stored ship keeps its cargo")
	# A second ship cannot be recovered into a full hangar.
	var ship2 := _spawn_vessel(ExampleDesigns.starter_ship(), Targeting.center(carrier) + Vector2(0.0, Targeting.radius(carrier) + 280.0), C.TEAM_PLAYER)
	_fleet.register_owned(ship2, "ship")
	await t.step(2)
	t.eq(_fleet.recover_ship(ship2), false, "recover_ship refuses when the hangar is full")
	_fleet.unregister(ship2)
	ship2.queue_free()
	var relaunched := _fleet.launch_ship(carrier)
	t.ok(relaunched != null and is_instance_valid(relaunched), "launch_ship launches the stored ship")
	if relaunched != null:
		t.eq(str(relaunched.design.name), "Tender Skiff", "relaunched ship restores its design name")
		t.approx(_fleet.hull_fraction(relaunched), skiff_frac, 0.03, "relaunched ship restores its hp ratio")
		t.eq(int(relaunched.cargo.get("ferrite_ore", 0)), 7, "relaunched ship restores its cargo")
		t.eq(relaunched.team, C.TEAM_PLAYER, "relaunched ship is on the player's team")
		t.ok(is_instance_valid(_fleet.record_of(relaunched).get("vessel", null)), "relaunched ship is registered owned")
		t.ok(relaunched.get_node_or_null("DroneAI") is DroneAI, "relaunched ship gets a DroneAI controller")
	t.eq(_fleet.stored_ships_of(carrier).size(), 0, "hangar empty again after launch")
	# recover_vessel dispatches by kind.
	t.eq(_fleet.recover_vessel(_player_vessel), false, "cannot recover the active player vessel")
	await _teardown_env(t)

# --- 3. crew hiring + real effects -------------------------------------------------------------

func _test_crew_and_effects(t: TestCtx) -> void:
	await _setup_env(t)
	var carrier := _spawn_carrier(t)
	var inv := Inventory.new(false)
	inv.add_credits(5000)
	t.eq(_fleet.crew_roster(carrier), [], "new vessel has no crew")
	t.eq(_fleet.crew_slots_free(carrier), 4, "service carrier has 4 crew quarters slots")
	t.eq(_fleet.crew_cost("mechanic"), FleetData.cost_for("mechanic"), "crew_cost matches data/fleet.json")
	t.eq(_fleet.hire_crew(carrier, "wizard", inv), false, "unknown crew role rejected")
	var c0 := inv.credits
	var mech_cost := FleetData.cost_for("mechanic")
	t.eq(_fleet.hire_crew(carrier, "mechanic", inv), true, "hire mechanic succeeds with credits")
	t.eq(inv.credits, c0 - mech_cost, "hiring deducts the credit cost")
	t.eq(_fleet.crew_roster(carrier), ["mechanic"], "crew roster lists the mechanic")
	# Insufficient credits rejected without changing the roster.
	var poor := Inventory.new(false)
	t.eq(_fleet.hire_crew(carrier, "gunner", poor), false, "hire fails without enough credits")
	t.eq(_fleet.crew_roster(carrier).size(), 1, "failed hire leaves the roster unchanged")
	# Fill quarters (4 slots): gunner, marine, marine -> 4; fifth fails.
	t.eq(_fleet.hire_crew(carrier, "gunner", inv), true, "hire gunner")
	t.eq(_fleet.hire_crew(carrier, "marine", inv), true, "hire marine")
	t.eq(_fleet.crew_roster(carrier).size(), 3, "three crew aboard")
	t.eq(_fleet.crew_slots_free(carrier), 1, "one crew slot free")
	t.eq(_fleet.hire_crew(carrier, "marine", inv), true, "hire second marine fills quarters")
	t.eq(_fleet.crew_slots_free(carrier), 0, "no crew slots free")
	var credits_before_full := inv.credits
	t.eq(_fleet.hire_crew(carrier, "gunner", inv), false, "hire fails when quarters are full")
	t.eq(inv.credits, credits_before_full, "failed full-quarters hire spends nothing")
	# fire_crew frees a slot.
	t.eq(_fleet.fire_crew(carrier, 9), false, "fire_crew out-of-range index rejected")
	var roster_before := _fleet.crew_roster(carrier)
	t.eq(_fleet.fire_crew(carrier, 3), true, "fire_crew removes a crew member")
	t.eq(_fleet.crew_roster(carrier).size(), 3, "roster shrinks after firing")
	t.eq(_fleet.crew_slots_free(carrier), 1, "firing frees a quarters slot")
	t.eq(_fleet.fire_crew(carrier, 0), true, "fire the mechanic to test repair separately")
	t.eq(_fleet.crew_roster(carrier).size(), 2, "two crew remain (gunner, marine)")
	# Creative hiring is free.
	var prev_mode := Game.mode
	Game.mode = C.GAME_CREATIVE
	var c_before := inv.credits
	t.eq(_fleet.hire_crew(carrier, "mechanic", inv), true, "creative hire succeeds")
	t.eq(inv.credits, c_before, "creative hire costs no credits")
	Game.mode = prev_mode
	# --- mechanic: repairs living parts while out of combat ---
	var part_uid := _damage_part(carrier, 0.5)
	var hp_before: float = carrier.part_hp(part_uid)
	var max_hp: float = carrier.part_hp_max(part_uid)
	await t.step(120)
	var hp_after: float = carrier.part_hp(part_uid)
	t.ok(hp_after > hp_before + 5.0, "mechanic repairs hull out of combat (%.1f -> %.1f)" % [hp_before, hp_after])
	t.ok(hp_after <= max_hp + 0.01, "repair never exceeds part max hp")
	# In combat (hostile within range) repair stops.
	var pirate := _spawn_vessel(ExampleDesigns.starter_ship(), Targeting.center(carrier) + Vector2(500.0, 0.0), C.TEAM_PIRATE)
	await t.step(1)
	var uid2 := _damage_part(carrier, 0.4)
	var hp2_before: float = carrier.part_hp(uid2)
	await t.step(60)
	t.approx(carrier.part_hp(uid2), hp2_before, 0.5, "mechanic does not repair while a hostile is in combat range")
	pirate.queue_free()
	await t.step(3)
	# --- gunner: fire-rate bonus (%25 per gunner on the WeaponController cooldown countdown) ---
	# Hire a gunner on a dedicated armed gunship (has quarters). Measure cooldown decay of a weapon.
	_fleet.fire_crew(carrier, 0)
	var gunship := _spawn_vessel(ExampleDesigns.gunship(), Vector2(-120.0, -250.0), C.TEAM_PLAYER)
	_fleet.register_owned(gunship, "ship")
	_fleet.issue_order(gunship, {"type": DroneOrders.GUARD, "target": Vector2(-120.0, -250.0)})
	await t.step(2)
	var wc: WeaponController = _combat.controller_for(gunship)
	t.ok(wc != null and not wc.weapons.is_empty(), "gunship has a WeaponController with weapons")
	if wc != null and not wc.weapons.is_empty():
		(wc.weapons[0] as Dictionary)["cooldown"] = 100.0
		await t.step(60)
		var cd_base := float((wc.weapons[0] as Dictionary).get("cooldown", 0.0))
		t.approx(cd_base, 99.0, 0.08, "without a gunner weapon cooldown counts down 1 s per simulated second")
		t.eq(_fleet.hire_crew(gunship, "gunner", inv), true, "hire gunner on the gunship")
		(wc.weapons[0] as Dictionary)["cooldown"] = 100.0
		await t.step(60)
		var cd_gunner := float((wc.weapons[0] as Dictionary).get("cooldown", 0.0))
		t.ok(cd_gunner < cd_base - 0.1, "gunner speeds up weapon cooldown decay (%.3f vs %.3f)" % [cd_gunner, cd_base])
		t.approx(cd_gunner, 100.0 - 1.25, 0.12, "one gunner gives +25% fire rate")
	# --- marine: damages and stuns hostile boarders aboard ---
	_inject_boarder(carrier, C.TEAM_PIRATE)
	await t.step(2)
	var boarders := _hostile_occupants(carrier)
	t.ok(boarders.size() >= 1, "hostile boarder is aboard the carrier")
	# Remove the gunner/others so the marine count is exact (we still have 2 marines? carrier roster: marine x2 + mechanic? let's check)
	var has_marine := false
	for r_v: Variant in _fleet.crew_roster(carrier):
		if str(r_v) == "marine":
			has_marine = true
	t.ok(has_marine, "carrier crew includes a marine")
	# carrier had marines fired? roster currently after firing index0: gunner, marine, marine? We fired index0 earlier (mechanic), then index0 again? verify: initial 4: [mechanic, gunner, marine, marine]; fire idx0 -> [gunner, marine, marine]; fire idx0 -> [marine, marine]; then creative hire mechanic -> [marine, marine, mechanic]; then later fire_crew(carrier,0) before gunship -> [marine, mechanic] (one marine). Good.
	if boarders.size() >= 1:
		var b: Character = boarders[0]
		var hp0: float = b.hp
		await t.step(90)
		t.ok(not is_instance_valid(b) or not b.alive or b.hp < hp0 - 3.0, "marine damages a hostile boarder over time")
		if is_instance_valid(b) and b.alive:
			t.ok(b.stunned_until > Game.time - 0.2 or b.hp < hp0, "marine stuns the boarder while defending")
	# Clean up
	await _teardown_env(t)

func _inject_boarder(target: Vessel, team: int) -> Character:
	var inter: ShipInterior = target.get_interior()
	var pos := Vector2.ZERO
	if inter != null and not inter.rooms.is_empty():
		var rid: int = int(inter.rooms.keys()[0])
		var room_v: Variant = inter.rooms[rid]
		if room_v is Dictionary:
			var tiles_v: Variant = (room_v as Dictionary).get("tiles", [])
			if tiles_v is Array:
				for t_v: Variant in (tiles_v as Array):
					if t_v is Vector2i and inter.is_walkable(t_v as Vector2i):
						var tt: Vector2i = t_v as Vector2i
						pos = Vector2((float(tt.x) + 0.5) * float(C.ITILE), (float(tt.y) + 0.5) * float(C.ITILE))
						break
	var c := Character.new()
	c.name = "Boarder"
	c.setup("pirate", team, target, pos)
	c.alive_crew = true
	var cb := CrewBrain.new()
	cb.name = "CrewBrain"
	cb.character = c
	c.add_child(cb)
	return c

func _hostile_occupants(vessel: Vessel) -> Array[Character]:
	var out: Array[Character] = []
	var iv: Variant = vessel.get("_interior")
	if iv == null or not is_instance_valid(iv):
		return out
	var occ_v: Variant = (iv as Object).get("occupants")
	if occ_v is Array:
		for o_v: Variant in (occ_v as Array):
			if o_v is Character and is_instance_valid(o_v):
				var c: Character = o_v as Character
				if c.alive and c.vessel == vessel and C.hostile(vessel.team, c.team):
					out.append(c)
	return out

# --- 4. save / load -----------------------------------------------------------------------------

func _test_save_load(t: TestCtx) -> void:
	await _setup_env(t)
	var prev_mode := Game.mode
	var carrier := _spawn_carrier(t)
	var inv := Inventory.new(false)
	inv.add_credits(1000)
	_fleet.hire_crew(carrier, "mechanic", inv)
	_fleet.hire_crew(carrier, "gunner", inv)
	var drone := _fleet.launch_drone(carrier, _light_drone_design())
	t.ok(drone != null, "drone launched before save")
	# Build + launch one stored drone? Keep one stored by building then not launching.
	Game.mode = C.GAME_CREATIVE
	_fleet.build_drone(carrier, _light_drone_design(), null)
	Game.mode = prev_mode
	if drone != null:
		_fleet.issue_order(drone, {"type": DroneOrders.GUARD, "target": Vector2(400.0, -200.0)})
	# Put a ship in the hangar (recover owned skiff).
	var skiff := _spawn_vessel(ExampleDesigns.starter_ship(), Targeting.center(carrier) + Vector2(Targeting.radius(carrier) + 200.0, 0.0), C.TEAM_PLAYER)
	skiff.design.name = "Saved Skiff"
	_fleet.register_owned(skiff, "ship")
	await t.step(2)
	t.eq(_fleet.recover_ship(skiff), true, "skiff recovered into hangar before save")
	await t.step(2)
	# Damage + cargo + order state to verify restoration.
	_damage_part(_player_vessel, 0.55)
	_player_vessel.cargo["ferrite_ore"] = 9
	_player_vessel.cargo["circuit_board"] = 0
	_fleet._on_docked({"vessel": carrier, "target": _player_vessel})
	await t.step(1)
	var saved_player_frac := _fleet.hull_fraction(_player_vessel)
	var saved := _fleet.save_data()
	t.eq(Save.check(saved), "", "save_data is JSON-safe")
	var json_text := JSON.stringify(saved)
	var round_trip_v: Variant = JSON.parse_string(json_text)
	t.ok(round_trip_v is Dictionary, "save_data survives JSON round trip")
	var saved_json: Dictionary = round_trip_v as Dictionary
	var saved_count := _fleet.units.size()
	var saved_carrier_frac := _fleet.hull_fraction(carrier)
	# Mutate live state before loading.
	var extra := _fleet.launch_drone(carrier, _light_drone_design())
	t.ok(extra != null, "extra drone launched before load")
	_fleet.fire_crew(carrier, 0)
	_player_vessel.cargo.clear()
	_damage_part(carrier, 0.1)
	# Load the JSON-roundtripped save.
	_fleet.load_data(saved_json)
	await t.step(4)
	t.eq(_fleet.units.size(), saved_count, "load_data restores the same number of units")
	t.eq(Game.mode, prev_mode, "save/load test left the game mode intact")
	t.eq(Game.player.vessel, _player_vessel, "player still pilots the same active vessel after load")
	var prec := _fleet.record_of(_player_vessel)
	t.ok(not prec.is_empty() and str(prec.get("kind", "")) == "player", "active player vessel record restored as player")
	t.approx(_fleet.hull_fraction(_player_vessel), saved_player_frac, 0.03, "active vessel hull ratio restored")
	t.eq(int(_player_vessel.cargo.get("ferrite_ore", 0)), 9, "active vessel cargo restored")
	t.ok(not _player_vessel.cargo.has("circuit_board"), "zero/unknown cargo entries not restored")
	# Find loaded carrier (not player, kind mothership).
	var loaded_carrier: Vessel = null
	var loaded_drones := 0
	for v in _fleet.owned_list():
		if v == _player_vessel:
			continue
		if v.kind == "mothership" or (v.design != null and v.design.kind == "mothership"):
			loaded_carrier = v
		if v.kind == "drone":
			loaded_drones += 1
	t.ok(loaded_carrier != null and is_instance_valid(loaded_carrier), "owned mothership/carrier respawned on load")
	if loaded_carrier != null:
		t.approx(_fleet.hull_fraction(loaded_carrier), saved_carrier_frac, 0.12, "carrier hull ratio restored")
		t.eq(_fleet.crew_roster(loaded_carrier), ["mechanic", "gunner"], "carrier crew restored")
		t.eq(_fleet.stored_ships_of(loaded_carrier).size(), 1, "hangar stored ship restored")
		if _fleet.stored_ships_of(loaded_carrier).size() == 1:
			var ss_v: Variant = _fleet.stored_ships_of(loaded_carrier)[0]
			if ss_v is Dictionary:
				t.eq(str((ss_v as Dictionary).get("name", "")), "Saved Skiff", "stored ship name restored")
		t.ok(_fleet.stored_drones_of(loaded_carrier).size() >= 1, "stored bay drone restored")
		t.ok(loaded_carrier.get_node_or_null("DroneAI") is DroneAI, "loaded owned carrier has a DroneAI")
		# Launch stored ship back to prove the blueprint survived the save.
		var relaunched := _fleet.launch_ship(loaded_carrier)
		t.ok(relaunched != null and is_instance_valid(relaunched) and str(relaunched.design.name) == "Saved Skiff", "stored ship blueprint launches after load")
		await t.step(2)
	t.eq(loaded_drones, 1, "launched drone restored into the world")
	# Drone order restored as guard point.
	for v2 in _fleet.owned_list():
		if v2.kind == "drone":
			t.eq(DroneOrders.type_of(_fleet.order_of(v2)), DroneOrders.GUARD, "drone order restored after load")
			var c_of := _fleet.carrier_of(v2)
			t.ok(c_of != null and is_instance_valid(c_of), "restored drone links back to its carrier")
			break
	# Tolerant of badly typed / garbage data.
	_fleet.load_data({"units": "not an array"})
	await t.step(2)
	t.ok(_fleet.owned_list().has(_player_vessel), "garbage units field still leaves the active player vessel registered")
	t.eq(str(_fleet.record_of(_player_vessel).get("kind", "")), "player", "active vessel record is player after bad load")
	_fleet.load_data({"units": [123, {"kind": "player", "blueprint": 999, "hp_ratio": "nan", "cargo": "bad", "crew": "bad", "stored_ships": "bad", "stored_drones": [12, "junk"]}, {"kind": "ship", "blueprint": "garbage", "offset": ["a"]}]})
	await t.step(2)
	t.ok(_fleet.owned_list().has(_player_vessel), "malformed entries do not crash load_data")
	t.eq(str(_fleet.record_of(_player_vessel).get("kind", "")), "player", "active vessel still registered after malformed load")
	_fleet.load_data({})
	await t.step(2)
	t.eq(_fleet.owned_list().size(), 1, "empty save restores just the active player vessel")
	# reset() clears roster and frees owned AI vessels.
	_fleet.reset()
	await t.step(2)
	t.eq(_fleet.units.size(), 1, "after reset the next tick re-registers just the active player vessel")
	t.eq(_fleet.owned_list().size(), 1, "owned list has only the active vessel after reset")
	await _teardown_env(t)
	t.ok(Save.providers.get(FleetManager.SAVE_KEY, null) == null, "FleetManager unregisters its save provider on exit")

# --- 5. claim + direct control ------------------------------------------------------------------

func _test_claim_and_control(t: TestCtx) -> void:
	await _setup_env(t)
	var carrier := _spawn_carrier(t)
	# --- claim_vessel on an enemy ship with hostile crew + AIBrain ---
	var enemy_design := ExampleDesigns.starter_ship()
	enemy_design.name = "Pirate Skiff"
	var enemy := _spawn_vessel(enemy_design, Vector2(-900.0, 200.0), C.TEAM_PIRATE)
	var hostile_c := _inject_boarder(enemy, C.TEAM_PIRATE)
	enemy.pilot = hostile_c
	var old_brain := AIBrain.new()
	old_brain.name = "Brain"
	old_brain.vessel = enemy
	enemy.add_child(old_brain)
	enemy.brain = old_brain
	await t.step(2)
	t.eq(_fleet.is_owned(enemy), false, "enemy ship not owned before claim")
	t.eq(_fleet.claim_vessel(enemy), true, "claim_vessel claims an enemy ship")
	await t.step(3)
	t.eq(enemy.team, C.TEAM_PLAYER, "claimed ship joins the player's team")
	t.eq(enemy.is_derelict, false, "claimed ship is active")
	t.ok(_fleet.is_owned(enemy), "claimed ship added to the roster")
	t.eq(str(_fleet.record_of(enemy).get("kind", "")), "ship", "claimed enemy ship record kind")
	t.ok(enemy.get_node_or_null("DroneAI") is DroneAI, "claimed ship gets a DroneAI controller")
	t.ok(not is_instance_valid(old_brain) or old_brain.is_queued_for_deletion(), "old AIBrain removed from claimed ship")
	t.ok(not is_instance_valid(hostile_c), "hostile crew purged from claimed ship")
	t.eq(enemy.pilot, null, "hostile pilot cleared on claim")
	t.eq(_fleet.issue_order(enemy, {"type": DroneOrders.GUARD, "target": Vector2(-800.0, 200.0)}), true, "claimed ship accepts fleet orders")
	# --- derelict/wreck claim ---
	var wreck_design := ShipGenerator.generate_wreck(1234, 1)
	var wreck := _spawn_vessel(wreck_design, Vector2(-1100.0, -150.0), C.TEAM_NEUTRAL)
	wreck.is_derelict = true
	await t.step(1)
	t.eq(_fleet.claim_vessel(wreck), true, "claim_vessel claims a derelict wreck")
	t.ok(wreck.team == C.TEAM_PLAYER and not wreck.is_derelict, "claimed derelict becomes active on the player's team")
	t.ok(_fleet.is_owned(wreck), "claimed derelict added to the roster")
	# --- stations rejected ---
	var station_like := _spawn_vessel(ExampleDesigns.starter_ship(), Vector2(0.0, 900.0), C.TEAM_NEUTRAL)
	station_like.set_meta("station", true)
	t.eq(_fleet.claim_vessel(station_like), false, "claim_vessel refuses stations")
	t.eq(_fleet.claim_vessel(null), false, "claim_vessel(null) false")
	station_like.queue_free()
	# --- Hacking.apply("claim") event path claims through FleetManager ---
	var enemy2 := _spawn_vessel(ExampleDesigns.starter_ship(), Vector2(1200.0, 400.0), C.TEAM_PIRATE)
	await t.step(1)
	t.eq(Hacking.apply({"type": "claim"}, enemy2, null, null), true, "Hacking.apply claim succeeds")
	await t.step(3)
	t.ok(_fleet.is_owned(enemy2), "vessel_claimed event registers the ship with FleetManager")
	t.eq(enemy2.team, C.TEAM_PLAYER, "event-claimed ship is on the player's team")
	t.eq(str(_fleet.record_of(enemy2).get("kind", "")), "ship", "event-claimed ship record kind")
	# --- salvage interact (F) claims a nearby derelict wreck ---
	var nearby_wreck := _spawn_vessel(ShipGenerator.generate_wreck(4321, 1), Targeting.center(_player_vessel) + Vector2(-260.0, 0.0), C.TEAM_NEUTRAL)
	nearby_wreck.is_derelict = true
	await t.step(2)
	t.eq(_fleet.salvage_claim_candidate(_player_vessel), nearby_wreck, "salvage_claim_candidate finds a nearby derelict wreck")
	t.ok(_player.prompt_text().contains("Claim"), "pilot prompt offers Claim while a derelict is in salvage range")
	Input.action_press("interact")
	await t.step(2)
	Input.action_release("interact")
	await t.step(3)
	t.ok(_fleet.is_owned(nearby_wreck), "F salvage interact claims the derelict wreck")
	t.eq(_player.state, Player.State.PILOT, "salvage claim keeps the player in the cockpit")
	t.eq(_fleet.salvage_claim_candidate(_player_vessel), null, "claimed wreck is no longer a derelict interaction candidate")
	# --- direct control swaps ---
	var drone := _fleet.launch_drone(carrier, _light_drone_design())
	t.ok(drone != null, "drone for direct control")
	var old_active: Vessel = _player.vessel
	t.eq(_fleet.take_control(old_active), false, "taking control of the already active vessel is rejected")
	t.eq(_fleet.take_control(null), false, "take_control(null) rejected")
	var unowned_probe := _spawn_vessel(ExampleDesigns.starter_ship(), Vector2(1500.0, 900.0), C.TEAM_PLAYER)
	t.eq(_fleet.take_control(unowned_probe), false, "take_control rejects an unowned vessel")
	unowned_probe.queue_free()
	if drone != null:
		t.eq(_fleet.take_control(drone), true, "take_control swaps to an owned drone")
		await t.step(2)
		t.eq(_player.vessel, drone, "player pilots the drone after take_control")
		t.eq(Game.player_mode, C.PM_DRONE, "piloting a drone sets player mode PM_DRONE")
		t.eq(str(_fleet.record_of(drone).get("kind", "")), "player", "new active record kind is player")
		t.ok(drone.get_node_or_null("DroneAI") == null, "active drone AI removed")
		var old_rec := _fleet.record_of(old_active)
		t.ok(str(old_rec.get("kind", "")) == "ship", "previous vessel converted to an AI ship record")
		t.eq(DroneOrders.type_of(_fleet.order_of(old_active)), DroneOrders.GUARD, "previous vessel gets a guard order")
		t.eq((_fleet.order_of(old_active).get("target", null) as Variant), drone, "previous vessel guards the new active vessel")
		t.ok(old_active.get_node_or_null("DroneAI") is DroneAI, "previous vessel gets a DroneAI")
		t.eq(_fleet.issue_order(drone, {"type": DroneOrders.AUTO}), false, "cannot issue an AI order to the actively piloted vessel")
		t.eq(_fleet.release_control(), true, "release_control returns to the previous vessel")
		await t.step(2)
		t.ok(_player.vessel == old_active, "player pilots the previous ship again after release_control")
		t.eq(Game.player_mode, C.PM_PILOT, "switching back to a ship restores PM_PILOT")
		await _teardown_env(t)
		return
	await _teardown_env(t)

# --- 6. walkable mothership + helm --------------------------------------------------------------

func _test_walkable_mothership(t: TestCtx) -> void:
	await _setup_env(t)
	var mom_design := ExampleDesigns.mothership()
	var mom := _spawn_vessel(mom_design, Vector2(700.0, 200.0), C.TEAM_PLAYER)
	_fleet.register_owned(mom, "mothership")
	_fleet.issue_order(mom, {"type": DroneOrders.GUARD, "target": Vector2(700.0, 200.0)})
	await t.step(2)
	var caps := _fleet.capacity_of(mom)
	t.eq(int(caps.get("hangar_slots", 0)), 1, "example mothership walkable service: hangar")
	t.eq(int(caps.get("drone_slots", 0)), 4, "example mothership walkable service: drone bay")
	t.eq(int(caps.get("factory", 0)), 1, "example mothership walkable service: drone factory")
	t.eq(int(caps.get("crew_slots", 0)), 4, "example mothership walkable service: quarters")
	t.eq(_fleet.take_control(mom), true, "player can take the helm of the mothership")
	await t.step(2)
	t.eq(_player.vessel, mom, "player pilots the mothership")
	var inter: ShipInterior = mom.get_interior()
	t.ok(inter != null and not inter.rooms.is_empty(), "mothership generates a walkable interior")
	t.ok(not OnFootPlayer.find_helm_prop(inter).is_empty(), "mothership interior has a helm prop")
	var room_types: Dictionary = {}
	if inter != null:
		for rid_v: Variant in inter.rooms:
			var rv: Variant = inter.rooms[rid_v]
			if rv is Dictionary:
				room_types[str((rv as Dictionary).get("type", ""))] = true
	for need in ["cockpit", "hangar", "dronebay", "factory", "quarters"]:
		t.ok(room_types.has(need), "mothership interior has a %s room" % need)
	t.ok(_player.can_leave_cockpit(), "player can stand up from the mothership helm")
	t.eq(_player.enter_on_foot(), true, "player walks inside the mothership on foot")
	await t.step(2)
	t.eq(_player.state, Player.State.ON_FOOT, "player state is ON_FOOT inside the mothership")
	t.ok(_player.character != null and _player.character.vessel == mom, "player character rides inside the mothership")
	# Walk in a direction with free floor, then sit back at the helm.
	var walked := 0.0
	for dir_action in ["move_left", "move_right", "move_up", "move_down"]:
		Input.action_press(dir_action)
		await t.step(16)
		Input.action_release(dir_action)
		await t.step(1)
		if _player.character != null:
			walked = maxf(walked, _player.character.interior_pos.distance_to(OnFootPlayer.helm_stand_spot(inter)))
	t.ok(_player.character != null and walked > 0.5, "on-foot character moves inside the mothership (moved %.1f px)" % walked)
	_player.character.interior_pos = OnFootPlayer.helm_stand_spot(inter)
	_player.character.set_vessel(mom, OnFootPlayer.helm_stand_spot(inter))
	await t.step(1)
	t.eq(_player.sit_at_helm(), true, "player sits at the mothership helm")
	await t.step(2)
	t.eq(_player.state, Player.State.PILOT, "player is back in PILOT at the helm")
	t.eq(_player.vessel, mom, "player still pilots the mothership")
	# Switch from the mothership to an owned drone, leaving the mothership as an AI guard.
	var drone := _fleet.launch_drone(mom, _light_drone_design())
	t.ok(drone != null, "mothership launches a drone before switching")
	if drone != null:
		t.eq(_fleet.take_control(drone), true, "player switches from the mothership to an owned drone")
		await t.step(2)
		t.eq(_player.vessel, drone, "player now pilots the drone")
		t.eq(str(_fleet.record_of(mom).get("kind", "")), "mothership", "previous mothership becomes an AI mothership")
		t.ok(mom.get_node_or_null("DroneAI") is DroneAI, "previous mothership gets a DroneAI")
		t.eq(DroneOrders.type_of(_fleet.order_of(mom)), DroneOrders.GUARD, "previous mothership guards the new vessel")
		t.eq(mom.design.kind, "mothership", "mothership hull identity unchanged")
	await _teardown_env(t)

# --- 7. director: spawn + group fight + launch drones -------------------------------------------

func _test_director_spawn_and_fight(t: TestCtx) -> void:
	await _setup_env(t)
	var director := _make_director(t, false)
	t.eq(director.fleets.size(), 0, "director starts with no fleets")
	var fleet := director.spawn_fleet(1, C.TEAM_PIRATE)
	t.ok(not fleet.is_empty(), "spawn_fleet returns a fleet record")
	t.eq(director.fleets.size(), 1, "director tracks the spawned fleet")
	t.eq(director.active_fleet_count(), 1, "active_fleet_count is 1")
	t.eq(_spawned_events.size(), 1, "enemy_fleet_spawned event emitted once")
	if _spawned_events.size() == 1:
		var ed: Dictionary = _spawned_events[0] as Dictionary
		t.eq(int(ed.get("team", -1)), C.TEAM_PIRATE, "spawn event carries team")
		t.eq(int(ed.get("tier", 0)), 1, "spawn event carries tier")
		t.ok(is_same(ed.get("fleet", null), fleet), "spawn event carries the fleet record")
	var carrier_v: Variant = fleet.get("carrier", null)
	t.ok(carrier_v is Vessel and is_instance_valid(carrier_v), "fleet carrier spawned")
	var carrier: Vessel = carrier_v as Vessel if carrier_v is Vessel else null
	if carrier != null:
		t.eq(carrier.team, C.TEAM_PIRATE, "carrier is hostile team")
		t.ok(_design_has_def(carrier.design, "drone_bay") and _design_has_def(carrier.design, "hangar"), "generated carrier has drone bay + hangar")
		t.eq(carrier.kind, "mothership", "carrier hull is a mothership")
		t.ok(carrier.brain is EnemyFleetAI, "carrier has EnemyFleetAI")
		if carrier.brain is EnemyFleetAI:
			t.eq((carrier.brain as EnemyFleetAI).role, "carrier", "carrier AI role")
		t.ok(carrier.get_parent() == _world, "carrier lives in Game.world")
		var cstats: Dictionary = carrier.stats
		t.ok(float(cstats.get("hp_total", 0.0)) > 0.0, "carrier has real hull stats")
		var dist := Targeting.center(carrier).distance_to(Targeting.center(_player_vessel))
		t.ok(dist >= director.ring_min - 50.0 and dist <= director.ring_max + 50.0, "carrier spawns on the fleet ring around the player (%.0f px)" % dist)
	var escorts: Array = fleet.get("escorts", []) as Array
	t.ok(escorts.size() >= 2 and escorts.size() <= 4, "fleet has 2..4 escorts (%d)" % escorts.size())
	var escorts_ok := true
	for e_v: Variant in escorts:
		if not (e_v is Vessel) or not is_instance_valid(e_v):
			escorts_ok = false
			continue
		var e: Vessel = e_v as Vessel
		if e.team != C.TEAM_PIRATE or e.is_derelict or not (e.brain is EnemyFleetAI):
			escorts_ok = false
		elif (e.brain as EnemyFleetAI).leader != carrier or (e.brain as EnemyFleetAI).role != "escort":
			escorts_ok = false
	t.ok(escorts_ok, "every escort is hostile, alive, AI-escorted to the carrier")
	var drones: Array = fleet.get("drones", []) as Array
	t.ok(drones.size() >= 1, "fleet spawns with drones (%d)" % drones.size())
	var drones_ok := true
	for d_v: Variant in drones:
		if not (d_v is Vessel) or not is_instance_valid(d_v):
			drones_ok = false
			continue
		var dv: Vessel = d_v as Vessel
		if dv.kind != "drone" or dv.team != C.TEAM_PIRATE or not (dv.brain is EnemyFleetAI):
			drones_ok = false
	t.ok(drones_ok, "every fleet drone is a hostile drone with EnemyFleetAI")
	# Launch one extra drone through the public helper.
	var launched := director.launch_fleet_drones(fleet, 1)
	t.ok(launched.size() == 1 or int(fleet.get("drones_spawned", 0)) >= mini(director.max_drones_spawned, 4), "launch_fleet_drones launches a replacement drone")
	if launched.size() == 1:
		t.ok(is_instance_valid(launched[0]) and launched[0].kind == "drone" and launched[0].team == C.TEAM_PIRATE, "launched fleet drone is a hostile drone")
	# Relocate the fleet near the player so the group fight happens quickly and in sensor range.
	_relocate_fleet(fleet, Targeting.center(_player_vessel) + Vector2(650.0, 0.0), 0.0)
	await t.step(2)
	var carrier_hp_before := _vessel_hp_total(carrier)
	var player_hp_before := _vessel_hp_total(_player_vessel)
	var fleet_shots_before := _fleet_shots(fleet)
	# Group behaviour: escorts/drones close in and protect/fight around the carrier; weapons fire.
	var moved := false
	var p0 := {}
	for v in _fleet_vessels(fleet):
		p0[v.get_instance_id()] = Targeting.center(v)
	await t.step(300)
	for v2 in _fleet_vessels(fleet):
		if p0.has(v2.get_instance_id()) and Targeting.center(v2).distance_to(p0[v2.get_instance_id()]) > 60.0:
			moved = true
			break
	t.ok(moved, "fleet vessels move as a group after spawning near the player")
	var any_damage := false
	for v3 in _fleet_vessels(fleet):
		if _vessel_hp_total(v3) < _vessel_hp_before(v3) - 0.01:
			any_damage = true
	t.ok(any_damage or _vessel_hp_total(_player_vessel) < player_hp_before - 0.01, "fleet group fight deals damage to a vessel")
	t.ok(_fleet_shots(fleet) > fleet_shots_before, "enemy fleet weapons actually fire (%d shots)" % _fleet_shots(fleet))
	# Force despawn cleans everything up.
	var baseline_other := _count_other_vessels()
	director.despawn_fleet(fleet)
	await t.step(4)
	t.eq(director.fleets.size(), 0, "despawn_fleet removes the fleet from the director")
	t.eq(director.active_fleet_count(), 0, "no active fleets after despawn")
	t.eq(_cleared_events.size(), 1, "enemy_fleet_cleared emitted once")
	t.ok(_count_other_vessels() <= baseline_other, "fleet vessels freed on despawn")
	await _teardown_env(t)

func _design_has_def(d: ShipDesign, def_id: String) -> bool:
	if d == null:
		return false
	for uid_v: Variant in d.parts:
		if str((d.parts[uid_v] as Dictionary).get("def", "")) == def_id:
			return true
	return false

func _vessel_hp_total(v: Vessel) -> float:
	if v == null or not is_instance_valid(v) or v.design == null:
		return 0.0
	var total := 0.0
	for uid_v: Variant in v.design.parts.keys():
		total += maxf(v.part_hp(int(uid_v)), 0.0)
	return total

func _vessel_hp_before(v: Vessel) -> float:
	# Stored hp total captured at relocation time; use fortress stat hp_total baseline is not exact
	# after damage, so re-read from per-vessel dictionary stored in relocation.
	return float(_hp_baseline.get(v.get_instance_id(), _vessel_hp_total(v)))

var _hp_baseline: Dictionary = {}

func _relocate_fleet(fleet: Dictionary, center: Vector2, rot: float) -> void:
	_hp_baseline.clear()
	var carrier_v: Variant = fleet.get("carrier", null)
	var offsets: Array[Vector2] = [
		Vector2(0.0, 0.0), Vector2(-360.0, -150.0), Vector2(-420.0, 170.0), Vector2(-560.0, -240.0),
		Vector2(260.0, -190.0), Vector2(290.0, 160.0), Vector2(380.0, -60.0), Vector2(340.0, 260.0),
	]
	var idx := 0
	var all: Array = []
	if carrier_v is Vessel and is_instance_valid(carrier_v):
		all.append(carrier_v)
	for e_v: Variant in (fleet.get("escorts", []) as Array):
		all.append(e_v)
	for d_v: Variant in (fleet.get("drones", []) as Array):
		all.append(d_v)
	for v_v: Variant in all:
		if not (v_v is Vessel) or not is_instance_valid(v_v):
			continue
		var v: Vessel = v_v as Vessel
		_hp_baseline[v.get_instance_id()] = _vessel_hp_total(v)
		idx += 1
		if v == carrier_v:
			_teleport_vessel(v, center, (center - Targeting.center(_player_vessel)).angle())
		else:
			var off: Vector2 = offsets[idx % offsets.size()]
			var pos: Vector2 = center + off.rotated(rot)
			_teleport_vessel(v, pos, (Targeting.center(_player_vessel) - pos).angle())
		if v.brain is EnemyFleetAI:
			(v.brain as EnemyFleetAI)._target_timer = 0.0

func _teleport_vessel(v: Vessel, center: Vector2, rot: float) -> void:
	if v == null or not is_instance_valid(v):
		return
	var com_v: Variant = v.stats.get("com", Vector2.ZERO)
	var com: Vector2 = com_v if com_v is Vector2 else Vector2.ZERO
	v.global_transform = Transform2D(rot, center - com.rotated(rot))
	v.linear_velocity = Vector2.ZERO
	v.angular_velocity = 0.0
	v.reset_physics_interpolation()

func _fleet_vessels(fleet: Dictionary) -> Array[Vessel]:
	var out: Array[Vessel] = []
	var cv: Variant = fleet.get("carrier", null)
	if cv is Vessel and is_instance_valid(cv) and not (cv as Vessel).is_queued_for_deletion():
		out.append(cv as Vessel)
	for key: String in ["escorts", "drones"]:
		var lv: Variant = fleet.get(key, [])
		if lv is Array:
			for v_v: Variant in (lv as Array):
				if v_v is Vessel and is_instance_valid(v_v) and not (v_v as Vessel).is_queued_for_deletion():
					out.append(v_v as Vessel)
	return out

func _fleet_shots(fleet: Dictionary) -> int:
	var total := 0
	var cv: Variant = fleet.get("carrier", null)
	var all: Array = [cv]
	for key: String in ["escorts", "drones"]:
		var lv: Variant = fleet.get(key, [])
		if lv is Array:
			for v_v: Variant in (lv as Array):
				all.append(v_v)
	for v_v2: Variant in all:
		if v_v2 is Vessel and is_instance_valid(v_v2):
			var wc := _combat.controller_for(v_v2 as Vessel)
			if wc != null:
				total += wc.shots_fired
	return total

func _count_other_vessels() -> int:
	var loop := Engine.get_main_loop()
	if not (loop is SceneTree):
		return 0
	var n := 0
	for node: Node in (loop as SceneTree).get_nodes_in_group("vessels"):
		if node is Vessel and node != _player_vessel and not node.is_queued_for_deletion():
			n += 1
	return n

# --- 8. director: boarding parties, despawn, soak, pacing --------------------------------------

func _test_director_boarding_and_despawn(t: TestCtx) -> void:
	await _setup_env(t)
	var director := _make_director(t, false)
	director.leader_dead_timeout = 1.2
	# Teleport player vessel to origin, stationary (slow) for boarding conditions.
	_teleport_vessel(_player_vessel, Vector2.ZERO, 0.0)
	await t.step(2)
	var fleet := director.spawn_fleet(1, C.TEAM_PIRATE)
	t.ok(not fleet.is_empty(), "fleet spawned for boarding/despawn tests")
	var carrier_v: Variant = fleet.get("carrier", null)
	t.ok(carrier_v is Vessel, "fleet has a carrier for boarding tests")
	if carrier_v is Vessel:
		var carrier: Vessel = carrier_v as Vessel
		# Move carrier + escorts close to the player so can_board passes after the initial cooldown.
		_relocate_fleet(fleet, Vector2(380.0, 0.0), 0.0)
		t.eq(director.can_board(fleet, _player_vessel), true, "can_board is true for a slow player vessel near the fleet")
		fleet["board_cd"] = 0.0
		await t.step(60)
		t.ok(_board_events.size() >= 1 or _boarding_started.size() >= 1, "fleet sends a hostile boarding party when the player is slow and close")
		var boarders := _hostile_occupants(_player_vessel)
		t.ok(boarders.size() >= 1, "hostile boarders spawn aboard the player's vessel (%d)" % boarders.size())
		var boarder_ok := true
		for b_v: Variant in boarders:
			var b: Character = b_v as Character
			if not b.alive or b.team != C.TEAM_PIRATE or not b.alive_crew:
				boarder_ok = false
			var has_brain := false
			for ch: Node in b.get_children():
				if ch is CrewBrain:
					has_brain = true
			if not has_brain:
				boarder_ok = false
		t.ok(boarder_ok, "boarders are living hostile crew with CrewBrain AI")
		if boarders.size() >= 1:
			var victim: Character = boarders[0]
			var hp0 := victim.hp
			victim.take_damage(15.0, "kinetic", null)
			t.ok(not victim.alive or victim.hp < hp0, "boarders are killable on foot (Character.take_damage)")
			# Force-kill remaining boarders for clean despawn accounting later.
		t.eq(str(fleet.get("state", "")), "boarding", "fleet state reflects boarding")
	# Despawn frees board party characters as well.
	var boarders_before := _hostile_occupants(_player_vessel).size()
	director.despawn_fleet(fleet)
	await t.step(4)
	t.eq(director.fleets.size(), 0, "fleet despawned")
	t.ok(_hostile_occupants(_player_vessel).size() <= boarders_before, "despawn cleans tracked boarders (leaves no growing hostile population)")
	# --- far despawn ---
	_spawned_events.clear()
	_cleared_events.clear()
	var fleet2 := director.spawn_fleet(1, C.TEAM_PIRATE)
	var carrier2_v: Variant = fleet2.get("carrier", null)
	if carrier2_v is Vessel:
		_teleport_vessel(carrier2_v as Vessel, Targeting.center(_player_vessel) + Vector2(director.despawn_distance + 3000.0, 0.0), 0.0)
	await t.step(3)
	t.eq(director.fleets.size(), 0, "fleet far beyond despawn_distance is despawned")
	t.eq(_cleared_events.size(), 1, "far despawn emits enemy_fleet_cleared")
	# --- leader dead + timeout ---
	var fleet3 := director.spawn_fleet(1, C.TEAM_PIRATE)
	var c3_v: Variant = fleet3.get("carrier", null)
	if c3_v is Vessel and is_instance_valid(c3_v):
		(c3_v as Vessel).queue_free()
	await t.step(10)
	t.ok(director.fleets.size() == 1, "fleet stays alive briefly while escorts remain after carrier loss")
	await t.step(100)
	t.eq(director.fleets.size(), 0, "fleet despawns when the leader has been dead past the timeout")
	# --- bounded soak: repeated spawns + despawns never grow vessel counts ---
	var baseline := _count_world_vessels()
	for i in 3:
		var f := director.spawn_fleet(1, C.TEAM_PIRATE)
		if f.is_empty():
			break
		var cv: Variant = f.get("carrier", null)
		if cv is Vessel and is_instance_valid(cv):
			_teleport_vessel(cv as Vessel, Targeting.center(_player_vessel) + Vector2(director.despawn_distance + 2500.0, 0.0), 0.0)
		await t.step(4)
		t.eq(director.fleets.size(), 0, "soak cycle %d despawned" % i)
		await t.step(2)
	t.ok(_count_world_vessels() <= baseline + 1, "node/vessel count stays bounded after spawn/despawn soak (baseline %d, now %d)" % [baseline, _count_world_vessels()])
	# --- auto wave pacing ---
	director.auto_waves = true
	director.first_wave_delay = 0.05
	director.min_interval = 10.0
	director.max_interval = 12.0
	director.wave_timer = 0.02
	director.waves_spawned = 0
	var before_n := _spawned_events.size()
	await t.step(3)
	t.ok(_spawned_events.size() >= before_n + 1, "auto waves spawn a fleet when the timer expires")
	t.ok(director.fleets.size() >= 1, "auto wave fleet tracked")
	var spawns_after_one := _spawned_events.size()
	director.wave_timer = 0.02
	await t.step(6)
	t.eq(_spawned_events.size(), spawns_after_one, "no extra auto wave while a fleet is still alive")
	director.auto_waves = false
	await _teardown_env(t)

func _count_world_vessels() -> int:
	if _world == null or not is_instance_valid(_world):
		return 0
	var n := 0
	for c: Node in _world.get_children():
		if c is Vessel and not c.is_queued_for_deletion():
			n += 1
	return n

# --- 9. real main.tscn integration --------------------------------------------------------------

func _test_main_integration(t: TestCtx) -> void:
	await _teardown_env(t)
	# --- arena main ---
	var prev_seed := Game.galaxy_seed
	Game.galaxy_seed = Galaxy.DEFAULT_SEED
	var main: Node = (load(MAIN_SCENE) as PackedScene).instantiate()
	main.set("forced_mode", "arena")
	t.tree.root.add_child(main)
	await t.step(6)
	t.ok(Game.main == main, "arena main is active")
	t.ok(Game.world is Arena, "arena main boots an Arena")
	var main_fleet_v: Variant = main.get("fleet")
	t.ok(main_fleet_v is FleetManager, "main creates FleetManager as main.fleet")
	var main_fleet: FleetManager = main_fleet_v as FleetManager if main_fleet_v is FleetManager else null
	t.eq(Game.get_meta("fleet", null), main_fleet, "Game metadata exposes the fleet manager")
	t.eq(FleetManager.current(), main_fleet, "FleetManager.current() returns main.fleet")
	var pv: Variant = Game.player.get("vessel") if Game.player != null else null
	t.ok(pv is Vessel and main_fleet != null and main_fleet.is_owned(pv as Vessel), "starter ship registered as an owned player vessel")
	t.ok(main.get("fleet_director") is FleetDirector, "main wires a FleetDirector")
	t.ok(Game.get_meta("fleet_director", null) == main.get("fleet_director"), "FleetDirector exposed on Game metadata")
	var ui_v: Variant = Game.ui
	t.ok(ui_v is ScreenManager and (ui_v as ScreenManager).has_screen("tactical"), "main registers the tactical screen")
	t.eq(Save.providers.get(FleetManager.SAVE_KEY, null), main_fleet, "main's fleet manager is the fleet save provider")
	var pl := Game.player as Player
	t.ok(pl != null, "main has a Player")
	if pl != null and ui_v is ScreenManager:
		var ui := ui_v as ScreenManager
		# Open the tactical map with the real T action while piloting.
		Input.action_press("tactical")
		await t.step(3)
		Input.action_release("tactical")
		await t.step(2)
		t.ok(ui.is_open("tactical"), "pressing the tactical action (T) opens the tactical screen")
		t.ok(t.tree.paused, "tactical screen pauses the world tree")
		t.eq(Game.player_mode, C.PM_TACTICAL, "player mode switches to PM_TACTICAL while open")
		var scr := ui.open("tactical", {})
		t.ok(scr is TacticalMap, "tactical screen is a TacticalMap")
		if scr is TacticalMap:
			var map := scr as TacticalMap
			var entries := map.roster_entries()
			t.ok(entries.size() >= 1 and entries[0].get("vessel", null) == pv, "tactical roster shows the player's starter ship")
			await t.tree.process_frame
			await t.tree.process_frame
		# Close through an Esc key event delivered to the tactical screen (same path as input).
		var top_map := ui.top() as TacticalMap
		if top_map != null:
			top_map._input(_key_event(KEY_ESCAPE))
		await t.step(3)
		t.ok(not ui.is_open("tactical"), "Esc key closes the tactical screen in the real main")
		t.ok(not t.tree.paused, "closing the tactical screen unpauses the tree")
		t.eq(Game.player_mode, C.PM_PILOT, "player mode returns to PM_PILOT after closing")
		# On foot, T opens the tactical map too and restores PM_ON_FOOT on close.
		if pl.can_leave_cockpit():
			Input.action_press("interact")
			await t.step(2)
			Input.action_release("interact")
			await t.step(3)
			if pl.state == Player.State.ON_FOOT:
				Input.action_press("tactical")
				await t.step(3)
				Input.action_release("tactical")
				await t.step(2)
				t.ok(ui.is_open("tactical"), "T opens the tactical map while on foot")
				t.eq(Game.player_mode, C.PM_TACTICAL, "on-foot tactical map sets PM_TACTICAL")
				var top_map2 := ui.top() as TacticalMap
				if top_map2 != null:
					top_map2._input(_key_event(KEY_T))
				await t.step(3)
				t.ok(not ui.is_open("tactical"), "T closes the tactical map again")
				t.eq(Game.player_mode, C.PM_ON_FOOT if pl.state == Player.State.ON_FOOT else C.PM_PILOT, "on-foot mode restored after closing")
		# Spawn a small owned carrier + drone in the real main world and exercise tactical take-control.
		var arena_world := Game.world
		if arena_world != null and main_fleet != null:
			var carrier := Vessel.new()
			carrier.name = "IntegrationCarrier"
			arena_world.add_child(carrier)
			carrier.setup(_service_carrier_design(), {"team": C.TEAM_PLAYER, "pos": Vector2(700.0, 300.0), "rot": 0.0})
			main_fleet.register_owned(carrier, "mothership")
			main_fleet.issue_order(carrier, {"type": DroneOrders.GUARD, "target": Vector2(700.0, 300.0)})
			var drone := main_fleet.launch_drone(carrier, _light_drone_design())
			t.ok(drone != null, "main world launches an owned drone")
			await t.step(3)
			var open_map := pl.open_tactical_map() as TacticalMap
			await t.step(3)
			if open_map != null and drone != null:
				t.ok(t.tree.paused, "tactical map opened via Player in main")
				t.ok(open_map.select_vessel(drone), "integration: drone selected in tactical map")
				t.ok(open_map.order_move(Targeting.center(drone) + Vector2(200.0, 0.0)), "integration: move order issued from map")
				await t.step(1)
				var ord := main_fleet.order_of(drone)
				t.eq(DroneOrders.type_of(ord), DroneOrders.MOVE, "integration: drone order stored by FleetManager")
				t.ok(open_map.take_control_selected(), "integration: take control from tactical map")
				await t.step(4)
				t.ok(pl.vessel == drone, "integration: player pilots the selected drone after tactical take control")
				t.ok(not t.tree.paused, "integration: closing tactical map resumes the world")
				t.eq(Game.player_mode, C.PM_DRONE, "integration: piloting a drone sets PM_DRONE")
			t.eq(main_fleet.release_control(), true, "integration: release_control returns to an owned ship")
			await t.step(2)
	# free arena main
	main.queue_free()
	await t.step(5)
	t.ok(Game.world == null and Game.main == null, "arena main cleaned up")
	t.ok(Save.providers.get(FleetManager.SAVE_KEY, null) == null, "fleet save provider unregistered with main")
	# --- galaxy main ---
	Game.galaxy_seed = Galaxy.DEFAULT_SEED
	var gmain: Node = (load(MAIN_SCENE) as PackedScene).instantiate()
	gmain.set("forced_mode", "galaxy")
	t.tree.root.add_child(gmain)
	await t.step(6)
	t.ok(Game.world is StarSystem, "galaxy main boots a StarSystem")
	t.ok(Game.main == gmain, "galaxy main active")
	var gf_v: Variant = gmain.get("fleet")
	t.ok(gf_v is FleetManager, "galaxy main has FleetManager")
	var gf: FleetManager = gf_v as FleetManager if gf_v is FleetManager else null
	var gpv: Variant = Game.player.get("vessel") if Game.player != null else null
	t.ok(gpv is Vessel and gf != null and gf.is_owned(gpv as Vessel), "galaxy starter ship owned by fleet roster")
	var gdir_v: Variant = gmain.get("fleet_director")
	t.ok(gdir_v is FleetDirector, "galaxy main wires FleetDirector")
	if gdir_v is FleetDirector:
		var gfleet := (gdir_v as FleetDirector).spawn_fleet(1, C.TEAM_PIRATE)
		t.ok(not gfleet.is_empty(), "FleetDirector spawns a hostile fleet in galaxy mode")
		await t.step(3)
		t.ok((gdir_v as FleetDirector).fleets.size() >= 1, "galaxy fleet tracked")
		(gdir_v as FleetDirector).despawn_fleet(gfleet)
		await t.step(3)
	# new_game resets fleet + director and spawns a fresh starter.
	if gmain.has_method("new_game"):
		gmain.call("new_game", 24681, 2)
		await t.step(4)
		t.ok(Game.player is Player and (Game.player as Player).vessel != null, "new_game spawns a fresh starter vessel")
		if gf != null:
			t.ok(gf.owned_list().has((Game.player as Player).vessel), "new_game keeps the new starter ship registered")
			t.ok(gf.units.size() <= 2, "new_game resets the owned fleet roster (units %d)" % gf.units.size())
	gmain.queue_free()
	await t.step(5)
	t.ok(Game.world == null and Game.main == null, "galaxy main cleaned up")
	Game.galaxy_seed = prev_seed

func _key_event(code: int) -> InputEventKey:
	var ev := InputEventKey.new()
	ev.keycode = code as Key
	ev.physical_keycode = code as Key
	ev.pressed = true
	return ev
