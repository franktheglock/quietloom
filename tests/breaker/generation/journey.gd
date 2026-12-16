extends RefCounted
## Breaker (generation): real main galaxy-mode journey chain.
##   home -> 3 warps (Player.begin_warp) -> thrust descent into a planet atmosphere -> land with
##   the real "land" action -> take off with "land" -> repeat; warp refusals (fuel / out of range /
##   unknown system) leave state untouched; save/load in space and while landed; destroy the ship
##   while landed and respawn.
##
##   powershell -ExecutionPolicy Bypass -File tools\test.ps1 -Suite breaker/generation/journey -TimeoutSec 240

const MAIN_SCENE := "res://src/main.tscn"
const SAVE_SLOT := "breaker_generation_journey"
const GALAXY_SEED := Galaxy.DEFAULT_SEED

var _main: Node = null
var _galaxy: Galaxy = null
var _sys: StarSystem = null
var _player: Player = null
var _warp_events: Array = []
var _landed_events: Array = []
var _took_off_events: Array = []
var _entered_events: Array = []
var _toasts: Array = []
var _prev_override: GDScript = null

func _on_warp(d: Dictionary) -> void:
	_warp_events.append(d)

func _on_landed(d: Dictionary) -> void:
	_landed_events.append(d)

func _on_took_off(d: Dictionary) -> void:
	_took_off_events.append(d)

func _on_entered(d: Dictionary) -> void:
	_entered_events.append(d)

func _on_toast(d: Dictionary) -> void:
	_toasts.append(str(d.get("text", "")))

