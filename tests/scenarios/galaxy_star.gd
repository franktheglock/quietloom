extends RefCounted
## Screenshot scenario: inspection view of the star (free camera at the system centre, zoom 0.16)
## with the player's ship hovering just outside the lethal radius for scale.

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
	var ship_pos := sys.star_pos + Vector2(sys.star_radius() * 1.9, sys.star_radius() * 0.38)
	p.place_ship(ship_pos, (sys.star_pos - ship_pos).angle())
	var cam := Game.camera as CameraRig
	cam.set_process(false)
	cam.global_position = sys.star_pos
	cam.offset = Vector2.ZERO
	cam.zoom = Vector2(0.16, 0.16)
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
