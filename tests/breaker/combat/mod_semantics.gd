extends RefCounted
## Combat breaker: cross-checks every weapon-mod effect against data/mods.json descriptions
## (split, pierce, bounce, explosive, emp, fire, chain, gravity, cryo, corrosive, proximity,
## nanite, overcharge, siphon, homing) plus their stacking rules.

const H := preload("res://tests/breaker/combat/helpers.gd")

var _rng := RandomNumberGenerator.new()
var _chars: Array = []

func run(t: TestCtx) -> void:
	_rng.seed = 0x00C0FFEE
	await t.step(1)
	await _test_overcharge(t)
	await _test_split(t)
	await _test_pierce(t)
	await _test_bounce(t)
	await _test_explosive(t)
	await _test_emp(t)
	await _test_arc_emp_duration(t)
	await _test_fire(t)
	await _test_chain(t)
	await _test_gravity(t)
	await _test_cryo(t)
	await _test_corrosive(t)
	await _test_proximity(t)
	await _test_nanite(t)
	await _test_nanite_gravity(t)
	await _test_siphon(t)
	await _test_homing(t)
	Sfx.stop_all()
	await t.step(2)

# --- overcharge: +35% dmg, +50% heat, +30% power per stack --------------------------------

func _test_overcharge(t: TestCtx) -> void:
	for wid_v: Variant in DB.weapons.keys():
		var wid := str(wid_v)
		var wdef: Dictionary = DB.weapons[wid]
		for n in [1, 2, 3]:
			var effs: Array[ProjEffect] = WeaponController.build_effects(wdef, [{"id": "overcharge", "n": n}])
			var mults: Dictionary = WeaponController.shot_multipliers(effs)
			t.approx(float(mults["dmg"]), pow(1.35, n), 0.0005, "%s overcharge x%d damage multiplier" % [wid, n])
			t.approx(float(mults["heat"]), pow(1.5, n), 0.0005, "%s overcharge x%d heat multiplier" % [wid, n])
			t.approx(float(mults["energy"]), pow(1.3, n), 0.0005, "%s overcharge x%d power multiplier" % [wid, n])
	# Two overcharge entries in one mod list multiply together (equivalent to summed stacks).
	var two: Array[ProjEffect] = WeaponController.build_effects(DB.weapons["pulse"], [{"id": "overcharge", "n": 3}, {"id": "overcharge", "n": 2}])
	t.approx(float(WeaponController.shot_multipliers(two)["dmg"]), pow(1.35, 5.0), 0.01, "two overcharge stacks multiply (1.35^5)")
	# Overcharged shot multiplies damage, heat and energy draw at the controller end to end.
	var w := H.make_world(t, "ModSem_Overcharge")
	var cm := H.add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	proj.clear()
	var d := H.gun_design("wpn_pulse", {"mods": [{"id": "overcharge", "n": 3}]})
	var v := H.spawn(w, d, Vector2.ZERO, C.TEAM_PLAYER)
	await t.step(2)
	var e0: float = v.energy
	H.set_fire(v, true)
	await t.step(1)
	H.set_fire(v, false)
	var info: Dictionary = proj.projectile_info(proj.active_ids()[0])
	t.approx(float(info["dmg"]), 9.0 * pow(1.35, 3.0), 0.001, "overcharge x3 pulse projectile damage is 9*1.35^3")
	t.approx(v.heat, 1.2 * pow(1.5, 3.0) - 8.0 / 60.0, 0.08, "overcharge x3 pulse heat is 1.2*1.5^3 net of one tick")
	t.approx(v.energy, e0 - 3.0 * pow(1.3, 3.0) + 35.0 / 60.0, 0.2, "overcharge x3 pulse energy draw is 3*1.3^3")
	proj.clear()
	await H.free_world(t, w)

# --- split: 2 extra per stack, widening fan, 70% damage, children never re-split -----------

func _test_split(t: TestCtx) -> void:
	var w := H.make_world(t, "ModSem_Split")
	var cm := H.add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	var other: Array = [H.fx("fire", 1), H.fx("pierce", 1)]
	for wid_v: Variant in DB.weapons.keys():
		var wid := str(wid_v)
		proj.clear()
		var effects: Array = [H.fx("split", 3)] + other
		var spec := H.spec(100.0, 900.0, 3.0, effects)
		spec["weapon"] = wid
		proj.fire(spec, Vector2.ZERO, Vector2.RIGHT, null, C.TEAM_PLAYER)
		t.eq(proj.active_count(), 7, "%s split x3 spawns parent + 6 children" % wid)
		var child_n := 0
		var child_ok := true
		var angle_min := 999.0
		var angle_max := -999.0
		for id: int in proj.active_ids():
			var info: Dictionary = proj.projectile_info(id)
			var vel: Vector2 = info["vel"]
			var ang: float = rad_to_deg(vel.angle())
			angle_min = minf(angle_min, ang)
			angle_max = maxf(angle_max, ang)
			var effs: Array = info["effects"]
			var has_split := false
			var has_other := 0
			for e_v: Variant in effs:
				if e_v is ProjEffect:
					var e: ProjEffect = e_v
					if e.type == "split":
						has_split = true
					elif e.type == "fire" or e.type == "pierce":
						has_other += 1
			if absf(float(info["dmg"]) - 70.0) < 0.001:
				child_n += 1
				if has_split or has_other != 2:
					child_ok = false
			else:
				if absf(float(info["dmg"]) - 100.0) > 0.001 or not has_split:
					child_ok = false
		t.eq(child_n, 6, "%s split x3 children deal 70%% damage and carry every non-split effect, never split" % wid)
		t.ok(child_ok, "%s parent full damage + split, children no split effect" % wid)
		# Fan spans -30..+30 deg around the aim direction in 12 deg steps.
		t.ok(absf(angle_min + 30.0) < 0.5 and absf(angle_max - 30.0) < 0.5, "%s split x3 fan spans +-30 deg (got %.2f..%.2f)" % [wid, angle_min, angle_max])
	proj.clear()
	# Two split effects on one shot: never more than 12 children.
	var double_split: Array = [H.fx("split", 3), H.fx("split", 3)]
	proj.fire(H.spec(50.0, 600.0, 2.0, double_split), Vector2.ZERO, Vector2.RIGHT, null, C.TEAM_PLAYER)
	t.eq(proj.active_count(), 13, "two split x3 effects cap at 12 children + parent")
	proj.clear()
	# Children spawned through the public spawn_child() API with an explicit split effect must
	# still respect the documented 12-children-per-shot limit (split_budget).
	var split3: ProjEffect = H.fx("split", 3)
	var parent_id: int = proj.fire(H.spec(50.0, 600.0, 2.0, [split3]), Vector2.ZERO, Vector2.RIGHT, null, C.TEAM_PLAYER)
	var initial: PackedInt32Array = proj.active_ids().duplicate()
	var child_ids: Array[int] = []
	for id2: int in initial:
		if id2 != parent_id:
			child_ids.append(id2)
	for cid: int in child_ids:
		# Each child still holds a shared remaining budget (6); ask it to split again.
		proj.spawn_child(cid, Vector2.RIGHT, {"effects": [H.fx("split", 3)]})
	var total_after: int = proj.active_count()
	t.ok(total_after <= 13, "split_budget caps total descendants at 12 even via spawn_child(effects=[split]) (seed 0x00C0FFEE, got %d active)" % total_after)
	proj.clear()
	await H.free_world(t, w)

