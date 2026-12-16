extends RefCounted
## Mission board tests: deterministic offers per station/seed/epoch/level, reputation availability
## and offer bonus, max 4 active, all six types generating/accepting/progressing/completing/
## turning in (deliver, hunt/bounty, mine, survey, salvage, escort), abandon, expire, save/load,
## and real-main escort hauler / bounty target vessel integration.

const MAIN_SCENE := "res://src/main.tscn"

var _world: Node2D = null
var _events: Dictionary = {}
var _main: Node = null

func _record(ev_name: String, d: Dictionary) -> void:
	if not _events.has(ev_name):
		_events[ev_name] = []
	(_events[ev_name] as Array).append(d.duplicate(true))

func _on_accepted(d: Dictionary) -> void:
	_record("mission_accepted", d)

func _on_updated(d: Dictionary) -> void:
	_record("mission_updated", d)

func _on_completed(d: Dictionary) -> void:
	_record("mission_completed", d)

func _on_failed(d: Dictionary) -> void:
	_record("mission_failed", d)

func _on_abandoned(d: Dictionary) -> void:
	_record("mission_abandoned", d)

func _count(ev_name: String) -> int:
	if not _events.has(ev_name):
		return 0
	return (_events[ev_name] as Array).size()

func run(t: TestCtx) -> void:
	await t.step(1)
	Ev.on("mission_accepted", _on_accepted)
	Ev.on("mission_updated", _on_updated)
	Ev.on("mission_completed", _on_completed)
	Ev.on("mission_failed", _on_failed)
	Ev.on("mission_abandoned", _on_abandoned)
	_world = Node2D.new()
	_world.name = "MissionTestWorld"
	t.tree.root.add_child(_world)
	var prev_seed := Game.galaxy_seed
	Game.galaxy_seed = Galaxy.DEFAULT_SEED
	var prev_time := Game.time

	var rep := ReputationManager.new(false)
	var inv := Inventory.new(false)
	var mm := MissionManager.new(rep, false)
	mm.inventory = inv
	_test_deterministic_offers(t, mm, rep)
	_test_limit_and_abandon_expire(t, mm, rep, inv)
	await _test_deliver(t, mm, rep, inv)
	await _test_hunt(t, mm, rep, inv)
	await _test_mine(t, mm, rep, inv)
	await _test_survey(t, mm, rep, inv)
	await _test_salvage(t, mm, rep, inv)
	_test_save_load(t, mm, rep, inv)
	Game.time = prev_time
	mm.dispose()
	rep.dispose()
	if _world != null and is_instance_valid(_world):
		_world.queue_free()
	await t.step(1)
	await _test_main_integration(t, rep, inv)
	Ev.off("mission_accepted", _on_accepted)
	Ev.off("mission_updated", _on_updated)
	Ev.off("mission_completed", _on_completed)
	Ev.off("mission_failed", _on_failed)
	Ev.off("mission_abandoned", _on_abandoned)
	Game.galaxy_seed = prev_seed
	Game.time = prev_time
	t.release_all()
	if t.tree.paused:
		t.tree.paused = false
	await t.step(2)

func _station(key_sid: int = 7, stid: int = 0, faction: String = "meridian", economy: String = "industrial") -> Dictionary:
	return {
		"system_id": key_sid, "station_id": stid, "name": "Board Station %d.%d" % [key_sid, stid],
		"faction": faction, "economy": economy, "services": ["market", "missions"],
	}

func _find_offer(mm: MissionManager, station: Variant, mtype: String, want_bounty: bool = false, skip_taken: bool = false) -> Dictionary:
	for epoch in range(0, 60):
		var offers := mm.generate_offers(station, epoch)
		for o_v: Variant in offers:
			if not (o_v is Dictionary):
				continue
			var o: Dictionary = o_v as Dictionary
			if str(o.get("type", "")) != mtype:
				continue
			if want_bounty and not bool(o.get("bounty", false)):
				continue
			if skip_taken and mm.taken.has(str(o.get("id", ""))):
				continue
			return o
	return {}

func _make_vessel(team: int, nm: String = "Target") -> Vessel:
	var v := Vessel.new()
	v.name = nm
	_world.add_child(v)
	v.setup(ExampleDesigns.starter_ship(), {"team": team, "pos": Vector2(6000.0, 6000.0)})
	v.is_derelict = false
	return v

