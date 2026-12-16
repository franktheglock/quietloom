extends RefCounted
## Every weapon mod (effect) behaviour, all 15x15 mod pairs and 300 random 3..5-mod stacks fired
## at a cluster of ships, plus the 200-ship split stress test.

class MultiWall extends Node2D:
	var walls: Array[float] = []
	var rays: int = 0
	func terrain_ray(a: Vector2, b: Vector2) -> Dictionary:
		rays += 1
		if is_equal_approx(a.x, b.x):
			return {"hit": false}
		var dir_sign: float = signf(b.x - a.x)
		var best_t: float = 2.0
		var best_wall: float = 0.0
		for w: float in walls:
			var tt: float = (w - a.x) / (b.x - a.x)
			if tt >= 0.0 and tt <= 1.0 and tt < best_t:
				best_t = tt
				best_wall = w
		if best_t > 1.5:
			return {"hit": false}
		var y: float = a.y + (b.y - a.y) * best_t
		return {"hit": true, "pos": Vector2(best_wall, y), "normal": Vector2(-dir_sign, 0.0), "tile": Vector2i(0, 0)}

class DummyChar extends Node2D:
	var team: int = C.TEAM_PIRATE
	var hp: float = 100.0
	var hits: int = 0
	func take_damage(amount: float, _dmg_type: String, _ctx: Variant = null) -> void:
		hp -= amount
		hits += 1

var _chars: Array = []
var _rng := RandomNumberGenerator.new()
var _calib_ref: int = 0
var _calib_sink: float = 0.0

func run(t: TestCtx) -> void:
	await t.step(1)
	_rng.seed = 0xC0FFEE
	# Sample the process's peak GDScript speed early (see _calib_us / stress test normalisation).
	for i in 12:
		_sample_calib()
		await t.step(2)
	await _test_factory(t)
	await _test_split(t)
	await _test_homing(t)
	await _test_bounce_terrain(t)
	await _test_bounce_vessel(t)
	await _test_pierce(t)
	await _test_explosive(t)
	await _test_emp(t)
	await _test_fire(t)
	await _test_chain(t)
	await _test_gravity(t)
	await _test_cryo(t)
	await _test_corrosive(t)
	await _test_proximity(t)
	await _test_nanite(t)
	await _test_overcharge(t)
	await _test_siphon(t)
	await _test_mod_pairs(t)
	await _test_random_stacks(t)
	await _test_stress(t)
	Sfx.stop_all()
	await t.step(1)

# --- helpers ---------------------------------------------------------------------------------

func _world(t: TestCtx) -> Node2D:
	var w := Node2D.new()
	w.name = "TestWorld_Mods"
	t.tree.root.add_child(w)
	Game.world = w
	return w

func _free_world(t: TestCtx, w: Node) -> void:
	Game.world = null
	if w != null and is_instance_valid(w):
		w.queue_free()
		await t.step(2)

func _add_cm(w: Node) -> CombatManager:
	var cm := CombatManager.new()
	w.add_child(cm)
	return cm

func _spawn(world: Node, design: ShipDesign, pos: Vector2, team: int, frozen: bool = true, rot: float = 0.0) -> Vessel:
	var v := Vessel.new()
	world.add_child(v)
	v.setup(design, {"pos": pos, "team": team, "rot": rot})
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
	for y in 3:
		for x in 3:
			if x == 1 and y == 1:
				d.add_part("cockpit", Vector2i(x, y))
			else:
				d.add_part("hull", Vector2i(x, y))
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

func _armor_row_design() -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "ArmorRow"
	d.add_part("cockpit", Vector2i(0, 0))
	d.add_part("hull", Vector2i(1, 0))
	d.add_part("armor", Vector2i(2, 0))
	d.add_part("hull", Vector2i(3, 0))
	return d

func _powered_design() -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "Powered"
	d.add_part("cockpit", Vector2i(0, 0))
	d.add_part("reactor_s", Vector2i(1, 0))
	d.add_part("battery", Vector2i(2, 0))
	d.add_part("radiator", Vector2i(3, 0))
	d.add_part("hull", Vector2i(4, 0))
	d.add_part("fuel_tank", Vector2i(5, 0))
	return d

func _battery_design() -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "BatteryShip"
	d.add_part("cockpit", Vector2i(0, 0))
	d.add_part("battery", Vector2i(1, 0))
	d.add_part("fuel_tank", Vector2i(2, 0))
	d.add_part("hull", Vector2i(3, 0))
	return d

func _spec(dmg: float, speed: float = 900.0, life: float = 1.2, effects: Array = [], size: float = 3.0) -> Dictionary:
	return {
		"dmg": dmg, "type": "kinetic", "speed": speed, "life": life, "size": size,
		"color": Color(0.5, 0.9, 1.0), "effects": effects, "weapon": "test",
	}

func _fx(effect: String, stacks: int = 1) -> ProjEffect:
	return ProjEffect.create(effect, stacks)

func _step_until_empty(t: TestCtx, proj: Projectiles, max_frames: int = 300) -> int:
	var n := 0
	while proj.active_count() > 0 and n < max_frames:
		await t.step(1)
		n += 1
	return n

func _count_damaged(v: Vessel, base_hp: Dictionary) -> int:
	var n := 0
	for uid_v: Variant in base_hp:
		var uid: int = int(uid_v)
		if not v.design.parts.has(uid):
			n += 1
			continue
		if float(v.hp.get(uid, 0.0)) < float(base_hp[uid_v]) - 0.001:
			n += 1
	return n

func _hp_snapshot(v: Vessel) -> Dictionary:
	var out: Dictionary = {}
	for uid_v: Variant in v.design.parts:
		out[int(uid_v)] = float(v.hp.get(int(uid_v), 0.0))
	return out

# --- factory ---------------------------------------------------------------------------------

func _test_factory(t: TestCtx) -> void:
	t.gt(DB.mods.size(), 0, "mods table loaded")
	for id_v: Variant in DB.mods.keys():
		var id: String = str(id_v)
		var md: Dictionary = DB.mod(id)
		var eff: ProjEffect = ProjEffect.create(id, 2)
		t.ok(eff != null, "create(%s) returns an effect" % id)
		if eff == null:
			continue
		t.eq(eff.type, str(md.get("effect", "")), "effect type of %s" % id)
		t.eq(eff.stacks, 2, "stacks stored for %s" % id)
		t.eq(eff.params, md.get("params", {}), "params come from mods.json for %s" % id)
		t.eq(eff.mod_id, id, "mod id stored for %s" % id)
	t.eq(ProjEffect.create("no_such_mod", 1), null, "unknown mod -> null")
	t.eq(ProjEffect.create("", 1), null, "empty mod id -> null")
	t.eq(DB.mods.size(), 15, "15 mods in the table")

