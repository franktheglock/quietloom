extends RefCounted
## Screenshot scenario: inspection view of the homeworld's orbit disc ("orb") from space with a
## free camera zoomed far out (0.032), showing continents/bands and the atmosphere rim.

const TEST_PLANET := "res://tests/scenarios/galaxy_test_planet.gd"

func setup(root: Node) -> void:
	var tree := root.get_tree()
	await tree.process_frame
	await _ensure_planets(tree)
	var sys := Game.system as StarSystem
	if sys == null:
		return
	var p := Game.player as Player
	p.enter_system(sys.sid, sys.spawn_point, 0.0)
	var entry := _homeworld(sys)
	if entry.is_empty():
		return
	entry["orbit_period"] = 1.0e9   # hold the planet still for a stable screenshot frame
	var c: Vector2 = entry["center"]
	var r := float(entry["radius"])
	var cam := Game.camera as CameraRig
	cam.set_process(false)
	# Keep the camera well outside the streaming radius so the planet stays in orbit view (no
	# terrain chunks) while still filling the frame at this inspection zoom.
	var zoom := 300.0 / r
	cam.global_position = c + Vector2(r + 6200.0, 0.0)
	cam.offset = Vector2.ZERO
	cam.zoom = Vector2(zoom, zoom)
	await tree.process_frame
	await tree.process_frame

func _homeworld(sys: StarSystem) -> Dictionary:
	for entry: Dictionary in sys.body_entries:
		if str(entry.get("kind", "")) == "planet":
			var b := str(entry.get("biome", ""))
			if b == "verdant" or b == "desert":
				return entry
	for entry2: Dictionary in sys.body_entries:
		if str(entry2.get("kind", "")) == "planet":
			return entry2
	return {}

func _ensure_planets(tree: SceneTree) -> void:
	if ResourceLoader.exists("res://src/world/planet.gd"):
		return
	StarSystem.planet_script_override = load(TEST_PLANET) as GDScript
	var sys := Game.system as StarSystem
	if sys != null:
		sys.setup(sys.galaxy, sys.sid)
	await tree.process_frame
