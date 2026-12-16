extends RefCounted
## Combat breaker: absurd weapon/mod builds. Every mod at max stacks on every weapon, 15 mods on
## one weapon, 50-weapon split x3 ship, edge weapon specs (zero/negative rate/speed/life, huge
## pellets, huge rate), combo storms, mines with homing/gravity, torpedo swarms, nanite weapons,
## gravity-well count/cost, pool-full and split-budget invariants.

const H := preload("res://tests/breaker/combat/helpers.gd")

const ALL_WEAPON_PARTS: Array[String] = [
	"wpn_pulse", "wpn_autocannon", "wpn_scatter", "wpn_railgun", "wpn_missile",
	"wpn_plasma", "wpn_arc", "wpn_beam", "wpn_mine", "wpn_torpedo",
]

var _rng := RandomNumberGenerator.new()

func run(t: TestCtx) -> void:
	_rng.seed = 0x0AB5D0E1
	await t.step(1)
	await _test_all_mods_each_weapon(t)
	await _test_combo_storm_real(t)
	await _test_fifty_weapons_split(t)
	await _test_edge_weapons(t)
	await _test_nonfinite_robustness(t)
	await _test_wells_unbounded(t)
	await _test_explosion_edge_sampling(t)
	await _test_mines_homing_gravity(t)
	await _test_torpedo_swarm(t)
	await _test_nanite_controller(t)
	await _test_pool_full_split(t)
	Sfx.stop_all()
	await t.step(2)

# --- helpers -----------------------------------------------------------------------------------

func _cluster(w: Node) -> Array[Vessel]:
	var out: Array[Vessel] = []
	out.append(H.spawn(w, H.block_design(), Vector2(350, 0), C.TEAM_PIRATE, {"freeze": true}))
	out.append(H.spawn(w, H.block_design(), Vector2(350, 170), C.TEAM_PIRATE, {"freeze": true}))
	out.append(H.spawn(w, H.block_design(), Vector2(350, -170), C.TEAM_PIRATE, {"freeze": true}))
	out.append(H.spawn(w, H.block_design(), Vector2(140, 170), C.TEAM_MERIDIAN, {"freeze": true}))
	out.append(H.spawn(w, H.block_design(), Vector2(140, -170), C.TEAM_NEUTRAL, {"freeze": true}))
	return out

func _free_vessels(t: TestCtx, w: Node, keep: Vessel = null) -> void:
	for c: Node in w.get_children():
		if c is Vessel and c != keep:
			c.queue_free()
	await t.step(2)

## Support parts sit behind the weapon so its muzzle is on the outer right hull edge
## (a nanite projectile launched from behind another part would hit its own hull first).
func _front_weapon_design(part: String, mods: Array) -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "FrontGun"
	var w_uid: int = d.add_part(part, Vector2i(4, 0), 0)
	d.parts[w_uid]["key"] = "part_1"
	if not mods.is_empty():
		d.parts[w_uid]["mods"] = mods.duplicate(true)
	d.add_part("battery", Vector2i(3, 0), 0)
	d.add_part("reactor_s", Vector2i(2, 0), 0)
	d.add_part("radiator", Vector2i(1, 0), 0)
	d.add_part("cargo_s", Vector2i(0, 0), 0)
	d.add_part("cockpit", Vector2i(3, 1), 0)
	return d

func _ammo_for(part: String) -> String:
	match part:
		"wpn_autocannon", "wpn_scatter":
			return "ammo_rounds"
		"wpn_railgun":
			return "ammo_slugs"
		"wpn_missile":
			return "ammo_missiles"
		"wpn_mine":
			return "ammo_mines"
		"wpn_torpedo":
			return "ammo_torpedoes"
	return ""

# --- every weapon with all 15 mods at max stacks -----------------------------------------------

