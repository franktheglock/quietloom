extends RefCounted
## Salvage tests: drops on part loss, item composition, tractor pull, touching, cargo capacity,
## expiry, glow sprites and the 20% part-item chance over many drops.

func run(t: TestCtx) -> void:
	await t.step(2)
	await _test_drop_on_part_loss(t)
	await _test_pickup_composition_all_parts(t)
	await _test_tractor_pull(t)
	await _test_touch_and_range(t)
	await _test_cargo_capacity(t)
	await _test_expiry(t)
	await _test_part_chance(t)

# --- helpers ---------------------------------------------------------------------------------

func _world(t: TestCtx) -> Node2D:
	var w := Node2D.new()
	w.name = "TestWorld_Salvage"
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

func _spawn(world: Node, design: ShipDesign, pos: Vector2, team: int = C.TEAM_PLAYER, frozen: bool = true) -> Vessel:
	var v := Vessel.new()
	world.add_child(v)
	v.setup(design, {"pos": pos, "team": team})
	if frozen:
		v.freeze_mode = RigidBody2D.FREEZE_MODE_STATIC
		v.freeze = true
		v.linear_velocity = Vector2.ZERO
		v.reset_physics_interpolation()
	return v

func _cargo_design() -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "Hauler"
	d.add_part("cockpit", Vector2i(0, 0))
	d.add_part("cargo_s", Vector2i(1, 0))
	d.add_part("hull", Vector2i(2, 0))
	return d

func _tractor_design() -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "Tug"
	d.add_part("cockpit", Vector2i(0, 0))
	d.add_part("tractor", Vector2i(1, 0))
	d.add_part("cargo_s", Vector2i(2, 0))
	return d

func _nearest_hull_point(v: Vessel, world_pos: Vector2) -> float:
	# Distance from world_pos to the vessel's hull rectangle (for placing pickups precisely).
	var local: Vector2 = v.global_transform.affine_inverse() * world_pos
	var b: Rect2i = v.design.bounds()
	var x0: float = float(b.position.x) * 32.0
	var y0: float = float(b.position.y) * 32.0
	var x1: float = float(b.position.x + b.size.x) * 32.0
	var y1: float = float(b.position.y + b.size.y) * 32.0
	var dx: float = local.x - clampf(local.x, x0, x1)
	var dy: float = local.y - clampf(local.y, y0, y1)
	return sqrt(dx * dx + dy * dy)

# --- drops on part loss ----------------------------------------------------------------------

func _test_drop_on_part_loss(t: TestCtx) -> void:
	var w := _world(t)
	var cm := _add_cm(w)
	await t.step(1)
	var salvage: Salvage = cm.salvage
	t.ok(salvage != null, "CombatManager owns a Salvage node")
	t.eq(salvage.pickup_count(), 0, "no pickups at start")
	# Armour plate costs ferrite_plate 4 + titanium_alloy 2 -> half = 2 ferrite_plate + 1 titanium_alloy.
	var d := ShipDesign.new()
	d.add_part("cockpit", Vector2i(0, 0))
	d.add_part("hull", Vector2i(1, 0))
	d.add_part("armor", Vector2i(2, 0))
	var v := _spawn(w, d, Vector2(300, 100))
	var armor_uid: int = v.design.part_at(Vector2i(2, 0))
	var drop_pos: Vector2 = v.part_world_pos(armor_uid)
	v.destroy_part(armor_uid, "test")
	await t.step(1)
	t.eq(salvage.pickup_count(), 1, "destroying a part drops one salvage pickup")
	if salvage.pickup_count() == 1:
		var pk: Dictionary = salvage.pickups[0]
		var pos: Vector2 = pk["pos"]
		t.ok(pos.distance_to(drop_pos) < 4.0, "pickup spawns at the destroyed part position")
		t.eq(int(pk["team"]), C.TEAM_PLAYER, "pickup remembers the team")
		var items: Dictionary = pk["items"]
		t.eq(int(items.get("ferrite_plate", 0)), 2, "half the ferrite_plate cost")
		t.eq(int(items.get("titanium_alloy", 0)), 1, "half the titanium_alloy cost")
		var part_qty: int = int(items.get("part:armor", 0))
		t.ok(part_qty == 0 or part_qty == 1, "part itself at most once")
		var total_units := 0
		for k: Variant in items:
			total_units += int(items[k])
		t.ok(total_units == 3 or total_units == 4, "pickup carries about half the cost (units=%d)" % total_units)
		# Glow sprite.
		var spr_v: Variant = pk.get("sprite", null)
		t.ok(spr_v is Sprite2D, "pickup has a glow sprite")
		if spr_v is Sprite2D:
			var spr: Sprite2D = spr_v
			t.ok(spr.texture != null, "glow sprite has a texture")
			t.ok(spr.material is CanvasItemMaterial and (spr.material as CanvasItemMaterial).blend_mode == CanvasItemMaterial.BLEND_MODE_ADD, "glow sprite is additive")
			t.ok(spr.is_inside_tree(), "glow sprite is in the tree")
	# Destroying another part via raw event also spawns a pickup (CombatManager forwards it).
	Ev.emit("salvage_drop", {"pos": Vector2(50, 60), "part_def": "hull", "team": C.TEAM_PIRATE})
	await t.step(1)
	t.eq(salvage.pickup_count(), 2, "salvage_drop event spawns a pickup")
	salvage.clear()
	t.eq(salvage.pickup_count(), 0, "clear removes every pickup")
	await _free_world(t, w)

