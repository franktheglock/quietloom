extends RefCounted
## Faction data + reputation tests: ids match Galaxy.FACTIONS (plus vanished Lanternkeepers),
## clamping, price modifiers, station access thresholds (hostile / embargo / normal / independent),
## real action shifts (ship kills + rival gains, station attacks, trade, language learning),
## mission reward multipliers, pirate aggression/truce thresholds, save provider "reputation"
## round-trip/tolerance, and the arena-facing helper labels.

var _world: Node2D = null
var _reputation_events: Array = []

func _on_rep(d: Dictionary) -> void:
	_reputation_events.append(d.duplicate())

func run(t: TestCtx) -> void:
	await t.step(1)
	_world = Node2D.new()
	_world.name = "RepTestWorld"
	t.tree.root.add_child(_world)
	Ev.on("reputation_changed", _on_rep)
	var prev_seed := Game.galaxy_seed
	Game.galaxy_seed = Galaxy.DEFAULT_SEED

	_test_faction_data(t)
	_test_basic_clamps(t)
	_test_access_and_prices(t)
	_test_events(t)
	_test_pirate_thresholds(t)
	_test_save_load(t)
	_test_provider_registration(t)

	Ev.off("reputation_changed", _on_rep)
	Game.galaxy_seed = prev_seed
	if _world != null and is_instance_valid(_world):
		_world.queue_free()
	await t.step(2)

func _test_faction_data(t: TestCtx) -> void:
	t.ok(Factions.table().size() >= 6, "data/factions.json loaded with the factions")
	for id: String in Galaxy.FACTIONS:
		t.ok(not Factions.def(id).is_empty(), "faction '%s' from Galaxy.FACTIONS has data" % id)
		t.ok(Factions.known(id), "faction '%s' is tracked" % id)
	t.ok(Factions.known("lanternkeepers"), "vanished Lanternkeepers standing is tracked")
	t.eq(Factions.display_name("meridian"), "Meridian Compact", "Meridian display name")
	t.eq(Factions.display_name("rust"), "Rust Choir", "Rust Choir display name")
	t.eq(Factions.display_name("swarm"), "Machine Swarm", "Machine Swarm display name")
	t.eq(Factions.display_name("lanternkeepers"), "Lanternkeepers", "Lanternkeepers display name")
	t.ok(Factions.are_rivals("meridian", "rust"), "Meridian and Rust Choir are rivals")
	t.ok(Factions.are_rivals("rust", "meridian"), "rival relation is symmetric")
	t.ok(not Factions.are_rivals("meridian", "vael"), "Meridian and Vael are not rivals")
	t.eq(Factions.team_to_faction(C.TEAM_PIRATE), "rust", "pirate team maps to rust")
	t.eq(Factions.faction_to_team("korrun"), C.TEAM_KORRUN, "korrun maps to its team")
	t.eq(Factions.species_for("vael"), "vael", "Vael species")
	t.eq(Factions.species_for("lanternkeepers"), "lanternkeepers", "Lanternkeeper species")

func _test_basic_clamps(t: TestCtx) -> void:
	var r := ReputationManager.new(false)
	for id: String in Factions.all_ids():
		t.eq(r.rep(id), 0, "initial standing with %s is neutral 0" % id)
	t.eq(r.add_rep("meridian", 25, "test"), 25, "add_rep returns the new value")
	t.eq(r.rep("meridian"), 25, "rep reads the stored value")
	t.eq(r.add_rep("meridian", -10, "test"), 15, "negative add works")
	t.eq(r.add_rep("meridian", 5000, "test"), 1000, "rep clamps at +1000")
	t.eq(r.set_rep("meridian", -9999), -1000, "set_rep clamps at -1000")
	t.eq(r.rep("meridian"), -1000, "rep stays clamped after set")
	t.eq(r.add_rep("unknown_faction", 10), 0, "unknown faction add is ignored")
	t.eq(r.rep("unknown_faction"), 0, "unknown faction stays 0")
	t.eq(r.add_rep("meridian", 0), -1000, "zero delta is a no-op")
	t.eq(r.standing("none"), "Neutral", "independent standing label")
	r.set_rep("meridian", 20)
	t.eq(r.standing("meridian"), "Neutral", "20 is Neutral")
	r.set_rep("meridian", 200)
	t.eq(r.standing("meridian"), "Friendly", "200 is Friendly")
	r.set_rep("meridian", 600)
	t.eq(r.standing("meridian"), "Allied", "600 is Allied")
	r.set_rep("meridian", -200)
	t.eq(r.standing("meridian"), "Distrusted", "-200 is Distrusted (embargo)")
	r.set_rep("meridian", -500)
	t.eq(r.standing("meridian"), "Hostile", "-500 is Hostile")
	r.set_rep("lanternkeepers", 200)
	t.eq(r.standing("lanternkeepers"), "Recognized", "Lanternkeepers use story wording")
	var line := r.standing_line("meridian")
	t.ok(line.find("Meridian Compact") >= 0 and line.find("Hostile") >= 0, "standing line includes name and label (%s)" % line)
	r.dispose()

