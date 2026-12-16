extends RefCounted
## Combat breaker performance measurements: 200 split-x3 gunboats with FX active, 50 torpedo
## ships, one ship with 200 split-x3 weapons. Prints raw ms/tick numbers and asserts bounds.

const H := preload("res://tests/breaker/combat/helpers.gd")

func run(t: TestCtx) -> void:
	await t.step(1)
	await _test_200_split_ships_with_fx(t)
	await _test_50_torpedo_ships(t)
	await _test_200_weapons_one_ship(t)
	Sfx.stop_all()
	await t.step(2)

func _stress_gunboat() -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "StressGunboat"
	var w_uid: int = d.add_part("wpn_pulse", Vector2i(0, 0), 0)
	d.add_part("battery", Vector2i(1, 0), 0)
	d.add_part("reactor_s", Vector2i(2, 0), 0)
	d.add_part("radiator", Vector2i(3, 0), 0)
	d.add_part("cockpit", Vector2i(1, 1), 0)
	d.parts[w_uid]["key"] = "part_1"
	d.parts[w_uid]["mods"] = [{"id": "split", "n": 3}]
	return d

func _test_200_split_ships_with_fx(t: TestCtx) -> void:
	var w := H.make_world(t, "Perf_200Ships")
	var cm := H.add_cm(w)
	var fx := Fx.new()
	fx.name = "Fx"
	w.add_child(fx)
	fx._rng.seed = 0x200
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	proj.clear()
	var design := _stress_gunboat()
	var ships: Array[Vessel] = []
	var cols := 20
	var rows := 10
	for r in rows:
		for c in cols:
			var pos := Vector2(float(c) * 380.0 - float(cols - 1) * 190.0, float(r) * 520.0)
			var v := H.spawn(w, design, pos, C.TEAM_PIRATE, {"rot": -PI * 0.5})
			ships.append(v)
	await t.step(2)
	for v2: Vessel in ships:
		v2.control["fire"] = {"part_1": true}
	var ticks := 300
	var sum_ms := 0.0
	var worst_ms := 0.0
	var max_live := 0
	var max_fx := 0
	var bad := ""
	for i in ticks:
		var t0 := Time.get_ticks_usec()
		await t.step(1)
		var dt := float(Time.get_ticks_usec() - t0) / 1000.0
		sum_ms += dt
		worst_ms = maxf(worst_ms, dt)
		max_live = maxi(max_live, proj.active_count())
		max_fx = maxi(max_fx, fx.live_count())
		if i % 30 == 0:
			var s: Dictionary = H.projectiles_sane(proj, "200 ships tick %d" % i)
			if not s.is_empty():
				bad = str(s)
				break
	var avg := sum_ms / float(ticks)
	var total_shots := 0
	for v3: Vessel in ships:
		var wc: WeaponController = cm.controller_for(v3)
		if wc != null:
			total_shots += wc.shots_fired
	print("   [perf] 200 split-x3 ships + FX, %d ticks: avg %.2f ms/tick, worst %.2f ms, max live projectiles %d, max FX particles %d/%d, shots %d" % [ticks, avg, worst_ms, max_live, max_fx, fx.capacity(), total_shots])
	t.eq(bad, "", "200 split ships + FX: projectile state stays finite (bad=%s)" % bad)
	t.ok(max_live <= Projectiles.CAPACITY, "200 split ships: live projectiles never exceed cap (max %d)" % max_live)
	t.ok(max_fx <= fx.capacity(), "200 split ships: FX particles stay within pool (max %d/%d)" % [max_fx, fx.capacity()])
	t.gt(float(total_shots), 1000.0, "200 ships really fired (shots=%d)" % total_shots)
	proj.clear()
	for v4: Vessel in ships:
		if is_instance_valid(v4):
			v4.queue_free()
	await t.step(3)
	fx.queue_free()
	await t.step(1)
	await H.free_world(t, w)

func _torpedo_ship_design() -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "TorpedoShip"
	var uid: int = d.add_part("wpn_torpedo", Vector2i(0, 0), 0)
	d.parts[uid]["key"] = "part_1"
	d.parts[uid]["mods"] = [{"id": "split", "n": 3}, {"id": "homing", "n": 3}]
	d.add_part("battery", Vector2i(2, 0), 0)
	d.add_part("reactor_s", Vector2i(3, 0), 0)
	d.add_part("reactor_s", Vector2i(4, 0), 0)
	d.add_part("cargo_s", Vector2i(5, 0), 0)
	d.add_part("cargo_s", Vector2i(6, 0), 0)
	d.add_part("cockpit", Vector2i(2, 1), 0)
	d.add_part("radiator", Vector2i(3, 1), 0)
	d.add_part("cargo_s", Vector2i(4, 1), 0)
	return d