# --- pierce: 2 parts per stack, 15% falloff each -------------------------------------------

func _test_pierce(t: TestCtx) -> void:
	var w := H.make_world(t, "ModSem_Pierce")
	var cm := H.add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	var ship := H.spawn(w, H.row_design(8), Vector2(500, 0), C.TEAM_PIRATE, {"freeze": true})
	var uids: Array[int] = []
	for x in 8:
		uids.append(ship.design.part_at(Vector2i(x, 0)))
	var start: Vector2 = ship.part_world_pos(uids[0]) + Vector2(-100, 0)
	# Pierce x1 = 2 parts passed (3 hits), x2 = 4 parts (5 hits), x3 = 6 parts (7 hits).
	for stacks in [1, 2, 3]:
		var base: Dictionary = H.hp_snapshot(ship)
		proj.clear()
		proj.fire(H.spec(10.0, 2500.0, 1.0, [H.fx("pierce", stacks)]), start, Vector2.RIGHT, null, C.TEAM_PLAYER)
		await H.step_until_empty(t, proj, 60)
		var hits_expected: int = 2 * stacks + 1
		for i in hits_expected:
			var expected_loss: float = 10.0 * pow(0.85, float(i))
			var loss: float = float(base[uids[i]]) - float(ship.hp.get(uids[i], 0.0))
			t.approx(loss, expected_loss, 0.01, "pierce x%d hit %d damage = 10 * 0.85^%d" % [stacks, i, i])
		if hits_expected < 8:
			t.approx(float(ship.hp.get(uids[hits_expected], -1.0)), float(base[uids[hits_expected]]), 0.001, "pierce x%d does not reach part %d" % [stacks, hits_expected])
	proj.clear()
	await H.free_world(t, w)

# --- bounce: 2 bounces per stack -------------------------------------------------------------

func _test_bounce(t: TestCtx) -> void:
	var w := H.make_world(t, "ModSem_Bounce")
	Game.world = null
	var wall := BounceWall.new()
	wall.walls = [100.0, 300.0]
	w.add_child(wall)
	Game.world = wall
	var cm := H.add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	var hit_log: Array = []
	var cb := func(d: Dictionary) -> void: hit_log.append(d)
	Ev.on("fx_hit", cb)
	# Two walls 200 px apart: each bounce crosses to the other wall. bounce x2 = 4 bounces,
	# ending on the 5th wall hit.
	proj.fire(H.spec(5.0, 1800.0, 4.0, [H.fx("bounce", 2)]), Vector2(200, 0), Vector2.RIGHT, null, C.TEAM_PLAYER)
	var ticks := 0
	while proj.active_count() > 0 and ticks < 240:
		await t.step(1)
		ticks += 1
	Ev.off("fx_hit", cb)
	t.eq(hit_log.size(), 5, "bounce x2 bounces off rock 4 times then ends on the 5th hit")
	if hit_log.size() >= 2:
		var p0: Vector2 = (hit_log[0] as Dictionary).get("pos", Vector2.ZERO)
		var p1: Vector2 = (hit_log[1] as Dictionary).get("pos", Vector2.ZERO)
		t.ok(absf(p0.x - 300.0) < 2.0 and absf(p1.x - 100.0) < 2.0, "bounces alternate between the two walls (%.1f -> %.1f)" % [p0.x, p1.x])
	proj.clear()
	await H.free_world(t, w)

class BounceWall extends Node2D:
	var walls: Array[float] = []
	func terrain_ray(a: Vector2, b: Vector2) -> Dictionary:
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

# --- explosive: radius scaling and per-stack damage -----------------------------------------