func _test_access_and_prices(t: TestCtx) -> void:
	var r := ReputationManager.new(false)
	var st_meridian := {"system_id": 1, "station_id": 0, "name": "Core Station", "faction": "meridian", "economy": "core", "services": ["market", "missions"]}
	var st_indep := {"system_id": 2, "station_id": 0, "name": "Free Port", "faction": "none", "economy": "frontier", "services": ["market", "missions"]}
	# Neutral
	var ac0 := r.station_access(st_meridian)
	t.eq(bool(ac0.get("allowed", false)), true, "neutral: station allowed")
	t.eq(bool(ac0.get("trade_allowed", false)), true, "neutral: trade allowed")
	t.eq(bool(ac0.get("missions_allowed", false)), true, "neutral: missions allowed")
	t.ok(r.can_dock(st_meridian) and r.can_trade(st_meridian) and r.can_missions(st_meridian), "neutral can dock/trade/take missions")
	t.approx(r.price_buy_mult("meridian"), 1.0, 0.0001, "neutral buy multiplier is 1")
	t.approx(r.price_sell_mult("meridian"), 1.0, 0.0001, "neutral sell multiplier is 1")
	# Friendly / Allied discounts
	r.set_rep("meridian", 500)
	t.lt(r.price_buy_mult("meridian"), 1.0, "high rep discounts buying")
	t.gt(r.price_sell_mult("meridian"), 1.0, "high rep pays more when selling")
	t.gt(r.mission_reward_mult("meridian"), 1.0, "high rep increases contract reward scaling")
	t.gt(float(r.mission_offer_bonus("meridian")), 0.0, "high rep unlocks extra offer slots")
	t.approx(r.price_buy_mult("meridian"), 0.90, 0.0001, "500 rep = 10% buy discount")
	t.approx(r.price_sell_mult("meridian"), 1.075, 0.0001, "500 rep = +7.5% sell bonus")
	# Low (but not embargoed) rep = worse prices
	r.set_rep("meridian", -100)
	t.gt(r.price_buy_mult("meridian"), 1.0, "negative rep makes buying more expensive")
	t.lt(r.price_sell_mult("meridian"), 1.0, "negative rep lowers sell prices")
	t.lt(r.mission_reward_mult("meridian"), 1.0, "negative rep lowers contract rewards")
	var ac1 := r.station_access(st_meridian)
	t.eq(bool(ac1.get("trade_allowed", true)), true, "-100 rep can still trade")
	# Embargo
	r.set_rep("meridian", -200)
	var ac2 := r.station_access(st_meridian)
	t.eq(bool(ac2.get("dock_allowed", false)), true, "embargoed faction still allows docking")
	t.eq(bool(ac2.get("trade_allowed", true)), false, "embargoed faction refuses trade")
	t.eq(bool(ac2.get("missions_allowed", true)), false, "embargoed faction refuses missions")
	t.eq(bool(ac2.get("embargoed", false)), true, "embargo flag set")
	t.eq(bool(ac2.get("hostile", true)), false, "embargo is not hostile")
	t.ok(str(ac2.get("reason", "")).find("embargo") >= 0, "embargo reason mentions embargo")
	# Hostile
	r.set_rep("meridian", -450)
	var ac3 := r.station_access(st_meridian)
	t.eq(bool(ac3.get("dock_allowed", true)), false, "hostile faction denies docking")
	t.eq(bool(ac3.get("trade_allowed", true)), false, "hostile faction refuses trade")
	t.eq(bool(ac3.get("missions_allowed", true)), false, "hostile faction refuses missions")
	t.eq(bool(ac3.get("hostile", false)), true, "hostile flag set")
	t.ok(str(ac3.get("reason", "")).find("hostile") >= 0, "hostile reason mentions hostile")
	t.eq(bool(r.station_access("meridian").get("dock_allowed", true)), false, "station_access accepts a faction id too")
	# Independent stations always serve
	r.set_rep("none", -1000)
	t.eq(bool(r.station_access(st_indep).get("trade_allowed", false)), true, "independent station always trades")
	t.eq(bool(r.station_access(st_indep).get("dock_allowed", false)), true, "independent station always docks")
	# Vanished Lanternkeepers have no station rules
	t.eq(bool(r.station_access("lanternkeepers").get("dock_allowed", false)), true, "no Lanternkeeper station access is denied by faction rules")
	r.dispose()