func _test_deterministic_offers(t: TestCtx, mm: MissionManager, rep: ReputationManager) -> void:
	var st := _station()
	var a := mm.generate_offers(st, 0)
	var b := mm.generate_offers(st, 0)
	t.gt(a.size(), 1, "offers generated for a station")
	t.eq(JSON.stringify(a), JSON.stringify(b), "offers are deterministic for the same station/seed/epoch")
	var c := mm.generate_offers(st, 1)
	t.ne(JSON.stringify(a), JSON.stringify(c), "a different epoch rotates the offers")
	var d := mm.generate_offers(_station(8, 0), 0)
	t.ne(JSON.stringify(a), JSON.stringify(d), "a different station gets different offers")
	var types: Dictionary = {}
	var ids: Dictionary = {}
	var valid_common := true
	for ov: Variant in a:
		var o: Dictionary = ov as Dictionary
		types[str(o.get("type", ""))] = true
		ids[str(o.get("id", ""))] = true
		if int(o.get("reward_credits", 0)) <= 0 or int(o.get("goal", 0)) <= 0 or int(o.get("reward_rep", 0)) <= 0 or str(o.get("objective", "")) == "" or str(o.get("desc", "")) == "":
			valid_common = false
		if str(o.get("giver_faction", "")) != "meridian" or int(o.get("giver_sid", -1)) != 7:
			valid_common = false
	t.ok(valid_common, "offers carry rewards, goal, objective, description and giver info")
	t.eq(ids.size(), a.size(), "offer ids are unique")
	# Across epochs all six mission types can be generated.
	var all_types: Dictionary = {}
	for epoch in range(0, 30):
		for ov2: Variant in mm.generate_offers(st, epoch):
			all_types[str((ov2 as Dictionary).get("type", ""))] = true
	for ty: String in MissionManager.TYPES:
		t.ok(all_types.has(ty), "mission type '%s' is generated by boards" % ty)
	# Offer count scales with reputation (extra slots for friendly/allied).
	var neutral_n := mm.offer_count_for(st)
	var neutral_offers_raw := mm.generate_offers(st, 0)
	var neutral_offers := neutral_offers_raw.size()
	var neutral_reward := 0
	for ov4: Variant in neutral_offers_raw:
		if str((ov4 as Dictionary).get("type", "")) == "deliver":
			neutral_reward = int((ov4 as Dictionary).get("reward_credits", 0))
	rep.set_rep("meridian", 600)
	var allied_n := mm.offer_count_for(st)
	t.gt(float(allied_n), float(neutral_n), "high standing unlocks extra contract offers")
	var allied_offers := mm.generate_offers(st, 0)
	t.gt(float(allied_offers.size()), float(neutral_offers), "allied board lists more offers")
	var allied_reward := 0
	for ov3: Variant in allied_offers:
		if str((ov3 as Dictionary).get("type", "")) == "deliver":
			allied_reward = int((ov3 as Dictionary).get("reward_credits", 0))
	t.gt(float(allied_reward), float(neutral_reward), "allied reputation raises contract rewards")
	# Hostile / embargoed faction boards offer nothing.
	rep.set_rep("meridian", -500)
	t.eq(mm.generate_offers(st, 0).size(), 0, "hostile faction board offers no contracts")
	t.eq(mm.offers_for_station(st).size(), 0, "offers_for_station refuses hostile faction")
	rep.set_rep("meridian", -200)
	t.eq(mm.generate_offers(st, 0).size(), 0, "embargoed faction board offers no contracts")
	rep.set_rep("meridian", 0)
	# No missions service -> no offers.
	var dry := {"system_id": 7, "station_id": 0, "name": "Dry", "faction": "meridian", "economy": "core", "services": ["market"]}
	t.eq(mm.generate_offers(dry, 0).size(), 0, "station without missions service has no board")
	# Bounty contracts exist and carry a named target + extra reward.
	var bounty := _find_offer(mm, st, "hunt", true)
	t.ok(not bounty.is_empty(), "bounty hunt contracts are generated")
	if not bounty.is_empty():
		t.eq(bool(bounty.get("bounty", false)), true, "bounty offer flagged as bounty")
		var tv: Dictionary = bounty.get("target", {}) as Dictionary
		t.ok(str(tv.get("target_name", "")) != "", "bounty names a target")
		t.ok(str(bounty.get("title", "")).find("Bounty") >= 0, "bounty title is marked Bounty")
		t.gt(float(bounty.get("reward_credits", 0)), 60.0, "bounty pays a reward")
	# offers_for_station filters taken offers and caches per TTL.
	var offers := mm.offers_for_station(st)
	t.gt(offers.size(), 0, "offers_for_station lists offers")
	if not offers.is_empty():
		var offer0: Dictionary = offers[0]
		mm.taken[str(offer0.get("id", ""))] = true
		var offers2 := mm.offers_for_station(st)
		var hidden := true
		for ov5: Variant in offers2:
			if str((ov5 as Dictionary).get("id", "")) == str(offer0.get("id", "")):
				hidden = false
		t.ok(hidden, "taken offers disappear from the board")
		mm.taken.clear()

