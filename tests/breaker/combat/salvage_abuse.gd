extends RefCounted
## Combat breaker: salvage abuse (10,000-drop pile-ups, degenerate parts, cargo full/partial,
## multi-tractor contests, expiry mid-pull, duplicate collection, enemy drops, freed vessels).

const H := preload("res://tests/breaker/combat/helpers.gd")

var _events: Array = []

func run(t: TestCtx) -> void:
	await t.step(1)
	await _test_mass_drops(t)
	await _test_degenerate_pickups(t)
	await _test_cargo_full_and_partial(t)
	await _test_tractor_contest(t)
	await _test_tractor_disabled_mid_pull(t)
	await _test_expiry_mid_pull(t)
	await _test_duplicate_collection(t)
	await _test_enemy_drop_collected(t)
	await _test_freed_tractor_mid_pull(t)
	await _test_salvage_scan_cost(t)
	Sfx.stop_all()
	await t.step(2)

func _units(items: Dictionary) -> int:
	var n := 0
	for k_v: Variant in items:
		n += maxi(0, int(items[k_v]))
	return n

func _cargo_design(with_tractor: bool = false) -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "CargoTug" if with_tractor else "Hauler"
	d.add_part("cockpit", Vector2i(0, 0))
	if with_tractor:
		d.add_part("tractor", Vector2i(1, 0))
	d.add_part("cargo_s", Vector2i(2 if with_tractor else 1, 0))
	d.add_part("hull", Vector2i(3 if with_tractor else 2, 0))
	return d

func _new_cm(t: TestCtx, w: Node) -> CombatManager:
	var cm := H.add_cm(w)
	await t.step(1)
	cm.salvage.rng.seed = 0x5A1A6E
	return cm

# --- 10,000 drops at one point -----------------------------------------------------------------

func _test_mass_drops(t: TestCtx) -> void:
	var w := H.make_world(t, "Sal_Mass")
	var cm: CombatManager = await _new_cm(t, w)
	var salvage: Salvage = cm.salvage
	salvage.clear()
	var t0 := Time.get_ticks_usec()
	for i in 10000:
		salvage.spawn(Vector2(100, 100), "hull", C.TEAM_PIRATE)
	var ms := float(Time.get_ticks_usec() - t0) / 1000.0
	t.eq(salvage.pickup_count(), Salvage.MAX_PICKUPS, "10,000 drops at one point are capped at MAX_PICKUPS (500)")
	t.eq(salvage.get_child_count(), Salvage.MAX_PICKUPS, "salvage sprite child count stays capped at 500")
	t.ok(salvage.pickup_count() <= 500, "pickup count bound holds after mass drops")
	print("   [salvage] 10,000 spawns at one point: %.1f ms, %d pickups, %d sprite children" % [ms, salvage.pickup_count(), salvage.get_child_count()])
	# Event path also bounded.
	for i in 2000:
		Ev.emit("salvage_drop", {"pos": Vector2(50 + (i % 7), 60), "part_def": "armor", "team": C.TEAM_PIRATE})
	await t.step(1)
	t.eq(salvage.pickup_count(), Salvage.MAX_PICKUPS, "2,000 salvage_drop events keep the field capped at 500")
	t.eq(salvage.get_child_count(), Salvage.MAX_PICKUPS, "2,000 salvage_drop events keep sprite children capped at 500")
	t.ok(salvage.get_child_count() == salvage.pickup_count(), "sprite children match pickup count (no orphaned sprites)")
	# Every remaining pickup is a live sprite in the tree.
	var live_sprites := 0
	for c: Node in salvage.get_children():
		if c is Sprite2D and c.is_inside_tree():
			live_sprites += 1
	t.eq(live_sprites, salvage.pickup_count(), "every pickup owns one live Sprite2D")
	salvage.clear()
	await t.step(2)
	t.eq(salvage.pickup_count(), 0, "clear() empties the field")
	t.eq(salvage.get_child_count(), 0, "clear() removes all pickup sprites")
	await H.free_world(t, w)

# --- unknown / empty part pickups --------------------------------------------------------------