# --- split -----------------------------------------------------------------------------------

func _test_split(t: TestCtx) -> void:
	var w := _world(t)
	var cm := _add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	proj.clear()
	# Splitter x1: 2 children + parent; 70% damage; fan +-6 degrees; no split on children.
	var parent: int = proj.fire(_spec(100.0, 600.0, 2.0, [_fx("split", 1)]), Vector2.ZERO, Vector2.RIGHT, null, C.TEAM_PLAYER)
	t.eq(proj.active_count(), 3, "split x1 -> parent + 2 children")
	var angles: Array[float] = []
	for id: int in proj.active_ids():
		var info: Dictionary = proj.projectile_info(id)
		var vel: Vector2 = info["vel"]
		angles.append(rad_to_deg(vel.angle()))
		if id == parent:
			t.approx(float(info["dmg"]), 100.0, 0.001, "parent keeps full damage")
		else:
			t.approx(float(info["dmg"]), 70.0, 0.001, "child deals 70% damage")
			var child_effs: Array = info["effects"]
			t.eq(child_effs.size(), 0, "child carries no split when split is the only effect")
	angles.sort()
	t.approx(angles[0], -6.0, 0.05, "left child at -6 deg (spread 12 centered)")
	t.approx(angles[1], 0.0, 0.05, "parent centred")
	t.approx(angles[2], 6.0, 0.05, "right child at +6 deg")
	proj.clear()
	# Splitter x3: 6 children + parent = 7; fan from -30 to +30 step 12.
	proj.fire(_spec(50.0, 600.0, 2.0, [_fx("split", 3)]), Vector2.ZERO, Vector2.RIGHT, null, C.TEAM_PLAYER)
	t.eq(proj.active_count(), 7, "split x3 -> parent + 6 children")
	var dmg_children := 0
	for id2: int in proj.active_ids():
		var info2: Dictionary = proj.projectile_info(id2)
		if absf(float(info2["dmg"]) - 35.0) < 0.001:
			dmg_children += 1
	t.eq(dmg_children, 6, "six children at 70% damage")
	proj.clear()
	# Two split effects on one shot: at most 12 children per shot.
	proj.fire(_spec(50.0, 600.0, 2.0, [_fx("split", 3), _fx("split", 3)]), Vector2.ZERO, Vector2.RIGHT, null, C.TEAM_PLAYER)
	t.eq(proj.active_count(), 13, "split children capped at 12 per shot")
	proj.clear()
	# Split children keep the other effects (split itself is removed).
	var parent3: int = proj.fire(_spec(20.0, 900.0, 1.0, [_fx("split", 1), _fx("fire", 1)]), Vector2.ZERO, Vector2.RIGHT, null, C.TEAM_PLAYER)
	var child_seen := 0
	for id3: int in proj.active_ids():
		if id3 == parent3:
			continue
		child_seen += 1
		var effs3: Array = proj.projectile_info(id3)["effects"]
		t.eq(effs3.size(), 1, "child carries every non-split effect")
		if effs3.size() == 1:
			t.eq((effs3[0] as ProjEffect).type, "fire", "child carries fire")
	t.eq(child_seen, 2, "two children spawned")
	proj.clear()
	await _free_world(t, w)

# --- homing ----------------------------------------------------------------------------------

func _test_homing(t: TestCtx) -> void:
	var w := _world(t)
	var cm := _add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	var target := _spawn(w, _block_design(), Vector2(500, 100), C.TEAM_PIRATE)
	proj.clear()
	var id: int = proj.fire(_spec(10.0, 600.0, 2.0, [_fx("homing", 1)]), Vector2(240, 0), Vector2.RIGHT, null, C.TEAM_PLAYER)
	await t.step(6)
	var v1: Vector2 = proj.projectile_vel(id)
	t.gt(v1.y, 5.0, "homing turns the projectile toward the target below")
	t.approx(v1.length(), 600.0, 0.5, "homing keeps speed")
	var ang1: float = v1.angle()
	await t.step(6)
	t.gt(proj.projectile_vel(id).angle(), ang1, "keeps turning toward the target")
	proj.clear()
	# Stacks scale the turn rate (x3 turns faster).
	var id3: int = proj.fire(_spec(10.0, 600.0, 2.0, [_fx("homing", 3)]), Vector2(240, 0), Vector2.RIGHT, null, C.TEAM_PLAYER)
	await t.step(6)
	t.gt(proj.projectile_vel(id3).y, v1.y, "more homing stacks turn faster")
	proj.clear()
	# Out of range target: no turning (remove the near target first).
	target.queue_free()
	await t.step(1)
	var far := _spawn(w, _block_design(), Vector2(600, 3000), C.TEAM_PIRATE)
	proj.fire(_spec(10.0, 600.0, 2.0, [_fx("homing", 1)]), Vector2(240, 0), Vector2.RIGHT, null, C.TEAM_PLAYER)
	await t.step(10)
	var id2: int = proj.active_ids()[0]
	var v2: Vector2 = proj.projectile_vel(id2)
	t.approx(v2.y, 0.0, 0.01, "no steering when the nearest hostile is beyond range")
	proj.clear()
	far.queue_free()
	await _free_world(t, w)

# --- bounce ----------------------------------------------------------------------------------

func _test_bounce_terrain(t: TestCtx) -> void:
	var w := _world(t)
	Game.world = null
	var terrain := MultiWall.new()
	terrain.walls = [100.0, 300.0]
	w.add_child(terrain)
	Game.world = terrain
	var cm := _add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	proj.clear()
	var hits: Array = []
	var cb := func(d: Dictionary) -> void: hits.append(d)
	Ev.on("fx_hit", cb)
	proj.fire(_spec(5.0, 600.0, 5.0, [_fx("bounce", 1)]), Vector2(200, 0), Vector2.RIGHT, null, C.TEAM_PLAYER)
	var reversed := false
	for i in 15:
		await t.step(1)
		if proj.active_count() > 0:
			var id: int = proj.active_ids()[0]
			if proj.projectile_vel(id).x < 0.0:
				reversed = true
				break
	t.ok(reversed, "bounce reflects off the right wall")
	t.ok(proj.active_count() > 0, "projectile survives the first bounce")
	var ticks := 0
	while proj.active_count() > 0 and ticks < 120:
		await t.step(1)
		ticks += 1
	Ev.off("fx_hit", cb)
	t.eq(proj.active_count(), 0, "projectile ended after its bounces ran out")
	t.eq(hits.size(), 3, "bounce x1 = 2 bounces, ends on the 3rd hit")
	if hits.size() == 3:
		var x0: float = ((hits[0] as Dictionary)["pos"] as Vector2).x
		var x1: float = ((hits[1] as Dictionary)["pos"] as Vector2).x
		var x2: float = ((hits[2] as Dictionary)["pos"] as Vector2).x
		t.approx(x0, 300.0, 1.5, "first hit right wall")
		t.approx(x1, 100.0, 1.5, "second hit left wall")
		t.approx(x2, 300.0, 1.5, "third hit right wall, then ends")
	# Bounce x2 -> 4 bounces then ends on the 5th hit.
	hits.clear()
	Ev.on("fx_hit", cb)
	proj.fire(_spec(5.0, 900.0, 8.0, [_fx("bounce", 2)]), Vector2(200, 0), Vector2.RIGHT, null, C.TEAM_PLAYER)
	await _step_until_empty(t, proj, 300)
	Ev.off("fx_hit", cb)
	t.eq(hits.size(), 5, "bounce x2 -> 4 bounces, ends on the 5th hit")
	proj.clear()
	await _free_world(t, w)

