extends RefCounted
## Combat breaker: AI ships fighting (real generated designs + brains + WeaponControllers),
## AIDirector wave lifecycle (spawn -> cleared -> respawn, strength clamping, neutral traders,
## far despawn) and no node/controller/brain leaks per freed vessel.

const H := preload("res://tests/breaker/combat/helpers.gd")

var _events: Array = []

func run(t: TestCtx) -> void:
	await t.step(1)
	await _test_ai_skirmish_static(t)
	await _test_ai_skirmish_active(t)
	await _test_wave_lifecycle(t)
	await _test_no_leaks_on_free(t)
	await _test_generated_ships_can_fight(t)
	Sfx.stop_all()
	await t.step(2)

func _seed_vessel(v: Vessel, seed_v: int, cm: CombatManager) -> void:
	if v.brain != null and v.brain is AIBrain:
		(v.brain as AIBrain)._rng.seed = seed_v
	var wc: WeaponController = cm.controller_for(v)
	if wc != null:
		wc._rng.seed = seed_v * 7919 + 13

func _seed_director(d: AIDirector, seed_v: int) -> void:
	d._rng.seed = seed_v
	d._seed_counter = maxi(1, seed_v % 0x3FFFFFFF)

func _on_event(name: String) -> Callable:
	return func(data: Dictionary) -> void: _events.append({"name": name, "data": data})

func _count_events(name: String) -> int:
	var n := 0
	for e: Dictionary in _events:
		if str(e["name"]) == name:
			n += 1
	return n

func _total_hp(v: Vessel) -> float:
	var s := 0.0
	for uid_v: Variant in v.design.parts:
		s += maxf(float(v.hp.get(int(uid_v), 0.0)), 0.0)
	return s

# --- AI ships engaging a static player ---------------------------------------------------------

func _test_ai_skirmish_static(t: TestCtx) -> void:
	var w := H.make_world(t, "AI_SkirmishStatic")
	var cm := H.add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	proj.clear()
	var director := AIDirector.new()
	director.auto_waves = false
	director.ambient_traders = false
	w.add_child(director)
	_seed_director(director, 0xA11CE)
	var player := H.spawn(w, ExampleDesigns.starter_ship(), Vector2.ZERO, C.TEAM_PLAYER, {"freeze": true})
	await t.step(1)
	_seed_vessel(player, 11, cm)
	var player_hp0: float = _total_hp(player)
	var enemies: Array[Vessel] = []
	var specs := [["fighter", 2400, 101], ["fighter", 2600, 202], ["gunship", 4900, 303]]
	for i in specs.size():
		var sp: Array = specs[i]
		var d: ShipDesign = ShipGenerator.generate(str(sp[0]), int(sp[1]), int(sp[2]), 1)
		var pos := Vector2(360.0 + i * 40.0, -110.0 + i * 120.0)
		var v: Vessel = director.spawn_ship(d, pos, C.TEAM_PIRATE, {"rot": (Vector2.ZERO - pos).angle(), "brain": true, "skill": 0.5, "aggression": 0.6})
		enemies.append(v)
		_seed_vessel(v, 500 + i, cm)
	await t.step(2)
	t.eq(enemies.size(), 3, "setup: 3 AI pirate ships spawned (2 fighters + 1 gunship)")
	for v2: Vessel in enemies:
		t.ok(v2.brain != null and v2.brain is AIBrain, "AI ship has an AIBrain child")
		t.ok(cm.controller_for(v2) != null, "AI ship has a WeaponController attached")
		t.ok((v2.stats.get("weapons", []) as Array).size() > 0, "generated AI ship designs carry weapons")
	var ev_part := _on_event("part_destroyed")
	_events.clear()
	Ev.on("part_destroyed", ev_part)
	var bad := ""
	var max_live := 0
	var fired_any := false
	var player_alive_at_end := true
	for i in 600:
		await t.step(1)
		max_live = maxi(max_live, proj.active_count())
		if i % 20 == 0:
			var s: Dictionary = H.projectiles_sane(proj, "static skirmish tick %d" % i)
			if not s.is_empty():
				bad = str(s)
				break
			for e: Vessel in enemies:
				if is_instance_valid(e) and not H.state_finite(e):
					bad = "non-finite enemy at tick %d" % i
					break
			if is_instance_valid(player) and not H.state_finite(player):
				bad = "non-finite player at tick %d" % i
				break
		for e2: Vessel in enemies:
			if is_instance_valid(e2):
				var wc: WeaponController = cm.controller_for(e2)
				if wc != null and wc.shots_fired > 0:
					fired_any = true
		if not is_instance_valid(player):
			player_alive_at_end = false
		if bad != "":
			break
	Ev.off("part_destroyed", ev_part)
	var player_damaged := false
	if player_alive_at_end:
		player_damaged = _total_hp(player) < player_hp0 - 0.001
	else:
		player_damaged = true
	t.ok(fired_any, "AI ships engage and fire at a static player within 10 s")
	t.ok(player_damaged or _count_events("part_destroyed") > 0, "AI fire damages the static player or breaks parts (player_damaged=%s, part_destroyed events=%d)" % [str(player_damaged), _count_events("part_destroyed")])
	t.eq(bad, "", "static AI skirmish keeps projectile/vessel state finite (bad=%s)" % bad)
	t.lt(float(max_live), float(Projectiles.CAPACITY + 1), "static AI skirmish projectile count stays under the cap (max %d)" % max_live)
	proj.clear()
	await H.free_world(t, w)