func _test_degenerate_pickups(t: TestCtx) -> void:
	var w := H.make_world(t, "Sal_Degenerate")
	var cm: CombatManager = await _new_cm(t, w)
	var salvage: Salvage = cm.salvage
	salvage.clear()
	var v := H.spawn(w, _cargo_design(), Vector2(0, 0), C.TEAM_PLAYER, {"freeze": true})
	await t.step(1)
	var pk: Dictionary = salvage.spawn(Vector2(0, 30), "no_such_part", C.TEAM_PIRATE)
	t.eq(salvage.pickup_count(), 1, "unknown part definition still spawns a pickup without crashing")
	t.eq(_units(pk.get("items", {})), 0, "unknown part pickup carries no items")
	var pk2: Dictionary = salvage.spawn(Vector2(0, -30), "", C.TEAM_NEUTRAL)
	t.eq(_units(pk2.get("items", {})), 0, "empty part definition pickup carries no items")
	# Collecting an empty pickup removes it without changing cargo or emitting cargo_collected.
	var got_events: Array = []
	var cb := func(d: Dictionary) -> void: got_events.append(d)
	Ev.on("cargo_collected", cb)
	await t.step(4)
	Ev.off("cargo_collected", cb)
	t.eq(salvage.pickup_count(), 0, "touching an empty pickup removes it")
	t.eq(v.cargo_used(), 0, "empty pickups never add cargo")
	t.eq(got_events.size(), 0, "empty pickups never emit cargo_collected")
	# A degenerate pickup far away expires normally if untouched.
	var pk3: Dictionary = salvage.spawn(Vector2(5000, 5000), "no_such_part", C.TEAM_PIRATE)
	pk3["age"] = 89.99
	await t.step(3)
	t.eq(salvage.pickup_count(), 0, "unknown-part pickup expires at its lifetime")
	await H.free_world(t, w)

# --- cargo full then partial collection --------------------------------------------------------

func _test_cargo_full_and_partial(t: TestCtx) -> void:
	var w := H.make_world(t, "Sal_Cargo")
	var cm: CombatManager = await _new_cm(t, w)
	var salvage: Salvage = cm.salvage
	salvage.clear()
	var v := H.spawn(w, _cargo_design(), Vector2(0, 0), C.TEAM_PLAYER, {"freeze": true})
	await t.step(1)
	var cap: int = int(v.stats.get("cargo_cap", 0.0))
	t.eq(cap, 24, "setup: cargo_s gives 24 cargo capacity")
	v.cargo["ferrite_plate"] = cap
	# Armor costs ferrite_plate 4 + titanium_alloy 2 -> 2 ferrite + 1 titanium (+ maybe part:armor).
	var pk: Dictionary = salvage.spawn(Vector2(70, 0), "armor", C.TEAM_PIRATE)
	var units0: int = _units(pk["items"])
	t.ok(units0 == 3 or units0 == 4, "armor pickup carries 3-4 units (got %d)" % units0)
	await t.step(10)
	t.eq(salvage.pickup_count(), 1, "full cargo does not collect a touching pickup")
	t.eq(v.cargo_used(), cap, "cargo stays exactly at capacity")
	# Free exactly one slot: only one unit is taken, the rest stays on the ground.
	v.cargo["ferrite_plate"] = cap - 1
	await t.step(6)
	var remaining: int = _units((salvage.pickups[0] as Dictionary)["items"]) if salvage.pickup_count() > 0 else 0
	t.eq(v.cargo_used(), cap, "one free slot takes exactly one unit (cargo full again)")
	t.eq(remaining, units0 - 1, "partial collection leaves the rest of the pickup on the ground (remaining %d of %d)" % [remaining, units0])
	t.eq(salvage.pickup_count(), 1, "partially collected pickup is not removed")
	# Empty the cargo: the remaining items are collected exactly (no loss, no duplication).
	var left_items: Dictionary = ((salvage.pickups[0] as Dictionary)["items"] as Dictionary).duplicate()
	v.cargo.clear()
	await t.step(10)
	t.eq(salvage.pickup_count(), 0, "remaining pickup is removed once fully collected")
	t.eq(v.cargo_used(), _units(left_items), "all remaining pickup units arrive in cargo, none lost or duplicated (%d == %d)" % [v.cargo_used(), _units(left_items)])
	for k_v: Variant in left_items:
		var k := str(k_v)
		t.eq(int(v.cargo.get(k, 0)), int(left_items[k_v]), "remaining salvage resource '%s' arrives in cargo intact" % k)
	t.gt(float(v.cargo.get("ferrite_plate", 0)), 0.0, "wrong resource: ferrite_plate should be in cargo after collecting armor salvage")
	t.ok(int(v.cargo.get("titanium_alloy", 0)) >= 1, "titanium_alloy from the armor salvage is in cargo")
	await H.free_world(t, w)