func _test_limit_and_abandon_expire(t: TestCtx, mm: MissionManager, rep: ReputationManager, inv: Inventory) -> void:
	mm.reset()
	rep.set_rep("meridian", 0)
	inv.bank.clear()
	inv.credits = 0
	# Max 4 active.
	var accepted := 0
	for i in 6:
		var st := _station(7 + i, 0)
		var offer := _find_offer(mm, st, "deliver")
		if offer.is_empty():
			offer = _find_offer(mm, st, "mine")
		if offer.is_empty():
			continue
		var res := mm.accept_offer(offer, st)
		if accepted < 4:
			t.eq(bool(res.get("ok", false)), true, "accept #%d succeeds while below cap" % (accepted + 1))
			accepted += 1
		else:
			t.eq(bool(res.get("ok", true)), false, "5th active contract is refused")
			t.ok(str(res.get("reason", "")).find("4") >= 0 or str(res.get("reason", "")).find("active") >= 0, "cap refusal explains the limit (%s)" % str(res.get("reason", "")))
	t.eq(accepted, 4, "accepted exactly 4 contracts")
	t.eq(mm.active_count(), 4, "active count is 4")
	t.eq(mm.max_active(), 4, "max active is 4")
	# Duplicate accept refused.
	if not mm.active.is_empty():
		var first: Dictionary = mm.active[0]
		var dup := mm.accept_offer(first, _station(7, 0))
		t.eq(bool(dup.get("ok", true)), false, "accepting an active contract again is refused")
	# Abandon one.
	var abandon_id := str((mm.active[0] as Dictionary).get("id", ""))
	var abandon_faction := str((mm.active[0] as Dictionary).get("giver_faction", "none"))
	var rep_before := rep.rep(abandon_faction)
	_events.clear()
	var ab := mm.abandon_mission(abandon_id)
	t.eq(bool(ab.get("ok", false)), true, "abandon_mission succeeds")
	t.eq(mm.active_count(), 3, "abandoned contract leaves active list")
	t.eq(rep.rep(abandon_faction), rep_before + int(ab.get("rep_delta", 0)), "abandon applies reputation penalty")
	t.ok(t.lt(float(ab.get("rep_delta", 0)), 0.0), "abandon penalty is negative")
	t.eq(_count("mission_abandoned"), 1, "mission_abandoned event emitted")
	t.eq(bool(mm.abandon_mission(abandon_id).get("ok", true)), false, "abandoning twice fails")
	var hist_v: Variant = mm.history[mm.history.size() - 1]
	t.eq(str((hist_v as Dictionary).get("state", "")), "abandoned", "abandoned contract recorded in history")
	# Cleanup remaining actives, then test expiry on a single fresh contract.
	for m_v: Variant in mm.active.duplicate():
		mm.abandon_mission(str((m_v as Dictionary).get("id", "")))
	t.eq(mm.active_count(), 0, "all clean")
	mm.reset()
	rep.set_rep("meridian", 0)
	var exp_offer := _find_offer(mm, _station(7, 0), "deliver")
	if exp_offer.is_empty():
		exp_offer = _find_offer(mm, _station(7, 0), "hunt")
	t.ok(not exp_offer.is_empty(), "expiry fixture offer found")
	if not exp_offer.is_empty():
		var acc_e := mm.accept_offer(exp_offer, _station(7, 0))
		t.eq(bool(acc_e.get("ok", false)), true, "expiry fixture accepted")
		var tid := str(exp_offer.get("id", ""))
		var tl := float(exp_offer.get("time_limit", 60.0))
		var tfac := str(exp_offer.get("giver_faction", "none"))
		var rep_pre := rep.rep(tfac)
		_events.clear()
		Game.time += tl + 10.0
		mm.update(0.0)
		t.eq(mm.is_mission_active(tid), false, "expired contract leaves active list")
		t.eq(_count("mission_failed"), 1, "mission_failed event emitted on expiry")
		if _count("mission_failed") > 0:
			t.eq(str(((_events["mission_failed"] as Array)[0] as Dictionary).get("reason", "")), "expired", "expiry reason is expired")
		t.lt(float(rep.rep(tfac)), float(rep_pre), "expiry applies a reputation penalty")
		var hlast: Variant = mm.history[mm.history.size() - 1]
		t.eq(str((hlast as Dictionary).get("state", "")), "failed", "expired contract recorded as failed")
		Game.time -= tl + 10.0
	mm.reset()
	rep.set_rep("meridian", 0)
	rep.set_rep("rust", 0)
	rep.set_rep("vael", 0)
	rep.set_rep("korrun", 0)

