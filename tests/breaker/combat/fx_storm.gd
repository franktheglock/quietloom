extends RefCounted
## Combat breaker: FX event storms through the real Fx node. Particle pool, arc pool, light pool
## and pending secondary explosions must stay capped and finite, node counts fixed, recovery clean.

const H := preload("res://tests/breaker/combat/helpers.gd")

var _rng := RandomNumberGenerator.new()

func run(t: TestCtx) -> void:
	_rng.seed = 0xF00D5EED
	await t.step(1)
	await _test_single_tick_storm(t)
	await _test_sustained_storm(t)
	await _test_arc_and_pending_caps(t)
	await _test_real_combat_storm(t)
	Sfx.stop_all()
	await t.step(2)

func _new_fx(t: TestCtx, w: Node) -> Fx:
	var fx := Fx.new()
	fx.name = "Fx"
	w.add_child(fx)
	fx._rng.seed = 0xF00D5EED
	await t.step(1)
	return fx

func _check_caps(t: TestCtx, fx: Fx, label: String, child_nodes: int) -> bool:
	var cap: int = fx.capacity()
	var ok := true
	if fx.live_count() > cap:
		ok = false
		t.ok(false, "%s: live particles %d exceed capacity %d" % [label, fx.live_count(), cap])
	if fx.arcs_active() > Fx.MAX_ARCS:
		ok = false
		t.ok(false, "%s: active arcs %d exceed MAX_ARCS %d" % [label, fx.arcs_active(), Fx.MAX_ARCS])
	if fx.pending_count() > Fx.MAX_PENDING:
		ok = false
		t.ok(false, "%s: pending secondary explosions %d exceed MAX_PENDING %d" % [label, fx.pending_count(), Fx.MAX_PENDING])
	if fx.active_lights() > fx.light_count():
		ok = false
		t.ok(false, "%s: active lights %d exceed light pool %d" % [label, fx.active_lights(), fx.light_count()])
	if fx.get_child_count() != child_nodes:
		ok = false
		t.ok(false, "%s: Fx child node count changed (%d != %d)" % [label, fx.get_child_count(), child_nodes])
	return ok

func _test_single_tick_storm(t: TestCtx) -> void:
	var w := H.make_world(t, "Fx_SingleStorm")
	var fx: Fx = await _new_fx(t, w)
	var child_nodes: int = fx.get_child_count()
	var cap: int = fx.capacity()
	t.gt(float(cap), 0.0, "setup: FX particle pool enabled (capacity %d)" % cap)
	var t0 := Time.get_ticks_usec()
	# One frame of absurd event volume.
	for i in 8000:
		var p := Vector2(_rng.randf_range(-500, 500), _rng.randf_range(-500, 500))
		var dir := Vector2.from_angle(_rng.randf_range(0, TAU))
		Ev.emit("fx_hit", {"pos": p, "normal": dir, "type": "kinetic", "color": Color(1, 0.8, 0.4)})
	for i in 800:
		var p2 := Vector2(_rng.randf_range(-500, 500), _rng.randf_range(-500, 500))
		Ev.emit("fx_explosion", {"pos": p2, "size": _rng.randf_range(0.3, 3.0)})
	for i in 4000:
		var a := Vector2(_rng.randf_range(-500, 500), _rng.randf_range(-500, 500))
		var b := a + Vector2.from_angle(_rng.randf_range(0, TAU)) * 120.0
		Ev.emit("fx_lightning", {"from": a, "to": b})
	for i in 2000:
		var p3 := Vector2(_rng.randf_range(-500, 500), _rng.randf_range(-500, 500))
		Ev.emit("fx_muzzle", {"pos": p3, "dir": Vector2.RIGHT, "color": Color(0.4, 0.9, 1.0), "size": 3.0})
	var emit_ms := float(Time.get_ticks_usec() - t0) / 1000.0
	t.ok(_check_caps(t, fx, "single-tick storm", child_nodes), "single-tick storm: all FX pools stay capped (live=%d/%d arcs=%d pending=%d)" % [fx.live_count(), cap, fx.arcs_active(), fx.pending_count()])
	await t.step(1)
	t.ok(_check_caps(t, fx, "single-tick storm +1 tick", child_nodes), "single-tick storm after one tick: pools still capped (live=%d arcs=%d pending=%d)" % [fx.live_count(), fx.arcs_active(), fx.pending_count()])
	print("   [fx] single-tick storm: 8000 hits + 800 explosions + 4000 lightning + 2000 muzzle emitted in %.1f ms, live=%d/%d, arcs=%d" % [emit_ms, fx.live_count(), cap, fx.arcs_active()])
	# Let the storm drain: all arcs gone within ~0.15 s and particles within a few seconds.
	await t.step(20)
	t.eq(fx.arcs_active(), 0, "all lightning arcs expired 0.33 s after the storm")
	await t.step(200)
	t.eq(fx.pending_count(), 0, "all pending secondary explosions fired within 3.7 s")
	t.ok(_check_caps(t, fx, "post-storm", child_nodes), "post-storm caps hold")
	t.lt(float(fx.live_count()), float(cap), "particle pool drains after the storm (live=%d/%d)" % [fx.live_count(), cap])
	t.eq(fx.live_count(), 0, "particle pool is completely empty 3.5 s after the last event (live=%d)" % fx.live_count())
	fx.queue_free()
	await H.free_world(t, w)