func _test_all_mods_each_weapon(t: TestCtx) -> void:
	var w := H.make_world(t, "Proj_AllMods")
	var cm := H.add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	proj.clear()
	var mods: Array = H.all_mods_entries(true)
	t.eq(mods.size(), 15, "all 15 mods at max stacks")
	var all_invariants_ok := true
	var summary: Array = []
	for part: String in ALL_WEAPON_PARTS:
		await _free_vessels(t, w)
		proj.clear()
		cm.salvage.clear()
		var d := _front_weapon_design(part, mods)
		var shooter := H.spawn(w, d, Vector2(-250, 0), C.TEAM_PLAYER, {"freeze": true})
		var cluster := _cluster(w)
		await t.step(2)
		var wc: WeaponController = cm.controller_for(shooter)
		var ammo_id: String = _ammo_for(part)
		if ammo_id != "":
			# Cargo capacity is 24; give enough for the short burst only.
			shooter.add_cargo(ammo_id, 12)
		H.set_fire(shooter, true)
		var max_live := 0
		var max_wells := 0
		var bad_s := ""
		for i in 90:
			await t.step(1)
			max_live = maxi(max_live, proj.active_count())
			max_wells = maxi(max_wells, proj.wells().size())
			if i % 5 == 0:
				var s: Dictionary = H.projectiles_sane(proj, "%s all-mods tick %d" % [part, i])
				if not s.is_empty():
					bad_s = str(s)
					break
		H.set_fire(shooter, false)
		# Drain a little, then clear remaining projectiles so no new wells appear; wells must expire.
		for i in 60:
			await t.step(1)
			max_live = maxi(max_live, proj.active_count())
			max_wells = maxi(max_wells, proj.wells().size())
			if i % 10 == 0:
				var s2: Dictionary = H.projectiles_sane(proj, "%s all-mods drain tick %d" % [part, i])
				if not s2.is_empty():
					bad_s = str(s2)
					break
		proj.clear()
		await t.step(110)
		var vessels_ok := true
		for v: Vessel in cluster:
			if is_instance_valid(v) and not H.state_finite(v):
				vessels_ok = false
		if is_instance_valid(shooter) and not H.state_finite(shooter):
			vessels_ok = false
		var wells_left: int = proj.wells().size()
		var shots: int = wc.shots_fired if wc != null else -1
		var ok_case: bool = bad_s == "" and vessels_ok and shots >= 1 and max_live <= Projectiles.CAPACITY and wells_left == 0 and max_wells <= 512
		if not ok_case:
			all_invariants_ok = false
			t.ok(false, "%s with all 15 mods at max violated invariants: shots=%d bad=%s vessels_finite=%s max_live=%d max_wells=%d wells_left=%d" % [part, shots, bad_s, str(vessels_ok), max_live, max_wells, wells_left])
		summary.append("%s:shots=%d,live=%d,wells=%d" % [part, shots, max_live, max_wells])
	t.ok(all_invariants_ok, "all 10 weapons x 15 max-stack mods: bounded projectiles/wells, finite state, shots fired, wells expire (%s)" % ", ".join(summary))
	proj.clear()
	cm.salvage.clear()
	await H.free_world(t, w)

# --- combo storm with real damage (all mods except nanite) -------------------------------------

func _test_combo_storm_real(t: TestCtx) -> void:
	var w := H.make_world(t, "Proj_ComboStorm")
	var cm := H.add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	proj.clear()
	var mods: Array = []
	for m_v: Variant in H.all_mods_entries(true):
		var m: Dictionary = m_v
		if str(m["id"]) == "nanite":
			continue
		mods.append(m)
	t.eq(mods.size(), 14, "14 mods (all except nanite) for the combo storm")
	for part: String in ["wpn_plasma", "wpn_torpedo", "wpn_mine", "wpn_scatter"]:
		await _free_vessels(t, w)
		proj.clear()
		cm.salvage.clear()
		var d := _front_weapon_design(part, mods)
		var shooter := H.spawn(w, d, Vector2(-250, 0), C.TEAM_PLAYER, {"freeze": true})
		_cluster(w)
		await t.step(2)
		var wc: WeaponController = cm.controller_for(shooter)
		var ammo_id: String = _ammo_for(part)
		if ammo_id != "":
			shooter.add_cargo(ammo_id, 12)
		H.set_fire(shooter, true)
		var bad := ""
		var max_live := 0
		for i in 80:
			await t.step(1)
			max_live = maxi(max_live, proj.active_count())
			if i % 4 == 0:
				var s: Dictionary = H.projectiles_sane(proj, "%s combo tick %d" % [part, i])
				if not s.is_empty():
					bad = str(s)
					break
		H.set_fire(shooter, false)
		# Let short-lived effects finish; mines/torpedoes may still fly, so clear before draining wells.
		proj.clear()
		await t.step(110)
		var finite_ok := true
		var vessels_alive := 0
		for c: Node in w.get_children():
			if c is Vessel:
				vessels_alive += 1
				if not H.state_finite(c as Vessel):
					finite_ok = false
		t.ok(bad == "" and finite_ok, "%s + 14 mods combo: finite state throughout (bad=%s finite=%s max_live=%d)" % [part, bad, str(finite_ok), max_live])
		t.ok(max_live <= Projectiles.CAPACITY, "%s combo respects projectile cap (max %d)" % [part, max_live])
		t.eq(proj.wells().size(), 0, "%s combo: gravity wells expired after projectiles cleared (%d left)" % [part, proj.wells().size()])
		t.gt(float(wc.shots_fired), 0.0, "%s combo weapon fired at least one shot" % part)
		t.ok(vessels_alive >= 1, "%s combo storm left at least one vessel (destroyed ships freed cleanly)" % part)
	proj.clear()
	cm.salvage.clear()
	await H.free_world(t, w)

# --- 50 weapons on one ship with split x3 -------------------------------------------------------

func _fifty_weapon_design(mods: Array) -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "FiftyGuns"
	# 5 rows x 10 pulse weapons = 50 weapons, all bound to part_1.
	for y in 5:
		for x in 10:
			var uid: int = d.add_part("wpn_pulse", Vector2i(x, y), 0)
			d.parts[uid]["key"] = "part_1"
			d.parts[uid]["mods"] = mods.duplicate(true)
	# Support rows: 24 reactors (960 power/s), 21 radiators (840 cap, 252 diss/s), core, battery.
	for x in 10:
		d.add_part("reactor_s", Vector2i(x, 5), 0)
	for x in 10:
		d.add_part("reactor_s", Vector2i(x, 6), 0)
	for x in 4:
		d.add_part("reactor_s", Vector2i(x, 7), 0)
	for x in [10, 11]:
		d.add_part("radiator", Vector2i(x, 5), 0)
		d.add_part("radiator", Vector2i(x, 6), 0)
	for x in range(4, 12):
		d.add_part("radiator", Vector2i(x, 7), 0)
	d.add_part("cockpit", Vector2i(0, 8), 0)
	d.add_part("battery", Vector2i(1, 8), 0)
	d.add_part("cargo_s", Vector2i(2, 8), 0)
	for x in range(3, 12):
		d.add_part("radiator", Vector2i(x, 8), 0)
	return d

