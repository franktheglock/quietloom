extends RefCounted
## Screenshot scenario: landed on the homeworld's surface. Places the ship over solid ground
## inside the disc and lands through the real landing check.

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
	var planet := entry["node"] as Node2D
	var c: Vector2 = entry["center"]
	var r := float(entry["radius"])
	var footprint := float(p._landing_footprint(p.vessel))
	var rot_l := 0.35
	# Landing checks look at vessel.global_position (the vessel origin); place_ship takes the COM.
	var com_v: Variant = p.vessel.stats.get("com", Vector2.ZERO)
	var com_l: Vector2 = com_v if com_v is Vector2 else Vector2.ZERO
	var com_off := com_l.rotated(rot_l)
	# Prefer a spot close to the planet centre clearing; fall back to scanning outward.
	var spot := Vector2.INF
	var prefer := c + Vector2(-0.22, 0.12) * r
	var chk_v: Variant = planet.call("landing_check", prefer, footprint)
	if chk_v is Dictionary and bool((chk_v as Dictionary).get("ok", false)):
		spot = prefer
	if not spot.is_finite():
		for ring_i in 8:
			var frac := 0.18 + 0.1 * float(ring_i)
			for a_i in 16:
				var ang := TAU * float(a_i) / 16.0
				var cand := c + Vector2(cos(ang), sin(ang)) * r * frac
				var cv: Variant = planet.call("landing_check", cand, footprint)
				if cv is Dictionary and bool((cv as Dictionary).get("ok", false)):
					spot = cand
					break
			if spot.is_finite():
				break
	if not spot.is_finite():
		return
	p.place_ship(spot + com_off, rot_l)
	await tree.process_frame
	await tree.process_frame
	p.request_land()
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
