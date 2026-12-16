extends RefCounted
## Breaker (generation): streaming + mining + flora/creature/weather soak on 3 planets.
##
##   powershell -ExecutionPolicy Bypass -File tools\test.ps1 -Suite breaker/generation/streaming_soak -TimeoutSec 240
##   --planets=<n> (default 3), --mines=<tiles per planet> (default 500)
##
## Per planet: move the camera 40,000 px in 400 frames over the surface while streaming, check
## chunk bounds / no ghost chunks, mine 500 random tiles (tile type, changed, drop valid),
## partial-mining progress, harvest flora, watch creatures, unload everything and verify edits
## persist. Then force every weather type with a real Vessel flying inside the atmosphere and
## check damage/wind are finite and behave as the code specifies.

const DEFAULT_PLANETS := 3
const DEFAULT_MINES := 500
const FRAMES := 400
const PX_PER_FRAME := 100.0
const TILE := 16.0

var _first: Dictionary = {}
var _counts: Dictionary = {}
var _resources: Dictionary = {}

func _bad(key: String, msg: String) -> void:
	_counts[key] = int(_counts.get(key, 0)) + 1
	if not _first.has(key):
		_first[key] = msg
		print("   FAIL[%s]: %s" % [key, msg])

func _clean(t: TestCtx, key: String, ok_msg: String) -> void:
	if _first.has(key):
		t.ok(false, "%s — %d occurrences; first: %s" % [ok_msg, int(_counts.get(key, 0)), str(_first[key])])
	else:
		t.ok(true, ok_msg)

static func _hp_sum(v: Vessel) -> float:
	var total := 0.0
	for uid_v: Variant in v.hp:
		total += float(v.hp[uid_v])
	return total

