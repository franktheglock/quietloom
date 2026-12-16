extends RefCounted
## TacticalMap screen tests: registration/opening pauses the tree, drawing runs headless in arena
## and galaxy-shaped worlds, roster/enemy fleet rows, click + Tab selection, right-click context
## orders (move/attack/guard/salvage/mine), key orders (G/M/V/R/A), C take control swap and close,
## Esc/T close + unpause, and layout summary (star/planets/moons/fields/anomalies).

const MAIN_SCENE := "res://src/main.tscn"

var _world: Node2D = null
var _player: Player = null
var _fleet: FleetManager = null
var _combat: CombatManager = null
var _director: FleetDirector = null
var _carrier: Vessel = null
var _ui: ScreenManager = null
var _layer: CanvasLayer = null
var _saved_world: Variant = null
var _saved_player: Variant = null
var _saved_camera: Variant = null
var _saved_combat: Variant = null
var _saved_ui: Variant = null
var _saved_projectiles: Variant = null

func run(t: TestCtx) -> void:
	await t.step(1)
	_saved_world = Game.world
	_saved_player = Game.player
	_saved_camera = Game.camera
	_saved_combat = Game.combat
	_saved_ui = Game.ui
	_saved_projectiles = Game.projectiles
	await _setup_env(t)
	await _test_open_and_roster(t)
	await _test_selection_and_input_orders(t)
	await _test_take_control(t)
	await _test_galaxy_mode(t)
	await _teardown_env(t)
	Game.world = _saved_world
	Game.player = _saved_player
	Game.camera = _saved_camera
	Game.combat = _saved_combat
	Game.ui = _saved_ui
	Game.projectiles = _saved_projectiles
	await t.step(1)

func _carrier_design() -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "Command Tender"
	d.kind = "mothership"
	d.add_part("cockpit", Vector2i(0, 0), 0)
	d.add_part("reactor_s", Vector2i(1, 0), 0)
	d.add_part("battery", Vector2i(2, 0), 0)
	d.add_part("thruster_m", Vector2i(3, 0), 0)
	d.add_part("drone_bay", Vector2i(0, 1), 0)
	d.add_part("hull", Vector2i(2, 1), 0)
	return d

func _drone_design() -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "Map Drone"
	d.kind = "drone"
	d.add_part("drone_core", Vector2i(2, 1), 0)
	d.add_part("thruster_m", Vector2i(0, 1), 0)
	d.add_part("reactor_s", Vector2i(1, 1), 0)
	d.add_part("battery", Vector2i(1, 0), 0)
	d.add_part("hull", Vector2i(2, 0), 0)
	d.add_part("hull", Vector2i(3, 0), 0)
	d.add_part("hull", Vector2i(3, 1), 0)
	d.add_part("hull", Vector2i(4, 1), 0)
	d.add_part("radiator", Vector2i(4, 0), 0)
	d.add_part("rcs", Vector2i(0, 0), 0)
	return d

func _setup_env(t: TestCtx) -> void:
	_world = Node2D.new()
	_world.name = "TacticalTestWorld"
	t.tree.root.add_child(_world)
	Game.world = _world
	Game.camera = null
	_combat = CombatManager.new()
	_combat.name = "CombatManager"
	_world.add_child(_combat)
	Game.combat = _combat
	_player = Player.new()
	_player.name = "TestPlayer"
	t.tree.root.add_child(_player)
	Game.player = _player
	var pv := _player.spawn_ship(ExampleDesigns.starter_ship(), Vector2(-180.0, 120.0), 0.0)
	_fleet = FleetManager.new()
	_fleet.name = "FleetManager"
	t.tree.root.add_child(_fleet)
	Game.set_meta("fleet", _fleet)
	_fleet.register_owned(pv, "player")
	_carrier = Vessel.new()
	_carrier.name = "Tender"
	_world.add_child(_carrier)
	_carrier.setup(_carrier_design(), {"team": C.TEAM_PLAYER, "pos": Vector2(620.0, 40.0), "rot": 0.0})
	_fleet.register_owned(_carrier, "ship")
	_fleet.issue_order(_carrier, {"type": DroneOrders.GUARD, "target": Vector2(620.0, 40.0)})
	# owned drones
	var d1 := _fleet.launch_drone(_carrier, _drone_design())
	_fleet.issue_order(d1, {"type": DroneOrders.GUARD, "target": Vector2(520.0, -140.0)})
	var d2 := _fleet.launch_drone(_carrier, _drone_design())
	_fleet.issue_order(d2, {"type": DroneOrders.AUTO})
	# hostile target
	var enemy := Vessel.new()
	enemy.name = "Pirate"
	_world.add_child(enemy)
	enemy.setup(ExampleDesigns.gunship(), {"team": C.TEAM_PIRATE, "pos": Vector2(820.0, -320.0), "rot": PI})
	# fleet director + one hostile fleet on the sensor ring
	_director = FleetDirector.new()
	_director.name = "FleetDirector"
	_director.auto_waves = false
	_world.add_child(_director)
	Game.set_meta("fleet_director", _director)
	# screen manager in a UI layer like main
	_layer = CanvasLayer.new()
	_layer.name = "TestUI"
	t.tree.root.add_child(_layer)
	_ui = ScreenManager.new()
	_ui.name = "ScreenManager"
	_layer.add_child(_ui)
	_ui.register("tactical", "res://src/ui/tactical_map.gd")
	Game.ui = _ui
	await t.step(2)