func run(t: TestCtx) -> void:
	await t.step(1)
	_prev_override = StarSystem.planet_script_override
	StarSystem.planet_script_override = null
	Game.galaxy_seed = GALAXY_SEED
	Ev.on("warp", _on_warp)
	Ev.on("player_landed", _on_landed)
	Ev.on("player_took_off", _on_took_off)
	Ev.on("planet_entered", _on_entered)
	Ev.on("toast", _on_toast)
	_main = (load(MAIN_SCENE) as PackedScene).instantiate()
	_main.set("forced_mode", "galaxy")
	t.tree.root.add_child(_main)
	await t.step(6)
	_galaxy = _main.get("galaxy") as Galaxy
	_sys = Game.world as StarSystem
	_player = Game.player as Player
	t.ok(_galaxy != null, "main booted a galaxy")
	t.ok(_sys != null and _sys == Game.system, "Game.world is a StarSystem")
	t.ok(_player != null and _player.state == Player.State.PILOT, "player starts in PILOT")
	if _galaxy == null or _sys == null or _player == null:
		_cleanup(t)
		return
	var v := _player.vessel
	t.ok(_player._vessel_valid(), "starter vessel exists")
	if not _player._vessel_valid():
		_cleanup(t)
		return
	# Starting system is home.
	t.eq(_player.system_id, 0, "player starts in home system 0")
	t.eq(_sys.sid, 0, "StarSystem setup for home")
	_invariants(t, "start", 0)
	# Give the test ship plenty of warp fuel (within cargo capacity) so 3 legs cannot run dry.
	v.add_cargo("warp_fuel", 20)
	var cargo_cap := int(v.stats.get("cargo_cap", 0.0))
	var visited_targets: Dictionary = {0: true}
	var landed_planet_names: Array[String] = []
	var save_landed_done := false
	var space_save_done := false
	var death_done := false

	# --- refusal checks in home space ---------------------------------------------------------
	var cur0 := _player.system_id
	var range0 := int(_player.warp_stats().get("range", 0))
	t.ok(range0 >= 1, "starter has a warp drive (range %d)" % range0)
	# pick a far system (out of range)
	var far_id := 0
	var far_d := 0.0
	for i in _galaxy.systems.size():
		var d := _galaxy.distance_ly(cur0, i)
		if d > far_d:
			far_d = d
			far_id = i
	t.ok(far_d > Galaxy.warp_range_ly(range0) + 1.0, "found an out-of-range system (%.1f ly, range %d ly)" % [far_d, range0])
	var fuel0 := int(v.cargo.get("warp_fuel", 0))
	var pos0 := _player.vessel_center()
	var state_before := _player.state
	var sys_before := _sys.sid
	var far_chk := _player.can_warp_to(far_id)
	t.eq(bool(far_chk.get("ok", true)), false, "can_warp_to refuses an out-of-range system")
	t.ok(str(far_chk.get("reason", "")).to_lower().find("range") >= 0, "out-of-range reason mentions range (%s)" % str(far_chk.get("reason", "")))
	t.eq(_player.begin_warp(far_id), false, "begin_warp refuses an out-of-range system")
	_check_unchanged(t, "out-of-range refusal", state_before, sys_before, fuel0, pos0)
	# unknown / same targets
	for bad_id: int in [-1, 99999, cur0]:
		var bchk := _player.can_warp_to(bad_id)
		t.eq(bool(bchk.get("ok", true)), false, "can_warp_to refuses target %d" % bad_id)
		t.eq(_player.begin_warp(bad_id), false, "begin_warp refuses target %d" % bad_id)
		_check_unchanged(t, "invalid-target refusal %d" % bad_id, state_before, sys_before, fuel0, pos0)
	# insufficient fuel: pick a reachable target, zero the fuel, check refusal + state unchanged
	var first_target := _pick_target(cur0, visited_targets)
	t.ok(first_target >= 0, "found a reachable warp target from home")
	if first_target >= 0:
		v.cargo.erase("warp_fuel")
		await t.step(1)
		var nofuel_chk := _player.can_warp_to(first_target)
		t.eq(bool(nofuel_chk.get("ok", true)), false, "can_warp_to refuses without warp fuel")
		t.ok(str(nofuel_chk.get("reason", "")).to_lower().find("fuel") >= 0, "no-fuel reason mentions fuel (%s)" % str(nofuel_chk.get("reason", "")))
		t.eq(_player.begin_warp(first_target), false, "begin_warp refuses without warp fuel")
		_check_unchanged(t, "no-fuel refusal", state_before, sys_before, 0, pos0)
		v.cargo["warp_fuel"] = mini(fuel0, cargo_cap)
		await t.step(1)

	# --- three warp -> descend -> land -> take off legs ---------------------------------------
	for leg in 3:
		var from_sid := _player.system_id
		var target := _pick_target(from_sid, visited_targets)
		if target < 0:
			# allow revisiting if the graph is unusually sparse around here
			target = _pick_target_any(from_sid)
		t.ok(target >= 0, "leg %d: found a reachable target from system %d" % [leg, from_sid])
		if target < 0:
			break
		var target_name := str(_galaxy.system(target).get("name", "?"))
		var cost := _galaxy.fuel_cost(from_sid, target)
		var fuel_before := int(v.cargo.get("warp_fuel", 0))
		t.ok(cost <= fuel_before, "leg %d: enough warp fuel for %s (%d ly, cost %d, have %d)" % [leg, target_name, _galaxy.distance_ly(from_sid, target), cost, fuel_before])
		var old_content := _sys.get_node_or_null("SystemContent")
		var old_planets: Array = _sys.planet_nodes.duplicate()
		var warp_count_before := _warp_events.size()
		t.ok(_player.begin_warp(target), "leg %d: begin_warp(%d %s) starts the jump" % [leg, target, target_name])
		t.eq(_player.state, Player.State.WARPING, "leg %d: state is WARPING during the jump" % leg)
		t.ok(t.tree.paused, "leg %d: world is paused during warp" % leg)
		t.eq(int(v.cargo.get("warp_fuel", 0)), fuel_before - cost, "leg %d: warp fuel reduced by cost %d" % [leg, cost])
		# before midpoint: still in the old system
		await t.step(40)
		t.eq(_player.state, Player.State.WARPING, "leg %d: still WARPING before midpoint" % leg)
		t.eq(_player.system_id, from_sid, "leg %d: still in source system before midpoint" % leg)
		t.eq(_sys.sid, from_sid, "leg %d: StarSystem not rebuilt before midpoint" % leg)
		t.eq(_warp_events.size(), warp_count_before, "leg %d: no warp event before midpoint" % leg)
		# cross midpoint
		await t.step(35)
		t.eq(_player.system_id, target, "leg %d: player switched to target %d at midpoint" % [leg, target])
		t.eq(_sys.sid, target, "leg %d: StarSystem rebuilt for target" % leg)
		t.eq(_warp_events.size(), warp_count_before + 1, "leg %d: warp event fired once" % leg)
		if _warp_events.size() > warp_count_before:
			var we: Dictionary = _warp_events[_warp_events.size() - 1]
			t.eq(int(we.get("from", -1)), from_sid, "leg %d: warp event from id" % leg)
			t.eq(int(we.get("to", -1)), target, "leg %d: warp event to id" % leg)
		t.ok(_galaxy.is_visited(target), "leg %d: target marked visited" % leg)
		t.ok(_player._vessel_valid() and _player.vessel == v and is_instance_valid(v), "leg %d: vessel survives warp" % leg)
		t.ok(not is_instance_valid(old_content) or old_content.is_queued_for_deletion(), "leg %d: old SystemContent freed" % leg)
		var any_old_valid := false
		for op_v: Variant in old_planets:
			if is_instance_valid(op_v) and op_v is Node and not (op_v as Node).is_queued_for_deletion():
				any_old_valid = true
		t.ok(not any_old_valid, "leg %d: old planet nodes freed after warp" % leg)
		t.ok(_player.vessel_center().distance_to(_sys.arrival_point) < 80.0, "leg %d: vessel placed at arrival point (off %.1f px)" % [leg, _player.vessel_center().distance_to(_sys.arrival_point)])
		# finish warp
		await t.step(85)
		t.eq(_player.state, Player.State.PILOT, "leg %d: back in PILOT after warp" % leg)
		t.ok(not t.tree.paused, "leg %d: world unpaused after warp" % leg)
		t.ok(not v.freeze, "leg %d: vessel unfrozen after warp" % leg)
		t.ok(is_instance_valid(_sys) and _sys.details.get("name", "") == str(_galaxy.system(target).get("name", "")), "leg %d: new system details loaded" % leg)
		t.eq(_sys.station_list.size(), (_sys.details.get("stations", []) as Array).size(), "leg %d: new system stations match details" % leg)
		visited_targets[target] = true
		_invariants(t, "leg %d after warp" % leg, target)

		# --- save/load in space (leg 0 only) ---
		if leg == 0 and not space_save_done:
			space_save_done = true
			await _space_save_load(t, target, v)

		# --- pick a planet for descent ---
		var pick := _pick_descent_planet(_sys)
		t.ok(not pick.is_empty(), "leg %d: found a landable planet whose atmosphere is cleanly approachable" % leg)
		if pick.is_empty():
			# fall back: first planet entry
			for e_v: Variant in _sys.body_entries:
				var e0: Dictionary = e_v
				if str(e0.get("kind", "")) == "planet" and (e0.get("node", null) is Planet):
					pick = {"entry": e0, "dir": Vector2(-1.0, 0.0)}
					break
		if pick.is_empty():
			t.ok(false, "leg %d: no planet to descend to" % leg)
			continue
		var pentry: Dictionary = pick["entry"]
		var planet := pentry["node"] as Planet
		var pcenter: Vector2 = pentry["center"]
		var prad := float(pentry["radius"])
		var patmo := float(pentry.get("atmo_height", prad * 0.18))
		var pname := str(pentry.get("name", "planet"))
		var dir_to_planet: Vector2 = pick["dir"]
		var rot_facing := (-dir_to_planet).angle()   # ship forward points at the planet
		var com_vv: Variant = v.stats.get("com", Vector2.ZERO)
		var com_local: Vector2 = com_vv if com_vv is Vector2 else Vector2.ZERO
		# start inside the atmosphere ring at altitude ~0.55 R_atmo, approaching with 120 px/s + thrust
		var start_origin := pcenter + dir_to_planet * (prad + patmo * 0.55)
		var start_com := start_origin + com_local.rotated(rot_facing)
		var entered_before := _entered_events.size()
		_player.place_ship(start_com, rot_facing)
		v.linear_velocity = -dir_to_planet * 120.0
		await t.step(2)
		var atmo0 := _sys.atmosphere_at(v.global_position)
		t.ok(not atmo0.is_empty() and atmo0.get("planet", null) == planet, "leg %d: ship is in %s atmosphere at descent start (alt %.2f)" % [leg, pname, float(atmo0.get("altitude", -9.0))])
		t.press("thrust_fwd")
		var descent_frames := 0
		var reached := false
		for i in 420:
			await t.step(1)
			descent_frames += 1
			var atmo_i := _sys.atmosphere_at(v.global_position)
			if not atmo_i.is_empty() and atmo_i.get("planet", null) == planet and float(atmo_i.get("altitude", 1.0)) < 0.30:
				reached = true
				break
		t.release("thrust_fwd")
		t.ok(reached, "leg %d: real thrust descent reached altitude < 0.30 over %s in %d frames" % [leg, pname, descent_frames])
		t.ok(_entered_events.size() > entered_before, "leg %d: planet_entered fired during descent" % leg)
		await t.step(6)
		var mode_now := ""
		for e3: Dictionary in _sys.body_entries:
			if e3.get("node", null) == planet:
				mode_now = str(e3.get("mode", ""))
		var chunks_now := _planet_chunk_count(planet)
		t.eq(mode_now, "surface", "leg %d: %s switched to surface mode near the ground" % [leg, pname])
		t.gt(float(chunks_now), 0.0, "leg %d: terrain chunks stream near %s during descent (%d)" % [leg, pname, chunks_now])
		_invariants(t, "leg %d after descent" % leg, target)

		# --- land with the real land action ---
		var spot := _find_landing_spot(_sys, planet, pentry, _player, v, 0.0)
		t.ok(not spot.is_empty(), "leg %d: found a valid landing spot on %s" % [leg, pname])
		if spot.is_empty():
			_player.place_ship(_sys.arrival_point, 0.0)
			await t.step(2)
			continue
		_player.place_ship(spot["pos"] as Vector2, 0.0)
		await t.step(2)
		var landed_before := _landed_events.size()
		t.press("land")
		await t.step(2)
		t.release("land")
		await t.step(2)
		t.eq(_player.state, Player.State.LANDED, "leg %d: pressing land lands on %s" % [leg, pname])
		t.eq(v.freeze, true, "leg %d: landed vessel is frozen" % leg)
		t.eq(_landed_events.size(), landed_before + 1, "leg %d: player_landed event fired" % leg)
		t.ok(_sys.current_planet != null and is_instance_valid(_sys.current_planet), "leg %d: current_planet set" % leg)
		t.ok(Game.has_meta("planet") and Game.get_meta("planet") == _sys.current_planet, "leg %d: Game planet meta points at current_planet" % leg)
		await t.step(15)
		_invariants(t, "leg %d landed" % leg, target)
		var landed_planet := _sys.current_planet
		t.ok(landed_planet != null and is_instance_valid(landed_planet), "leg %d: landed planet node valid" % leg)
		var landed_chunks := 0
		if landed_planet != null and is_instance_valid(landed_planet) and landed_planet.has_method("chunk_count"):
			landed_chunks = int(landed_planet.call("chunk_count"))
		elif landed_planet != null and is_instance_valid(landed_planet):
			var stv: Variant = landed_planet.get("store")
			if stv != null and stv is Object:
				landed_chunks = int((stv as Object).call("loaded_count"))
		t.gt(float(landed_chunks), 0.0, "leg %d: terrain streaming active while landed (%d chunks)" % [leg, landed_chunks])
		t.ok(_player.prompt_text().to_lower().find("take off") >= 0, "leg %d: prompt offers take off while landed (%s)" % [leg, _player.prompt_text()])
		if not landed_planet_names.has(pname):
			landed_planet_names.append(pname)

		# --- save/load while landed (leg 1 only) ---
		if leg == 1 and not save_landed_done:
			save_landed_done = true
			await _landed_save_load(t, target, v)

		# --- on the last leg: die while landed and respawn ---
		if leg == 2:
			await _death_respawn(t, v)
			death_done = true
			break

		# --- take off with the real land action ---
		var took_before := _took_off_events.size()
		t.press("land")
		await t.step(2)
		t.release("land")
		await t.step(2)
		t.eq(_player.state, Player.State.PILOT, "leg %d: pressing land while landed takes off" % leg)
		t.eq(v.freeze, false, "leg %d: take-off unfreezes the vessel" % leg)
		t.gt(float(_took_off_events.size()), float(took_before), "leg %d: player_took_off event fired" % leg)
		t.ok(not Game.has_meta("planet"), "leg %d: landed planet meta cleared after take-off" % leg)
		t.eq(_sys.current_planet, null, "leg %d: current_planet cleared after take-off" % leg)
		var away := (v.global_position - (pentry["center"] as Vector2)).normalized()
		t.ok(v.linear_velocity.length() >= 20.0 and v.linear_velocity.dot(away) > 10.0, "leg %d: take-off velocity points away from the surface (%.1f px/s, dot %.1f)" % [leg, v.linear_velocity.length(), v.linear_velocity.dot(away)])
		_invariants(t, "leg %d after take-off" % leg, target)

		# --- prepare for next warp: park at the arrival point ---
		if leg < 2:
			_player.place_ship(_sys.arrival_point, 0.0)
			await t.step(2)
			_invariants(t, "leg %d parked" % leg, target)

	if landed_planet_names.size() > 0:
		print("   landed planets: ", ", ".join(landed_planet_names))

	if not death_done:
		t.ok(false, "death-while-landed/respawn scenario did not run")

	# --- cleanup ------------------------------------------------------------------------------
	_cleanup(t)
	await t.step(4)
	Ev.off("warp", _on_warp)
	Ev.off("player_landed", _on_landed)
	Ev.off("player_took_off", _on_took_off)
	Ev.off("planet_entered", _on_entered)
	Ev.off("toast", _on_toast)
	StarSystem.planet_script_override = _prev_override
	Save.delete_save(SAVE_SLOT)
	print("   journey done: warp events %d, planet_entered %d, landed %d, took_off %d, toasts %d" % [_warp_events.size(), _entered_events.size(), _landed_events.size(), _took_off_events.size(), _toasts.size()])
	var enames: Array[String] = []
	for e_v: Variant in _entered_events:
		enames.append(str((e_v as Dictionary).get("name", "?")))
	print("   planet_entered sequence: ", ", ".join(enames))