func run(t: TestCtx) -> void:
	await t.step(1)
	var n_planets := DEFAULT_PLANETS
	var n_mines := DEFAULT_MINES
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--planets="):
			n_planets = clampi(int(a.substr(10)), 1, 3)
		elif a.begins_with("--mines="):
			n_mines = maxi(1, int(a.substr(8)))
	_resources = DB.table("resources") if DB.table("resources") is Dictionary else {}
	var host := Node2D.new()
	host.name = "SoakHost"
	t.tree.root.add_child(host)
	var specs: Array[Dictionary] = [
		{"biome": "verdant", "seed": 0xA11CE01, "radius": 16000.0},
		{"biome": "ocean", "seed": 0xA11CE02, "radius": 15000.0},
		{"biome": "volcanic", "seed": 0xA11CE03, "radius": 14000.0},
	]
	var total_frames := 0
	var total_mined := 0
	var total_broken := 0
	var total_stream_ms := 0.0
	var total_generated := 0
	var peak_chunks_all := 0
	var weather_summary: Array[String] = []
	var creatures_total_seen := 0
	var flora_peak := 0
	var vent_checked := 0

	for pi in n_planets:
		var spec: Dictionary = specs[pi]
		var bid := str(spec["biome"])
		var sd := int(spec["seed"])
		var rad := float(spec["radius"])
		var center := Vector2(float(pi) * 250000.0, float(pi) * -120000.0)
		var p := Planet.new()
		p.setup(sd, bid, rad, center, {"name": "Soak %s" % bid})
		host.add_child(p)
		await t.step(1)
		p.set_view_mode("surface")
		var view_world := Vector2(1600.0, 900.0) / 0.8
		var tag := "planet %d (%s seed %d r %.0f)" % [pi, bid, sd, rad]
		if not p.flora.active:
			_bad("flora_inactive", "%s: flora not active after switching to surface mode" % tag)
		var rng := RandomNumberGenerator.new()
		rng.seed = TerrainGen.hash_int(sd, 0x50AC, 7)
		var half := rad * 0.6
		var cam := center + Vector2(-half * 0.8, -half * 0.5)
		var dir := Vector2(0.8, 0.6).normalized()
		var travel := 0.0
		var loaded_max := 0
		var planet_stream_ms := 0.0
		var planet_generated := 0
		var flora_peak_here := 0
		var creatures_seen: Dictionary = {}
		var creature_max := 0
		# --- 400-frame streamed camera sweep: 40,000 px total ---
		for frame in FRAMES:
			cam += dir * PX_PER_FRAME
			travel += PX_PER_FRAME
			if absf(cam.x - center.x) > half:
				dir.x = -dir.x
				cam.x = center.x + signf(cam.x - center.x) * half
			if absf(cam.y - center.y) > half:
				dir.y = -dir.y
				cam.y = center.y + signf(cam.y - center.y) * half
			p.update_streaming(cam, view_world, 0.8)
			await t.step(1)
			total_frames += 1
			planet_stream_ms += p.store.last_stream_ms
			planet_generated += p.store.last_generated
			total_stream_ms += p.store.last_stream_ms
			total_generated += p.store.last_generated
			var lc := p.store.loaded_count()
			if lc > loaded_max:
				loaded_max = lc
			if p.chunks_root.get_child_count() != p.store.rendered_count():
				_bad("sprite_mismatch", "%s frame %d: chunks_root children %d != rendered %d" % [tag, frame, p.chunks_root.get_child_count(), p.store.rendered_count()])
			if p.store.rendered_count() > lc:
				_bad("rendered_gt_loaded", "%s frame %d: rendered %d > loaded %d" % [tag, frame, p.store.rendered_count(), lc])
			if p.world.chunk_count() != lc:
				_bad("world_chunk_leak", "%s frame %d: TileWorld chunks %d != store loaded %d" % [tag, frame, p.world.chunk_count(), lc])
			if frame % 50 == 0 or frame == FRAMES - 1:
				_check_ghosts(p, cam, view_world, tag, frame)
				_check_bound(p, cam, view_world, tag, frame)
			var np := p.flora.plant_count()
			if np > flora_peak_here:
				flora_peak_here = np
			var cs := p.get_creatures()
			if cs.size() > creature_max:
				creature_max = cs.size()
			for c_v: Variant in cs:
				if c_v is Creature and is_instance_valid(c_v):
					var c := c_v as Creature
					creatures_seen[c.kind_id] = true
					if not c.world_pos.is_finite():
						_bad("creature_nan", "%s frame %d: creature %s position non-finite" % [tag, frame, c.kind_id])
			# harvest a plant once mid-run
			if frame == 120:
				if p.flora.plant_count() > 0:
					var plants: Array = p.flora.get_plants()
					var pl: Dictionary = plants[0]
					var hres := p.flora.harvest(pl["pos"] as Vector2)
					var items: Dictionary = hres.get("items", {})
					for r_v: Variant in items:
						if not _resources.has(str(r_v)):
							_bad("flora_yield_res", "%s frame %d: harvest yielded unknown resource '%s'" % [tag, frame, str(r_v)])
					if not bool(hres.get("harvested", false)):
						_bad("flora_harvest", "%s frame %d: harvest at plant pos did not harvest" % [tag, frame])
				elif float(p.biome.get("flora_density", 0.0)) > 0.0:
					_bad("flora_none", "%s frame %d: no plants around camera despite density %.2f" % [tag, frame, float(p.biome.get("flora_density", 0.0))])
			if p.weather.intensity < 0.0 or p.weather.intensity > 1.0001 or not is_finite(p.weather.intensity):
				_bad("weather_nan", "%s frame %d: weather intensity %s" % [tag, frame, str(p.weather.intensity)])
		if travel < 40000.0 - 0.01:
			_bad("travel", "%s: camera travelled %.0f px, wanted 40000" % [tag, travel])
		if flora_peak_here == 0 and float(p.biome.get("flora_density", 0.0)) > 0.0:
			_bad("flora_none", "%s: flora plant_count() stayed 0 through the whole sweep" % tag)
		if creature_max == 0:
			_bad("creature_none", "%s: no creatures around the camera during the sweep" % tag)
		creatures_total_seen += creatures_seen.size()
		flora_peak = maxi(flora_peak, flora_peak_here)
		peak_chunks_all = maxi(peak_chunks_all, loaded_max)
		print("   %s: swept %.0f px in %d frames; peak chunks %d; chunks generated %d in %.1f ms (%.2f ms/chunk); flora peak %d; creature peak %d kinds %s" % [tag, travel, FRAMES, loaded_max, planet_generated, planet_stream_ms, planet_stream_ms / float(maxi(planet_generated, 1)), flora_peak_here, creature_max, str(creatures_seen.keys())])

		# --- partial mining progress on a hard solid tile ---
		var partial_ok := false
		for attempt in 4000:
			var a := rng.randf_range(0.0, TAU)
			var rr := sqrt(rng.randf()) * rad * 0.9
			var wpos := center + Vector2(cos(a), sin(a)) * rr
			var wt := p.world_to_tile(wpos)
			var tid := p.tile_at_tile(wt.x, wt.y)
			if tid <= 0:
				continue
			var tdef := DB.tile(tid)
			var hard := int(tdef.get("hard", 1))
			if hard >= 3 and (TileWorld.flags_of(tid) & C.T_SOLID) != 0 and (TileWorld.flags_of(tid) & C.T_LIQUID) == 0:
				var tw := p.tile_to_world(wt.x, wt.y)
				var r1 := p.mine_tile(tw, 1.0)
				var r2 := p.mine_tile(tw, 1.0)
				if bool(r1.get("broken", true)) or bool(r2.get("broken", true)):
					_bad("partial_break", "%s: tile %d (hard %d) broke after 1-2 power on hard>=3" % [tag, tid, hard])
				elif absf(float(r1.get("progress", 0.0)) - 1.0 / float(hard)) > 0.02 or float(r2.get("progress", 0.0)) <= float(r1.get("progress", 0.0)):
					_bad("partial_progress", "%s: tile %d progress1 %.3f progress2 %.3f (hard %d)" % [tag, tid, float(r1.get("progress", 0.0)), float(r2.get("progress", 0.0)), hard])
				else:
					var r3 := p.mine_tile(tw, 9.0)
					if not bool(r3.get("broken", false)) or p.tile_at_tile(wt.x, wt.y) == tid:
						_bad("partial_break", "%s: tile %d did not break after full power" % [tag, tid])
					else:
						partial_ok = true
				break
		if partial_ok:
			vent_checked += 1
		else:
			_bad("partial_none", "%s: could not find a mineable solid tile with hard>=3 for the partial-mining check" % tag)

		# --- mine 500 random tiles ---
		var edits_before := p.store.edit_count()
		var broken_here := 0
		var type_records: Dictionary = {}
		var unchanged_example := ""
		var mined_here := 0
		var edit_samples: Array[Dictionary] = []
		for mi in n_mines:
			var ang := rng.randf_range(0.0, TAU)
			var rr2 := sqrt(rng.randf()) * rad * 0.9
			var wpos2 := center + Vector2(cos(ang), sin(ang)) * rr2
			var wt2 := p.world_to_tile(wpos2)
			var pre := p.tile_at_tile(wt2.x, wt2.y)
			mined_here += 1
			total_mined += 1
			if pre <= 0:
				_bad("zero_inside", "%s mine %d: tile (%d,%d) inside 0.9R has id 0" % [tag, mi, wt2.x, wt2.y])
				continue
			var key := str(DB.tile(pre).get("key", str(pre)))
			if not type_records.has(key):
				type_records[key] = {"n": 0, "broken": 0, "changed": 0, "unchanged": 0, "drops": 0}
			var rec: Dictionary = type_records[key]
			rec["n"] = int(rec["n"]) + 1
			var flags := TileWorld.flags_of(pre)
			var solid := (flags & C.T_SOLID) != 0
			var liquid := (flags & C.T_LIQUID) != 0
			var tw2 := p.tile_to_world(wt2.x, wt2.y)
			var expected := pre
			if liquid:
				expected = pre
			else:
				expected = p.gen.dug_id if solid else p.gen.dirt_id
				if expected == pre:
					# Bgeneration-07 fix: breaking soft ground must visibly change the tile id;
					# the replacement is another non-liquid ground tile of the biome.
					var cands: Array[int] = [p.gen.dug_id, p.gen.dirt_id]
					for gid: int in p.gen.ground_ids:
						cands.append(gid)
					for cid: int in cands:
						if cid > 0 and cid != pre and (TileWorld.flags_of(cid) & C.T_LIQUID) == 0:
							expected = cid
							break
				if bool(p.call("_should_flood", wt2.x, wt2.y)):
					expected = p.gen.liquid_id
			var res := p.mine_tile(tw2, 9.0)
			var broken := bool(res.get("broken", false))
			var drop := str(res.get("drop", ""))
			var after := p.tile_at_tile(wt2.x, wt2.y)
			if int(res.get("tile", -1)) != pre:
				_bad("mine_mismatch", "%s mine %d: reported tile %d != pre %d" % [tag, mi, int(res.get("tile", -1)), pre])
			if liquid:
				if broken or after != pre or drop != "":
					_bad("mine_liquid", "%s mine %d: liquid tile %d broke=%s after=%d drop='%s'" % [tag, mi, pre, str(broken), after, drop])
			else:
				if not broken:
					_bad("mine_not_broken", "%s mine %d: tile %d (%s) not broken by power 9" % [tag, mi, pre, key])
				if after != expected:
					_bad("mine_after", "%s mine %d: tile %d (%s) became %d, expected %d (solid=%s flood=%s)" % [tag, mi, pre, key, after, expected, str(solid), str(bool(p.call("_should_flood", wt2.x, wt2.y)))])
				if after == pre:
					rec["unchanged"] = int(rec["unchanged"]) + 1
					if unchanged_example == "":
						unchanged_example = "%s tile %d (%s) -> %d at tile (%d,%d)" % [tag, pre, key, after, wt2.x, wt2.y]
					_bad("mine_unchanged", "mine_tile breaks ground tile %d (%s) but replacement equals the original tile (after=%d); %s" % [pre, key, after, unchanged_example])
				else:
					rec["changed"] = int(rec["changed"]) + 1
				if drop != "":
					rec["drops"] = int(rec["drops"]) + 1
					if not _resources.has(drop) or not (DB.tile(pre).get("drop", {}) as Dictionary).has(drop):
						_bad("drop_invalid", "%s mine %d: tile %d dropped '%s' not in resources/tile drop table" % [tag, mi, pre, drop])
			rec["broken"] = int(rec["broken"]) + (1 if broken else 0)
			if broken:
				broken_here += 1
				total_broken += 1
				if edit_samples.size() < 8:
					edit_samples.append({"tx": wt2.x, "ty": wt2.y, "after": after, "before": pre})
		if unchanged_example != "":
			print("   (info) %s unchanged-after-mining example: %s" % [tag, unchanged_example])
		print("   %s mined %d random tiles (broken %d, edits +%d): %s" % [tag, mined_here, broken_here, p.store.edit_count() - edits_before, str(type_records)])

		# --- after mining: re-stream at the last camera position => unload far chunks, bounded ---
		p.update_streaming(cam, view_world, 0.8)
		await t.step(2)
		_check_ghosts(p, cam, view_world, tag, -1)
		_check_bound(p, cam, view_world, tag, -1)
		if p.world.chunk_count() != p.store.loaded_count():
			_bad("world_chunk_leak", "%s after mining: TileWorld chunks %d != loaded %d" % [tag, p.world.chunk_count(), p.store.loaded_count()])
		var loaded_after_stream := p.store.loaded_count()
		# --- leave the planet: everything unloads, no ghost chunks / creatures / flora cells ---
		_clear_camera(p, center, rad)
		await t.step(4)
		if p.store.loaded_count() != 0 or p.store.rendered_count() != 0:
			_bad("unload_leak", "%s after leaving: loaded %d rendered %d" % [tag, p.store.loaded_count(), p.store.rendered_count()])
		if p.chunks_root.get_child_count() != 0:
			_bad("unload_sprites", "%s after leaving: chunks_root still has %d children" % [tag, p.chunks_root.get_child_count()])
		if p.world.chunk_count() != 0:
			_bad("unload_world", "%s after leaving: TileWorld still holds %d chunks" % [tag, p.world.chunk_count()])
		if not p.creatures.is_empty() or not p.get_creatures().is_empty():
			_bad("unload_creatures", "%s after leaving: %d creatures still active" % [tag, p.creatures.size()])
		if p.flora.cell_count() != 0 or p.flora.plant_count() != 0:
			_bad("unload_flora", "%s after leaving: flora cells %d plants %d" % [tag, p.flora.cell_count(), p.flora.plant_count()])
		# edits persist while unloaded, and reload with the same ids when chunks stream back in
		if p.store.edit_count() <= edits_before:
			_bad("edits_lost", "%s: edit_count %d did not grow after breaking %d tiles" % [tag, p.store.edit_count(), broken_here])
		for sample: Dictionary in edit_samples:
			var tx_s := int(sample["tx"])
			var ty_s := int(sample["ty"])
			var want_s := int(sample["after"])
			if p.tile_at_tile(tx_s, ty_s) != want_s:
				_bad("edit_persist", "%s: unloaded tile (%d,%d) reads %d, expected edited id %d" % [tag, tx_s, ty_s, p.tile_at_tile(tx_s, ty_s), want_s])
			if p.store.has_chunk(p.world.chunk_of(tx_s, ty_s)) or p.world.has_chunk(p.world.chunk_of(tx_s, ty_s)):
				_bad("edit_persist", "%s: chunk of edited tile (%d,%d) still loaded after leaving the planet" % [tag, tx_s, ty_s])
		if not edit_samples.is_empty():
			var s0: Dictionary = edit_samples[0]
			var tx0 := int(s0["tx"])
			var ty0 := int(s0["ty"])
			var want0 := int(s0["after"])
			var cc0 := p.world.chunk_of(tx0, ty0)
			p.update_streaming(p.tile_to_world(tx0, ty0), view_world, 0.8)
			await t.step(2)
			if not p.store.has_chunk(cc0) or not p.world.has_chunk(cc0):
				_bad("edit_persist", "%s: chunk %s around edited tile (%d,%d) did not load on return" % [tag, str(cc0), tx0, ty0])
			elif p.world.get_tile(tx0, ty0) != want0 or p.tile_at_tile(tx0, ty0) != want0:
				_bad("edit_persist", "%s: reloaded edited tile (%d,%d) reads world=%d store=%d, expected %d" % [tag, tx0, ty0, p.world.get_tile(tx0, ty0), p.tile_at_tile(tx0, ty0), want0])
			if p.world.chunk_count() != p.store.loaded_count():
				_bad("world_chunk_leak", "%s after reload near edit: TileWorld chunks %d != loaded %d" % [tag, p.world.chunk_count(), p.store.loaded_count()])
			_clear_camera(p, center, rad)
			await t.step(3)
			if p.store.loaded_count() != 0 or p.world.chunk_count() != 0 or p.chunks_root.get_child_count() != 0:
				_bad("unload_leak", "%s after second leave: loaded %d world %d sprites %d" % [tag, p.store.loaded_count(), p.world.chunk_count(), p.chunks_root.get_child_count()])

		# --- weather soak with a real Vessel in atmosphere (planet 0 only) ---
		if pi == 0:
			await _weather_flight_soak(t, host, p, center, rad, weather_summary)
			total_frames += 200

		# --- cleanup planet ---
		p.queue_free()
		await t.step(2)

	if is_instance_valid(host):
		host.queue_free()
	await t.step(2)
	Sfx.stop_all()
	OS.delay_msec(80)
	print("   soak totals: planets=%d frames=%d (incl. weather frames) mined=%d broken=%d stream_chunks=%d stream_time=%.1f ms (%.2f ms/chunk) peak_chunks=%d flora_peak=%d creature_kinds_seen=%d partial_checks=%d" % [n_planets, total_frames, total_mined, total_broken, total_generated, total_stream_ms, total_stream_ms / float(maxi(total_generated, 1)), peak_chunks_all, flora_peak, creatures_total_seen, vent_checked])
	for ws: String in weather_summary:
		print("   ", ws)

	_clean(t, "flora_inactive", "flora activates in surface mode")
	_clean(t, "sprite_mismatch", "chunk sprite nodes match rendered chunk count every frame")
	_clean(t, "rendered_gt_loaded", "rendered chunks never exceed loaded chunks")
	_clean(t, "world_chunk_leak", "TileWorld chunk count equals ChunkStore loaded count")
	_clean(t, "ghost_chunks", "no loaded chunk lies outside view + MARGIN_UNLOAD (no ghost chunks)")
	_clean(t, "chunk_bound", "loaded chunk count stays bounded during movement and after mining")
	_clean(t, "creature_nan", "creature positions stay finite while ticking")
	_clean(t, "creature_none", "creatures spawn around the camera on every soaked planet")
	_clean(t, "flora_none", "flora spawns around the camera on every soaked planet")
	_clean(t, "flora_yield_res", "flora harvest yields only resources.json ids")
	_clean(t, "flora_harvest", "harvest at a plant position succeeds")
	_clean(t, "weather_nan", "weather intensity stays finite in 0..1")
	_clean(t, "travel", "camera travels 40,000 px over the surface per planet")
	_clean(t, "partial_break", "hard tiles break only once accumulated power reaches hardness")
	_clean(t, "partial_progress", "partial mining reports increasing progress")
	_clean(t, "partial_none", "found a hard solid tile for the partial-mining check on each planet")
	_clean(t, "zero_inside", "random mine targets inside 0.9R never have tile id 0")
	_clean(t, "mine_mismatch", "mine_tile reports the targeted tile id")
	_clean(t, "mine_liquid", "liquid tiles cannot be mined or changed")
	_clean(t, "mine_not_broken", "all non-liquid mined tiles break with power 9")
	_clean(t, "mine_after", "broken tiles become the expected replacement (dug/dirt/liquid)")
	_clean(t, "mine_unchanged", "broken ground tiles actually change tile id")
	_clean(t, "drop_invalid", "mined drops are valid resources from the tile's drop table")
	_clean(t, "unload_leak", "leaving the planet unloads all chunks/textures")
	_clean(t, "unload_sprites", "leaving the planet frees all chunk sprites")
	_clean(t, "unload_world", "leaving the planet frees TileWorld chunk data")
	_clean(t, "unload_creatures", "leaving the planet despawns all creatures")
	_clean(t, "unload_flora", "leaving the planet clears flora cells")
	_clean(t, "edits_lost", "mining records edits")
	_clean(t, "edit_persist", "edits persist while unloaded and reload with the same tile ids")
	_clean(t, "weather_force", "every weather id can be forced")
	_clean(t, "weather_ramp", "forced weather reaches full intensity after 3s of ticks")
	_clean(t, "weather_clear", "clear weather ramps back to zero intensity")
	_clean(t, "weather_hull", "storm hull damage matches Weather.hull_damage() and stays finite")
	_clean(t, "weather_wind", "storm wind pushes a vessel in atmosphere without NaN")
	_clean(t, "weather_ship_nan", "vessel state stays finite through every weather type")
	t.gt(float(vent_checked), 0.0, "partial mining progress checked on %d planet(s)" % vent_checked)

