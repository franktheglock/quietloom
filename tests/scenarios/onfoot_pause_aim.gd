extends RefCounted
## Screenshot scenario: pause-and-aim inside a long corridor ship. The world is frozen, the aim
## line (clipped by walls, highlighting the pirate it would hit) is shown with three queued
## actions: shot, move, shot.
##
##   tools\godot.cmd --path . --quit-after 900 res://tests/shot.tscn -- --arena=empty \
##       --script=res://tests/scenarios/onfoot_pause_aim.gd --frames=6 --size=1600x900 \
##       --out=C:/Users/Jayden/AppData/Local/Temp/opencode/shots/onfoot_pause_aim.png
##
## All simulation waits use physics frames (60 Hz), not render frames.

func _gallery_design() -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "Test Gallery"
	d.kind = "ship"
	for x in 6:
		d.add_part("hull", Vector2i(x, 0))
	d.add_part("cockpit", Vector2i(6, 0))
	return d

func setup(root: Node) -> void:
	var tree: SceneTree = root.get_tree()
	for i in 6:
		await tree.physics_frame
	var pl: Player = Game.player as Player
	if pl == null:
		return
	var old: Vessel = pl.vessel
	# Swap the starter ship for a long single-corridor ship so the queued actions have room.
	var v := Vessel.new()
	v.name = "GalleryShip"
	Game.world.add_child(v)
	v.setup(_gallery_design(), {"team": C.TEAM_PLAYER, "pos": Vector2.ZERO})
	v.global_transform = Transform2D.IDENTITY
	v.linear_velocity = Vector2.ZERO
	v.angular_velocity = 0.0
	v.reset_physics_interpolation()
	pl.set_vessel(v)
	if old != null and is_instance_valid(old):
		old.queue_free()
	await tree.physics_frame
	# Two pirates down the corridor (floor: x 8..184, y 8..24).
	var pirate := Character.new()
	pirate.name = "Pirate"
	Game.world.add_child(pirate)
	pirate.setup("pirate", C.TEAM_PIRATE, v, Vector2(112.0, 13.0))
	pirate.alive_crew = true
	pirate.face_local(PI)
	var pirate2 := Character.new()
	pirate2.name = "PirateTwo"
	Game.world.add_child(pirate2)
	pirate2.setup("pirate", C.TEAM_PIRATE, v, Vector2(152.0, 19.0))
	pirate2.alive_crew = true
	pirate2.face_local(PI)
	await tree.physics_frame
	var ok: bool = pl.enter_on_foot()
	await tree.physics_frame
	if not ok or pl.character == null:
		return
	var ch: Character = pl.character
	ch.set_vessel(v, Vector2(44.0, 16.0))
	pl.onfoot.set_aim_override_world(v.to_global(Vector2(112.0, 13.0)))
	for i in 60:
		await tree.physics_frame
	# Freeze time and queue: shot at the first pirate, step forward, shot at the second.
	pl.pause_aim.enter_pause()
	await tree.physics_frame
	pl.pause_aim.queue_shot_at(v.to_global(Vector2(112.0, 13.0)))
	pl.pause_aim.queue_move_to(v.to_global(Vector2(78.0, 16.0)))
	pl.pause_aim.queue_shot_at(v.to_global(Vector2(152.0, 19.0)))
	for i in 4:
		await tree.physics_frame