func _test_fifty_weapons_split(t: TestCtx) -> void:
	var w := H.make_world(t, "Proj_Fifty")
	var cm := H.add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	proj.clear()
	var d := _fifty_weapon_design([{"id": "split", "n": 3}])
	# Not frozen: the vessel must integrate every tick for reactor power and heat dissipation.
	var shooter := H.spawn(w, d, Vector2.ZERO, C.TEAM_PLAYER)
	await t.step(2)
	var wc: WeaponController = cm.controller_for(shooter)
	t.eq(wc.weapon_count(), 50, "50-weapon ship registers all 50 weapons")
	H.set_fire(shooter, true)
	var max_live := 0
	var bad := ""
	var t0 := Time.get_ticks_usec()
	var ticks := 120
	for i in ticks:
		await t.step(1)
		max_live = maxi(max_live, proj.active_count())
		if i % 10 == 0:
			var s: Dictionary = H.projectiles_sane(proj, "50weapons tick %d" % i)
			if not s.is_empty():
				bad = str(s)
				break
	var elapsed_ms := float(Time.get_ticks_usec() - t0) / 1000.0
	H.set_fire(shooter, false)
	t.eq(bad, "", "50 weapons split x3: no non-finite/corrupt projectile state (bad=%s)" % bad)
	t.ok(max_live <= Projectiles.CAPACITY, "50 weapons split x3: live projectiles never exceed the cap (max %d)" % max_live)
	t.gt(float(max_live), 500.0, "50 weapons split x3 really flooded the screen with split projectiles (max live %d)" % max_live)
	t.eq(wc.shots_fired % 50, 0, "all 50 weapons fire in lockstep (shots=%d)" % wc.shots_fired)
	t.gt(float(wc.shots_fired), 249.0, "50 weapons each fired several times in 2 s (total shots %d)" % wc.shots_fired)
	t.ok(H.state_finite(shooter), "shooter state stays finite with 50 split weapons")
	# Release: every split child has the pulse's 1.1 s life; all must expire within ~70 ticks.
	await t.step(75)
	t.eq(proj.active_count(), 0, "all split projectiles from 50 weapons expired after release (%d left)" % proj.active_count())
	t.eq(proj.wells().size(), 0, "no wells left by 50 split pulse weapons")
	print("   [perf] 50 weapons split x3: %d ticks in %.0f ms (%.2f ms/tick), max live %d, shots %d" % [ticks, elapsed_ms, elapsed_ms / float(ticks), max_live, wc.shots_fired])
	proj.clear()
	await H.free_world(t, w)

# --- edge weapon specs via controller internals / direct fire ---------------------------------

func _edge_def(base_id: String, over: Dictionary) -> Dictionary:
	var def: Dictionary = (DB.weapons[base_id] as Dictionary).duplicate(true)
	def["ammo"] = null
	def["energy_per_shot"] = 0.0
	def["heat_per_shot"] = 0.0
	def["recoil"] = 0.0
	for k_v: Variant in over:
		def[k_v] = over[k_v]
	return def

func _run_edge_case(t: TestCtx, proj: Projectiles, wc: WeaponController, v: Vessel, def: Dictionary, label: String, hold: int, settle: int) -> Dictionary:
	H.set_fire(v, false)
	await t.step(2)
	proj.clear()
	wc.weapons[0]["def"] = def
	wc.weapons[0]["cooldown"] = 0.0
	await t.step(1)
	var shots0: int = wc.shots_fired
	H.set_fire(v, true)
	var max_live := 0
	var bad := ""
	for i in hold:
		await t.step(1)
		max_live = maxi(max_live, proj.active_count())
		if i % 5 == 0:
			var s: Dictionary = H.projectiles_sane(proj, "%s hold tick %d" % [label, i])
			if not s.is_empty():
				bad = str(s)
				break
	H.set_fire(v, false)
	var after_release_live: int = proj.active_count()
	for i in settle:
		await t.step(1)
		max_live = maxi(max_live, proj.active_count())
		if proj.active_count() == 0:
			break
	var out := {
		"shots": wc.shots_fired - shots0,
		"max_live": max_live,
		"live_after": proj.active_count(),
		"after_release_live": after_release_live,
		"bad": bad,
		"finite": H.state_finite(v),
	}
	return out

