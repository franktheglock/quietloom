extends RefCounted
## Projectile system tests: hits, damage, anti-tunnelling, shooter immunity, life expiry, pool cap,
## gravity wells, interpolation data, terrain and registered character targets.

class FakeTerrain extends Node2D:
	var wall_x: float = 0.0
	var wall_normal: Vector2 = Vector2.LEFT
	var rays: int = 0
	var hits: int = 0
	func terrain_ray(a: Vector2, b: Vector2) -> Dictionary:
		rays += 1
		if not is_equal_approx(a.x, b.x):
			var t: float = (wall_x - a.x) / (b.x - a.x)
			if t >= 0.0 and t <= 1.0:
				var y: float = a.y + (b.y - a.y) * t
				var n: Vector2 = Vector2(-1.0, 0.0) if b.x > a.x else Vector2(1.0, 0.0)
				if wall_normal.x > 0.5:
					n = Vector2(1.0, 0.0)
				elif wall_normal.x < -0.5:
					n = Vector2(-1.0, 0.0)
				hits += 1
				return {"hit": true, "pos": Vector2(wall_x, y), "normal": n, "tile": Vector2i(0, 0)}
		return {"hit": false, "pos": Vector2.ZERO, "normal": Vector2.ZERO, "tile": Vector2i.ZERO}

class DummyChar extends Node2D:
	var team: int = C.TEAM_PIRATE
	var hp: float = 100.0
	var hits: int = 0
	var last_ctx: Variant = null
	func take_damage(amount: float, _dmg_type: String, ctx: Variant = null) -> void:
		hp -= amount
		hits += 1
		last_ctx = ctx

var _chars: Array = []

func run(t: TestCtx) -> void:
	await t.step(1)
	await _test_hit_expected_part(t)
	await _test_fast_projectile_no_tunnel(t)
	await _test_ignore_shooter_and_friendlies(t)
	await _test_life_expiry(t)
	await _test_cap_recycles(t)
	await _test_slot_reuse_and_clear(t)
	await _test_wells_projectiles(t)
	await _test_wells_vessels(t)
	await _test_interpolation_data(t)
	await _test_terrain_and_bounce(t)
	await _test_character_provider(t)

# --- helpers ---------------------------------------------------------------------------------

func _world(t: TestCtx) -> Node2D:
	var w := Node2D.new()
	w.name = "TestWorld_Projectiles"
	t.tree.root.add_child(w)
	Game.world = w
	return w

func _free_world(t: TestCtx, w: Node) -> void:
	Game.world = null
	if w != null and is_instance_valid(w):
		w.queue_free()
		await t.step(2)

func _spawn(world: Node, design: ShipDesign, pos: Vector2, team: int, frozen: bool = true) -> Vessel:
	var v := Vessel.new()
	v.name = "V"
	world.add_child(v)
	v.setup(design, {"pos": pos, "team": team})
	if frozen:
		v.freeze_mode = RigidBody2D.FREEZE_MODE_STATIC
		v.freeze = true
		v.linear_velocity = Vector2.ZERO
		v.angular_velocity = 0.0
		v.reset_physics_interpolation()
	return v

func _block_design() -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "Block"
	d.add_part("hull", Vector2i(0, 0))
	d.add_part("hull", Vector2i(1, 0))
	d.add_part("hull", Vector2i(2, 0))
	d.add_part("hull", Vector2i(0, 1))
	d.add_part("cockpit", Vector2i(1, 1))
	d.add_part("hull", Vector2i(2, 1))
	d.add_part("hull", Vector2i(0, 2))
	d.add_part("hull", Vector2i(1, 2))
	d.add_part("hull", Vector2i(2, 2))
	return d

func _row_design(n: int) -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "Row"
	for x in n:
		if x == 0:
			d.add_part("cockpit", Vector2i(x, 0))
		else:
			d.add_part("hull", Vector2i(x, 0))
	return d

func _col_design(n: int) -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "Col"
	for y in n:
		if y == 0:
			d.add_part("cockpit", Vector2i(0, y))
		else:
			d.add_part("hull", Vector2i(0, y))
	return d

