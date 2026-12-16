extends RefCounted
## Breaker: random flight soak (attack 5 of the physics brief).
## 40 random designs x 40 simulated seconds of random control, invariants checked every frame.

const H := preload("res://tests/breaker/physics/helpers.gd")
const MASTER_SEED := 55123
const SOAK_FRAMES := 2400 # 40 s at 60 Hz
const TOGGLE_FRAMES := 18 # 0.3 s
const POOL: Array[String] = [
	"hull", "hull", "armor", "hull_wedge", "strut",
	"thruster_s", "thruster_m", "thruster_m", "thruster_l", "rcs", "rcs",
	"reactor_s", "reactor_s", "reactor_l", "battery", "solar",
	"radiator", "radiator", "radiator", "fuel_tank", "fuel_tank_l",
	"shield_s", "shield_l", "gyro", "cockpit", "drone_core",
	"cargo_s", "cargo_l", "docking_clamp", "sensor", "wpn_pulse", "quarters",
]

func _n_from_args(default_n: int) -> int:
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--n="):
			return maxi(1, int(a.substr(4)))
	return default_n

func _random_design(rng: RandomNumberGenerator, idx: int) -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "Soak%02d" % idx
	d.add_part("cockpit", Vector2i(rng.randi_range(2, 4), rng.randi_range(1, 3)), rng.randi_range(0, 3))
	var target := rng.randi_range(8, 22)
	var thusters := 0
	var radiators := 0
	var reactors := 0
	var tries := 0
	while d.part_count() < target and tries < 300:
		tries += 1
		var frontier: Array[Vector2i] = []
		for y in 7:
			for x in 9:
				var c := Vector2i(x, y)
				if d.part_at(c) != 0:
					continue
				for dir: Vector2i in ShipDesign.DIRS4:
					var n := c + dir
					if n.x >= 0 and n.x < 9 and n.y >= 0 and n.y < 7 and d.part_at(n) != 0:
						frontier.append(c)
						break
		if frontier.is_empty():
			break
		var cell: Vector2i = frontier[rng.randi_range(0, frontier.size() - 1)]
		var def_id: String
		var r := rng.randf()
		# Make sure every design has thrusters, power, and cooling so it can actually fly.
		if thusters < 2 and r < 0.45:
			def_id = ["thruster_s", "thruster_m", "thruster_l", "rcs"][rng.randi_range(0, 3)]
		elif reactors < 1 and r < 0.5:
			def_id = ["reactor_s", "reactor_l"][rng.randi_range(0, 1)]
		elif radiators < 2 and r < 0.55:
			def_id = "radiator"
		else:
			def_id = POOL[rng.randi_range(0, POOL.size() - 1)]
		var r0 := rng.randi_range(0, 3)
		for ri in 4:
			var uid := d.add_part(def_id, cell, (r0 + ri) % 4)
			if uid >= 0:
				if def_id.begins_with("thruster_") or def_id == "rcs":
					thusters += 1
				elif def_id.begins_with("reactor_"):
					reactors += 1
				elif def_id == "radiator":
					radiators += 1
				break
	return d

func _bounds_ok(v: Vessel) -> String:
	if not H.state_finite(v):
		return "non-finite state pos=%s vel=%s rot=%s ang=%s energy=%s fuel=%s shield=%s heat=%s ratio=%s" % [str(v.global_position), str(v.linear_velocity), str(v.rotation), str(v.angular_velocity), str(v.energy), str(v.fuel), str(v.shield), str(v.heat), str(v.power_ratio)]
	var speed := v.linear_velocity.length()
	if speed >= 6000.0:
		return "speed %.2f >= 6000 px/s" % speed
	if absf(v.angular_velocity) >= 40.0:
		return "angular speed %.2f >= 40 rad/s" % absf(v.angular_velocity)
	var battery := float(v.stats.get("battery", 0.0))
	if v.energy < -1e-4 or v.energy > battery + 1e-3:
		return "energy %.4f outside [0, %.4f]" % [v.energy, battery]
	var fuel_cap := float(v.stats.get("fuel_cap", 0.0))
	if v.fuel < -1e-5 or v.fuel > fuel_cap + 1e-4:
		return "fuel %.4f outside [0, %.4f]" % [v.fuel, fuel_cap]
	var shield_cap := float(v.stats.get("shield_cap", 0.0))
	if v.shield < -1e-5 or v.shield > shield_cap + 1e-4:
		return "shield %.4f outside [0, %.4f]" % [v.shield, shield_cap]
	var heat_cap := float(v.stats.get("heat_cap", 0.0))
	if v.heat < -1e-5 or v.heat > heat_cap + 2000.0 + 1e-3:
		return "heat %.2f outside [0, %.2f+2000]" % [v.heat, heat_cap]
	if v.power_ratio < -1e-5 or v.power_ratio > 1.0 + 1e-5:
		return "power_ratio %.5f outside 0..1" % v.power_ratio
	return ""