func _test_sustained_storm(t: TestCtx) -> void:
	var w := H.make_world(t, "Fx_Sustained")
	var fx: Fx = await _new_fx(t, w)
	var child_nodes: int = fx.get_child_count()
	var cap: int = fx.capacity()
	var all_ok := true
	var sum_ms := 0.0
	var worst_ms := 0.0
	var max_live := 0
	for tick in 150:
		for i in 120:
			var p := Vector2(_rng.randf_range(-400, 400), _rng.randf_range(-400, 400))
			Ev.emit("fx_hit", {"pos": p, "normal": Vector2.RIGHT, "type": "energy", "color": Color(0.4, 0.9, 1.0)})
		for i in 6:
			Ev.emit("fx_explosion", {"pos": Vector2(_rng.randf_range(-400, 400), _rng.randf_range(-400, 400)), "size": 0.8})
		for i in 12:
			var a := Vector2(_rng.randf_range(-400, 400), _rng.randf_range(-400, 400))
			Ev.emit("fx_lightning", {"from": a, "to": a + Vector2(100, 40)})
		for i in 6:
			Ev.emit("fx_muzzle", {"pos": Vector2(_rng.randf_range(-400, 400), 0), "dir": Vector2.RIGHT, "color": Color.WHITE, "size": 3.0})
		var t0 := Time.get_ticks_usec()
		await t.step(1)
		var dt := float(Time.get_ticks_usec() - t0) / 1000.0
		sum_ms += dt
		worst_ms = maxf(worst_ms, dt)
		max_live = maxi(max_live, fx.live_count())
		if tick % 15 == 0:
			if not _check_caps(t, fx, "sustained tick %d" % tick, child_nodes):
				all_ok = false
				break
	t.ok(all_ok, "sustained FX storm (150 ticks, 144 events/tick): every pool stays capped and node count fixed")
	t.eq(fx.pending_count(), 0, "sustained FX storm leaves no pending secondary explosions")
	t.lt(float(max_live), float(cap + 1), "sustained storm live particles stay within capacity (max %d/%d)" % [max_live, cap])
	print("   [fx] sustained storm: 150 ticks avg %.2f ms/tick (worst %.2f), max live %d/%d" % [sum_ms / 150.0, worst_ms, max_live, cap])
	fx.queue_free()
	await H.free_world(t, w)

