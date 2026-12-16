extends RefCounted
## Screenshot scenario: normal gameplay in the home system, spawned near the main station, ship
## facing the station. Uses the Planet stand-in when src/world/planet.gd is not present.

const TEST_PLANET := "res://tests/scenarios/galaxy_test_planet.gd"

func setup(root: Node) -> void:
	var tree := root.get_tree()
	await tree.process_frame
	await _ensure_planets(tree)
	var sys := Game.system as StarSystem
	if sys == null:
		return
	var p := Game.player as Player
	# Hover just west of the main station, nose pointed at it, so both fill the frame.
	var pos := sys.main_station_pos + Vector2(-760.0, 130.0)
	var rot := (sys.main_station_pos - pos).angle()
	p.enter_system(sys.sid, pos, rot)
	await tree.process_frame
	await tree.process_frame

func _ensure_planets(tree: SceneTree) -> void:
	if ResourceLoader.exists("res://src/world/planet.gd"):
		return
	StarSystem.planet_script_override = load(TEST_PLANET) as GDScript
	var sys := Game.system as StarSystem
	if sys != null:
		sys.setup(sys.galaxy, sys.sid)
	await tree.process_frame
