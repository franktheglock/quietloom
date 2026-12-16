extends RefCounted
## Screenshot tour for the builder screen (windowed, driven through tests/shot.tscn).
##
##   tools\godot.cmd --path . --quit-after 3000 res://tests/shot.tscn -- ^
##       --script=res://tests/scenarios/builder_tour.gd --builder=starter --frames=20 ^
##       --size=1920x1080 --out=tests/out/builder_starter.png
##
## --builder=<variant>: starter | gunship | gunship_inspector | big150 | huge5000 |
##                      export | import | load | tooltip | invalid | drone

func _arg(prefix: String, fallback: String) -> String:
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with(prefix):
			return a.substr(prefix.length())
	return fallback

func _build_big150() -> ShipDesign:
	# 15 x 10 = 150 single-cell parts: a proper warship with systems, weapons, thrusters, logic.
	var d := ShipDesign.new()
	d.name = "Atlas Heavy Cruiser"
	d.kind = "ship"
	d.paint = 1
	var overrides := {
		# aft column: engines and RCS
		Vector2i(0, 0): ["armor", 0], Vector2i(0, 1): ["thruster_m", 0], Vector2i(0, 2): ["hull", 0],
		Vector2i(0, 3): ["thruster_s", 0], Vector2i(0, 4): ["thruster_m", 0], Vector2i(0, 5): ["hull", 0],
		Vector2i(0, 6): ["thruster_s", 0], Vector2i(0, 7): ["thruster_m", 0], Vector2i(0, 8): ["rcs", 0],
		Vector2i(0, 9): ["armor", 0],
		# core engineering block
		Vector2i(3, 4): ["radiator", 0], Vector2i(3, 5): ["radiator", 0],
		Vector2i(4, 4): ["reactor_s", 0], Vector2i(5, 4): ["reactor_s", 0], Vector2i(6, 4): ["reactor_s", 0],
		Vector2i(4, 5): ["solar", 0], Vector2i(5, 5): ["battery", 0], Vector2i(6, 5): ["radiator", 0],
		Vector2i(2, 4): ["shield_s", 0], Vector2i(2, 5): ["shield_s", 0],
		Vector2i(7, 4): ["cockpit", 0], Vector2i(7, 3): ["sensor", 0], Vector2i(7, 5): ["gyro", 0],
		Vector2i(8, 3): ["logic_sensor", 0], Vector2i(8, 4): ["logic_gate", 0], Vector2i(8, 5): ["logic_timer", 0],
		Vector2i(9, 4): ["fuel_tank", 0], Vector2i(9, 5): ["cargo_s", 0], Vector2i(10, 4): ["medbay", 0],
		Vector2i(10, 5): ["cargo_s", 0], Vector2i(11, 4): ["cargo_s", 0], Vector2i(11, 5): ["repair_arm", 0],
		Vector2i(12, 4): ["cargo_s", 0], Vector2i(12, 5): ["brig", 0],
		# forward batteries
		Vector2i(13, 1): ["wpn_arc", 0], Vector2i(13, 3): ["wpn_autocannon", 0], Vector2i(13, 5): ["wpn_mine", 0],
		Vector2i(13, 7): ["wpn_pulse", 0], Vector2i(13, 8): ["hull_wedge", 0], Vector2i(13, 0): ["hull_wedge", 0],
		Vector2i(14, 0): ["hull_wedge", 0], Vector2i(14, 1): ["wpn_pulse", 0], Vector2i(14, 2): ["airlock", 0],
		Vector2i(14, 3): ["wpn_scatter", 0], Vector2i(14, 4): ["wpn_plasma", 0], Vector2i(14, 5): ["wpn_pulse", 0],
		Vector2i(14, 6): ["wpn_autocannon", 0], Vector2i(14, 7): ["wpn_arc", 0], Vector2i(14, 8): ["hull_wedge", 0],
		Vector2i(14, 9): ["hull_wedge", 0],
		# armour belt and details
		Vector2i(1, 0): ["hull_wedge", 0], Vector2i(2, 0): ["hull", 0], Vector2i(3, 0): ["armor", 0],
		Vector2i(4, 0): ["hull", 0], Vector2i(5, 0): ["hull", 0], Vector2i(6, 0): ["glass", 0],
		Vector2i(7, 0): ["hull", 0], Vector2i(8, 0): ["hull", 0], Vector2i(9, 0): ["armor", 0],
		Vector2i(10, 0): ["hull", 0], Vector2i(11, 0): ["hull", 0], Vector2i(12, 0): ["armor", 0],
		Vector2i(1, 9): ["hull_wedge", 0], Vector2i(2, 9): ["hull", 0], Vector2i(3, 9): ["armor", 0],
		Vector2i(4, 9): ["hull", 0], Vector2i(5, 9): ["hull", 0], Vector2i(6, 9): ["glass", 0],
		Vector2i(7, 9): ["hull", 0], Vector2i(8, 9): ["hull", 0], Vector2i(9, 9): ["armor", 0],
		Vector2i(10, 9): ["hull", 0], Vector2i(11, 9): ["hull", 0], Vector2i(12, 9): ["armor", 0],
		Vector2i(1, 4): ["hull", 0], Vector2i(1, 5): ["hull", 0], Vector2i(3, 3): ["hull", 0],
		Vector2i(4, 3): ["radiator", 0], Vector2i(5, 3): ["hull", 0], Vector2i(6, 3): ["reactor_s", 0],
		Vector2i(9, 3): ["hull", 0], Vector2i(10, 3): ["solar", 0], Vector2i(11, 3): ["hull", 0],
		Vector2i(12, 3): ["hull", 0], Vector2i(4, 6): ["hull", 0], Vector2i(5, 6): ["glass", 0],
		Vector2i(6, 6): ["hull", 0], Vector2i(3, 6): ["hull", 0], Vector2i(9, 6): ["hull", 0],
		Vector2i(10, 6): ["tractor", 0], Vector2i(11, 6): ["hull", 0], Vector2i(12, 6): ["hull", 0],
	}
	for y in 10:
		for x in 15:
			var c := Vector2i(x, y)
			var def_id := "hull"
			if overrides.has(c):
				def_id = str((overrides[c] as Array)[0])
			var uid := d.add_part(def_id, c, 0)
			if uid < 0:
				continue
			if c == Vector2i(13, 3):
				d.parts[uid]["mods"] = [{"id": "pierce", "n": 2}, {"id": "overcharge", "n": 1}]
			elif c == Vector2i(14, 3):
				d.parts[uid]["mods"] = [{"id": "fire", "n": 1}, {"id": "homing", "n": 2}]
			elif c == Vector2i(14, 4):
				d.parts[uid]["key"] = "part_1"
				d.parts[uid]["channel"] = "enemy_near"
			elif c == Vector2i(13, 1):
				d.parts[uid]["key"] = "part_2"
			elif c == Vector2i(8, 3):
				d.parts[uid]["custom"] = {"type": "enemy_in_range", "op": "<", "value": 600, "channel": "enemy_near"}
			elif c == Vector2i(8, 4):
				d.parts[uid]["custom"] = {"gate": "and", "in_a": "enemy_near", "in_b": "low_hull", "channel": "alert"}
			elif c == Vector2i(8, 5):
				d.parts[uid]["custom"] = {"interval": 2.0, "duty": 0.5, "channel": "blink"}
	return d