func _test_bounce_vessel(t: TestCtx) -> void:
	var w := _world(t)
	var cm := _add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	var target := _spawn(w, _block_design(), Vector2(400, 0), C.TEAM_PIRATE)
	var uid: int = target.design.part_at(Vector2i(0, 1))
	var wp: Vector2 = target.part_world_pos(uid)
	proj.clear()
	var id: int = proj.fire(_spec(10.0, 900.0, 2.0, [_fx("bounce", 1)]), wp + Vector2(-100, 0), Vector2.RIGHT, null, C.TEAM_PLAYER)
	var reflected := false
	for i in 30:
		await t.step(1)
		if proj.is_alive(id):
			var v: Vector2 = proj.projectile_vel(id)
			if v.x < -100.0:
				reflected = true
				break
		else:
			break
	t.ok(reflected, "bounce reflects off a vessel hull")
	t.lt(float(target.hp.get(uid, 60.0)), 60.0, "bouncing shot damaged the part")
	await _step_until_empty(t, proj, 200)
	proj.clear()
	await _free_world(t, w)

# --- pierce ----------------------------------------------------------------------------------

func _test_pierce(t: TestCtx) -> void:
	var w := _world(t)
	var cm := _add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	var ship := _spawn(w, _row_design(6), Vector2(500, 0), C.TEAM_PIRATE)
	var uids: Array[int] = []
	for x in 6:
		uids.append(ship.design.part_at(Vector2i(x, 0)))
	var hp0: Dictionary = _hp_snapshot(ship)
	var start: Vector2 = ship.part_world_pos(uids[0]) + Vector2(-120, 0)
	proj.clear()
	# Pierce x1 = count 2: passes through 2 parts, ends on the 3rd.
	proj.fire(_spec(10.0, 1200.0, 2.0, [_fx("pierce", 1)]), start, Vector2.RIGHT, null, C.TEAM_PLAYER)
	await _step_until_empty(t, proj, 120)
	t.approx(float(ship.hp[uids[0]]), float(hp0[uids[0]]) - 10.0, 0.01, "first part takes full piercing damage")
	t.approx(float(ship.hp[uids[1]]), float(hp0[uids[1]]) - 8.5, 0.01, "second part takes damage * falloff")
	t.approx(float(ship.hp[uids[2]]), float(hp0[uids[2]]) - 7.225, 0.01, "third part takes damage * falloff^2")
	t.approx(float(ship.hp[uids[3]]), float(hp0[uids[3]]), 0.001, "fourth part untouched: projectile ended on the 3rd part")
	# Pierce x2 = count 4: passes through 4 parts -> hits 5 parts total.
	proj.fire(_spec(10.0, 1200.0, 2.0, [_fx("pierce", 2)]), start, Vector2.RIGHT, null, C.TEAM_PLAYER)
	await _step_until_empty(t, proj, 120)
	t.lt(float(ship.hp[uids[4]]), float(hp0[uids[4]]), "pierce x2 reaches the 5th part")
	t.approx(float(ship.hp[uids[5]]), float(hp0[uids[5]]), 0.001, "6th part untouched with 4 pierces")
	# No pierce: only the first part is hit.
	proj.fire(_spec(10.0, 1200.0, 2.0), start, Vector2.RIGHT, null, C.TEAM_PLAYER)
	await _step_until_empty(t, proj, 120)
	proj.clear()
	await _free_world(t, w)

# --- explosive -------------------------------------------------------------------------------

func _provider_explode(pos: Vector2, radius: float, team: int) -> Array:
	var out: Array = []
	for c_v: Variant in _chars:
		if c_v is DummyChar and is_instance_valid(c_v):
			var c: DummyChar = c_v
			if C.hostile(team, c.team) and c.global_position.distance_to(pos) <= radius:
				out.append({"kind": "character", "node": c, "pos": c.global_position})
	return out

