extends RefCounted
## Screenshot scenario for the mothership: piloting it (with hired crew + launched drones, HUD
## fleet summary) or walking inside its generated interior (hangar, drone bay, factory, quarters,
## cockpit with the player character). Use --view=pilot|interior (default pilot).
##
##   tools\godot.cmd --path . --quit-after 900 res://tests/shot.tscn -- ^
##       --script=res://tests/scenarios/fleet_mothership.gd --view=pilot --frames=25 --size=1600x900 ^
##       --out=tests/reports/fleet_mothership_pilot.png
##   ... --view=interior --out=tests/reports/fleet_mothership_interior.png

var _tree: SceneTree = null

func _frames(n: int) -> void:
	for i in n:
		await _tree.process_frame

func _arg(prefix: String, fallback: String) -> String:
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with(prefix):
			return a.substr(prefix.length())
	return fallback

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
	var spawn_pos: Vector2 = Targeting.center(pv)
	var inv := Inventory.current()
	if inv != null:
		inv.add_credits(5000)
	var view := _arg("--view=", "pilot")
	var mom_design := ExampleDesigns.mothership()
	mom_design.name = "Loom Mothership"
	var mom := fleet.deploy_owned(mom_design, spawn_pos + Vector2(-620.0, 120.0), 0.0, "mothership")
	if mom == null:
		return
	await _frames(2)
	if inv != null:
		fleet.hire_crew(mom, "mechanic", inv)
		fleet.hire_crew(mom, "gunner", inv)
		fleet.hire_crew(mom, "marine", inv)
	for i in 2:
		var dd: ShipDesign = ShipGenerator.generate("drone", 1350, 9200 + i, 1)
		fleet.launch_drone(mom, dd)
	await _frames(2)
	# Take the helm of the mothership (previous starter becomes an AI guard).
	if fleet.take_control(mom):
		await _frames(2)
	if view == "interior":
		var entered := player.enter_on_foot()
		await _frames(4)
		if entered and player.character != null and is_instance_valid(player.character):
			var inter: ShipInterior = mom.get_interior()
			var cam := Game.camera as CameraRig
			if cam != null:
				cam.set_target(mom)
				cam.reset_zoom_nudge()
				await _frames(6)
			if inter != null:
				mom.interior_visible = true
				inter.hatches_enabled = true
				inter.visible_rooms.clear()
				for rid_v: Variant in inter.rooms:
					inter.visible_rooms[int(rid_v)] = true
				inter.mark_dirty()
			if cam != null:
				cam._zoom_current = 2.1
				cam.zoom = Vector2(2.1, 2.1)
			# Freeze on the cut-away interior so the whole mothership stays visible in the shot.
			_tree.paused = true
			print("fleet_mothership: interior rooms=%d character=%s paused=%s" % [inter.rooms.size() if inter != null else 0, str(player.character != null), str(_tree.paused)])
	else:
		# Pilot view: settle the camera on the mothership with the fleet around it.
		await _frames(40)
		var cam2 := Game.camera as CameraRig
		if cam2 != null:
			cam2.set_target(mom, player._vessel_radius(mom))
			cam2.reset_zoom_nudge()
		await _frames(10)
		print("fleet_mothership: pilot state=%d vessel=%s crew=%s paused=%s" % [player.state, str(player.vessel == mom), str(fleet.crew_roster(mom)), str(_tree.paused)])

func _place(v: Vessel, center: Vector2, rot: float) -> void:
	if v == null or not is_instance_valid(v):
		return
	var com_v: Variant = v.stats.get("com", Vector2.ZERO)
	var com: Vector2 = com_v if com_v is Vector2 else Vector2.ZERO
	v.global_transform = Transform2D(rot, center - com.rotated(rot))
	v.linear_velocity = Vector2.ZERO
	v.angular_velocity = 0.0
	v.reset_physics_interpolation()