# --- several tractor ships contesting one pickup ------------------------------------------------

func _test_tractor_contest(t: TestCtx) -> void:
	var w := H.make_world(t, "Sal_Contest")
	var cm: CombatManager = await _new_cm(t, w)
	var salvage: Salvage = cm.salvage
	salvage.clear()
	var a := H.spawn(w, _cargo_design(true), Vector2(-230, 0), C.TEAM_PLAYER, {"freeze": true})
	var b := H.spawn(w, _cargo_design(true), Vector2(230, 0), C.TEAM_MERIDIAN, {"freeze": true})
	await t.step(1)
	var ev: Array = []
	var cb := func(d: Dictionary) -> void: ev.append(d)
	Ev.on("cargo_collected", cb)
	var pk: Dictionary = salvage.spawn(Vector2(0, 0), "armor", C.TEAM_PIRATE)
	var units0: int = _units(pk["items"])
	await t.step(60)
	Ev.off("cargo_collected", cb)
	t.eq(salvage.pickup_count(), 0, "contested pickup is collected by one of the two tractor ships")
	var total: int = a.cargo_used() + b.cargo_used()
	t.eq(total, units0, "exactly one ship gets the contested pickup (total %d of %d units, A=%d B=%d)" % [total, units0, a.cargo_used(), b.cargo_used()])
	t.ok((a.cargo_used() == units0 and b.cargo_used() == 0) or (b.cargo_used() == units0 and a.cargo_used() == 0), "no split/duplicate between contesting tractors")
	t.eq(ev.size(), 1, "cargo_collected fired exactly once for the contested pickup")
	# Contested pickup with the first ship's cargo full: the second ship still collects it.
	a.cargo.clear()
	b.cargo.clear()
	a.cargo["ferrite_plate"] = int(a.stats.get("cargo_cap", 0.0))
	await t.step(1)
	var pk2: Dictionary = salvage.spawn(Vector2(0, 0), "armor", C.TEAM_PIRATE)
	var units2: int = _units(pk2["items"])
	await t.step(60)
	t.eq(salvage.pickup_count(), 0, "pickup contested by a full-cargo tractor and a free tractor is collected")
	t.eq(b.cargo_used(), units2, "the free-cargo tractor gets the pickup when the other is full")
	t.eq(int(a.cargo.get("ferrite_plate", 0)), 24, "full-cargo tractor's cargo is untouched")
	# Pickup expiring while two tractors pull it.
	a.cargo.clear()
	b.cargo.clear()
	var pk3: Dictionary = salvage.spawn(Vector2(0, 0), "armor", C.TEAM_PIRATE)
	pk3["age"] = 89.96
	await t.step(5)
	t.eq(salvage.pickup_count(), 0, "contested pickup expires at its lifetime")
	t.eq(a.cargo_used() + b.cargo_used(), 0, "expired contested pickup is not collected after expiry (A=%d B=%d)" % [a.cargo_used(), b.cargo_used()])
	await H.free_world(t, w)

# --- tractor EMP-disabled mid-pull ------------------------------------------------------------

