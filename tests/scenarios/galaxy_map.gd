extends RefCounted
## Screenshot scenario: opens the galaxy map from the home system. Pass `--select` (after `--`) to
## select the nearest reachable system first so the side panel shows the WARP button.

const TEST_PLANET := "res://tests/scenarios/galaxy_test_planet.gd"

func setup(root: Node) -> void:
	var tree := root.get_tree()
	await tree.process_frame
	await _ensure_planets(tree)
	var p := Game.player as Player
	var sys := Game.system as StarSystem
	if sys == null:
		return
	p.enter_system(sys.sid, sys.arrival_point, 0.0)
	var scr: Node = p.open_galaxy_map()
	await tree.process_frame
	var want_select := false
	for a: String in OS.get_cmdline_user_args():
		if a == "--select":
			want_select = true
	if want_select and scr is GalaxyMap:
		var map := scr as GalaxyMap
		var reach := map.reachable_ids()
		for rid: int in reach:
			var g := map._galaxy
			if g != null:
				if g.fuel_cost(p.system_id, rid) <= int(p.warp_stats().get("fuel", 0)):
					map.select_system(rid)
					break
				await tree.process_frame

func _ensure_planets(tree: SceneTree) -> void:
	if ResourceLoader.exists("res://src/world/planet.gd"):
		return
	StarSystem.planet_script_override = load(TEST_PLANET) as GDScript
	var sys := Game.system as StarSystem
	if sys != null:
		sys.setup(sys.galaxy, sys.sid)
	await tree.process_frame
