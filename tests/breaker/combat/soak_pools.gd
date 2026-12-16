extends RefCounted
## Combat breaker long pool soak: one gravity/split gunboat firing non-stop plus periodic salvage
## drops for N physics frames (default 900 = 15 s; pass `--frames=18000` for 5 simulated minutes).
## Asserts projectile/well/salvage/FX pools, flat arrays and node counts stay bounded.

const H := preload("res://tests/breaker/combat/helpers.gd")

func _frames() -> int:
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--frames="):
			return maxi(1, int(a.substr(9)))
	return 900

func _soak_ship_design() -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "SoakGunboat"
	for y in 2:
		for x in 5:
			var uid: int = d.add_part("wpn_pulse", Vector2i(x, y), 0)
			d.parts[uid]["key"] = "part_1"
			d.parts[uid]["mods"] = [{"id": "split", "n": 1}, {"id": "gravity", "n": 1}, {"id": "fire", "n": 1}]
	for x in 8:
		d.add_part("reactor_s", Vector2i(x, 2), 0)
	for x in [8, 9]:
		d.add_part("radiator", Vector2i(x, 2), 0)
	for x in 8:
		d.add_part("reactor_s", Vector2i(x, 3), 0)
	for x in [8, 9]:
		d.add_part("radiator", Vector2i(x, 3), 0)
	d.add_part("cockpit", Vector2i(0, 4), 0)
	d.add_part("battery", Vector2i(1, 4), 0)
	for x in range(2, 10):
		d.add_part("radiator", Vector2i(x, 4), 0)
	return d

func _collector_design() -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "SoakCollector"
	d.add_part("cockpit", Vector2i(0, 0))
	d.add_part("tractor", Vector2i(1, 0))
	d.add_part("cargo_s", Vector2i(2, 0))
	d.add_part("hull", Vector2i(3, 0))
	return d