# --- player turning and firing against AI ------------------------------------------------------

func _test_ai_skirmish_active(t: TestCtx) -> void:
	var w := H.make_world(t, "AI_SkirmishActive")
	var cm := H.add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	proj.clear()
	var director := AIDirector.new()
	director.auto_waves = false
	director.ambient_traders = false
	w.add_child(director)
	_seed_director(director, 0xB0B)
	var player := H.spawn(w, ExampleDesigns.starter_ship(), Vector2.ZERO, C.TEAM_PLAYER)
	# AI ships are now armed (Bcombat-03), so two fighters at point-blank range can destroy the
	# starter ship before the 12 s turn-and-fire measurement finishes; this scenario measures the
	# player's turning/firing/hitting, so give the test player a deep hull pool.
	for hp_uid: Variant in player.hp.keys():
		player.hp[hp_uid] = 100000.0
	await t.step(1)
	_seed_vessel(player, 21, cm)
	var wc_p: WeaponController = cm.controller_for(player)
	var enemies: Array[Vessel] = []
	for i in 2:
		var d: ShipDesign = ShipGenerator.generate("fighter", 2400 + i * 200, 700 + i, 1)
		var pos := Vector2(280.0 + i * 60.0, -90.0 + i * 180.0)
		var v: Vessel = director.spawn_ship(d, pos, C.TEAM_PIRATE, {"rot": (Vector2.ZERO - pos).angle(), "brain": true, "skill": 0.35, "aggression": 0.5})
		enemies.append(v)
		_seed_vessel(v, 800 + i, cm)
	await t.step(2)
	var enemy_hp0 := 0.0
	for e: Vessel in enemies:
		enemy_hp0 += _total_hp(e)
	var ev_destroyed := _on_event("vessel_destroyed")
	Ev.on("vessel_destroyed", ev_destroyed)
	var bad := ""
	var max_live := 0
	# Player turns toward the nearest living enemy using its real torque control and fires its
	# primary laser (part_1) the whole time.
	var targeted_turns := 0
	for i in 720:
		if not is_instance_valid(player):
			break
		var aim: Vessel = null
		var best_d := INF
		for e_v: Vessel in enemies:
			if is_instance_valid(e_v) and not e_v.is_queued_for_deletion():
				var dd: float = Targeting.center(e_v).distance_squared_to(Targeting.center(player))
				if dd < best_d:
					best_d = dd
					aim = e_v
		player.control["fire"] = {"part_1": true}
		if aim != null:
			var want_ang: float = (Targeting.center(aim) - Targeting.center(player)).angle()
			var err: float = wrapf(want_ang - player.global_rotation, -PI, PI)
			player.control["turn"] = clampf(err * 3.0, -1.0, 1.0)
			if absf(err) < 0.35:
				targeted_turns += 1
		else:
			player.control["turn"] = 0.0
		await t.step(1)
		max_live = maxi(max_live, proj.active_count())
		if i % 20 == 0:
			var s: Dictionary = H.projectiles_sane(proj, "active skirmish tick %d" % i)
			if not s.is_empty():
				bad = str(s)
				break
	Ev.off("vessel_destroyed", ev_destroyed)
	if is_instance_valid(player):
		player.control["fire"] = {}
		player.control["turn"] = 0.0
	var enemy_hp_after := 0.0
	for e2: Vessel in enemies:
		if is_instance_valid(e2):
			enemy_hp_after += _total_hp(e2)
	t.ok(wc_p != null and wc_p.shots_fired > 0, "player fires its laser while turning (shots=%d)" % (wc_p.shots_fired if wc_p != null else -1))
	t.gt(float(targeted_turns), 0.0, "player's turning control actually points the nose at an enemy for some ticks (%d)" % targeted_turns)
	# Damage to the enemies: either their remaining hp dropped or they were destroyed (freed).
	var enemy_freed := 0
	for e3: Vessel in enemies:
		if not is_instance_valid(e3):
			enemy_freed += 1
	t.ok(enemy_hp_after < enemy_hp0 - 0.001 or enemy_freed > 0, "player hits the AI fighters while turning and firing (hp %.1f -> %.1f, destroyed %d)" % [enemy_hp0, enemy_hp_after, enemy_freed])
	t.eq(bad, "", "active skirmish keeps state finite (bad=%s)" % bad)
	t.lt(float(max_live), float(Projectiles.CAPACITY + 1), "active skirmish projectile count under cap (max %d)" % max_live)
	proj.clear()
	await H.free_world(t, w)