func _world_vessels(w: Node) -> Array[Vessel]:
	var out: Array[Vessel] = []
	for c: Node in w.get_children():
		if c is Vessel and is_instance_valid(c) and c.design != null and not c.is_queued_for_deletion():
			out.append(c as Vessel)
	return out

func run(t: TestCtx) -> void:
	await t.step(1)
	var orig_assist: Variant = Settings.get_value("flight_assist")
	Settings.set_value("flight_assist", true, false)
	Game.mode = C.GAME_NORMAL
	var n := _n_from_args(40)
	print("   [soak] designs=%d frames_per_design=%d master_seed=%d" % [n, SOAK_FRAMES, MASTER_SEED])
	var total_frames := 0
	var total_vessel_frames := 0
	var global_max_speed := 0.0
	var global_max_ang := 0.0
	var global_max_heat_over := 0.0
	var splits_seen := 0
	var designs_destroyed_early := 0

	for di in n:
		var rng := RandomNumberGenerator.new()
		rng.seed = MASTER_SEED + di * 104729
		var d := _random_design(rng, di)
		var w := Node2D.new()
		w.name = "SoakWorld%02d" % di
		t.tree.root.add_child(w)
		Game.world = w
		var v := H.spawn(w, d, {
			"pos": Vector2(rng.randf_range(-500, 500), rng.randf_range(-500, 500)),
			"rot": rng.randf_range(-PI, PI),
			"team": C.TEAM_PLAYER,
		})
		await t.step(1)
		var next_toggle := 0
		var cur_thrust := Vector2.ZERO
		var cur_turn := 0.0
		var cur_boost := false
		var cur_brake := false
		var failure := ""
		var fail_frame := -1
		var frames_run := 0
		var seen_ids: Dictionary = {}
		for f in SOAK_FRAMES:
			if f >= next_toggle:
				next_toggle = f + TOGGLE_FRAMES
				var ang := rng.randf_range(-PI, PI)
				var mag := rng.randf_range(0.0, 1.0)
				if rng.randf() < 0.15:
					mag = 0.0
				cur_thrust = Vector2.RIGHT.rotated(ang) * mag
				cur_turn = rng.randf_range(-1.0, 1.0)
				if rng.randf() < 0.25:
					cur_turn = 0.0
				cur_boost = rng.randf() < 0.30
				cur_brake = rng.randf() < 0.15
				for vv: Vessel in _world_vessels(w):
					vv.control["thrust"] = cur_thrust
					vv.control["turn"] = cur_turn
					vv.control["boost"] = cur_boost
					vv.control["brake"] = cur_brake
			await t.step(1)
			frames_run += 1
			total_frames += 1
			var vs := _world_vessels(w)
			if vs.is_empty():
				designs_destroyed_early += 1
				break
			var cur_ids: Dictionary = {}
			for vv2: Vessel in vs:
				total_vessel_frames += 1
				cur_ids[vv2.get_instance_id()] = true
				if not seen_ids.has(vv2.get_instance_id()):
					seen_ids[vv2.get_instance_id()] = true
					if seen_ids.size() > 1:
						splits_seen += 1
				global_max_speed = maxf(global_max_speed, vv2.linear_velocity.length())
				global_max_ang = maxf(global_max_ang, absf(vv2.angular_velocity))
				var heat_cap := float(vv2.stats.get("heat_cap", 0.0))
				global_max_heat_over = maxf(global_max_heat_over, vv2.heat - heat_cap)
				var err := _bounds_ok(vv2)
				if err != "" and failure == "":
					failure = "%s (vessel %s design_parts=%d derelict=%s)" % [err, str(vv2.name), vv2.design.part_count(), str(vv2.is_derelict)]
					fail_frame = f
				if failure != "":
					break
			if failure != "":
				break
		var tag := "soak design=%d seed=%d parts=%d" % [di, MASTER_SEED + di * 104729, d.part_count()]
		if failure == "":
			t.ok(true, "%s: invariants held for %d frames" % [tag, frames_run])
		else:
			t.ok(false, "%s: frame %d: %s" % [tag, fail_frame, failure])
		# Always clean the world.
		if Game.world == w:
			Game.world = null
		w.queue_free()
		for _i in 2:
			await t.step(1)
	Settings.set_value("flight_assist", orig_assist, false)
	print("   [soak] total_frames=%d vessel_frames=%d splits=%d destroyed_early=%d max_speed=%.1f max_ang=%.2f max_heat_over_cap=%.1f" % [total_frames, total_vessel_frames, splits_seen, designs_destroyed_early, global_max_speed, global_max_ang, global_max_heat_over])