# --- pickup composition for every part -------------------------------------------------------

func _test_pickup_composition_all_parts(t: TestCtx) -> void:
	var w := _world(t)
	var cm := _add_cm(w)
	await t.step(1)
	var salvage: Salvage = cm.salvage
	var bad_parts: Array[String] = []
	for id_v: Variant in DB.parts.keys():
		var part_id: String = str(id_v)
		var def: Dictionary = DB.part(part_id)
		var cost: Dictionary = def.get("cost", {})
		var pk: Dictionary = salvage.spawn(Vector2.ZERO, part_id, C.TEAM_NEUTRAL)
		var items: Dictionary = pk["items"]
		var best_res: String = ""
		var best_val: int = -1
		for r_v: Variant in cost.keys():
			var rid: String = str(r_v)
			var val: int = int(DB.res(rid).get("value", 0))
			if val > best_val:
				best_val = val
				best_res = rid
		var ok := true
		for r_v2: Variant in cost.keys():
			var rid2: String = str(r_v2)
			var have: int = int(items.get(rid2, 0))
			var want_half: int = int(cost[r_v2]) / 2
			if rid2 == best_res:
				# The most valuable resource is bumped up to at least one unit.
				if have < 1 or have > maxi(want_half, 1):
					ok = false
			elif have > want_half:
				ok = false
		for k_v: Variant in items.keys():
			var ks: String = str(k_v)
			if ks.begins_with("part:"):
				if ks != "part:" + part_id or int(items[k_v]) != 1:
					ok = false
			elif not cost.has(ks):
				ok = false
		if not ok:
			bad_parts.append(part_id)
	salvage.clear()
	t.eq(bad_parts.size(), 0, "every part drops <= half its cost and >= 1 of its most valuable resource (bad: %s)" % str(bad_parts))
	# Cheap single-resource parts still drop at least one unit.
	var pk_strut: Dictionary = salvage.spawn(Vector2.ZERO, "strut", C.TEAM_NEUTRAL)
	t.eq(int((pk_strut["items"] as Dictionary).get("ferrite_plate", 0)), 1, "strut (cost 1) drops one ferrite_plate")
	salvage.clear()
	await _free_world(t, w)

# --- tractor pull ----------------------------------------------------------------------------