func _spec(dmg: float, speed: float = 600.0, life: float = 2.0, effects: Array = []) -> Dictionary:
	return {
		"dmg": dmg, "type": "kinetic", "speed": speed, "life": life, "size": 3.0,
		"color": Color(0.4, 0.9, 1.0), "effects": effects, "weapon": "test",
	}

func _step_until_empty(t: TestCtx, proj: Projectiles, max_frames: int = 240) -> int:
	var n := 0
	while proj.active_count() > 0 and n < max_frames:
		await t.step(1)
		n += 1
	return n

# --- tests -----------------------------------------------------------------------------------

func _test_hit_expected_part(t: TestCtx) -> void:
	var w := _world(t)
	var cm := CombatManager.new()
	w.add_child(cm)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	var target := _spawn(w, _block_design(), Vector2(400, 0), C.TEAM_PIRATE)
	var shooter := _spawn(w, _row_design(2), Vector2(0, 0), C.TEAM_PLAYER)
	var uid_hit: int = target.design.part_at(Vector2i(0, 1))
	var uid_other: int = target.design.part_at(Vector2i(2, 1))
	var uid_far: int = target.design.part_at(Vector2i(0, 0))
	var hp_before: float = target.hp[uid_hit]
	var hp_other: float = target.hp[uid_other]
	var hp_far: float = target.hp[uid_far]
	var hit_pos: Vector2 = target.part_world_pos(uid_hit)
	var fx_log: Array = []
	var fx_cb := func(d: Dictionary) -> void: fx_log.append(d)
	Ev.on("fx_hit", fx_cb)
	var id: int = proj.fire(_spec(20.0), hit_pos + Vector2(-100, 0), Vector2.RIGHT, shooter, C.TEAM_PLAYER)
	t.ok(id >= 0, "fire returns a valid id")
	t.eq(proj.active_count(), 1, "one projectile active")
	await _step_until_empty(t, proj, 60)
	t.eq(proj.active_count(), 0, "projectile ended after the hit")
	t.approx(float(target.hp[uid_hit]), hp_before - 20.0, 0.01, "hit part took the expected damage")
	t.approx(float(target.hp[uid_other]), hp_other, 0.001, "other part untouched")
	t.approx(float(target.hp[uid_far]), hp_far, 0.001, "far part untouched")
	t.eq(fx_log.size(), 1, "fx_hit emitted once")
	if fx_log.size() > 0:
		var fd: Dictionary = fx_log[0]
		var fpos: Vector2 = fd.get("pos", Vector2.ZERO)
		var fnrm: Vector2 = fd.get("normal", Vector2.ZERO)
		t.ok(fpos.distance_to(Vector2(hit_pos.x - 16.0, hit_pos.y)) < 4.5, "fx_hit at the hull edge")
		t.ok(fnrm.dot(Vector2.LEFT) > 0.9, "hit normal points back at the shooter")
		t.eq(str(fd.get("type", "")), "kinetic", "fx_hit carries the damage type")
	Ev.off("fx_hit", fx_cb)
	await _free_world(t, w)

func _test_fast_projectile_no_tunnel(t: TestCtx) -> void:
	var w := _world(t)
	var cm := CombatManager.new()
	w.add_child(cm)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	# A one-cell-thick hull, 5 cells wide, frozen at (500, 300).
	var ship := _spawn(w, _row_design(5), Vector2(500, 300), C.TEAM_PIRATE)
	# Target the third cell (index 2) from directly below, at 10,000 px/s (166.7 px per tick).
	var uid: int = ship.design.part_at(Vector2i(2, 0))
	var wp: Vector2 = ship.part_world_pos(uid)
	var hp0: float = ship.hp[uid]
	# First: start far enough that one tick crosses the whole 32 px thick hull.
	var id: int = proj.fire(_spec(30.0, 10000.0, 1.0), wp + Vector2(0, 84), Vector2.UP, null, C.TEAM_PLAYER)
	t.ok(id >= 0, "fast projectile fired")
	await t.step(1)
	t.eq(proj.active_count(), 0, "10,000 px/s projectile hit within the tick that crossed the hull")
	t.approx(float(ship.hp[uid]), hp0 - 30.0, 0.01, "thin hull took the fast hit")
	# Second: from 250 px below, check that it does not miss on the way.
	var hp1: float = ship.hp.get(uid, 0.0)
	if hp1 <= 0.0:
		t.ok(false, "test setup: target part should survive")
	else:
		proj.fire(_spec(5.0, 10000.0, 1.0), wp + Vector2(0, 250), Vector2.UP, null, C.TEAM_PLAYER)
		await _step_until_empty(t, proj, 10)
		t.approx(float(ship.hp[uid]), hp1 - 5.0, 0.01, "fast projectile from afar still hits the thin hull")
	await _free_world(t, w)