func _cleanup(t: TestCtx) -> void:
	for a: String in InputMap.get_actions():
		if not a.begins_with("ui_"):
			Input.action_release(a)
	Sfx.stop_all()
	OS.delay_msec(60)
	t.tree.paused = false
	if Game.ui != null and is_instance_valid(Game.ui):
		(Game.ui as ScreenManager).close_all()
	if _main != null and is_instance_valid(_main):
		_main.queue_free()
	_main = null
	Save.delete_save(SAVE_SLOT)

func _invariants(t: TestCtx, tag: String, expected_sid: int) -> void:
	var ok_all := true
	var problems: Array[String] = []
	if not (Game.world is StarSystem):
		ok_all = false
		problems.append("Game.world is not StarSystem")
	if Game.system != Game.world:
		ok_all = false
		problems.append("Game.system != Game.world")
	if _sys == null or not is_instance_valid(_sys):
		ok_all = false
		problems.append("StarSystem instance invalid")
	else:
		if _sys.sid != expected_sid:
			ok_all = false
			problems.append("sys.sid %d != %d" % [_sys.sid, expected_sid])
		if _sys.details.is_empty():
			ok_all = false
			problems.append("sys.details empty")
		if _sys.sid != _player.system_id:
			ok_all = false
			problems.append("sys.sid %d != player.system_id %d" % [_sys.sid, _player.system_id])
	if _player.system_id != expected_sid:
		ok_all = false
		problems.append("player.system_id %d != %d" % [_player.system_id, expected_sid])
	if not (Game.player == _player):
		ok_all = false
		problems.append("Game.player changed")
	var st := _player.state
	if not (st in [Player.State.PILOT, Player.State.LANDED, Player.State.WARPING, Player.State.MENU, Player.State.BUILDER, Player.State.ON_FOOT, Player.State.DEAD]):
		ok_all = false
		problems.append("invalid state %d" % st)
	else:
		if st != Player.State.DEAD:
			if not _player._vessel_valid():
				ok_all = false
				problems.append("vessel invalid in state %d" % st)
			else:
				var v := _player.vessel
				if not is_instance_valid(v) or not v.is_inside_tree():
					ok_all = false
					problems.append("vessel not in tree")
				elif not v.global_position.is_finite() or not v.linear_velocity.is_finite() or not is_finite(v.rotation) or not is_finite(v.angular_velocity):
					ok_all = false
					problems.append("vessel transform non-finite")
				if v.get_parent() != _sys and st != Player.State.WARPING:
					ok_all = false
					problems.append("vessel parent is not the current StarSystem")
	if st == Player.State.LANDED:
		if not _player.is_landed():
			ok_all = false
			problems.append("LANDED but is_landed() false")
		if _sys != null and is_instance_valid(_sys) and (_sys.current_planet == null or not is_instance_valid(_sys.current_planet)):
			ok_all = false
			problems.append("LANDED but current_planet invalid")
		if not Game.has_meta("planet"):
			ok_all = false
			problems.append("LANDED but no Game planet meta")
		if _player._vessel_valid() and not _player.vessel.freeze:
			ok_all = false
			problems.append("LANDED but vessel not frozen")
	elif st == Player.State.PILOT:
		if _player.is_landed():
			ok_all = false
			problems.append("PILOT but is_landed() true")
		if Game.has_meta("planet"):
			ok_all = false
			problems.append("PILOT but planet meta still set")
		if _player._vessel_valid() and _player.vessel.freeze:
			ok_all = false
			problems.append("PILOT but vessel frozen")
	if ok_all:
		t.ok(true, "invariants ok: %s (sid %d state %d)" % [tag, expected_sid, st])
	else:
		t.ok(false, "invariants violated at %s: %s" % [tag, "; ".join(problems)])