func _test_arc_and_pending_caps(t: TestCtx) -> void:
	var w := H.make_world(t, "Fx_Caps")
	var fx: Fx = await _new_fx(t, w)
	var child_nodes: int = fx.get_child_count()
	# 1000 arcs requested in one tick.
	for i in 1000:
		Ev.emit("fx_lightning", {"from": Vector2(i, 0), "to": Vector2(i + 80, 30)})
	t.lt(float(fx.arcs_active()), float(Fx.MAX_ARCS + 1), "1000 lightning requests in one tick cap the arc pool at MAX_ARCS (active=%d, max=%d)" % [fx.arcs_active(), Fx.MAX_ARCS])
	await t.step(15)
	t.eq(fx.arcs_active(), 0, "capped arcs all expire")
	# 300 vessel_destroyed events in one tick: pending secondary explosions capped, node count fixed.
	var victim := H.spawn(w, H.block_design(), Vector2.ZERO, C.TEAM_PIRATE, {"freeze": true})
	await t.step(1)
	for i in 300:
		Ev.emit("vessel_destroyed", {"vessel": victim})
	t.lt(float(fx.pending_count()), float(Fx.MAX_PENDING + 1), "300 vessel_destroyed events cap pending secondary explosions at MAX_PENDING (pending=%d, max=%d)" % [fx.pending_count(), Fx.MAX_PENDING])
	t.ok(_check_caps(t, fx, "pending cap", child_nodes), "pending cap keeps all FX pools bounded")
	await t.step(60)
	t.eq(fx.pending_count(), 0, "pending secondary explosions all fire within 1 s")
	t.ok(fx.live_count() <= fx.capacity(), "particle pool still within capacity after 300 death explosions")
	fx.queue_free()
	await H.free_world(t, w)

func _test_real_combat_storm(t: TestCtx) -> void:
	var w := H.make_world(t, "Fx_Combat")
	var cm := H.add_cm(w)
	var fx: Fx = await _new_fx(t, w)
	var child_nodes: int = fx.get_child_count()
	var proj: Projectiles = cm.projectiles
	proj.clear()
	var mods: Array = []
	for id in ["split", "chain", "explosive", "gravity", "fire", "emp", "cryo", "corrosive"]:
		mods.append({"id": id, "n": int(DB.mod(id).get("max", 2))})
	# 8 shooters with the combo weapon aimed at a wall of 6 pirate ships.
	var shooters: Array[Vessel] = []
	for i in 8:
		var d := H.gun_design("wpn_plasma", {"mods": mods})
		var v := H.spawn(w, d, Vector2(-260, -280 + i * 80), C.TEAM_PLAYER, {"freeze": true})
		shooters.append(v)
	for j in 6:
		H.spawn(w, H.block_design(), Vector2(260 + (j % 2) * 110, -220 + (j / 2) * 110), C.TEAM_PIRATE, {"freeze": true})
	await t.step(2)
	var bad := ""
	var max_live := 0
	var max_fx := 0
	var sum_ms := 0.0
	var worst_ms := 0.0
	for v2: Vessel in shooters:
		H.set_fire(v2, true)
	for tick in 180:
		var t0 := Time.get_ticks_usec()
		await t.step(1)
		var dt := float(Time.get_ticks_usec() - t0) / 1000.0
		sum_ms += dt
		worst_ms = maxf(worst_ms, dt)
		max_live = maxi(max_live, proj.active_count())
		max_fx = maxi(max_fx, fx.live_count())
		if tick % 10 == 0:
			if not _check_caps(t, fx, "combat storm tick %d" % tick, child_nodes):
				bad = "fx caps broken at tick %d" % tick
				break
			var s: Dictionary = H.projectiles_sane(proj, "combat storm tick %d" % tick)
			if not s.is_empty():
				bad = str(s)
				break
	for v3: Vessel in shooters:
		if is_instance_valid(v3):
			H.set_fire(v3, false)
	t.eq(bad, "", "real combat FX storm keeps FX pools and projectile state valid throughout (bad=%s)" % bad)
	t.ok(max_fx <= fx.capacity(), "real combat storm particles stay within the pool cap (max %d/%d)" % [max_fx, fx.capacity()])
	t.ok(max_live <= Projectiles.CAPACITY, "real combat storm projectiles stay within the pool cap (max %d)" % max_live)
	print("   [fx] real combat storm (8 plasma x 8 mods vs 6 ships, 180 ticks): avg %.2f ms/tick (worst %.2f), max live particles %d/%d, max projectiles %d" % [sum_ms / 180.0, worst_ms, max_fx, fx.capacity(), max_live])
	proj.clear()
	cm.salvage.clear()
	fx.queue_free()
	await H.free_world(t, w)
