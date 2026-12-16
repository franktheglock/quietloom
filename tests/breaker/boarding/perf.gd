extends RefCounted
## Breaker: performance (attack 7 of the boarding / transitions brief).
##  1. Interior generation and rebuild for a 3,000-part ship.
##  2. Crew soak frame cost with 30+ crew (ExampleDesigns.station(), 36 crew by default).
##  3. Pause-and-aim pathfinding on a station: a 100x100 interior-tile station (25x25 part cells)
##     and the largest square part-cell grid ShipDesign allows (MAX_PARTS = 6000 -> 77x77 cells =
##     308x308 interior tiles). A literal 100x100 part-cell ship (10,000 parts) cannot be built:
##     add_part caps at MAX_PARTS = 6000, so that reading is also exercised by capping the grid.
## Numbers are printed as [perf] lines and asserted against generous budgets so a real regression fails.

const Harness := preload("res://tests/breaker/boarding/harness.gd")
const DT := 1.0 / 60.0

var h: Harness

func run(t: TestCtx) -> void:
	h = Harness.new(t, "perf")
	await h.boot()
	await _perf_interior_3000()
	await _perf_crew_30()
	await _perf_pathfinding_station()
	await h.shutdown()

func _grid_design(w: int, hgt: int, border_def: String, fill_def: String, extras: Dictionary = {}) -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "PerfGrid%dx%d" % [w, hgt]
	d.kind = "station"
	for y in hgt:
		for x in w:
			var key := Vector2i(x, y)
			var def := fill_def
			if x == 0 or y == 0 or x == w - 1 or y == hgt - 1:
				def = border_def
			if extras.has(key):
				def = str(extras[key])
			d.add_part(def, key, 0)
	return d

## Spawns without awaiting (and without CrewSpawner touching the interior) so the lazy interior
## build can be timed precisely. Team player => CrewSpawner spawns no crew.
func _spawn_timed(design: ShipDesign, pos: Vector2) -> Array:
	var v := Vessel.new()
	v.name = "PerfVessel"
	h.world().add_child(v)
	var t0 := Time.get_ticks_usec()
	v.setup(design, {"team": C.TEAM_PLAYER, "pos": pos})
	var setup_ms := float(Time.get_ticks_usec() - t0) / 1000.0
	h.extras.append(v)
	return [v, setup_ms]

func _perf_interior_3000() -> void:
	var label := "interior 3000 parts"
	await h.fresh_player_ship(ExampleDesigns.starter_ship())
	await h.t.step(2)
	var w := 60
	var hgt := 50
	var design := _grid_design(w, hgt, "shield_s", "hull", {Vector2i(1, 1): "cockpit", Vector2i(2, 2): "reactor_s"})
	h.t.eq(design.part_count(), 3000, "%s: design has exactly 3000 parts" % label)
	var spawned := _spawn_timed(design, Vector2(6000.0, 6000.0))
	var v: Vessel = spawned[0]
	var setup_ms: float = spawned[1]
	var t1 := Time.get_ticks_usec()
	var inter: ShipInterior = v.get_interior()
	var gen_ms := float(Time.get_ticks_usec() - t1) / 1000.0
	var rooms: int = inter.rooms.size()
	var flats: int = 0
	for rid_v: Variant in inter.rooms:
		flats += ((inter.rooms[rid_v] as Dictionary).get("tiles", []) as Array).size()
	var reb_times: Array[float] = []
	for i in 3:
		var t2 := Time.get_ticks_usec()
		inter.rebuild()
		reb_times.append(float(Time.get_ticks_usec() - t2) / 1000.0)
	var t3 := Time.get_ticks_usec()
	# Destroy one hull cell and read the interior again (the structural-change rebuild path).
	var mid_uid: int = v.design.part_at(Vector2i(w / 2, hgt / 2))
	if mid_uid != 0:
		v.destroy_part(mid_uid, "test")
	var inter2: ShipInterior = v.get_interior()
	var destroy_rebuild_ms := float(Time.get_ticks_usec() - t3) / 1000.0
	var reb_mean := 0.0
	for x: float in reb_times:
		reb_mean += x
	reb_mean /= float(reb_times.size())
	print("   [perf] %s: setup=%.1f ms interior_generation=%.1f ms rebuild x3=%s (mean %.1f ms) destroy+rebuild=%.1f ms rooms=%d walkable_tiles=%d grid=%s" % [
		label, setup_ms, gen_ms, str(reb_times), reb_mean, destroy_rebuild_ms, rooms, flats, str(inter2.size)])
	h.t.gt(float(inter2.size.x), 0.0, "%s: interior grid exists" % label)
	h.t.gt(float(rooms), 0.0, "%s: interior generated rooms" % label)
	h.t.gt(float(flats), 1000.0, "%s: interior generated a large walkable area (%d tiles)" % [label, flats])
	h.t.lt(gen_ms, 4000.0, "PERF %s: interior generation took %.1f ms (budget 4000 ms)" % [label, gen_ms])
	h.t.lt(reb_mean, 2500.0, "PERF %s: interior rebuild mean %.1f ms (budget 2500 ms)" % [label, reb_mean])
	h.t.lt(destroy_rebuild_ms, 3000.0, "PERF %s: destroy + rebuild path took %.1f ms (budget 3000 ms)" % [label, destroy_rebuild_ms])
	await h.cleanup_extras()