func _check_unchanged(t: TestCtx, tag: String, state_before: int, sys_before: int, fuel_before: int, pos_before: Vector2) -> void:
	t.eq(_player.state, state_before, "%s: state unchanged" % tag)
	t.eq(_player.system_id, sys_before, "%s: player.system_id unchanged" % tag)
	t.eq(_sys.sid, sys_before, "%s: StarSystem sid unchanged" % tag)
	t.eq(int(_player.vessel.cargo.get("warp_fuel", 0)), fuel_before, "%s: warp fuel unchanged" % tag)
	t.ok(not t.tree.paused, "%s: tree not paused" % tag)
	t.ok(_player._vessel_valid() and _player.vessel_center().distance_to(pos_before) < 1.0, "%s: vessel position unchanged (off %.2f px)" % [tag, _player.vessel_center().distance_to(pos_before)])

func _pick_target(cur: int, visited: Dictionary) -> int:
	var range_v := int(_player.warp_stats().get("range", 0))
	var fuel := int(_player.vessel.cargo.get("warp_fuel", 0))
	var reach := _galaxy.within_range(cur, range_v)
	for id: int in reach:
		if visited.has(id):
			continue
		if _galaxy.fuel_cost(cur, id) > fuel:
			continue
		var det := _galaxy.system_details(id)
		if (det.get("planets", []) as Array).is_empty():
			continue
		if _galaxy.system(id).get("faction", "") == "swarm" and reach.size() > 4:
			continue
		return id
	return -1