func _test_events(t: TestCtx) -> void:
	var r := ReputationManager.new(false)
	_reputation_events.clear()
	var pirate := _make_vessel("pirate_kill", C.TEAM_PIRATE)
	t.ok(pirate != null, "test pirate vessel spawned")
	if pirate != null:
		Ev.emit("vessel_destroyed", {"vessel": pirate})
		t.eq(r.rep("rust"), ReputationManager.SHIP_KILL_PENALTY, "killing a Rust Choir ship lowers rust standing")
		t.eq(r.rep("meridian"), ReputationManager.RIVAL_KILL_GAIN, "killing rust raises their rival Meridian")
		t.eq(r.rep("vael"), ReputationManager.RIVAL_KILL_GAIN, "killing rust raises their rival Vael")
		t.eq(r.rep("korrun"), ReputationManager.RIVAL_KILL_GAIN, "killing rust raises their rival Korrun")
		t.eq(r.rep("lanternkeepers"), 0, "ship kill does not move vanished Lanternkeepers")
		# Killing a player-team vessel is ignored.
		var friendly := _make_vessel("friendly_kill", C.TEAM_PLAYER)
		if friendly != null:
			Ev.emit("vessel_destroyed", {"vessel": friendly})
			t.eq(r.rep("meridian"), ReputationManager.RIVAL_KILL_GAIN, "player-team vessel destruction does not penalise Meridian")
		# Dying derelicts do not count.
		var derelict := _make_vessel("derelict_kill", C.TEAM_MERIDIAN)
		if derelict != null:
			derelict.is_derelict = true
			var before := r.rep("meridian")
			Ev.emit("vessel_destroyed", {"vessel": derelict})
			t.eq(r.rep("meridian"), before, "derelict destruction does not penalise its old faction")
		# Station attack penalty (throttled once per second).
		var station := _make_station("meridian_station", "meridian")
		if station != null:
			var m_before := r.rep("meridian")
			Ev.emit("part_damaged", {"vessel": station, "amount": 12.0, "uid": 1})
			t.eq(r.rep("meridian"), m_before + ReputationManager.STATION_ATTACK_PENALTY, "attacking a station damages standing with its faction")
			Ev.emit("part_damaged", {"vessel": station, "amount": 12.0, "uid": 1})
			t.eq(r.rep("meridian"), m_before + ReputationManager.STATION_ATTACK_PENALTY, "repeated hits inside 1s are throttled")
			Game.time += 1.5
			Ev.emit("part_damaged", {"vessel": station, "amount": 5.0, "uid": 1})
			t.eq(r.rep("meridian"), m_before + 2 * ReputationManager.STATION_ATTACK_PENALTY, "a later station hit counts again")
			Game.time -= 1.5
		# Trade shifts standing slightly
		var mer_before := r.rep("meridian")
		Ev.emit("trade", {"faction": "meridian", "kind": "buy", "item": "ferrite_plate", "qty": 2, "credits": 20})
		t.eq(r.rep("meridian"), mer_before + ReputationManager.TRADE_REP_GAIN, "trading raises standing with the station faction slightly")
		# Language learning raises that species' standing (Vael / Korrun / Lanternkeepers reachable via story)
		var vael_before := r.rep("vael")
		var lan_before := r.rep("lanternkeepers")
		Ev.emit("word_learned", {"species": "vael", "word": "aevo", "english": "hello"})
		Ev.emit("word_learned", {"species": "lanternkeepers", "word": "loama", "english": "loom"})
		t.eq(r.rep("vael"), vael_before + ReputationManager.WORD_REP_GAIN, "learning Vael words raises Vael standing")
		t.eq(r.rep("lanternkeepers"), lan_before + ReputationManager.WORD_REP_GAIN, "learning Loomtongue raises Lanternkeeper standing (story/ruins only)")
		t.gt(_reputation_events.size(), 4, "reputation_changed events emitted for real actions")
		# Mission complete/fail direct shifts used by MissionManager
		var kor_before := r.rep("korrun")
		r.add_rep("korrun", 12, "mission_complete")
		t.eq(r.rep("korrun"), kor_before + 12, "mission completion rep shift applies")
	r.reset()
	t.eq(r.rep("meridian"), 0, "reset clears reputation")
	r.dispose()

