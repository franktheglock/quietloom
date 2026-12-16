extends RefCounted
## Screenshot scenario: ship hovering inside the homeworld's atmosphere near the rim, facing the
## planet, so the camera zoom ramps up, the atmosphere tint overlay fades in and terrain chunks
## stream in under the camera. Optional user arg `--alt=<0..1>` picks the altitude in the ring.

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
	var atmo := float(entry.get("atmo_height", r * 0.18))
	var alt := 0.20
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--alt="):
			alt = clampf(float(a.substr(6)), 0.0, 0.95)
	var dir := Vector2(0.45, -0.89).normalized()
	var pos := c + dir * (r + atmo * alt)
	var rot := (c - pos).angle()
	p.place_ship(pos, rot)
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
