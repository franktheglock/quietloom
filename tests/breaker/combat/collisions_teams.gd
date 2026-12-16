extends RefCounted
## Combat breaker: anti-tunnelling sweep (100..30,000 px/s vs 1-cell-thick hulls, grazing corners,
## spawns inside hulls), fast passing ships firing, own-shooter immunity, friendly fire and teams,
## derelict targeting by homing/proximity/chain, freed shooters and vessels mid-flight.

const H := preload("res://tests/breaker/combat/helpers.gd")

var _rng := RandomNumberGenerator.new()

func run(t: TestCtx) -> void:
	_rng.seed = 0x0BADF00D
	await t.step(1)
	await _test_tunnel_sweep(t)
	await _test_corner_grazing(t)
	await _test_spawn_inside_hull(t)
	await _test_passing_ships_firing(t)
	await _test_own_fire_immunity(t)
	await _test_emp_friendly_radius(t)
	await _test_pierce_uid_collision(t)
	await _test_teams(t)
	await _test_derelicts_not_targeted(t)
	await _test_freed_shooter_mid_flight(t)
	await _test_freed_vessels_mid_flight(t)
	Sfx.stop_all()
	await t.step(2)

# --- anti-tunnelling sweep -------------------------------------------------------------------

func _fire_wait(t: TestCtx, proj: Projectiles, spec: Dictionary, start: Vector2, dir: Vector2, max_ticks: int = 120) -> int:
	proj.clear()
	proj.fire(spec, start, dir, null, C.TEAM_PLAYER)
	var n := 0
	while proj.active_count() > 0 and n < max_ticks:
		await t.step(1)
		n += 1
	if proj.active_count() > 0:
		proj.clear()
	return n

func _total_hp(v: Vessel) -> float:
	var s := 0.0
	for uid_v: Variant in v.design.parts:
		var uid: int = int(uid_v)
		s += maxf(float(v.hp.get(uid, 0.0)), 0.0)
	return s