func _check_ghosts(p: Planet, cam: Vector2, view_world: Vector2, tag: String, frame: int) -> void:
	var half := view_world * 0.5
	var origin := p.gen.origin
	var rx0 := cam.x - half.x - origin.x
	var ry0 := cam.y - half.y - origin.y
	var rx1 := cam.x + half.x - origin.x
	var ry1 := cam.y + half.y - origin.y
	var c0x := floori(rx0 / 512.0)
	var c0y := floori(ry0 / 512.0)
	var c1x := floori((rx1 - 0.001) / 512.0)
	var c1y := floori((ry1 - 0.001) / 512.0)
	var ghosts := 0
	var ghost_example := ""
	for cc_v: Variant in p.store.loaded_chunks():
		var cc: Vector2i = cc_v
		if cc.x < c0x - 3 or cc.x > c1x + 3 or cc.y < c0y - 3 or cc.y > c1y + 3:
			ghosts += 1
			if ghost_example == "":
				ghost_example = "chunk %s outside [%d..%d]x[%d..%d]" % [str(cc), c0x - 3, c1x + 3, c0y - 3, c1y + 3]
		if not p.store.has_chunk(cc) or not p.world.has_chunk(cc):
			_bad("ghost_chunks", "%s frame %d: loaded chunk %s missing from store/world" % [tag, frame, str(cc)])
	if ghosts > 0:
		_bad("ghost_chunks", "%s frame %d: %d ghost chunk(s) beyond margin: %s" % [tag, frame, ghosts, ghost_example])

