extends RefCounted
## Landing / atmosphere / galaxy map / warp / save-load integration test.
## Part 1 boots the real main in `--arena=default` (test runner) mode and checks that landing does
## nothing in the arena. Part 2 boots main in galaxy mode (forced_mode = "galaxy") with the home
## system built, flies the ship into a planet's atmosphere, lands, takes off, opens the galaxy map,
## warps, checks all refusal paths (fuel, drive, range) and does a save/load round trip.

const MAIN_SCENE := "res://src/main.tscn"
const TEST_PLANET := "res://tests/scenarios/galaxy_test_planet.gd"
const REAL_PLANET := "res://src/world/planet.gd"
const GALAXY_SEED := 20261215
const SAVE_SLOT := "galaxy_landing_test"

var _main: Node = null
var _events: Dictionary = {}
var _toasts: Array = []
var _prev_override: GDScript = null
var _used_standin: bool = false

func run(t: TestCtx) -> void:
	await t.step(1)
	for ev_name: String in ["warp", "player_landed", "player_took_off", "planet_entered", "planet_left", "fx_atmo_entry", "toast", "save_request"]:
		_events[ev_name] = []
	Ev.on("warp", _on_warp)
	Ev.on("player_landed", _on_landed)
	Ev.on("player_took_off", _on_took_off)
	Ev.on("planet_entered", _on_planet_entered)
	Ev.on("planet_left", _on_planet_left)
	Ev.on("fx_atmo_entry", _on_atmo_entry)
	Ev.on("toast", _on_toast)
	Ev.on("save_request", _on_save_request)
	_prev_override = StarSystem.planet_script_override
	if not ResourceLoader.exists(REAL_PLANET):
		StarSystem.planet_script_override = load(TEST_PLANET) as GDScript
		_used_standin = true
		print("   (src/world/planet.gd missing: using tests/scenarios/galaxy_test_planet.gd stand-in)")

	await _part1_arena(t)
	await _part2_galaxy(t)

	# --- cleanup -----------------------------------------------------------------------------
	t.release_all()
	Sfx.stop_all()
	OS.delay_msec(80)
	if t.tree.paused:
		t.tree.paused = false
	if Game.ui != null and is_instance_valid(Game.ui):
		(Game.ui as ScreenManager).close_all()
	if _main != null and is_instance_valid(_main):
		_main.queue_free()
	_main = null
	await t.step(4)
	Save.delete_save(SAVE_SLOT)
	StarSystem.planet_script_override = _prev_override
	Ev.off("warp", _on_warp)
	Ev.off("player_landed", _on_landed)
	Ev.off("player_took_off", _on_took_off)
	Ev.off("planet_entered", _on_planet_entered)
	Ev.off("planet_left", _on_planet_left)
	Ev.off("fx_atmo_entry", _on_atmo_entry)
	Ev.off("toast", _on_toast)
	Ev.off("save_request", _on_save_request)

func _on_warp(d: Dictionary) -> void:
	(_events["warp"] as Array).append(d)

func _on_landed(d: Dictionary) -> void:
	(_events["player_landed"] as Array).append(d)

func _on_took_off(d: Dictionary) -> void:
	(_events["player_took_off"] as Array).append(d)

func _on_planet_entered(d: Dictionary) -> void:
	(_events["planet_entered"] as Array).append(d)

func _on_planet_left(d: Dictionary) -> void:
	(_events["planet_left"] as Array).append(d)

func _on_atmo_entry(d: Dictionary) -> void:
	(_events["fx_atmo_entry"] as Array).append(d)

func _on_toast(d: Dictionary) -> void:
	_toasts.append(d)

func _on_save_request(d: Dictionary) -> void:
	(_events["save_request"] as Array).append(d)

func _last_toast() -> String:
	if _toasts.is_empty():
		return ""
	return str((_toasts[_toasts.size() - 1] as Dictionary).get("text", ""))

func _count(ev_name: String) -> int:
	return (_events.get(ev_name, []) as Array).size()

# --- Part 1: arena mode ----------------------------------------------------------------------

func _part1_arena(t: TestCtx) -> void:
	_main = (load(MAIN_SCENE) as PackedScene).instantiate()
	t.tree.root.add_child(_main)
	await t.step(4)
	t.ok(Game.world is Arena, "arena mode still boots the Arena (test runner / --arena=default)")
	var main := _main
	t.eq(bool(main.get("is_galaxy")), false, "main reports arena mode")
	var player := Game.player as Player
	t.ok(player != null and player.state == Player.State.PILOT, "arena: player starts in PILOT")
	var v := player.vessel
	t.ok(v != null and is_instance_valid(v), "arena: starter ship exists")
	var pos_before := v.global_position if v != null else Vector2.ZERO
	# Pressing the land action in the arena does nothing.
	Input.action_press("land")
	await t.step(3)
	Input.action_release("land")
	await t.step(2)
	t.eq(player.state, Player.State.PILOT, "arena: land action keeps PILOT")
	t.ok(v != null and is_instance_valid(v) and not v.freeze, "arena: vessel is not frozen by land")
	t.eq(_count("player_landed"), 0, "arena: no player_landed event")
	t.ok(v != null and v.global_position.distance_to(pos_before) < 200.0, "arena: ship is not teleported")
	# Map action does nothing in the arena.
	Input.action_press("map")
	await t.step(3)
	Input.action_release("map")
	await t.step(2)
	t.ok(not (Game.ui as ScreenManager).is_open("galaxy_map"), "arena: galaxy map does not open")
	t.ok(not t.tree.paused, "arena: tree not paused by map action")
	# Free the arena main and let everything settle.
	t.release_all()
	Ev.emit("save_request", {"reason": "arena_noop"})
	_main.queue_free()
	_main = null
	await t.step(4)
	t.ok(Game.world == null, "arena main cleaned up")

