extends RefCounted
## Main menu + settings wiring in the real galaxy main: registration, menu opens paused, menu
## actions start a new seeded game / load, settings opens and closes.

const MAIN_SCENE := "res://src/main.tscn"

func run(t: TestCtx) -> void:
	await t.step(1)
	var prev_seed := Game.galaxy_seed
	Game.galaxy_seed = Galaxy.DEFAULT_SEED
	var main: Node = (load(MAIN_SCENE) as PackedScene).instantiate()
	main.set("forced_mode", "galaxy")
	t.tree.root.add_child(main)
	await t.step(4)
	var ui_v: Variant = Game.ui
	t.ok(ui_v is ScreenManager, "main has a ScreenManager")
	if not (ui_v is ScreenManager):
		main.queue_free()
		return
	var ui := ui_v as ScreenManager
	t.ok(ui.is_registered("settings"), "settings screen registered")
	t.ok(ui.is_registered("main_menu"), "main menu screen registered")
	t.eq(bool(main.call("_want_main_menu")), false, "main menu is not forced open under the test runner")
	# Open main menu through the manager.
	var node: Node = ui.open("main_menu")
	await t.step(2)
	t.ok(node is MainMenu, "main menu opens as MainMenu")
	t.ok(ui.is_open("main_menu") and t.tree.paused, "main menu pauses the world while open")
	var menu := node as MainMenu
	if menu != null:
		t.ok(menu.get_node_or_null("Center/Column/MainPanel/ContinueButton") != null, "menu builds Continue button")
		t.ok(menu.get_node_or_null("Center/Column/MainPanel/NewGameButton") != null, "menu builds New Game button")
		t.ok(menu.get_node_or_null("Center/Column/MainPanel/QuitButton") != null, "menu builds Quit button")
		menu._on_load_pressed()
		t.ok(menu._slots_panel.visible, "Load Game reveals the slots panel")
		menu._on_load_pressed()
		t.ok(not menu._slots_panel.visible, "Load Game toggles the slots panel closed")
		# Settings button opens the settings screen on top of the menu.
		menu._on_settings()
		await t.step(2)
		t.ok(ui.is_open("settings"), "Settings button opens the settings screen")
		var snode := ui.top()
		t.ok(snode is SettingsScreen, "top screen is SettingsScreen")
		if snode != null:
			ui.close(snode)
			await t.step(2)
		t.ok(ui.is_open("main_menu"), "menu remains open after closing settings")
		# New Game button closes the menu with a new-game action (blank fields -> default seed).
		menu._on_new_game_pressed()
		await t.step(2)
		t.ok(not ui.is_open("main_menu"), "New Game closes the menu")
		t.eq(int(Game.galaxy_seed), int(Galaxy.DEFAULT_SEED), "blank New Game starts the default galaxy seed")
	# Explicit action handler: new_game with a seed and system id rebuilds the galaxy and system.
	main.call("_apply_menu_action", {"action": "new_game", "seed": 24680, "system": 3})
	await t.step(3)
	t.eq(int(Game.galaxy_seed), 24680, "new_game action sets the galaxy seed")
	var p := Game.player as Player
	t.ok(p != null and p.vessel != null, "new_game respawns the starter ship")
	t.eq(p.system_id if p != null else -1, 3, "new_game places the player in the requested system")
	var sys := Game.system as StarSystem
	t.ok(sys != null and sys.sid == 3, "new_game rebuilds the requested system")
	# Load action with a nonexistent slot reports gracefully (no crash).
	main.call("_apply_menu_action", {"action": "load", "slot": "__no_such_slot__"})
	await t.step(2)
	t.ok(Game.player != null, "failed load leaves the running game intact")
	await t.step(1)
	main.queue_free()
	await t.step(3)
	Game.galaxy_seed = prev_seed