func _build_huge() -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "Leviathan Freighter"
	d.kind = "ship"
	d.paint = 6
	d.add_part("cockpit", Vector2i(0, 0))
	for y in 50:
		for x in 100:
			if x == 0 and y == 0:
				continue
			d.add_part("hull", Vector2i(x, y))
	return d

func setup(root: Node) -> void:
	var tree: SceneTree = root.get_tree()
	for i in 8:
		await tree.process_frame
	var variant := _arg("--builder=", "starter")
	var title := "Shipyard"
	var scr: Node = null
	match variant:
		"starter":
			scr = Game.player.open_builder()
		"gunship", "gunship_inspector", "gunship_mods", "export", "import", "load", "tooltip":
			scr = Game.ui.open("builder", {"design": ExampleDesigns.gunship(), "title": title})
		"big150", "logic_inspector":
			scr = Game.ui.open("builder", {"design": _build_big150(), "title": title})
		"huge5000":
			var t0 := Time.get_ticks_msec()
			scr = Game.ui.open("builder", {"design": _build_huge(), "title": title})
			print("BUILDER open huge5000 ms: ", Time.get_ticks_msec() - t0)
		"invalid":
			var bad := ExampleDesigns.gunship()
			bad.add_part("hull", Vector2i(30, 30))
			bad.remove_part(bad.part_at(Vector2i(4, 3)))
			scr = Game.ui.open("builder", {"design": bad, "title": title})
		"drone":
			scr = Game.ui.open("builder", {"design": ExampleDesigns.starter_drone(), "title": "Drone Bay"})
		"mirror":
			var md := ShipDesign.new()
			md.name = "Mirror Demo"
			md.kind = "ship"
			md.add_part("cockpit", Vector2i(3, 1))
			md.add_part("hull", Vector2i(2, 1))
			md.add_part("hull", Vector2i(4, 1))
			md.add_part("thruster_s", Vector2i(3, 2))
			scr = Game.ui.open("builder", {"design": md, "title": "Shipyard"})
	for i in 6:
		await tree.process_frame
	if scr == null:
		push_error("builder_tour: builder screen did not open")
		return
	var hud_hidden: Variant = Game.hud.get("_cursor_hidden")
	print("BUILDER state paused=%s player_mode=%d mouse_mode=%d hud_cursor_hidden=%s" % [str(tree.paused), Game.player_mode, Input.get_mouse_mode(), str(hud_hidden)])
	if variant == "mirror":
		scr.model.mirror_x(true)
		scr._on_palette_part_selected("hull")
		var mm := InputEventMouseMotion.new()
		mm.position = scr.canvas.world_to_screen(Vector2(5.5 * 32.0, 1.5 * 32.0))
		scr.canvas._gui_input(mm)
		await tree.process_frame
	elif variant == "gunship_inspector":
		var uid: int = scr.model.design.part_at(Vector2i(7, 1))
		if uid != 0:
			scr.canvas.set_selected(uid)
			await tree.process_frame
	elif variant == "gunship_mods":
		var uidm: int = scr.model.design.part_at(Vector2i(7, 1))
		if uidm != 0:
			scr.canvas.set_selected(uidm)
			await tree.process_frame
			scr.inspector._scroll.scroll_vertical = 260
			await tree.process_frame
	elif variant == "logic_inspector":
		var uid_l: int = scr.model.design.part_at(Vector2i(8, 3))
		if uid_l != 0:
			scr.canvas.set_selected(uid_l)
			await tree.process_frame
			scr.inspector._scroll.scroll_vertical = 230
			await tree.process_frame
	elif variant == "export":
		scr.open_export_dialog()
		await tree.process_frame
	elif variant == "import":
		scr.open_import_dialog()
		await tree.process_frame
		scr._dlg_import_text.text = "this is not a blueprint"
		scr._on_import_pressed()
		await tree.process_frame
	elif variant == "load":
		scr.open_load_dialog()
		await tree.process_frame
	elif variant == "tooltip":
		scr._show_tooltip_for_part("reactor_l")
		await tree.process_frame
		scr._position_tooltip()
		await tree.process_frame
	for i in 4:
		await tree.process_frame
