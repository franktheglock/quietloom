extends RefCounted
## Combat breaker real-main-scene soak. Boots res://src/main.tscn headless (arena "default"),
## turns the AIDirector's automatic waves and ambient traders on, and runs for N physics frames
## (default 600 = 10 s; pass `--frames=36000` for 10 simulated minutes, `--mode=active` for the
## player turning and firing through the real input path). Checks node/vessel/projectile/FX counts
## stay bounded, despawn works, freed ships leave no controllers/brains behind, and frame cost holds.

const H := preload("res://tests/breaker/combat/helpers.gd")
const MAIN_SCENE := "res://src/main.tscn"

var _tick: int = 0
var _rng_counter: int = 1
var _spawned_total: int = 0
var _cleared_total: int = 0
var _wave_log: Array = []

func _arg_int(prefix: String, def: int) -> int:
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with(prefix):
			var v := int(a.substr(prefix.length()))
			if v > 0:
				return v
	return def

func _arg_str(prefix: String, def: String) -> String:
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with(prefix):
			var v := a.substr(prefix.length()).strip_edges()
			if v != "":
				return v
	return def

func _seed_combatant(v: Vessel, director: AIDirector) -> void:
	if v == null or not is_instance_valid(v):
		return
	var cm: CombatManager = Game.combat as CombatManager
	if v.brain != null and v.brain is AIBrain:
		_rng_counter += 1
		(v.brain as AIBrain)._rng.seed = 0x5000 + _rng_counter * 7919
		(v.brain as AIBrain)._update_track_range()
	if cm != null:
		var wc: WeaponController = cm.controller_for(v)
		if wc != null:
			_rng_counter += 1
			wc._rng.seed = 0x9000 + _rng_counter * 104729
	v.set_meta("soak_born", _tick)

func _player_pos() -> Vector2:
	if Game.player != null and is_instance_valid(Game.player):
		var pv: Variant = Game.player.get("vessel")
		if pv is Vessel and is_instance_valid(pv):
			return Targeting.center(pv as Vessel)
	var wv: Variant = Game.world
	if wv != null and is_instance_valid(wv):
		var spv: Variant = (wv as Object).get("spawn_point")
		if spv is Vector2:
			return spv as Vector2
	return Vector2.ZERO

