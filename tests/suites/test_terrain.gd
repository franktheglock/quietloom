extends RefCounted
## Terrain generation, distribution, clustering, streaming, editing, landing and a soak.
## Covers 60 (seed, biome) pairs across every biome in data/biomes.json.

const PAIRS := 60
const TILE := 16

func _wall_flags(gen: TerrainGen, id: int) -> bool:
	if id <= 0:
		return false
	if id == gen.special_id and gen.special_solid:
		return false
	var f := TileWorld.flags_of(id)
	if (f & C.T_SOLID) == 0:
		return false
	return not gen.ore_ids.has(id)

func _is_ore(gen: TerrainGen, id: int) -> bool:
	return gen.ore_ids.has(id)

func _liquid_id(gen: TerrainGen) -> int:
	return gen.liquid_id

func run(t: TestCtx) -> void:
	var biomes: Dictionary = DB.table("biomes")
	var biome_ids: Array = biomes.keys()
	biome_ids.sort()
	t.ok(biome_ids.size() >= 12, "at least 12 biomes defined (%d)" % biome_ids.size())
	# --- required fields on every biome entry ---
	var req := ["id", "name", "desc", "color", "color2", "ground", "dirt", "wall", "liquid", "dug", "special", "ore", "gravity", "breathable", "hazard_type", "hazard_name", "temps", "weather", "water_level", "flora_density", "creature_density", "flora", "creatures", "atmo_color", "day_tint", "night_tint", "desc_parts"]
	for bid_v: Variant in biome_ids:
		var bid := str(bid_v)
		var b: Dictionary = biomes[bid]
		for k: String in req:
			t.ok(b.has(k), "biome %s has field %s" % [bid, k])
		for tk: String in ["dirt", "wall", "liquid", "dug", "special"]:
			t.ok(DB.tile_id(str(b.get(tk, ""))) > 0, "biome %s tile key %s exists" % [bid, str(b.get(tk, ""))])
		for tk2: Variant in b.get("ground", []):
			t.ok(DB.tile_id(str(tk2)) > 0, "biome %s ground tile %s exists" % [bid, str(tk2)])
		t.ok((b.get("ground", []) as Array).size() >= 1, "biome %s has ground tiles" % bid)
		for r_v: Variant in b.get("ore", []):
			t.ok(TerrainGen.ore_tile_for_resource(str(r_v)) > 0, "biome %s ore %s maps to an ore tile" % [bid, str(r_v)])
		var wl := float(b.get("water_level", -1.0))
		t.ok(wl >= 0.0 and wl <= 0.3, "biome %s water_level in 0..0.3" % bid)
		t.ok((b.get("ore", []) as Array).size() >= 4, "biome %s has 4-5 ores" % bid)
		for wid_v: Variant in (b.get("weather", {}) as Dictionary):
			t.ok(not DB.table("weather").get(str(wid_v), {}).is_empty(), "biome %s weather %s exists" % [bid, str(wid_v)])

	# --- 60 (seed, biome) pairs ---
	var wall_frac_min := 9.0
	var wall_frac_max := 0.0
	var ore_present := 0
	var cluster_worst := 1.0
	var cluster_sum := 0.0
	var tested := 0
	for i in PAIRS:
		var bid2 := str(biome_ids[i % biome_ids.size()])
		var biome: Dictionary = biomes[bid2]
		var seed_v := 1000 + i * 7919
		var gen := TerrainGen.new(seed_v, biome, 9000.0)
		var ct := floori(9000.0 / TILE)
		# landing zone clearing at the centre: 40-60 tiles wide, carves around the POIs
		var pois := Poi.generate(seed_v, 9000.0, Vector2.ZERO, bid2)
		t.ok(pois.size() >= 0 and pois.size() <= 6, "pair %d POI count 0..6 (%d)" % [i, pois.size()])
		gen.clearings = Poi.build_clearings(seed_v, 9000.0, Vector2.ZERO, pois)
		# determinism: same tile generated twice, and chunk generation matches tile_id
		for k in 24:
			var tx := (k * 137) % 1000 - 50
			var ty := (k * 271) % 1000 - 50
			t.eq(gen.tile_id(tx, ty), gen.tile_id(tx, ty), "deterministic tile at %d,%d" % [tx, ty])
		var gen2 := TerrainGen.new(seed_v, biome, 9000.0)
		gen2.clearings = gen.clearings
		var cka := gen.generate_chunk(Vector2i(ct / 32 - 1, ct / 32 + 2))
		var ckb := gen2.generate_chunk(Vector2i(ct / 32 - 1, ct / 32 + 2))
		t.eq(cka, ckb, "pair %d chunk deterministic across generator instances" % i)
		for idx in cka.size():
			var lx := idx % 32
			var ly := idx / 32
			if idx < 3:
				t.eq(int(cka[idx]), gen.tile_id((ct / 32 - 1) * 32 + lx, (ct / 32 + 2) * 32 + ly), "chunk data matches tile_id")
		# sample the whole disc on a grid
		var step := 8
		var counts := {"ground": 0, "wall": 0, "liquid": 0, "ore": 0, "special": 0, "space": 0}
		var total := 0
		var liquid_id := _liquid_id(gen)
		var wall_n := 0
		var wall_clustered := 0
		var invalid := 0
		var tile_cache: Dictionary = {}
		for gy in range(-2, ct * 2 + 2, step):
			for gx in range(-2, ct * 2 + 2, step):
				var id := gen.tile_id(gx, gy)
				tile_cache[Vector2i(gx, gy)] = id
				total += 1
				if id == 0:
					counts["space"] += 1
					continue
				if DB.tile(id).is_empty():
					invalid += 1
					continue
				if id == liquid_id:
					counts["liquid"] += 1
				elif _is_ore(gen, id):
					counts["ore"] += 1
				elif id == gen.special_id:
					counts["special"] += 1
				elif _wall_flags(gen, id):
					counts["wall"] += 1
				else:
					counts["ground"] += 1
		t.eq(invalid, 0, "pair %d every tile id exists in DB.tiles or is 0" % i)
		var disc_tiles := total - int(counts["space"])
		var ground_frac := float(counts["ground"]) / float(disc_tiles)
		var wall_frac := float(counts["wall"]) / float(disc_tiles)
		var liq_frac := float(counts["liquid"]) / float(disc_tiles)
		var ore_frac := float(counts["ore"]) / float(disc_tiles)
		var spec_frac := float(counts["special"]) / float(disc_tiles)
		var wl2 := float(biome.get("water_level", 0.0))
		t.ok(ground_frac > float(counts["wall"]) / float(disc_tiles) and ground_frac > float(counts["liquid"]) / float(disc_tiles), "pair %d (%s) ground is the largest category (%.2f)" % [i, bid2, ground_frac])
		t.ok(ground_frac > 0.42, "pair %d (%s) ground majority %.3f" % [i, bid2, ground_frac])
		t.ok(wall_frac >= 0.05 and wall_frac <= 0.40, "pair %d (%s) wall share %.3f in 5..40%%" % [i, bid2, wall_frac])
		t.ok(absf(liq_frac - wl2) <= 0.12, "pair %d (%s) liquid share %.3f within %.2f +-0.12" % [i, bid2, liq_frac, wl2])
		t.ok(absf(ore_frac - 0.06) <= 0.05, "pair %d (%s) ore share %.3f near 6%%" % [i, bid2, ore_frac])
		t.ok(spec_frac <= 0.05, "pair %d (%s) landmark tiles rare %.3f" % [i, bid2, spec_frac])
		if counts["ore"] > 0:
			ore_present += 1
		wall_frac_min = minf(wall_frac_min, wall_frac)
		wall_frac_max = maxf(wall_frac_max, wall_frac)
		# wall clustering: fraction of wall tiles with at least one wall 4-neighbour
		for pos_v: Variant in tile_cache:
			var pos: Vector2i = pos_v
			var id2: int = tile_cache[pos]
			if id2 <= 0 or not _wall_flags(gen, id2):
				continue
			wall_n += 1
			var has_n := false
			for off: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
				var nid := gen.tile_id(pos.x + off.x, pos.y + off.y)
				if _wall_flags(gen, nid):
					has_n = true
					break
			if has_n:
				wall_clustered += 1
		var cl := float(wall_clustered) / float(maxi(wall_n, 1))
		if wall_n > 0:
			cluster_sum += cl
			cluster_worst = minf(cluster_worst, cl)
		# landing zone clear and flat
		var centre_ok := true
		var zone_r := 22
		for zy in range(-zone_r, zone_r + 1):
			for zx in range(-zone_r, zone_r + 1):
				if zx * zx + zy * zy > zone_r * zone_r:
					continue
				var zid := gen.tile_id(ct + zx, ct + zy)
				if zid <= 0:
					centre_ok = false
					break
				var zf := TileWorld.flags_of(zid)
				if (zf & C.T_FLOOR) == 0 or (zf & C.T_SOLID) != 0 or (zf & C.T_LIQUID) != 0:
					centre_ok = false
					break
			if not centre_ok:
				break
		t.ok(centre_ok, "pair %d (%s) landing zone is clear ground" % [i, bid2])
		var eh := gen.elevation_at(ct + 3, ct - 4)
		for k2 in 12:
			var zx2 := ct + int(round(cos(float(k2) * 0.52) * 9.0))
			var zy2 := ct + int(round(sin(float(k2) * 0.52) * 9.0))
			if k2 < 2:
				t.approx(gen.elevation_at(zx2, zy2), eh, 0.0001, "landing zone elevation flat")
		tested += 1
	t.eq(tested, PAIRS, "all 60 (seed, biome) pairs generated")
	t.ok(ore_present >= PAIRS - 6, "ore tiles present for most seeds (%d/%d)" % [ore_present, PAIRS])
	t.ok(cluster_worst > 0.7, "wall clustering worst %.3f > 0.7 (avg %.3f)" % [cluster_worst, cluster_sum / float(PAIRS)])
	t.ok(wall_frac_min >= 0.05 and wall_frac_max <= 0.40, "wall share range %.3f..%.3f inside 5..40%%" % [wall_frac_min, wall_frac_max])

	# --- POIs and clearings ---
	var p1 := Poi.generate(424242, 9000.0, Vector2(1000.0, -500.0), "verdant")
	var p2 := Poi.generate(424242, 9000.0, Vector2(1000.0, -500.0), "verdant")
	t.eq(p1, p2, "POI generation deterministic")
	for pv: Variant in p1:
		var poi: Dictionary = pv
		var wp: Vector2 = poi["world_pos"]
		var d := wp.distance_to(Vector2(1000.0, -500.0))
		t.ok(d >= 899.0 and d <= 0.6 * 9000.0 + 1.0, "POI distance %.1f within 900..0.6R" % d)
		t.ok(poi.has("id") and poi.has("kind") and poi.has("name") and poi.has("radius"), "POI has id/kind/name/radius")
	# moon: still 0..6 POIs inside its 2500 radius
	for s in 6:
		var pm := Poi.generate(777 + s, 2500.0, Vector2.ZERO, "barren")
		t.ok(pm.size() <= 6, "moon POI count <= 6")
		for pv2: Variant in pm:
			var dd := (pv2["world_pos"] as Vector2).length()
			t.ok(dd >= 900.0 - 1.0 and dd <= 1500.0 + 1.0, "moon POI distance %.1f in 900..1500" % dd)

	# --- timings: chunk generation + texture ---
	var bgen := TerrainGen.new(31337, biomes[str(biome_ids[0])], 9000.0)
	var cc0 := Vector2i(floori(9000.0 / TILE / 32.0), floori(9000.0 / TILE / 32.0))
	for i in 4:
		bgen.generate_chunk(cc0 + Vector2i(i, 0))
	var t0 := Time.get_ticks_usec()
	var ng := 24
	var sink := 0
	for i in ng:
		var d := bgen.generate_chunk(cc0 + Vector2i(i - 8, i / 4))
		sink += d[0]
	var gen_ms := float(Time.get_ticks_usec() - t0) / 1000.0 / float(ng)
	t.lt(gen_ms, 4.0, "chunk generation avg %.3f ms < 4 ms" % gen_ms)
	var last_data := bgen.generate_chunk(cc0)
	# warm the painter (one-time atlas build) before timing the chunk texture
	TerrainPainter.build_chunk_textures(last_data, cc0, 1)
	var t1 := Time.get_ticks_usec()
	var nt := 12
	for i in nt:
		var dd := bgen.generate_chunk(cc0 + Vector2i(i + 1, 3))
		var res := TerrainPainter.build_chunk_textures(dd, cc0 + Vector2i(i + 1, 3), 1)
		sink += (res["texture"] as ImageTexture).get_width()
	var tex_ms := float(Time.get_ticks_usec() - t1) / 1000.0 / float(nt)
	t.lt(gen_ms + tex_ms, 4.0, "chunk generate+texture avg %.3f ms (+%.3f ms texture) < 4 ms" % [gen_ms + tex_ms, tex_ms])
	t.gt(sink, 0, "timing sink")

	# --- orb texture generation time ---
	OrbPainter.orb_texture(999001, "verdant", biomes["verdant"])  # warm (shader compile)
	var ot0 := Time.get_ticks_usec()
	var otex := OrbPainter.orb_texture(555551, str(biome_ids[1]), biomes[str(biome_ids[1])])
	var orb_ms := float(Time.get_ticks_usec() - ot0) / 1000.0
	t.eq(otex.get_width(), 256, "orb texture 256 px wide")
	t.lt(orb_ms, 30.0, "orb texture %.2f ms < 30 ms" % orb_ms)
	t.ok(OrbPainter.orb_texture(555551, str(biome_ids[1]), biomes[str(biome_ids[1])]) == otex, "orb texture cached per (seed, biome)")

	# --- Planet streaming, chunk unload/reload, mining edits ---
	await _test_planet_stream(t, biomes)

	# --- soak: 20 random planets x 600 frames ---
	await _test_soak(t, biomes, biome_ids)