func _test_explosive(t: TestCtx) -> void:
	var w := H.make_world(t, "ModSem_Explosive")
	var cm := H.add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	# One row of 4 parts; detonate on the leftmost part. The neighbour's centre is 32 px away:
	# x1 radius 26 misses it, x2 radius 39 reaches it.
	for stacks in [1, 2]:
		var ship := H.spawn(w, H.row_design(4), Vector2(500, 250 * stacks), C.TEAM_PIRATE, {"freeze": true})
		await t.step(1)
		var uid0: int = ship.design.part_at(Vector2i(0, 0))
		var uid1: int = ship.design.part_at(Vector2i(1, 0))
		var hp0: float = float(ship.hp[uid0])
		var hp1: float = float(ship.hp[uid1])
		proj.clear()
		# Direct hit from the left on cell 0's left edge: the neighbour cell starts 32 px away.
		var wp: Vector2 = ship.part_world_pos(uid0)
		proj.fire(H.spec(20.0, 1200.0, 1.0, [H.fx("explosive", stacks)]), wp + Vector2(-80, 0), Vector2.RIGHT, null, C.TEAM_PLAYER)
		await H.step_until_empty(t, proj, 60)
		var loss1: float = hp1 - float(ship.hp.get(uid1, 0.0))
		if stacks == 1:
			t.approx(loss1, 0.0, 0.001, "explosive x1 radius 26 does not reach a part 32 px away")
		else:
			t.ok(loss1 > 0.0, "explosive x2 radius 39 reaches the part 32 px away (loss=%.2f)" % loss1)
		# The directly hit part still takes the full hit damage plus blast.
		t.gt(hp0 - float(ship.hp.get(uid0, 0.0)), 20.0, "explosive x%d detonation adds blast damage to the hit part" % stacks)
	proj.clear()
	await H.free_world(t, w)

# --- emp: disables only, duration 1.5 s per stack, radius 20 ---------------------------------

func _test_emp(t: TestCtx) -> void:
	var w := H.make_world(t, "ModSem_Emp")
	var cm := H.add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	var target := H.spawn(w, H.block_design(), Vector2(500, 0), C.TEAM_PIRATE, {"freeze": true})
	await t.step(1)
	var uid_top: int = target.design.part_at(Vector2i(1, 0))
	var hp_before: Dictionary = H.hp_snapshot(target)
	proj.clear()
	proj.fire(H.spec(5.0, 900.0, 2.0, [H.fx("emp", 1)]), target.part_world_pos(uid_top) + Vector2(0, -80), Vector2.DOWN, null, C.TEAM_PLAYER)
	await H.step_until_empty(t, proj, 120)
	t.ok(target.is_part_disabled(uid_top), "EMP disables the hit part")
	# EMP deals no hp damage at all on the hit part; the 5 kinetic direct damage is all that lands
	# on hull (hull hp 60 -> 55, neighbours untouched).
	t.approx(float(target.hp[uid_top]), float(hp_before[uid_top]) - 5.0, 0.01, "EMP effect itself removes no hp from the hit part")
	var neighbours_untouched := true
	for uid_v: Variant in hp_before:
		if int(uid_v) != uid_top:
			if absf(float(target.hp.get(int(uid_v), 0.0)) - float(hp_before[uid_v])) > 0.001:
				neighbours_untouched = false
	t.ok(neighbours_untouched, "EMP radius disables without damaging neighbours")
	var saw_near_disabled := 0
	for uid_v2: Variant in target.design.parts:
		var u: int = int(uid_v2)
		if u != uid_top and target.is_part_disabled(u):
			saw_near_disabled += 1
	t.gt(float(saw_near_disabled), 0.0, "EMP radius 20 disables a neighbouring part too")
	# 1.5 s per stack.
	await t.step(80)
	t.ok(target.is_part_disabled(uid_top), "EMP x1 still disabled after 1.33 s")
	await t.step(20)
	t.ok(not target.is_part_disabled(uid_top), "EMP x1 expired after 1.5 s")
	proj.clear()
	await H.free_world(t, w)

# --- arc emitter: dmg 6, type emp, base emp 2.0 ("disables the part it hits for 2 seconds") ---

func _test_arc_emp_duration(t: TestCtx) -> void:
	var w := H.make_world(t, "ModSem_ArcEmp")
	var cm := H.add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	var shooter := H.spawn(w, H.gun_design("wpn_arc"), Vector2.ZERO, C.TEAM_PLAYER)
	var target := H.spawn(w, H.block_design(), Vector2(400, 0), C.TEAM_PIRATE, {"freeze": true})
	await t.step(2)
	t.eq(int(DB.weapon("arc").get("dmg", 0)), 6, "setup: arc dmg is 6")
	t.approx(float(DB.weapon("arc").get("emp", 0.0)), 2.0, 0.001, "setup: arc emp duration is 2.0 s")
	var hp_before: Dictionary = H.hp_snapshot(target)
	H.set_fire(shooter, true)
	await t.step(3)
	H.set_fire(shooter, false)
	var wc: WeaponController = cm.controller_for(shooter)
	t.ok(wc != null and wc.shots_fired >= 1, "arc emitter fired a shot")
	await H.step_until_empty(t, proj, 120)
	t.ok(proj.active_count() == 0, "arc shot resolved")
	await t.step(1)
	var disabled_uids: Array[int] = []
	for uid_v: Variant in target.design.parts:
		if target.is_part_disabled(int(uid_v)):
			disabled_uids.append(int(uid_v))
	t.ok(disabled_uids.size() >= 1, "arc shot disabled at least one pirate part")
	# Arc is pure EMP: no hp loss anywhere.
	var hp_same := true
	for uid_v2: Variant in hp_before:
		if absf(float(target.hp.get(int(uid_v2), 0.0)) - float(hp_before[uid_v2])) > 0.001 and target.design.parts.has(int(uid_v2)):
			hp_same = false
	t.ok(hp_same and target.design.part_count() == hp_before.size(), "arc emp weapon deals no hp damage")
	if disabled_uids.size() >= 1:
		var dur: float = float(target._disabled.get(disabled_uids[0], 0.0))
		# weapons.json desc: "Disables the part it hits for 2 seconds." A 1.5-tick decay has run.
		t.ok(dur <= 2.2, "arc emitter disables for the 2.0 s emp duration, not its dmg value (got %.2f s disabled)" % dur)
	# Sanity: after 2.3 s the part should be back; if it was disabled for ~6 s it is still out.
	await t.step(138)
	var still_disabled := 0
	for uid2: int in disabled_uids:
		if target.is_part_disabled(uid2):
			still_disabled += 1
	t.eq(still_disabled, 0, "arc emitter's disable has worn off after ~2.3 s (still disabled: %d)" % still_disabled)
	proj.clear()
	await H.free_world(t, w)