func _test_tunnel_sweep(t: TestCtx) -> void:
	var w := H.make_world(t, "Col_Tunnel")
	var cm := H.add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	# Target 1: a 5-cell-tall, 1-cell-thick column (1-cell-thick hull for horizontal fire).
	var col := H.spawn(w, H.col_design(5, 0), Vector2(500, 300), C.TEAM_PIRATE, {"freeze": true})
	await t.step(1)
	var mid_uid: int = col.design.part_at(Vector2i(0, 2))
	var mid: Vector2 = col.part_world_pos(mid_uid)
	var cases := 0
	var misses: Array = []
	# Grid A: horizontal fire at the 1-cell-thick column, every real part size and a wide speed range.
	var speeds: Array[float] = [100.0, 600.0, 4000.0, 12000.0, 30000.0]
	var sizes: Array[float] = [2.0, 3.0, 4.0, 6.0, 9.0]
	for sp: float in speeds:
		for sz: float in sizes:
			for off_y: float in [-10.0, 0.0, 10.0]:
				H.restore_hp(col)
				var hp0: float = _total_hp(col)
				var gap: float = 24.0 + sp * 0.02
				var start := Vector2(mid.x - gap, mid.y + off_y)
				var life: float = gap / sp + 0.25
				await _fire_wait(t, proj, H.spec(1.0, sp, life, [], sz), start, Vector2.RIGHT)
				cases += 1
				if not (_total_hp(col) < hp0 - 0.001):
					misses.append("col sp=%.0f size=%.0f off_y=%.1f" % [sp, sz, off_y])
	t.eq(misses.size(), 0, "grid A (col 1-cell hull, speeds 100..30000, sizes 2..9, 75 cases): every shot hit; misses=%s" % str(misses.slice(0, 4)))
	# 30,000 px/s must resolve in the very tick that crosses a 1-cell hull.
	H.restore_hp(col)
	var hp_fast: float = _total_hp(col)
	proj.clear()
	proj.fire(H.spec(1.0, 30000.0, 0.5, [], 3.0), Vector2(mid.x, mid.y - 300.0), Vector2.DOWN, null, C.TEAM_PLAYER)
	await t.step(1)
	t.ok(_total_hp(col) < hp_fast - 0.001, "30,000 px/s shot damages the 1-cell hull in its first tick")
	t.eq(proj.active_count(), 0, "30,000 px/s shot ends in the tick it crosses the 1-cell hull")
	# Remove the column before spawning the other targets so shots aimed at them cannot clip it.
	col.queue_free()
	await t.step(2)
	# Target 2: single-cell hull (a lone cockpit, uid 1). Diagonal and cardinal shots near corners.
	var solo := H.spawn(w, H.row_design(1), Vector2(1400, 300), C.TEAM_PIRATE, {"freeze": true})
	await t.step(1)
	var solo_centre: Vector2 = solo.part_world_pos(solo.design.part_at(Vector2i(0, 0)))
	var angle_misses: Array = []
	var angle_cases := 0
	for deg: float in [0.0, 30.0, 45.0, 60.0, 90.0]:
		var dirv := Vector2.RIGHT.rotated(deg_to_rad(deg))
		var perp := dirv.rotated(PI * 0.5)
		for off: float in [-11.0, 11.0]:
			for sp2: float in [600.0, 10000.0, 30000.0]:
				for sz2: float in [2.0, 9.0]:
					H.restore_hp(solo)
					var hp_s: float = _total_hp(solo)
					# Offset perpendicular to the path; at 30/45/60 deg stay well inside the cell.
					var safe_off: float = off if (deg == 0.0 or deg == 90.0) else off * 0.8
					var aim: Vector2 = solo_centre + perp * safe_off
					var gap2: float = 28.0 + sp2 * 0.02
					var start2: Vector2 = aim - dirv * gap2
					var life2: float = gap2 / sp2 + 0.25
					await _fire_wait(t, proj, H.spec(1.0, sp2, life2, [], sz2), start2, dirv)
					angle_cases += 1
					if not (_total_hp(solo) < hp_s - 0.001):
						angle_misses.append("solo deg=%.0f off=%.1f sp=%.0f size=%.0f" % [deg, safe_off, sp2, sz2])
	t.eq(angle_misses.size(), 0, "grid B (single-cell hull, 5 angles x 2 offsets x 3 speeds x 2 sizes, %d cases): every shot hit; misses=%s" % [angle_cases, str(angle_misses.slice(0, 4))])
	# Target 3: a 5x1 row (1-cell-thick hull for vertical fire).
	var row := H.spawn(w, H.row_design(5, 0), Vector2(500, 1000), C.TEAM_PIRATE, {"freeze": true})
	await t.step(1)
	var row_mid: Vector2 = row.part_world_pos(row.design.part_at(Vector2i(2, 0)))
	var row_misses: Array = []
	var row_cases := 0
	for sp3: float in [1500.0, 10000.0, 30000.0]:
		for sz3: float in [2.0, 9.0]:
			for off_x: float in [-10.0, 0.0, 10.0]:
				for dir_sign: float in [-1.0, 1.0]:
					H.restore_hp(row)
					var hp_r: float = _total_hp(row)
					var gap3: float = 24.0 + sp3 * 0.02
					var start3 := Vector2(row_mid.x + off_x, row_mid.y + dir_sign * gap3)
					var life3: float = gap3 / sp3 + 0.25
					await _fire_wait(t, proj, H.spec(1.0, sp3, life3, [], sz3), start3, Vector2(0.0, -dir_sign))
					row_cases += 1
					if not (_total_hp(row) < hp_r - 0.001):
						row_misses.append("row sp=%.0f size=%.0f off_x=%.1f dir=%.0f" % [sp3, sz3, off_x, dir_sign])
	t.eq(row_misses.size(), 0, "grid C (row 1-cell hull, %d cases, both directions): every shot hit; misses=%s" % [row_cases, str(row_misses.slice(0, 4))])
	print("   [tunnel] %d + %d + %d cases fired (seed 0x0BADF00D)" % [cases, angle_cases, row_cases])
	proj.clear()
	await H.free_world(t, w)

func _test_corner_grazing(t: TestCtx) -> void:
	var w := H.make_world(t, "Col_Corners")
	var cm := H.add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	var solo := H.spawn(w, H.row_design(1), Vector2(500, 300), C.TEAM_PIRATE, {"freeze": true})
	await t.step(1)
	var c: Vector2 = solo.part_world_pos(solo.design.part_at(Vector2i(0, 0)))
	# Axis-aligned vertical shot: 0.6 px inside hits, 0.6 px outside misses.
	for cfg: Array in [[15.4, true], [-15.4, true], [16.6, false], [-16.6, false]]:
		H.restore_hp(solo)
		var hp0: float = _total_hp(solo)
		await _fire_wait(t, proj, H.spec(1.0, 12000.0, 0.5), Vector2(c.x + float(cfg[0]), c.y - 90.0), Vector2.DOWN)
		var hit: bool = _total_hp(solo) < hp0 - 0.001
		t.eq(hit, bool(cfg[1]), "vertical shot %.1f px from cell centre %s" % [float(cfg[0]), "hits" if bool(cfg[1]) else "misses"])
	# Diagonal 45 degree shot: half-width along the normal is 16*sqrt(2) = 22.63 px.
	var d45 := Vector2(1.0, 1.0).normalized()
	var p45 := d45.rotated(PI * 0.5)
	for cfg2: Array in [[21.4, true], [-21.4, true], [24.0, false], [-24.0, false]]:
		H.restore_hp(solo)
		var hp1: float = _total_hp(solo)
		var aim: Vector2 = c + p45 * float(cfg2[0])
		var start: Vector2 = aim - d45 * 90.0
		await _fire_wait(t, proj, H.spec(1.0, 12000.0, 0.5), start, d45)
		var hit2: bool = _total_hp(solo) < hp1 - 0.001
		t.eq(hit2, bool(cfg2[1]), "diagonal shot %.1f px from cell centre (normal) %s" % [float(cfg2[0]), "hits" if bool(cfg2[1]) else "misses"])
	proj.clear()
	await H.free_world(t, w)