func run(t: TestCtx) -> void:
	var frames: int = _frames()
	await t.step(1)
	var w := H.make_world(t, "Soak_Pools")
	var cm := H.add_cm(w)
	var fx := Fx.new()
	fx.name = "Fx"
	w.add_child(fx)
	fx._rng.seed = 0x50AC
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	var salvage: Salvage = cm.salvage
	salvage.rng.seed = 0x5A1A6E
	proj.clear()
	salvage.clear()
	var shooter := H.spawn(w, _soak_ship_design(), Vector2.ZERO, C.TEAM_PLAYER)
	var collector := H.spawn(w, _collector_design(), Vector2(0, 600), C.TEAM_PLAYER, {"freeze": true})
	await t.step(2)
	var wc: WeaponController = cm.controller_for(shooter)
	t.eq(wc.weapon_count(), 10, "soak ship has 10 gravity/split guns")
	H.set_fire(shooter, true)
	var base_children: int = w.get_child_count()
	t.eq(base_children, 4, "setup: world holds CombatManager, Fx, shooter, collector")
	var base_nodes: int = t.tree.get_node_count()
	var base_pickups: int = salvage.get_child_count()
	var base_non_pickup_nodes: int = base_nodes - base_pickups
	var max_live := 0
	var max_wells := 0
	var max_pickups := 0
	var max_fx := 0
	var bad := ""
	var samples: Array = []
	var mem_mid := 0
	var mem_end := 0
	var mid_tick: int = maxi(1, frames / 3)
	for i in frames:
		await t.step(1)
		if i % 180 == 0:
			# Periodic salvage drop near the collector (tractor pulls what fits; the rest expires).
			for k in 5:
				Ev.emit("salvage_drop", {"pos": Vector2(150.0 + k * 6.0, 600.0), "part_def": "armor", "team": C.TEAM_PLAYER})
		var live: int = proj.active_count()
		var wells: int = proj.wells().size()
		var picks: int = salvage.pickup_count()
		var flive: int = fx.live_count()
		max_live = maxi(max_live, live)
		max_wells = maxi(max_wells, wells)
		max_pickups = maxi(max_pickups, picks)
		max_fx = maxi(max_fx, flive)
		if i == mid_tick:
			mem_mid = int(Performance.get_monitor(Performance.MEMORY_STATIC))
		if i % 300 == 0 or i == frames - 1:
			samples.append([i, live, wells, picks, flive, salvage.get_child_count(), w.get_child_count(), t.tree.get_node_count()])
			if live > Projectiles.CAPACITY:
				bad = "live %d > cap at frame %d" % [live, i]
			elif flive > fx.capacity():
				bad = "fx live %d > capacity at frame %d" % [flive, i]
			elif picks > Salvage.MAX_PICKUPS or salvage.get_child_count() != picks:
				bad = "pickups %d / sprites %d at frame %d" % [picks, salvage.get_child_count(), i]
			elif fx.arcs_active() > Fx.MAX_ARCS or fx.pending_count() > Fx.MAX_PENDING:
				bad = "fx arcs/pending overflow at frame %d" % i
			elif w.get_child_count() != base_children:
				bad = "world children changed: %d != %d at frame %d" % [w.get_child_count(), base_children, i]
			elif proj._pos.size() != Projectiles.CAPACITY or proj._ctx.size() != Projectiles.CAPACITY or proj._effects.size() != Projectiles.CAPACITY or proj._vel.size() != Projectiles.CAPACITY:
				bad = "projectile flat arrays resized at frame %d" % i
			elif salvage.pickups.size() > Salvage.MAX_PICKUPS:
				bad = "salvage array grew past cap at frame %d" % i
			elif not H.state_finite(shooter):
				bad = "shooter state non-finite at frame %d" % i
			if bad != "":
				break
		if i % 97 == 0:
			var s: Dictionary = H.projectiles_sane(proj, "soak tick %d" % i)
			if not s.is_empty():
				bad = str(s)
				break
	mem_end = int(Performance.get_monitor(Performance.MEMORY_STATIC))
	var nodes_end: int = t.tree.get_node_count()
	var non_pickup_nodes_end: int = nodes_end - salvage.get_child_count()
	H.set_fire(shooter, false)
	t.eq(bad, "", "pool soak over %d frames: no overflow, no resize, no node growth, finite state (bad=%s)" % [frames, bad])
	t.ok(max_live <= Projectiles.CAPACITY, "soak live projectiles stay under the cap (max %d/%d)" % [max_live, Projectiles.CAPACITY])
	t.ok(max_wells <= 512, "soak gravity wells stay bounded and expire (max %d)" % max_wells)
	t.ok(max_pickups <= Salvage.MAX_PICKUPS, "soak salvage pickups stay capped (max %d/%d)" % [max_pickups, Salvage.MAX_PICKUPS])
	t.ok(max_fx <= fx.capacity(), "soak FX particles stay capped (max %d/%d)" % [max_fx, fx.capacity()])
	t.ok(non_pickup_nodes_end - base_non_pickup_nodes <= 6, "non-salvage tree nodes do not grow over the soak (base %d -> end %d; total nodes %d -> %d incl. %d pickup sprites)" % [base_non_pickup_nodes, non_pickup_nodes_end, base_nodes, nodes_end, salvage.get_child_count()])
	t.ok(nodes_end - base_nodes <= Salvage.MAX_PICKUPS + 6, "total tree nodes bounded by the salvage cap (%d -> %d)" % [base_nodes, nodes_end])
	t.gt(float(wc.shots_fired), float(frames) * 0.2, "soak ship kept firing for the whole run (shots=%d)" % wc.shots_fired)
	print("   [soak_pools] frames=%d (%.1f s sim) shots=%d max_live=%d max_wells=%d max_pickups=%d max_fx=%d/%d static_mem_mid=%.1fMB end=%.1fMB nodes %d->%d" % [frames, float(frames) / 60.0, wc.shots_fired, max_live, max_wells, max_pickups, max_fx, fx.capacity(), float(mem_mid) / 1048576.0, float(mem_end) / 1048576.0, base_nodes, nodes_end])
	for sm_v: Variant in samples:
		var sm: Array = sm_v
		print("     frame %6d: live=%d wells=%d pickups=%d fx=%d sprites=%d world_children=%d tree_nodes=%d" % [int(sm[0]), int(sm[1]), int(sm[2]), int(sm[3]), int(sm[4]), int(sm[5]), int(sm[6]), int(sm[7])])
	proj.clear()
	salvage.clear()
	fx.queue_free()
	await H.free_world(t, w)