func _test_ignore_shooter_and_friendlies(t: TestCtx) -> void:
	var w := _world(t)
	var cm := CombatManager.new()
	w.add_child(cm)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	var shooter := _spawn(w, _block_design(), Vector2(0, 0), C.TEAM_PLAYER)
	var friendly := _spawn(w, _block_design(), Vector2(300, 0), C.TEAM_PLAYER)
	var ally := _spawn(w, _block_design(), Vector2(600, 0), C.TEAM_MERIDIAN)
	var enemy := _spawn(w, _block_design(), Vector2(900, 0), C.TEAM_PIRATE)
	# Fired from inside the shooter's own hull (hostile team on purpose): never hits the shooter.
	var own_uid: int = shooter.design.part_at(Vector2i(2, 1))
	var own_hp: float = shooter.hp[own_uid]
	var id_a: int = proj.fire(_spec(50.0, 900.0, 3.0), shooter.part_world_pos(own_uid), Vector2.UP, shooter, C.TEAM_PIRATE)
	await t.step(30)
	t.approx(float(shooter.hp[own_uid]), own_hp, 0.001, "a projectile never hits its shooter's vessel")
	t.ok(proj.is_alive(id_a), "projectile passed through its shooter's hull")
	proj.clear()
	# Same-team and allied ships are transparent to the player's fire; the pirate is hit.
	var enemy_uid: int = enemy.design.part_at(Vector2i(0, 1))
	var enemy_hp: float = enemy.hp[enemy_uid]
	proj.fire(_spec(50.0, 900.0, 3.0), Vector2(0, 0), Vector2.RIGHT, shooter, C.TEAM_PLAYER)
	await _step_until_empty(t, proj, 240)
	t.approx(float(friendly.hp[friendly.design.part_at(Vector2i(0, 1))]), 60.0, 0.001, "same-team vessel ignored")
	t.approx(float(ally.hp[ally.design.part_at(Vector2i(0, 1))]), 60.0, 0.001, "non-hostile ally ignored")
	t.lt(float(enemy.hp.get(enemy_uid, 0.0)), enemy_hp, "hostile vessel was hit")
	await _free_world(t, w)

func _test_life_expiry(t: TestCtx) -> void:
	var w := _world(t)
	var cm := CombatManager.new()
	w.add_child(cm)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	# Target sits 2 px below the flight path so the shot expires next to its top row.
	var target := _spawn(w, _block_design(), Vector2(780, 50), C.TEAM_PIRATE)
	var uid: int = target.design.part_at(Vector2i(2, 0))
	var hp0: float = target.hp[uid]
	# Explosive projectile expiring short of the target still detonates via on_end.
	var expl: ProjEffect = ProjEffect.create("explosive", 1)
	var fx_log: Array = []
	var fx_cb := func(d: Dictionary) -> void: fx_log.append(d)
	Ev.on("fx_explosion", fx_cb)
	proj.fire(_spec(40.0, 600.0, 0.1, [expl]), Vector2(740, 0), Vector2.RIGHT, null, C.TEAM_PLAYER)
	var ticks := 0
	while proj.active_count() > 0 and ticks < 120:
		await t.step(1)
		ticks += 1
	Ev.off("fx_explosion", fx_cb)
	t.eq(proj.active_count(), 0, "short-lived projectile expired")
	t.ok(ticks <= 10, "expired after about life seconds (ticks=%d)" % ticks)
	t.lt(float(target.hp.get(uid, 0.0)), hp0, "on_end explosion damaged the target in range")
	t.ok(fx_log.size() >= 1, "expiry explosion emitted fx_explosion")
	# A plain shot just disappears.
	proj.fire(_spec(10.0, 300.0, 0.05), Vector2(0, 500), Vector2.RIGHT, null, C.TEAM_PLAYER)
	await _step_until_empty(t, proj, 30)
	t.eq(proj.active_count(), 0, "plain shot expired")
	await _free_world(t, w)