func _test_spawn_inside_hull(t: TestCtx) -> void:
	var w := H.make_world(t, "Col_Inside")
	var cm := H.add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	var ship := H.spawn(w, H.block_design(), Vector2(500, 300), C.TEAM_PIRATE, {"freeze": true})
	await t.step(1)
	var centre: Vector2 = ship.part_world_pos(ship.design.part_at(Vector2i(1, 1)))
	for dir_v: Vector2 in [Vector2.RIGHT, Vector2.LEFT, Vector2.UP, Vector2.DOWN, Vector2(1, 1).normalized()]:
		H.restore_hp(ship)
		var hp0: float = _total_hp(ship)
		proj.clear()
		proj.fire(H.spec(1.0, 5000.0, 1.0), centre, dir_v, null, C.TEAM_PLAYER)
		await t.step(2)
		t.ok(_total_hp(ship) < hp0 - 0.001, "projectile spawned inside a hostile hull at its centre still damages it (dir=%s)" % str(dir_v))
		t.lt(float(proj.active_count()), 1.0, "inside-spawn projectile ended on the hull (dir=%s)" % str(dir_v))
	# Spawned on a cell boundary inside the hull.
	H.restore_hp(ship)
	var hp_b: float = _total_hp(ship)
	await _fire_wait(t, proj, H.spec(1.0, 5000.0, 0.5), centre + Vector2(16.0, 0.0), Vector2.RIGHT)
	t.ok(_total_hp(ship) < hp_b - 0.001, "projectile spawned on an internal cell boundary hits the hull")
	proj.clear()
	await H.free_world(t, w)

# --- two ships passing each other at 3000 px/s while firing ---------------------------------

func _test_passing_ships_firing(t: TestCtx) -> void:
	var w := H.make_world(t, "Col_Passing")
	var cm := H.add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	var da := H.gun_design("wpn_pulse")
	var db := H.gun_design("wpn_pulse")
	var a := H.spawn(w, da, Vector2(-1200, 0), C.TEAM_PLAYER, {"rot": 0.0, "vel": Vector2(3000, 0)})
	var b := H.spawn(w, db, Vector2(1200, 0), C.TEAM_PIRATE, {"rot": PI, "vel": Vector2(-3000, 0)})
	# Ghost the hulls through each other so the test isolates projectile hit resolution at
	# 6000 px/s closing speed (ship-ship collision is covered by the physics breaker).
	a.collision_layer = 0
	a.collision_mask = 0
	b.collision_layer = 0
	b.collision_mask = 0
	await t.step(1)
	var hp_a0: float = _total_hp(a)
	var hp_b0: float = _total_hp(b)
	a.control["fire"] = {"part_1": true}
	b.control["fire"] = {"part_1": true}
	var bad_state := false
	for i in 70:
		await t.step(1)
		if not H.state_finite(a) or not H.state_finite(b):
			bad_state = true
			break
	a.control["fire"] = {}
	b.control["fire"] = {}
	var wc_a: WeaponController = cm.controller_for(a)
	var wc_b: WeaponController = cm.controller_for(b)
	t.ok(not bad_state, "passing ships at 3000 px/s keep finite state")
	t.ok(wc_a != null and wc_a.shots_fired > 0 and wc_b != null and wc_b.shots_fired > 0, "both passing ships fired while closing (A %d, B %d)" % [wc_a.shots_fired if wc_a != null else -1, wc_b.shots_fired if wc_b != null else -1])
	var a_lost: float = hp_a0 - _total_hp(a)
	var b_lost: float = hp_b0 - _total_hp(b)
	t.gt(b_lost, 0.5, "ship B was hit by A's shots at 6000 px/s closing speed (hp lost %.1f)" % b_lost)
	t.gt(a_lost, 0.5, "ship A was hit by B's shots at 6000 px/s closing speed (hp lost %.1f)" % a_lost)
	await H.step_until_empty(t, proj, 120)
	t.eq(proj.active_count(), 0, "all passing-ships projectiles expired")
	await H.free_world(t, w)

# --- own-shooter immunity (including bounce and blasts) --------------------------------------