func _make_vessel(nm: String, team: int) -> Vessel:
	var v := Vessel.new()
	v.name = nm
	_world.add_child(v)
	v.setup(ExampleDesigns.starter_ship(), {"team": team, "pos": Vector2(4000.0, 4000.0)})
	v.is_derelict = false
	return v

func _make_station(nm: String, faction: String) -> Vessel:
	var d := ExampleDesigns.station()
	d.name = nm
	d.set_meta("faction", faction)
	var v := Vessel.new()
	v.name = nm
	_world.add_child(v)
	v.setup(d, {"team": Factions.faction_to_team(faction), "pos": Vector2(9000.0, 9000.0)})
	v.freeze = true
	v.set_meta("station", true)
	v.set_meta("faction", faction)
	return v

func _test_pirate_thresholds(t: TestCtx) -> void:
	var r := ReputationManager.new(false)
	t.eq(r.pirate_truce(), false, "no pirate truce at neutral")
	t.eq(r.pirate_aggro_label(), "Normal", "neutral pirate aggression label")
	r.set_rep("rust", ReputationManager.TRUCE_AT)
	t.eq(r.pirate_truce(), true, "high Rust standing reaches truce threshold")
	t.eq(r.pirate_aggro_label(), "Truce", "truce label")
	t.approx(r.pirate_aggression_mult(), 0.4, 0.001, "truce lowers aggression multiplier")
	r.set_rep("rust", ReputationManager.HOSTILE_BELOW)
	t.eq(r.is_hostile("rust"), true, "low Rust standing makes them hostile")
	t.eq(r.pirate_aggro_label(), "Hunted", "hunted label")
	t.approx(r.pirate_aggression_mult(), 1.6, 0.001, "hostile standing raises aggression multiplier")
	r.set_rep("rust", -50)
	t.approx(r.pirate_aggression_mult(), 1.035, 0.01, "negative standing slightly raises aggression")
	r.dispose()

func _test_save_load(t: TestCtx) -> void:
	var r := ReputationManager.new(false)
	r.add_rep("meridian", 120, "fixture")
	r.add_rep("rust", -350, "fixture")
	r.add_rep("lanternkeepers", 40, "fixture")
	var data := r.save_data()
	t.eq(Save.check(data), "", "reputation save_data is JSON-safe")
	var parsed: Variant = JSON.parse_string(JSON.stringify(data))
	t.ok(parsed is Dictionary, "reputation save JSON parses")
	var r2 := ReputationManager.new(false)
	r2.load_data(parsed as Dictionary)
	t.eq(r2.rep("meridian"), 120, "meridian rep round-trips through JSON")
	t.eq(r2.rep("rust"), -350, "rust rep round-trips through JSON")
	t.eq(r2.rep("lanternkeepers"), 40, "lanternkeepers rep round-trips through JSON")
	t.eq(r2.rep("vael"), 0, "missing faction resets to 0")
	# Tolerant load of malformed / out-of-range data
	r2.load_data({"rep": {"meridian": 99999, "rust": "oops", "nope": 5, "vael": -3000.0}})
	t.eq(r2.rep("meridian"), 1000, "loaded rep clamps high values")
	t.eq(r2.rep("rust"), 0, "bad string rep falls back to 0")
	t.eq(r2.rep("vael"), -1000, "float rep coerced and clamped")
	r2.load_data({})
	t.eq(r2.rep("meridian"), 0, "empty load resets to neutral")
	r.load_data({"rep": []})
	t.eq(r.rep("meridian"), 0, "wrong type rep falls back to 0")
	r.dispose()
	r2.dispose()

func _test_provider_registration(t: TestCtx) -> void:
	var r := ReputationManager.new(true)
	t.ok(Save.providers.get("reputation", null) == r, "ReputationManager registers save provider 'reputation'")
	r.dispose()
	t.ok(Save.providers.get("reputation", null) == null, "dispose unregisters the reputation provider")