func _pick_target_any(cur: int) -> int:
	var range_v := int(_player.warp_stats().get("range", 0))
	var reach := _galaxy.within_range(cur, range_v)
	for id: int in reach:
		var det := _galaxy.system_details(id)
		if not (det.get("planets", []) as Array).is_empty():
			return id
	return -1

func _pick_descent_planet(sys: StarSystem) -> Dictionary:
	var dirs: Array[Vector2] = [Vector2(1.0, 0.0), Vector2(-1.0, 0.0), Vector2(0.0, 1.0), Vector2(0.0, -1.0), Vector2(1, 1).normalized(), Vector2(-1, 1).normalized(), Vector2(1, -1).normalized(), Vector2(-1, -1).normalized()]
	for e_v: Variant in sys.body_entries:
		var entry: Dictionary = e_v
		if str(entry.get("kind", "")) != "planet":
			continue
		var node_v: Variant = entry.get("node", null)
		if not (node_v is Planet):
			continue
		var c: Vector2 = entry["center"]
		var rad := float(entry["radius"])
		var atmo := float(entry.get("atmo_height", rad * 0.18))
		for dir_v: Vector2 in dirs:
			# start point at altitude ~0.55
			var start := c + dir_v * (rad + atmo * 0.55)
			var a0 := sys.atmosphere_at(start)
			if a0.is_empty() or a0.get("planet", null) != node_v:
				continue
			# check that the descent line at altitude 0.30 also belongs to the same body
			var near := c + dir_v * (rad + atmo * 0.30)
			var a1 := sys.atmosphere_at(near)
			if a1.is_empty() or a1.get("planet", null) != node_v:
				continue
			# must have a valid landing spot on this planet at this approach direction
			var spot := _find_landing_spot(sys, node_v as Planet, entry, _player, _player.vessel, 0.0)
			if spot.is_empty():
				continue
			return {"entry": entry, "dir": dir_v}
	return {}