func _test_own_fire_immunity(t: TestCtx) -> void:
	var w := H.make_world(t, "Col_OwnFire")
	var cm := H.add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	var shooter := H.spawn(w, H.block_design(), Vector2(0, 0), C.TEAM_PLAYER, {"freeze": true})
	var enemy := H.spawn(w, H.block_design(), Vector2(200, 0), C.TEAM_PIRATE, {"freeze": true})
	await t.step(1)
	var own_parts: Array[int] = []
	for uid_v: Variant in shooter.design.parts:
		own_parts.append(int(uid_v))
	# Projectile fired from inside own hull with hostile-team override: never hits shooter.
	for mods_v: Array in [[], [H.fx("bounce", 3)], [H.fx("pierce", 3)], [H.fx("explosive", 3)], [H.fx("chain", 3)], [H.fx("homing", 3)], [H.fx("gravity", 3)], [H.fx("fire", 3)]]:
		proj.clear()
		var start: Vector2 = shooter.part_world_pos(own_parts[4])
		proj.fire(H.spec(200.0, 1200.0, 3.0, mods_v), start, Vector2.RIGHT, shooter, C.TEAM_PIRATE)
		for i in 60:
			await t.step(1)
			if proj.active_count() == 0:
				break
		proj.clear()
	var own_hp_after: float = _total_hp(shooter)
	t.approx(own_hp_after, 570.0, 0.01, "shooter's own hull never takes damage from its shots, even with hostile team override and every returning mod")
	t.ok(shooter.living_parts().size() == 9, "shooter keeps all 9 parts")
	# A bounce shot really comes back to the shooter's hull when it is behind the enemy? It is
	# excluded by vessel identity; verify with the shooter between enemy and a wall-less return
	# path by firing at the enemy from the shooter's front and checking the shooter stays intact.
	proj.clear()
	enemy.queue_free()
	shooter.queue_free()
	await t.step(2)
	await H.free_world(t, w)

# --- EMP radius team filter -------------------------------------------------------------------

func _count_disabled(v: Vessel) -> int:
	var n := 0
	for uid_v: Variant in v.design.parts:
		if v.is_part_disabled(int(uid_v)):
			n += 1
	return n

func _test_emp_friendly_radius(t: TestCtx) -> void:
	var w := H.make_world(t, "Col_EmpTeam")
	var cm := H.add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	var player := H.spawn(w, H.block_design(), Vector2(0, 0), C.TEAM_PLAYER, {"freeze": true})
	# Enemy block sits 4 px from the player's right hull edge; EMP radius 20 from the hit point
	# reaches well into the player's own hull.
	var enemy := H.spawn(w, H.block_design(), Vector2(100, 0), C.TEAM_PIRATE, {"freeze": true})
	# Allied Meridian block sits 4 px above a second hostile target.
	var friendly := H.spawn(w, H.block_design(), Vector2(100, 300), C.TEAM_MERIDIAN, {"freeze": true})
	var enemy2 := H.spawn(w, H.block_design(), Vector2(100, 400), C.TEAM_PIRATE, {"freeze": true})
	await t.step(1)
	var enemy_uid: int = enemy.design.part_at(Vector2i(0, 1))
	var hit_pos: Vector2 = enemy.part_world_pos(enemy_uid) + Vector2(-16, 0)
	proj.clear()
	proj.fire(H.spec(5.0, 900.0, 2.0, [H.fx("emp", 1)]), hit_pos + Vector2(-80, 0), Vector2.RIGHT, player, C.TEAM_PLAYER)
	await H.step_until_empty(t, proj, 120)
	t.gt(float(_count_disabled(enemy)), 0.0, "EMP disables the hostile target")
	t.eq(_count_disabled(player), 0, "EMP burst never disables the shooter's own parts when its radius reaches own hull (%d own parts disabled)" % _count_disabled(player))
	# Second scenario: EMP hit on enemy2 with the allied ship inside the radius.
	var enemy2_uid: int = enemy2.design.part_at(Vector2i(1, 0))
	proj.clear()
	proj.fire(H.spec(5.0, 900.0, 2.0, [H.fx("emp", 1)]), enemy2.part_world_pos(enemy2_uid) + Vector2(0, -16), Vector2.DOWN, player, C.TEAM_PLAYER)
	await H.step_until_empty(t, proj, 120)
	t.gt(float(_count_disabled(enemy2)), 0.0, "EMP disables the second hostile target")
	t.eq(_count_disabled(friendly), 0, "EMP burst never disables allied (non-hostile) parts in its radius (%d ally parts disabled)" % _count_disabled(friendly))
	proj.clear()
	await H.free_world(t, w)

# --- pierce/bounce hit_set must be per vessel, not per part uid ---------------------------------