func _test_edge_weapons(t: TestCtx) -> void:
	var w := H.make_world(t, "Proj_Edges")
	var cm := H.add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	proj.clear()
	var v := H.spawn(w, H.gun_design("wpn_pulse", {"freeze": false}), Vector2.ZERO, C.TEAM_PLAYER, {"freeze": true})
	await t.step(2)
	var wc: WeaponController = cm.controller_for(v)
	# Zero and negative rate: never fires, cooldown stays 0, no CPU spin.
	var r0: Dictionary = await _run_edge_case(t, proj, wc, v, _edge_def("pulse", {"rate": 0.0}), "rate=0", 40, 5)
	t.eq(int(r0["shots"]), 0, "rate=0 weapon never fires")
	t.ok(bool(r0["finite"]), "rate=0 weapon leaves vessel state finite")
	var rn: Dictionary = await _run_edge_case(t, proj, wc, v, _edge_def("pulse", {"rate": -3.0}), "rate=-3", 40, 5)
	t.eq(int(rn["shots"]), 0, "negative-rate weapon never fires")
	# Zero / negative speed: projectiles sit at the muzzle and expire after life; bounded count.
	var s0: Dictionary = await _run_edge_case(t, proj, wc, v, _edge_def("pulse", {"rate": 30.0, "speed": 0.0, "life": 0.1}), "speed=0", 30, 20)
	t.gt(float(s0["shots"]), 0.0, "speed=0 weapon still fires projectiles")
	t.eq(int(s0["live_after"]), 0, "speed=0 projectiles all expire after their life (max live %d, bad=%s)" % [int(s0["max_live"]), str(s0["bad"])])
	t.ok(int(s0["max_live"]) <= 4, "speed=0 weapon holds at most rate*life projectiles (max live %d)" % int(s0["max_live"]))
	t.eq(str(s0["bad"]), "", "speed=0 projectiles stay finite")
	var sn: Dictionary = await _run_edge_case(t, proj, wc, v, _edge_def("pulse", {"rate": 10.0, "speed": -800.0, "life": 0.15}), "speed=-800", 30, 20)
	t.gt(float(sn["shots"]), 0.0, "negative-speed weapon still fires projectiles (backwards)")
	t.eq(int(sn["live_after"]), 0, "negative-speed projectiles expire normally (live after=%d)" % int(sn["live_after"]))
	t.eq(str(sn["bad"]), "", "negative-speed projectiles stay finite")
	# Zero / negative life: fired projectiles end on their very next simulation tick.
	var l0: Dictionary = await _run_edge_case(t, proj, wc, v, _edge_def("pulse", {"rate": 10.0, "speed": 800.0, "life": 0.0}), "life=0", 30, 5)
	t.gt(float(l0["shots"]), 0.0, "life=0 weapon still fires (projectile ends next tick)")
	t.ok(int(l0["max_live"]) <= 2 and int(l0["live_after"]) == 0, "life=0 projectiles never accumulate (max live %d, live after %d)" % [int(l0["max_live"]), int(l0["live_after"])])
	var ln: Dictionary = await _run_edge_case(t, proj, wc, v, _edge_def("pulse", {"rate": 10.0, "speed": 800.0, "life": -5.0}), "life=-5", 30, 5)
	t.ok(int(ln["max_live"]) <= 2 and int(ln["live_after"]) == 0, "negative-life projectiles never accumulate (max live %d, live after %d)" % [int(ln["max_live"]), int(ln["live_after"])])
	t.ok(bool(ln["finite"]), "negative-life weapon leaves vessel state finite")
	# Zero damage / negative damage: hits deal no damage and never heal.
	for dmg_v: float in [0.0, -50.0]:
		proj.clear()
		var target := H.spawn(w, H.block_design(), Vector2(300, 0), C.TEAM_PIRATE, {"freeze": true})
		await t.step(1)
		var hp0 := H.hp_snapshot(target)
		proj.fire(H.spec(dmg_v, 1500.0, 1.0, [], 3.0), Vector2(100, 0), Vector2.RIGHT, null, C.TEAM_PLAYER)
		await H.step_until_empty(t, proj, 60)
		var same := true
		for uid_v: Variant in hp0:
			if target.design.parts.has(int(uid_v)):
				if absf(float(target.hp.get(int(uid_v), 0.0)) - float(hp0[uid_v])) > 0.001:
					same = false
			else:
				same = false
		t.ok(same, "dmg=%.0f projectile neither damages nor heals the target" % dmg_v)
		target.queue_free()
		await t.step(2)
	# Negative speed direct fire goes backwards and expires within its life.
	proj.clear()
	var nid: int = proj.fire(H.spec(1.0, -500.0, 0.2), Vector2(100, 0), Vector2.RIGHT, null, C.TEAM_PLAYER)
	await t.step(3)
	t.lt(proj.projectile_pos(nid).x, 100.0, "negative-speed direct shot moves opposite the aim direction")
	var expired := 0
	while proj.active_count() > 0 and expired < 30:
		await t.step(1)
		expired += 1
	t.eq(proj.active_count(), 0, "negative-speed direct shot expires within its 0.2 s life (%d ticks)" % expired)
	# Huge pellets: one volley requests 7000 projectiles -> pool capped at 6000, no crash.
	proj.clear()
	var d_big := _edge_def("pulse", {"rate": 0.1, "pellets": 7000, "spread": 360.0, "speed": 300.0, "life": 0.5})
	wc.weapons[0]["def"] = d_big
	wc.weapons[0]["cooldown"] = 0.0
	await t.step(1)
	var shots_before: int = wc.shots_fired
	# Do not hold fire: one tick only, so exactly one volley is requested.
	H.set_fire(v, true)
	await t.step(1)
	H.set_fire(v, false)
	t.ok(wc.shots_fired > shots_before, "7000-pellet weapon fired its volley")
	t.eq(proj.active_count(), Projectiles.CAPACITY, "7000-pellet volley is capped at the 6000-projectile pool")
	t.eq(H.projectiles_sane(proj, "7000 pellet volley"), {}, "7000-pellet volley leaves consistent active-list state")
	proj.clear()
	# Huge rate: cooldown ~0, at most one shot per physics tick (60/s), never a hang.
	var r_hi: Dictionary = await _run_edge_case(t, proj, wc, v, _edge_def("pulse", {"rate": 100000.0, "speed": 600.0, "life": 0.2}), "rate=1e5", 30, 30)
	t.ok(int(r_hi["shots"]) >= 25 and int(r_hi["shots"]) <= 31, "rate=100000 fires at most once per tick, ~30 shots in 30 ticks (got %d)" % int(r_hi["shots"]))
	t.eq(int(r_hi["live_after"]), 0, "huge-rate projectiles expire after release")
	print("   [edge] rate=1e5 shots=%d max_live=%d" % [int(r_hi["shots"]), int(r_hi["max_live"])])
	proj.clear()
	await H.free_world(t, w)

