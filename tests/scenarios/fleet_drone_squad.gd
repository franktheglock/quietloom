extends RefCounted
## Screenshot scenario: an owned drone squad (launched from the mothership's drone bay) attacking
## a pirate gunship with pulse lasers, with the HUD fleet summary visible.
##
##   tools\godot.cmd --path . --quit-after 900 res://tests/shot.tscn -- ^
##       --script=res://tests/scenarios/fleet_drone_squad.gd --frames=10 --size=1600x900 ^
##       --out=tests/reports/fleet_drone_squad.png

var _tree: SceneTree = null

func _frames(n: int) -> void:
	for i in n:
		await _tree.process_frame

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
	var fleet := FleetManager.current()
	var player := Game.player as Player
	var pv: Vessel = player.vessel
	if fleet == null or pv == null:
		return
	var pc: Vector2 = Targeting.center(pv)
	# Owned mothership launching four combat drones from its bay.
	var mom := fleet.deploy_owned(ExampleDesigns.mothership(), pc + Vector2(-520.0, 150.0), 0.0, "mothership")
	if mom == null:
		return
	fleet.issue_order(mom, {"type": DroneOrders.GUARD, "target": pc + Vector2(-520.0, 150.0)})
	await _frames(2)
	var drones: Array[Vessel] = []
	for i in 4:
		var dd: ShipDesign = ShipGenerator.generate("drone", 1400, 9300 + i, 1)
		var dv := fleet.launch_drone(mom, dd)
		if dv != null:
			drones.append(dv)
	# Pirate target in view.
	var target_design := ExampleDesigns.gunship()
	target_design.name = "Pirate Raider"
	var target := Vessel.new()
	target.name = "PirateRaider"
	Game.world.add_child(target)
	target.setup(target_design, {"team": C.TEAM_PIRATE, "pos": pc + Vector2(420.0, -160.0), "rot": PI})
	await _frames(2)
	for d in drones:
		fleet.issue_order(d, {"type": DroneOrders.ATTACK, "target": target})
	# Give the squad time to close in and open fire.
	var shots := 0
	for step in 150:
		await _frames(1)
		if target == null or not is_instance_valid(target) or target.is_queued_for_deletion():
			break
		var total := 0
		for d2 in drones:
			if is_instance_valid(d2):
				var wc := _combat().controller_for(d2) if _combat() != null else null
				if wc != null:
					total += wc.shots_fired
		shots = total
		if total >= 8 and step >= 95:
			break
	print("fleet_drone_squad: drones=%d shots=%d target_hp=%.0f" % [drones.size(), shots, _hull(target)])
	await _frames(2)

func _combat() -> CombatManager:
	if Game.combat is CombatManager and is_instance_valid(Game.combat):
		return Game.combat as CombatManager
	return null

func _hull(v: Vessel) -> float:
	if v == null or not is_instance_valid(v) or v.design == null:
		return 0.0
	var total := 0.0
	for uid_v: Variant in v.design.parts.keys():
		total += maxf(v.part_hp(int(uid_v)), 0.0)
	return total