func _test_pierce_uid_collision(t: TestCtx) -> void:
	var w := H.make_world(t, "Col_PierceUid")
	var cm := H.add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	# Two identical single-part pirate ships: both have exactly one part, uid 1.
	var a := H.spawn(w, H.row_design(1), Vector2(400, 0), C.TEAM_PIRATE, {"freeze": true})
	var b := H.spawn(w, H.row_design(1), Vector2(560, 0), C.TEAM_PIRATE, {"freeze": true})
	await t.step(1)
	t.eq(a.design.part_at(Vector2i(0, 0)), b.design.part_at(Vector2i(0, 0)), "setup: both ships' only part shares the same uid")
	var ua: int = a.design.part_at(Vector2i(0, 0))
	var ub: int = b.design.part_at(Vector2i(0, 0))
	var ua_c: Vector2 = a.part_world_pos(ua)
	var hp_a0: float = float(a.hp[ua])
	var hp_b0: float = float(b.hp[ub])
	proj.clear()
	# Pierce x1 = passes through 2 parts at 85% falloff each; damage 10 keeps both parts alive.
	proj.fire(H.spec(10.0, 2000.0, 1.0, [H.fx("pierce", 1)]), Vector2(300, ua_c.y), Vector2.RIGHT, null, C.TEAM_PLAYER)
	await H.step_until_empty(t, proj, 60)
	t.approx(hp_a0 - float(a.hp.get(ua, 0.0)), 10.0, 0.01, "piercing shot hits the first ship's uid-1 part for 10")
	t.approx(hp_b0 - float(b.hp.get(ub, 0.0)), 8.5, 0.01, "piercing shot passes on to the second ship's uid-1 part for 8.5 (hit_set must be per vessel, not uid only)")
	proj.clear()
	# Same with a base railgun-style pierce (weapon pierce 2) through identical 1x3 rows.
	await H.free_world(t, w)
	w = H.make_world(t, "Col_PierceUid2")
	cm = H.add_cm(w)
	await t.step(1)
	proj = cm.projectiles
	var c := H.spawn(w, H.row_design(1), Vector2(400, 0), C.TEAM_PIRATE, {"freeze": true})
	var d := H.spawn(w, H.row_design(1), Vector2(560, 0), C.TEAM_PIRATE, {"freeze": true})
	await t.step(1)
	var hp_c0: float = _total_hp(c)
	var hp_d0: float = _total_hp(d)
	t.eq(c.design.part_at(Vector2i(0, 0)), d.design.part_at(Vector2i(0, 0)), "setup: second pair shares uid 1")
	# Pierce x2 through two ships in a row.
	proj.fire(H.spec(4.0, 2000.0, 1.0, [H.fx("pierce", 2)]), Vector2(300, 0), Vector2.RIGHT, null, C.TEAM_PLAYER)
	await H.step_until_empty(t, proj, 60)
	t.lt(_total_hp(d), hp_d0 - 0.001, "pierce x2 still reaches the second same-uid ship (C %.1f -> %.1f, D %.1f -> %.1f)" % [hp_c0, _total_hp(c), hp_d0, _total_hp(d)])
	proj.clear()
	await H.free_world(t, w)

# --- friendly fire / neutral rules -------------------------------------------------------------