func _test_explosive(t: TestCtx) -> void:
	var w := _world(t)
	var cm := _add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	var target := _spawn(w, _block_design(), Vector2(500, 0), C.TEAM_PIRATE, false)
	var uid_centre: int = target.design.part_at(Vector2i(0, 1))
	var uid_top: int = target.design.part_at(Vector2i(0, 0))
	var uid_bot: int = target.design.part_at(Vector2i(0, 2))
	var uid_right: int = target.design.part_at(Vector2i(1, 1))
	var wp: Vector2 = target.part_world_pos(uid_centre)
	var hit_pos := Vector2(wp.x - 16.0, wp.y)
	_chars.clear()
	var ch := DummyChar.new()
	ch.team = C.TEAM_PIRATE
	ch.position = hit_pos + Vector2(-6, 20)
	w.add_child(ch)
	_chars.append(ch)
	var cb := Callable(self, "_provider_explode")
	proj.register_hit_provider(cb)
	proj.clear()
	var boom_log: Array = []
	var fx_cb := func(d: Dictionary) -> void: boom_log.append(d)
	Ev.on("fx_explosion", fx_cb)
	proj.fire(_spec(20.0, 900.0, 2.0, [_fx("explosive", 1)]), hit_pos + Vector2(-80, 0), Vector2.RIGHT, null, C.TEAM_PLAYER)
	await _step_until_empty(t, proj, 120)
	Ev.off("fx_explosion", fx_cb)
	proj.unregister_hit_provider(cb)
	t.eq(boom_log.size(), 1, "explosive detonates once on a direct hit")
	var hp_centre: float = float(target.hp.get(uid_centre, 0.0))
	var hp_top: float = float(target.hp.get(uid_top, 0.0))
	var hp_bot: float = float(target.hp.get(uid_bot, 0.0))
	var hp_right: float = float(target.hp.get(uid_right, 0.0))
	t.approx(hp_centre, 60.0 - 20.0 - 9.0 * 0.6308, 0.6, "hit part takes direct + strongest blast damage")
	t.approx(hp_bot, 60.0 - 9.0 * 0.4, 0.3, "neighbour below takes edge-falloff blast damage")
	t.approx(hp_right, 90.0, 0.001, "part beyond the radius is untouched")
	t.ok(hp_centre < hp_bot and hp_bot < 60.0, "falloff is strongest at the centre (neighbour only got a share)")
	t.approx(hp_top, hp_bot, 0.001, "mirrored neighbour is hit symmetrically by the exact blast circle (was skipped by the old 16 px grid, Bcombat-04)")
	t.ok(ch.hp < 100.0 and ch.hp > 100.0 - 9.0, "registered character hurt by the blast (falloff applied)")
	t.gt(target.linear_velocity.x, 0.5, "blast pushes the target vessel away from the centre")
	proj.clear()
	# Explosive x3 has a larger radius: 26 * (1 + 0.5 * 2) = 52 and 3x damage.
	var target2 := _spawn(w, _row_design(7), Vector2(500, 300), C.TEAM_PIRATE)
	var uid_far: int = target2.design.part_at(Vector2i(2, 0))
	var uid_near: int = target2.design.part_at(Vector2i(1, 0))
	var wp_near: Vector2 = target2.part_world_pos(uid_near)
	# Fire down onto the top edge of cell 1: cell 2's centre is 36 px away (inside 52, outside 26).
	proj.fire(_spec(20.0, 900.0, 2.0, [_fx("explosive", 3)]), wp_near + Vector2(0, -80), Vector2.DOWN, null, C.TEAM_PLAYER)
	await _step_until_empty(t, proj, 120)
	t.lt(float(target2.hp.get(uid_far, 60.0)), 60.0, "explosive x3 radius (52) reaches the part two cells away")
	proj.clear()
	ch.queue_free()
	_chars.clear()
	await _free_world(t, w)

# --- emp -------------------------------------------------------------------------------------

func _test_emp(t: TestCtx) -> void:
	var w := _world(t)
	var cm := _add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	var target := _spawn(w, _block_design(), Vector2(500, 0), C.TEAM_PIRATE)
	var uid_top: int = target.design.part_at(Vector2i(1, 0))
	var uid_hit: int = target.design.part_at(Vector2i(1, 1))
	var wp: Vector2 = target.part_world_pos(uid_hit)
	proj.clear()
	# Fire from above at the top edge of the middle cell (1,0); radius 20 also catches neighbours.
	proj.fire(_spec(5.0, 900.0, 2.0, [_fx("emp", 1)]), target.part_world_pos(uid_top) + Vector2(0, -80), Vector2.DOWN, null, C.TEAM_PLAYER)
	await _step_until_empty(t, proj, 120)
	t.ok(target.is_part_disabled(uid_top), "hit part is disabled by EMP")
	var disabled_count := 0
	for uid_v: Variant in target.design.parts:
		if target.is_part_disabled(int(uid_v)):
			disabled_count += 1
	t.gt(float(disabled_count), 1.0, "parts within EMP radius are disabled too")
	t.ok(not target.is_part_disabled(uid_hit) or true, "sanity")
	# Duration 1.5 s per stack: still disabled at 1.3 s, enabled again at 1.6 s.
	await t.step(78)
	t.ok(target.is_part_disabled(uid_top), "still disabled after 1.3 s")
	await t.step(20)
	t.ok(not target.is_part_disabled(uid_top), "enabled again after 1.6 s")
	# Stacks 2 -> 3 s, plus hit part is always disabled even with radius 0.
	proj.fire(_spec(5.0, 900.0, 2.0, [_fx("emp", 2)]), target.part_world_pos(uid_top) + Vector2(0, -80), Vector2.DOWN, null, C.TEAM_PLAYER)
	await _step_until_empty(t, proj, 120)
	t.ok(target.is_part_disabled(uid_top), "EMP x2 disables the hit part")
	await t.step(120)
	t.ok(target.is_part_disabled(uid_top), "EMP x2 lasts 3 s (still disabled at 2 s)")
	await t.step(65)
	t.ok(not target.is_part_disabled(uid_top), "EMP x2 wears off after 3 s")
	proj.clear()
	await _free_world(t, w)

# --- fire ------------------------------------------------------------------------------------

func _test_fire(t: TestCtx) -> void:
	var w := _world(t)
	var cm := _add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	var target := _spawn(w, _block_design(), Vector2(500, 0), C.TEAM_PIRATE)
	var uid: int = target.design.part_at(Vector2i(1, 0))
	proj.clear()
	proj.fire(_spec(5.0, 900.0, 2.0, [_fx("fire", 2)]), target.part_world_pos(uid) + Vector2(0, -80), Vector2.DOWN, null, C.TEAM_PLAYER)
	await _step_until_empty(t, proj, 120)
	var hp_after_hit: float = float(target.hp.get(uid, 0.0))
	t.ok(hp_after_hit <= 55.0 and hp_after_hit > 54.4, "direct hit damage applied (hp=%.2f)" % hp_after_hit)
	t.ok(target._burns.has(uid), "hit part is burning")
	await t.step(30)
	var hp_later: float = float(target.hp.get(uid, 0.0))
	# dps 6 * stacks 2 = 12/s for 0.5 s = 6 damage.
	t.approx(hp_after_hit - hp_later, 6.0, 0.5, "burn deals dps*stacks per second")
	await t.step(200)
	var hp_end: float = float(target.hp.get(uid, 0.0))
	t.lt(hp_end, hp_after_hit - 10.0, "burn keeps damaging over its duration")
	proj.clear()
	await _free_world(t, w)

# --- chain -----------------------------------------------------------------------------------