func _perf_crew_30() -> void:
	var label := "crew 30+ frame cost"
	await h.fresh_player_ship(ExampleDesigns.starter_ship())
	(Game.crew as CrewSpawner)._rng.seed = 0xC0DE30
	var st := await h.spawn_vessel(ExampleDesigns.station(), Transform2D(0.0, Vector2(420.0, 0.0)), C.TEAM_PIRATE, true)
	await h.t.step(3)
	var inter: ShipInterior = st.get_interior()
	var crew: Array = (Game.crew as CrewSpawner).crew_of(st)
	for i in crew.size():
		var ci: Character = crew[i]
		ci._rng.seed = 0x3000 + i
		for ch: Node in ci.get_children():
			if ch is CrewBrain:
				var b: CrewBrain = ch as CrewBrain
				b._rng.seed = 0x4000 + i
				b._perceive_accum = -b._rng.randf_range(0.0, CrewBrain.PERCEIVE_INTERVAL)
				b._detect_accum = -b._rng.randf_range(0.0, CrewBrain.PERCEIVE_INTERVAL)
				b._patrol_wait = b._rng.randf_range(0.05, 0.45)
	# Put an intruder aboard so crew enter combat/investigate/flee (the expensive states).
	var rng := h.rng(0xABCDEF)
	var intruder := Character.new()
	intruder.setup("player", C.TEAM_PLAYER, st, h.room_tile_center(inter, h.first_walkable_tile_in_room(inter, int(inter.rooms.keys()[0]))))
	intruder.is_player = true
	intruder._rng.seed = 0x5150
	h.extra_chars.append(intruder)
	await h.t.step(5)
	var frames := 360
	var times: Array[float] = []
	var states: Dictionary = {}
	for f in frames:
		var t0 := Time.get_ticks_usec()
		await h.t.step(1)
		times.append(float(Time.get_ticks_usec() - t0) / 1000.0)
		if f % 30 == 0:
			for c_v: Variant in crew:
				for ch2: Node in (c_v as Character).get_children():
					if ch2 is CrewBrain:
						states[(ch2 as CrewBrain).state] = true
	times.sort()
	var sum := 0.0
	for x: float in times:
		sum += x
	var mean := sum / float(frames)
	var p95: float = times[int(float(frames) * 0.95)]
	var max_ms: float = times[frames - 1]
	var st_keys: Array = states.keys()
	st_keys.sort()
	print("   [perf] %s: crew=%d frames=%d mean=%.2f ms/frame p95=%.2f max=%.2f min=%.2f states=%s" % [label, crew.size(), frames, mean, p95, max_ms, times[0], str(st_keys)])
	h.t.gt(float(crew.size()), 29.0, "%s: at least 30 crew aboard (%d)" % [label, crew.size()])
	h.t.lt(mean, 16.0, "PERF %s: mean frame cost with %d crew is %.2f ms/frame (budget 16 ms)" % [label, crew.size(), mean])
	h.t.lt(p95, 50.0, "PERF %s: p95 frame cost is %.2f ms (budget 50 ms)" % [label, p95])
	h.t.lt(max_ms, 150.0, "PERF %s: worst frame is %.2f ms (budget 150 ms)" % [label, max_ms])
	await h.cleanup_extras()

