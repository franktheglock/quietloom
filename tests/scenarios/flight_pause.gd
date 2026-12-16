extends RefCounted
## Screenshot scenario for the pause menu with the live controls list open.
##
##   tools\godot.cmd --path . --quit-after 600 res://tests/shot.tscn -- \
##       --script=res://tests/scenarios/flight_pause.gd --frames=10 \
##       --out=user://flight_pause.png

func setup(root: Node) -> void:
	var tree: SceneTree = root.get_tree()
	for i in 8:
		await tree.process_frame
	Ev.toast("Salvage beacon detected on the outer ring.", "info")
	Input.action_press("thrust_fwd")
	for i in 30:
		await tree.process_frame
	Input.action_release("thrust_fwd")
	var scr: Node = Game.player.open_pause()
	for i in 3:
		await tree.process_frame
	if scr != null and scr.has_method("show_controls"):
		scr.call("show_controls", true)
	for i in 3:
		await tree.process_frame