func _test_deliver(t: TestCtx, mm: MissionManager, rep: ReputationManager, inv: Inventory) -> void:
	mm.reset()
	rep.set_rep("meridian", 0)
	inv.bank.clear()
	inv.credits = 0
	var st := _station(7, 0)
	var offer := _find_offer(mm, st, "deliver")
	t.ok(not offer.is_empty(), "deliver offer generated")
	if offer.is_empty():
		return
	var tv: Dictionary = offer.get("target", {}) as Dictionary
	var item := str(tv.get("item", ""))
	var qty := int(tv.get("qty", 0))
	t.gt(float(qty), 0.0, "deliver requires a positive cargo quantity")
	var dest_name := str(tv.get("dest_station_name", ""))
	t.ok(dest_name != "", "deliver names destination station")
	var acc := mm.accept_offer(offer, st)
	t.eq(bool(acc.get("ok", false)), true, "deliver offer accepted")
	var id := str(offer.get("id", ""))
	_events.clear()
	inv.add(item, qty - 1)
	mm.update(0.0)
	var m := mm.mission_by_id(id)
	t.eq(int(m.get("progress", -1)), qty - 1, "deliver progress tracks held cargo")
	t.eq(str(m.get("state", "")), "active", "deliver stays active while short of cargo")
	inv.add(item, 1)
	mm.update(0.0)
	m = mm.mission_by_id(id)
	t.eq(int(m.get("progress", -1)), qty, "deliver progress reaches goal with cargo")
	t.eq(str(m.get("state", "")), "ready", "deliver becomes ready at full cargo")
	t.ok(_count("mission_updated") > 0, "mission_updated emitted on deliver progress")
	# Wrong station cannot turn in.
	var wrong_st := _station(8, 0)
	t.eq(bool(mm.can_turn_in(id, wrong_st).get("ok", true)), false, "deliver must be handed in at destination")
	t.eq(bool(mm.turn_in(id, wrong_st).get("ok", true)), false, "turn_in at wrong station refused")
	# Turn in at destination.
	var credits_before := inv.credits
	var rep_before := rep.rep("meridian")
	var reward := int(m.get("reward_credits", 0))
	var rep_reward := int(m.get("reward_rep", 0))
	var turn := mm.turn_in(id, st)
	t.eq(bool(turn.get("ok", false)), true, "deliver turn_in succeeds")
	t.eq(inv.count(item), 0, "delivery consumes the hauled resource")
	t.eq(inv.credits, credits_before + reward, "delivery pays the credit reward")
	t.eq(rep.rep("meridian"), rep_before + rep_reward, "delivery pays reputation")
	t.eq(mm.is_mission_active(id), false, "completed deliver leaves active list")
	t.ok(_count("mission_completed") >= 1, "mission_completed event emitted")
	var h: Variant = mm.history[mm.history.size() - 1]
	t.eq(str((h as Dictionary).get("state", "")), "completed", "completed deliver in history")
	# insufficient resource at turn in stays active
	mm.reset()
	rep.set_rep("meridian", 0)
	var offer2 := _find_offer(mm, st, "deliver")
	if not offer2.is_empty():
		mm.accept_offer(offer2, st)
		var id2 := str(offer2.get("id", ""))
		var tv2: Dictionary = offer2.get("target", {}) as Dictionary
		inv.add(str(tv2.get("item", "")), int(tv2.get("qty", 1)))
		mm.update(0.0)
		inv.remove(str(tv2.get("item", "")), 1)
		var fail_turn := mm.turn_in(id2, st)
		t.eq(bool(fail_turn.get("ok", true)), false, "deliver turn_in refused if cargo was spent")
		t.eq(mm.is_mission_active(id2), true, "failed turn in leaves contract active")
		mm.abandon_mission(id2)
	# Blueprint reward: a completed contract can unlock a locked ship part blueprint.
	mm.reset()
	rep.set_rep("meridian", 0)
	inv.bank.clear()
	inv.credits = 0
	inv.unlocked.erase("warp_drive")
	t.eq(inv.available("warp_drive"), false, "warp_drive blueprint locked before reward test")
	var bp_offer := _find_offer(mm, st, "deliver")
	if not bp_offer.is_empty():
		bp_offer["reward_blueprint"] = "warp_drive"
		var bp_acc := mm.accept_offer(bp_offer, st)
		t.eq(bool(bp_acc.get("ok", false)), true, "blueprint-reward contract accepted")
		var bp_id := str(bp_offer.get("id", ""))
		var bp_tv: Dictionary = bp_offer.get("target", {}) as Dictionary
		inv.add(str(bp_tv.get("item", "")), int(bp_tv.get("qty", 1)))
		mm.update(0.0)
		var bp_turn := mm.turn_in(bp_id, st)
		t.eq(bool(bp_turn.get("ok", false)), true, "blueprint-reward contract turns in")
		t.eq(inv.available("warp_drive"), true, "contract turn-in unlocks the blueprint reward")
	inv.bank.clear()

