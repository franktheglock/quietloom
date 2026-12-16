extends RefCounted
## Screenshot scenario for the ship interior renderer (cut-away view).
##
##   tools\godot.cmd --path . --quit-after 400 res://tests/shot.tscn -- --arena=empty \
##       --script=res://tests/scenarios/interior_demo.gd --ship=starter --frames=40 \
##       --size=1280x720 --out=user://interior_starter.png
##
## --ship=starter | mothership | station selects the example design whose interior is shown.

func setup(root: Node) -> void:
	var tree: SceneTree = root.get_tree()
	for i in 6:
		await tree.process_frame
	var which := "starter"
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--ship="):
			which = a.substr(7)
	var design: ShipDesign = ExampleDesigns.starter_ship()
	if which == "mothership":
		design = ExampleDesigns.mothership()
	elif which == "station":
		design = ExampleDesigns.station()
	# Hide the HUD and its world display overlay noise for a clean interior capture.
	if Game.hud != null and Game.hud is CanvasItem:
		(Game.hud as CanvasItem).visible = false
	var pl: Player = Game.player as Player
	if pl == null:
		push_error("interior_demo: no player")
		return
	var v: Vessel = pl.vessel
	if v == null or not is_instance_valid(v):
		v = pl.spawn_ship(design, Vector2.ZERO)
	else:
		v.setup(design, {"team": C.TEAM_PLAYER, "pos": Vector2.ZERO, "rot": 0.0})
		pl.set_vessel(v)
	if v == null:
		push_error("interior_demo: no vessel")
		return
	v.linear_velocity = Vector2.ZERO
	v.angular_velocity = 0.0
	# On-foot camera zoom (2.6) frames the whole interior of the example vessels.
	Game.set_player_mode(C.PM_ON_FOOT)
	var inter: ShipInterior = v.get_interior()
	v.interior_visible = true
	inter.hatches_enabled = true
	inter.visible_rooms.clear()
	for rid_v: Variant in inter.rooms:
		inter.visible_rooms[int(rid_v)] = true
	inter.mark_dirty()
	var cam: CameraRig = Game.camera as CameraRig
	if cam != null:
		cam.set_target(v)
		cam.reset_zoom_nudge()
		cam._zoom_current = CameraRig.ON_FOOT_ZOOM
		cam.zoom = Vector2(CameraRig.ON_FOOT_ZOOM, CameraRig.ON_FOOT_ZOOM)
	for i in 24:
		await tree.process_frame
	print("interior_demo: ship=%s rooms=%d doors=%d props=%d origin=%s size=%s" % [which, inter.rooms.size(), inter.doors.size(), inter.props.size(), str(inter.origin), str(inter.size)])
