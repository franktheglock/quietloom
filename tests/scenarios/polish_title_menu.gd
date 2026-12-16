extends RefCounted
## Milestone 8 screenshot scenario: title screen (main menu) on a real boot.
##
##   tools\godot.cmd --path . --quit-after 900 res://tests/shot.tscn -- --menu ^
##       --script=res://tests/scenarios/polish_title_menu.gd --frames=30 ^
##       --size=1600x900 --out=tests/reports/polish_title_menu.png

func setup(root: Node) -> void:
	var tree: SceneTree = root.get_tree()
	for i in 8:
		await tree.process_frame
	var ui: Variant = Game.ui
	if ui is ScreenManager:
		var sm := ui as ScreenManager
		if not sm.is_open("main_menu"):
			sm.open("main_menu")
		print("polish_title_menu: main_menu open=%s music=%s music_gain=%.2f" % [
			str(sm.is_open("main_menu")), Sfx.music_base(), Sfx.music_gain("menu")])
	for i in 20:
		await tree.process_frame