func _test_cap_recycles(t: TestCtx) -> void:
	var w := _world(t)
	var cm := CombatManager.new()
	w.add_child(cm)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	proj.clear()
	var first: int = proj.fire(_spec(111.0, 0.0, 100.0), Vector2.ZERO, Vector2.RIGHT, null, C.TEAM_PLAYER)
	await t.step(1)
	var age_first: float = float(proj.projectile_info(first).get("age", 0.0))
	t.gt(age_first, 0.0, "first projectile aged one tick")
	for i in range(Projectiles.CAPACITY - 1):
		proj.fire(_spec(1.0, 0.0, 100.0), Vector2.ZERO, Vector2.RIGHT, null, C.TEAM_PLAYER)
	t.eq(proj.active_count(), Projectiles.CAPACITY, "pool filled to capacity")
	t.ok(proj.is_alive(first), "oldest still alive at capacity")
	# One more: pool is full, the oldest active slot is recycled.
	var extra: int = proj.fire(_spec(222.0, 0.0, 100.0), Vector2.ZERO, Vector2.RIGHT, null, C.TEAM_PLAYER)
	t.eq(proj.active_count(), Projectiles.CAPACITY, "count never exceeds capacity")
	t.eq(extra, first, "recycled slot id reused")
	var info: Dictionary = proj.projectile_info(first)
	t.approx(float(info.get("age", -1.0)), 0.0, 0.0001, "recycled slot restarted at age 0")
	t.approx(float(info.get("dmg", 0.0)), 222.0, 0.001, "oldest projectile's slot now holds the new projectile")
	t.ok(proj.is_alive(extra), "new projectile lives in the recycled slot")
	proj.clear()
	t.eq(proj.active_count(), 0, "clear empties the pool")
	await _free_world(t, w)

func _test_slot_reuse_and_clear(t: TestCtx) -> void:
	var w := _world(t)
	var cm := CombatManager.new()
	w.add_child(cm)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	proj.clear()
	var a: int = proj.fire(_spec(5.0, 600.0, 0.05), Vector2.ZERO, Vector2.RIGHT, null, C.TEAM_PLAYER)
	await _step_until_empty(t, proj, 30)
	t.eq(proj.active_count(), 0, "short shot ended")
	var b: int = proj.fire(_spec(5.0, 600.0, 1.0), Vector2.ZERO, Vector2.RIGHT, null, C.TEAM_PLAYER)
	t.eq(b, a, "freed slot id is reused")
	proj.fire(_spec(5.0, 600.0, 1.0), Vector2.ZERO, Vector2.RIGHT, null, C.TEAM_PLAYER)
	t.eq(proj.active_count(), 2, "two live projectiles")
	proj.clear()
	t.eq(proj.active_count(), 0, "clear removes all")
	await t.step(3)
	t.eq(proj.wells().size(), 0, "no wells left")
	await _free_world(t, w)