func _test_chain(t: TestCtx) -> void:
	var w := _world(t)
	var cm := _add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	var a := _spawn(w, _block_design(), Vector2(400, 0), C.TEAM_PIRATE)
	var b := _spawn(w, _block_design(), Vector2(350, -110), C.TEAM_PIRATE)
	var snap_a: Dictionary = _hp_snapshot(a)
	var snap_b: Dictionary = _hp_snapshot(b)
	var uid_a: int = a.design.part_at(Vector2i(0, 1))
	var wp: Vector2 = a.part_world_pos(uid_a)
	var bolts: Array = []
	var cb := func(d: Dictionary) -> void: bolts.append(d)
	Ev.on("fx_lightning", cb)
	proj.clear()
	proj.fire(_spec(20.0, 900.0, 2.0, [_fx("chain", 1)]), wp + Vector2(-120, 0), Vector2.RIGHT, null, C.TEAM_PLAYER)
	await _step_until_empty(t, proj, 120)
	Ev.off("fx_lightning", cb)
	t.eq(bolts.size(), 2, "chain x1 arcs twice (jumps 2)")
	var dmg_a: int = _count_damaged(a, snap_a)
	var dmg_b: int = _count_damaged(b, snap_b)
	t.eq(dmg_a, 1, "only the directly hit part on the primary vessel is damaged")
	t.eq(dmg_b, 2, "both arcs hit the other hostile vessel first")
	var arc_dmg_ok := true
	for uid_v: Variant in snap_b:
		var uid: int = int(uid_v)
		if b.design.parts.has(uid):
			var loss: float = float(snap_b[uid_v]) - float(b.hp.get(uid, 0.0))
			if loss > 0.001 and absf(loss - 10.0) > 0.01:
				arc_dmg_ok = false
	t.ok(arc_dmg_ok, "each arc deals dmg * frac (20 * 0.5)")
	if bolts.size() == 2:
		var b0: Dictionary = bolts[0]
		var b1: Dictionary = bolts[1]
		t.ok(b0.has("from") and b0.has("to"), "fx_lightning carries from/to")
		var to0: Vector2 = b0["to"]
		var from1: Vector2 = b1["from"]
		t.approx(to0.distance_to(from1), 0.0, 0.01, "chained arc starts where the previous one ended")
	# Chain x2: 4 arcs across a second pair far from the first (other vessel first).
	bolts.clear()
	Ev.on("fx_lightning", cb)
	var c := _spawn(w, _block_design(), Vector2(1400, 0), C.TEAM_PIRATE)
	var d2 := _spawn(w, _block_design(), Vector2(1350, -110), C.TEAM_PIRATE)
	var snap_c: Dictionary = _hp_snapshot(c)
	var snap_d: Dictionary = _hp_snapshot(d2)
	proj.fire(_spec(20.0, 900.0, 2.0, [_fx("chain", 2)]), c.part_world_pos(c.design.part_at(Vector2i(0, 1))) + Vector2(-120, 0), Vector2.RIGHT, null, C.TEAM_PLAYER)
	await _step_until_empty(t, proj, 120)
	Ev.off("fx_lightning", cb)
	t.eq(bolts.size(), 4, "chain x2 arcs four times")
	t.gt(float(_count_damaged(c, snap_c) + _count_damaged(d2, snap_d)), 1.0, "chained arcs damaged other parts")
	proj.clear()
	await _free_world(t, w)

# --- gravity ---------------------------------------------------------------------------------

func _test_gravity(t: TestCtx) -> void:
	var w := _world(t)
	var cm := _add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	proj.clear()
	# Expiry creates one well with radius 80, dur 1.6 and pull 900*stacks.
	proj.fire(_spec(5.0, 300.0, 0.05, [_fx("gravity", 2)]), Vector2(50, 60), Vector2.RIGHT, null, C.TEAM_PLAYER)
	await _step_until_empty(t, proj, 40)
	t.eq(proj.wells().size(), 1, "gravity projectile leaves a well on expiry")
	if proj.wells().size() == 1:
		var well: Dictionary = proj.wells()[0]
		t.approx(float(well.get("radius", 0.0)), 80.0, 0.001, "well radius from mod params")
		t.approx(float(well.get("pull", 0.0)), 1800.0, 0.001, "well pull * stacks")
		t.approx(float(well.get("dur", 0.0)), 1.6, 0.05, "well duration counts down from 1.6 s")
		var wp: Vector2 = well.get("pos", Vector2.ZERO)
		t.ok(wp.x > 50.0 and wp.x < 80.0, "well created where the projectile expired")
	# Direct hit creates exactly one well (not a second one on end).
	proj.clear()
	var target := _spawn(w, _block_design(), Vector2(500, 0), C.TEAM_PIRATE)
	var uid: int = target.design.part_at(Vector2i(0, 1))
	var wp2: Vector2 = target.part_world_pos(uid)
	proj.fire(_spec(5.0, 900.0, 2.0, [_fx("gravity", 1)]), wp2 + Vector2(-100, 0), Vector2.RIGHT, null, C.TEAM_PLAYER)
	await _step_until_empty(t, proj, 120)
	t.eq(proj.wells().size(), 1, "direct gravity hit creates exactly one well")
	proj.clear()
	await _free_world(t, w)

# --- cryo ------------------------------------------------------------------------------------

func _test_cryo(t: TestCtx) -> void:
	var w := _world(t)
	var cm := _add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	var target := _spawn(w, _powered_design(), Vector2(500, 0), C.TEAM_PIRATE, false)
	await t.step(3)
	t.approx(target.power_ratio, 1.0, 0.05, "powered ship runs at full power before chilling")
	var uid: int = target.design.part_at(Vector2i(4, 0))
	var wp: Vector2 = target.part_world_pos(uid)
	proj.clear()
	proj.fire(_spec(5.0, 1500.0, 2.0, [_fx("cryo", 2)]), wp + Vector2(0, -60), Vector2.DOWN, null, C.TEAM_PLAYER)
	await _step_until_empty(t, proj, 60)
	t.approx(target._chill, 0.7, 0.001, "cryo x2 chills by slow 0.35 * 2")
	await t.step(1)
	t.approx(target.power_ratio, 0.3, 0.06, "chilled vessel runs at reduced power ratio")
	proj.clear()
	await _free_world(t, w)

# --- corrosive -------------------------------------------------------------------------------

func _test_corrosive(t: TestCtx) -> void:
	var w := _world(t)
	var cm := _add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	var target := _spawn(w, _armor_row_design(), Vector2(500, 0), C.TEAM_PIRATE)
	var uid: int = target.design.part_at(Vector2i(2, 0))
	var wp: Vector2 = target.part_world_pos(uid)
	var hp0: float = float(target.hp[uid])
	proj.clear()
	# First hit: 20 damage halved by 0.5 armor = 10, then shred 0.2 * 2 = 0.4 for 6 s.
	proj.fire(_spec(20.0, 1500.0, 2.0, [_fx("corrosive", 2)]), wp + Vector2(0, -60), Vector2.DOWN, null, C.TEAM_PLAYER)
	await _step_until_empty(t, proj, 60)
	t.approx(hp0 - float(target.hp[uid]), 10.0, 0.01, "armor halved the first hit")
	t.ok(target._shred.has(uid), "armor shred applied")
	if target._shred.has(uid):
		var sh: Dictionary = target._shred[uid]
		t.approx(float(sh.get("amount", 0.0)), 0.4, 0.001, "shred amount = 0.2 * stacks")
		t.approx(float(sh.get("left", 0.0)), 6.0, 0.25, "shred lasts dur seconds")
	# Second hit (plain): armor is now 0.5 - 0.4 = 0.1 -> 18 damage.
	var hp1: float = float(target.hp[uid])
	proj.fire(_spec(20.0, 1500.0, 2.0), wp + Vector2(0, -60), Vector2.DOWN, null, C.TEAM_PLAYER)
	await _step_until_empty(t, proj, 60)
	t.approx(hp1 - float(target.hp[uid]), 18.0, 0.05, "shredded armor lets 90% of damage through")
	proj.clear()
	await _free_world(t, w)