func _test_hunt(t: TestCtx, mm: MissionManager, rep: ReputationManager, inv: Inventory) -> void:
	mm.reset()
	rep.set_rep("meridian", 0)
	rep.set_rep("rust", 0)
	rep.set_rep("vael", 0)
	rep.set_rep("korrun", 0)
	inv.bank.clear()
	inv.credits = 0
	var st := _station(7, 0)
	var offer := _find_offer(mm, st, "hunt")
	t.ok(not offer.is_empty(), "hunt offer generated")
	if offer.is_empty():
		return
	var tv: Dictionary = offer.get("target", {}) as Dictionary
	var team := int(tv.get("team", C.TEAM_PIRATE))
	var goal := int(offer.get("goal", 1))
	var acc := mm.accept_offer(offer, st)
	t.eq(bool(acc.get("ok", false)), true, "hunt offer accepted")
	var id := str(offer.get("id", ""))
	_events.clear()
	for i in goal:
		var victim := _make_vessel(team, "HuntTarget%d" % i)
		Ev.emit("vessel_destroyed", {"vessel": victim})
		victim.queue_free()
		await t.step(1)
		var m := mm.mission_by_id(id)
		t.eq(int(m.get("progress", -1)), i + 1, "hunt kill %d advances progress" % (i + 1))
	var m2 := mm.mission_by_id(id)
	t.eq(str(m2.get("state", "")), "ready", "hunt becomes ready after goal kills")
	var rep_gain_faction := str(m2.get("giver_faction", "meridian"))
	var rep_before := rep.rep(rep_gain_faction)
	var reward := int(m2.get("reward_credits", 0))
	var turn := mm.turn_in(id, st)
	t.eq(bool(turn.get("ok", false)), true, "hunt turn_in succeeds")
	t.eq(inv.credits, reward, "hunt pays credits")
	t.gt(float(rep.rep(rep_gain_faction)), float(rep_before), "hunt pays giver reputation")
	t.eq(mm.active_count(), 0, "hunt completed")
	# Bounty variant: named target, extra reward, still kill-driven.
	mm.reset()
	var bounty := _find_offer(mm, st, "hunt", true)
	t.ok(not bounty.is_empty(), "bounty hunt offer generated")
	if not bounty.is_empty():
		var btv: Dictionary = bounty.get("target", {}) as Dictionary
		t.eq(bool(bounty.get("bounty", false)), true, "bounty flag set")
		t.ok(str(btv.get("target_name", "")) != "", "bounty target has a name")
		t.ok(str(bounty.get("title", "")).find("Bounty") >= 0, "bounty title")
		mm.accept_offer(bounty, st)
		var bid := str(bounty.get("id", ""))
		var bteam := int(btv.get("team", C.TEAM_PIRATE))
		var bv := _make_vessel(bteam, "BountyShip")
		Ev.emit("vessel_destroyed", {"vessel": bv})
		bv.queue_free()
		await t.step(1)
		var bm := mm.mission_by_id(bid)
		t.gt(float(bm.get("progress", 0)), 0.0, "bounty kill advances progress")
		mm.abandon_mission(bid)

func _test_mine(t: TestCtx, mm: MissionManager, rep: ReputationManager, inv: Inventory) -> void:
	mm.reset()
	rep.set_rep("meridian", 0)
	rep.set_rep("vael", 0)
	rep.set_rep("korrun", 0)
	inv.bank.clear()
	inv.credits = 0
	var st := _station(7, 0)
	var offer := _find_offer(mm, st, "mine")
	t.ok(not offer.is_empty(), "mine offer generated")
	if offer.is_empty():
		return
	var tv: Dictionary = offer.get("target", {}) as Dictionary
	var item := str(tv.get("item", ""))
	var goal := int(offer.get("goal", 1))
	t.ok(item != "" and goal > 0, "mine offer has resource and goal")
	var acc := mm.accept_offer(offer, st)
	t.eq(bool(acc.get("ok", false)), true, "mine offer accepted")
	var id := str(offer.get("id", ""))
	# Existing bank stock at accept time does not count; only increases do.
	inv.add(item, goal - 1)
	mm.update(0.0)
	var m := mm.mission_by_id(id)
	t.eq(int(m.get("progress", -1)), goal - 1, "mine progress tracks new Inventory gains")
	inv.add(item, 1)
	Ev.emit("resource_gained", {"id": item, "qty": 1})
	m = mm.mission_by_id(id)
	t.eq(int(m.get("progress", -1)), goal, "resource_gained event completes mine goal")
	t.eq(str(m.get("state", "")), "ready", "mine becomes ready")
	mm.update(0.0)
	t.eq(int(mm.mission_by_id(id).get("progress", 0)), goal, "update does not double count the event gain")
	var reward := int(m.get("reward_credits", 0))
	var turn := mm.turn_in(id, st)
	t.eq(bool(turn.get("ok", false)), true, "mine turn_in succeeds")
	t.eq(inv.credits, reward, "mine pays credits")
	t.eq(mm.active_count(), 0, "mine completed")
	inv.bank.clear()

