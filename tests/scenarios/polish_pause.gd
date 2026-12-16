extends RefCounted
## Milestone 8 screenshot scenario: pause menu in real flight, optionally with the controls list open.
##
##   tools\godot.cmd --path . --quit-after 900 res://tests/shot.tscn -- --arena=default ^
##       --script=res://tests/scenarios/polish_pause.gd --frames=30 ^
##       --size=1600x900 --out=tests/reports/polish_pause.png
## Add `--pcontrols=1` to open the live bindings panel.

func _arg(prefix: String, def: String = "") -> String:
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with(prefix):
			return a.substr(prefix.length())
	return def

func setup(root: Node) -> void:
	var tree: SceneTree = root.get_tree()
	for i in 10:
		await tree.process_frame
	var ui: Variant = Game.ui
	if not (ui is ScreenManager):
		return
	var sm := ui as ScreenManager
	var scr: Node = sm.open("pause")
	if scr != null and scr.has_method("show_controls") and _arg("--pcontrols=", "0") == "1":
		scr.call("show_controls", true)
	await tree.process_frame
	print("polish_pause: pause open=%s paused=%s" % [str(sm.is_open("pause")), str(tree.paused)])
	for i in 20:
		await tree.process_frame