func _find_landing_spot(sys: StarSystem, planet: Planet, entry: Dictionary, player: Player, v: Vessel, rot: float) -> Dictionary:
	var pcenter: Vector2 = entry["center"] as Vector2
	var pr := float(entry["radius"])
	var footprint := float(player.call("_landing_footprint", v))
	var com_vv: Variant = v.stats.get("com", Vector2.ZERO)
	var com_local: Vector2 = com_vv if com_vv is Vector2 else Vector2.ZERO
	var com_off := com_local.rotated(rot)
	for ring_i in 12:
		var frac := 0.80 - 0.06 * float(ring_i)
		if frac < 0.1:
			break
		for a_i in 32:
			var ang := TAU * float(a_i) / 32.0
			var cand := pcenter + Vector2(cos(ang), sin(ang)) * pr * frac
			var atmo := sys.atmosphere_at(cand)
			if atmo.is_empty() or atmo.get("planet", null) != planet:
				continue
			var chk_v: Variant = planet.call("landing_check", cand, footprint)
			if chk_v is Dictionary and bool((chk_v as Dictionary).get("ok", false)):
				return {"pos": cand + com_off, "anchor": cand, "planet": planet, "entry": entry}
	return {}

func _planet_chunk_count(planet: Planet) -> int:
	var st_v: Variant = planet.get("store")
	if st_v != null and st_v is Object and (st_v as Object).has_method("loaded_count"):
		return int((st_v as Object).call("loaded_count"))
	return -1

