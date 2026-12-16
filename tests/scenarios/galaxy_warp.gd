extends RefCounted
## Screenshot scenario: starts a warp jump to the nearest reachable system and returns once the
## transition overlay reaches `--at=<seconds>` (default 0.8; the jump lasts 2.2 s, midpoint 1.1 s):
##   --at=0.75  entering-warp streaks
##   --at=1.06  midpoint white flash
##   --at=1.38  system name card
## Use with `--frames=2` on tests/shot.tscn.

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
	await tree.process_frame
	var galaxy := p.current_galaxy()
	if galaxy == null:
		return
	var st := p.warp_stats()
	var reach := galaxy.within_range(p.system_id, int(st.get("range", 0)))
	var target := -1
	var fuel := int(st.get("fuel", 0))
	for rid: int in reach:
		if galaxy.fuel_cost(p.system_id, rid) <= fuel:
			target = rid
			break
	if target < 0:
		return
	var at := 0.8
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--at="):
			at = float(a.substr(5))
	p.begin_warp(target)
	var overlay := root.get("warp_overlay") as WarpOverlay
	if overlay == null:
		return
	for i in 600:
		await tree.process_frame
		if overlay.get("_warp_elapsed") >= at:
			break

func _ensure_planets(tree: SceneTree) -> void:
	if ResourceLoader.exists("res://src/world/planet.gd"):
		return
	StarSystem.planet_script_override = load(TEST_PLANET) as GDScript
	var sys := Game.system as StarSystem
	if sys != null:
		sys.setup(sys.galaxy, sys.sid)
	await tree.process_frame