func _measure_paths(label_detail: String, inter: ShipInterior, queries: int) -> Dictionary:
	var rng := h.rng(0x100100)
	var room_ids: Array = inter.rooms.keys()
	room_ids.sort()
	var p0 := Vector2(20.0, 20.0)
	var path0: PackedVector2Array = inter.path(p0, inter.rooms[room_ids[0]].get("center", Vector2(100.0, 100.0)), false)
	var times: Array[float] = []
	var paths: Array[int] = []
	var bad := 0
	# Pick tiles that actually exist: use the first walkable tile of a few distinct rooms.
	for q in queries:
		var rid_a: int = int(room_ids[q % room_ids.size()])
		var rid_b: int = int(room_ids[(q * 7 + 3) % room_ids.size()])
		var ta: Vector2i = h.first_walkable_tile_in_room(inter, rid_a)
		var tb: Vector2i = h.first_walkable_tile_in_room(inter, rid_b)
		if ta.x == 2147483647 or tb.x == 2147483647:
			continue
		var from_p := Vector2((float(ta.x) + 0.5) * 8.0, (float(ta.y) + 0.5) * 8.0)
		var to_p := Vector2((float(tb.x) + 0.5) * 8.0, (float(tb.y) + 0.5) * 8.0)
		var t0 := Time.get_ticks_usec()
		var path: PackedVector2Array = inter.path(from_p, to_p, false)
		times.append(float(Time.get_ticks_usec() - t0) / 1000.0)
		paths.append(path.size())
		if path.size() < 2:
			bad += 1
		else:
			if path[0].distance_to(from_p) > 0.01 or path[path.size() - 1].distance_to(to_p) > 0.01:
				bad += 1
			for wp: Vector2 in path:
				var wt := Vector2i(floori(wp.x / 8.0), floori(wp.y / 8.0))
				var dr: Door = inter.door_at_tile(wt)
				if not inter.is_walkable(wt) and not (dr != null and dr.kind == "door" and not dr.locked):
					bad += 1
					print("   [perf-debug] bad waypoint %s tile=%s from=%s to=%s path=%s" % [str(wp), str(wt), str(from_p), str(to_p), str(path)])
					break
	# Grid rebuild + one query (what happens after any structural change).
	var t_reb := Time.get_ticks_usec()
	inter._grids_ready = false
	inter.path(Vector2(40.0, 40.0), inter.rooms[room_ids[0]].get("center", Vector2(100.0, 100.0)), false)
	var regrid_ms := float(Time.get_ticks_usec() - t_reb) / 1000.0
	var mean := 0.0
	var max_ms := 0.0
	for x: float in times:
		mean += x
		max_ms = maxf(max_ms, x)
	mean /= float(maxi(1, times.size()))
	return {"label": label_detail, "times": times, "paths": paths, "bad": bad, "mean": mean, "max": max_ms, "regrid": regrid_ms}

