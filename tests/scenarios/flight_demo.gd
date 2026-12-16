extends RefCounted
## Screenshot scenario for the flight milestone: thrusts, boosts and turns the player's ship for a
## few seconds through the real input actions, with a couple of toasts on screen.
##
##   tools\godot.cmd --path . --quit-after 900 res://tests/shot.tscn -- \
##       --script=res://tests/scenarios/flight_demo.gd --frames=12 --shots=3 --every=50 \
##       --out=user://flight_demo.png

func setup(root: Node) -> void:
	var tree: SceneTree = root.get_tree()
	for i in 6:
		await tree.process_frame
	Ev.toast("Salvage beacon detected on the outer ring.", "info")
	Ev.toast("Boost engaged — watch the fuel gauge.", "warn")
	Input.action_press("thrust_fwd")
	for i in 60:
		await tree.process_frame
	Input.action_press("boost")
	for i in 40:
		await tree.process_frame
	Input.action_release("boost")
	Input.action_press("turn_right")
	for i in 42:
		await tree.process_frame
	Input.action_press("strafe_left")
	for i in 20:
		await tree.process_frame
	Input.action_release("strafe_left")
	Input.action_release("turn_right")
	# thrust_fwd stays held so the captures show engine plumes, HUD speed and velocity arrow.