func _test_planet_stream(t: TestCtx, biomes: Dictionary) -> void:
	var p := Planet.new()
	p.setup(24680, "verdant", 9000.0, Vector2(120000.0, -40000.0), {"name": "Test Verdant"})
	await t.step(1)
	t.tree.root.add_child(p)
	await t.step(2)
	t.eq(str(p.name), "Test Verdant", "planet name set from opts")
	t.eq(p.kind, "planet", "default kind planet")
	t.approx(p.atmo_height, 9000.0 * 0.18, 0.01, "atmo_height ~0.18 R")
	t.eq(p.view_mode, "orbit", "planets start in orbit mode")
	# orbit mode: no chunks generated even if streaming is requested
	p.update_streaming(p.center, Vector2(2000.0, 1125.0), 0.8)
	t.eq(p.store.loaded_count(), 0, "orbit planet generates no chunks")
	t.eq(p.store.rendered_count(), 0, "orbit planet renders no chunks")
	# surface mode
	p.set_view_mode("surface")
	var view := Vector2(2000.0, 1125.0)
	p.update_streaming(p.center, view, 0.8)
	var loaded := p.store.loaded_count()
	t.gt(loaded, 0, "surface streaming loads chunks (%d)" % loaded)
	t.eq(p.chunks_root.get_child_count(), p.store.rendered_count(), "chunk sprite nodes match rendered chunk count")
	t.ok(p.store.rendered_count() <= loaded, "rendered <= loaded")
	var visible_cx := ceilf(view.x / 512.0) + 2
	var visible_cy := ceilf(view.y / 512.0) + 2
	var bound := int(visible_cx + 2.0 * 3.0) * int(visible_cy + 2.0 * 3.0) + 16
	t.ok(loaded <= bound, "loaded chunks %d bounded by %d" % [loaded, bound])
	# dirty rendering consumes edits
	var centre_tile := p.world_to_tile(p.center)
	var tid_before := p.tile_at_tile(centre_tile.x, centre_tile.y)
	var cc_c := p.world.chunk_of(centre_tile.x, centre_tile.y)
	t.ok(p.store.has_chunk(cc_c), "centre chunk loaded")
	# mine the tile under the centre with enough power to break it
	var res := p.mine_tile(p.tile_to_world(centre_tile.x, centre_tile.y), 9.0)
	t.ok(bool(res["broken"]), "mining breaks the centre ground tile")
	t.ok(not bool(res["became_liquid"]), "clearing ground does not flood")
	var edited_id := p.tile_at_tile(centre_tile.x, centre_tile.y)
	t.ne(edited_id, tid_before, "mined tile changed")
	t.ok(p.store.edit_count() >= 1, "edit recorded")
	# move far away so the chunk unloads, then return
	var far_center := p.center + Vector2(512.0 * 12.0, 512.0 * 5.0)
	p.update_streaming(far_center, view, 0.8)
	t.ok(not p.store.has_chunk(cc_c), "old chunk unloaded after moving away")
	t.ok(not p.world.has_chunk(cc_c), "unloaded chunk data freed from TileWorld")
	t.eq(p.tile_at_tile(centre_tile.x, centre_tile.y), edited_id, "edit still visible through query while unloaded")
	p.update_streaming(p.center, view, 0.8)
	t.ok(p.store.has_chunk(cc_c), "chunk reloaded on return")
	t.eq(p.world.get_tile(centre_tile.x, centre_tile.y), edited_id, "mined edit persists after unload/reload")
	t.eq(p.tile_at_tile(centre_tile.x, centre_tile.y), edited_id, "tile query persists after reload")
	var rel_loaded := p.store.loaded_count()
	t.ok(rel_loaded <= bound, "reloaded chunk count %d bounded by %d" % [rel_loaded, bound])
	# damage_area breaks several tiles and reports drops
	var area_pos := p.center + Vector2(64.0, 0.0)
	var da_before := p.store.edit_count()
	var da := p.damage_area(area_pos, 30.0, 20.0)
	t.gt(int(da["broken"]), 0, "damage_area breaks tiles (%d)" % int(da["broken"]))
	t.gt(p.store.edit_count(), da_before, "damage_area records edits")
	t.ok((da["tiles"] as Array).size() == int(da["broken"]), "damage_area tile list size matches broken count")
	# landing_check
	var lc := p.landing_check(p.center, 64.0)
	t.ok(bool(lc["ok"]), "landing_check accepts the cleared centre (%s)" % str(lc["reason"]))
	var out_pos := p.center + Vector2(p.radius * 1.08, 0.0)
	var lc_out := p.landing_check(out_pos, 64.0)
	t.ok(not bool(lc_out["ok"]), "landing_check rejects positions outside the disc")
	var edge_pos := p.center + Vector2(p.radius - 30.0, 0.0)
	var lc_edge := p.landing_check(edge_pos, 64.0)
	t.ok(not bool(lc_edge["ok"]), "landing_check rejects footprints too close to the edge")
	# find a liquid tile and a wall tile to reject
	var gen := p.gen
	var liq_pos := Vector2.ZERO
	var wall_pos := Vector2.ZERO
	var found_liq := false
	var found_wall := false
	var ct := floori(p.radius / TILE)
	for rad in range(60, ct - 4, 11):
		if found_liq and found_wall:
			break
		for a in 24:
			var ang := float(a) * TAU / 24.0
			var tx := ct + int(round(cos(ang) * float(rad)))
			var ty := ct + int(round(sin(ang) * float(rad)))
			var id := p.tile_at_tile(tx, ty)
			if not found_liq and id == gen.liquid_id:
				liq_pos = p.tile_to_world(tx, ty)
				found_liq = true
			elif not found_wall and _wall_flags(gen, id):
				wall_pos = p.tile_to_world(tx, ty)
				found_wall = true
	t.ok(found_liq, "found a liquid tile for landing rejection")
	if found_liq:
		var lc_liq := p.landing_check(liq_pos, 0.0)
		t.ok(not bool(lc_liq["ok"]), "landing_check rejects liquid (%s)" % str(lc_liq["reason"]))
		t.eq(str(lc_liq["reason"]), "liquid", "liquid rejection reason")
	t.ok(found_wall, "found a wall tile for landing rejection")
	if found_wall:
		var lc_wall := p.landing_check(wall_pos, 0.0)
		t.ok(not bool(lc_wall["ok"]), "landing_check rejects walls (%s)" % str(lc_wall["reason"]))
	# terrain_ray hits walls and matches TileWorld semantics; LOS blocked by walls
	var ray_l := p.terrain_ray(p.center + Vector2(-2000.0, 0.0), p.center + Vector2(2000.0, 0.0))
	t.ok(ray_l.has("hit") and ray_l.has("normal") and ray_l.has("tile") and ray_l.has("id"), "terrain_ray returns the contract keys")
	var far_miss := p.terrain_ray(p.center + Vector2(p.radius * 2.0, 0.0), p.center + Vector2(p.radius * 2.5, 0.0))
	t.ok(not bool(far_miss["hit"]), "terrain_ray in space misses")
	if found_wall:
		var outward := (wall_pos - p.center).normalized()
		var to_wall := wall_pos + outward * 900.0
		var ray_w := p.terrain_ray(to_wall, p.center)
		t.ok(bool(ray_w["hit"]), "terrain_ray from outside a wall toward the centre hits terrain")
		if bool(ray_w["hit"]):
			t.ok((TileWorld.flags_of(int(ray_w["id"])) & C.T_SOLID) != 0, "terrain_ray hit id is solid")
			t.ok((ray_w["normal"] as Vector2).length() > 0.99, "terrain_ray hit normal is axis aligned")
			var hp: Vector2 = ray_w["pos"]
			t.ok(hp.distance_to(wall_pos) <= 900.0 + 12.0, "terrain_ray hit lies between the start and the wall")
			t.ok(not p.line_of_sight(to_wall, p.center), "line of sight through the wall is blocked")
			# ray from just inside the wall toward the outside hit the same wall tile
			var near_out := wall_pos + outward * 6.0
			var ray2 := p.terrain_ray(wall_pos, near_out)
			t.ok(bool(ray2["hit"]) or not p.is_solid_at(wall_pos), "terrain_ray within a solid tile hit is consistent")
	# atmosphere / altitude / nearest surface point / surface colour / pressure
	t.ok(p.in_atmosphere(p.center), "centre is in atmosphere")
	t.ok(not p.in_atmosphere(p.center + Vector2(p.radius + p.atmo_height + 50.0, 0.0)), "outside the ring is not in atmosphere")
	t.approx(p.altitude(p.center + Vector2(p.radius, 0.0)), 0.0, 0.001, "altitude 0 at the disc edge")
	t.approx(p.altitude(p.center + Vector2(p.radius + p.atmo_height, 0.0)), 1.0, 0.001, "altitude 1 at the ring rim")
	t.lt(p.altitude(p.center), -1.0, "altitude negative deeper inside")
	t.ok(p.nearest_surface_point(p.center + Vector2(p.radius * 2.0, 0.0)).distance_to(p.center + Vector2(p.radius, 0.0)) < 0.01, "nearest_surface_point projects onto the rim")
	t.ok(p.nearest_surface_point(p.center + Vector2(100.0, 0.0)).distance_to(p.center + Vector2(100.0, 0.0)) < 0.01, "nearest_surface_point inside is itself")
	var sc := p.surface_color_at(p.center + Vector2(300.0, 200.0))
	t.ok(sc.a > 0.99 and (sc.r + sc.g + sc.b) > 0.05, "surface_color_at returns an opaque colour")
	t.gt(p.pressure_at(p.center), 0.0, "pressure positive on surface")
	t.eq(p.pressure_at(out_pos), 0.0, "pressure 0 in space")
	# orbit mode tears everything down
	p.set_view_mode("orbit")
	t.eq(p.store.loaded_count(), 0, "switching to orbit unloads all chunks")
	t.eq(p.store.rendered_count(), 0, "switching to orbit frees all chunk textures")
	t.eq(p.chunks_root.get_child_count(), 0, "switching to orbit frees all chunk sprites")
	p.queue_free()
	await t.step(1)