# --- Part 2: galaxy mode ---------------------------------------------------------------------

func _part2_galaxy(t: TestCtx) -> void:
	_main = (load(MAIN_SCENE) as PackedScene).instantiate()
	_main.set("forced_mode", "galaxy")
	t.tree.root.add_child(_main)
	await t.step(5)
	t.ok(Game.world is StarSystem, "galaxy mode boots a StarSystem, not the Arena")
	var sys := Game.world as StarSystem
	t.ok(sys != null and sys == Game.system, "Game.system is the StarSystem")
	t.ok(Game.camera is CameraRig, "CameraRig exists in galaxy mode")
	t.ok(Game.player is Player, "Player exists in galaxy mode")
	var player := Game.player as Player
	var main := _main
	var galaxy: Galaxy = main.get("galaxy") as Galaxy
	t.ok(galaxy != null, "main holds the generated galaxy")
	t.eq(int(Game.galaxy_seed), GALAXY_SEED, "default deterministic galaxy seed is used when Game.galaxy_seed is 0")
	t.eq(sys.sid, 0, "starts in the home system (id 0)")
	t.eq(player.system_id, 0, "player.system_id is the home system")
	t.ok(galaxy.is_visited(0), "home system is marked visited")
	t.ok(galaxy.known_stations.has(0), "home main station is recorded as known")
	var det: Dictionary = sys.details
	var expected_bodies := 0
	for p_v: Variant in (det.get("planets", []) as Array):
		expected_bodies += 1 + ((p_v as Dictionary).get("moons", []) as Array).size()
	t.eq(sys.planet_nodes.size(), expected_bodies, "home system has one Planet node per planet and moon")
	t.eq(sys.station_list.size(), 2, "home system has its 2 stations")
	t.ok(sys.fields.size() >= 1, "home system has an asteroid field")
	t.ok(main.get("warp_overlay") is WarpOverlay, "warp overlay exists")
	var overlay := main.get("warp_overlay") as WarpOverlay
	t.ok((Game.ui as ScreenManager).has_screen("galaxy_map"), "galaxy_map screen is registered")
	t.ok(Save.providers.has("galaxy"), "galaxy save provider is registered")

	var v := player.vessel
	t.ok(v != null and is_instance_valid(v), "starter ship spawned in the star system")
	if v == null or not is_instance_valid(v):
		return
	t.eq(v.get_parent(), sys, "player ship lives in the StarSystem")
	var ws := player.warp_stats()
	t.ok(int(ws.get("range", 0)) >= 1, "galaxy starter ship has a warp drive (range %d)" % int(ws.get("range", 0)))
	t.ok(int(ws.get("fuel", 0)) >= 2, "galaxy starter ship carries 2 starting warp fuel cells (%d)" % int(ws.get("fuel", 0)))
	t.ok(bool(ws.get("can_warp", false)), "warp_stats reports can_warp")
	# Spawn near the main station.
	t.ok(player.vessel_center().distance_to(sys.spawn_point) < 20.0, "ship spawns at the home spawn point near the station")
	var st0 := sys.station_list[0] as Vessel
	t.ok(st0 != null and st0.freeze, "main station vessel is frozen")
	t.ok(sys.spawn_point.distance_to(sys.main_station_pos) < 2600.0, "home spawn point is close to the main station")

	var cam := Game.camera as CameraRig
	var deep_zoom := float(player._deep_space_zoom())
	t.approx(cam.zoom_goal(), deep_zoom, 0.02, "deep space zoom goal is the ship-size base zoom (~0.74-0.75)")
	t.eq(overlay.atmo_alpha() < 0.001 if overlay != null else true, true, "no atmosphere tint in deep space")

	# --- continuous descent: fly into the homeworld's atmosphere ------------------------------
	var world_entry: Dictionary = {}
	for entry: Dictionary in sys.body_entries:
		if str(entry.get("kind", "")) == "planet":
			var bid := str(entry.get("biome", ""))
			if bid == "verdant" or bid == "desert":
				world_entry = entry
				break
	if world_entry.is_empty():
		for entry2: Dictionary in sys.body_entries:
			if str(entry2.get("kind", "")) == "planet":
				world_entry = entry2
				break
	t.ok(not world_entry.is_empty(), "found a planet to descend to")
	if world_entry.is_empty():
		return
	var planet := world_entry["node"] as Node2D
	var pcenter: Vector2 = world_entry["center"]
	var pradius := float(world_entry["radius"])
	var patmo := float(world_entry.get("atmo_height", pradius * 0.18))
	var pname := str(world_entry.get("name", "planet"))
	var dir_to_planet := Vector2(-1.0, 0.0)
	var start_pos := pcenter - dir_to_planet * (pradius + patmo + 650.0)
	player.place_ship(start_pos, PI)   # facing -X, toward the planet
	await t.step(2)
	t.eq(sys.atmosphere_at(v.global_position).is_empty(), true, "ship starts outside the atmosphere")
	var fuel_before_flight := int(v.cargo.get("warp_fuel", 0))
	Input.action_press("thrust_fwd")
	var frames := 0
	for i in 500:
		await t.step(1)
		frames += 1
		if _count("planet_entered") > 0:
			break
	Input.action_release("thrust_fwd")
	print("   descent: entered atmosphere after %d frames of thrust_fwd" % frames)
	t.ok(_count("planet_entered") > 0, "flying toward the planet enters its atmosphere")
	t.ok(_count("fx_atmo_entry") > 0, "atmosphere entry emits fx_atmo_entry")
	if _count("planet_entered") > 0:
		var pe: Dictionary = (_events["planet_entered"] as Array)[_events["planet_entered"].size() - 1]
		t.eq(str(pe.get("name", "")), pname, "planet_entered carries the planet name")
		t.ok(pe.get("planet", null) == planet, "planet_entered carries the Planet node")
	t.ok(overlay != null and overlay.atmo_alpha() > 0.01, "atmosphere tint overlay is active at the rim (alpha %.3f)" % (overlay.atmo_alpha() if overlay != null else 0.0))
	# Keep descending with thrust_fwd until the surface streams in under the camera.
	Input.action_press("thrust_fwd")
	var descend_frames := 0
	var chunk_count := _planet_chunk_count(planet)
	for i in 900:
		await t.step(1)
		descend_frames += 1
		var atmo_i := sys.atmosphere_at(v.global_position)
		if not atmo_i.is_empty() and float(atmo_i.get("altitude", 1.0)) < 0.3:
			chunk_count = _planet_chunk_count(planet)
			if chunk_count != 0:
				break
	Input.action_release("thrust_fwd")
	print("   descent: reached surface streaming after %d more frames (chunks %d)" % [descend_frames, chunk_count])
	var atmo_now := sys.atmosphere_at(v.global_position)
	t.ok(not atmo_now.is_empty(), "ship is still inside the atmosphere")
	if not atmo_now.is_empty():
		var alt_now := float(atmo_now.get("altitude", 1.0))
		t.ok(alt_now < 0.35, "ship altitude decreased toward the surface (altitude %.2f)" % alt_now)
	t.gt(cam.zoom_goal(), deep_zoom + 0.05, "camera zoom goal rose inside the atmosphere (%.3f vs deep %.3f)" % [cam.zoom_goal(), deep_zoom])
	# Streaming: the planet switches to surface mode and chunks exist around the camera.
	var mode_now := ""
	for entry3: Dictionary in sys.body_entries:
		if entry3.get("node", null) == planet:
			mode_now = str(entry3.get("mode", ""))
	t.eq(mode_now, "surface", "planet switched to surface streaming mode near the ground")
	if chunk_count >= 0:
		t.gt(float(chunk_count), 0.0, "terrain chunks exist under the camera while approaching/landing")
	# Zoom truly rises toward ~1.15-1.27 when deep inside the atmosphere.
	await t.step(60)
	t.ok(cam.zoom.x > deep_zoom + 0.08, "camera actually zooms in during descent (zoom %.3f)" % cam.zoom.x)

	# --- landing checks ----------------------------------------------------------------------
	# The planet has been orbiting while we flew: refresh its current centre before scanning.
	pcenter = world_entry["center"] as Vector2
	# Player landing checks use `vessel.global_position` (the vessel origin, not its centre of
	# mass), so scan anchors for that point and convert to the COM position that place_ship()
	# expects: com_world = origin + com.rotated(rot).
	var footprint := float(player._landing_footprint(v))
	var com_vv: Variant = v.stats.get("com", Vector2.ZERO)
	var com_local: Vector2 = com_vv if com_vv is Vector2 else Vector2.ZERO
	var rot_test := 0.0
	var com_off := com_local.rotated(rot_test)
	var ok_pos := Vector2.INF      # COM position to pass to place_ship
	var liquid_pos := Vector2.INF  # COM position over liquid
	var ok_anchor := Vector2.INF
	var too_high_anchor := pcenter + Vector2(pradius + patmo * 0.55, 0.0)
	for ring_i in 9:
		var frac := 0.82 - 0.08 * float(ring_i)
		for a_i in 24:
			var ang := TAU * float(a_i) / 24.0
			var cand := pcenter + Vector2(cos(ang), sin(ang)) * pradius * frac
			var chk_v: Variant = planet.call("landing_check", cand, footprint)
			var chk: Dictionary = chk_v if chk_v is Dictionary else {}
			var reason := str(chk.get("reason", "")).to_lower()
			if bool(chk.get("ok", false)):
				if not ok_pos.is_finite():
					ok_anchor = cand
					ok_pos = cand + com_off
			elif liquid_pos == Vector2.INF and (reason.find("liquid") >= 0 or reason.find("water") >= 0 or reason.find("lava") >= 0 or reason.find("ocean") >= 0 or reason.find("acid") >= 0 or reason.find("tar") >= 0 or reason.find("molten") >= 0):
				liquid_pos = cand + com_off
		if ok_pos.is_finite() and liquid_pos != Vector2.INF:
			break
	t.ok(ok_pos.is_finite(), "found solid ground for landing")
	if not ok_pos.is_finite():
		return
	t.ok(liquid_pos != Vector2.INF, "found a liquid spot that refuses landing")

	# Too high: refused.
	player.place_ship(too_high_anchor + com_off, rot_test)
	await t.step(1)
	var high_ok := player.request_land()
	t.eq(high_ok, false, "landing is refused while too high above the surface")
	t.ok(_last_toast().to_lower().find("high") >= 0 or _last_toast().to_lower().find("descend") >= 0, "too-high refusal explains why (%s)" % _last_toast())
	t.eq(player.state, Player.State.PILOT, "still PILOT after too-high refusal")

	# Too fast: refused.
	player.place_ship(ok_pos, rot_test)
	await t.step(1)
	v.linear_velocity = Vector2(0.0, 220.0)
	var fast_ok := player.request_land()
	t.eq(fast_ok, false, "landing is refused while too fast")
	t.ok(_last_toast().to_lower().find("fast") >= 0 or _last_toast().to_lower().find("slow") >= 0, "too-fast refusal explains why (%s)" % _last_toast())
	t.eq(player.state, Player.State.PILOT, "still PILOT after too-fast refusal")
	t.ok(not v.freeze, "vessel stays unfrozen after refused landing")

	# Over liquid: refused. (No physics step between place_ship and request_land: the planet is
	# orbiting, and the large Pathfinder footprint could otherwise drift off the sampled patch.)
	if liquid_pos != Vector2.INF:
		player.place_ship(liquid_pos, rot_test)
		var liq_ok := player.request_land()
		t.eq(liq_ok, false, "landing is refused over liquid")
		t.ok(_last_toast().to_lower().find("liquid") >= 0 or _last_toast().to_lower().find("ground") >= 0 or _last_toast().to_lower().find("land") >= 0, "liquid refusal explains why (%s)" % _last_toast())
		t.eq(player.state, Player.State.PILOT, "still PILOT after liquid refusal")

	# Slow over ground: lands.
	player.place_ship(ok_pos, rot_test)
	await t.step(2)
	var landed_before := _count("player_landed")
	var landed_ok := player.request_land()
	t.eq(landed_ok, true, "landing succeeds when slow over solid ground inside the atmosphere")
	t.eq(player.state, Player.State.LANDED, "state is LANDED after landing")
	t.eq(v.freeze, true, "LANDED freezes the vessel")
	t.eq(v.freeze_mode, RigidBody2D.FREEZE_MODE_STATIC, "LANDED uses static freeze mode")
	t.ok(v.linear_velocity.length() < 0.01, "vessel is at rest after landing")
	t.eq(sys.current_planet, planet, "Game.world.current_planet references the landed planet")
	t.ok(Game.has_meta("planet") and Game.get_meta("planet") == planet, "Game planet meta is set for on-foot use")
	t.eq(_count("player_landed"), landed_before + 1, "player_landed event fired")
	if _count("player_landed") > landed_before:
		var le: Dictionary = (_events["player_landed"] as Array)[_events["player_landed"].size() - 1]
		t.ok(le.get("planet", null) == planet, "player_landed carries the planet")
		t.ok(le.get("pos", null) is Vector2, "player_landed carries the landing position")
	t.ok(_last_toast().find("Landed on") >= 0 and _last_toast().find(pname) >= 0, "landing toast names the planet (%s)" % _last_toast())
	t.ok(player.prompt_text().to_lower().find("take off") >= 0, "prompt offers take off while landed")
	var landed_pos := v.global_position
	var planet_c0 := world_entry["center"] as Vector2
	var rel0 := landed_pos - planet_c0
	await t.step(10)
	var planet_c1 := world_entry["center"] as Vector2
	t.ok((v.global_position - planet_c1).distance_to(rel0) < 0.5, "landed vessel stays fixed relative to the planet surface while it orbits")

	# Take off with the land action.
	Input.action_press("land")
	await t.step(2)
	Input.action_release("land")
	await t.step(1)
	t.eq(player.state, Player.State.PILOT, "land action while LANDED starts the guided takeoff to PILOT")
	t.ok(_count("player_took_off") >= 1, "player_took_off event fired")
	t.ok(not Game.has_meta("planet"), "landed planet reference cleared after take-off")
	# Guided ascent: after ~1.4 s the ship is in orbit above the planet, unfrozen and flying.
	await t.step(95)
	t.eq(v.freeze, false, "take-off ascent completes and unfreezes the vessel in orbit")
	var away := (v.global_position - (world_entry["center"] as Vector2)).normalized()
	t.ok(sys.atmosphere_at(v.global_position).is_empty(), "guided takeoff reaches open space above the planet")
	t.ok(v.linear_velocity.length() >= 25.0 and v.linear_velocity.length() <= 70.0, "orbit insertion gives a gentle outward velocity (%.1f px/s)" % v.linear_velocity.length())
	t.gt(v.linear_velocity.dot(away), 15.0, "take-off velocity points away from the planet (dot %.1f)" % v.linear_velocity.dot(away))

	# Leaving the atmosphere resets zoom smoothly to the deep-space value.
	Input.action_release("thrust_fwd")
	player.place_ship(pcenter + Vector2(pradius * 4.0 + 20000.0, pradius * 4.0 + 20000.0), 0.0)
	await t.step(2)
	t.eq(sys.atmosphere_at(v.global_position).is_empty(), true, "ship is back in deep space")
	if _count("planet_left") > 0:
		t.ok(true, "planet_left event fired")
	else:
		t.ok(false, "planet_left event fired when leaving the atmosphere")
	t.approx(cam.zoom_goal(), deep_zoom, 0.02, "zoom goal is back to deep-space value after leaving")
	var zoom_start := cam.zoom.x
	await t.step(180)
	t.ok(cam.zoom.x < zoom_start - 0.05 or absf(cam.zoom.x - deep_zoom) < 0.02, "camera zoom smoothly returns to deep-space value (%.3f -> %.3f)" % [zoom_start, cam.zoom.x])
	t.approx(cam.zoom.x, deep_zoom, 0.035, "camera zoom settles at the deep-space value")
	t.ok(overlay == null or overlay.atmo_alpha() < 0.001, "atmosphere tint is cleared in deep space")

	# --- galaxy map --------------------------------------------------------------------------
	# The descent test deliberately rammed the planet to reach its surface; patch the hull back
	# up so the larger multi-room Pathfinder still has its warp drive for the travel checks.
	if v != null and is_instance_valid(v) and v.design != null:
		for uid_r: Variant in v.design.parts:
			var ruid := int(uid_r)
			var need := v.part_hp_max(ruid) - v.part_hp(ruid)
			if need > 0.0:
				v.repair_part(ruid, need)
			v.set_disabled(ruid, false)
	player.place_ship(sys.arrival_point, 0.0)
	await t.step(2)
	var ui := Game.ui as ScreenManager
	var ws0 := player.warp_stats()
	var expected_reach: Array[int] = galaxy.within_range(player.system_id, int(ws0.get("range", 0)))
	t.ok(expected_reach.size() > 0, "there are reachable systems from home (range %d)" % int(ws0.get("range", 0)))
	Input.action_press("map")
	await t.step(3)
	Input.action_release("map")
	await t.step(2)
	t.ok(ui.is_open("galaxy_map"), "M opens the galaxy map in PILOT")
	t.ok(t.tree.paused, "galaxy map pauses the world")
	t.eq(Game.player_mode, C.PM_GALAXY_MAP, "player mode is PM_GALAXY_MAP while the map is open")
	t.eq(player.state, Player.State.MENU, "player state is MENU while the map is open")
	var map := ui.open("galaxy_map") as GalaxyMap
	t.ok(map != null, "galaxy map is a GalaxyMap")
	if map == null:
		return
	var time_before := Game.time
	await t.step(10)
	t.approx(Game.time, time_before, 0.0001, "world stays paused while the map is open")
	var map_reach := map.reachable_ids()
	t.eq(map_reach.size(), expected_reach.size(), "map lists the reachable systems")
	var same_reach := true
	for id_v: int in expected_reach:
		if not map_reach.has(id_v):
			same_reach = false
	t.ok(same_reach, "map reachable systems match Galaxy.within_range")
	# Pick a reachable target we can afford.
	var fuel_now := int(v.cargo.get("warp_fuel", 0))
	var target := -1
	var target_cost := 0
	for rid: int in map_reach:
		var c := galaxy.fuel_cost(player.system_id, rid)
		if c <= fuel_now:
			target = rid
			target_cost = c
			break
	t.ok(target >= 0, "found an affordable reachable warp target")
	if target < 0:
		return
	# Out-of-range refusal on the map (distance > range ly).
	var out_target := -1
	if int(ws0.get("range", 0)) < 2:
		for i in galaxy.systems.size():
			if i == player.system_id:
				continue
			var d := galaxy.distance_ly(player.system_id, i)
			if d > 28.0 + 0.5 and d <= 56.0 - 0.5:
				out_target = i
				break
	if out_target >= 0:
		map.select_system(out_target)
		var ochk := map.can_selected_warp()
		t.eq(bool(ochk.get("ok", true)), false, "out-of-range system cannot be warped to")
		t.ok(str(ochk.get("reason", "")).find("Out of range") >= 0, "out-of-range message mentions the warp drive (%s)" % str(ochk.get("reason", "")))
		t.ok(map.status_text().find("Out of range") >= 0, "map shows out-of-range message in the side panel")
		t.eq(map.warp_button_label(), "", "out-of-range system shows no warp button")
		var ores := map.attempt_warp()
		t.eq(ores, false, "attempting an out-of-range warp is refused")
		t.ok(map.status_text().find("Out of range") >= 0, "map keeps the out-of-range message after refusal")
	# Select a valid target.
	map.select_system(target)
	var chk := map.can_selected_warp()
	t.eq(bool(chk.get("ok", false)), true, "reachable target can be warped to")
	t.eq(int(chk.get("cost", 0)), target_cost, "map warp cost matches Galaxy.fuel_cost")
	t.eq(map.warp_button_label(), "WARP — %d warp fuel" % target_cost, "map shows the WARP button label with the fuel cost")
	var btn := map.get_node_or_null("WarpButton") as Button
	t.ok(btn != null and btn.visible, "WARP button is visible for a valid target")
	if btn != null:
		t.eq(btn.text, "WARP — %d warp fuel" % target_cost, "WARP button text matches")

	# --- warping with enough fuel ------------------------------------------------------------
	var warp_events_before := _count("warp")
	var fuel_before := int(v.cargo.get("warp_fuel", 0))
	var old_child := sys.get_node_or_null("SystemContent")
	var old_planet := sys.planet_nodes[0] as Node
	var vessel_before := v
	var started := map.attempt_warp()
	t.eq(started, true, "attempt_warp with enough fuel starts the jump")
	t.eq(player.state, Player.State.WARPING, "state is WARPING during the jump")
	t.ok(not ui.is_open("galaxy_map"), "galaxy map closes when the warp starts")
	t.ok(t.tree.paused, "world is frozen (tree paused) during the warp")
	t.ok(overlay != null and overlay.is_warping(), "warp overlay is playing")
	t.eq(int(v.cargo.get("warp_fuel", 0)), fuel_before - target_cost, "warp fuel cargo is reduced by the jump cost")
	# Before the midpoint the system is unchanged.
	await t.step(35)
	t.eq(player.state, Player.State.WARPING, "still WARPING before the midpoint")
	t.eq(player.system_id, 0, "still in the old system before the midpoint")
	t.eq(_count("warp"), warp_events_before, "warp event has not fired before the midpoint")
	# Cross the midpoint.
	await t.step(40)
	t.eq(player.system_id, target, "player switched to the target system at the midpoint")
	t.eq(sys.sid, target, "StarSystem rebuilt for the target system")
	t.eq(_count("warp"), warp_events_before + 1, "warp event fired at the midpoint")
	if _count("warp") > warp_events_before:
		var we: Dictionary = (_events["warp"] as Array)[_events["warp"].size() - 1]
		t.eq(int(we.get("from", -1)), 0, "warp event records the source system")
		t.eq(int(we.get("to", -1)), target, "warp event records the target system")
	t.ok(galaxy.is_visited(target), "target system marked visited")
	t.eq(player.vessel, vessel_before, "the player keeps the same vessel through the warp")
	t.ok(is_instance_valid(v) and not v.is_queued_for_deletion(), "vessel is still valid after the warp")
	var new_det := galaxy.system_details(target)
	t.eq(sys.station_list.size(), (new_det.get("stations", []) as Array).size(), "new system built its stations")
	t.eq(sys.planet_nodes.size() > 0, (new_det.get("planets", []) as Array).size() > 0 or true, "new system built its bodies")
	var old_content_freed := old_child == null or not is_instance_valid(old_child) or old_child.is_queued_for_deletion()
	t.ok(old_content_freed, "old system contents were removed")
	t.ok(old_planet == null or not is_instance_valid(old_planet) or old_planet.is_queued_for_deletion(), "old planet nodes were freed")
	var new_arrival := sys.arrival_point
	var center_now := player.vessel_center()
	t.ok(center_now.distance_to(new_arrival) < 60.0, "vessel moved to the new system's arrival point (off by %.1f px)" % center_now.distance_to(new_arrival))
	t.ok(v.linear_velocity.length() < 1.0 and absf(v.angular_velocity) < 0.01, "velocities are zero after arrival")
	t.ok(overlay == null or overlay.is_warping(), "overlay continues to the end of the jump")
	# Finish the jump.
	await t.step(90)
	t.eq(player.state, Player.State.PILOT, "back in PILOT after the warp finishes")
	t.ok(not t.tree.paused, "world is unpaused after the warp")
	t.ok(overlay == null or not overlay.is_warping(), "warp overlay finished")
	t.eq(Game.player_mode, C.PM_PILOT, "player mode is PILOT after the warp")
	t.ok(not v.freeze, "vessel is not frozen after the warp")

	# --- warping without fuel is refused ------------------------------------------------------
	v.cargo.erase("warp_fuel")
	await t.step(1)
	var ws_nofuel := player.warp_stats()
	t.eq(int(ws_nofuel.get("fuel", -1)), 0, "warp_stats reports zero warp fuel")
	t.eq(bool(ws_nofuel.get("can_warp", true)), false, "warp_stats can_warp is false without fuel")
	t.ok(str(ws_nofuel.get("reason", "")).to_lower().find("fuel") >= 0, "warp_stats reason mentions fuel (%s)" % str(ws_nofuel.get("reason", "")))
	var reach_after: Array[int] = galaxy.within_range(player.system_id, int(ws_nofuel.get("range", 0)))
	t.ok(reach_after.size() > 0, "there is still a reachable system after the jump")
	if reach_after.is_empty():
		return
	var target2: int = reach_after[0]
	var cur_sid := player.system_id
	var toasts_before := _toasts.size()
	var nofuel_chk := player.can_warp_to(target2)
	t.eq(bool(nofuel_chk.get("ok", true)), false, "can_warp_to refuses without warp fuel")
	t.ok(str(nofuel_chk.get("reason", "")).to_lower().find("fuel") >= 0, "no-fuel reason mentions fuel")
	t.eq(player.begin_warp(target2), false, "begin_warp is refused without fuel")
	t.eq(player.state, Player.State.PILOT, "refused warp leaves the player in PILOT")
	t.eq(player.system_id, cur_sid, "refused warp leaves the player in the same system")
	t.ok(_toasts.size() > toasts_before, "refused warp shows a toast")
	t.ok(_last_toast().to_lower().find("fuel") >= 0, "refusal toast mentions fuel (%s)" % _last_toast())
	# Map reflects the same refusal.
	Input.action_press("map")
	await t.step(3)
	Input.action_release("map")
	await t.step(2)
	t.ok(ui.is_open("galaxy_map"), "map reopens after the warp")
	if map == null or not is_instance_valid(map):
		map = ui.open("galaxy_map") as GalaxyMap
	map.select_system(target2)
	t.eq(bool(map.can_selected_warp().get("ok", true)), false, "map refuses the jump without fuel")
	t.ok(map.status_text().to_lower().find("fuel") >= 0, "map message mentions fuel (%s)" % map.status_text())
	t.eq(map.attempt_warp(), false, "map attempt_warp is refused without fuel")
	t.eq(player.state, Player.State.MENU, "map stays open after a refused warp")
	ui.close(map)
	await t.step(2)
	t.eq(player.state, Player.State.PILOT, "closing the map returns to PILOT")
	t.ok(not t.tree.paused, "closing the map unpauses the world")

	# --- warping with no drive is refused ----------------------------------------------------
	var plain := ExampleDesigns.starter_ship()
	player.rebuild_vessel(plain)
	await t.step(3)
	v = player.vessel
	t.ok(v != null and is_instance_valid(v), "vessel rebuilt without a warp drive")
	var ws_nodrive := player.warp_stats()
	t.eq(int(ws_nodrive.get("range", -1)), 0, "warp_stats range is 0 with no warp drive")
	t.eq(bool(ws_nodrive.get("can_warp", true)), false, "warp_stats can_warp is false with no drive")
	t.ok(str(ws_nodrive.get("reason", "")).to_lower().find("drive") >= 0, "no-drive reason mentions the warp drive (%s)" % str(ws_nodrive.get("reason", "")))
	t.gt(player.can_warp_to(target2).get("reason", "").to_lower().find("drive") + 1.0, 0.0, "can_warp_to explains a warp drive is needed")
	t.eq(player.begin_warp(target2), false, "begin_warp is refused without a drive")
	t.eq(player.state, Player.State.PILOT, "still PILOT after no-drive refusal")
	Input.action_press("map")
	await t.step(3)
	Input.action_release("map")
	await t.step(2)
	if map == null or not is_instance_valid(map):
		map = ui.open("galaxy_map") as GalaxyMap
	if map != null:
		t.eq(map.reachable_ids().size(), 0, "map lists no reachable systems without a drive")
		map.select_system(target2)
		t.ok(map.status_text().to_lower().find("drive") >= 0, "map shows a no-drive message (%s)" % map.status_text())
		t.eq(map.attempt_warp(), false, "map attempt_warp refused without a drive")
		ui.close(map)
		await t.step(2)
	t.eq(player.state, Player.State.PILOT, "back in PILOT after closing the map")

	# --- save / load round trip --------------------------------------------------------------
	# Refit a warp drive + fuel, warp to a fresh system, land there, save, mutate, load.
	var refit := main.call("_galaxy_starter_design") as ShipDesign
	player.rebuild_vessel(refit)
	await t.step(3)
	v = player.vessel
	v.add_cargo("warp_fuel", 6)
	await t.step(1)
	var ws_refit := player.warp_stats()
	var reach_refit: Array[int] = galaxy.within_range(player.system_id, int(ws_refit.get("range", 0)))
	t.ok(reach_refit.size() > 0, "refitted ship has a reachable target for the save test")
	if reach_refit.is_empty():
		return
	var save_target: int = reach_refit[0]
	var warp_ev_before2 := _count("warp")
	t.eq(player.begin_warp(save_target), true, "begins warp for save test")
	await t.step(145)
	t.eq(player.state, Player.State.PILOT, "arrived for save test")
	t.eq(player.system_id, save_target, "in the save-test system")
	t.gt(float(_count("warp")), float(warp_ev_before2), "warp event fired for save test")
	# Land on the first landable planet of this system.
	var saved_landed := false
	for entry4: Dictionary in sys.body_entries:
		var pl := entry4["node"] as Node2D
		if str(entry4.get("kind", "")) != "planet":
			continue
		var pc: Vector2 = entry4["center"]
		var pr := float(entry4["radius"])
		var fpr := float(player._landing_footprint(v))
		var com_sv: Variant = v.stats.get("com", Vector2.ZERO)
		var com_s: Vector2 = com_sv if com_sv is Vector2 else Vector2.ZERO
		var rot_s := 0.4
		var spot := Vector2.INF
		for ring_j in 7:
			var fr := 0.78 - 0.1 * float(ring_j)
			for a_j in 16:
				var an := TAU * float(a_j) / 16.0
				var cand2 := pc + Vector2(cos(an), sin(an)) * pr * fr
				var chk2_v: Variant = pl.call("landing_check", cand2, fpr)
				if chk2_v is Dictionary and bool((chk2_v as Dictionary).get("ok", false)):
					spot = cand2 + com_s.rotated(rot_s)
					break
			if spot.is_finite():
				break
		if not spot.is_finite():
			continue
		player.place_ship(spot, rot_s)
		await t.step(2)
		if player.request_land():
			saved_landed = true
			break
	t.ok(saved_landed, "landed on a planet in the save-test system")
	if not saved_landed:
		return
	await t.step(2)
	var saved_sid := player.system_id
	var saved_pos := v.global_position
	var saved_rot := v.rotation
	var saved_planet_center := Player._planet_center_of(sys.current_planet)
	if int(v.cargo.get("warp_fuel", 0)) < 2:
		v.add_cargo("warp_fuel", 2)
	var saved_fuel := int(v.cargo.get("warp_fuel", 0))
	var saved_visited: Array = galaxy.visited.keys()
	var saved_planet_name := str(sys.current_planet.name) if sys.current_planet != null else ""
	var saved_ok := Save.save_game(SAVE_SLOT, "test_roundtrip")
	t.eq(saved_ok, true, "Save.save_game succeeds (last error: %s)" % Save.last_error)
	# Mutate: take off, jump to another system, change cargo.
	player.request_take_off()
	await t.step(2)
	v.cargo["warp_fuel"] = 1
	var other_sid := Galaxy.HOME_ID if saved_sid != Galaxy.HOME_ID else (saved_sid + 1) % galaxy.systems.size()
	player.enter_system(other_sid, Vector2(16000.0, 0.0))
	await t.step(3)
	t.eq(player.system_id, other_sid, "state mutated before load (different system)")
	var loaded := Save.load_game(SAVE_SLOT)
	t.eq(loaded, true, "Save.load_game succeeds (last error: %s)" % Save.last_error)
	await t.step(3)
	t.eq(int(Game.galaxy_seed), GALAXY_SEED, "load restores the galaxy seed")
	t.eq(player.system_id, saved_sid, "load restores the player's system")
	t.eq(sys.sid, saved_sid, "load rebuilds the saved star system")
	t.ok(sys.details.get("name", "") == galaxy.system(saved_sid).get("name", ""), "loaded system matches the saved system")
	v = player.vessel
	t.ok(v != null and is_instance_valid(v), "vessel exists after load")
	if v == null:
		return
	t.ok(player.is_landed(), "load restores the LANDED state")
	t.eq(v.freeze, true, "loaded vessel is frozen on the ground")
	var cur_planet_center := Player._planet_center_of(sys.current_planet)
	var rel_saved := saved_pos - saved_planet_center
	var rel_now := v.global_position - cur_planet_center
	t.ok(rel_now.distance_to(rel_saved) < 2.0, "load restores the ship position on the planet surface (off by %.3f px)" % rel_now.distance_to(rel_saved))
	t.approx(v.rotation, saved_rot, 0.001, "load restores the ship rotation")
	t.eq(int(v.cargo.get("warp_fuel", 0)), saved_fuel, "load restores warp fuel cargo")
	t.ok(sys.current_planet != null and sys.current_planet.name == saved_planet_name, "loaded landed planet reference is restored")
	var vis_ok := true
	for vid2: Variant in saved_visited:
		if not galaxy.is_visited(int(vid2)):
			vis_ok = false
	if galaxy.visited.has(other_sid) and not saved_visited.has(other_sid):
		vis_ok = false
	t.ok(vis_ok, "load restores the visited system list")
	t.ok(Save.providers.has("galaxy"), "save provider still registered after load")
	# Take off after load and make sure everything is alive.
	player.request_take_off()
	await t.step(3)
	t.eq(player.state, Player.State.PILOT, "can take off after loading a landed save")

	# --- robust loading: unknown ids clamp, missing keys default -----------------------------
	main.call("_load_galaxy_data", {"galaxy_seed": "not-a-number", "system_id": 999999})
	await t.step(3)
	t.ok(player.system_id >= 0 and player.system_id < galaxy.systems.size(), "unknown system id is clamped to a valid system")
	t.ok(sys.sid == player.system_id, "system rebuilt for the clamped id")
	v = player.vessel
	t.ok(v != null and is_instance_valid(v) and v.is_inside_tree(), "player still has a valid vessel after a malformed load")
	t.eq(player.state, Player.State.PILOT, "still PILOT after a malformed load")
	main.call("_load_galaxy_data", {})
	await t.step(2)
	t.ok(player.vessel != null and is_instance_valid(player.vessel), "missing keys default without breaking the ship")
	t.ok(sys.sid >= 0 and sys.sid < galaxy.systems.size(), "missing keys keep a valid system")

func _planet_chunk_count(planet: Node2D) -> int:
	if planet.has_method("chunk_count"):
		var n_v: Variant = planet.call("chunk_count")
		if n_v is int or n_v is float:
			return int(n_v)
	var c_v: Variant = planet.get("chunks")
	if c_v is Dictionary:
		return (c_v as Dictionary).size()
	# The real Planet streams through a ChunkStore (`store.loaded_count()`).
	var st_v: Variant = planet.get("store")
	if st_v != null and is_instance_valid(st_v) and (st_v as Object).has_method("loaded_count"):
		var lc: Variant = (st_v as Object).call("loaded_count")
		if lc is int or lc is float:
			return int(lc)
	return -1