func run(t: TestCtx) -> void:
	var frames: int = _arg_int("--frames=", 600)
	var mode: String = _arg_str("--mode=", "static")
	if mode != "active":
		mode = "static"
	await t.step(1)
	var main: Node = (load(MAIN_SCENE) as PackedScene).instantiate()
	t.tree.root.add_child(main)
	await t.step(5)
	main = Game.main
	t.ok(main != null, "main scene booted and registered in Game.main")
	var director: AIDirector = Game.director as AIDirector
	var cm: CombatManager = Game.combat as CombatManager
	var proj: Projectiles = Game.projectiles as Projectiles
	var fx: Fx = Game.fx as Fx
	var player: Player = Game.player as Player
	t.ok(director != null and cm != null and proj != null and fx != null and player != null, "main scene exposes director, combat manager, projectiles, fx and player")
	if director == null or cm == null or proj == null or fx == null or player == null:
		main.queue_free()
		await t.step(3)
		return
	# Isolate the combat/tactical stack from on-foot crew simulation (Characters/CrewBrains and
	# interior crew belong to the on-foot/boarding breaker): unbind the CrewSpawner so generated
	# wave ships spawn without crew and the 10-minute combat soak measures combat systems only.
	var crew_nodes_freed := 0
	if Game.crew != null and is_instance_valid(Game.crew):
		if Game.crew.has_method("_unbind"):
			Game.crew.call("_unbind")
		Game.crew.process_mode = Node.PROCESS_MODE_DISABLED
		# Free any crew spawned during the first ticks (characters are parented under vessels).
		var stack: Array = [t.tree.root]
		while not stack.is_empty():
			var n: Node = stack.pop_back()
			for ch: Node in n.get_children():
				stack.append(ch)
			if n is Character:
				n.queue_free()
				crew_nodes_freed += 1
		await t.step(2)
	print("   [soak_main] crew spawner unbound for combat isolation (%d pre-existing crew freed)" % crew_nodes_freed)
	# Salvage pickup scanning is O(pickups x vessels x parts) per tick (see Bcombat-15; 10 pickups
	# on 17 vessels cost ~11 ms/tick). Isolate that cost from the main-scene soak: freeze the
	# Salvage node and clear drops every half second; salvage is covered separately by
	# salvage_abuse.gd and the 5-minute soak_pools.gd.
	var salvage_drops := 0
	var on_drop := func(_d: Dictionary) -> void: salvage_drops += 1
	Ev.on("salvage_drop", on_drop)
	if cm.salvage != null:
		cm.salvage.set_physics_process(false)
		cm.salvage.clear()
	# Deterministic wave composition/timing; real auto waves + traders, sped up for the soak.
	director.auto_waves = true
	director.ambient_traders = true
	director._rng.seed = 0x50AC2EED
	director._seed_counter = 777
	director.first_wave_delay = 2.0
	director.min_interval = 30.0
	director.max_interval = 40.0
	# Small waves keep a 10-minute real-time run under the runner's 300 s watchdog while still
	# exercising every wave/despawn/split path repeatedly.
	director.base_strength = 1
	director.max_strength = 3
	director.growth_every = 50
	director.wave_timer = 2.0
	fx._rng.seed = 0xF00D5EED
	_rng_counter = 1
	_tick = 0
	_spawned_total = 0
	_cleared_total = 0
	_wave_log = []
	var forced_despawns := 0
	var respawns := 0
	var on_spawn := func(data: Dictionary) -> void:
		_spawned_total += 1
		var list_v: Variant = data.get("vessels", [])
		if list_v is Array:
			for v_v: Variant in (list_v as Array):
				if v_v is Vessel:
					_seed_combatant(v_v as Vessel, director)
		_wave_log.append("t%d:w%d(s%d)" % [_tick, _spawned_total, int(data.get("strength", 0))])
	var on_clear := func(_data: Dictionary) -> void:
		_cleared_total += 1
	Ev.on("wave_spawned", on_spawn)
	Ev.on("wave_cleared", on_clear)
	var input_actions: Array[String] = ["fire", "turn_left", "turn_right", "part_1"]
	if mode == "active":
		Input.action_press("fire")
		Input.action_press("part_1")
		Input.action_press("turn_right")
	# Player ship may be replaced by respawn; seed its controller when that happens.
	var last_player_vessel_id := 0
	var base_nodes: int = t.tree.get_node_count()
	var base_orphans: int = int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	var mem_start: int = int(Performance.get_monitor(Performance.MEMORY_STATIC))
	var max_vessels := 0
	var max_derelicts := 0
	var max_live := 0
	var max_wells := 0
	var max_pickups := 0
	var max_fx := 0
	var max_ctrl := 0
	var max_nodes := base_nodes
	var max_orphans := base_orphans
	var mem_end := mem_start
	var bad: Array = []
	var sum_ms := 0.0
	var worst_ms := 0.0
	var worst_tick := 0
	var samples: Array = []
	var ticks_done := 0
	var max_owned := 0
	for i in frames:
		_tick = i
		if i % 30 == 0 and cm.salvage != null and cm.salvage.pickup_count() > 0:
			cm.salvage.clear()
		# Death pause: emulate the death screen's respawn button.
		if t.tree.paused:
			if Game.player != null and is_instance_valid(Game.player) and Game.player.has_method("respawn"):
				Game.player.respawn()
				respawns += 1
		# Inputs: active mode turns left/right every 2 s while holding fire.
		if mode == "active":
			if i % 120 == 0:
				Input.action_release("turn_left")
				Input.action_release("turn_right")
				if (i / 120) % 2 == 0:
					Input.action_press("turn_right")
				else:
					Input.action_press("turn_left")
		# Static mode: extra waves at fixed points + periodic far-relocation of stale ships so the
		# director's despawn path runs repeatedly. Active mode only unsticks a stalled wave.
		if i > 0 and i % 3600 == 0:
			if mode == "static":
				if director._owned.size() < 12:
					var s_wave: int = 1 + (director.waves_spawned % 2)
					director.spawn_wave(s_wave, C.TEAM_PIRATE)
		if i > 0 and i % 300 == 0:
			var ppos: Vector2 = _player_pos()
			var age_limit: int = 2400 if mode == "static" else 3600
			for v_v: Variant in director._owned.duplicate():
				if not (v_v is Vessel) or not is_instance_valid(v_v):
					continue
				var v: Vessel = v_v
				if v.is_queued_for_deletion():
					continue
				var born: int = int(v.get_meta("soak_born", 0))
				if (i - born) > age_limit:
					v.global_position = ppos + Vector2(8000.0, 0.0)
					v.linear_velocity = Vector2.ZERO
					forced_despawns += 1
		var t0 := Time.get_ticks_usec()
		await t.step(1)
		var dt := float(Time.get_ticks_usec() - t0) / 1000.0
		sum_ms += dt
		if dt > worst_ms:
			worst_ms = dt
			worst_tick = i
		ticks_done += 1
		# Seed the player's controller once per ship instance.
		if Game.player != null and is_instance_valid(Game.player):
			var pv2: Variant = Game.player.get("vessel")
			if pv2 is Vessel and is_instance_valid(pv2):
				var pvv: Vessel = pv2 as Vessel
				var pid: int = pvv.get_instance_id()
				if pid != last_player_vessel_id:
					last_player_vessel_id = pid
					_seed_combatant(pvv, director)
		if i % 60 == 0 or i == frames - 1:
			var vessels: Array[Node] = t.tree.get_nodes_in_group("vessels")
			var n_vessels: int = vessels.size()
			var derelicts_now := 0
			for dv: Node in vessels:
				if dv is Vessel and (dv as Vessel).is_derelict:
					derelicts_now += 1
			max_derelicts = maxi(max_derelicts, derelicts_now)
			max_vessels = maxi(max_vessels, n_vessels)
			max_live = maxi(max_live, proj.active_count())
			max_wells = maxi(max_wells, proj.wells().size())
			var picks: int = cm.salvage.pickup_count()
			max_pickups = maxi(max_pickups, picks)
			var flive: int = fx.live_count()
			max_fx = maxi(max_fx, flive)
			max_ctrl = maxi(max_ctrl, cm.controllers.size())
			max_owned = maxi(max_owned, director._owned.size())
			var nodes_now: int = t.tree.get_node_count()
			max_nodes = maxi(max_nodes, nodes_now)
			var orph: int = int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
			max_orphans = maxi(max_orphans, orph)
			mem_end = int(Performance.get_monitor(Performance.MEMORY_STATIC))
			if proj.active_count() > Projectiles.CAPACITY:
				bad.append("live projectiles %d > cap at t%d" % [proj.active_count(), i])
			if flive > fx.capacity():
				bad.append("fx particles %d > cap %d at t%d" % [flive, fx.capacity(), i])
			if fx.arcs_active() > Fx.MAX_ARCS or fx.pending_count() > Fx.MAX_PENDING:
				bad.append("fx arcs/pending overflow at t%d" % i)
			if picks > Salvage.MAX_PICKUPS:
				bad.append("salvage pickups %d > cap at t%d" % [picks, i])
			if i % 180 == 0:
				var s: Dictionary = H.projectiles_sane(proj, "main soak t%d" % i)
				if not s.is_empty():
					bad.append(str(s))
				for vv: Node in vessels:
					if vv is Vessel and is_instance_valid(vv) and not H.state_finite(vv as Vessel):
						bad.append("non-finite vessel at t%d" % i)
						break
			if i % 600 == 0 or i == frames - 1:
				samples.append("t%d: v=%d derelict=%d proj=%d wells=%d sal=%d fx=%d ctrl=%d own=%d nodes=%d orph=%d mem=%.0fMB waves=%d/%d done=%d" % [i, n_vessels, derelicts_now, proj.active_count(), proj.wells().size(), picks, flive, cm.controllers.size(), director._owned.size(), nodes_now, orph, float(mem_end) / 1048576.0, _spawned_total, _cleared_total, ticks_done])
			if bad.size() >= 3:
				break
	var avg_ms := sum_ms / float(maxi(ticks_done, 1))
	# Release inputs.
	for a: String in input_actions:
		Input.action_release(a)
	Ev.off("wave_spawned", on_spawn)
	Ev.off("wave_cleared", on_clear)
	Ev.off("salvage_drop", on_drop)
	# Derelict fragments left by split wave ships (not tracked in director._owned).
	var derelicts_end := 0
	for n_v: Node in t.tree.get_nodes_in_group("vessels"):
		if n_v is Vessel and (n_v as Vessel).is_derelict:
			derelicts_end += 1
	print("   [soak_main] salvage drops=%d (cleared in isolation); derelict vessels at end=%d" % [salvage_drops, derelicts_end])
	# Count leftover node types before teardown.
	var live_vessels_end: int = t.tree.get_nodes_in_group("vessels").size()
	print("   [soak_main] mode=%s frames=%d (%.1f s sim) avg=%.2f ms/tick worst=%.2f ms@t%d waves spawned=%d cleared=%d forced_despawns=%d respawns=%d" % [mode, ticks_done, float(ticks_done) / 60.0, avg_ms, worst_ms, worst_tick, _spawned_total, _cleared_total, forced_despawns, respawns])
	print("   [soak_main] maxima: vessels=%d (derelicts %d) owned=%d projectiles=%d wells=%d salvage=%d fx=%d/%d controllers=%d nodes=%d (base %d) orphans=%d (base %d) mem %.1f->%.1f MB" % [max_vessels, max_derelicts, max_owned, max_live, max_wells, max_pickups, max_fx, fx.capacity(), max_ctrl, max_nodes, base_nodes, max_orphans, base_orphans, float(mem_start) / 1048576.0, float(mem_end) / 1048576.0])
	print("   [soak_main] waves: %s" % ", ".join(_wave_log.slice(0, 16)))
	for ln: Variant in samples:
		print("     ", ln)
	t.eq(bad, [], "main scene soak: no pool overflow, non-finite state or FX breach (bad=%s)" % str(bad.slice(0, 3)))
	t.gt(float(_spawned_total), 0.0, "AIDirector spawned real waves in the main scene (%d waves)" % _spawned_total)
	if frames >= 3600:
		t.gt(float(_spawned_total), 1.0, "waves kept coming over %d frames (spawned %d, cleared %d)" % [frames, _spawned_total, _cleared_total])
		t.gt(float(_cleared_total), 0.0, "at least one wave cleared/despawned over the long run (cleared %d)" % _cleared_total)
	t.ok(max_vessels <= 80, "vessel count stays bounded (%d max; despawn + wave pacing work)" % max_vessels)
	t.ok(max_owned <= 80, "director _owned stays bounded (%d max)" % max_owned)
	t.ok(max_live <= Projectiles.CAPACITY, "live projectiles stay under the pool cap (max %d)" % max_live)
	t.ok(max_wells <= 1024, "gravity wells stay bounded (max %d)" % max_wells)
	t.ok(max_pickups <= Salvage.MAX_PICKUPS, "salvage pickups stay capped (max %d)" % max_pickups)
	t.ok(max_nodes <= base_nodes + 500, "SceneTree node count stays bounded over the soak (base %d, max %d, end %d)" % [base_nodes, max_nodes, t.tree.get_node_count()])
	t.ok(max_orphans <= base_orphans + 80, "orphan nodes do not leak over the soak (base %d, max %d)" % [base_orphans, max_orphans])
	t.ok(float(max_ctrl) <= 90.0, "CombatManager controller map stays bounded (max %d)" % max_ctrl)
	t.lt(avg_ms, 14.0, "average frame cost stays within budget over the main-scene soak (avg %.2f ms/tick, worst %.2f ms)" % [avg_ms, worst_ms])
	# Teardown main and check we did not leave stray nodes in the tree.
	var root_before := t.tree.root.get_child_count()
	t.tree.root.remove_child(main)
	main.queue_free()
	await t.step(5)
	t.eq(t.tree.root.get_child_count(), root_before - 1, "main scene node removed cleanly from the root")
	t.ok(Game.main == null, "Game.main cleared after tearing the main scene down")
	Sfx.stop_all()