# --- director wave lifecycle -------------------------------------------------------------------

func _kill_ship(v: Vessel) -> void:
	if v == null or not is_instance_valid(v):
		return
	var guard := 0
	while is_instance_valid(v) and v.design != null and v.design.part_count() > 0 and guard < 200:
		guard += 1
		var uids: Array[int] = v.living_parts()
		if uids.is_empty():
			break
		# Destroy every part directly so volatile/overheat cascades cannot interfere.
		var uid: int = uids[0]
		var pos: Vector2 = v.part_world_pos(uid)
		v.hp[uid] = 0.0
		v.destroy_part(uid, "breaker")
	if is_instance_valid(v) and v.design != null and v.design.part_count() == 0:
		v.queue_free()

func _test_wave_lifecycle(t: TestCtx) -> void:
	var w := H.make_world(t, "AI_Waves")
	var cm := H.add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	var player := H.spawn(w, ExampleDesigns.starter_ship(), Vector2.ZERO, C.TEAM_PLAYER, {"freeze": true})
	var director := AIDirector.new()
	director.auto_waves = false
	director.ambient_traders = false
	w.add_child(director)
	_seed_director(director, 0xC0FFEE)
	await t.step(1)
	_events.clear()
	var cb_spawn := _on_event("wave_spawned")
	var cb_cleared := _on_event("wave_cleared")
	Ev.on("wave_spawned", cb_spawn)
	Ev.on("wave_cleared", cb_cleared)
	var wave: Array[Vessel] = director.spawn_wave(1, C.TEAM_PIRATE)
	await t.step(1)
	t.gt(float(wave.size()), 0.0, "spawn_wave(1) spawns at least one ship (got %d)" % wave.size())
	t.eq(director.active_wave_count(), 1, "active_wave_count is 1 after spawn_wave(1)")
	t.eq(_count_events("wave_spawned"), 1, "wave_spawned emitted once")
	for v: Vessel in wave:
		t.ok(is_instance_valid(v) and v.is_inside_tree(), "spawned wave ship is in the world")
		t.ok(v.brain != null, "director-spawned ship has an AI brain")
		t.ok(cm.controller_for(v) != null, "director-spawned ship has a WeaponController")
		var dist: float = (v.global_position - Vector2.ZERO).length()
		t.ok(dist > 1500.0 and dist < 4200.0, "wave spawns on a ring around the player (dist %.0f)" % dist)
	# Pause the director's auto timer: auto disabled; manually clear the wave.
	for v2: Vessel in wave:
		v2.queue_free()
	await t.step(3)
	t.eq(director.active_wave_count(), 0, "active_wave_count drops to 0 once the wave is gone")
	t.eq(_count_events("wave_cleared"), 1, "wave_cleared emitted exactly once")
	# Killing ships part by part (real destruction path) also clears the wave.
	wave = director.spawn_wave(3, C.TEAM_PIRATE)
	await t.step(1)
	var expected := wave.size()
	t.gt(float(expected), 0.0, "spawn_wave(3) spawns ships (got %d)" % expected)
	for v3: Vessel in wave:
		_kill_ship(v3)
	await t.step(4)
	t.eq(_count_events("wave_cleared"), 2, "wave_cleared fires when the wave is destroyed part by part")
	# Strength clamp: spawn_wave(99) is clamped to max_strength; composition stays small.
	wave = director.spawn_wave(99, C.TEAM_SWARM)
	await t.step(1)
	var swarm_strength: int = int((director._waves[director._waves.size() - 1] as Dictionary)["strength"])
	t.eq(swarm_strength, director.max_strength, "spawn_wave(99) clamps strength to max_strength")
	t.ok(wave.size() >= 4 and wave.size() <= 12, "max-strength wave composition stays bounded (got %d ships)" % wave.size())
	for v4: Vessel in wave:
		t.ok(cm.controller_for(v4) != null and v4.brain != null, "max-strength wave ships have controller and brain")
	# Far despawn: teleport the swarm away from the player; the director frees them itself.
	for v5: Vessel in wave:
		if is_instance_valid(v5):
			v5.global_position = Vector2(20000, 20000)
			v5.linear_velocity = Vector2.ZERO
	var alive_before := 0
	for v6: Vessel in wave:
		if is_instance_valid(v6):
			alive_before += 1
	await t.step(4)
	var alive_after := 0
	for v7: Vessel in wave:
		if is_instance_valid(v7):
			alive_after += 1
	t.eq(alive_after, 0, "ships beyond despawn_distance are freed by the director (%d -> %d)" % [alive_before, alive_after])
	t.eq(director._owned.size(), 0, "director's _owned list is pruned after despawn")
	await t.step(3)
	t.eq(director.active_wave_count(), 0, "despawned wave counts as cleared")
	t.eq(_count_events("wave_cleared"), 3, "wave_cleared fires for the despawned wave")
	# Auto-wave pacing: spawns once, blocks while a wave is alive, spawns again after clear.
	director.auto_waves = true
	director.first_wave_delay = 0.2
	director.min_interval = 0.4
	director.max_interval = 0.6
	director.wave_timer = 0.2
	director.waves_spawned = 0
	var trader_director := AIDirector.new()
	trader_director.auto_waves = false
	trader_director.ambient_traders = true
	trader_director.trader_respawn_min = 0.1
	trader_director.trader_respawn_max = 0.2
	w.add_child(trader_director)
	_seed_director(trader_director, 0x77AD)
	trader_director._trader_timer = 0.0
	await t.step(15)
	t.eq(director.waves_spawned, 1, "auto_waves spawns the first wave after its delay")
	t.ok(trader_director._traders.size() >= 1, "ambient_traders spawns at least one neutral trader (got %d)" % trader_director._traders.size())
	for trader_v: Variant in trader_director._traders:
		var trader: Vessel = trader_v
		if not is_instance_valid(trader):
			continue
		t.eq(trader.team, C.TEAM_NEUTRAL, "trader is on the neutral team")
		t.ok(trader.brain != null and (trader.brain as AIBrain).pacifist, "trader has a pacifist brain")
		t.ok(trader.brain.target == null, "neutral trader never selects a target")
	await t.step(60)
	t.eq(director.waves_spawned, 1, "auto_waves does not spawn another wave while one is alive")
	# Clear the live wave: next auto wave comes after the interval.
	for v8_v: Variant in director._owned.duplicate():
		if v8_v is Vessel and is_instance_valid(v8_v):
			_kill_ship(v8_v as Vessel)
	await t.step(3)
	var cleared_after := _count_events("wave_cleared")
	t.ok(cleared_after >= 4, "auto-spawned wave clears when destroyed (wave_cleared=%d)" % cleared_after)
	await t.step(50)
	t.eq(director.waves_spawned, 2, "auto_waves spawns the next wave after the interval once cleared")
	# Trader does not count as hostile and does not shoot.
	var pacifist_shots := 0
	for v9_v: Variant in trader_director._traders:
		if v9_v is Vessel and is_instance_valid(v9_v):
			var wc: WeaponController = cm.controller_for(v9_v as Vessel)
			if wc != null:
				pacifist_shots += wc.shots_fired
	t.eq(pacifist_shots, 0, "neutral trader never fires")
	Ev.off("wave_spawned", cb_spawn)
	Ev.off("wave_cleared", cb_cleared)
	proj.clear()
	await H.free_world(t, w)