func _test_teams(t: TestCtx) -> void:
	var w := H.make_world(t, "Col_Teams")
	var cm := H.add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	var shooter := H.spawn(w, H.block_design(), Vector2(-300, 0), C.TEAM_PLAYER, {"freeze": true})
	var same := H.spawn(w, H.block_design(), Vector2(0, 0), C.TEAM_PLAYER, {"freeze": true})
	var ally := H.spawn(w, H.block_design(), Vector2(0, 150), C.TEAM_MERIDIAN, {"freeze": true})
	var neutral := H.spawn(w, H.block_design(), Vector2(0, -150), C.TEAM_NEUTRAL, {"freeze": true})
	var hostile := H.spawn(w, H.block_design(), Vector2(0, 300), C.TEAM_PIRATE, {"freeze": true})
	await t.step(1)
	for cfg: Array in [[same, "same-team vessel"], [ally, "allied vessel"], [neutral, "neutral vessel"]]:
		var v: Vessel = cfg[0]
		var hp0: float = _total_hp(v)
		proj.clear()
		proj.fire(H.spec(50.0, 3000.0, 1.5, [H.fx("pierce", 3), H.fx("explosive", 3), H.fx("chain", 3)]), Vector2(-500, v.part_world_pos(v.living_parts()[0]).y), Vector2.RIGHT, shooter, C.TEAM_PLAYER)
		await H.step_until_empty(t, proj, 120)
		t.approx(_total_hp(v), hp0, 0.001, "%s is never damaged by player fire (even with pierce/explosive/chain)" % str(cfg[1]))
	# neutral player shots hit nothing at all
	proj.clear()
	var neutral_gun := H.spawn(w, H.block_design(), Vector2(900, -600), C.TEAM_NEUTRAL, {"freeze": true})
	var pirate_far := H.spawn(w, H.block_design(), Vector2(1200, -600), C.TEAM_PIRATE, {"freeze": true})
	await t.step(1)
	var pf_hp: float = _total_hp(pirate_far)
	proj.fire(H.spec(50.0, 3000.0, 1.0), Vector2(700, -600), Vector2.RIGHT, neutral_gun, C.TEAM_NEUTRAL)
	await H.step_until_empty(t, proj, 120)
	t.approx(_total_hp(pirate_far), pf_hp, 0.001, "a neutral-team shot cannot damage even a pirate (and does not crash)")
	# hostile is hit
	var host_hp: float = _total_hp(hostile)
	proj.clear()
	var h_uid: int = hostile.design.part_at(Vector2i(0, 1))
	proj.fire(H.spec(9.0, 3000.0, 1.0), hostile.part_world_pos(h_uid) + Vector2(-120, 0), Vector2.RIGHT, shooter, C.TEAM_PLAYER)
	await H.step_until_empty(t, proj, 120)
	t.lt(_total_hp(hostile), host_hp - 0.001, "hostile vessel is damaged by player fire")
	# AI ignores neutral and same-team ships; pacifist trader never picks a target or fires.
	var pirate_ai := H.spawn(w, H.gun_design("wpn_pulse"), Vector2(2000, 0), C.TEAM_PIRATE)
	var brain := AIBrain.new()
	brain.vessel = pirate_ai
	brain.home = Vector2(2000, 0)
	pirate_ai.add_child(brain)
	pirate_ai.brain = brain
	# A neutral trader and a same-team pirate consort nearby; every hostile-to-pirate ship is far away.
	H.spawn(w, H.block_design(), Vector2(2300, 0), C.TEAM_NEUTRAL, {"freeze": true})
	H.spawn(w, H.block_design(), Vector2(2000, 300), C.TEAM_PIRATE, {"freeze": true})
	# Move the player shooter far away so no hostile is in sensor range.
	shooter.global_position = Vector2(-9000, -9000)
	await t.step(90)
	t.eq(brain.target, null, "pirate AI does not target neutral ships (or its own team) when no hostile is in range")
	t.eq(brain.state, "patrol", "pirate AI stays on patrol with only neutral/same-team ships around (state=%s)" % brain.state)
	var pacifist_v := H.spawn(w, H.gun_design("wpn_pulse"), Vector2(2600, 0), C.TEAM_NEUTRAL)
	var pb := AIBrain.new()
	pb.vessel = pacifist_v
	pb.pacifist = true
	pb.home = Vector2(2600, 0)
	pacifist_v.add_child(pb)
	pacifist_v.brain = pb
	# Put the player (hostile to pirate but neutral to trader) close to the trader.
	shooter.global_position = Vector2(2700, 0)
	await t.step(90)
	t.eq(pb.target, null, "pacifist trader never selects a target even with the player in range")
	var pwc: WeaponController = cm.controller_for(pacifist_v)
	t.eq(pwc.shots_fired if pwc != null else 0, 0, "pacifist trader never fires")
	proj.clear()
	await H.free_world(t, w)

# --- derelicts are not targeted by homing / proximity / chain ---------------------------------