func _teardown_env(t: TestCtx) -> void:
	if _ui != null and is_instance_valid(_ui):
		_ui.close_all()
	await t.step(2)
	if _fleet != null and is_instance_valid(_fleet):
		var cur: Variant = Save.providers.get(FleetManager.SAVE_KEY, null)
		if cur == _fleet:
			Save.unregister(FleetManager.SAVE_KEY)
		if Game.has_meta("fleet") and Game.get_meta("fleet") == _fleet:
			Game.remove_meta("fleet")
		if Game.has_meta("fleet_director") and Game.get_meta("fleet_director") == _director:
			Game.remove_meta("fleet_director")
		_fleet.queue_free()
		_fleet = null
	if _player != null and is_instance_valid(_player):
		_player.set_vessel(null)
		_player.queue_free()
		_player = null
	if _layer != null and is_instance_valid(_layer):
		_layer.queue_free()
		_layer = null
	if _world != null and is_instance_valid(_world):
		_world.queue_free()
		_world = null
	await t.step(4)
	_ui = null
	_carrier = null
	_combat = null
	_director = null

func _key_event(code: int) -> InputEventKey:
	var ev := InputEventKey.new()
	ev.keycode = code as Key
	ev.physical_keycode = code as Key
	ev.pressed = true
	return ev

func _mouse_event(button: int, pos: Vector2, pressed: bool = true) -> InputEventMouseButton:
	var ev := InputEventMouseButton.new()
	ev.button_index = button as MouseButton
	ev.pressed = pressed
	ev.position = pos
	return ev

func _open_map(t: TestCtx, args: Dictionary = {}) -> TacticalMap:
	var node: Node = _ui.open("tactical", args)
	await t.step(2)
	return node as TacticalMap

func _find_drone() -> Vessel:
	for v in _fleet.owned_list():
		if v.kind == "drone":
			return v
	return null

func _find_enemy() -> Vessel:
	for n: Node in t_group():
		if n is Vessel:
			var v: Vessel = n as Vessel
			if v.team == C.TEAM_PIRATE and not v.is_derelict and v.design != null and v.kind == "ship":
				return v
	return null

func t_group() -> Array[Node]:
	return Engine.get_main_loop().get_nodes_in_group("vessels") if Engine.get_main_loop() is SceneTree else []

# --- 1. open / draw / roster / enemy fleets ----------------------------------------------------

func _test_open_and_roster(t: TestCtx) -> void:
	var map := await _open_map(t)
	t.ok(map != null and is_instance_valid(map), "tactical screen opens through ScreenManager")
	if map == null:
		return
	t.ok(map.pause_world, "TacticalMap declares pause_world")
	t.ok(t.tree.paused, "opening the tactical map pauses the scene tree")
	t.eq(map.selected_vessel(), null, "no unit selected initially")
	var entries := map.roster_entries()
	t.ok(entries.size() >= 3, "roster lists the owned units (%d)" % entries.size())
	t.ok(bool(entries[0].get("active", false)), "active player vessel is listed first")
	t.eq(str(entries[0].get("order_text", "")), "PILOTED BY YOU", "active vessel shows piloted status")
	var found_drone := false
	for e_v: Variant in entries:
		var e: Dictionary = e_v as Dictionary
		var vv: Variant = e.get("vessel", null)
		if vv is Vessel and (vv as Vessel).kind == "drone":
			found_drone = true
			t.ok(float(e.get("hull", 0.0)) > 0.5, "drone roster row carries hull fraction")
			t.ok(str(e.get("order_text", "")) != "", "drone roster row carries its order text")
	t.ok(found_drone, "owned drones appear in the roster")
	# Spawn a hostile fleet: enemy section data and drawing must handle it.
	var fleet_dict := _director.spawn_fleet(1, C.TEAM_PIRATE)
	t.ok(not fleet_dict.is_empty(), "FleetDirector spawns a hostile fleet in the test world")
	t.eq(_director.fleets.size(), 1, "director tracks the hostile fleet")
	await t.step(2)
	# Drawing a couple frames must not raise script errors.
	await t.tree.process_frame
	await t.tree.process_frame
	var summary := map.layout_summary()
	t.ok(int(summary.get("total", 0)) >= 0, "layout summary runs")
	# Close with Esc -> screen closes, tree unpauses.
	_ui.close_all()
	await t.step(2)
	t.ok(not _ui.is_open("tactical"), "tactical screen closed")
	t.ok(not t.tree.paused, "closing the tactical screen unpauses the tree")
	_director.reset()
	await t.step(2)