# --- no WeaponController / brain / node leaks per freed vessel ---------------------------------

func _test_no_leaks_on_free(t: TestCtx) -> void:
	var w := H.make_world(t, "AI_Leaks")
	var cm := H.add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	var player := H.spawn(w, ExampleDesigns.starter_ship(), Vector2.ZERO, C.TEAM_PLAYER, {"freeze": true})
	var director := AIDirector.new()
	director.auto_waves = false
	director.ambient_traders = false
	w.add_child(director)
	await t.step(2)
	var tree: SceneTree = t.tree
	var base_nodes: int = tree.get_node_count()
	var base_orphans: int = int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	var spawned: Array[Vessel] = []
	for i in 80:
		var d: ShipDesign = ShipGenerator.generate("drone" if i % 2 == 0 else "fighter", 1200 + (i % 5) * 300, 9000 + i, 1)
		var pos := Vector2(1500.0 + float(i % 10) * 180.0, float(i / 10) * 200.0)
		var v: Vessel = director.spawn_ship(d, pos, C.TEAM_PIRATE, {"brain": true, "skill": 0.4, "aggression": 0.4})
		if v != null:
			spawned.append(v)
	await t.step(3)
	t.eq(spawned.size(), 80, "80 AI ships spawned")
	var with_ctrl := 0
	var with_brain := 0
	for v3: Vessel in spawned:
		if is_instance_valid(v3) and cm.controller_for(v3) != null:
			with_ctrl += 1
		if is_instance_valid(v3) and v3.brain != null and is_instance_valid(v3.brain):
			with_brain += 1
	t.eq(with_ctrl, 80, "all 80 AI ships have a WeaponController")
	t.eq(with_brain, 80, "all 80 AI ships have an AIBrain")
	t.eq(w.get_child_count(), 80 + 3, "world holds 80 ships + CombatManager + director + player")
	var nodes_with_ships: int = tree.get_node_count()
	t.eq(director._owned.size(), 80, "director tracks 80 owned ships")
	# Free every AI ship (queue_free, as despawn/death does).
	for v4: Vessel in spawned:
		if is_instance_valid(v4):
			v4.queue_free()
	await t.step(5)
	t.eq(w.get_child_count(), 3, "after freeing 80 AI ships the world holds only player + CombatManager + director")
	t.eq(director._owned.size(), 0, "director _owned pruned to 0")
	t.eq(director._waves.size(), 0, "director _waves pruned to 0")
	var nodes_after: int = tree.get_node_count()
	t.ok(nodes_after <= base_nodes + 4, "SceneTree node count returns to baseline after 80 ships are freed (before %d, with ships %d, after %d)" % [base_nodes, nodes_with_ships, nodes_after])
	# Controller map prunes freed ids within its 120-tick prune window; only the live player's
	# controller may remain.
	await t.step(130)
	var player_wc: WeaponController = cm.controller_for(player)
	t.ok(cm.controllers.size() <= 1, "CombatManager controller map drops all 80 freed vessel ids after the prune window (size=%d)" % cm.controllers.size())
	if cm.controllers.size() == 1:
		t.ok(player_wc != null and cm.controllers.values()[0] == player_wc, "the single surviving controller entry belongs to the live player vessel")
	var after_orphans: int = int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	t.ok(after_orphans <= base_orphans + 4, "orphan node count does not grow after freeing 80 AI ships (before %d, after %d)" % [base_orphans, after_orphans])
	t.eq(proj.active_count(), 0, "no stray projectiles from the freed ships")
	await H.free_world(t, w)