func _test_wells_projectiles(t: TestCtx) -> void:
	var w := _world(t)
	var cm := CombatManager.new()
	w.add_child(cm)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	proj.clear()
	proj.add_well(Vector2.ZERO, 300.0, 0.5, 900.0, -1)
	t.eq(proj.wells().size(), 1, "well registered")
	var id: int = proj.fire(_spec(5.0, 300.0, 5.0), Vector2(200, 0), Vector2.UP, null, C.TEAM_PLAYER)
	await t.step(10)
	var vel: Vector2 = proj.projectile_vel(id)
	t.lt(vel.x, -5.0, "projectile inside the well is accelerated toward its centre")
	t.gt(vel.y, -300.0, "upward speed is bent by the pull")
	# Well expires.
	await t.step(25)
	t.eq(proj.wells().size(), 0, "well expired after its duration")
	var vel2: Vector2 = proj.projectile_vel(id)
	await t.step(5)
	t.approx(proj.projectile_vel(id).x, vel2.x, 0.001, "no more pull after the well expired")
	proj.clear()
	await _free_world(t, w)

func _test_wells_vessels(t: TestCtx) -> void:
	var w := _world(t)
	var cm := CombatManager.new()
	w.add_child(cm)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	# A light drone and a heavy mothership on opposite sides of a well at the origin.
	var drone := _spawn(w, ExampleDesigns.starter_drone(), Vector2(140, 0), C.TEAM_NEUTRAL, false)
	var heavy := _spawn(w, ExampleDesigns.mothership(), Vector2(-350, 0), C.TEAM_NEUTRAL, false)
	await t.step(2)
	var drone_x0: float = drone.global_position.x
	var heavy_x0: float = heavy.global_position.x
	var drone_mass: float = drone.mass
	var heavy_mass: float = heavy.mass
	t.gt(heavy_mass, drone_mass * 4.0, "mothership is much heavier than the drone")
	proj.add_well(Vector2.ZERO, 400.0, 1.0, 4000.0, -1)
	await t.step(40)
	var drone_dx: float = drone_x0 - drone.global_position.x
	var heavy_dx: float = heavy.global_position.x - heavy_x0
	t.gt(drone_dx, 1.0, "well yanks the light drone toward its centre")
	t.gt(heavy_dx, 0.0, "well also pulls the heavy ship slightly")
	t.lt(heavy_dx, drone_dx * 0.35, "heavy ship barely feels the well compared with the drone")
	proj.clear()
	await _free_world(t, w)

func _test_interpolation_data(t: TestCtx) -> void:
	var w := _world(t)
	var cm := CombatManager.new()
	w.add_child(cm)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	proj.clear()
	var start := Vector2(10, 20)
	var id: int = proj.fire(_spec(5.0, 600.0, 2.0), start, Vector2.RIGHT, null, C.TEAM_PLAYER)
	var info0: Dictionary = proj.projectile_info(id)
	t.ok(info0.has("pos") and info0.has("prev"), "projectile info exposes pos and prev")
	var pos0: Vector2 = info0["pos"]
	var prev0: Vector2 = info0["prev"]
	t.approx(pos0.distance_to(start), 0.0, 0.0001, "starts at the muzzle")
	t.approx(prev0.distance_to(start), 0.0, 0.0001, "prev starts at the muzzle")
	await t.step(1)
	var info1: Dictionary = proj.projectile_info(id)
	var pos1: Vector2 = info1["pos"]
	var prev1: Vector2 = info1["prev"]
	t.approx(pos1.distance_to(start + Vector2(10, 0)), 0.0, 0.05, "moved 600 px/s * 1/60 s")
	t.approx(prev1.distance_to(pos0), 0.0, 0.0001, "prev is the position at the previous physics tick")
	t.eq(proj.projectile_prev(id), prev1, "projectile_prev matches")
	t.gt(pos1.distance_to(prev1), 5.0, "prev differs from current position for interpolation")
	# Physics interpolation fraction is a valid 0..1 value.
	var frac: float = Engine.get_physics_interpolation_fraction()
	t.ok(frac >= 0.0 and frac <= 1.0, "physics interpolation fraction available")
	proj.clear()
	await _free_world(t, w)