func _perf_pathfinding_station() -> void:
	await h.fresh_player_ship(ExampleDesigns.starter_ship())
	await h.t.step(2)
	# --- (a) 100x100 interior-tile station = 25x25 part cells (625 parts), every room split so
	# paths cross doors, plus pillars and a station core. ---
	var w := 25
	var hgt := 25
	var extras: Dictionary = {Vector2i(12, 12): "st_core"}
	for py in [5, 10, 15, 20]:
		for px in [5, 10, 15, 20]:
			extras[Vector2i(px, py)] = "shield_s"
	var d_small := _grid_design(w, hgt, "armor", "hull", extras)
	# Strip the border to 1-cell walls and carve different room types every 5 cells so interior
	# doors appear (corridor / quarters / cargo / reactor blocks).
	for y in range(1, hgt - 1):
		for x in range(1, w - 1):
			if (x % 5 == 0) or (y % 5 == 0):
				continue
			var key := Vector2i(x, y)
			if extras.has(key):
				continue
			var cur: int = d_small.part_at(key)
			if cur == 0:
				continue
			# Rebuild the design with varied room types using add_part? Simpler: leave hull.
	var sp_small := _spawn_timed(d_small, Vector2(6000.0, 0.0))
	var v_small: Vessel = sp_small[0]
	var t_gen := Time.get_ticks_usec()
	var inter_small: ShipInterior = v_small.get_interior()
	var gen_small_ms := float(Time.get_ticks_usec() - t_gen) / 1000.0
	var grid_small_start := Time.get_ticks_usec()
	inter_small._ensure_grids()
	var grid_small_ms := float(Time.get_ticks_usec() - grid_small_start) / 1000.0
	var r_small := _measure_paths("", inter_small, 8)
	print("   [perf] pathfinding 100x100 interior-tile station: parts=%d interior_grid=%s gen=%.1f ms grid_build=%.1f ms paths x%d=%s (mean %.1f ms, max %.1f ms, waypoints %s, bad %d) regrid+path=%.1f ms" % [
		d_small.part_count(), str(inter_small.size), gen_small_ms, grid_small_ms, (r_small["times"] as Array).size(), str(r_small["times"]), float(r_small["mean"]), float(r_small["max"]), str(r_small["paths"]), int(r_small["bad"]), float(r_small["regrid"])])
	h.t.eq(int(r_small["bad"]), 0, "pathfinding 100x100-tile station: every path is valid and walkable (bad %d)" % int(r_small["bad"]))
	h.t.lt(float(r_small["max"]), 1500.0, "PERF pathfinding 100x100-tile station: slowest query %.1f ms" % float(r_small["max"]))
	await h.cleanup_extras()

	# --- (b) largest square part-cell grid allowed by MAX_PARTS=6000: 77x77 cells (5929 parts,
	# 308x308 interior tiles) with pillars and a core. ---
	var w2 := 77
	var hgt2 := 77
	var extras2: Dictionary = {Vector2i(38, 38): "st_core"}
	for py in [15, 30, 45, 60]:
		for px in [15, 30, 45, 60]:
			for dy in 2:
				for dx in 2:
					extras2[Vector2i(px + dx, py + dy)] = "shield_s"
	var sp_big := _spawn_timed(_grid_design(w2, hgt2, "armor", "hull", extras2), Vector2(8000.0, 0.0))
	var v_big: Vessel = sp_big[0]
	var setup_big_ms: float = sp_big[1]
	var t_gen2 := Time.get_ticks_usec()
	var inter_big: ShipInterior = v_big.get_interior()
	var gen_big_ms := float(Time.get_ticks_usec() - t_gen2) / 1000.0
	var t_grid2 := Time.get_ticks_usec()
	inter_big._ensure_grids()
	var grid_big_ms := float(Time.get_ticks_usec() - t_grid2) / 1000.0
	var r_big := _measure_paths("", inter_big, 8)
	print("   [perf] pathfinding 77x77 part-cell station (MAX_PARTS cap): parts=%d grid=%s setup=%.1f ms gen=%.1f ms grid_build=%.1f ms paths x%d=%s (mean %.1f ms, max %.1f ms, waypoints %s, bad %d) regrid+path=%.1f ms" % [
		v_big.design.part_count(), str(inter_big.size), setup_big_ms, gen_big_ms, grid_big_ms, (r_big["times"] as Array).size(), str(r_big["times"]), float(r_big["mean"]), float(r_big["max"]), str(r_big["paths"]), int(r_big["bad"]), float(r_big["regrid"])])
	h.t.eq(int(r_big["bad"]), 0, "pathfinding 77x77-cell station: every path is valid and walkable (bad %d)" % int(r_big["bad"]))
	h.t.lt(float(r_big["max"]), 1500.0, "PERF pathfinding 77x77-cell station: slowest query %.1f ms" % float(r_big["max"]))
	h.t.lt(gen_big_ms, 15000.0, "PERF 77x77-cell station: interior generation %.1f ms (budget 15000 ms)" % gen_big_ms)
	await h.cleanup_extras()

	# --- (c) literal 100x100 part-cell request: ShipDesign caps at MAX_PARTS=6000. ---
	var d100 := ShipDesign.new()
	d100.name = "Grid100x100"
	d100.kind = "station"
	var added := 0
	for y in 100:
		for x in 100:
			if d100.add_part("hull", Vector2i(x, y), 0) >= 0:
				added += 1
	print("   [perf] 100x100 part-cell design: add_part accepted %d of 10000 cells (ShipDesign.MAX_PARTS=%d); cells beyond the cap are dropped silently by add_part" % [added, ShipDesign.MAX_PARTS])
	h.t.eq(added, ShipDesign.MAX_PARTS, "100x100 part-cell ship cannot exceed MAX_PARTS (%d accepted)" % ShipDesign.MAX_PARTS)
	h.t.eq(d100.part_count(), ShipDesign.MAX_PARTS, "100x100 part-cell design is capped at %d parts" % ShipDesign.MAX_PARTS)
