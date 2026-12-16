extends RefCounted
## Milestone 8 GI-on/off comparison + rough frame-time scenario for the real game world.
##
##   tools\godot.cmd --path . --quit-after 900 res://tests/shot.tscn -- --arena=empty ^
##       --script=res://tests/scenarios/polish_gi.gd --gion=1 --pgi=interior --frames=30 ^
##       --size=1600x900 --out=tests/reports/polish_gi_interior_on.png
## Arguments after "--":
##   --gion=0|1       GI toggle for this run (default 1)
##   --pgi=interior|planet|orbit   scene to show (default interior)
##   --pbench=1       measure average frame time (vsync off) and print BENCH line
##   --pbiome/--pseed/--pradius/--pzoom/--ptod/--poff/--pfind   planet surface options

const SURFACE_ZOOM := 0.8

func _arg(prefix: String, def: String = "") -> String:
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with(prefix):
			return a.substr(prefix.length())
	return def

func _parse_vec(s: String, def: Vector2) -> Vector2:
	var parts := s.split(",")
	if parts.size() == 2:
		return Vector2(float(parts[0]), float(parts[1]))
	return def

func setup(root: Node) -> void:
	var tree: SceneTree = root.get_tree()
	for i: int in 8:
		await tree.process_frame
	var gi_on := _arg("--gion=", "1") != "0"
	var mode := _arg("--pgi=", "interior")
	# Apply settings in memory (do not touch the user's saved settings file).
	Settings.set_value("gfx_preset", "High", false)
	Settings.set_value("gi", gi_on, false)
	Settings.set_value("glow", true, false)
	Settings.set_value("shadows", true, false)
	Settings.set_value("particles", 1.0, false)
	Settings.set_value("debris", true, false)
	Settings.set_value("res_scale", 1.0, false)
	Settings.set_value("vsync", false, false)
	Settings.apply()

	var hud_layer := root.get_node_or_null("HUD")
	if hud_layer != null:
		(hud_layer as CanvasLayer).visible = false
	var ui_layer := root.get_node_or_null("UI")
	if ui_layer != null:
		(ui_layer as CanvasLayer).visible = false

	if mode == "interior":
		await _setup_interior(tree)
	elif mode == "planet":
		await _setup_planet(tree)
	else:
		await _setup_orbit(tree)

	# Let GI rebuild/stream and the scene settle.
	for i: int in 40:
		await tree.process_frame

	var main: Node = Game.main
	var gi: GI = null
	var bridge: GIBridge = null
	if main != null and is_instance_valid(main):
		gi = main.get("gi") as GI
		bridge = main.get("gi_bridge") as GIBridge
	if gi != null and bridge != null:
		print("polish_gi: mode=%s gi_on=%s active=%s built_q=%d passes=%d occluders=%d emitters=%d vessels=%d interior=%d terrain=%d flashes=%d" % [
			mode, str(gi_on), str(gi.is_active()), gi.get_built_quality(), gi.get_pass_count(),
			gi.get_occluder_count(), gi.get_emitter_count(), bridge.last_vessels,
			bridge.last_interior_occluders, bridge.last_terrain_occluders, bridge.last_flash_emitters])
	if _arg("--pbench=", "0") == "1":
		await _bench(tree, mode, gi_on)

func _bench(tree: SceneTree, mode: String, gi_on: bool) -> void:
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	for i: int in 10:
		await tree.process_frame
	var n: int = 180
	var t0: int = Time.get_ticks_usec()
	for i: int in n:
		await RenderingServer.frame_post_draw
	var elapsed: float = float(Time.get_ticks_usec() - t0) / 1000.0
	print("BENCH mode=%s gi_on=%s avg_ms=%.3f fps=%.1f frames=%d" % [mode, str(gi_on), elapsed / float(n), float(n) * 1000.0 / maxf(elapsed, 0.001), n])

func _setup_orbit(tree: SceneTree) -> void:
	for i: int in 20:
		await tree.process_frame

