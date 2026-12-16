extends RefCounted
## Breaker: performance stress scenes (attack 11 of the physics brief).

const H := preload("res://tests/breaker/physics/helpers.gd")
const FRAMES := 600

func _thirty_part_design() -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "Perf30"
	var grid := [
		["thruster_m", "hull", "hull", "hull", "hull", "armor"],
		["hull", "reactor_s", "radiator", "battery", "fuel_tank", "armor"],
		["thruster_m", "hull", "cockpit", "shield_s", "radiator", "armor"],
		["hull", "cargo_s", "rcs", "hull", "gyro", "armor"],
		["hull", "hull", "hull", "hull", "hull", "armor"],
	]
	for y in grid.size():
		for x in (grid[y] as Array).size():
			d.add_part(str(grid[y][x]), Vector2i(x, y), 0)
	return d

func _large_design(w_cells: int, h_cells: int) -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "Perf5000"
	for y in h_cells:
		for x in w_cells:
			var def_id := "hull"
			if y == 0:
				if x == 0:
					def_id = "cockpit"
				elif x == 1:
					def_id = "thruster_m"
				elif x == 2:
					def_id = "reactor_s"
				elif x == 3:
					def_id = "radiator"
				elif x == 4:
					def_id = "fuel_tank"
			d.add_part(def_id, Vector2i(x, y), 0)
	return d

func _small_design() -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "PerfSmall"
	d.add_part("cockpit", Vector2i(0, 0), 0)
	d.add_part("thruster_m", Vector2i(1, 0), 0)
	d.add_part("reactor_s", Vector2i(2, 0), 0)
	d.add_part("radiator", Vector2i(3, 0), 0)
	d.add_part("hull", Vector2i(1, 1), 0)
	return d

func _thrusters_design(count: int) -> ShipDesign:
	# 48x48 grid: 2000 thruster_s, 301 reactor_s (power 12040 >= 2000*6 + 5), 1 cockpit, rest hull.
	var d := ShipDesign.new()
	d.name = "Perf2000Thrusters"
	var placed_thr := 0
	var placed_react := 0
	var placed_cockpit := false
	var cols := 48
	for i in 2304:
		var x := i % cols
		var y := i / cols
		var def_id := "hull"
		if i < 2000:
			def_id = "thruster_s"
			placed_thr += 1
		elif i < 2000 + 301:
			def_id = "reactor_s"
			placed_react += 1
		elif i == 2000 + 301:
			def_id = "cockpit"
			placed_cockpit = true
		d.add_part(def_id, Vector2i(x, y), 0)
	d.name = "Perf2000Thrusters_%d_%d_%s" % [placed_thr, placed_react, str(placed_cockpit)]
	return d