# --- fire: 6 dps per stack for 4 s, spreads to neighbours -----------------------------------

func _test_fire(t: TestCtx) -> void:
	var w := H.make_world(t, "ModSem_Fire")
	var cm := H.add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	# Isolated 1-cell target: dps 6 * stacks 2 = 12/s for 4 s.
	var ship := H.spawn(w, H.row_design(1), Vector2(300, 0), C.TEAM_PIRATE, {"freeze": true})
	await t.step(1)
	var uid: int = ship.design.part_at(Vector2i(0, 0))
	var hp0: float = float(ship.hp[uid])
	proj.clear()
	proj.fire(H.spec(5.0, 1200.0, 1.0, [H.fx("fire", 2)]), ship.part_world_pos(uid) + Vector2(0, -80), Vector2.DOWN, null, C.TEAM_PLAYER)
	await H.step_until_empty(t, proj, 60)
	var hp_after_hit: float = float(ship.hp[uid])
	t.ok(hp0 - hp_after_hit >= 5.0 and hp0 - hp_after_hit <= 5.3, "fire shot direct damage is 5 plus at most one burn tick (loss %.2f)" % (hp0 - hp_after_hit))
	await t.step(150)
	var hp_mid: float = float(ship.hp[uid])
	t.approx(hp_after_hit - hp_mid, 12.0 * 2.5, 1.2, "fire x2 burns for 12 dps (loss over 2.5 s)")
	await t.step(130)
	var burned_out_1: float = float(ship.hp.get(uid, 0.0))
	await t.step(30)
	t.approx(float(ship.hp.get(uid, 0.0)), burned_out_1, 0.05, "burn ends after 4 s and stops damaging")
	t.lt(burned_out_1, hp0 - 40.0, "fire x2 total burn damage matches 12 dps * 4 s")
	proj.clear()
	# Spread: a row of 30 cells with every even cell burning; neighbours must catch fire.
	var long_ship := H.spawn(w, H.row_design(30), Vector2(1000, 0), C.TEAM_PIRATE, {"freeze": true})
	await t.step(1)
	var even_uids: Array[int] = []
	var odd_uids: Array[int] = []
	for x in 30:
		var u: int = long_ship.design.part_at(Vector2i(x, 0))
		if x % 2 == 0:
			even_uids.append(u)
			long_ship.apply_burn(u, 6.0, 4.0)
		else:
			odd_uids.append(u)
	var odd_hp0 := {}
	for u2: int in odd_uids:
		odd_hp0[u2] = float(long_ship.hp[u2])
	await t.step(240)
	var spread_count := 0
	for u3: int in odd_uids:
		if float(long_ship.hp.get(u3, 0.0)) < float(odd_hp0[u3]) - 0.01:
			spread_count += 1
	t.gt(float(spread_count), 0.0, "fire spreads from burning parts to adjacent neighbours (seed 0x00C0FFEE, %d neighbours burned)" % spread_count)
	await H.free_world(t, w)

# --- chain: 2 jumps per stack at half damage, other vessels first -----------------------------

func _test_chain(t: TestCtx) -> void:
	var w := H.make_world(t, "ModSem_Chain")
	var cm := H.add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	var a := H.spawn(w, H.block_design(), Vector2(400, 0), C.TEAM_PIRATE, {"freeze": true})
	var b := H.spawn(w, H.block_design(), Vector2(340, -100), C.TEAM_PIRATE, {"freeze": true})
	await t.step(1)
	var snap_a: Dictionary = H.hp_snapshot(a)
	var snap_b: Dictionary = H.hp_snapshot(b)
	var uid_a: int = a.design.part_at(Vector2i(0, 1))
	var arcs: Array = []
	var cb := func(d: Dictionary) -> void: arcs.append(d)
	Ev.on("fx_lightning", cb)
	proj.clear()
	proj.fire(H.spec(40.0, 900.0, 2.0, [H.fx("chain", 1)]), a.part_world_pos(uid_a) + Vector2(-100, 0), Vector2.RIGHT, null, C.TEAM_PLAYER)
	await H.step_until_empty(t, proj, 120)
	Ev.off("fx_lightning", cb)
	t.eq(arcs.size(), 2, "chain x1 arcs to 2 other targets")
	t.approx(float(snap_a[uid_a]) - float(a.hp.get(uid_a, 0.0)), 40.0, 0.05, "direct hit takes full chain shot damage")
	for uid_v: Variant in snap_b:
		var u: int = int(uid_v)
		if b.design.parts.has(u):
			var loss: float = float(snap_b[uid_v]) - float(b.hp.get(u, 0.0))
			if loss > 0.001:
				t.approx(loss, 20.0, 0.05, "chain arc deals half damage (40 * 0.5, 40*0.5 = 20)")
	# Chain x3 -> 6 jumps; a cluster of 3 ships provides enough parts.
	arcs.clear()
	Ev.on("fx_lightning", cb)
	var c := H.spawn(w, H.block_design(), Vector2(1200, 0), C.TEAM_PIRATE, {"freeze": true})
	var d := H.spawn(w, H.block_design(), Vector2(1150, -95), C.TEAM_PIRATE, {"freeze": true})
	var e := H.spawn(w, H.block_design(), Vector2(1150, 95), C.TEAM_PIRATE, {"freeze": true})
	await t.step(1)
	proj.fire(H.spec(40.0, 900.0, 2.0, [H.fx("chain", 3)]), c.part_world_pos(c.design.part_at(Vector2i(0, 1))) + Vector2(-100, 0), Vector2.RIGHT, null, C.TEAM_PLAYER)
	await H.step_until_empty(t, proj, 120)
	Ev.off("fx_lightning", cb)
	t.eq(arcs.size(), 6, "chain x3 arcs to 6 other targets")
	proj.clear()
	await H.free_world(t, w)

# --- gravity: well radius 80, dur 1.6, pull 900*stacks ----------------------------------------