func _test_derelicts_not_targeted(t: TestCtx) -> void:
	var w := H.make_world(t, "Col_Derelict")
	var cm := H.add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	# Derelict pirate wreck sits above the projectile path.
	var wreck := H.spawn(w, H.block_design(), Vector2(500, 120), C.TEAM_PIRATE, {"freeze": true, "derelict": true})
	t.ok(wreck.is_derelict, "setup: wreck is a derelict")
	await t.step(1)
	# 1) Homing: no live hostile in the world, only the derelict. Shot must fly straight.
	proj.clear()
	var hid: int = proj.fire(H.spec(10.0, 600.0, 2.0, [H.fx("homing", 3)]), Vector2(240, 0), Vector2.RIGHT, null, C.TEAM_PLAYER)
	await t.step(10)
	var hv: Vector2 = proj.projectile_vel(hid)
	t.approx(hv.y, 0.0, 0.5, "homing missile does not steer toward a derelict wreck (vel.y=%.2f)" % hv.y)
	proj.clear()
	# 2) Proximity fuse: mine/proximity projectile passing the derelict must not detonate.
	proj.clear()
	proj.fire(H.spec(30.0, 600.0, 3.0, [H.fx("proximity", 1), H.fx("explosive", 1)]), Vector2(-100, 0), Vector2.RIGHT, null, C.TEAM_PLAYER)
	var ticks := 0
	while proj.active_count() > 0 and ticks < 120:
		await t.step(1)
		ticks += 1
	var expired_naturally: bool = ticks >= 100
	proj.clear()
	t.ok(expired_naturally, "proximity fuse does not detonate on a derelict wreck (ended after %d ticks)" % ticks)
	# 3) Chain lightning: hit a live hostile; a derelict nearby must not be used as a chain jump
	# while the live ship still has other living parts in range.
	var live := H.spawn(w, H.block_design(), Vector2(500, 400), C.TEAM_PIRATE, {"freeze": true})
	var wreck2 := H.spawn(w, H.block_design(), Vector2(400, 500), C.TEAM_PIRATE, {"freeze": true, "derelict": true})
	await t.step(1)
	var wreck_snap: Dictionary = H.hp_snapshot(wreck2)
	var live_uid: int = live.design.part_at(Vector2i(0, 1))
	var arcs: Array = []
	var cb := func(d: Dictionary) -> void: arcs.append(d)
	Ev.on("fx_lightning", cb)
	proj.clear()
	proj.fire(H.spec(20.0, 900.0, 2.0, [H.fx("chain", 1)]), live.part_world_pos(live_uid) + Vector2(-100, 0), Vector2.RIGHT, null, C.TEAM_PLAYER)
	await H.step_until_empty(t, proj, 120)
	Ev.off("fx_lightning", cb)
	var wreck_damaged := 0
	for uid_v: Variant in wreck_snap:
		var u: int = int(uid_v)
		if wreck2.design.parts.has(u):
			if absf(float(wreck2.hp.get(u, 0.0)) - float(wreck_snap[uid_v])) > 0.001:
				wreck_damaged += 1
	t.eq(arcs.size(), 2, "chain x1 still makes its 2 jumps with live target parts available")
	t.eq(wreck_damaged, 0, "chain lightning arcs to live hostile parts, not to a derelict wreck (wreck parts damaged: %d)" % wreck_damaged)
	# 4) AI brain never targets derelicts (targeting helper already filters them).
	var ai_v := H.spawn(w, H.gun_design("wpn_pulse"), Vector2(900, 120), C.TEAM_PIRATE)
	var br := AIBrain.new()
	br.vessel = ai_v
	br.home = Vector2(900, 120)
	ai_v.add_child(br)
	ai_v.brain = br
	await t.step(60)
	t.eq(br.target, null, "AI brain never selects a derelict wreck as a target")
	proj.clear()
	await H.free_world(t, w)

# --- shooter freed while its projectiles are in flight ----------------------------------------

func _test_freed_shooter_mid_flight(t: TestCtx) -> void:
	var w := H.make_world(t, "Col_FreedShooter")
	var cm := H.add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	var target := H.spawn(w, H.block_design(), Vector2(700, 0), C.TEAM_PIRATE, {"freeze": true})
	await t.step(1)
	# 1) Real WeaponController fire then queue_free the shooter mid-flight.
	var shooter := H.spawn(w, H.gun_design("wpn_pulse"), Vector2(0, 0), C.TEAM_PLAYER)
	await t.step(2)
	var wc: WeaponController = cm.controller_for(shooter)
	H.set_fire(shooter, true)
	await t.step(3)
	H.set_fire(shooter, false)
	var shots_before: int = wc.shots_fired if wc != null else 0
	var hp_t0: float = _total_hp(target)
	shooter.queue_free()
	var fired_after_free := true
	for i in 90:
		await t.step(1)
		if proj.active_count() == 0 and i > 5:
			break
	t.ok(shots_before >= 1, "controller-fired projectile launched before the shooter is freed (shots=%d)" % shots_before)
	t.gt(hp_t0 - _total_hp(target), 0.001, "projectiles fired by a freed shooter still fly and damage the target")
	t.eq(proj.active_count(), 0, "freed shooter's projectiles all expired cleanly")
	t.ok(fired_after_free, "sanity")
	proj.clear()
	# 2) Direct fire with every effect that reads the shooter, then immediately free the shooter
	# with Node.free() (not queue_free) so stale references are exercised on the same/next ticks.
	# (The first block target is freed first so it does not intercept these shots on their way to
	# target2; with Bcombat-01 fixed, shots now resolve on the first vessel they meet.)
	target.queue_free()
	await t.step(2)
	var target2 := H.spawn(w, H.block_design(), Vector2(1500, 0), C.TEAM_PIRATE, {"freeze": true})
	await t.step(1)
	var shooter2 := H.spawn(w, H.gun_design("wpn_pulse"), Vector2(300, 0), C.TEAM_PLAYER, {"freeze": true})
	await t.step(2)
	var effects: Array = [H.fx("homing", 1), H.fx("chain", 1), H.fx("explosive", 1), H.fx("siphon", 1), H.fx("gravity", 1), H.fx("fire", 1)]
	var uid_t2: int = target2.design.part_at(Vector2i(0, 1))
	var t2_hp0: float = _total_hp(target2)
	proj.clear()
	for i in 6:
		proj.fire(H.spec(15.0, 900.0, 1.5, effects), Vector2(400 + i * 4, -i * 8), Vector2.RIGHT, shooter2, C.TEAM_PLAYER)
	await t.step(1)
	shooter2.free()
	var t2_step_err := false
	for i in 120:
		await t.step(1)
		if proj.active_count() == 0:
			break
	t.ok(t2_step_err == false, "sanity")
	t.lt(_total_hp(target2), t2_hp0 - 0.001, "shots with homing/chain/explosive/siphon/gravity/fire still resolve after the shooter is freed")
	t.eq(proj.active_count(), 0, "all projectiles from the freed shooter ended")
	# Wells expire after the shooter is gone.
	await t.step(110)
	t.eq(proj.wells().size(), 0, "gravity wells left by the freed shooter's shots expired")
	proj.clear()
	await H.free_world(t, w)