# --- generated ships must be able to fire their weapons; station generation must not error ----

func _test_generated_ships_can_fight(t: TestCtx) -> void:
	# 1) ShipGenerator.generate("station") must return a station, not fall back to a fighter.
	var station_ok := 0
	var station_wrong: Array = []
	# Budgets below the full-station outline (~6104 value) take the compact station branch;
	# budgets at/above it take the full station branch.
	for cfg: Array in [[1200, 1], [2400, 2], [4000, 2], [6000, 3], [7000, 3], [9000, 3], [12000, 3], [20000, 3]]:
		var budget: int = int(cfg[0])
		var tier: int = int(cfg[1])
		var d: ShipDesign = ShipGenerator.generate("station", budget, 300 + budget, tier)
		var has_core := false
		if d != null and d.kind == "station":
			for uid_v: Variant in d.parts:
				if str((d.parts[uid_v] as Dictionary).get("def", "")) == "st_core":
					has_core = true
					break
		if has_core:
			station_ok += 1
		else:
			station_wrong.append("budget=%d->kind=%s" % [budget, d.kind if d != null else "null"])
	t.eq(station_wrong.size(), 0, "ShipGenerator.generate(\"station\") returns a real station design (st_core core, kind=station) for budgets 1200..20000 (ok=%d, wrong=%s)" % [station_ok, str(station_wrong)])
	# 2) Every armed generated design must have a way to fire at spawn: stored energy (a battery
	# part) for energy weapons and ammo stock for ammo weapons.
	var energy_weapon_designs := 0
	var energy_dead_designs := 0
	var ammo_weapon_designs := 0
	var ammo_loaded_at_spawn := 0
	var w := H.make_world(t, "AI_Generate")
	var cm := H.add_cm(w)
	await t.step(1)
	var director := AIDirector.new()
	director.auto_waves = false
	director.ambient_traders = false
	w.add_child(director)
	for role: String in ["fighter", "gunship", "drone", "hauler", "carrier"]:
		for s2 in 4:
			var tier: int = 1 + (s2 % 3)
			var budget: int = 2400 + s2 * 1100
			var d2: ShipDesign = ShipGenerator.generate(role, budget, 4000 + s2 * 37 + role.length(), tier)
			if d2 == null:
				continue
			var st: Dictionary = d2.compute_stats()
			var has_energy_weapon := false
			var has_ammo_weapon := false
			for uid_v2: Variant in d2.parts:
				var p: Dictionary = d2.parts[uid_v2]
				var def: Dictionary = DB.parts.get(str(p.get("def", "")), {})
				if not def.has("weapon"):
					continue
				var wdef: Dictionary = DB.weapons.get(str(def.get("weapon", "")), {})
				var ammo_v: Variant = wdef.get("ammo", null)
				if ammo_v is String and str(ammo_v) != "":
					has_ammo_weapon = true
				elif float(wdef.get("energy_per_shot", 0.0)) > 0.0:
					has_energy_weapon = true
			if has_energy_weapon:
				energy_weapon_designs += 1
				if float(st.get("battery", 0.0)) < 1.0:
					energy_dead_designs += 1
			if has_ammo_weapon:
				ammo_weapon_designs += 1
				# Spawn the way AIDirector does (no extra stock): does the ship come with ammo?
				var v: Vessel = director.spawn_ship(d2, Vector2(5000 + s2 * 200, 5000 + energy_weapon_designs * 100), C.TEAM_PIRATE, {"brain": false})
				if v != null:
					var stocked := false
					for k_v: Variant in v.cargo:
						if int(v.cargo[k_v]) > 0:
							stocked = true
					if stocked:
						ammo_loaded_at_spawn += 1
					v.queue_free()
		await t.step(1)
	t.eq(energy_dead_designs, 0, "generated designs with energy weapons have battery capacity so they can fire (%d of %d energy-armed designs have battery=0)" % [energy_dead_designs, energy_weapon_designs])
	t.eq(ammo_weapon_designs - ammo_loaded_at_spawn, 0, "generated ships with ammo weapons spawn with ammo in cargo (%d of %d are dry at spawn)" % [ammo_weapon_designs - ammo_loaded_at_spawn, ammo_weapon_designs])
	await H.free_world(t, w)