# --- malformed numeric weapon values (NaN / INF) ------------------------------------------------

func _test_nonfinite_robustness(t: TestCtx) -> void:
	var w := H.make_world(t, "Proj_NonFinite")
	var cm := H.add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	# Infinite life: projectile never ages out.
	proj.clear()
	var iid: int = proj.fire(H.spec(5.0, 600.0, INF), Vector2.ZERO, Vector2.RIGHT, null, C.TEAM_PLAYER)
	await t.step(120)
	var inf_life_alive: bool = proj.is_alive(iid)
	var inf_life_sane: Dictionary = H.projectiles_sane(proj, "life=INF")
	proj.clear()
	t.ok(not inf_life_alive, "a projectile with life=INF still expires / is rejected (still alive after 2 s: %s, sane=%s)" % [str(inf_life_alive), str(inf_life_sane)])
	# Infinite speed: non-finite projectile position/velocity.
	proj.clear()
	var sid: int = proj.fire(H.spec(5.0, INF, 0.5), Vector2(10, 40), Vector2.RIGHT, null, C.TEAM_PLAYER)
	await t.step(2)
	var inf_speed_bad: Dictionary = H.projectiles_sane(proj, "speed=INF")
	var inf_speed_pos: Vector2 = proj.projectile_pos(sid) if proj.is_alive(sid) else Vector2.ZERO
	proj.clear()
	t.eq(inf_speed_bad, {}, "a speed=INF projectile never enters non-finite position/velocity state (pos=%s, bad=%s)" % [str(inf_speed_pos), str(inf_speed_bad)])
	# Infinite heat on a zero-energy weapon: vessel.heat becomes INF and never recovers.
	await _free_vessels(t, w)
	proj.clear()
	var v := H.spawn(w, H.gun_design("wpn_autocannon", {"reactor": false}), Vector2.ZERO, C.TEAM_PLAYER, {"freeze": true})
	await t.step(2)
	var wc: WeaponController = cm.controller_for(v)
	v.add_cargo("ammo_rounds", 5)
	await t.step(2)
	var bad_def := _edge_def("autocannon", {"rate": 5.0, "heat_per_shot": INF})
	# Keep ammo requirement for autocannon (edge def cleared it above).
	bad_def["ammo"] = "ammo_rounds"
	bad_def["ammo_per_shot"] = 1
	wc.weapons[0]["def"] = bad_def
	wc.weapons[0]["cooldown"] = 0.0
	H.set_fire(v, true)
	await t.step(5)
	H.set_fire(v, false)
	var heat_val: float = v.heat
	proj.clear()
	t.ok(is_finite(heat_val), "heat_per_shot=INF never drives vessel.heat to a non-finite value (heat=%s)" % str(heat_val))
	await _free_vessels(t, w)
	await H.free_world(t, w)

# --- gravity wells: unbounded count and quadratic per-tick cost --------------------------------

func _twenty_weapon_design(mods: Array) -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "TwentyGuns"
	for y in 4:
		for x in 5:
			var uid: int = d.add_part("wpn_pulse", Vector2i(x, y), 0)
			d.parts[uid]["key"] = "part_1"
			d.parts[uid]["mods"] = mods.duplicate(true)
	for x in 8:
		d.add_part("reactor_s", Vector2i(x, 4), 0)
	for x in 8:
		d.add_part("reactor_s", Vector2i(x, 5), 0)
	for x in [8, 9]:
		d.add_part("radiator", Vector2i(x, 4), 0)
		d.add_part("radiator", Vector2i(x, 5), 0)
	d.add_part("cockpit", Vector2i(0, 6), 0)
	d.add_part("battery", Vector2i(1, 6), 0)
	for x in range(2, 10):
		d.add_part("radiator", Vector2i(x, 6), 0)
	return d