func _space_save_load(t: TestCtx, sid: int, v: Vessel) -> void:
	var saved_pos := _player.vessel_center()
	var saved_rot := v.rotation
	var saved_fuel := int(v.cargo.get("warp_fuel", 0))
	t.eq(Save.save_game(SAVE_SLOT, "breaker_space"), true, "space save succeeds (%s)" % Save.last_error)
	var other := (sid + 7) % _galaxy.systems.size()
	if other == sid:
		other = (sid + 1) % _galaxy.systems.size()
	t.ok(_player.enter_system(other, Vector2(16000.0, 0.0), 0.0), "mutate: enter another system (%d)" % other)
	await t.step(3)
	t.eq(_player.system_id, other, "mutated to another system before loading")
	t.eq(Save.load_game(SAVE_SLOT), true, "space load succeeds (%s)" % Save.last_error)
	await t.step(5)
	t.eq(_player.system_id, sid, "space load restores system id")
	t.eq(_sys.sid, sid, "space load rebuilds the saved StarSystem")
	t.eq(_player.state, Player.State.PILOT, "space load restores PILOT")
	t.ok(_player._vessel_valid() and is_instance_valid(_player.vessel), "space load leaves a valid vessel")
	if _player._vessel_valid():
		v = _player.vessel
		t.ok(_player.vessel_center().distance_to(saved_pos) < 30.0, "space load restores vessel position (off %.2f px)" % _player.vessel_center().distance_to(saved_pos))
		t.approx(v.rotation, saved_rot, 0.02, "space load restores vessel rotation")
		t.eq(int(v.cargo.get("warp_fuel", 0)), saved_fuel, "space load restores warp fuel")
	_invariants(t, "after space save/load", sid)

func _landed_save_load(t: TestCtx, sid: int, v: Vessel) -> void:
	var planet := _sys.current_planet
	var saved_key := _player.landed_key()
	var saved_pid := _player.landed_planet_id()
	var saved_mid := _player.landed_moon_id()
	var pcenter := Player._planet_center_of(planet) if planet != null and is_instance_valid(planet) else Vector2.ZERO
	var saved_rel := _player.vessel_center() - pcenter
	var saved_rot := v.rotation
	var saved_fuel := int(v.cargo.get("warp_fuel", 0))
	var saved_pname := str(planet.name) if planet != null and is_instance_valid(planet) else ""
	t.eq(Save.save_game(SAVE_SLOT, "breaker_landed"), true, "landed save succeeds (%s)" % Save.last_error)
	var other := (sid + 11) % _galaxy.systems.size()
	if other == sid:
		other = (sid + 1) % _galaxy.systems.size()
	_player.enter_system(other, Vector2(16000.0, 0.0), 0.0)
	await t.step(3)
	t.eq(_player.system_id, other, "mutated to another system while previously landed")
	t.ok(not _player.is_landed(), "mutated state is not landed")
	t.eq(Save.load_game(SAVE_SLOT), true, "landed load succeeds (%s)" % Save.last_error)
	await t.step(6)
	t.eq(_player.system_id, sid, "landed load restores system id")
	t.eq(_sys.sid, sid, "landed load rebuilds the saved StarSystem")
	t.eq(_player.state, Player.State.LANDED, "landed load restores LANDED state")
	t.ok(_player.is_landed(), "is_landed() true after landed load")
	t.ok(_player._vessel_valid() and is_instance_valid(_player.vessel), "landed load leaves a valid vessel")
	v = _player.vessel
	t.eq(v.freeze, true, "landed load freezes the vessel")
	planet = _sys.current_planet
	t.ok(planet != null and is_instance_valid(planet), "landed load restores current_planet")
	if planet != null and is_instance_valid(planet):
		t.eq(str(planet.name), saved_pname, "landed load restores the same planet (%s)" % saved_pname)
		var pcenter_now := Player._planet_center_of(planet)
		var rel_now := _player.vessel_center() - pcenter_now
		t.ok(rel_now.distance_to(saved_rel) < 4.0, "landed load restores position relative to the planet (off %.3f px)" % rel_now.distance_to(saved_rel))
	t.eq(_player.landed_key(), saved_key, "landed load restores landed_key")
	t.eq(_player.landed_planet_id(), saved_pid, "landed load restores landed_planet_id")
	t.eq(_player.landed_moon_id(), saved_mid, "landed load restores landed_moon_id")
	t.approx(v.rotation, saved_rot, 0.02, "landed load restores rotation")
	t.eq(int(v.cargo.get("warp_fuel", 0)), saved_fuel, "landed load restores warp fuel")
	t.ok(not t.tree.paused, "landed load leaves tree unpaused")
	await t.step(20)
	_invariants(t, "after landed save/load", sid)
	var chunks := 0
	if _sys.current_planet != null and is_instance_valid(_sys.current_planet):
		var stv: Variant = _sys.current_planet.get("store")
		if stv != null and stv is Object:
			chunks = int((stv as Object).call("loaded_count"))
	t.gt(float(chunks), 0.0, "terrain streaming active after landed load (%d chunks)" % chunks)

