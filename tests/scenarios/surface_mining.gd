extends RefCounted
## Screenshot scenario: on the planet surface next to the landed ship, holding the mining beam
## on an ore vein with a pickup toast from the previous vein still visible.
##
##   tools\godot.cmd --path . --quit-after 400 res://tests/shot.tscn -- ^
##       --script=res://tests/scenarios/surface_mining.gd --frames=1 --size=1600x900 ^
##       --out=tests/reports/surface_mining.png

func setup(root: Node) -> void:
	var tree := root.get_tree()
	for i in 8:
		await tree.process_frame
	Settings.set_value("gfx_preset", "High", false)
	Settings.set_value("glow", true, false)
	var sys := Game.world as StarSystem
	var player := Game.player as Player
	if sys == null or player == null:
		return
	# Homeworld: prefer a lush verdant planet.
	var entry: Dictionary = {}
	for e: Dictionary in sys.body_entries:
		if str(e.get("kind", "")) == "planet" and str(e.get("biome", "")) == "verdant":
			entry = e
			break
	if entry.is_empty():
		for e2: Dictionary in sys.body_entries:
			if str(e2.get("kind", "")) == "planet":
				entry = e2
				break
	if entry.is_empty() or player.vessel == null:
		return
	entry["orbit_period"] = 1.0e9
	var planet := entry["node"] as Planet
	if planet == null:
		return
	var footprint := float(player._landing_footprint(player.vessel))
	var pcenter: Vector2 = planet.center
	var pradius := float(planet.radius)
	var com_v: Variant = player.vessel.stats.get("com", Vector2.ZERO)
	var com: Vector2 = com_v if com_v is Vector2 else Vector2.ZERO
	var spot := Vector2.INF
	for ring_i in 8:
		var frac := 0.72 - 0.08 * float(ring_i)
		for a_i in 24:
			var ang := TAU * float(a_i) / 24.0
			var cand := pcenter + Vector2(cos(ang), sin(ang)) * pradius * frac
			var chk: Variant = planet.call("landing_check", cand, footprint)
			if chk is Dictionary and bool((chk as Dictionary).get("ok", false)):
				spot = cand + com
				break
		if spot.is_finite():
			break
	if not spot.is_finite():
		return
	player.place_ship(spot, 0.0)
	await tree.physics_frame
	await tree.physics_frame
	if not player.request_land():
		return
	await tree.physics_frame
	await tree.physics_frame
	if not player.enter_on_foot():
		return
	var inv := Inventory.current()
	if inv == null:
		return
	inv.bank.clear()
	inv.add("ferrite_plate", 6)
	inv.add("ferrite_ore", 12)
	inv.add("copper_ore", 5)
	inv.add("biomass", 8)
	inv.add("medkit", 2)
	inv.add_credits(340)
	var ch := player.character
	var ofp := player.onfoot
	if ch == null or ofp == null:
		return
	# Let the camera zoom and stream settle around the Character next to the ship.
	for i in 50:
		await tree.physics_frame
	var ship: Vessel = player.vessel
	var char_pos := ch.world_pos()
	var ship_c: Vector2 = ship.global_transform * (ship.stats.get("com", Vector2.ZERO) as Vector2)
	var away := char_pos - ship_c
	if away.length_squared() < 4.0:
		away = Vector2.RIGHT
	away = away.normalized()
	# Choose the dominant axis opposite the ship so the ship stays in frame behind the player.
	var dir := Vector2.RIGHT if absf(away.x) >= absf(away.y) else Vector2.DOWN
	if (dir.x < 0.0 and away.x > 0.0) or (dir.x > 0.0 and away.x < 0.0):
		dir = -dir
	if (dir.y < 0.0 and away.y > 0.0) or (dir.y > 0.0 and away.y < 0.0):
		dir = -dir
	var perp := Vector2(-dir.y, dir.x)
	var tc := planet.world_to_tile(char_pos)
	var t1 := tc + Vector2i(int(dir.x) * 2, int(dir.y) * 2)
	var t2 := t1 + Vector2i(int(perp.x), int(perp.y))
	var t3 := t1 - Vector2i(int(perp.x), int(perp.y))
	_place_tile(planet, t1, DB.tile_id("ore_ferrite"))
	_place_tile(planet, t2, DB.tile_id("ore_titanium"))
	_place_tile(planet, t3, DB.tile_id("ore_copper"))
	planet.store.consume_dirty()
	# Break the first vein with the real beam so a pickup toast appears, then hold the beam on
	# the second vein for the capture.
	var w1 := planet.tile_to_world(t1.x, t1.y)
	ofp.set_aim_override_world(w1)
	Input.action_press("aim")
	var before := inv.count("ferrite_ore")
	for i in 120:
		await tree.physics_frame
		if inv.count("ferrite_ore") > before:
			break
	Input.action_release("aim")
	await tree.physics_frame
	await tree.physics_frame
	var w2 := planet.tile_to_world(t2.x, t2.y)
	ofp.set_aim_override_world(w2)
	Input.action_press("aim")
	for i in 16:
		await tree.physics_frame

func _place_tile(planet: Planet, tc: Vector2i, id: int) -> void:
	planet._ensure_tile_loaded(tc.x, tc.y)
	planet.world.set_tile(tc.x, tc.y, id)
	planet.store.record_edit(tc.x, tc.y, id)