func _measure_fire(t: TestCtx, w: Node, cm: CombatManager, mods: Array, ticks: int, label: String) -> Dictionary:
	var proj: Projectiles = cm.projectiles
	proj.clear()
	var d := _twenty_weapon_design(mods)
	# Not frozen: reactor power and heat dissipation must tick for sustained fire.
	var v := H.spawn(w, d, Vector2.ZERO, C.TEAM_PLAYER)
	await t.step(2)
	var wc: WeaponController = cm.controller_for(v)
	H.set_fire(v, true)
	var max_live := 0
	var max_wells := 0
	var sum_ms := 0.0
	var worst_ms := 0.0
	for i in ticks:
		var t0 := Time.get_ticks_usec()
		await t.step(1)
		var dt := float(Time.get_ticks_usec() - t0) / 1000.0
		sum_ms += dt
		worst_ms = maxf(worst_ms, dt)
		max_live = maxi(max_live, proj.active_count())
		max_wells = maxi(max_wells, proj.wells().size())
	H.set_fire(v, false)
	var out := {"avg_ms": sum_ms / float(ticks), "worst_ms": worst_ms, "max_live": max_live, "max_wells": max_wells, "shots": wc.shots_fired}
	proj.clear()
	await t.step(110)
	v.queue_free()
	await t.step(2)
	return out

func _test_wells_unbounded(t: TestCtx) -> void:
	var w := H.make_world(t, "Proj_Wells")
	var cm := H.add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	# Direct API: add_well has no cap or dedup.
	proj.clear()
	for i in 5000:
		proj.add_well(Vector2(float(i % 100) * 3.0, float(i / 100) * 3.0), 80.0, 1.6, 900.0, C.TEAM_PLAYER)
	var direct_count: int = proj.wells().size()
	proj.clear()
	t.ok(direct_count <= 512, "add_well keeps the number of live gravity wells bounded (5,000 calls -> %d live wells)" % direct_count)
	# Realistic build: 20 pulse weapons with Gravity Well attached (split x1 doubles/triples wells
	# further). Every projectile leaves a well on expiry (1.6 s each).
	var baseline := await _measure_fire(t, w, cm, [{"id": "split", "n": 1}], 150, "baseline 20 weapons split x1")
	var grav := await _measure_fire(t, w, cm, [{"id": "split", "n": 1}, {"id": "gravity", "n": 1}], 150, "20 weapons split x1 + gravity")
	print("   [wells] baseline 20 split x1 pulse: avg %.2f ms/tick (worst %.2f), max live %d, max wells %d" % [baseline["avg_ms"], baseline["worst_ms"], baseline["max_live"], baseline["max_wells"]])
	print("   [wells] 20 split x1 pulse + gravity: avg %.2f ms/tick (worst %.2f), max live %d, max wells %d, shots %d" % [grav["avg_ms"], grav["worst_ms"], grav["max_live"], grav["max_wells"], grav["shots"]])
	t.ok(int(grav["max_wells"]) <= 256, "live gravity wells from a 20-weapon gravity build stay bounded (<=256); observed max %d wells, max live projectiles %d" % [int(grav["max_wells"]), int(grav["max_live"])])
	t.lt(float(grav["avg_ms"]), 16.0, "20 gravity weapons stay within the 16.6 ms frame budget (avg %.2f ms/tick, baseline %.2f)" % [float(grav["avg_ms"]), float(baseline["avg_ms"])])
	proj.clear()
	await H.free_world(t, w)

# --- explosion radius vs 16 px hit-sampling grid -----------------------------------------------

func _test_explosion_edge_sampling(t: TestCtx) -> void:
	var w := H.make_world(t, "Proj_ExplosionEdge")
	var cm := H.add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	# Enemy 3x3 block at (330, 40) spans world x 282..378, y -8..88 (cell corners on the 2 px grid).
	var enemy := H.spawn(w, H.block_design(), Vector2(330, 40), C.TEAM_PIRATE, {"freeze": true})
	await t.step(1)
	t.approx(enemy.part_world_pos(enemy.design.part_at(Vector2i(0, 1))).x, 298.0, 0.01, "setup: enemy hull face sits at x=282, cell (0,1) centre at x=298")
	# A radius-60 blast whose circle reaches 2 px into the hull face (centre 56 px from x=282):
	# the circle overlaps the corner of cell (0,1) by 4 px (nearest point (282, 26.77)).
	var blast: ProjEffect = ProjEffect.create_typed("explosive", 1, {"radius": 60.0, "frac": 0.45})
	var hp0: float = H.total_hp(enemy)
	proj.clear()
	proj.fire(H.spec(90.0, 0.0, 0.05, [blast]), Vector2(226.0, 26.77), Vector2.RIGHT, null, C.TEAM_PLAYER)
	await H.step_until_empty(t, proj, 30)
	var hp1: float = H.total_hp(enemy)
	t.ok(hp1 < hp0 - 0.001, "radius-60 blast centred 56 px from the hull face (4 px overlap with hull cell (0,1)) damages the part: %.1f -> %.1f" % [hp0, hp1])
	# Control: the same blast 46 px from the hull face (14 px overlap) does hit through the grid.
	await H.free_world(t, w)
	w = H.make_world(t, "Proj_ExplosionEdge2")
	cm = H.add_cm(w)
	await t.step(1)
	proj = cm.projectiles
	enemy = H.spawn(w, H.block_design(), Vector2(330, 40), C.TEAM_PIRATE, {"freeze": true})
	await t.step(1)
	hp0 = H.total_hp(enemy)
	proj.clear()
	proj.fire(H.spec(90.0, 0.0, 0.05, [blast]), Vector2(236.0, 26.77), Vector2.RIGHT, null, C.TEAM_PLAYER)
	await H.step_until_empty(t, proj, 30)
	t.lt(H.total_hp(enemy), hp0 - 0.001, "control: a radius-60 blast centred 46 px from the hull face damages the part (hp %.1f -> %.1f)" % [hp0, H.total_hp(enemy)])
	proj.clear()
	await H.free_world(t, w)