func _test_tractor_pull(t: TestCtx) -> void:
	var w := _world(t)
	var cm := _add_cm(w)
	await t.step(1)
	var salvage: Salvage = cm.salvage
	var tug := _spawn(w, _tractor_design(), Vector2(0, 0), C.TEAM_PLAYER, true)
	await t.step(1)
	# Drop a pickup ~150 px to the right of the hull.
	var drop := Vector2(260, 0)
	var pk: Dictionary = salvage.spawn(drop, "hull", C.TEAM_PLAYER)
	pk["items"] = {"ferrite_plate": 2}
	pk["vel"] = Vector2.ZERO
	var d0: float = _nearest_hull_point(tug, pk["pos"] as Vector2)
	t.ok(d0 > 120.0 and d0 < 250.0, "pickup starts outside touch range but inside tractor range (%.1f px)" % d0)
	var events: Array = []
	var cb := func(dd: Dictionary) -> void: events.append(dd)
	Ev.on("cargo_collected", cb)
	var moved_closer := false
	var collected_tick := -1
	for tick in 40:
		await t.step(1)
		if salvage.pickup_count() == 0:
			collected_tick = tick
			break
		var pnow: Vector2 = salvage.pickups[0]["pos"]
		if _nearest_hull_point(tug, pnow) < d0 - 20.0:
			moved_closer = true
	Ev.off("cargo_collected", cb)
	t.ok(moved_closer, "tractor beam pulls the pickup toward the hull")
	t.ok(collected_tick >= 0, "tractor pulls the pickup in and collects it")
	t.eq(salvage.pickup_count(), 0, "pickup removed after collection")
	t.eq(int(tug.cargo.get("ferrite_plate", 0)), 2, "items moved into vessel cargo")
	t.eq(events.size(), 1, "cargo_collected emitted once")
	if events.size() == 1:
		var ev: Dictionary = events[0]
		t.eq(ev.get("vessel"), tug, "cargo_collected names the vessel")
		var got: Dictionary = ev.get("items", {})
		t.eq(int(got.get("ferrite_plate", 0)), 2, "cargo_collected lists the collected items")
	# A pickup beyond tractor range is not pulled.
	salvage.clear()
	tug.cargo.clear()
	var pk_far: Dictionary = salvage.spawn(Vector2(500, 0), "hull", C.TEAM_PLAYER)
	pk_far["vel"] = Vector2.ZERO
	var far_d: float = _nearest_hull_point(tug, pk_far["pos"] as Vector2)
	t.gt(far_d, 260.0, "test setup: pickup beyond tractor range (%.1f px)" % far_d)
	await t.step(30)
	t.eq(salvage.pickup_count(), 1, "pickup outside tractor range stays put")
	t.eq(tug.cargo_used(), 0, "nothing collected beyond tractor range")
	salvage.clear()
	await _free_world(t, w)

# --- touch / range without tractor -----------------------------------------------------------

