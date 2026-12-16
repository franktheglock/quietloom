extends RefCounted
## Milestone 8 screenshot scenario: settings screen (Graphics / Audio / Controls tabs).
##
##   tools\godot.cmd --path . --quit-after 900 res://tests/shot.tscn -- --menu ^
##       --script=res://tests/scenarios/polish_settings.gd --ptab=Graphics --frames=30 ^
##       --size=1600x900 --out=tests/reports/polish_settings_graphics.png

func _arg(prefix: String, def: String = "") -> String:
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with(prefix):
			return a.substr(prefix.length())
	return def

func setup(root: Node) -> void:
	var tree: SceneTree = root.get_tree()
	for i in 8:
		await tree.process_frame
	var tab := _arg("--ptab=", "Graphics")
	var ui: Variant = Game.ui
	if not (ui is ScreenManager):
		return
	var sm := ui as ScreenManager
	if not sm.is_open("main_menu"):
		sm.open("main_menu")
	var scr: Node = sm.open("settings")
	if scr != null and scr.has_method("setup"):
		# Open already built the screen with the default tab; switch to the requested one.
		scr.call("_show_tab", tab)
	await tree.process_frame
	print("polish_settings: tab=%s open=%s objects=%d" % [tab, str(sm.is_open("settings")), sm.open_count()])
	for i in 24:
		await tree.process_frame