# --- 2. selection + input order simulation -----------------------------------------------------

func _test_selection_and_input_orders(t: TestCtx) -> void:
	var map := await _open_map(t)
	if map == null:
		return
	var drone := _find_drone()
	var enemy := _find_enemy()
	t.ok(drone != null, "drone exists for selection")
	t.ok(enemy != null, "pirate ship exists for context orders")
	if drone == null or enemy == null:
		return
	# Left click selects the owned drone.
	map._input(_mouse_event(MOUSE_BUTTON_LEFT, map.screen_pos_of(drone)))
	await t.step(1)
	t.ok(map.selected_vessel() == drone, "left click selects the owned drone under the cursor")
	# Tab cycles selection to another owned unit.
	var before := map.selected_vessel()
	map._input(_key_event(KEY_TAB))
	t.ok(map.selected_vessel() != before and map.selected_vessel() != null, "Tab cycles selection to another owned unit")
	# Right-click hostile -> attack order.
	map.select_vessel(drone)
	map.right_click_world(Targeting.center(enemy))
	t.eq(DroneOrders.type_of(_fleet.order_of(drone)), DroneOrders.ATTACK, "right-click hostile issues attack")
	t.eq(_fleet.order_of(drone).get("target", null), enemy, "attack order targets the clicked hostile")
	# Right-click friendly/carrier -> guard vessel.
	map.right_click_world(Targeting.center(_carrier))
	t.eq(DroneOrders.type_of(_fleet.order_of(drone)), DroneOrders.GUARD, "right-click owned vessel issues guard")
	t.eq(_fleet.order_of(drone).get("target", null), _carrier, "guard order targets the clicked friendly vessel")
	# Right-click empty space -> move to point.
	var empty_pt := Vector2(-1400.0, -900.0)
	map.right_click_world(empty_pt)
	t.eq(DroneOrders.type_of(_fleet.order_of(drone)), DroneOrders.MOVE, "right-click empty space issues move")
	t.ok((_fleet.order_of(drone).get("target", Vector2.INF) as Vector2).distance_to(empty_pt) < 5.0, "move order targets the clicked world point")
	# Keys: G guard cursor, M mine cursor, V salvage cursor, A auto, R return.
	var cursor_pt := Vector2(1300.0, 900.0)
	map.set_cursor_world(cursor_pt)
	map._input(_key_event(KEY_G))
	t.eq(DroneOrders.type_of(_fleet.order_of(drone)), DroneOrders.GUARD, "G key issues guard order at cursor")
	map.set_cursor_world(cursor_pt)
	map._input(_key_event(KEY_M))
	t.eq(DroneOrders.type_of(_fleet.order_of(drone)), DroneOrders.MINE, "M key issues mine order at cursor")
	map.set_cursor_world(cursor_pt)
	map._input(_key_event(KEY_V))
	t.eq(DroneOrders.type_of(_fleet.order_of(drone)), DroneOrders.SALVAGE, "V key issues salvage order at cursor")
	map._input(_key_event(KEY_A))
	t.eq(DroneOrders.type_of(_fleet.order_of(drone)), DroneOrders.AUTO, "A key issues auto order")
	map._input(_key_event(KEY_R))
	t.eq(DroneOrders.type_of(_fleet.order_of(drone)), DroneOrders.RETURN, "R key issues return order")
	# Right-click pickup -> salvage.
	var pk: Dictionary = _combat.salvage.spawn(Vector2(900.0, 400.0), "hull", C.TEAM_PIRATE)
	await t.step(1)
	map.right_click_world(pk.get("pos", Vector2(900.0, 400.0)) as Vector2)
	t.eq(DroneOrders.type_of(_fleet.order_of(drone)), DroneOrders.SALVAGE, "right-click pickup issues salvage")
	# Right-click player's own vessel while a drone selected -> guard.
	map.right_click_world(Targeting.center(_player.vessel))
	t.eq(DroneOrders.type_of(_fleet.order_of(drone)), DroneOrders.GUARD, "right-click friendly active vessel issues guard")
	# Wheel zoom changes view_radius within bounds.
	var vr := map.view_radius
	map._input(_mouse_event(MOUSE_BUTTON_WHEEL_UP, Vector2(400.0, 300.0)))
	t.ok(map.view_radius < vr, "wheel up zooms the map in")
	# T key closes.
	map._input(_key_event(KEY_T))
	await t.step(2)
	t.ok(not _ui.is_open("tactical"), "T key closes the tactical screen")
	t.ok(not t.tree.paused, "closing via T unpauses the tree")
	_combat.salvage.clear()
	await t.step(1)

