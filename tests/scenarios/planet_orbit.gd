extends RefCounted
## Screenshot scenario: a planet in orbit mode (the procedural orb disc, terminator, atmosphere
## halo, background starfield) together with a couple of moons / planets for scale.
##   tools\godot.cmd --path . --quit-after 600 res://tests/shot.tscn -- \
##       --script=res://tests/scenarios/planet_orbit.gd --frames=90 --out=tests/reports/planet_orbit.png

func setup(root: Node) -> void:
	var tree: SceneTree = root.get_tree()
	for i in 6:
		await tree.process_frame
	Settings.set_value("gfx_preset", "High", false)
	Settings.set_value("glow", true, false)
	var hud_layer := root.get_node_or_null("HUD")
	if hud_layer != null:
		(hud_layer as CanvasLayer).visible = false
	var ui_layer := root.get_node_or_null("UI")
	if ui_layer != null:
		(ui_layer as CanvasLayer).visible = false
	for v_v: Variant in tree.get_nodes_in_group("vessels"):
		if v_v is Node2D:
			(v_v as Node2D).visible = false
	var wv: SubViewport = Game.world_viewport
	if wv == null:
		wv = root.get_node_or_null("WorldViewport") as SubViewport
	if wv == null:
		push_error("planet_orbit: no WorldViewport")
		return
	# keep only the arena's parallax star background
	if Game.world != null and Game.world is Node2D:
		(Game.world as Node2D).visible = true
		var bg: Variant = Game.world.get("background")
		for c: Node in Game.world.get_children():
			if c is CanvasItem:
				(c as CanvasItem).visible = c == bg
	if Game.fx != null and Game.fx is Node2D:
		(Game.fx as Node2D).visible = false
	var cam := Camera2D.new()
	cam.name = "PlanetOrbitCam"
	wv.add_child(cam)
	cam.make_current()
	var main_p := Planet.new()
	main_p.setup(20260417, "verdant", 9000.0, Vector2(-6000.0, 200.0), {"name": "Loom"})
	wv.add_child(main_p)
	var moon := Planet.new()
	moon.setup(777001, "barren", 2600.0, Vector2(6200.0, 7600.0), {"kind": "moon", "name": "Ash"})
	wv.add_child(moon)
	var volc := Planet.new()
	volc.setup(313377, "volcanic", 3600.0, Vector2(-3200.0, 14200.0), {"name": "Cinder"})
	wv.add_child(volc)
	var gas := Planet.new()
	gas.setup(551199, "ocean", 4200.0, Vector2(10600.0, -2600.0), {"name": "Tide"})
	wv.add_child(gas)
	for p: Planet in [main_p, moon, volc, gas]:
		p.set_view_mode("orbit")
		p.day_length = 100000.0
		p.time_of_day = 0.25
	cam.position = Vector2(0.0, 1500.0)
	cam.zoom = Vector2(0.036, 0.036)
	cam.reset_smoothing()
	for i in 8:
		await tree.process_frame