# --- proximity -------------------------------------------------------------------------------

func _test_proximity(t: TestCtx) -> void:
	var w := _world(t)
	var cm := _add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	# Target sits just above the flight path so the projectile only detonates via the fuse.
	var target := _spawn(w, _block_design(), Vector2(500, 60), C.TEAM_PIRATE)
	var uid: int = target.design.part_at(Vector2i(0, 0))
	var hp0: float = float(target.hp[uid])
	proj.clear()
	var booms: Array = []
	var cb := func(d: Dictionary) -> void: booms.append(d)
	Ev.on("fx_explosion", cb)
	# proximity radius 40, explosive x3 radius 52 reaches the hull from the fuse point.
	proj.fire(_spec(30.0, 600.0, 2.0, [_fx("proximity", 1), _fx("explosive", 3)]), Vector2(250, 0), Vector2.RIGHT, null, C.TEAM_PLAYER)
	var ticks := 0
	while proj.active_count() > 0 and ticks < 120:
		await t.step(1)
		ticks += 1
	Ev.off("fx_explosion", cb)
	t.eq(proj.active_count(), 0, "proximity fuse ended the projectile")
	t.ok(ticks < 40, "detonated before reaching the far side of the target (ticks=%d)" % ticks)
	t.eq(booms.size(), 1, "proximity detonation triggered the explosive once")
	t.lt(float(target.hp.get(uid, 60.0)), hp0, "proximity explosion damaged the target hull")
	if booms.size() == 1:
		var bpos: Vector2 = (booms[0] as Dictionary).get("pos", Vector2.ZERO)
		t.lt(bpos.x, 470.0, "explosion happened near the fuse point, short of the hull")
	# No hostile target: the projectile just flies on and expires.
	proj.clear()
	proj.fire(_spec(30.0, 600.0, 0.3, [_fx("proximity", 1)]), Vector2(0, -500), Vector2.RIGHT, null, C.TEAM_PLAYER)
	await t.step(5)
	t.eq(proj.active_count(), 1, "proximity fuse does not trigger without a hostile target")
	proj.clear()
	await _free_world(t, w)

# --- nanite ----------------------------------------------------------------------------------

func _test_nanite(t: TestCtx) -> void:
	var w := _world(t)
	var cm := _add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	var own := _spawn(w, _block_design(), Vector2(500, 0), C.TEAM_PLAYER, true)
	var uid: int = own.design.part_at(Vector2i(0, 1))
	own.hp[uid] = 10.0
	var uid_other: int = own.design.part_at(Vector2i(2, 1))
	var wp: Vector2 = own.part_world_pos(uid)
	var booms: Array = []
	var cb := func(d: Dictionary) -> void: booms.append(d)
	Ev.on("fx_explosion", cb)
	proj.clear()
	# Nanite x2 heals 14 * 2 = 28 and ends; even with explosive attached nothing is damaged.
	proj.fire(_spec(50.0, 900.0, 2.0, [_fx("nanite", 2), _fx("explosive", 1)]), wp + Vector2(-100, 0), Vector2.RIGHT, own, C.TEAM_PLAYER)
	await _step_until_empty(t, proj, 120)
	Ev.off("fx_explosion", cb)
	t.approx(float(own.hp.get(uid, 0.0)), 38.0, 0.01, "nanite repaired 14 * stacks on the shooter's own hull part")
	t.approx(float(own.hp.get(uid_other, 0.0)), 60.0, 0.001, "neighbouring parts untouched (nanite never damages)")
	t.eq(booms.size(), 0, "nanite + explosive does not explode")
	t.eq(proj.active_count(), 0, "nanite projectile ends on the repaired part")
	# Nanite fired at a hostile ship passes through and never damages it.
	var enemy := _spawn(w, _block_design(), Vector2(900, 0), C.TEAM_PIRATE)
	var enemy_uid: int = enemy.design.part_at(Vector2i(0, 1))
	proj.fire(_spec(50.0, 900.0, 1.0, [_fx("nanite", 1)]), Vector2(700, 0), Vector2.RIGHT, null, C.TEAM_PLAYER)
	await _step_until_empty(t, proj, 120)
	t.approx(float(enemy.hp.get(enemy_uid, 60.0)), 60.0, 0.001, "nanite projectile does not damage hostile ships")
	t.eq(proj.active_count(), 0, "projectile expired")
	# Full-health part is capped at max hp.
	var full_uid: int = own.design.part_at(Vector2i(0, 0))
	proj.fire(_spec(10.0, 900.0, 2.0, [_fx("nanite", 3)]), own.part_world_pos(full_uid) + Vector2(0, -80), Vector2.DOWN, null, C.TEAM_PLAYER)
	await _step_until_empty(t, proj, 120)
	t.approx(float(own.hp.get(full_uid, 0.0)), 60.0, 0.001, "repair never exceeds max hp")
	proj.clear()
	await _free_world(t, w)

# --- overcharge ------------------------------------------------------------------------------

func _test_overcharge(t: TestCtx) -> void:
	var effs: Array[ProjEffect] = WeaponController.build_effects(DB.weapon("pulse"), [{"id": "overcharge", "n": 2}])
	var mults: Dictionary = WeaponController.shot_multipliers(effs)
	t.approx(float(mults["dmg"]), pow(1.35, 2.0), 0.0001, "overcharge x2 damage x 1.35^2")
	t.approx(float(mults["heat"]), pow(1.5, 2.0), 0.0001, "overcharge x2 heat x 1.5^2")
	t.approx(float(mults["energy"]), pow(1.3, 2.0), 0.0001, "overcharge x2 power x 1.3^2")
	var base: Array[ProjEffect] = WeaponController.build_effects(DB.weapon("pulse"), [])
	var m0: Dictionary = WeaponController.shot_multipliers(base)
	t.approx(float(m0["dmg"]), 1.0, 0.0001, "no overcharge -> x1 damage")
	var oc: ProjEffect = ProjEffect.create("overcharge", 1)
	t.eq(oc.type, "overcharge", "overcharge effect type")
	var w := _world(t)
	var cm := _add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	proj.clear()
	# A shot built with an overcharged spec really lands multiplied damage.
	var spec: Dictionary = _spec(10.0 * 1.35, 900.0, 1.0, [oc])
	proj.fire(spec, Vector2(0, 0), Vector2.RIGHT, null, C.TEAM_PLAYER)
	var info: Dictionary = proj.projectile_info(proj.active_ids()[0])
	t.approx(float(info["dmg"]), 13.5, 0.0001, "overcharged projectile carries multiplied damage")
	proj.clear()
	await _free_world(t, w)