func _test_tractor_disabled_mid_pull(t: TestCtx) -> void:
	var w := H.make_world(t, "Sal_TractorOff")
	var cm: CombatManager = await _new_cm(t, w)
	var salvage: Salvage = cm.salvage
	salvage.clear()
	var v := H.spawn(w, _cargo_design(true), Vector2(-320, 0), C.TEAM_PLAYER, {"freeze": true})
	await t.step(1)
	var tractor_uid: int = v.design.part_at(Vector2i(1, 0))
	var pk: Dictionary = salvage.spawn(Vector2(0, 0), "armor", C.TEAM_PIRATE)
	await t.step(3)
	var pulled_vel: Vector2 = pk["vel"]
	var moved_toward := (pk["pos"] as Vector2).x < -0.5
	t.lt(float(pulled_vel.x), -100.0, "setup: pickup is being pulled toward the tractor ship at speed (vx=%.1f)" % pulled_vel.x)
	t.ok(moved_toward, "setup: pickup moved toward the tractor ship")
	# EMP-disable the tractor part mid-pull: the pull force stops (the pickup is no longer held at
	# 420 px/s toward the hull; its stored velocity decays), but it still coasts on momentum into
	# the documented 40 px touch radius and is collected as a touching pickup. This is recorded as
	# observed behaviour (not filed as a bug), so assert the pull stop and the touch collection.
	t.lt(float(pulled_vel.length()), 420.5, "tractor pull speed is 420 px/s while active")
	v.set_disabled(tractor_uid, 20.0)
	await t.step(2)
	var vel_after: float = (pk["vel"] as Vector2).length()
	var dist_now := _hull_distance_to(v, pk["pos"])
	t.lt(dist_now, 260.0, "setup: pickup is within tractor range at disable time (dist=%.1f)" % dist_now)
	t.ok(vel_after < 419.0, "EMP-disabling the tractor stops holding the pickup at 420 px/s (velocity decays to %.2f)" % vel_after)
	await t.step(40)
	t.eq(salvage.pickup_count(), 0, "coasting pickup reaches the hull's 40 px touch radius and is collected")
	t.gt(v.cargo_used(), 0, "coasting pickup delivers its cargo through the normal touch rule (cargo=%d)" % v.cargo_used())
	salvage.clear()
	await H.free_world(t, w)

func _hull_distance_to(v: Vessel, world_pos: Vector2) -> float:
	var local: Vector2 = v.global_transform.affine_inverse() * world_pos
	var b: Rect2i = v.design.bounds()
	var x0 := float(b.position.x) * 32.0
	var y0 := float(b.position.y) * 32.0
	var x1 := float(b.position.x + b.size.x) * 32.0
	var y1 := float(b.position.y + b.size.y) * 32.0
	var dx := local.x - clampf(local.x, x0, x1)
	var dy := local.y - clampf(local.y, y0, y1)
	return sqrt(dx * dx + dy * dy)

# --- pickups expiring mid-pull ------------------------------------------------------------------

func _test_expiry_mid_pull(t: TestCtx) -> void:
	var w := H.make_world(t, "Sal_Expiry")
	var cm: CombatManager = await _new_cm(t, w)
	var salvage: Salvage = cm.salvage
	salvage.clear()
	var v := H.spawn(w, _cargo_design(true), Vector2(-300, 0), C.TEAM_PLAYER, {"freeze": true})
	await t.step(1)
	var pk: Dictionary = salvage.spawn(Vector2(0, 0), "armor", C.TEAM_PIRATE)
	pk["age"] = 89.9
	await t.step(10)
	t.eq(salvage.pickup_count(), 0, "pickup reaching 90 s while being tractor-pulled is removed")
	t.eq(v.cargo_used(), 0, "pickup expiring mid-pull is never collected")
	# A pickup refreshed just before expiry is still collected normally.
	var pk2: Dictionary = salvage.spawn(Vector2(-100, 0), "hull", C.TEAM_PLAYER)
	pk2["age"] = 80.0
	var units2: int = _units(pk2["items"])
	await t.step(60)
	t.eq(salvage.pickup_count(), 0, "pickup pulled in well before its lifetime is collected")
	t.eq(v.cargo_used(), units2, "collected units match the pickup contents")
	await H.free_world(t, w)

# --- duplicate collection by two touching ships ------------------------------------------------