func _test_terrain_and_bounce(t: TestCtx) -> void:
	var w := _world(t)
	Game.world = null
	var terrain := FakeTerrain.new()
	terrain.wall_x = 100.0
	w.add_child(terrain)
	Game.world = terrain
	var cm := CombatManager.new()
	w.add_child(cm)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	proj.clear()
	# Plain shot stops at the wall.
	var id: int = proj.fire(_spec(5.0, 1200.0, 2.0), Vector2(0, 0), Vector2.RIGHT, null, C.TEAM_PLAYER)
	await t.step(12)
	t.eq(proj.active_count(), 0, "plain projectile stopped by terrain")
	t.gt(float(terrain.rays), 0.0, "world.terrain_ray was queried")
	t.gt(float(terrain.hits), 0.0, "terrain returned a hit")
	# Bouncing shot reflects off the wall and flies back.
	var bounce: ProjEffect = ProjEffect.create("bounce", 1)
	var hits: Array = []
	var fx_cb := func(d: Dictionary) -> void: hits.append(d)
	Ev.on("fx_hit", fx_cb)
	var bid: int = proj.fire(_spec(5.0, 1200.0, 2.0, [bounce]), Vector2(40, 0), Vector2.RIGHT, null, C.TEAM_PLAYER)
	var saw_left := false
	for i in 30:
		await t.step(1)
		if proj.is_alive(bid):
			var v: Vector2 = proj.projectile_vel(bid)
			if v.x < -100.0:
				saw_left = true
				break
	t.ok(saw_left, "bounce reflected the projectile off terrain")
	var tile_hits: int = 0
	for h: Variant in hits:
		if h is Dictionary and str((h as Dictionary).get("kind", "")) == "tile":
			tile_hits += 1
	if tile_hits == 0:
		# fx_hit does not carry kind, so check that at least one hit was emitted at the wall x.
		for h: Variant in hits:
			if h is Dictionary:
				var hp: Vector2 = (h as Dictionary).get("pos", Vector2.ZERO)
				if absf(hp.x - 100.0) < 1.5:
					tile_hits += 1
	t.gt(float(tile_hits), 0.0, "terrain hit emitted fx_hit")
	Ev.off("fx_hit", fx_cb)
	proj.clear()
	await _free_world(t, w)

func _provider_char(pos: Vector2, radius: float, team: int) -> Array:
	var out: Array = []
	for c_v: Variant in _chars:
		if not (c_v is DummyChar):
			continue
		var c: DummyChar = c_v
		if not is_instance_valid(c):
			continue
		if str(c.get_meta("kind", "")) == "ally":
			continue
		if C.hostile(team, c.team) and c.global_position.distance_to(pos) <= radius + 12.0:
			out.append({"kind": "character", "node": c, "pos": c.global_position})
	return out

func _test_character_provider(t: TestCtx) -> void:
	var w := _world(t)
	var cm := CombatManager.new()
	w.add_child(cm)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	proj.clear()
	_chars.clear()
	var ch := DummyChar.new()
	ch.team = C.TEAM_PIRATE
	ch.position = Vector2(300, 0)
	w.add_child(ch)
	_chars.append(ch)
	var friend := DummyChar.new()
	friend.team = C.TEAM_PLAYER
	friend.position = Vector2(300, 0)
	friend.set_meta("kind", "ally")
	w.add_child(friend)
	_chars.append(friend)
	var cb := Callable(self, "_provider_char")
	proj.register_hit_provider(cb)
	proj.fire(_spec(25.0, 900.0, 2.0), Vector2(0, 0), Vector2.RIGHT, null, C.TEAM_PLAYER)
	var ticks := 0
	while proj.active_count() > 0 and ticks < 60:
		await t.step(1)
		ticks += 1
	t.eq(ch.hits, 1, "registered character was hit once")
	t.approx(ch.hp, 75.0, 0.01, "character took the projectile damage")
	t.ok(ch.last_ctx is ProjEffect.Ctx, "character take_damage received the effect context")
	t.eq(friend.hits, 0, "non-hostile character ignored")
	t.eq(proj.active_count(), 0, "projectile ended on the character")
	proj.unregister_hit_provider(cb)
	_chars.clear()
	ch.queue_free()
	friend.queue_free()
	await _free_world(t, w)
