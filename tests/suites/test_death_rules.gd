extends RefCounted
## Death / respawn rules tests (real galaxy main): docking at a station records the last safe
## station; death loses the active ship and its cargo but keeps Inventory bank/credits,
## blueprints and discoveries; respawn works from space, on foot and landed; respawn returns to
## the last safe station (even after moving to another system); escort contracts fail on death
## while others stay active; save providers for the economy layer are registered.

const MAIN_SCENE := "res://src/main.tscn"

var _main: Node = null
var _respawned: Array = []
var _failed: Array = []

func _on_respawned(d: Dictionary) -> void:
	_respawned.append(d.duplicate(true))

func _on_failed(d: Dictionary) -> void:
	_failed.append(d.duplicate(true))

func run(t: TestCtx) -> void:
	await t.step(1)
	Ev.on("player_respawned", _on_respawned)
	Ev.on("mission_failed", _on_failed)
	var prev_seed := Game.galaxy_seed
	Game.galaxy_seed = Galaxy.DEFAULT_SEED
	_main = (load(MAIN_SCENE) as PackedScene).instantiate()
	_main.set("forced_mode", "galaxy")
	t.tree.root.add_child(_main)
	await t.step(6)
	t.ok(Game.main == _main, "galaxy main boots")
	var player := Game.player as Player
	var sys := Game.system as StarSystem
	var inv := _main.get("inventory") as Inventory
	var disc := _main.get("discoveries") as Discoveries
	var services := _main.get("services") as StationServices
	var missions := _main.get("missions") as MissionManager
	var rep := _main.get("reputation") as ReputationManager
	t.ok(player != null and sys != null and inv != null and disc != null and services != null and missions != null and rep != null, "main creates all death-rule dependencies")
	if player == null or sys == null or inv == null or disc == null or services == null or missions == null or rep == null:
		await _cleanup(t)
		return
	# Save providers registered by the economy layer.
	for key: String in ["reputation", "markets", "scrap", "missions", "language", "services"]:
		t.ok(Save.providers.has(key), "save provider '%s' is registered" % key)
	# --- fixtures -----------------------------------------------------------------------------
	inv.bank.clear()
	disc.register_scan({"id": "death_test:station", "kind": "station", "base_name": "Respawn Test Beacon", "reward": 60})
	inv.bank.clear()
	inv.credits = 500
	inv.add("ferrite_ore", 10)
	inv.add("circuits", 3)
	inv.unlocked["warp_drive"] = true
	inv.gear_levels["mining_laser"] = 2
	var disc_count := disc.count()
	t.ok(disc_count >= 1, "discovery logbook has entries before death")
	# Dock at the home station -> last safe station recorded.
	var home_station: Vessel = null
	if not sys.station_list.is_empty():
		home_station = sys.station_list[0] as Vessel
	t.ok(home_station != null, "home system has a station")
	if home_station == null:
		await _cleanup(t)
		return
	var home_pos := Targeting.center(home_station)
	Ev.emit("docked", {"vessel": player.vessel, "target": home_station})
	var ls := services.last_safe_station()
	t.eq(int(ls.get("sid", -1)), 0, "docking records home system as last safe station")
	t.eq(int(ls.get("station_id", -1)), int(home_station.get_meta("station_id", 0)), "last safe station id recorded")
	t.eq(inv.last_safe_station, str(home_station.get_meta("station_name", "")), "Inventory.last_safe_station mirrors the readable station name")

	# --- death in space: lose ship + cargo, keep bank/credits/blueprints/discoveries ----------
	var old_v := player.vessel
	t.ok(old_v != null and is_instance_valid(old_v), "player has an active ship")
	var old_id := old_v.get_instance_id()
	old_v.cargo.clear()
	old_v.cargo["ferrite_ore"] = 5
	old_v.cargo["warp_fuel"] = 2
	t.gt(float(old_v.cargo_used()), 0.0, "old ship carries cargo before death")
	# Mission accept before dying: escort fails, mine survives.
	var st := home_station
	missions.refresh_board(st)
	var esc_offer := _find_offer(missions, Factions.station_info(st), "escort")
	t.ok(not esc_offer.is_empty(), "escort offer available for death-rule test")
	var esc_id := ""
	if not esc_offer.is_empty():
		var acc := missions.accept_offer(esc_offer, st)
		t.eq(bool(acc.get("ok", false)), true, "escort accepted before death")
		esc_id = str(esc_offer.get("id", ""))
		t.ok(missions._find_vessel_with_meta("escort_mission_id", esc_id) != null, "escort hauler spawned before death")
	var mine_offer := _find_offer(missions, Factions.station_info(st), "mine")
	var mine_id := ""
	if not mine_offer.is_empty():
		var macc := missions.accept_offer(mine_offer, st)
		t.eq(bool(macc.get("ok", false)), true, "mine accepted before death")
		mine_id = str(mine_offer.get("id", ""))
	_respawned.clear()
	_failed.clear()
	player._die("test_bloom")
	await t.step(2)
	t.eq(player.state, Player.State.DEAD, "death in space enters DEAD")
	t.eq(t.tree.paused, true, "death screen pauses the world")
	t.ok(player.death_screen != null and is_instance_valid(player.death_screen), "death screen shown")
	player.respawn()
	await t.step(4)
	t.eq(player.state, Player.State.PILOT, "respawn returns to PILOT")
	t.eq(t.tree.paused, false, "world unpaused after respawn")
	t.ok(player.death_screen == null or not is_instance_valid(player.death_screen), "death screen closed after respawn")
	var new_v := player.vessel
	t.ok(new_v != null and is_instance_valid(new_v), "new ship exists after respawn")
	t.ne(new_v.get_instance_id(), old_id, "respawned ship is a new hull")
	t.ok(old_v == null or not is_instance_valid(old_v) or old_v.is_queued_for_deletion(), "old active ship is gone")
	t.eq(new_v.team, C.TEAM_PLAYER, "new ship is player team")
	t.eq(int(new_v.cargo.get("ferrite_ore", 0)), 0, "old ship cargo is lost with the ship")
	t.ok(int(new_v.cargo.get("warp_fuel", 0)) >= 0, "new ship may carry fresh loaner fuel")
	t.eq(inv.count("ferrite_ore"), 10, "Inventory bank survives death")
	t.eq(inv.count("circuits"), 3, "Inventory bank keeps all stacks")
	t.eq(inv.credits, 500, "Inventory credits survive death")
	t.eq(bool(inv.unlocked.get("warp_drive", false)), true, "unlocked blueprints survive death")
	t.eq(inv.gear_level("mining_laser"), 2, "gear upgrades survive death")
	t.eq(disc.count(), disc_count, "discoveries/logbook survive death")
	t.eq(int(services.last_safe_station().get("sid", -1)), 0, "last safe station survives death")
	t.ok(_respawned.size() >= 1, "player_respawned event emitted")
	if not _respawned.is_empty():
		var rd: Dictionary = _respawned[_respawned.size() - 1]
		t.eq(bool(rd.get("galaxy_mode", false)), true, "respawn event reports galaxy mode")
		var lost: Dictionary = rd.get("lost_cargo", {}) as Dictionary
		t.eq(int(lost.get("ferrite_ore", 0)), 5, "respawn event reports the lost ship cargo")
		t.eq(int(lost.get("warp_fuel", 0)), 2, "respawn event reports lost warp fuel")
		t.eq(int((rd.get("safe_station", {}) as Dictionary).get("sid", -1)), 0, "respawn event carries the safe station")
	var new_center := player.vessel_center()
	t.ok(new_center.distance_to(home_pos) < 2200.0, "respawn in galaxy places the ship at the last safe station (off %.0f px)" % new_center.distance_to(home_pos))
	t.ok(new_center.distance_to(home_pos) > 250.0, "respawn ship sits clear of the station hull")
	# Escort failed on death with reason hauler lost; mine contract survives.
	if esc_id != "":
		t.eq(missions.is_mission_active(esc_id), false, "escort contract failed on death")
		var found_fail := false
		for f_v: Variant in _failed:
			if str((f_v as Dictionary).get("mission_id", "")) == esc_id and str((f_v as Dictionary).get("reason", "")) == "hauler lost":
				found_fail = true
		t.ok(found_fail, "mission_failed event reason hauler lost emitted on death")
	if mine_id != "":
		t.ok(missions.is_mission_active(mine_id), "non-escort contract remains active after death")
		missions.abandon_mission(mine_id)

	# --- death while on foot (galaxy) ----------------------------------------------------------
	t.ok(player.enter_on_foot(), "can leave cockpit on foot after respawn")
	await t.step(2)
	t.eq(player.state, Player.State.ON_FOOT, "player is ON_FOOT")
	if player.character != null and is_instance_valid(player.character):
		player.character.take_damage(999.0, "test")
		await t.step(2)
	t.eq(player.state, Player.State.DEAD, "on-foot death enters DEAD")
	t.eq(t.tree.paused, true, "on-foot death pauses world")
	var onfoot_old_id := new_v.get_instance_id()
	player.respawn()
	await t.step(4)
	t.eq(player.state, Player.State.PILOT, "respawn from on-foot returns to PILOT")
	t.ne(player.vessel.get_instance_id(), onfoot_old_id, "on-foot death also replaces the ship")
	t.eq(inv.count("ferrite_ore"), 10, "bank kept after on-foot death")
	t.eq(t.tree.paused, false, "world unpaused after on-foot respawn")

	# --- death while landed (galaxy) -----------------------------------------------------------
	var planet: Node2D = null
	if not sys.planet_nodes.is_empty() and is_instance_valid(sys.planet_nodes[0]):
		planet = sys.planet_nodes[0] as Node2D
	t.ok(planet != null, "home system has a planet to fake a landed state on")
	if planet != null:
		player._complete_landing(Game.world, {"name": "Death Test World", "body": {"key": "planet:0:0"}}, planet, true)
		await t.step(1)
		t.eq(player.state, Player.State.LANDED, "player is LANDED before the landed death test")
		t.ok(player.is_landed(), "is_landed true")
		var landed_old_id := player.vessel.get_instance_id()
		player._die("surface hazard")
		await t.step(2)
		t.eq(player.state, Player.State.DEAD, "landed death enters DEAD")
		player.respawn()
		await t.step(4)
		t.eq(player.state, Player.State.PILOT, "respawn from landed returns to PILOT")
		t.ok(not player.is_landed(), "player is no longer landed after respawn")
		t.ok(not Game.has_meta("planet"), "landed planet meta cleared after respawn")
		t.ne(player.vessel.get_instance_id(), landed_old_id, "landed death replaces the ship")
		t.eq(inv.credits, 500, "credits kept after landed death")
		t.eq(disc.count(), disc_count, "discoveries kept after landed death")

	# --- last safe station in another system ---------------------------------------------------
	var galaxy := _main.get("galaxy") as Galaxy
	var target_sid := -1
	var reach: Array[int] = []
	if galaxy != null:
		reach = galaxy.within_range(0, 3)
	for rid: int in reach:
		if rid != 0 and bool(galaxy.system(rid).get("has_station", false)):
			target_sid = rid
			break
	t.ok(target_sid >= 0, "found a station system for the last-safe-station test")
	if target_sid >= 0:
		player.enter_system(target_sid, Vector2.INF, 0.0)
		await t.step(3)
		var tsys := Game.system as StarSystem
		t.ok(tsys != null and tsys.sid == target_sid and not tsys.station_list.is_empty(), "entered the target station system")
		if tsys != null and not tsys.station_list.is_empty():
			var tstation := tsys.station_list[0] as Vessel
			var tstid := int(tstation.get_meta("station_id", 0))
			Ev.emit("docked", {"vessel": player.vessel, "target": tstation})
			var ls2 := services.last_safe_station()
			t.eq(int(ls2.get("sid", -1)), target_sid, "docking in another system updates last safe station")
			t.eq(int(ls2.get("station_id", -1)), tstid, "last safe station id matches target station")
			# Jump back home, fill cargo, die: respawn must return to the target system/station.
			player.enter_system(0, Vector2.INF, 0.0)
			await t.step(3)
			t.eq(player.system_id, 0, "moved away from the safe system before dying")
			player.vessel.cargo.clear()
			player.vessel.cargo["circuits"] = 7
			player._die("test_space")
			await t.step(2)
			player.respawn()
			await t.step(5)
			t.eq(player.state, Player.State.PILOT, "respawned after dying away from the safe system")
			t.eq(player.system_id, target_sid, "respawn returns to the last safe station's system, not the death system")
			t.eq((Game.system as StarSystem).sid, target_sid, "StarSystem rebuilt for the safe system")
			var rstation: Vessel = null
			for st_v: Variant in (Game.system as StarSystem).station_list:
				if st_v is Vessel and int((st_v as Vessel).get_meta("station_id", -1)) == tstid:
					rstation = st_v as Vessel
					break
			t.ok(rstation != null, "target station exists in the respawned system")
			if rstation != null:
				var dist := player.vessel_center().distance_to(Targeting.center(rstation))
				t.ok(dist < 2200.0, "respawn sits at the last safe station in the other system (off %.0f px)" % dist)
			t.eq(int(player.vessel.cargo.get("circuits", 0)), 0, "cargo lost on the second death too")
			t.eq(inv.count("circuits"), 3, "bank kept on the second death too")
			t.eq(inv.credits, 500, "credits kept on the second death too")
	# Restore home for cleanup, verify persistence of last safe station through save data.
	var sdata := services.save_data()
	t.eq(Save.check(sdata), "", "services save data JSON-safe")
	t.ok(not (sdata.get("last_safe", {}) as Dictionary).is_empty(), "services save includes last safe station")
	await _cleanup(t)
	Ev.off("player_respawned", _on_respawned)
	Ev.off("mission_failed", _on_failed)
	Game.galaxy_seed = prev_seed
	await t.step(2)

func _find_offer(mm: MissionManager, station: Variant, mtype: String) -> Dictionary:
	for epoch in range(0, 80):
		for ov: Variant in mm.generate_offers(station, epoch):
			if ov is Dictionary and str((ov as Dictionary).get("type", "")) == mtype:
				return ov as Dictionary
	return {}

func _cleanup(t: TestCtx) -> void:
	t.release_all()
	if t.tree.paused:
		t.tree.paused = false
	if Game.ui != null and is_instance_valid(Game.ui) and Game.ui is ScreenManager:
		(Game.ui as ScreenManager).close_all()
	if _main != null and is_instance_valid(_main):
		_main.queue_free()
	_main = null
	await t.step(4)