func _test_duplicate_collection(t: TestCtx) -> void:
	var w := H.make_world(t, "Sal_Duplicate")
	var cm: CombatManager = await _new_cm(t, w)
	var salvage: Salvage = cm.salvage
	salvage.clear()
	var a := H.spawn(w, _cargo_design(), Vector2(-40, 0), C.TEAM_PLAYER, {"freeze": true})
	var b := H.spawn(w, _cargo_design(), Vector2(40, 0), C.TEAM_MERIDIAN, {"freeze": true})
	await t.step(1)
	var ev: Array = []
	var cb := func(d: Dictionary) -> void: ev.append(d)
	Ev.on("cargo_collected", cb)
	var pk: Dictionary = salvage.spawn(Vector2(0, 0), "armor", C.TEAM_PIRATE)
	var units0: int = _units(pk["items"])
	await t.step(30)
	Ev.off("cargo_collected", cb)
	var total: int = a.cargo_used() + b.cargo_used()
	t.eq(total, units0, "two ships touching the same pickup collect it exactly once (total %d of %d)" % [total, units0])
	t.eq(ev.size(), 1, "cargo_collected fires once, not per touching ship")
	t.eq(salvage.pickup_count(), 0, "pickup removed after single collection")
	# Keep stepping with the stale dictionary reference: no second delivery, no crash.
	await t.step(30)
	t.eq(a.cargo_used() + b.cargo_used(), units0, "stale pickup dictionary cannot deliver twice")
	t.eq(salvage.pickup_count(), 0, "no pickup reappears from a stale reference")
	t.ok(ev.size() == 1, "sanity")
	await H.free_world(t, w)

# --- pickups from a destroyed enemy ship give the right resources ------------------------------

func _test_enemy_drop_collected(t: TestCtx) -> void:
	var w := H.make_world(t, "Sal_EnemyDrop")
	var cm: CombatManager = await _new_cm(t, w)
	var salvage: Salvage = cm.salvage
	salvage.clear()
	var player := H.spawn(w, _cargo_design(true), Vector2(0, 0), C.TEAM_PLAYER, {"freeze": true})
	var d := ShipDesign.new()
	d.name = "PirateArmor"
	d.add_part("cockpit", Vector2i(0, 0))
	d.add_part("hull", Vector2i(1, 0))
	d.add_part("armor", Vector2i(2, 0))
	var enemy := H.spawn(w, d, Vector2(250, 0), C.TEAM_PIRATE, {"freeze": true})
	await t.step(1)
	var armor_uid: int = enemy.design.part_at(Vector2i(2, 0))
	var drop_pos: Vector2 = enemy.part_world_pos(armor_uid)
	# Kill the armor plate through the real damage entry point.
	enemy.damage_part(armor_uid, 9999.0, "kinetic", drop_pos)
	t.eq(salvage.pickup_count(), 1, "destroying an enemy part drops one salvage pickup")
	await t.step(1)
	if salvage.pickup_count() == 1:
		var pk: Dictionary = salvage.pickups[0]
		var p: Vector2 = pk["pos"]
		t.ok(p.distance_to(drop_pos) < 8.0, "enemy pickup spawns at the destroyed armor part position (moved %.1f px in one drift/tractor tick)" % p.distance_to(drop_pos))
		t.eq(int(pk["team"]), C.TEAM_PIRATE, "enemy pickup records the pirate team")
		var items: Dictionary = pk["items"]
		t.eq(int(items.get("ferrite_plate", 0)), 2, "armor salvage carries half its ferrite_plate cost (2)")
		t.eq(int(items.get("titanium_alloy", 0)), 1, "armor salvage carries half its titanium_alloy cost (1)")
		var has_part := int(items.get("part:armor", 0))
		t.ok(has_part == 0 or has_part == 1, "armor part item is 0 or 1 (seeded 0x5A1A6E)")
		var want_total: int = 3 + has_part
		# Player ship's tractor reaches 250 px from its hull; warp the pickup into range.
		pk["pos"] = Vector2(110, 0)
		pk["vel"] = Vector2.ZERO
		await t.step(20)
		t.eq(salvage.pickup_count(), 0, "player collects enemy-dropped salvage")
		t.eq(player.cargo_used(), want_total, "player cargo received every resource unit from the enemy drop (want %d, got %d)" % [want_total, player.cargo_used()])
		t.eq(int(player.cargo.get("ferrite_plate", 0)), 2, "cargo ferrite_plate matches salvage")
		t.eq(int(player.cargo.get("titanium_alloy", 0)), 1, "cargo titanium_alloy matches salvage")
		t.eq(int(player.cargo.get("part:armor", 0)), has_part, "cargo part:armor matches salvage")
	await H.free_world(t, w)