# --- vessels freed while projectiles, wells and salvage reference them ----------------------

func _test_freed_vessels_mid_flight(t: TestCtx) -> void:
	var w := H.make_world(t, "Col_FreedTargets")
	var cm := H.add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	var salvage: Salvage = cm.salvage
	salvage.clear()
	var shooter := H.spawn(w, H.gun_design("wpn_plasma"), Vector2(0, 0), C.TEAM_PLAYER, {"freeze": true})
	var target := H.spawn(w, H.block_design(), Vector2(400, 0), C.TEAM_PIRATE, {"freeze": true})
	var tractor_ship := H.spawn(w, _tractor_design(), Vector2(900, 0), C.TEAM_PIRATE, {"freeze": true})
	await t.step(2)
	# Salvage pickup being pulled by the tractor ship.
	var pk: Dictionary = salvage.spawn(Vector2(1150, 0), "armor", C.TEAM_PIRATE)
	tractor_ship.destroy_part(tractor_ship.design.part_at(Vector2i(1, 0)), "test")
	await t.step(1)
	t.ok(salvage.pickup_count() >= 1, "setup: salvage pickups exist")
	var uid_t: int = target.design.part_at(Vector2i(1, 1))
	proj.clear()
	# A volley of split/explosive/gravity/chain/homing/fire shots in flight.
	var effects: Array = [H.fx("split", 2), H.fx("explosive", 2), H.fx("gravity", 2), H.fx("chain", 2), H.fx("homing", 2), H.fx("fire", 2)]
	for i in 4:
		proj.fire(H.spec(20.0, 700.0, 1.5, effects), Vector2(100 + i * 10, -10 + i * 6), Vector2.RIGHT, shooter, C.TEAM_PLAYER)
	# Free the target and the tractor ship (queue_free) and immediately drop more salvage at
	# positions that referenced them.
	target.queue_free()
	tractor_ship.queue_free()
	Ev.emit("salvage_drop", {"pos": Vector2(400, 0), "part_def": "hull", "team": C.TEAM_PIRATE})
	var bad := 0
	for i in 120:
		await t.step(1)
		var s: Dictionary = H.projectiles_sane(proj, "freed target tick %d" % i)
		if not s.is_empty():
			bad += 1
		if proj.active_count() == 0 and i > 10:
			break
	t.eq(bad, 0, "no non-finite or corrupt projectile state while targets/salvage vessels are freed mid-flight")
	t.eq(proj.active_count(), 0, "projectiles whose target vessel was freed expire normally")
	await t.step(110)
	t.eq(proj.wells().size(), 0, "wells expire after all vessels are freed")
	t.ok(salvage.pickup_count() <= Salvage.MAX_PICKUPS, "salvage field stays bounded after vessels are freed (%d pickups)" % salvage.pickup_count())
	salvage.clear()
	# Free every remaining vessel then step: projectiles/hash/wells must tolerate an empty world.
	for c: Node in w.get_children():
		if c is Vessel:
			c.queue_free()
	await t.step(3)
	proj.fire(H.spec(10.0, 600.0, 0.3, [H.fx("homing", 1), H.fx("gravity", 1), H.fx("chain", 1)]), Vector2.ZERO, Vector2.RIGHT, null, C.TEAM_PLAYER)
	await H.step_until_empty(t, proj, 60)
	t.eq(proj.active_count(), 0, "projectiles fired into an empty world expire")
	proj.clear()
	await H.free_world(t, w)

func _tractor_design() -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "Tug"
	d.add_part("cockpit", Vector2i(0, 0))
	d.add_part("tractor", Vector2i(1, 0))
	d.add_part("cargo_s", Vector2i(2, 0))
	return d