func _test_touch_and_range(t: TestCtx) -> void:
	var w := _world(t)
	var cm := _add_cm(w)
	await t.step(1)
	var salvage: Salvage = cm.salvage
	var hauler := _spawn(w, _cargo_design(), Vector2(0, 0), C.TEAM_PLAYER, true)
	await t.step(1)
	# No tractor: a pickup 90 px away from the hull is not collected.
	var pk_mid: Dictionary = salvage.spawn(Vector2(180, 0), "hull", C.TEAM_PLAYER)
	pk_mid["vel"] = Vector2.ZERO
	pk_mid["items"] = {"ferrite_plate": 1}
	await t.step(20)
	t.eq(salvage.pickup_count(), 1, "without a tractor a pickup away from the hull is not collected")
	t.eq(hauler.cargo_used(), 0, "cargo still empty")
	# Move it to touch the hull (within 40 px): collected on the next tick.
	var hull_world: Vector2 = hauler.part_world_pos(hauler.design.part_at(Vector2i(2, 0)))
	var touch_pos := hull_world + Vector2(16 + 30, 0)   # 30 px from the hull edge
	pk_mid["pos"] = touch_pos
	pk_mid["prev"] = touch_pos
	var d_touch: float = _nearest_hull_point(hauler, touch_pos)
	t.ok(d_touch > 25.0 and d_touch <= 40.0, "test setup: pickup 30 px from the hull (%.1f)" % d_touch)
	await t.step(2)
	t.eq(salvage.pickup_count(), 0, "touching pickup (<= 40 px from hull) is collected without a tractor")
	t.eq(int(hauler.cargo.get("ferrite_plate", 0)), 1, "touched pickup's items went into cargo")
	# Just outside 40 px: not collected.
	var pk_out: Dictionary = salvage.spawn(hull_world + Vector2(16 + 62, 0), "hull", C.TEAM_PLAYER)
	pk_out["vel"] = Vector2.ZERO
	pk_out["items"] = {"ferrite_plate": 1}
	var d_out: float = _nearest_hull_point(hauler, pk_out["pos"] as Vector2)
	t.ok(d_out > 50.0 and d_out < 70.0, "test setup: pickup 62 px from hull (%.1f)" % d_out)
	await t.step(10)
	t.eq(salvage.pickup_count(), 1, "pickup outside the 40 px touch radius is not collected")
	# A vessel with no cargo capacity cannot collect even when touching.
	var d_nocargo := ShipDesign.new()
	d_nocargo.add_part("cockpit", Vector2i(0, 0))
	d_nocargo.add_part("hull", Vector2i(1, 0))
	var no_cargo := _spawn(w, d_nocargo, Vector2(500, 0), C.TEAM_PLAYER, true)
	await t.step(1)
	var hull2: Vector2 = no_cargo.part_world_pos(no_cargo.design.part_at(Vector2i(1, 0)))
	pk_out["pos"] = hull2 + Vector2(20, 0)
	pk_out["prev"] = pk_out["pos"]
	await t.step(3)
	t.eq(int(no_cargo.cargo_used()), 0, "vessel without cargo space collects nothing")
	t.eq(salvage.pickup_count(), 1, "pickup stays when the vessel has no cargo capacity")
	salvage.clear()
	await _free_world(t, w)

# --- cargo capacity --------------------------------------------------------------------------

func _test_cargo_capacity(t: TestCtx) -> void:
	var w := _world(t)
	var cm := _add_cm(w)
	await t.step(1)
	var salvage: Salvage = cm.salvage
	var hauler := _spawn(w, _cargo_design(), Vector2(0, 0), C.TEAM_PLAYER, true)
	await t.step(1)
	var cap: int = int(hauler.stats.get("cargo_cap", 0.0))
	t.eq(cap, 24, "test hauler has 24 cargo space")
	hauler.cargo["ferrite_plate"] = 23
	var hull_world: Vector2 = hauler.part_world_pos(hauler.design.part_at(Vector2i(1, 0)))
	var events: Array = []
	var cb := func(dd: Dictionary) -> void: events.append(dd)
	Ev.on("cargo_collected", cb)
	var pk: Dictionary = salvage.spawn(hull_world + Vector2(0, 60), "hull", C.TEAM_PLAYER)
	pk["pos"] = hull_world + Vector2(0, 50)   # 18 px below the hull: touching
	pk["vel"] = Vector2.ZERO
	pk["items"] = {"ferrite_plate": 2}
	await t.step(2)
	t.eq(hauler.cargo_used(), 24, "cargo filled up to its capacity, never beyond")
	t.eq(int(hauler.cargo.get("ferrite_plate", 0)), 24, "only one unit fit into the last free slot")
	t.eq(salvage.pickup_count(), 1, "pickup stays with its remaining unit")
	if salvage.pickup_count() == 1:
		t.eq(int((salvage.pickups[0]["items"] as Dictionary).get("ferrite_plate", 0)), 1, "remaining unit kept on the pickup")
	t.eq(events.size(), 1, "one cargo_collected event for the partial pickup")
	if events.size() == 1:
		var got: Dictionary = (events[0] as Dictionary).get("items", {})
		t.eq(int(got.get("ferrite_plate", 0)), 1, "event reports exactly the collected amount")
	# Still full: nothing more is collected.
	await t.step(10)
	t.eq(salvage.pickup_count(), 1, "full vessel cannot collect the rest")
	# Free some space -> the remainder is collected.
	hauler.cargo["ferrite_plate"] = 19
	await t.step(2)
	t.eq(salvage.pickup_count(), 0, "pickup collected once space frees up")
	t.eq(int(hauler.cargo.get("ferrite_plate", 0)), 20, "remaining unit added to cargo")
	t.eq(events.size(), 2, "second cargo_collected event for the remainder")
	Ev.off("cargo_collected", cb)
	t.ok(float(hauler.cargo_used()) <= float(cap), "cargo never exceeds capacity")
	salvage.clear()
	await _free_world(t, w)