func _test_gravity(t: TestCtx) -> void:
	var w := H.make_world(t, "ModSem_Gravity")
	var cm := H.add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	proj.clear()
	proj.fire(H.spec(5.0, 600.0, 0.05, [H.fx("gravity", 3)]), Vector2(100, 100), Vector2.RIGHT, null, C.TEAM_PLAYER)
	await H.step_until_empty(t, proj, 30)
	t.eq(proj.wells().size(), 1, "gravity x3 expiry leaves one well")
	if proj.wells().size() == 1:
		var well: Dictionary = proj.wells()[0]
		t.approx(float(well.get("radius", 0.0)), 80.0, 0.001, "gravity well radius is 80")
		t.approx(float(well.get("pull", 0.0)), 2700.0, 0.001, "gravity x3 well pull is 900*3")
		t.approx(float(well.get("dur", 0.0)), 1.6, 0.05, "gravity well duration counts down from 1.6 s")
	# Expires after 1.6 s total.
	await t.step(100)
	t.eq(proj.wells().size(), 0, "gravity well expired after 1.6 s")
	proj.clear()
	await H.free_world(t, w)

# --- cryo: slow 0.35 per stack for 3 s --------------------------------------------------------

func _test_cryo(t: TestCtx) -> void:
	var w := H.make_world(t, "ModSem_Cryo")
	var cm := H.add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	var target := H.spawn(w, H.gun_design("wpn_pulse"), Vector2(500, 0), C.TEAM_PIRATE)
	await t.step(2)
	var uid: int = target.design.part_at(Vector2i(2, 1))
	var wp: Vector2 = target.part_world_pos(uid)
	proj.clear()
	proj.fire(H.spec(5.0, 1500.0, 2.0, [H.fx("cryo", 1)]), wp + Vector2(0, -80), Vector2.DOWN, null, C.TEAM_PLAYER)
	await H.step_until_empty(t, proj, 60)
	await t.step(1)
	t.approx(target._chill, 0.35, 0.001, "cryo x1 chills by 0.35")
	t.approx(target.power_ratio, 0.65, 0.03, "cryo x1 power ratio is 0.65")
	t.ok(target.linear_velocity.length() < 50.0, "chilled ship is not accelerated wildly")
	# Chilled weapons fire slower: 5/s * 0.65 = 3.25/s.
	H.set_fire(target, true)
	await t.step(60)
	H.set_fire(target, false)
	var wc: WeaponController = cm.controller_for(target)
	var chilled_shots: int = wc.shots_fired
	t.ok(chilled_shots >= 2 and chilled_shots <= 5, "chilled weapon fires at reduced rate (got %d shots in 1 s, want ~3-4)" % chilled_shots)
	# 3 stacks: slow 1.05 clamps to 0.95 -> power_ratio never negative.
	var target2 := H.spawn(w, H.gun_design("wpn_pulse"), Vector2(900, 0), C.TEAM_PIRATE)
	await t.step(2)
	proj.fire(H.spec(5.0, 1500.0, 2.0, [H.fx("cryo", 3)]), target2.part_world_pos(target2.design.part_at(Vector2i(2, 1))) + Vector2(0, -80), Vector2.DOWN, null, C.TEAM_PLAYER)
	await H.step_until_empty(t, proj, 60)
	await t.step(1)
	t.ok(target2.power_ratio >= 0.0 and target2.power_ratio <= 0.06, "cryo x3 clamps slow to 0.95 (power_ratio=%.3f, never negative)" % target2.power_ratio)
	# Expires after 3 s.
	await t.step(180)
	t.ok(target2._chill <= 0.001 and target2.power_ratio > 0.9, "cryo expires after 3 s (chill=%.3f, power_ratio=%.2f)" % [target2._chill, target2.power_ratio])
	proj.clear()
	await H.free_world(t, w)

# --- corrosive: shred 0.2 per stack for 6 s, armor stripped -> more damage, then recovers -----

func _test_corrosive(t: TestCtx) -> void:
	var w := H.make_world(t, "ModSem_Corrosive")
	var cm := H.add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	var d := ShipDesign.new()
	d.name = "ArmorRow"
	d.add_part("cockpit", Vector2i(0, 0))
	d.add_part("hull", Vector2i(1, 0))
	d.add_part("armor", Vector2i(2, 0))
	d.add_part("hull", Vector2i(3, 0))
	var target := H.spawn(w, d, Vector2(500, 0), C.TEAM_PIRATE, {"freeze": true})
	await t.step(1)
	var uid_armor: int = target.design.part_at(Vector2i(2, 0))
	var uid_hull: int = target.design.part_at(Vector2i(3, 0))
	var wp: Vector2 = target.part_world_pos(uid_armor)
	proj.clear()
	# Hit the armor part: 20 dmg -> 10 after armor 0.5; shred x3 = 0.6.
	proj.fire(H.spec(20.0, 1500.0, 2.0, [H.fx("corrosive", 3)]), wp + Vector2(0, -80), Vector2.DOWN, null, C.TEAM_PLAYER)
	await H.step_until_empty(t, proj, 60)
	t.approx(float(target._shred.get(uid_armor, {}).get("amount", 0.0)), 0.6, 0.001, "corrosive x3 shreds 0.2*3 armor")
	t.approx(float(target._shred.get(uid_armor, {}).get("left", 0.0)), 6.0, 0.3, "corrosive lasts 6 s")
	var hp_before: float = float(target.hp[uid_armor])
	proj.fire(H.spec(20.0, 1500.0, 2.0), wp + Vector2(0, -80), Vector2.DOWN, null, C.TEAM_PLAYER)
	await H.step_until_empty(t, proj, 60)
	# armor 0.5 - 0.6 = -0.1 -> 20 * 1.1 = 22 damage.
	t.approx(hp_before - float(target.hp[uid_armor]), 22.0, 0.05, "shredded armor takes 20*(1-(0.5-0.6))=22 damage")
	# Unarmored hull with shred: base armor 0 -> damage amplified by the shred (1 - (-0.6)) = 1.6.
	proj.fire(H.spec(10.0, 1500.0, 2.0, [H.fx("corrosive", 3)]), target.part_world_pos(uid_hull) + Vector2(0, -80), Vector2.DOWN, null, C.TEAM_PLAYER)
	await H.step_until_empty(t, proj, 60)
	var lost_first: float = 10.0
	var hp_hull_before: float = float(target.hp.get(uid_hull, 0.0))
	proj.fire(H.spec(10.0, 1500.0, 2.0), target.part_world_pos(uid_hull) + Vector2(0, -80), Vector2.DOWN, null, C.TEAM_PLAYER)
	await H.step_until_empty(t, proj, 60)
	if target.design.parts.has(uid_hull):
		var lost_second: float = hp_hull_before - float(target.hp.get(uid_hull, 0.0))
		t.gt(lost_second, lost_first + 1.0, "corroded part takes more damage than the first hit (first %.1f, second %.2f)" % [lost_first, lost_second])
	# After 6 s the shred is gone: armor part damage returns to 10 (armor 0.5).
	await t.step(380)
	t.eq(target._shred.has(uid_armor), false, "corrosive shred expired after 6 s")
	if target.design.parts.has(uid_armor):
		var hp_after: float = float(target.hp[uid_armor])
		proj.fire(H.spec(20.0, 1500.0, 2.0), target.part_world_pos(uid_armor) + Vector2(0, -80), Vector2.DOWN, null, C.TEAM_PLAYER)
		await H.step_until_empty(t, proj, 60)
		if target.design.parts.has(uid_armor):
			t.approx(hp_after - float(target.hp[uid_armor]), 10.0, 0.05, "armor is back to 0.5 after shred expires (20 dmg -> 10)")
	proj.clear()
	await H.free_world(t, w)

