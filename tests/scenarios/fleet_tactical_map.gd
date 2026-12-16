extends RefCounted
## Screenshot scenario: tactical map (T) with an owned fleet (mothership with hired crew + escorts +
## launched drones) and a hostile fleet (carrier + escorts + drones) in the default arena.
## Opens the real tactical screen paused, selects the mothership (services + crew in the details
## panel) and draws order lines from the owned units.
##
##   tools\godot.cmd --path . --quit-after 900 res://tests/shot.tscn -- ^
##       --script=res://tests/scenarios/fleet_tactical_map.gd --frames=10 --size=1600x900 ^
##       --out=tests/reports/fleet_tactical_map.png

var _tree: SceneTree = null

func _frames(n: int) -> void:
	for i in n:
		await _tree.process_frame

func _place(v: Vessel, center: Vector2, rot: float) -> void:
	if v == null or not is_instance_valid(v):
		return
	var com_v: Variant = v.stats.get("com", Vector2.ZERO)
	var com: Vector2 = com_v if com_v is Vector2 else Vector2.ZERO
	v.global_transform = Transform2D(rot, center - com.rotated(rot))
	v.linear_velocity = Vector2.ZERO
	v.angular_velocity = 0.0
	v.reset_physics_interpolation()

func setup(root: Node) -> void:
	_tree = root.get_tree()
	await _frames(10)
	if Game.world == null or Game.player == null:
		return
	var main := Game.main
	if main != null:
		var aid: Variant = main.get("director")
		if aid is AIDirector:
			(aid as AIDirector).auto_waves = false
			(aid as AIDirector).ambient_traders = false
		var fd0: Variant = main.get("fleet_director")
		if fd0 is FleetDirector:
			(fd0 as FleetDirector).auto_waves = false
	var fleet := FleetManager.current()
	var player := Game.player as Player
	var pv: Vessel = player.vessel
	if fleet == null or pv == null:
		return
	var pc: Vector2 = Targeting.center(pv)
	var inv := Inventory.current()
	if inv != null:
		inv.add_credits(5000)
	# --- owned mothership + crew + escort + drones ---
	var mom_pos := pc + Vector2(-560.0, 130.0)
	var mom := fleet.deploy_owned(ExampleDesigns.mothership(), mom_pos, 0.0, "mothership")
	if mom == null:
		return
	fleet.issue_order(mom, {"type": DroneOrders.GUARD, "target": mom_pos})
	await _frames(2)
	if inv != null:
		fleet.hire_crew(mom, "mechanic", inv)
		fleet.hire_crew(mom, "gunner", inv)
	var drones: Array[Vessel] = []
	for i in 3:
		var dd: ShipDesign = ShipGenerator.generate("drone", 1350, 9100 + i, 1)
		var dv := fleet.launch_drone(mom, dd)
		if dv != null:
			drones.append(dv)
	await _frames(2)
	var drone_pos: Array[Vector2] = [Vector2(-260.0, -360.0), Vector2(-110.0, -540.0), Vector2(-430.0, -520.0)]
	for i in drones.size():
		_place(drones[i], pc + drone_pos[i % drone_pos.size()], PI * 0.5)
	var escort_pos := pc + Vector2(-40.0, 330.0)
	var escort := fleet.deploy_owned(ExampleDesigns.gunship(), escort_pos, 0.0, "ship")
	if escort != null:
		fleet.issue_order(escort, {"type": DroneOrders.GUARD, "target": escort_pos})
	await _frames(2)
	# --- hostile fleet relocated around the player for the tactical overview ---
	var enemy_carrier: Vessel = null
	var fd_v: Variant = main.get("fleet_director") if main != null else null
	if fd_v is FleetDirector:
		var fd := fd_v as FleetDirector
		var ef := fd.spawn_fleet(1, C.TEAM_PIRATE)
		await _frames(1)
		var cv: Variant = ef.get("carrier", null)
		if cv is Vessel:
			enemy_carrier = cv as Vessel
			_place(enemy_carrier, pc + Vector2(800.0, -400.0), PI)
		var offs: Array[Vector2] = [
			Vector2(460.0, -570.0), Vector2(560.0, -130.0), Vector2(930.0, -680.0),
			Vector2(980.0, -180.0), Vector2(420.0, -300.0), Vector2(480.0, -450.0), Vector2(360.0, -170.0),
		]
		var idx := 0
		for key: String in ["escorts", "drones"]:
			var lv: Variant = ef.get(key, [])
			if lv is Array:
				for vv: Variant in (lv as Array):
					if vv is Vessel and is_instance_valid(vv):
						_place(vv as Vessel, pc + offs[idx % offs.size()], PI)
						idx += 1
		await _frames(2)
	# --- orders for visible order lines ---
	fleet.issue_order(mom, {"type": DroneOrders.GUARD, "target": pc + Vector2(-760.0, -300.0)})
	if not drones.is_empty() and enemy_carrier != null:
		fleet.issue_order(drones[0], {"type": DroneOrders.ATTACK, "target": enemy_carrier})
	if drones.size() > 1:
		fleet.issue_order(drones[1], {"type": DroneOrders.GUARD, "target": pc + Vector2(-140.0, -420.0)})
	if drones.size() > 2:
		fleet.issue_order(drones[2], {"type": DroneOrders.AUTO})
	if escort != null:
		fleet.issue_order(escort, {"type": DroneOrders.MOVE, "target": pc + Vector2(250.0, 330.0)})
	# --- open the real tactical map and select the mothership ---
	var map := player.open_tactical_map() as TacticalMap
	await _frames(4)
	if map != null:
		map.view_radius = 1500.0
		map.select_vessel(mom)
		await _frames(3)
		print("fleet_tactical_map: roster=%d fleets=%d view=%.0f paused=%s" % [map.roster_entries().size(), (fd_v as FleetDirector).fleets.size() if fd_v is FleetDirector else -1, map.view_radius, str(_tree.paused)])