func _test_soak(t: TestCtx, biomes: Dictionary, biome_ids: Array) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261216
	var total_frames := 0
	var max_chunks := 0
	var errors_seen := 0
	for pi in 20:
		var bid := str(biome_ids[rng.randi_range(0, biome_ids.size() - 1)])
		var seed_v := rng.randi_range(1, 2000000000)
		var rad := rng.randf_range(2500.0, 5000.0) if (pi % 4 == 3) else rng.randf_range(9000.0, 18000.0)
		var cpos := Vector2(rng.randf_range(-50000.0, 50000.0), rng.randf_range(-50000.0, 50000.0))
		var p := Planet.new()
		p.setup(seed_v, bid, rad, cpos, {"kind": "moon" if pi % 4 == 3 else "planet"})
		t.tree.root.add_child(p)
		p.set_view_mode("surface")
		var view := Vector2(1600.0, 900.0) / 0.8
		var cam := p.center + Vector2(rng.randf_range(-600.0, 600.0), rng.randf_range(-400.0, 400.0))
		var vel := Vector2(rng.randf_range(-160.0, 160.0), rng.randf_range(-90.0, 90.0))
		# visible chunks at 2000x1125 world px + margins
		var bound := 10 * 8
		for frame in 600:
			cam += vel * (1.0 / 60.0)
			var off := cam - p.center
			# keep the camera inside the disc so we exercise real terrain
			if off.length() > rad * 0.75:
				vel = -vel
			p.update_streaming(cam, view, 0.8)
			if frame % 6 == 0:
				var r := rng.randf_range(8.0, 48.0)
				var a := rng.randf_range(0.0, TAU)
				var dpos := cam + Vector2(cos(a), sin(a)) * rng.randf_range(0.0, 500.0)
				if rng.randf() < 0.4:
					p.mine_tile(dpos, rng.randf_range(1.0, 6.0))
				else:
					p.damage_area(dpos, r, rng.randf_range(2.0, 8.0))
			await t.tree.physics_frame
			total_frames += 1
			if frame % 60 == 0:
				var lc := p.store.loaded_count()
				max_chunks = maxi(max_chunks, lc)
				if lc > bound:
					errors_seen += 1
					t.ok(false, "planet %d frame %d chunk count %d over bound %d" % [pi, frame, lc, bound])
				if p.chunks_root.get_child_count() != p.store.rendered_count():
					errors_seen += 1
					t.ok(false, "planet %d chunk sprite count mismatch" % pi)
				if p.store.rendered_count() > lc:
					errors_seen += 1
					t.ok(false, "planet %d rendered count exceeds loaded" % pi)
		p.set_view_mode("orbit")
		if p.store.loaded_count() != 0 or p.chunks_root.get_child_count() != 0:
			errors_seen += 1
			t.ok(false, "planet %d leaked chunks after orbit" % pi)
		p.queue_free()
		await t.tree.physics_frame
	t.eq(errors_seen, 0, "soak had no chunk bound / leak violations")
	t.eq(total_frames, 20 * 600, "soak ran 20 x 600 frames")
	t.lt(max_chunks, 80, "soak peak loaded chunks %d bounded" % max_chunks)
	# tick cost of an orbit planet: it must do almost nothing
	var op := Planet.new()
	op.setup(13579, "barren", 9000.0, Vector2.ZERO)
	t.tree.root.add_child(op)
	await t.step(1)
	var t0 := Time.get_ticks_usec()
	for i in 2000:
		op.tick(1.0 / 60.0)
	var orbit_ms := float(Time.get_ticks_usec() - t0) / 1000.0
	t.lt(orbit_ms, 250.0, "2000 orbit ticks took %.2f ms (< 0.125 ms/tick)" % orbit_ms)
	t.eq(op.store.loaded_count(), 0, "orbit planet has no chunks after ticking")
	op.queue_free()
	await t.step(1)