# --- proximity: fuse radius 40 per stack -------------------------------------------------------

func _test_proximity(t: TestCtx) -> void:
	var w := H.make_world(t, "ModSem_Proximity")
	var cm := H.add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	# Target block sits at (500, 60); fire along y=0, 60 px below the bounding-circle centre.
	# Fuse radius r triggers when distance to the hull circle <= r; x3 doubles the radius and
	# triggers earlier along the path.
	var trigger_x := {}
	for stacks in [1, 2]:
		proj.clear()
		H.spawn(w, H.block_design(), Vector2(500, 60), C.TEAM_PIRATE, {"freeze": true})
		await t.step(1)
		var boom_x: Array = []
		var cb := func(d: Dictionary) -> void: boom_x.append((d.get("pos", Vector2.ZERO) as Vector2).x)
		Ev.on("fx_explosion", cb)
		var spec := H.spec(30.0, 600.0, 3.0, [H.fx("proximity", stacks), H.fx("explosive", 1)])
		proj.fire(spec, Vector2(-100, 0), Vector2.RIGHT, null, C.TEAM_PLAYER)
		var ticks := 0
		while proj.active_count() > 0 and ticks < 300:
			await t.step(1)
			ticks += 1
		Ev.off("fx_explosion", cb)
		t.ok(boom_x.size() == 1, "proximity x%d detonated once" % stacks)
		if boom_x.size() == 1:
			trigger_x[stacks] = float(boom_x[0])
		for c: Node in w.get_children():
			if c is Vessel:
				c.queue_free()
		await t.step(2)
	t.gt(float(trigger_x.get(1, 9999.0)), 400.0, "proximity x1 survived past x=400 before fusing")
	t.lt(float(trigger_x.get(2, 9999.0)), float(trigger_x.get(1, 0.0)) - 30.0, "proximity x2 (radius 80) triggers earlier than x1 (radius 40): %.1f vs %.1f" % [float(trigger_x.get(2, 0.0)), float(trigger_x.get(1, 0.0))])
	proj.clear()
	# Friendly / neutral / derelict ships do not trigger the fuse.
	for team_cfg in [[C.TEAM_PLAYER, false, "same team"], [C.TEAM_MERIDIAN, false, "ally"], [C.TEAM_PIRATE, true, "derelict"]]:
		proj.clear()
		H.spawn(w, H.block_design(), Vector2(500, 60), int(team_cfg[0]), {"freeze": true, "derelict": bool(team_cfg[1])})
		await t.step(1)
		proj.fire(H.spec(30.0, 600.0, 3.0, [H.fx("proximity", 1), H.fx("explosive", 1)]), Vector2(-100, 0), Vector2.RIGHT, null, C.TEAM_PLAYER)
		await t.step(120)
		var still_alive: bool = proj.active_count() > 0
		proj.clear()
		t.ok(still_alive, "proximity fuse ignores %s non-targets" % str(team_cfg[2]))
		for c2: Node in w.get_children():
			if c2 is Vessel:
				c2.queue_free()
		await t.step(2)
	await H.free_world(t, w)

# --- nanite: heals 14 per stack, caps at max hp, first part only, never damages ---------------