func run(t: TestCtx) -> void:
	await t.step(1)
	Game.mode = C.GAME_NORMAL
	var orig_assist: Variant = Settings.get_value("flight_assist")
	Settings.set_value("flight_assist", true, false)

	# --- Scene A: 300 ships x 30 parts, 600 frames ---
	var w := await H.make_world(t, "PerfA")
	var design30 := _thirty_part_design()
	var t_setup0 := Time.get_ticks_usec()
	var ships_a: Array[Vessel] = []
	for i in 300:
		var gx := i % 20
		var gy := i / 20
		var v := H.spawn(w, design30, {"pos": Vector2(float(gx) * 9000.0, float(gy) * 9000.0), "team": C.TEAM_PLAYER})
		v.control["thrust"] = Vector2(1, 0)
		ships_a.append(v)
	var setup_a_ms := float(Time.get_ticks_usec() - t_setup0) / 1000.0
	await t.step(1)
	var start_a := Time.get_ticks_usec()
	for i in FRAMES:
		await t.step(1)
	var elapsed_a_ms := float(Time.get_ticks_usec() - start_a) / 1000.0
	var ms_per_tick_a := elapsed_a_ms / float(FRAMES)
	var alive_a := 0
	for v2: Vessel in ships_a:
		if is_instance_valid(v2) and v2.design != null and v2.design.part_count() == 30:
			alive_a += 1
	print("   [perf] 300 ships x 30 parts: setup=%.1f ms, %d frames in %.1f ms => %.3f ms/tick (%.0f FPS equivalent)" % [setup_a_ms, FRAMES, elapsed_a_ms, ms_per_tick_a, 1000.0 / maxf(ms_per_tick_a, 0.0001)])
	t.eq(ships_a.size(), 300, "scene A spawned 300 ships")
	t.eq(design30.part_count(), 30, "scene A design has 30 parts")
	t.eq(alive_a, 300, "scene A all 300 ships still alive with 30 parts after 600 frames")
	t.ok(ms_per_tick_a > 0.0 and ms_per_tick_a < 100.0, "scene A per-tick simulation time finite and under 100 ms (%.3f ms/tick)" % ms_per_tick_a)
	await H.free_world(t, w)

	# --- Scene B: one 5000-part ship + 50 small ships, 600 frames ---
	w = await H.make_world(t, "PerfB")
	var big_d := _large_design(100, 50)
	var t_setup_b := Time.get_ticks_usec()
	var big := H.spawn(w, big_d, {"pos": Vector2(0, 0), "team": C.TEAM_PLAYER})
	big.control["thrust"] = Vector2(1, 0)
	var smalls: Array[Vessel] = []
	var small_d := _small_design()
	for i in 50:
		var sx := 12000.0 + float(i % 10) * 2000.0
		var sy := 4000.0 + float(i / 10) * 2000.0
		var s := H.spawn(w, small_d, {"pos": Vector2(sx, sy), "team": C.TEAM_PLAYER})
		s.control["thrust"] = Vector2(1, 0)
		smalls.append(s)
	var setup_b_ms := float(Time.get_ticks_usec() - t_setup_b) / 1000.0
	await t.step(1)
	var start_b := Time.get_ticks_usec()
	for i in FRAMES:
		await t.step(1)
	var elapsed_b_ms := float(Time.get_ticks_usec() - start_b) / 1000.0
	var ms_per_tick_b := elapsed_b_ms / float(FRAMES)
	var big_ok := is_instance_valid(big) and big.design != null and big.design.part_count() == 5000
	var small_alive := 0
	for s2: Vessel in smalls:
		if is_instance_valid(s2) and s2.design != null and s2.design.part_count() == 5:
			small_alive += 1
	print("   [perf] 5000-part ship + 50 small ships: setup=%.1f ms, shapes=%d, %d frames in %.1f ms => %.3f ms/tick (%.0f FPS equivalent)" % [setup_b_ms, big.shape_count() if is_instance_valid(big) else -1, FRAMES, elapsed_b_ms, ms_per_tick_b, 1000.0 / maxf(ms_per_tick_b, 0.0001)])
	t.eq(big_d.part_count(), 5000, "scene B big design has 5000 parts")
	t.ok(big_ok, "scene B 5000-part ship survives 600 frames with all 5000 parts")
	t.eq(small_alive, 50, "scene B all 50 small ships survive 600 frames")
	t.ok(ms_per_tick_b > 0.0 and ms_per_tick_b < 100.0, "scene B per-tick simulation time finite and under 100 ms (%.3f ms/tick)" % ms_per_tick_b)
	await H.free_world(t, w)

	# --- Scene C: one ship with 2000 thrusters firing, 600 frames ---
	w = await H.make_world(t, "PerfC")
	var td := _thrusters_design(2000)
	var t_setup_c := Time.get_ticks_usec()
	var tv := H.spawn(w, td, {"pos": Vector2(0, 0), "team": C.TEAM_PLAYER})
	tv.control["thrust"] = Vector2(1, 0)
	var setup_c_ms := float(Time.get_ticks_usec() - t_setup_c) / 1000.0
	await t.step(1)
	var start_c := Time.get_ticks_usec()
	var max_ratio := 0.0
	var min_ratio := 1.0
	for i in FRAMES:
		await t.step(1)
		max_ratio = maxf(max_ratio, tv.power_ratio)
		min_ratio = minf(min_ratio, tv.power_ratio)
	var elapsed_c_ms := float(Time.get_ticks_usec() - start_c) / 1000.0
	var ms_per_tick_c := elapsed_c_ms / float(FRAMES)
	var thr_part_count := 0
	if is_instance_valid(tv):
		for uid_v: Variant in tv.design.parts:
			if str(tv.design.parts[uid_v]["def"]) == "thruster_s":
				thr_part_count += 1
	print("   [perf] 2000 thrusters firing (%d parts): setup=%.1f ms, %d frames in %.1f ms => %.3f ms/tick, power_ratio %.4f..%.4f, thrusters left=%d" % [td.part_count(), setup_c_ms, FRAMES, elapsed_c_ms, ms_per_tick_c, min_ratio, max_ratio, thr_part_count])
	t.eq(td.part_count(), 2304, "scene C design has 2000 thrusters + 301 reactors + cockpit + 2 hulls (2304 parts)")
	t.eq(thr_part_count, 2000, "scene C all 2000 thrusters still present after 600 frames")
	t.ok(tv.linear_velocity.length() > 1.0, "scene C 2000-thruster ship actually accelerates (speed %.2f)" % tv.linear_velocity.length())
	t.ok(ms_per_tick_c > 0.0 and ms_per_tick_c < 100.0, "scene C per-tick simulation time finite and under 100 ms (%.3f ms/tick)" % ms_per_tick_c)
	t.ok(ms_per_tick_c <= 16.7, "scene C 2000-thruster ship fits a 60 FPS physics budget of 16.7 ms/tick (got %.3f ms/tick)" % ms_per_tick_c)
	if is_instance_valid(tv):
		tv.queue_free()
	await H.free_world(t, w)
	Settings.set_value("flight_assist", orig_assist, false)
