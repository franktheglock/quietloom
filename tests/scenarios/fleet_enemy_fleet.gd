extends RefCounted
## Screenshot scenario: a hostile FleetDirector fleet (carrier + escorts + drones) engaging the
## player's vessel in the arena, with the HUD target panel locked on the enemy carrier.
##
##   tools\godot.cmd --path . --quit-after 900 res://tests/shot.tscn -- ^
##       --script=res://tests/scenarios/fleet_enemy_fleet.gd --frames=10 --size=1600x900 ^
##       --out=tests/reports/fleet_enemy_fleet.png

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
		var fdv: Variant = main.get("fleet_director")
		if fdv is FleetDirector:
			(fdv as FleetDirector).auto_waves = false
	var player := Game.player as Player
	var pv: Vessel = player.vessel
	if pv == null:
		return
	var pc: Vector2 = Targeting.center(pv)
	# Give the demo ship enough sensor range for the HUD target panel + radar to track the fleet.
	pv.stats["sensor_range"] = 2400.0
	var director: FleetDirector = null
	if main != null:
		var fv: Variant = main.get("fleet_director")
		if fv is FleetDirector:
			director = fv as FleetDirector
	if director == null:
		return
	var ef := director.spawn_fleet(1, C.TEAM_PIRATE)
	if ef.is_empty():
		return
	await _frames(1)
	var carrier: Vessel = null
	var cv: Variant = ef.get("carrier", null)
	if cv is Vessel:
		carrier = cv as Vessel
		_place(carrier, pc + Vector2(760.0, -70.0), PI)
	var offs: Array[Vector2] = [
		Vector2(260.0, -330.0), Vector2(330.0, 260.0), Vector2(100.0, -440.0),
		Vector2(140.0, 440.0), Vector2(240.0, -90.0), Vector2(360.0, 90.0), Vector2(170.0, 20.0),
	]
	var idx := 0
	for key: String in ["escorts", "drones"]:
		var lv: Variant = ef.get(key, [])
		if lv is Array:
			for vv: Variant in (lv as Array):
				if vv is Vessel and is_instance_valid(vv):
					_place(vv as Vessel, pc + offs[idx % offs.size()], PI)
					idx += 1
	# Lock the HUD onto the enemy carrier for the target panel.
	if carrier != null and Game.hud is Hud:
		(Game.hud as Hud).target_state().target = carrier
	# Let the group close in and exchange fire for the shot.
	await _frames(55)
	if carrier != null and is_instance_valid(carrier) and not carrier.is_queued_for_deletion() and Game.hud is Hud:
		(Game.hud as Hud).target_state().target = carrier
	print("fleet_enemy_fleet: fleets=%d state=%s paused=%s carrier=%s" % [director.fleets.size(), str(ef.get("state", "")), str(_tree.paused), str(carrier != null and is_instance_valid(carrier))])
	await _frames(2)
