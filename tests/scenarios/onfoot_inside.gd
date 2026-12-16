extends RefCounted
## Screenshot scenario: on-foot play inside the starter ship (on-foot HUD, hack progress ring,
## detection indicator with an arc pointing at the pirate noticing the player).
##
##   tools\godot.cmd --path . --quit-after 600 res://tests/shot.tscn -- --arena=empty \
##       --script=res://tests/scenarios/onfoot_inside.gd --frames=8 --size=1600x900 \
##       --out=C:/Users/Jayden/AppData/Local/Temp/opencode/shots/onfoot_inside.png
##
## All simulation waits use physics frames (60 Hz), not render frames.

func setup(root: Node) -> void:
	var tree: SceneTree = root.get_tree()
	for i in 6:
		await tree.physics_frame
	var pl: Player = Game.player as Player
	if pl == null:
		return
	var v: Vessel = pl.vessel
	if v == null or not is_instance_valid(v):
		return
	v.global_transform = Transform2D(0.0, Vector2.ZERO)
	v.linear_velocity = Vector2.ZERO
	v.angular_velocity = 0.0
	v.reset_physics_interpolation()
	v.shield = 0.0
	# Crew aboard: one in the corridor east of the cockpit, one in the reactor room with us.
	var guard := Character.new()
	guard.name = "PirateGuard"
	Game.world.add_child(guard)
	guard.setup("pirate", C.TEAM_PIRATE, v, Vector2(146.0, 52.0))
	guard.alive_crew = true
	guard.face_local(PI)
	var watcher := Character.new()
	watcher.name = "PirateWatcher"
	Game.world.add_child(watcher)
	watcher.setup("pirate", C.TEAM_PIRATE, v, Vector2(84.0, 52.0))
	watcher.alive_crew = true
	watcher.face_local(-PI * 0.5)
	await tree.physics_frame
	var ok: bool = pl.enter_on_foot()
	await tree.physics_frame
	if not ok or pl.character == null:
		return
	var ch: Character = pl.character
	ch.set_vessel(v, Vector2(84.0, 44.0))
	pl.onfoot.set_aim_override_world(v.to_global(Vector2(84.0, 52.0)))
	# Let the camera zoom settle, then hold F at the reactor core: the hack ring fills while we wait.
	for i in 55:
		await tree.physics_frame
	Input.action_press("interact")
	for i in 52:
		await tree.physics_frame
	# The pirate in the reactor room is starting to notice us.
	Ev.emit("detection", {"character": ch, "level": 0.72, "state": "suspicious"})
	await tree.physics_frame
