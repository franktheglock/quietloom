extends RefCounted
## Screenshot scenario: a biome's surface LOD, centred on a camera inside the planet disc.
## Owned by the terrain worker; run through tests/shot.tscn:
##   tools\godot.cmd --path . --quit-after 900 res://tests/shot.tscn -- \
##       --script=res://tests/scenarios/planet_surface.gd --frames=150 \
##       --out=tests/reports/planet_verdant.png --pbiome=verdant --ptod=0.3
## Options after "--": --pbiome=ID --pseed=N --pradius=PX --ptod=0..1 --pzoom=Z --poff=X,Y
##                    --pweather=ID (rain, blizzard, sandstorm, ...), --phour=HUD off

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
	for i in 6:
		await tree.process_frame
	Settings.set_value("gfx_preset", "High", false)
	Settings.set_value("particles", 1.0, false)
	Settings.set_value("glow", true, false)
	Settings.set_value("shadows", true, false)
	# hide the flight HUD and default arena
	var hud_layer := root.get_node_or_null("HUD")
	if hud_layer != null:
		(hud_layer as CanvasLayer).visible = false
	var ui_layer := root.get_node_or_null("UI")
	if ui_layer != null:
		(ui_layer as CanvasLayer).visible = false
	if Game.world != null and Game.world is Node2D:
		(Game.world as Node2D).visible = false
	for v_v: Variant in tree.get_nodes_in_group("vessels"):
		if v_v is Node2D:
			(v_v as Node2D).visible = false
	if Game.fx != null and Game.fx is Node2D:
		(Game.fx as Node2D).visible = false
	var wv: SubViewport = Game.world_viewport
	if wv == null:
		wv = root.get_node_or_null("WorldViewport") as SubViewport
	if wv == null:
		push_error("planet_surface: no WorldViewport")
		return
	var cam := Camera2D.new()
	cam.name = "PlanetShotCam"
	wv.add_child(cam)
	cam.make_current()
	var biome_id := _arg("--pbiome=", "verdant")
	var seed_v := int(_arg("--pseed=", "424242"))
	var radius := float(_arg("--pradius=", "9000"))
	var zoom := float(_arg("--pzoom=", "0.8"))
	var off := _parse_vec(_arg("--poff=", "520,-260"), Vector2(520.0, -260.0))
	var tod := float(_arg("--ptod=", "0.32"))
	var planet := Planet.new()
	planet.name = "ShotPlanet"
	planet.setup(seed_v, biome_id, radius, Vector2.ZERO, {"name": "Shot"})
	wv.add_child(planet)
	# optional: recentre the camera on the nearest tile of a given kind
	var find_kind := _arg("--pfind=", "")
	if find_kind != "":
		var gen: TerrainGen = planet.gen
		var wt := planet.world_to_tile(off)
		for ring in range(0, 260, 3):
			var hit := false
			for a in 18:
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
	cam.reset_smoothing()
	planet.set_view_mode("surface")
	planet.day_length = 100000.0
	planet.time_of_day = tod
	var view_world := Vector2(float(wv.size.x), float(wv.size.y)) / zoom
	planet.update_streaming(off, view_world, zoom)
	var weather_id := _arg("--pweather=", "")
	if weather_id != "":
		planet.weather.force_weather(weather_id, 100.0)
	# keep streaming around the camera in case the first frames resized the viewport
	for i in 10:
		await tree.process_frame
		planet.update_streaming(off, Vector2(float(wv.size.x), float(wv.size.y)) / zoom, zoom)