# --- mines with homing / gravity ---------------------------------------------------------------

func _test_mines_homing_gravity(t: TestCtx) -> void:
	var w := H.make_world(t, "Proj_Mines")
	var cm := H.add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	proj.clear()
	var d := H.gun_design("wpn_mine", {"mods": [{"id": "homing", "n": 3}, {"id": "gravity", "n": 2}, {"id": "proximity", "n": 1}]})
	var shooter := H.spawn(w, d, Vector2.ZERO, C.TEAM_PLAYER, {"freeze": true})
	var enemy := H.spawn(w, H.block_design(), Vector2(330, 40), C.TEAM_PIRATE, {"freeze": true})
	var own_other := H.spawn(w, H.block_design(), Vector2(-160, 0), C.TEAM_PLAYER, {"freeze": true})
	await t.step(2)
	shooter.add_cargo("ammo_mines", 6)
	var wc: WeaponController = cm.controller_for(shooter)
	var hp_e0: float = H.total_hp(enemy)
	var hp_own0: float = H.total_hp(shooter) + H.total_hp(own_other)
	H.set_fire(shooter, true)
	var bad := ""
	var max_live := 0
	var max_wells := 0
	# Mines drift at 60 px/s: allow ~5 s for a homing mine to cross 330 px and reach the enemy.
	for i in 300:
		await t.step(1)
		max_live = maxi(max_live, proj.active_count())
		max_wells = maxi(max_wells, proj.wells().size())
		if i % 10 == 0:
			var s: Dictionary = H.projectiles_sane(proj, "homing mine tick %d" % i)
			if not s.is_empty():
				bad = str(s)
				break
	H.set_fire(shooter, false)
	t.ok(wc.shots_fired >= 1, "mine layer fired at least one homing gravity mine (shots=%d)" % wc.shots_fired)
	t.eq(bad, "", "homing/gravity mines keep finite projectile state (bad=%s)" % bad)
	t.ok(max_live <= Projectiles.CAPACITY, "homing mines respect the projectile cap (max %d)" % max_live)
	t.ok(max_wells <= 64, "homing mines with gravity keep wells bounded (max %d)" % max_wells)
	t.lt(H.total_hp(enemy), hp_e0 - 0.001, "homing mines reach and damage the hostile ship (%.1f -> %.1f)" % [hp_e0, H.total_hp(enemy)])
	t.approx(H.total_hp(shooter) + H.total_hp(own_other), hp_own0, 0.01, "homing mines never damage own/friendly ships")
	proj.clear()
	await t.step(110)
	t.eq(proj.wells().size(), 0, "mine gravity wells expired (%d left)" % proj.wells().size())
	t.eq(proj.active_count(), 0, "all mines cleared/expired")
	await H.free_world(t, w)

# --- torpedo swarm (one ship, 12 torpedo launchers, split x3 + homing) --------------------------