# --- tractor vessel freed mid-pull -------------------------------------------------------------

# --- per-tick scan cost of salvage pickups against many multi-part vessels --------------------

func _big_cargo_ship() -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "BigHauler"
	for y in 7:
		for x in 7:
			if x == 3 and y == 3:
				d.add_part("cockpit", Vector2i(x, y))
			else:
				d.add_part("hull", Vector2i(x, y))
	d.add_part("cargo_s", Vector2i(7, 3))
	return d

func _measure_ms(t: TestCtx, n: int) -> float:
	var t0 := Time.get_ticks_usec()
	for i in n:
		await t.step(1)
	return float(Time.get_ticks_usec() - t0) / float(n) / 1000.0

func _test_salvage_scan_cost(t: TestCtx) -> void:
	var w := H.make_world(t, "Sal_ScanCost")
	var cm: CombatManager = await _new_cm(t, w)
	var salvage: Salvage = cm.salvage
	salvage.clear()
	var d := _big_cargo_ship()
	# 10 frozen 50-part haulers far from the pickup pile (same galaxy, no collection/pull).
	for i in 10:
		H.spawn(w, d, Vector2(3000.0 + float(i) * 900.0, 0.0), C.TEAM_PIRATE, {"freeze": true})
	await t.step(3)
	var ms_none: float = await _measure_ms(t, 30)
	for i in 20:
		salvage.spawn(Vector2(0, 0), "armor", C.TEAM_PIRATE)
	await t.step(1)
	var ms_20: float = await _measure_ms(t, 30)
	for i in 180:
		salvage.spawn(Vector2(0, 0), "armor", C.TEAM_PIRATE)
	await t.step(1)
	var ms_200: float = await _measure_ms(t, 30)
	print("   [salvage] scan cost: 10 vessels x 50 parts, pickups on the far side of the map: 0 pickups %.2f ms/tick, 20 pickups %.2f ms/tick, 200 pickups %.2f ms/tick" % [ms_none, ms_20, ms_200])
	t.ok(ms_200 < 4.0, "Salvage scan cost stays within budget for 200 distant pickups and 10 vessels x 50 parts (%.2f ms/tick; baseline without pickups %.2f ms/tick; 20 pickups %.2f ms/tick)" % [ms_200, ms_none, ms_20])
	salvage.clear()
	await H.free_world(t, w)

func _test_freed_tractor_mid_pull(t: TestCtx) -> void:
	var w := H.make_world(t, "Sal_FreedTractor")
	var cm: CombatManager = await _new_cm(t, w)
	var salvage: Salvage = cm.salvage
	salvage.clear()
	var v := H.spawn(w, _cargo_design(true), Vector2(-250, 0), C.TEAM_PLAYER, {"freeze": true})
	await t.step(1)
	var pk: Dictionary = salvage.spawn(Vector2(0, 0), "armor", C.TEAM_PIRATE)
	var units0: int = _units(pk["items"])
	await t.step(3)
	v.queue_free()
	await t.step(40)
	t.ok(salvage.pickup_count() == 1, "pickup remains in the world after the pulling tractor ship is freed (count=%d)" % salvage.pickup_count())
	if salvage.pickup_count() == 1:
		t.eq(_units((salvage.pickups[0] as Dictionary)["items"]), units0, "pickup contents survive its vessel being freed mid-pull")
	salvage.clear()
	await H.free_world(t, w)