# --- expiry ----------------------------------------------------------------------------------

func _test_expiry(t: TestCtx) -> void:
	var w := _world(t)
	var cm := _add_cm(w)
	await t.step(1)
	var salvage: Salvage = cm.salvage
	var pk: Dictionary = salvage.spawn(Vector2(1000, 1000), "hull", C.TEAM_NEUTRAL)
	pk["age"] = 89.5
	pk["vel"] = Vector2.ZERO
	await t.step(20)
	t.eq(salvage.pickup_count(), 1, "pickup still alive at 89.85 s")
	t.ok(float(pk["age"]) > 89.8 and float(pk["age"]) < 90.0, "age counts up")
	await t.step(20)
	t.eq(salvage.pickup_count(), 0, "pickup expires after 90 s")
	t.eq(salvage.get_child_count(), 0, "expired pickup's glow sprite was freed")
	# Drift moves pickups over time.
	var pk2: Dictionary = salvage.spawn(Vector2(0, 0), "hull", C.TEAM_NEUTRAL)
	var p0: Vector2 = pk2["pos"]
	var v0: Vector2 = pk2["vel"]
	t.gt(v0.length(), 1.0, "pickup starts with a drift velocity")
	await t.step(30)
	var p1: Vector2 = pk2["pos"]
	t.gt(p1.distance_to(p0), 1.0, "pickup drifts over time")
	t.lt((pk2["vel"] as Vector2).length(), v0.length(), "drift slows down with damping")
	salvage.clear()
	await _free_world(t, w)

# --- 20% part chance -------------------------------------------------------------------------

func _test_part_chance(t: TestCtx) -> void:
	var w := _world(t)
	var cm := _add_cm(w)
	await t.step(1)
	var salvage: Salvage = cm.salvage
	var total_drops := 0
	var part_drops := 0
	var non_part_bad := 0
	for batch in 4:
		salvage.clear()
		for i in 400:
			var pk: Dictionary = salvage.spawn(Vector2.ZERO, "hull", C.TEAM_NEUTRAL)
			var items: Dictionary = pk["items"]
			var has_part: bool = int(items.get("part:hull", 0)) > 0
			if has_part:
				part_drops += 1
				if int(items.get("part:hull", 0)) != 1:
					non_part_bad += 1
			if int(items.get("ferrite_plate", 0)) != 1:
				non_part_bad += 1
			total_drops += 1
	salvage.clear()
	t.eq(total_drops, 1600, "1600 hull drops observed")
	t.eq(non_part_bad, 0, "every hull pickup has 1 ferrite_plate and at most one part:hull")
	var ratio: float = float(part_drops) / float(total_drops)
	print("   [salvage] part:hull dropped %d / %d = %.3f" % [part_drops, total_drops, ratio])
	t.ok(ratio > 0.16 and ratio < 0.24, "part item drops about 20%% of the time (got %.3f)" % ratio)
	# Other parts use their own id.
	var armor_part_hits := 0
	for i in 300:
		var pk2: Dictionary = salvage.spawn(Vector2.ZERO, "armor", C.TEAM_NEUTRAL)
		var items2: Dictionary = pk2["items"]
		if items2.has("part:armor"):
			armor_part_hits += 1
		if items2.has("part:hull"):
			t.ok(false, "armor pickup never carries part:hull")
			break
	t.ok(armor_part_hits > 0 and armor_part_hits < 120, "part:armor chance is in a sane range (%d / 300)" % armor_part_hits)
	salvage.clear()
	await t.step(2)
	# Sprites are freed when pickups are cleared.
	t.eq(salvage.get_child_count(), 0, "no leftover glow sprites after clear")
	await _free_world(t, w)