func _test_torpedo_swarm(t: TestCtx) -> void:
	var w := H.make_world(t, "Proj_Torpedo")
	var cm := H.add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	proj.clear()
	var d := ShipDesign.new()
	d.name = "TorpedoShip"
	# 4 columns x 3 rows of 2x2 torpedo launchers = 12 launchers.
	for ry in 3:
		for cx in 4:
			var uid: int = d.add_part("wpn_torpedo", Vector2i(cx * 2, ry * 2), 0)
			d.parts[uid]["key"] = "part_1"
			d.parts[uid]["mods"] = [{"id": "split", "n": 3}, {"id": "homing", "n": 3}]
	# support block to the right: reactors, battery, cargo, cockpit (all connected).
	for y in 6:
		d.add_part("reactor_s", Vector2i(8, y), 0)
		d.add_part("battery", Vector2i(9, y), 0)
	d.add_part("cargo_s", Vector2i(10, 0), 0)
	d.add_part("cargo_s", Vector2i(10, 1), 0)
	d.add_part("cargo_s", Vector2i(10, 2), 0)
	d.add_part("cargo_s", Vector2i(10, 3), 0)
	d.add_part("cockpit", Vector2i(10, 4), 0)
	d.add_part("radiator", Vector2i(10, 5), 0)
	var shooter := H.spawn(w, d, Vector2.ZERO, C.TEAM_PLAYER, {"freeze": true})
	var enemy := H.spawn(w, H.block_design(), Vector2(900, 150), C.TEAM_PIRATE, {"freeze": true})
	var ally := H.spawn(w, H.block_design(), Vector2(-300, -300), C.TEAM_MERIDIAN, {"freeze": true})
	await t.step(2)
	var wc: WeaponController = cm.controller_for(shooter)
	t.eq(wc.weapon_count(), 12, "12 torpedo launchers registered")
	shooter.add_cargo("ammo_torpedoes", 12)
	await t.step(2)
	H.set_fire(shooter, true)
	var max_live := 0
	var bad := ""
	for i in 45:
		await t.step(1)
		max_live = maxi(max_live, proj.active_count())
		if i % 5 == 0:
			var s: Dictionary = H.projectiles_sane(proj, "torpedo swarm tick %d" % i)
			if not s.is_empty():
				bad = str(s)
				break
	H.set_fire(shooter, false)
	t.eq(wc.shots_fired, 12, "12 torpedo launchers fire one volley (12 shots)")
	t.eq(int(shooter.cargo.get("ammo_torpedoes", 0)), 0, "torpedo volley consumed 12 torpedoes")
	t.eq(max_live, 12 * 7, "12 torpedoes x split x3 = 84 projectiles in flight")
	t.eq(bad, "", "torpedo swarm keeps finite state (bad=%s)" % bad)
	t.ok(H.state_finite(shooter) and H.state_finite(enemy) and H.state_finite(ally), "torpedo swarm leaves all vessels finite")
	proj.clear()
	t.eq(proj.wells().size(), 0, "no wells from torpedo swarm")
	await H.free_world(t, w)

# --- nanite weapons through the real controller -------------------------------------------------

func _test_nanite_controller(t: TestCtx) -> void:
	var w := H.make_world(t, "Proj_Nanite")
	var cm := H.add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	proj.clear()
	var d := _front_weapon_design("wpn_pulse", [{"id": "nanite", "n": 2}])
	var shooter := H.spawn(w, d, Vector2.ZERO, C.TEAM_PLAYER, {"freeze": true})
	var ally := H.spawn(w, H.block_design(), Vector2(500, 0), C.TEAM_MERIDIAN, {"freeze": true})
	var enemy := H.spawn(w, H.block_design(), Vector2(800, 0), C.TEAM_PIRATE, {"freeze": true})
	await t.step(2)
	var ally_uid: int = ally.design.part_at(Vector2i(0, 1))
	var ally_mx: float = ally.part_hp_max(ally_uid)
	ally.hp[ally_uid] = 10.0
	var enemy_hp0: float = H.total_hp(enemy)
	var wc: WeaponController = cm.controller_for(shooter)
	H.set_fire(shooter, true)
	await t.step(90)
	H.set_fire(shooter, false)
	var ally_hp: float = float(ally.hp.get(ally_uid, 0.0))
	t.ok(wc.shots_fired > 0, "nanite gunboat fired")
	t.gt(ally_hp, 10.0, "nanite pulse shots heal a damaged allied part through the real controller (10 -> %.1f)" % ally_hp)
	t.ok(ally_hp <= ally_mx + 0.001, "nanite healing stops at the part's max hp (%.1f <= %.1f)" % [ally_hp, ally_mx])
	t.ok(ally.design.part_count() == 9, "nanite never destroys the allied ship's parts")
	t.approx(H.total_hp(enemy), enemy_hp0, 0.001, "nanite shots pass through the hostile ship without healing or harming it")
	proj.clear()
	await H.free_world(t, w)

# --- pool full with split: cap holds, children never re-split ----------------------------------

func _test_pool_full_split(t: TestCtx) -> void:
	var w := H.make_world(t, "Proj_PoolFull")
	var cm := H.add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	proj.clear()
	var split3: ProjEffect = H.fx("split", 3)
	# 1200 direct split x3 shots in one tick request 8400 projectiles (> 6000 pool).
	for i in 1200:
		proj.fire(H.spec(10.0, 600.0, 3.0, [split3]), Vector2(float(i % 60) * 10.0, float(i / 60) * 10.0), Vector2.RIGHT, null, C.TEAM_PLAYER)
	t.eq(proj.active_count(), Projectiles.CAPACITY, "8400 requested projectiles cap the pool at 6000")
	t.eq(H.projectiles_sane(proj, "pool overflow split"), {}, "pool overflow from split keeps active list consistent and finite")
	# Every live projectile carries no split effect (children never re-split).
	var live_with_split := 0
	for id: int in proj.active_ids():
		for e_v: Variant in proj.projectile_info(id)["effects"]:
			if e_v is ProjEffect and (e_v as ProjEffect).type == "split":
				live_with_split += 1
	t.ok(live_with_split <= 1200, "split effects only on original shots, never copied into children (orig with split=%d, cap shots=%d)" % [live_with_split, 1200])
	proj.clear()
	t.eq(proj.active_count(), 0, "clear() drains the full pool")
	await t.step(1)
	t.eq(proj.active_count(), 0, "pool stays empty after a tick")
	await H.free_world(t, w)