func _test_survey(t: TestCtx, mm: MissionManager, rep: ReputationManager, inv: Inventory) -> void:
	mm.reset()
	rep.set_rep("meridian", 0)
	rep.set_rep("vael", 0)
	rep.set_rep("korrun", 0)
	inv.bank.clear()
	inv.credits = 0
	var st := _station(7, 0)
	var offer := {}
	for epoch in range(0, 40):
		for ov: Variant in mm.generate_offers(st, epoch):
			var o: Dictionary = ov as Dictionary
			if str(o.get("type", "")) == "survey" and str((o.get("target", {}) as Dictionary).get("kind", "")) != "visit_system":
				offer = o
				break
		if not offer.is_empty():
			break
	t.ok(not offer.is_empty(), "survey scan offer generated")
	if offer.is_empty():
		return
	var tv: Dictionary = offer.get("target", {}) as Dictionary
	var kind := str(tv.get("kind", "planet"))
	var goal := int(offer.get("goal", 1))
	var acc := mm.accept_offer(offer, st)
	t.eq(bool(acc.get("ok", false)), true, "survey offer accepted")
	var id := str(offer.get("id", ""))
	for i in goal:
		Ev.emit("discovery", {"kind": kind, "id": "survey_test_%d" % i, "new": true})
		Ev.emit("scan_completed", {"id": "survey_test_%d" % i, "new": true, "kind": kind})
		var m := mm.mission_by_id(id)
		t.eq(int(m.get("progress", -1)), i + 1, "survey scan %d advances unique count" % (i + 1))
	# Duplicate scans do not count again.
	Ev.emit("discovery", {"kind": kind, "id": "survey_test_0", "new": true})
	t.eq(int(mm.mission_by_id(id).get("progress", 0)), goal, "duplicate scan ids do not count twice")
	t.eq(str(mm.mission_by_id(id).get("state", "")), "ready", "survey becomes ready")
	var reward := int(mm.mission_by_id(id).get("reward_credits", 0))
	t.eq(bool(mm.turn_in(id, st).get("ok", false)), true, "survey turn_in succeeds")
	t.eq(inv.credits, reward, "survey pays credits")
	# Visit-system survey advances on Ev warp.
	mm.reset()
	var visit_offer := {
		"id": "m:7:0:99:1:survey", "type": "survey", "state": "offered", "title": "Survey Jump",
		"desc": "", "objective": "Jump", "giver_faction": "meridian", "giver_sid": 7,
		"giver_station_id": 0, "giver_station_name": "Board Station", "giver_economy": "industrial",
		"station_key": "7:0", "difficulty": 1, "reward_credits": 200, "reward_rep": 8,
		"reward_items": {}, "reward_blueprint": "", "target_sid": 12,
		"target": {"kind": "visit_system", "system_id": 12, "count": 1}, "goal": 1, "progress": 0,
		"time_limit": 900.0, "bounty": false, "generated_epoch": 0, "accepted_at": 0.0, "deadline": 0.0,
	}
	var vacc := mm.accept_offer(visit_offer, st)
	t.eq(bool(vacc.get("ok", false)), true, "visit-system survey accepted")
	Ev.emit("warp", {"from": 7, "to": 12})
	t.eq(str(mm.mission_by_id("m:7:0:99:1:survey").get("state", "")), "ready", "warping to the target system completes visit survey")
	mm.abandon_mission("m:7:0:99:1:survey")

func _test_salvage(t: TestCtx, mm: MissionManager, rep: ReputationManager, inv: Inventory) -> void:
	mm.reset()
	rep.set_rep("meridian", 0)
	inv.bank.clear()
	inv.credits = 0
	var st := _station(7, 0)
	var offer := _find_offer(mm, st, "salvage")
	t.ok(not offer.is_empty(), "salvage offer generated")
	if offer.is_empty():
		return
	var goal := int(offer.get("goal", 1))
	var acc := mm.accept_offer(offer, st)
	t.eq(bool(acc.get("ok", false)), true, "salvage offer accepted")
	var id := str(offer.get("id", ""))
	Ev.emit("cargo_collected", {"vessel": null, "items": {"ferrite_plate": 2}})
	t.eq(int(mm.mission_by_id(id).get("progress", -1)), mini(2, goal), "cargo_collected advances salvage progress")
	var remaining := goal - int(mm.mission_by_id(id).get("progress", 0))
	if remaining > 0:
		Ev.emit("salvage_collected", {"items": {"copper_wire": remaining}, "source": "scrap"})
	var m := mm.mission_by_id(id)
	t.eq(int(m.get("progress", -1)), goal, "salvage_collected completes salvage units")
	t.eq(str(m.get("state", "")), "ready", "salvage becomes ready")
	var reward := int(m.get("reward_credits", 0))
	var ritems: Dictionary = m.get("reward_items", {}) as Dictionary
	var turn := mm.turn_in(id, st)
	t.eq(bool(turn.get("ok", false)), true, "salvage turn_in succeeds")
	t.eq(inv.credits, reward, "salvage pays credits")
	if not ritems.is_empty():
		var first_key := str(ritems.keys()[0])
		t.eq(inv.count(first_key), int(ritems[first_key]), "salvage pays bonus item reward")
	inv.bank.clear()

