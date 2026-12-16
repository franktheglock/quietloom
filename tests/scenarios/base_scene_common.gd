extends RefCounted
## Shared setup for the base_* screenshot scenarios: boots the galaxy main, flattens a build
## patch on a verdant homeworld, places a fully powered outpost (core, 4 solar panels, refiner,
## storage vault, lamp, turret, battery, wall, auto-miner on ore veins), lands the ship on the
## landing pad, steps out and positions the camera on the pad seam. Returns the scene handles.

func build(main_node: Node, opts: Dictionary = {}) -> Dictionary:
	var tree := main_node.get_tree()
	for i in 8:
		await tree.process_frame
	Settings.set_value("gfx_preset", "High", false)
	Settings.set_value("glow", true, false)
	var sys := Game.world as StarSystem
	var player := Game.player as Player
	if sys == null or player == null or player.vessel == null:
		return {}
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
	if entry.is_empty():
		return {}
	entry["orbit_period"] = 1.0e9
	var planet := entry["node"] as Planet
	if planet == null:
		return {}
	var inv := Inventory.current()
	if inv == null:
		return {}
	inv.bank.clear()
	inv.credits = 0
	for rid: String in ["ferrite_plate", "copper_wire", "carbon_fiber", "sulfur", "silicate", "glass"]:
		inv.add(rid, 500)
	var bases := Game.get_meta("bases") as BaseManager if Game.has_meta("bases") else null
	if bases == null:
		return {}
	# Build patch on the homeworld: a fixed tile offset from the planet-centre tile.
	var pt := planet.world_to_tile(planet.center) + Vector2i(24, 18)
	for ox in range(-7, 6):
		for oy in range(-5, 5):
			# keep the whole patch inside the disc and free of existing settlements
			var w := planet.tile_to_world(pt.x + ox, pt.y + oy)
			if w.distance_to(planet.center) > planet.radius * 0.55:
				pt = planet.world_to_tile(planet.center) + Vector2i(12, 10)
				break
	_flatten_rect(planet, pt + Vector2i(-12, -11), pt + Vector2i(18, 5))
	planet.time_of_day = 0.25
	planet.day_length = 1.0e9
	# Base modules relative to pad centre tile pt. The starter ship spans roughly
	# x -87..137 px / y -76..20 px around its COM on the pad, so the outpost sits to its right.
	var layout: Array = [
		["outpost_core", Vector2i(10, -1)],
		["solar_panel", Vector2i(10, -4)],
		["solar_panel", Vector2i(11, -4)],
		["solar_panel", Vector2i(12, -4)],
		["solar_panel", Vector2i(13, -4)],
		["storage_vault", Vector2i(14, -3)],
		["refiner", Vector2i(14, -1)],
		["lamp", Vector2i(16, -4)],
		["turret", Vector2i(16, -2)],
		["battery", Vector2i(16, -1)],
		["wall", Vector2i(16, 0)],
		["lamp", Vector2i(16, 1)],
		["miner", Vector2i(10, 2)],
		["landing_pad", Vector2i(-1, -1)],
	]
	var base_id := ""
	var base: PlayerBase = null
	for item_v: Variant in layout:
		var item: Array = item_v
		var pid := str(item[0])
		var rel: Vector2i = item[1]
		var origin := pt + rel
		var res := bases.place_part(base_id, pid, origin, planet)
		if not bool(res.get("ok", false)):
			print("base_scene_common: place %s failed: %s" % [pid, str(res.get("reason", ""))])
			continue
		if base_id == "":
			base_id = str(res.get("base_id", ""))
			base = bases.base_by_id(base_id)
	if base == null:
		return {}
	# Ore veins around the auto-miner (solid terrain tiles, placed after modules; kept to the
	# right of the pad so they do not sit under the landed ship's footprint check).
	_set_tile(planet, pt + Vector2i(11, 2), DB.tile_id("ore_ferrite"))
	_set_tile(planet, pt + Vector2i(10, 3), DB.tile_id("ore_copper"))
	_set_tile(planet, pt + Vector2i(11, 3), DB.tile_id("ore_titanium"))
	# Land the ship on the landing pad.
	var pad_center := BaseBuild.rect_center(planet, pt + Vector2i(-1, -1), Vector2i(3, 3))
	player.place_ship(pad_center, 0.0)
	await tree.physics_frame
	await tree.physics_frame
	if not player.request_land():
		var chk_dbg: Variant = planet.call("landing_check", player.vessel.global_position, player._landing_footprint(player.vessel))
		print("base_scene_common: request_land failed chk=", chk_dbg, " pt=", pt, " tile=", planet.world_to_tile(player.vessel.global_position))
		return {}
	await tree.physics_frame
	await tree.physics_frame
	if not player.enter_on_foot():
		print("base_scene_common: enter_on_foot failed")
		return {}
	await tree.physics_frame
	await tree.physics_frame
	var ch := player.character
	var ofp := player.onfoot
	if ch != null and is_instance_valid(ch):
		var stand := planet.tile_to_world(pt.x + 8, pt.y + 2)
		ch.interior_pos = stand
		player._place_character_world(stand)
		ch.vel = Vector2.ZERO
	# Let streaming and the on-foot camera zoom settle.
	var night := bool(opts.get("night", false))
	if night:
		planet.time_of_day = 0.75
		if base != null:
			base.battery = 120.0
	for i in 80:
		await tree.physics_frame
	# Keep the composition clean: remove creatures that happened to wander onto the player/base.
	var cpos := planet.tile_to_world(pt.x + 8, pt.y + 2)
	for cv: Variant in planet.get_creatures():
		if cv is Creature and is_instance_valid(cv):
			var c := cv as Creature
			if c.get_world_pos().distance_to(cpos) < 180.0 or c.get_world_pos().distance_to(pad_center) < 140.0:
				c.active = false
				planet.creatures.erase(c)
				if c.get_parent() != null:
					c.get_parent().remove_child(c)
				c.queue_free()
	# Keep the night battery fresh for the capture (full brightness lamps/emissives).
	if night:
		planet.time_of_day = 0.75
		if base != null:
			base.battery = 120.0
		await tree.physics_frame
	return {"planet": planet, "player": player, "ofp": ofp, "bases": bases, "base": base, "base_id": base_id, "pt": pt, "world_pos": pad_center, "inv": inv}

func _flatten_rect(planet: Planet, a: Vector2i, b: Vector2i) -> void:
	var ground_ids: Array = planet.gen.ground_ids.duplicate()
	if ground_ids.is_empty():
		ground_ids = [planet.gen.dirt_id]
	var dirt_id := int(planet.gen.dirt_id)
	if dirt_id > 0 and not ground_ids.has(dirt_id):
		ground_ids.append(dirt_id)
	for ty in range(a.y, b.y + 1):
		for tx in range(a.x, b.x + 1):
			planet._ensure_tile_loaded(tx, ty)
			var h := posmod(tx * 31 + ty * 17 + tx * ty * 3, 11)
			var idx := 0 if h < 5 else (1 if h < 9 else 2)
			idx = mini(idx, ground_ids.size() - 1)
			var gid := int(ground_ids[idx])
			planet.world.set_tile(tx, ty, gid)
			planet.store.record_edit(tx, ty, gid)
	planet.store.consume_dirty()

func _set_tile(planet: Planet, tc: Vector2i, tid: int) -> void:
	planet._ensure_tile_loaded(tc.x, tc.y)
	planet.world.set_tile(tc.x, tc.y, tid)
	planet.store.record_edit(tc.x, tc.y, tid)
	planet.store.consume_dirty()
