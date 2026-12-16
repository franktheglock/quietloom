extends RefCounted
## Screenshot scenario: two ships docked together through guided docking, seen on foot from the
## player's airlock looking through the open dock doors into the pirate ship.
##
##   tools\godot.cmd --path . --quit-after 900 res://tests/shot.tscn -- --arena=empty \
##       --script=res://tests/scenarios/onfoot_docked.gd --frames=10 --size=1600x900 \
##       --out=C:/Users/Jayden/AppData/Local/Temp/opencode/shots/onfoot_docked.png
##
## All simulation waits use physics frames (60 Hz), not render frames.

func setup(root: Node) -> void:
	var tree: SceneTree = root.get_tree()
	for i in 6:
		await tree.physics_frame
	var pl: Player = Game.player as Player
	if pl == null:
		return
	var a: Vessel = pl.vessel
	if a == null or not is_instance_valid(a):
		return
	# Start 50 px short of the flush pose so guided docking eases us in.
	a.global_transform = Transform2D(0.0, Vector2(-198.0, -160.0))
	a.linear_velocity = Vector2.ZERO
	a.angular_velocity = 0.0
	a.reset_physics_interpolation()
	var b := Vessel.new()
	b.name = "PirateShip"
	Game.world.add_child(b)
	b.setup(ExampleDesigns.starter_ship(), {"team": C.TEAM_PIRATE, "pos": Vector2.ZERO})
	b.global_transform = Transform2D(PI, Vector2(300.0, 0.0))
	b.linear_velocity = Vector2.ZERO
	b.angular_velocity = 0.0
	b.reset_physics_interpolation()
	for i in 4:
		await tree.physics_frame
	if pl.boarding.has_candidate():
		pl.boarding.begin_dock(b, pl.boarding.candidate)
	for i in 80:
		await tree.physics_frame
	# A pirate guarding the other side of the dock tube.
	var guard := Character.new()
	guard.name = "PirateGuard"
	Game.world.add_child(guard)
	guard.setup("pirate", C.TEAM_PIRATE, b, Vector2(214.0, 80.0))
	guard.alive_crew = true
	guard.face_local(PI)
	var ok: bool = pl.enter_on_foot()
	await tree.physics_frame
	if not ok or pl.character == null:
		return
	var ch: Character = pl.character
	ch.set_vessel(a, Vector2(202.0, 76.0))
	pl.onfoot.set_aim_override_world(a.to_global(Vector2(230.0, 76.0)))
	for i in 30:
		await tree.physics_frame
	# Walk right up to the open dock doorway.
	Input.action_press("move_right")
	for i in 12:
		await tree.physics_frame
	Input.action_release("move_right")
	for i in 20:
		await tree.physics_frame
	Ev.emit("detection", {"character": ch, "level": 0.5, "state": "suspicious"})
	await tree.physics_frame