# --- 3. take control (C) closes the map and swaps the piloted vessel ---------------------------

func _test_take_control(t: TestCtx) -> void:
	var map := await _open_map(t)
	if map == null:
		return
	var drone := _find_drone()
	t.ok(drone != null, "drone available for take control")
	if drone == null:
		return
	var old_vessel: Vessel = _player.vessel
	map.select_vessel(drone)
	map._input(_key_event(KEY_C))
	await t.step(3)
	t.ok(not _ui.is_open("tactical"), "C take control closes the tactical screen")
	t.ok(not t.tree.paused, "tree resumes after taking control")
	t.ok(_player.vessel == drone, "player now pilots the selected drone")
	t.ok(_player.vessel != old_vessel, "previous vessel is no longer active")
	var old_rec := _fleet.record_of(old_vessel)
	t.ok(not old_rec.is_empty() and str(old_rec.get("kind", "")) != "player", "previous vessel stays owned as an AI ship")
	t.ok(old_vessel.get_node_or_null("DroneAI") is DroneAI, "previous vessel gets a DroneAI controller")
	var drone_rec := _fleet.record_of(drone)
	t.eq(str(drone_rec.get("kind", "")), "player", "new active drone record kind is player")
	t.ok(drone.get_node_or_null("DroneAI") == null, "active drone has no AI controller fighting the player's controls")
	# release_control switches back to an owned non-drone ship.
	t.eq(_fleet.release_control(), true, "release_control switches back to an owned ship")
	await t.step(2)
	t.ok(_player.vessel == old_vessel or _player.vessel == _carrier, "player is back in an owned ship")
	# Reopen map in the new state: Esc closes and unpauses.
	var map2 := await _open_map(t)
	t.ok(map2 != null, "tactical map reopens after the swap")
	if map2 != null:
		t.ok(t.tree.paused, "reopened tactical map pauses again")
		map2._input(_key_event(KEY_ESCAPE))
		await t.step(2)
		t.ok(not _ui.is_open("tactical") and not t.tree.paused, "Esc closes the tactical map and unpauses")

# --- 4. galaxy mode integration (real main.tscn, forced_mode = "galaxy") -----------------------

func _test_galaxy_mode(t: TestCtx) -> void:
	# Tear down the synthetic environment first so main can own Game.
	await _teardown_env(t)
	var prev_seed := Game.galaxy_seed
	Game.galaxy_seed = Galaxy.DEFAULT_SEED
	var main: Node = (load(MAIN_SCENE) as PackedScene).instantiate()
	main.set("forced_mode", "galaxy")
	t.tree.root.add_child(main)
	await t.step(6)
	t.ok(Game.world is StarSystem, "galaxy main boots a StarSystem")
	var ui_v: Variant = Game.ui
	t.ok(ui_v is ScreenManager and (ui_v as ScreenManager).has_screen("tactical"), "tactical screen registered in real main")
	var pl := Game.player as Player
	t.ok(pl != null and pl.vessel != null, "player vessel exists in galaxy mode")
	if pl != null and ui_v is ScreenManager:
		var screen := pl.open_tactical_map()
		await t.step(4)
		t.ok(screen is TacticalMap, "Player.open_tactical_map opens TacticalMap in galaxy mode")
		t.ok(t.tree.paused, "galaxy tactical map pauses the tree")
		if screen is TacticalMap:
			var map := screen as TacticalMap
			var summary := map.layout_summary()
			t.ok(int(summary.get("star", 0)) >= 1, "galaxy map layout draws the star")
			t.ok(int(summary.get("planet", 0)) >= 1, "galaxy map layout draws planets")
			t.ok(int(summary.get("total", 0)) >= 2, "galaxy map layout has system bodies")
			var entries := map.roster_entries()
			t.ok(entries.size() >= 1, "galaxy tactical roster has the player's ship")
			await t.tree.process_frame
			await t.tree.process_frame
			map._input(_key_event(KEY_ESCAPE))
			await t.step(3)
		t.ok(not (ui_v as ScreenManager).is_open("tactical"), "galaxy tactical map closes with Esc")
		t.ok(not t.tree.paused, "galaxy tree unpaused after closing the tactical map")
	# free the main
	main.queue_free()
	await t.step(4)
	Game.galaxy_seed = prev_seed