func _test_nanite(t: TestCtx) -> void:
	var w := H.make_world(t, "ModSem_Nanite")
	var cm := H.add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	var own := H.spawn(w, H.block_design(), Vector2(0, 0), C.TEAM_PLAYER, {"freeze": true})
	var ally := H.spawn(w, H.block_design(), Vector2(0, 400), C.TEAM_MERIDIAN, {"freeze": true})
	var enemy := H.spawn(w, H.block_design(), Vector2(0, 800), C.TEAM_PIRATE, {"freeze": true})
	await t.step(1)
	for cfg in [[own, "own hull"], [ally, "allied hull"]]:
		var v: Vessel = cfg[0]
		var uid: int = v.design.part_at(Vector2i(0, 1))
		var uid2: int = v.design.part_at(Vector2i(1, 1))
		v.hp[uid] = 10.0
		v.hp[uid2] = 10.0
		proj.clear()
		proj.fire(H.spec(50.0, 1500.0, 2.0, [H.fx("nanite", 2)]), v.part_world_pos(uid) + Vector2(-80, 0), Vector2.RIGHT, own, C.TEAM_PLAYER)
		await H.step_until_empty(t, proj, 60)
		t.approx(float(v.hp.get(uid, 0.0)), 38.0, 0.02, "nanite x2 heals 28 on %s" % str(cfg[1]))
		t.approx(float(v.hp.get(uid2, 0.0)), 10.0, 0.001, "nanite stops at the first part hit on %s" % str(cfg[1]))
		t.eq(proj.active_count(), 0, "nanite ends on %s" % str(cfg[1]))
	# Cap at part max hp.
	var full_uid: int = own.design.part_at(Vector2i(0, 0))
	var mx: float = own.part_hp_max(full_uid)
	proj.clear()
	proj.fire(H.spec(50.0, 1500.0, 2.0, [H.fx("nanite", 3)]), own.part_world_pos(full_uid) + Vector2(0, -80), Vector2.DOWN, own, C.TEAM_PLAYER)
	await H.step_until_empty(t, proj, 60)
	t.approx(float(own.hp.get(full_uid, 0.0)), mx, 0.001, "nanite never heals past part max hp")
	# Enemy hull: passes through and is never damaged or healed.
	var enemy_uid: int = enemy.design.part_at(Vector2i(1, 1))
	var ehp: float = float(enemy.hp[enemy_uid])
	proj.clear()
	proj.fire(H.spec(50.0, 1500.0, 1.0, [H.fx("nanite", 1), H.fx("fire", 1), H.fx("emp", 1), H.fx("corrosive", 1), H.fx("siphon", 1), H.fx("chain", 1), H.fx("explosive", 1)]), enemy.part_world_pos(enemy_uid) + Vector2(-100, 0), Vector2.RIGHT, own, C.TEAM_PLAYER)
	await H.step_until_empty(t, proj, 120)
	t.approx(float(enemy.hp.get(enemy_uid, 0.0)), ehp, 0.001, "nanite + every other mod passes through and never harms a hostile ship")
	t.ok(enemy._burns.is_empty(), "nanite + fire does not burn a hostile ship")
	proj.clear()
	await H.free_world(t, w)

# --- nanite + gravity: "repairs and nothing else" -------------------------------------------

func _test_nanite_gravity(t: TestCtx) -> void:
	var w := H.make_world(t, "ModSem_NaniteGravity")
	var cm := H.add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	var own := H.spawn(w, H.block_design(), Vector2(0, 0), C.TEAM_PLAYER, {"freeze": true})
	await t.step(1)
	var uid: int = own.design.part_at(Vector2i(0, 1))
	own.hp[uid] = 10.0
	proj.clear()
	# Nanite x1 + Gravity x3 on a projectile that hits the repaired part: it repairs (14 hp) and
	# ends. Per EffectNanite / Projectiles comments a nanite projectile repairs and nothing else.
	proj.fire(H.spec(50.0, 1200.0, 2.0, [H.fx("nanite", 1), H.fx("gravity", 3)]), own.part_world_pos(uid) + Vector2(-80, 0), Vector2.RIGHT, own, C.TEAM_PLAYER)
	await H.step_until_empty(t, proj, 60)
	t.approx(float(own.hp.get(uid, 0.0)), 24.0, 0.02, "nanite+gravity repairs the hit part")
	var wells_hit: int = proj.wells().size()
	proj.clear()
	await t.step(1)
	# And on expiry without hitting anything.
	proj.fire(H.spec(50.0, 600.0, 0.1, [H.fx("nanite", 1), H.fx("gravity", 1)]), Vector2(600, 600), Vector2.RIGHT, own, C.TEAM_PLAYER)
	await H.step_until_empty(t, proj, 60)
	var wells_expiry: int = proj.wells().size()
	proj.clear()
	t.eq(wells_hit, 0, "nanite + gravity leaves no gravity well when it repairs a friendly part (nanite repairs and nothing else; got %d well(s))" % wells_hit)
	t.eq(wells_expiry, 0, "nanite + gravity leaves no gravity well on expiry (got %d well(s))" % wells_expiry)
	await H.free_world(t, w)

# --- siphon: 8% per stack, conserved (never creates energy/fuel), clamps at 1.0 -----------------