func _setup_interior(tree: SceneTree) -> void:
	var player: Player = Game.player as Player
	if player == null:
		return
	var v: Vessel = player.vessel
	if v == null or not is_instance_valid(v):
		v = player.spawn_ship(ExampleDesigns.starter_ship(), Vector2.ZERO)
	else:
		v.setup(ExampleDesigns.starter_ship(), {"team": C.TEAM_PLAYER, "pos": Vector2.ZERO, "rot": 0.0})
		player.set_vessel(v)
	if v == null:
		return
	v.linear_velocity = Vector2.ZERO
	v.angular_velocity = 0.0
	# On-foot framing of the whole starter interior with every room revealed (same setup as
	# interior_demo.gd, but through the live main world so GIBridge submits the interior).
	Game.set_player_mode(C.PM_ON_FOOT)
	var inter: ShipInterior = v.get_interior()
	v.interior_visible = true
	inter.hatches_enabled = true
	inter.visible_rooms.clear()
	for rid_v: Variant in inter.rooms:
		inter.visible_rooms[int(rid_v)] = true
	inter.mark_dirty()
	var cam: CameraRig = Game.camera as CameraRig
	if cam != null:
		cam.set_target(v)
		cam.reset_zoom_nudge()
		cam._zoom_current = CameraRig.ON_FOOT_ZOOM
		cam.zoom = Vector2(CameraRig.ON_FOOT_ZOOM, CameraRig.ON_FOOT_ZOOM)
	for i: int in 6:
		await tree.process_frame

func _setup_planet(tree: SceneTree) -> void:
	var wv: SubViewport = Game.world_viewport
	if wv == null:
		wv = root_viewport(tree).get_node_or_null("WorldViewport") as SubViewport
	if wv == null:
		return
	if Game.world != null and Game.world is Node2D:
		(Game.world as Node2D).visible = false
	for v_v: Variant in tree.get_nodes_in_group("vessels"):
		if v_v is Node2D:
			(v_v as Node2D).visible = false
	if Game.fx != null and Game.fx is Node2D:
		(Game.fx as Node2D).visible = false
	var cam := Camera2D.new()
	cam.name = "PolishPlanetShotCam"
	cam.process_callback = Camera2D.CAMERA2D_PROCESS_PHYSICS
	wv.add_child(cam)
	var biome_id := _arg("--pbiome=", "verdant")
	var seed_v := int(_arg("--pseed=", "424242"))
	var radius := float(_arg("--pradius=", "9000"))
	var zoom := float(_arg("--pzoom=", "0.8"))
	var off := _parse_vec(_arg("--poff=", "520,-260"), Vector2(520.0, -260.0))
	var tod := float(_arg("--ptod=", "0.32"))
	var planet := Planet.new()
	planet.name = "PolishShotPlanet"
	planet.setup(seed_v, biome_id, radius, Vector2.ZERO, {"name": "Shot"})
	wv.add_child(planet)
	var find_kind := _arg("--pfind=", "")
	if find_kind != "":
		var gen: TerrainGen = planet.gen
		var wt := planet.world_to_tile(off)
		for ring: int in range(0, 260, 3):
			var hit := false
			for a: int in 18:
				var ang := float(a) * TAU / 18.0
				var tx := wt.x + int(round(cos(ang) * float(ring)))
				var ty := wt.y + int(round(sin(ang) * float(ring)))
				var tid := gen.tile_id(tx, ty)
				if tid <= 0:
					continue
				var fl := TileWorld.flags_of(tid)
				var ok := false
				match find_kind:
					"liquid":
						ok = tid == gen.liquid_id
					"hazard":
						ok = (fl & C.T_HAZARD) != 0
					"ore":
						ok = gen.ore_ids.has(tid)
					"wall":
						ok = (fl & C.T_SOLID) != 0 and not gen.ore_ids.has(tid)
					"special":
						ok = tid == gen.special_id
				if ok:
					off = planet.tile_to_world(tx, ty) + Vector2(0.0, 40.0)
					hit = true
					break
			if hit:
				break
	cam.position = off
	cam.zoom = Vector2(zoom, zoom)
	cam.make_current()
	cam.reset_smoothing()
	planet.set_view_mode("surface")
	planet.day_length = 100000.0
	planet.time_of_day = tod
	for i: int in 12:
		await tree.process_frame
		planet.update_streaming(off, Vector2(float(wv.size.x), float(wv.size.y)) / zoom, zoom)
	var main: Node = Game.main
	if main != null and is_instance_valid(main):
		var bridge: GIBridge = main.get("gi_bridge") as GIBridge
		if bridge != null:
			bridge.refresh_planets()

func root_viewport(tree: SceneTree) -> Window:
	return tree.root