func _test_save_load(t: TestCtx, mm: MissionManager, rep: ReputationManager, inv: Inventory) -> void:
	mm.reset()
	rep.set_rep("meridian", 0)
	inv.bank.clear()
	inv.credits = 0
	var st := _station(7, 0)
	var d_offer := _find_offer(mm, st, "deliver")
	var m_offer := _find_offer(mm, st, "salvage")
	t.ok(not d_offer.is_empty() and not m_offer.is_empty(), "save fixture offers found")
	if d_offer.is_empty() or m_offer.is_empty():
		return
	mm.accept_offer(d_offer, st)
	mm.accept_offer(m_offer, st)
	var did := str(d_offer.get("id", ""))
	var mid := str(m_offer.get("id", ""))
	Ev.emit("cargo_collected", {"items": {"ferrite_plate": 1}})
	mm.update(0.0)
	var data := mm.save_data()
	t.eq(Save.check(data), "", "missions save_data is JSON-safe")
	var parsed: Variant = JSON.parse_string(JSON.stringify(data))
	t.ok(parsed is Dictionary, "missions save parses")
	var rep2 := ReputationManager.new(false)
	var inv2 := Inventory.new(false)
	var mm2 := MissionManager.new(rep2, false)
	mm2.inventory = inv2
	mm2.load_data(parsed as Dictionary)
	t.eq(mm2.active_count(), 2, "active missions restored")
	t.ok(mm2.is_mission_active(did), "deliver mission restored by id")
	t.ok(mm2.is_mission_active(mid), "salvage mission restored by id")
	var rm := mm2.mission_by_id(mid)
	t.gt(float(rm.get("progress", 0)), 0.0, "mission progress restored")
	t.eq(str(rm.get("type", "")), "salvage", "mission type restored")
	t.eq(int(rm.get("goal", 0)), int(m_offer.get("goal", 0)), "mission goal restored")
	t.ok(mm2.taken.has(did), "taken offer ids restored")
	var offers_after := mm2.generate_offers(st, int(d_offer.get("generated_epoch", 0)))
	var still_listed := false
	for ov: Variant in offers_after:
		if str((ov as Dictionary).get("id", "")) == did:
			still_listed = true
	t.ok(still_listed, "deterministic board generation still produces the same offer ids")
	# Complete the restored deliver mission.
	var d_target: Dictionary = (mm2.mission_by_id(did) as Dictionary).get("target", {}) as Dictionary
	inv2.add(str(d_target.get("item", "")), int(d_target.get("qty", 1)))
	mm2.update(0.0)
	t.eq(bool(mm2.turn_in(did, st).get("ok", false)), true, "restored deliver mission can be completed and turned in")
	# Malformed load tolerates junk.
	mm2.load_data({"active": [{"id": "bad"}, {"id": "x", "type": "nope"}, 42], "history": "no", "epochs": [], "taken": 7})
	t.eq(mm2.active_count(), 0, "malformed missions load drops invalid active entries")
	mm2.load_data({})
	t.ok(mm2.active_count() == 0 and mm2.history.is_empty(), "empty missions load clears state")
	mm2.dispose()
	rep2.dispose()
	mm.reset()
	rep.set_rep("meridian", 0)
	inv.bank.clear()