func _test_siphon(t: TestCtx) -> void:
	var w := H.make_world(t, "ModSem_Siphon")
	var cm := H.add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	var shooter := H.spawn(w, _siphon_design(), Vector2(0, 0), C.TEAM_PLAYER, {"freeze": true})
	var target := H.spawn(w, _siphon_design(), Vector2(400, 0), C.TEAM_PIRATE, {"freeze": true})
	await t.step(1)
	var e_cap_s: float = float(shooter.stats.get("battery", 0.0))
	var f_cap_s: float = float(shooter.stats.get("fuel_cap", 0.0))
	# Case 1: target full, shooter empty -> exactly 16% (x2) moves.
	target.energy = float(target.stats.get("battery", 0.0))
	target.fuel = float(target.stats.get("fuel_cap", 0.0))
	shooter.energy = 0.0
	shooter.fuel = 0.0
	var e_t0: float = target.energy
	var f_t0: float = target.fuel
	var e_s0: float = shooter.energy
	var f_s0: float = shooter.fuel
	var uid: int = target.design.part_at(Vector2i(0, 0))
	proj.clear()
	proj.fire(H.spec(1.0, 2000.0, 2.0, [H.fx("siphon", 2)]), target.part_world_pos(uid) + Vector2(-80, 0), Vector2.RIGHT, shooter, C.TEAM_PLAYER)
	await H.step_until_empty(t, proj, 60)
	var target_lost_e: float = e_t0 - target.energy
	var shooter_got_e: float = shooter.energy - e_s0
	var target_lost_f: float = f_t0 - target.fuel
	var shooter_got_f: float = shooter.fuel - f_s0
	t.ok(absf(target_lost_e - 0.16 * e_t0) < 1.5, "siphon x2 drains ~16%% of target energy (drained %.2f of %.1f)" % [target_lost_e, e_t0])
	t.ok(absf(shooter_got_e - target_lost_e) < 1.0, "shooter gains the drained energy (got %.2f, target lost %.2f)" % [shooter_got_e, target_lost_e])
	t.ok(absf(target_lost_f - 0.16 * f_t0) < 0.5, "siphon x2 drains ~16%% of target fuel (drained %.2f of %.1f)" % [target_lost_f, f_t0])
	t.ok(absf(shooter_got_f - target_lost_f) < 0.01, "shooter gains the drained fuel (got %.2f, target lost %.2f)" % [shooter_got_f, target_lost_f])
	t.lt(shooter_got_e, 0.16 * e_t0 + 1.0, "siphon does not create energy out of nothing")
	t.lt(shooter_got_f, 0.16 * f_t0 + 0.01, "siphon does not create fuel out of nothing")
	# Case 2: shooter battery/fuel full -> overflow is discarded, never exceeds cap.
	shooter.energy = e_cap_s
	shooter.fuel = f_cap_s
	target.energy = float(target.stats.get("battery", 0.0))
	target.fuel = float(target.stats.get("fuel_cap", 0.0))
	var e_total0: float = shooter.energy + target.energy
	var f_total0: float = shooter.fuel + target.fuel
	proj.clear()
	proj.fire(H.spec(1.0, 2000.0, 2.0, [H.fx("siphon", 2)]), target.part_world_pos(uid) + Vector2(-80, 0), Vector2.RIGHT, shooter, C.TEAM_PLAYER)
	await H.step_until_empty(t, proj, 60)
	t.ok(shooter.energy <= e_cap_s + 0.001, "siphon never pushes shooter energy above battery cap (%.2f <= %.2f)" % [shooter.energy, e_cap_s])
	t.ok(shooter.fuel <= f_cap_s + 0.001, "siphon never pushes shooter fuel above fuel cap (%.2f <= %.2f)" % [shooter.fuel, f_cap_s])
	t.ok(shooter.energy + target.energy <= e_total0 + 0.01, "full-battery siphon does not create total energy")
	t.ok(shooter.fuel + target.fuel <= f_total0 + 0.01, "full-tank siphon does not create total fuel")
	# Case 3: two stacks is 16%, three direct stacks clamp to 100% (never negative target pools).
	proj.clear()
	target.energy = float(target.stats.get("battery", 0.0))
	target.fuel = float(target.stats.get("fuel_cap", 0.0))
	proj.fire(H.spec(1.0, 2000.0, 2.0, [H.fx("siphon", 13)]), target.part_world_pos(uid) + Vector2(-80, 0), Vector2.RIGHT, shooter, C.TEAM_PLAYER)
	await H.step_until_empty(t, proj, 60)
	t.ok(target.energy >= 0.0 and target.fuel >= 0.0, "siphon frac clamps at 1.0 and never drives target pools negative")
	t.ok(shooter.energy >= 0.0 and shooter.fuel >= 0.0, "shooter pools stay non-negative")
	proj.clear()
	await H.free_world(t, w)

# --- homing: curves toward nearest hostile target, keeps speed -------------------------------

func _siphon_design() -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "BatteryShip"
	d.add_part("cockpit", Vector2i(0, 0))
	d.add_part("battery", Vector2i(1, 0))
	d.add_part("fuel_tank", Vector2i(2, 0))
	d.add_part("hull", Vector2i(3, 0))
	d.add_part("hull", Vector2i(4, 0))
	d.add_part("hull", Vector2i(5, 0))
	return d

func _test_homing(t: TestCtx) -> void:
	var w := H.make_world(t, "ModSem_Homing")
	var cm := H.add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	var target := H.spawn(w, H.block_design(), Vector2(500, 120), C.TEAM_PIRATE, {"freeze": true})
	await t.step(1)
	proj.clear()
	var id: int = proj.fire(H.spec(10.0, 600.0, 2.0, [H.fx("homing", 1)]), Vector2(240, 0), Vector2.RIGHT, null, C.TEAM_PLAYER)
	await t.step(3)
	var vel: Vector2 = proj.projectile_vel(id)
	t.gt(vel.y, 5.0, "homing x1 turns toward the target below")
	t.approx(vel.length(), 600.0, 0.5, "homing keeps projectile speed")
	proj.clear()
	var id3: int = proj.fire(H.spec(10.0, 600.0, 2.0, [H.fx("homing", 3)]), Vector2(240, 0), Vector2.RIGHT, null, C.TEAM_PLAYER)
	await t.step(3)
	var vel3: Vector2 = proj.projectile_vel(id3)
	t.gt(vel3.y, vel.y + 20.0, "homing x3 turns faster than x1 after 3 ticks (%.1f vs %.1f)" % [vel3.y, vel.y])
	proj.clear()
	# Homing does not target friendlies, allies, neutrals, or derelicts.
	var blocked := [
		[C.TEAM_PLAYER, false, "same-team ship"],
		[C.TEAM_MERIDIAN, false, "allied ship"],
		[C.TEAM_NEUTRAL, false, "neutral ship"],
		[C.TEAM_PIRATE, true, "derelict pirate wreck"],
	]
	for cfg: Array in blocked:
		for c: Node in w.get_children():
			if c is Vessel:
				c.queue_free()
		await t.step(2)
		H.spawn(w, H.block_design(), Vector2(500, 120), int(cfg[0]), {"freeze": true, "derelict": bool(cfg[1])})
		await t.step(1)
		proj.clear()
		var hid: int = proj.fire(H.spec(10.0, 600.0, 2.0, [H.fx("homing", 3)]), Vector2(240, 0), Vector2.RIGHT, null, C.TEAM_PLAYER)
		await t.step(10)
		var hv: Vector2 = proj.projectile_vel(hid)
		t.approx(hv.y, 0.0, 0.5, "homing ignores %s (vel.y=%.2f)" % [str(cfg[2]), hv.y])
		proj.clear()
	await H.free_world(t, w)