func _check_bound(p: Planet, cam: Vector2, view_world: Vector2, tag: String, frame: int) -> void:
	var bound := int(ceilf(view_world.x / 512.0) + 2.0 + 6.0) * int(ceilf(view_world.y / 512.0) + 2.0 + 6.0)
	var lc := p.store.loaded_count()
	if lc > bound:
		_bad("chunk_bound", "%s frame %d: loaded chunks %d > bound %d" % [tag, frame, lc, bound])

func _clear_camera(p: Planet, center: Vector2, rad: float) -> void:
	p.update_streaming(center + Vector2(rad * 4.0 + 20000.0, 0.0), Vector2(1600.0, 900.0), 0.8)

func _weather_flight_soak(t: TestCtx, host: Node2D, p: Planet, center: Vector2, rad: float, summary: Array[String]) -> void:
	var weather_tab: Dictionary = DB.table("weather") if DB.table("weather") is Dictionary else {}
	var v := Vessel.new()
	v.name = "SoakShip"
	host.add_child(v)
	var ship_pos := center + Vector2(rad * 0.25, rad * 0.1)
	v.setup(ExampleDesigns.starter_ship(), {"team": C.TEAM_PLAYER, "pos": ship_pos, "rot": 0.3})
	await t.step(2)
	if not p.in_atmosphere(v.global_position):
		_bad("weather_ship_nan", "soak ship was not in atmosphere (pos %s)" % str(v.global_position))
	var hp_start := _hp_sum(v)
	var dmg_events: Array = []
	var dmg_cb := func(d: Dictionary) -> void: dmg_events.append(d)
	Ev.on("part_damaged", dmg_cb)
	var wid_keys: Array = weather_tab.keys()
	wid_keys.sort()
	for wid_v: Variant in wid_keys:
		var wid := str(wid_v)
		var w := p.weather
		w.force_weather(wid, 300.0)
		if w.current_id != wid:
			_bad("weather_force", "force_weather('%s') left current_id '%s'" % [wid, w.current_id])
		# ramp to full intensity quickly
		for i in 15:
			w.tick(0.2)
		if w.intensity < 0.98 and wid != "clear":
			_bad("weather_ramp", "weather '%s' intensity only %.3f after 3s of ticks" % [wid, w.intensity])
		var hd := w.hull_damage()
		var dps := float(hd.get("dps", 0.0))
		var dtype_expected := str(hd.get("type", ""))
		dmg_events.clear()
		var eff_before := _hp_sum(v) + v.shield
		var vel_before := v.linear_velocity
		for f in 20:
			await t.step(1)
		var eff_after := _hp_sum(v) + v.shield
		var wind_push := (v.linear_velocity - vel_before).length()
		# finiteness
		var state_ok := v.global_position.is_finite() and v.linear_velocity.is_finite() and absf(v.angular_velocity) < 1000.0 and is_finite(v.shield) and is_finite(v.heat)
		for uid_v: Variant in v.hp:
			if not is_finite(float(v.hp[uid_v])):
				state_ok = false
		if not state_ok:
			_bad("weather_ship_nan", "weather '%s': vessel state non-finite (pos %s vel %s shield %s heat %s)" % [wid, str(v.global_position), str(v.linear_velocity), str(v.shield), str(v.heat)])
		if not v.is_inside_tree():
			_bad("weather_ship_nan", "weather '%s': vessel left the tree" % wid)
		var wind_f := w.wind_fraction()
		# events for this vessel during this weather window
		var ev_count := 0
		var ev_total := 0.0
		var ev_type := ""
		var ev_bad_type := 0
		for ev_v: Variant in dmg_events:
			var evd: Dictionary = ev_v
			if evd.get("vessel", null) != v:
				continue
			ev_count += 1
			ev_total += float(evd.get("amount", 0.0))
			ev_type = str(evd.get("type", ""))
			if ev_count == 1 or dtype_expected == "":
				pass
			if dtype_expected != "" and ev_type != dtype_expected:
				ev_bad_type += 1
		if ev_bad_type > 0:
			_bad("weather_hull", "weather '%s': %d part_damaged events had type != '%s'" % [wid, ev_bad_type, dtype_expected])
		if dps > 0.0 and p.weather.intensity > 0.6:
			if ev_count == 0 or ev_total <= 0.0:
				_bad("weather_hull", "weather '%s' (dps %.2f, intensity %.2f): no part_damaged events in 20 frames" % [wid, dps, w.intensity])
			elif not (eff_after < eff_before - 0.001):
				_bad("weather_hull", "weather '%s' (dps %.2f, intensity %.2f): vessel hp+shield did not drop (%.2f -> %.2f, events %d total dmg %.3f)" % [wid, dps, w.intensity, eff_before, eff_after, ev_count, ev_total])
			if ev_total > dps * (20.0 / 60.0) * 3.0 + 0.05:
				_bad("weather_hull", "weather '%s': dealt %.3f damage in 20 frames, exceeds 3 parts x dps x dt (%.3f)" % [wid, ev_total, dps * (20.0 / 60.0) * 3.0])
		else:
			if ev_count != 0:
				_bad("weather_hull", "weather '%s' (dps %.2f, intensity %.2f): %d unexpected damage events" % [wid, dps, w.intensity, ev_count])
			if absf(eff_after - eff_before) > 0.05:
				_bad("weather_hull", "weather '%s' (dps %.2f): vessel hp+shield changed unexpectedly (%.2f -> %.2f)" % [wid, dps, eff_before, eff_after])
		if wind_f > 0.0 and p.weather.intensity > 0.5:
			if wind_push < 0.01 and v.linear_velocity.length() < 0.1:
				_bad("weather_wind", "weather '%s' (wind %.3f): no wind push (speed %.3f)" % [wid, wind_f, v.linear_velocity.length()])
		summary.append("%s: intensity=%.2f dps=%.2f wind=%.3f hp+shield %.2f->%.2f events=%d dmg=%.3f push=%.3f" % [wid, p.weather.intensity, dps, wind_f, eff_before, eff_after, ev_count, ev_total, wind_push])
		# reset velocity for a clean push measurement next weather
		v.linear_velocity = Vector2.ZERO
	Ev.off("part_damaged", dmg_cb)
	# clear weather ramps back down
	p.weather.force_weather("clear", 300.0)
	for i in 15:
		p.weather.tick(0.2)
	await t.step(10)
	if p.weather.intensity > 0.02:
		_bad("weather_clear", "clear weather intensity did not ramp down (%.3f)" % p.weather.intensity)
	var hp_final := _hp_sum(v)
	if hp_final > hp_start or not is_finite(hp_final):
		_bad("weather_hull", "final hull hp %.2f invalid (started %.2f)" % [hp_final, hp_start])
	v.queue_free()
	await t.step(2)