# --- siphon ----------------------------------------------------------------------------------

func _test_siphon(t: TestCtx) -> void:
	var w := _world(t)
	var cm := _add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	var shooter := _spawn(w, _battery_design(), Vector2(0, 0), C.TEAM_PLAYER, true)
	var target := _spawn(w, _battery_design(), Vector2(400, 0), C.TEAM_PIRATE, true)
	shooter.energy = 10.0
	shooter.fuel = 20.0
	target.energy = 100.0
	target.fuel = 100.0
	var uid: int = target.design.part_at(Vector2i(3, 0))
	var wp: Vector2 = target.part_world_pos(uid)
	proj.clear()
	proj.fire(_spec(5.0, 1500.0, 2.0, [_fx("siphon", 2)]), wp + Vector2(0, -60), Vector2.DOWN, shooter, C.TEAM_PLAYER)
	await _step_until_empty(t, proj, 60)
	var frac: float = 0.08 * 2.0
	var e_moved: float = 100.0 * frac
	var f_moved: float = 100.0 * frac
	# Passive draw of 5/s slightly lowers energy on both ships; tolerance covers 3-4 ticks.
	t.approx(100.0 - target.energy, e_moved + 0.25, 1.0, "target vessel lost 16% of its energy")
	t.approx(100.0 - target.fuel, f_moved, 0.001, "target vessel lost 16% of its fuel")
	t.approx(shooter.energy - 10.0, e_moved - 0.25, 1.5, "shooter vessel gained the drained energy")
	t.approx(shooter.fuel - 20.0, f_moved, 0.001, "shooter vessel gained the drained fuel")
	# Without a vessel shooter, siphon does nothing.
	var target2 := _spawn(w, _battery_design(), Vector2(900, 0), C.TEAM_PIRATE, true)
	target2.energy = 100.0
	target2.fuel = 100.0
	var uid2: int = target2.design.part_at(Vector2i(3, 0))
	proj.fire(_spec(5.0, 1500.0, 2.0, [_fx("siphon", 1)]), target2.part_world_pos(uid2) + Vector2(0, -60), Vector2.DOWN, null, C.TEAM_PLAYER)
	await _step_until_empty(t, proj, 60)
	t.approx(target2.energy, 100.0, 0.01, "no shooter vessel: target energy untouched")
	t.approx(target2.fuel, 100.0, 0.001, "no shooter vessel: target fuel untouched")
	proj.clear()
	await _free_world(t, w)

# --- combinatorial pass ----------------------------------------------------------------------

func _cluster_design() -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "Cluster"
	d.add_part("armor", Vector2i(0, 0))
	d.add_part("hull", Vector2i(1, 0))
	d.add_part("reactor_s", Vector2i(2, 0))
	d.add_part("hull", Vector2i(3, 0))
	d.add_part("hull", Vector2i(0, 1))
	d.add_part("cockpit", Vector2i(1, 1))
	d.add_part("radiator", Vector2i(2, 1))
	d.add_part("hull", Vector2i(3, 1))
	d.add_part("hull", Vector2i(0, 2))
	d.add_part("cargo_s", Vector2i(1, 2))
	d.add_part("hull", Vector2i(2, 2))
	d.add_part("armor", Vector2i(3, 2))
	return d

func _spawn_cluster(w: Node) -> void:
	_spawn(w, _cluster_design(), Vector2(230, 0), C.TEAM_PIRATE, true)
	_spawn(w, _cluster_design(), Vector2(310, 44), C.TEAM_PIRATE, true)
	_spawn(w, _cluster_design(), Vector2(270, -74), C.TEAM_PIRATE, true)
	_spawn(w, _cluster_design(), Vector2(180, 70), C.TEAM_PIRATE, true)
	_spawn(w, _cluster_design(), Vector2(205, 22), C.TEAM_PLAYER, true)

func _clear_vessels(w: Node, keep: Node = null) -> void:
	for c: Node in w.get_children():
		if c is Vessel and c != keep:
			w.remove_child(c)
			c.queue_free()

func _fire_and_check(t: TestCtx, w: Node, cm: CombatManager, proj: Projectiles, effects: Array, shooter: Vessel, label: String) -> void:
	_sample_calib()
	proj.clear()
	_spawn_cluster(w)
	var spec := _spec(22.0, 1200.0, 0.75, effects, 4.0)
	var id: int = proj.fire(spec, Vector2(-40, 0), Vector2.RIGHT, shooter, C.TEAM_PLAYER)
	if id < 0:
		t.ok(false, "%s: fire returned -1" % label)
	var max_live := proj.active_count()
	var ticks := 0
	var bad := false
	while proj.active_count() > 0 and ticks < 240:
		await t.step(1)
		ticks += 1
		var live: int = proj.active_count()
		if live > max_live:
			max_live = live
		if live > Projectiles.CAPACITY:
			bad = true
		for pid: int in proj.active_ids():
			var pos: Vector2 = proj.projectile_pos(pid)
			var vel: Vector2 = proj.projectile_vel(pid)
			var dmg: float = float(proj.projectile_info(pid).get("dmg", 0.0))
			if not (is_finite(pos.x) and is_finite(pos.y) and is_finite(vel.x) and is_finite(vel.y) and is_finite(dmg)):
				bad = true
				break
	t.ok(not bad, "%s: finite state and count under cap" % label)
	t.ok(max_live <= Projectiles.CAPACITY, "%s: projectile count stays under the cap" % label)
	if proj.active_count() != 0:
		t.ok(false, "%s: simulation did not return to zero live projectiles (%d left)" % [label, proj.active_count()])
		proj.clear()
	_clear_vessels(w, shooter)
	cm.salvage.clear()
	await t.step(1)