func _test_main_integration(t: TestCtx, unit_rep: ReputationManager, unit_inv: Inventory) -> void:
	print("   -- mission main integration (escort / bounty vessels) --")
	_main = (load(MAIN_SCENE) as PackedScene).instantiate()
	_main.set("forced_mode", "galaxy")
	t.tree.root.add_child(_main)
	await t.step(6)
	t.ok(Game.main == _main, "galaxy main boots")
	var mm := _main.get("missions") as MissionManager
	var inv := _main.get("inventory") as Inventory
	var rep := _main.get("reputation") as ReputationManager
	var player := Game.player as Player
	var sys := Game.system as StarSystem
	t.ok(mm != null and inv != null and rep != null, "main creates mission/reputation/inventory managers")
	if mm == null or inv == null or rep == null or player == null or sys == null:
		await _cleanup_main(t)
		return
	t.ok(mm.inventory == inv and mm.reputation == rep, "main wires MissionManager to inventory and reputation")
	t.ok(Game.get_meta("missions", null) == mm, "missions exposed through Game metadata")
	inv.bank.clear()
	inv.credits = 0
	rep.set_rep("meridian", 100)
	var st: Vessel = null
	if not sys.station_list.is_empty():
		st = sys.station_list[0] as Vessel
	t.ok(st != null, "home system has a station for the mission board")
	if st == null:
		await _cleanup_main(t)
		return
	# Escort contract: hauler vessel spawns, reaches waypoint, turns in.
	var esc := _find_offer(mm, Factions.station_info(st), "escort")
	t.ok(not esc.is_empty(), "escort offer generated for the home station")
	if not esc.is_empty():
		var acc := mm.accept_offer(esc, st)
		t.eq(bool(acc.get("ok", false)), true, "escort contract accepted")
		var id := str(esc.get("id", ""))
		var m := mm.mission_by_id(id)
		var hauler := mm._find_vessel_with_meta("escort_mission_id", id)
		t.ok(hauler != null and is_instance_valid(hauler), "escort hauler vessel spawns on accept")
		if hauler != null:
			t.ok(str(hauler.get_meta("escort_mission_id", "")) == id, "hauler carries the mission id metadata")
			var wp_v: Variant = m.get("waypoint", [])
			if wp_v is Array and (wp_v as Array).size() >= 2:
				var wp := Vector2(float((wp_v as Array)[0]), float((wp_v as Array)[1]))
				hauler.global_position = wp
				hauler.linear_velocity = Vector2.ZERO
				mm.update(0.0)
				var m2 := mm.mission_by_id(id)
				t.eq(int(m2.get("progress", -1)), 100, "escort progress reaches 100 at the waypoint")
				t.eq(str(m2.get("state", "")), "ready", "escort becomes ready at the waypoint")
				var reward := int(m2.get("reward_credits", 0))
				var turn := mm.turn_in(id, st)
				t.eq(bool(turn.get("ok", false)), true, "escort turns in at the station")
				t.eq(inv.credits, reward, "escort pays credits")
				await t.step(1)
				t.ok(hauler == null or not is_instance_valid(hauler) or hauler.is_queued_for_deletion(), "escort hauler is cleaned up after turn-in")
	# Escort failure when the hauler is destroyed.
	mm.active.clear()
	var esc2 := _find_offer(mm, Factions.station_info(st), "escort", false, true)
	if not esc2.is_empty():
		var acc2 := mm.accept_offer(esc2, st)
		t.eq(bool(acc2.get("ok", false)), true, "second escort contract accepted")
		var id2 := str(esc2.get("id", ""))
		var hauler2 := mm._find_vessel_with_meta("escort_mission_id", id2)
		t.ok(hauler2 != null, "second escort hauler spawns")
		if hauler2 != null:
			Ev.emit("vessel_destroyed", {"vessel": hauler2})
			t.eq(mm.is_mission_active(id2), false, "destroying the escort hauler fails the contract")
			var hlast: Variant = mm.history[mm.history.size() - 1]
			t.eq(str((hlast as Dictionary).get("state", "")), "failed", "failed escort recorded in history")
			t.eq(str((hlast as Dictionary).get("fail_reason", "")), "hauler destroyed", "escort fail reason recorded")
	# Bounty contract spawns a named target vessel.
	mm.active.clear()
	var bounty := _find_offer(mm, Factions.station_info(st), "hunt", true, true)
	t.ok(not bounty.is_empty(), "bounty offer generated for the home station")
	if not bounty.is_empty():
		var bacc := mm.accept_offer(bounty, st)
		t.eq(bool(bacc.get("ok", false)), true, "bounty contract accepted")
		var bid := str(bounty.get("id", ""))
		var target := mm._find_vessel_with_meta("bounty_mission", bid)
		t.ok(target != null and is_instance_valid(target), "bounty target vessel spawns on accept")
		if target != null:
			t.ok(str(target.get_meta("bounty_name", "")) != "", "bounty target vessel carries the bounty name")
			Ev.emit("vessel_destroyed", {"vessel": target})
			var bm := mm.mission_by_id(bid)
			t.eq(int(bm.get("progress", -1)), int(bm.get("goal", 1)), "killing the bounty target completes the hunt progress")
			t.eq(str(bm.get("state", "")), "ready", "bounty hunt becomes ready")
			t.eq(bool(mm.turn_in(bid, st).get("ok", false)), true, "bounty turns in")
			await t.step(1)
	# Mission board screen in the real main.
	var ui := Game.ui as ScreenManager
	if ui != null:
		mm.refresh_board(st)
		var screen := ui.open("missions", {"station": st, "missions": mm, "inventory": inv}) as MissionsScreen
		await t.step(1)
		t.ok(screen != null, "missions screen opens in main")
		if screen != null:
			t.gt(screen.offers().size(), 0, "missions screen shows station offers")
			var before_active := mm.active_count()
			var res := screen.accept_index(0)
			t.eq(bool(res.get("ok", false)), true, "mission screen Accept accepts the first offer")
			t.eq(mm.active_count(), before_active + 1, "active contract count grew from the screen")
			if mm.active_count() > 0:
				screen.abandon_index(0)
				t.eq(mm.active_count(), before_active, "mission screen Abandon drops an active contract")
			ui.close(screen)
			await t.step(1)
	# Reputation truce turns off ambient pirate waves (windowed effect helper).
	rep.set_rep("rust", ReputationManager.TRUCE_AT)
	t.eq(rep.pirate_truce(), true, "main reputation reaches pirate truce")
	await _cleanup_main(t)

func _cleanup_main(t: TestCtx) -> void:
	t.release_all()
	if t.tree.paused:
		t.tree.paused = false
	if Game.ui != null and is_instance_valid(Game.ui) and Game.ui is ScreenManager:
		(Game.ui as ScreenManager).close_all()
	if _main != null and is_instance_valid(_main):
		_main.queue_free()
	_main = null
	await t.step(4)