func _test_50_torpedo_ships(t: TestCtx) -> void:
	var w := H.make_world(t, "Perf_50Torps")
	var cm := H.add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	proj.clear()
	var design := _torpedo_ship_design()
	var ships: Array[Vessel] = []
	for i in 50:
		var pos := Vector2(float(i % 10) * 420.0, float(i / 10) * 420.0)
		var v := H.spawn(w, design, pos, C.TEAM_PIRATE, {"rot": 0.0})
		v.add_cargo("ammo_torpedoes", 2)
		ships.append(v)
	await t.step(2)
	var ready := 0
	for v2: Vessel in ships:
		var wc: WeaponController = cm.controller_for(v2)
		if wc != null and wc.weapon_count() == 1:
			ready += 1
		v2.control["fire"] = {"part_1": true}
	await t.step(1)
	for v3: Vessel in ships:
		v3.control["fire"] = {}
	var live_after_volley: int = proj.active_count()
	var ticks := 180
	var sum_ms := 0.0
	var worst_ms := 0.0
	var max_live := 0
	for i in ticks:
		var t0 := Time.get_ticks_usec()
		await t.step(1)
		var dt := float(Time.get_ticks_usec() - t0) / 1000.0
		sum_ms += dt
		worst_ms = maxf(worst_ms, dt)
		max_live = maxi(max_live, proj.active_count())
	var avg := sum_ms / float(ticks)
	print("   [perf] 50 torpedo ships (split x3 + homing x3): %d ready, %d projectiles after the volley, %d ticks: avg %.2f ms/tick, worst %.2f ms, max live %d" % [ready, live_after_volley, ticks, avg, worst_ms, max_live])
	t.eq(ready, 50, "all 50 torpedo ships armed")
	t.eq(live_after_volley, 350, "50 torpedoes x split x3 = 350 projectiles after the volley")
	t.ok(max_live <= Projectiles.CAPACITY, "50 torpedo ships stay under the projectile cap (max %d)" % max_live)
	t.eq(H.projectiles_sane(proj, "50 torpedo ships"), {}, "50 torpedo ships keep finite projectile state")
	proj.clear()
	for v4: Vessel in ships:
		if is_instance_valid(v4):
			v4.queue_free()
	await t.step(3)
	await H.free_world(t, w)

func _two_hundred_weapon_design() -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "TwoHundredGuns"
	for y in 10:
		for x in 20:
			var uid: int = d.add_part("wpn_pulse", Vector2i(x, y), 0)
			d.parts[uid]["key"] = "part_1"
			d.parts[uid]["mods"] = [{"id": "split", "n": 3}]
	# 4 rows of reactors (80 reactors: 3200 power/s, 320 heat/s).
	for y in range(10, 14):
		for x in 20:
			d.add_part("reactor_s", Vector2i(x, y), 0)
	# 3 rows of radiators + a core row (78 radiators: 936 heat/s dissipation, 3120 heat cap).
	for y in range(14, 17):
		for x in 20:
			d.add_part("radiator", Vector2i(x, y), 0)
	d.add_part("cockpit", Vector2i(0, 17), 0)
	d.add_part("battery", Vector2i(1, 17), 0)
	for x in range(2, 20):
		d.add_part("radiator", Vector2i(x, 17), 0)
	return d

func _test_200_weapons_one_ship(t: TestCtx) -> void:
	var w := H.make_world(t, "Perf_200Guns")
	var cm := H.add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	proj.clear()
	var design := _two_hundred_weapon_design()
	t.eq(design.parts.size(), 200 + 80 + 78 + 2, "setup: ship has 200 weapons + 80 reactors + 78 radiators + cockpit/battery")
	var ship := H.spawn(w, design, Vector2.ZERO, C.TEAM_PLAYER)
	await t.step(2)
	var wc: WeaponController = cm.controller_for(ship)
	t.eq(wc.weapon_count(), 200, "all 200 weapons are registered on one ship")
	H.set_fire(ship, true)
	var ticks := 180
	var sum_ms := 0.0
	var worst_ms := 0.0
	var max_live := 0
	var bad := ""
	for i in ticks:
		var t0 := Time.get_ticks_usec()
		await t.step(1)
		var dt := float(Time.get_ticks_usec() - t0) / 1000.0
		sum_ms += dt
		worst_ms = maxf(worst_ms, dt)
		max_live = maxi(max_live, proj.active_count())
		if i % 15 == 0:
			var s: Dictionary = H.projectiles_sane(proj, "200 weapons tick %d" % i)
			if not s.is_empty():
				bad = str(s)
				break
	H.set_fire(ship, false)
	var avg := sum_ms / float(ticks)
	print("   [perf] one ship with 200 split-x3 weapons (360 parts): %d ticks: avg %.2f ms/tick, worst %.2f ms, max live projectiles %d, shots %d, heat %.1f/%.1f, energy %.1f" % [ticks, avg, worst_ms, max_live, wc.shots_fired, ship.heat, float(ship.stats.get("heat_cap", 0.0)), ship.energy])
	t.eq(bad, "", "200 weapons on one ship: projectile state stays finite (bad=%s)" % bad)
	t.ok(max_live <= Projectiles.CAPACITY, "200 weapons on one ship never exceed the projectile cap (max %d)" % max_live)
	t.gt(float(wc.shots_fired), 500.0, "200 weapons ship fired hundreds of shots in 3 s (shots=%d)" % wc.shots_fired)
	t.ok(H.state_finite(ship), "200 weapons ship state stays finite")
	proj.clear()
	ship.queue_free()
	await t.step(3)
	await H.free_world(t, w)