func _death_respawn(t: TestCtx, v: Vessel) -> void:
	var sid := _player.system_id
	var old_v := _player.vessel
	t.ok(old_v != null and is_instance_valid(old_v), "ship exists before death-while-landed")
	var spawn_expected: Vector2 = _sys.spawn_point
	var loop_n := 0
	while is_instance_valid(old_v) and old_v.design != null and old_v.design.part_count() > 0 and loop_n < 200:
		loop_n += 1
		var keys: Array = old_v.design.parts.keys()
		if keys.is_empty():
			break
		old_v.destroy_part(int(keys[0]), "breaker_test")
		if _player.state == Player.State.DEAD:
			break
	await t.step(4)
	t.eq(_player.state, Player.State.DEAD, "destroying the ship while landed enters DEAD (destroyed in %d part removals)" % loop_n)
	t.ok(old_v == null or not is_instance_valid(old_v) or old_v.is_queued_for_deletion(), "destroyed vessel is freed/queued")
	t.ok(not _player.is_landed(), "death clears landed state")
	t.ok(not Game.has_meta("planet"), "death clears Game planet meta")
	t.ok(_sys.current_planet == null, "death clears StarSystem.current_planet")
	t.ok(t.tree.paused, "death screen pauses the tree")
	t.ok(_player.death_screen != null and is_instance_valid(_player.death_screen), "death screen exists")
	t.ok(not _player._vessel_valid(), "player has no valid vessel while dead")
	# respawn
	_player.respawn()
	await t.step(6)
	t.eq(_player.state, Player.State.PILOT, "respawn returns to PILOT")
	t.ok(not t.tree.paused, "respawn unpauses the tree")
	t.ok(_player._vessel_valid() and is_instance_valid(_player.vessel) and _player.vessel.is_inside_tree(), "respawn creates a fresh valid vessel in the tree")
	var nv := _player.vessel
	t.ok(nv != old_v, "respawned vessel is a new node")
	t.ok(not nv.freeze, "respawned vessel is not frozen")
	t.eq(_player.system_id, sid, "respawn keeps the player in the same system")
	t.eq(_sys.sid, sid, "respawn leaves the StarSystem on the same sid")
	t.ok(Game.world is StarSystem and Game.system == Game.world, "Game.world still the StarSystem after respawn")
	t.ok(_player.vessel_center().distance_to(spawn_expected) < 120.0, "respawn places the vessel at the system spawn point (off %.1f px)" % _player.vessel_center().distance_to(spawn_expected))
	t.ok(not _player.is_landed() and not Game.has_meta("planet"), "respawned state is not landed")
	t.ok(_player.vessel_center().is_finite() and nv.linear_velocity.is_finite(), "respawned vessel transform finite")
	_invariants(t, "after death/respawn", sid)
	await t.step(15)
	_invariants(t, "after death/respawn +15f", sid)
	var ws := _player.warp_stats()
	print("   respawn: new vessel '%s' at spawn_point +%.1f px, warp_stats range=%d fuel=%d has_drive=%s" % [str(nv.design.name if nv.design != null else "?"), _player.vessel_center().distance_to(spawn_expected), int(ws.get("range", 0)), int(ws.get("fuel", 0)), str(ws.get("has_drive", false))])
	# The respawned ship should be controllable: thrust should move it without errors/NaN.
	t.press("thrust_fwd")
	await t.step(10)
	t.release("thrust_fwd")
	t.ok(_player.state == Player.State.PILOT and _player._vessel_valid() and _player.vessel.linear_velocity.is_finite(), "respawned ship can thrust without error/NaN")