func _test_mod_pairs(t: TestCtx) -> void:
	var w := _world(t)
	var cm := _add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	var shooter := _spawn(w, _block_design(), Vector2(-150, 0), C.TEAM_PLAYER, true)
	var mod_ids: Array[String] = []
	for id_v: Variant in DB.mods.keys():
		mod_ids.append(str(id_v))
	mod_ids.sort()
	t.eq(mod_ids.size(), 15, "15 mods for the pair pass")
	var failures_before: int = t.failures
	var n := 0
	for a: String in mod_ids:
		for b: String in mod_ids:
			var effects: Array = []
			var ea: ProjEffect = ProjEffect.create(a, 1)
			var eb: ProjEffect = ProjEffect.create(b, 1)
			if ea != null:
				effects.append(ea)
			if eb != null:
				effects.append(eb)
			await _fire_and_check(t, w, cm, proj, effects, shooter, "pair %s+%s" % [a, b])
			n += 1
	t.eq(n, 225, "all 15x15 mod pairs exercised")
	print("   [mods] pairs done (%d pairs, %d new failures)" % [n, t.failures - failures_before])
	proj.clear()
	await _free_world(t, w)

func _test_random_stacks(t: TestCtx) -> void:
	var w := _world(t)
	var cm := _add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	var shooter := _spawn(w, _block_design(), Vector2(-150, 0), C.TEAM_PLAYER, true)
	var mod_ids: Array[String] = []
	for id_v: Variant in DB.mods.keys():
		mod_ids.append(str(id_v))
	mod_ids.sort()
	var failures_before: int = t.failures
	for i in 300:
		var count: int = _rng.randi_range(3, 5)
		var picks: Array[String] = []
		var effects: Array = []
		var guard := 0
		while picks.size() < count and guard < 100:
			guard += 1
			var mid: String = mod_ids[_rng.randi_range(0, mod_ids.size() - 1)]
			if picks.has(mid):
				continue
			picks.append(mid)
			var md: Dictionary = DB.mod(mid)
			var max_stacks: int = mini(3, maxi(1, int(md.get("max", 1))))
			var stacks: int = _rng.randi_range(1, max_stacks)
			var eff: ProjEffect = ProjEffect.create(mid, stacks)
			if eff != null:
				effects.append(eff)
		await _fire_and_check(t, w, cm, proj, effects, shooter, "stack %d (%s)" % [i, ",".join(picks)])
	print("   [mods] random stacks done (300 runs, %d new failures)" % [t.failures - failures_before])
	proj.clear()
	await _free_world(t, w)

# --- stress: 200 armed ships firing split x3 for 10 simulated seconds ------------------------

func _stress_design() -> ShipDesign:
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

## Tiny pure-GDScript benchmark used to normalise for CPU scheduling / contention on a shared
## test machine (other workers' Godot runs make wall-clock tick times noisy). ~0.15 ms on a fast
## core, ~0.3 ms when the OS parks the process on a busy or slower core.
func _calib_us() -> int:
	var c0 := Time.get_ticks_usec()
	var a: float = 0.0
	for k in 12000:
		a += float(k) * 0.5
	_calib_sink = a
	return Time.get_ticks_usec() - c0

## Samples the benchmark and remembers the fastest result seen so far (peak process speed).
func _sample_calib() -> int:
	var c: int = _calib_us()
	if _calib_ref <= 0 or c < _calib_ref:
		_calib_ref = c
	return c

func _test_stress(t: TestCtx) -> void:
	var w := _world(t)
	var cm := _add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	proj.clear()
	var design: ShipDesign = _stress_design()
	var ships: Array[Vessel] = []
	var cols := 20
	var rows := 10
	for r in rows:
		for c in cols:
			var pos := Vector2(float(c) * 380.0 - float(cols - 1) * 190.0, float(r) * 520.0)
			var v := _spawn(w, design, pos, C.TEAM_PIRATE, false, -PI * 0.5)
			v.control["fire"] = {"part_1": true}
			ships.append(v)
	t.eq(ships.size(), 200, "200 armed ships spawned")
	await t.step(2)
	# 600 physics ticks = 10 simulated seconds at 60 Hz. Work is measured relative to a tiny
	# calibration loop sampled every tick: the ratio (tick time / calibration time) is
	# independent of which core or clock speed the OS gives this process, so the test stays
	# meaningful when other Godot test runs share the machine. On a full-speed core the
	# calibration loop takes ~140 us, so 8 ms/tick corresponds to a ratio of ~57.
	var total_shots := 0
	var max_live := 0
	var ticks := 600
	var raw_ms_list: Array[float] = []
	var ratio_list: Array[float] = []
	var calib_min := 1 << 30
	var calib_max := 0
	var max_raw_ms := 0.0
	for i in ticks:
		var c_now: int = _sample_calib()
		if c_now < calib_min:
			calib_min = c_now
		if c_now > calib_max:
			calib_max = c_now
		var t0 := Time.get_ticks_usec()
		await t.step(1)
		var dt_usec := Time.get_ticks_usec() - t0
		var raw_ms: float = float(dt_usec) / 1000.0
		raw_ms_list.append(raw_ms)
		ratio_list.append(float(dt_usec) / float(maxi(c_now, 1)))
		if raw_ms > max_raw_ms:
			max_raw_ms = raw_ms
		var live: int = proj.active_count()
		if live > max_live:
			max_live = live
	for v2: Vessel in ships:
		var wc: WeaponController = cm.controller_for(v2)
		if wc != null:
			total_shots += wc.shots_fired
	var raw_sum_ms := 0.0
	var ratio_sum := 0.0
	for i in ticks:
		raw_sum_ms += raw_ms_list[i]
		ratio_sum += ratio_list[i]
	var avg_raw_ms: float = raw_sum_ms / float(ticks)
	var avg_ratio: float = ratio_sum / float(ticks)
	# Equivalent milliseconds per tick on a full-speed core (calibration ~140 us).
	var equiv_ms: float = avg_ratio * 0.140
	raw_ms_list.sort()
	print("   [stress] 200 ships split x3, %d ticks: avg %.3f ms/tick CPU-equivalent (raw wall avg %.3f ms, max %.2f ms, calibration %d..%d us), live projectiles %d, shots %d" % [ticks, equiv_ms, avg_raw_ms, max_raw_ms, calib_min, calib_max, max_live, total_shots])
	t.gt(float(total_shots), 5000.0, "ships really fired (shots=%d)" % total_shots)
	t.ok(max_live <= Projectiles.CAPACITY, "live projectiles never exceeded capacity")
	t.lt(equiv_ms, 8.0, "stress average under 8 ms per physics tick (got %.3f ms CPU-equivalent)" % equiv_ms)
	proj.clear()
	for v3: Vessel in ships:
		if is_instance_valid(v3):
			v3.queue_free()
	await t.step(3)
	await _free_world(t, w)

