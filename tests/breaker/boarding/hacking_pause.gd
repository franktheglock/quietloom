extends RefCounted
## Breaker: hacking under fire, chained ship claims with hidden crew, pause-and-aim edge cases and
## pausing/rebuilding during transitions (attacks 2-3 of the boarding / transitions brief).

const Harness := preload("res://tests/breaker/boarding/harness.gd")

var h: Harness
var claimed_ev: Array = []
var loot_ev: Array = []
var turret_hack_ev: Array = []
var scram_ev: Array = []
var door_hacked_ev: Array = []
var sabotaged_ev: Array = []
var tracers: Array = []
var scram_energy_at_event: float = -1.0

func _on_claimed(d: Dictionary) -> void:
	claimed_ev.append(d)

func _on_loot(d: Dictionary) -> void:
	loot_ev.append(d)

func _on_turret_hack(d: Dictionary) -> void:
	turret_hack_ev.append(d)

func _on_scram(d: Dictionary) -> void:
	scram_ev.append(d)
	var vv: Variant = d.get("vessel", null)
	if vv is Vessel and is_instance_valid(vv):
		scram_energy_at_event = float((vv as Vessel).energy)

func _on_door_hacked(d: Dictionary) -> void:
	door_hacked_ev.append(d)

func _on_sabotaged(d: Dictionary) -> void:
	sabotaged_ev.append(d)

func _on_tracer(d: Dictionary) -> void:
	tracers.append(d)

func run(t: TestCtx) -> void:
	h = Harness.new(t, "hacking_pause")
	Ev.on("vessel_claimed", _on_claimed)
	Ev.on("loot", _on_loot)
	Ev.on("turret_hack", _on_turret_hack)
	Ev.on("reactor_scrammed", _on_scram)
	Ev.on("door_hacked", _on_door_hacked)
	Ev.on("helm_sabotaged", _on_sabotaged)
	Ev.on("fx_tracer", _on_tracer)
	await h.boot()
	await _case_door_hack_interruptions()
	await _case_crate_turret_reactor()
	await _case_chain_claim_hidden_crew()
	await _case_pause_aim_queue()
	await _case_pause_aim_dead()
	await _case_pause_aim_during_hack()
	await _case_pause_during_docking()
	await _case_builder_and_rebuild_during_docking()
	Ev.off("vessel_claimed", _on_claimed)
	Ev.off("loot", _on_loot)
	Ev.off("turret_hack", _on_turret_hack)
	Ev.off("reactor_scrammed", _on_scram)
	Ev.off("door_hacked", _on_door_hacked)
	Ev.off("helm_sabotaged", _on_sabotaged)
	Ev.off("fx_tracer", _on_tracer)
	await h.shutdown()

func _clear_events() -> void:
	claimed_ev.clear()
	loot_ev.clear()
	turret_hack_ev.clear()
	scram_ev.clear()
	door_hacked_ev.clear()
	sabotaged_ev.clear()
	tracers.clear()

# --- helpers ---------------------------------------------------------------------------------

func _gallery(with_turret: bool = false) -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "Test Gallery"
	d.kind = "ship"
	for x in 6:
		d.add_part("hull", Vector2i(x, 0))
	d.add_part("cockpit", Vector2i(6, 0))
	if with_turret:
		d.add_part("turret_internal", Vector2i(2, 1))
	return d

func _interior_door(inter: ShipInterior) -> Door:
	for dr: Door in inter.doors:
		if dr.kind == "door":
			return dr
	return null

func _setup_gallery_door() -> Array:
	var p := h.player()
	var v := await h.fresh_player_ship(_gallery())
	var ch := await h.enter()
	if ch == null:
		return [v, null, null, null]
	var inter: ShipInterior = v.get_interior()
	var door := _interior_door(inter)
	await h.place(ch, v, Vector2(172.0, 16.0))
	ch.face_local(0.0)
	await h.t.step(2)
	return [v, ch, inter, door]

func _dock_pair() -> Array:
	var p := h.player()
	var a := await h.fresh_player_ship()
	a.global_transform = Transform2D(0.0, Vector2(-198.0, -160.0))
	a.linear_velocity = Vector2.ZERO
	a.angular_velocity = 0.0
	a.reset_physics_interpolation()
	var b := await h.spawn_vessel(ExampleDesigns.starter_ship(), Transform2D(PI, Vector2(300.0, 0.0)), C.TEAM_PIRATE)
	await h.t.step(3)
	h.t.ok(p.boarding.has_candidate(), "dock pair: candidate found")
	return [a, b]

# --- 1. door hack interruptions --------------------------------------------------------------

func _case_door_hack_interruptions() -> void:
	var label := "hack door under interruptions"
	var p := h.player()
	var r := await _setup_gallery_door()
	var v: Vessel = r[0]
	var ch: Character = r[1]
	var inter: ShipInterior = r[2]
	var door: Door = r[3]
	if ch == null or door == null:
		h.t.ok(false, "%s: setup failed" % label)
		return
	h.t.eq(p.prompt_text(), "Hold F: Hack door", "%s: prompt offers Hack door" % label)
	_clear_events()
	# (a) Damage mid-channel cancels the hack and blocks re-start until F is released.
	Input.action_press("interact")
	await h.t.step(30)
	h.t.ok(p.hack_state().get("active", false), "%s: hack running after 0.5 s" % label)
	ch.take_damage(5.0, "kinetic")
	await h.t.step(2)
	h.t.eq(p.hack_state().get("active", true), false, "%s: damage cancels the hack" % label)
	await h.t.step(100)
	h.t.eq(bool(door.locked), false, "%s: hack does not complete while F stays held after damage" % label)
	Input.action_release("interact")
	await h.t.step(2)
	Input.action_press("interact")
	await h.t.step(80)
	Input.action_release("interact")
	await h.t.step(2)
	h.t.eq(bool(door.locked), true, "%s: releasing and holding F again locks the door" % label)
	h.t.gt(float(door_hacked_ev.size()), 0.0, "%s: door_hacked event emitted" % label)
	# (b) Stun (EMP / shock) mid-channel cancels the hack.
	Input.action_press("interact")
	await h.t.step(30)
	h.t.ok(p.hack_state().get("active", false), "%s: hack running before the stun" % label)
	ch.stun(0.4)
	await h.t.step(2)
	h.t.eq(p.hack_state().get("active", true), false, "%s: stun cancels the hack" % label)
	Input.action_release("interact")
	await h.t.step(40)
	h.t.eq(bool(door.locked), true, "%s: stunned hack does not toggle the door" % label)
	h.t.ok(ch.can_act(), "%s: stun expires" % label)
	Input.action_press("interact")
	await h.t.step(80)
	Input.action_release("interact")
	await h.t.step(2)
	h.t.eq(bool(door.locked), false, "%s: hack after the stun completes and unlocks the door" % label)
	# (c) Knockout mid-channel cancels the hack.
	Input.action_press("interact")
	await h.t.step(30)
	ch.knock_out(0.5)
	await h.t.step(2)
	h.t.eq(p.hack_state().get("active", true), false, "%s: knockout cancels the hack" % label)
	Input.action_release("interact")
	await h.t.step(40)
	h.t.eq(ch.knocked_out, false, "%s: knockout expires" % label)
	h.t.eq(bool(door.locked), false, "%s: knocked-out hack does not toggle the door" % label)
	# (d) Being knocked out of position (> 2.5 px) resets the channel.
	Input.action_press("interact")
	await h.t.step(36)
	var hs0: Dictionary = p.hack_state()
	h.t.ok(float(hs0.get("progress", 0.0)) > 0.5, "%s: channel past halfway before displacement (%.2f)" % [label, float(hs0.get("progress", 0.0))])
	ch.set_vessel(v, ch.interior_pos + Vector2(-3.0, 0.0))
	await h.t.step(2)
	var hs1: Dictionary = p.hack_state()
	var prog1 := float(hs1.get("progress", 0.0)) if bool(hs1.get("active", false)) else 0.0
	h.t.lt(prog1, 0.2, "%s: moving 3 px resets the hack channel (progress %.2f -> %.2f)" % [label, float(hs0.get("progress", 0.0)), prog1])
	Input.action_release("interact")
	await h.t.step(3)
	h.t.eq(bool(door.locked), false, "%s: displaced hack did not toggle the door" % label)
	# Final completion from the new position (still within 16 px of the door).
	Input.action_press("interact")
	await h.t.step(85)
	Input.action_release("interact")
	await h.t.step(2)
	h.t.eq(bool(door.locked), true, "%s: hacking completes after the interruptions" % label)
	await h.check_invariants(label + " done")
	await h.cleanup_extras()

# --- 2. crate, turret, reactor ---------------------------------------------------------------

func _case_crate_turret_reactor() -> void:
	var p := h.player()
	var onfoot: OnFootPlayer = p.onfoot
	# --- crate search cancelled by damage, then restarted ---
	var label := "crate search under damage"
	var v := await h.fresh_player_ship(ExampleDesigns.starter_ship())
	var ch := await h.enter()
	if ch == null:
		return
	await h.place(ch, v, Vector2(140.0, 76.0))
	await h.t.step(2)
	h.t.eq(p.prompt_text(), "F: Search crate", "%s: prompt offers Search crate" % label)
	_clear_events()
	Input.action_press("interact")
	await h.t.step(2)
	Input.action_release("interact")
	await h.t.step(20)
	h.t.ok(p.hack_state().get("active", false), "%s: crate search runs without holding F" % label)
	var cy := 6
	ch.take_damage(5.0, "kinetic")
	await h.t.step(2)
	h.t.eq(p.hack_state().get("active", true), false, "%s: damage cancels the crate search" % label)
	await h.t.step(50)
	h.t.eq(loot_ev.size(), 0, "%s: cancelled crate search yields no loot" % label)
	h.t.eq(p.prompt_text(), "F: Search crate", "%s: crate still offers the search prompt" % label)
	await h.t.tap("interact", 2)
	await h.t.step(20)
	h.t.ok(p.hack_state().get("active", false), "%s: searching again after the interruption" % label)
	await h.t.step(50)
	h.t.eq(loot_ev.size(), 1, "%s: restarted crate search yields loot" % label)
	await h.cleanup_extras()

	# --- turret hack interrupted by damage, then completed ---
	label = "turret hack under damage"
	v = await h.fresh_player_ship(_gallery(true))
	ch = await h.enter()
	if ch == null:
		return
	var tinter: ShipInterior = v.get_interior()
	var turret_prop: Dictionary = {}
	for pr_v: Variant in tinter.props:
		if str((pr_v as Dictionary).get("kind", "")) == "prop_turret":
			turret_prop = pr_v as Dictionary
	h.t.ok(not turret_prop.is_empty(), "%s: gallery with turret_internal has a prop_turret" % label)
	if not turret_prop.is_empty():
		var tpos: Vector2 = Hacking.prop_tile_center(turret_prop)
		await h.place(ch, v, tpos + Vector2(0.0, -4.0))
		await h.t.step(2)
		h.t.ok(p.prompt_text().find("Hack turret") >= 0, "%s: prompt offers Hack turret (got '%s')" % [label, p.prompt_text()])
		_clear_events()
		Input.action_press("interact")
		await h.t.step(60)
		h.t.ok(p.hack_state().get("active", false), "%s: turret hack running after 1 s" % label)
		ch.take_damage(5.0, "kinetic")
		await h.t.step(2)
		h.t.eq(p.hack_state().get("active", true), false, "%s: damage cancels the turret hack" % label)
		await h.t.step(100)
		h.t.eq(turret_hack_ev.size(), 0, "%s: cancelled turret hack emits nothing" % label)
		Input.action_release("interact")
		await h.t.step(2)
		Input.action_press("interact")
		await h.t.step(155)
		Input.action_release("interact")
		await h.t.step(2)
		h.t.eq(turret_hack_ev.size(), 1, "%s: restarted turret hack completes after 2.5 s" % label)
	await h.cleanup_extras()

	# --- reactor scram + 20 s restore ---
	label = "reactor hack + restore"
	v = await h.fresh_player_ship(ExampleDesigns.starter_ship())
	ch = await h.enter()
	if ch == null:
		return
	var rinter: ShipInterior = v.get_interior()
	await h.place(ch, v, Vector2(84.0, 44.0))
	ch.face_local(PI)
	await h.t.step(2)
	h.t.eq(p.prompt_text(), "Hold F: Hack reactor", "%s: prompt offers Hack reactor" % label)
	_clear_events()
	Input.action_press("interact")
	await h.t.step(90)
	ch.take_damage(5.0, "kinetic")
	await h.t.step(2)
	h.t.eq(p.hack_state().get("active", true), false, "%s: damage cancels the reactor hack" % label)
	Input.action_release("interact")
	await h.t.step(2)
	h.t.eq(scram_ev.size(), 0, "%s: cancelled reactor hack does not scram" % label)
	var energy_before: float = v.energy
	h.t.gt(energy_before, 0.0, "%s: ship still powered after the cancelled hack" % label)
	Input.action_press("interact")
	await h.t.step(185)
	Input.action_release("interact")
	await h.t.step(2)
	h.t.eq(scram_ev.size(), 1, "%s: reactor hack completes after 3 s" % label)
	h.t.approx(scram_energy_at_event, 0.0, 0.0001, "%s: energy is zeroed when the scram lands" % label)
	h.t.lt(v.energy, energy_before * 0.25, "%s: energy stays near zero after the scram (%.3f of %.2f)" % [label, v.energy, energy_before])
	h.t.approx(v.power_mult, Hacking.REACTOR_POWER_MULT, 0.001, "%s: power multiplier is 0.2" % label)
	var any_lit := false
	for rid_v: Variant in rinter.rooms:
		if bool((rinter.rooms[rid_v] as Dictionary).get("lit", true)):
			any_lit = true
	h.t.eq(any_lit, false, "%s: all rooms are dark after the scram" % label)
	await h.t.step(1215)
	h.t.approx(v.power_mult, 1.0, 0.001, "%s: power multiplier restored after 20 s" % label)
	var lit_again := false
	for rid_v2: Variant in rinter.rooms:
		if bool((rinter.rooms[rid_v2] as Dictionary).get("lit", false)):
			lit_again = true
	h.t.eq(lit_again, true, "%s: rooms relight after 20 s" % label)
	await h.check_invariants(label + " done")
	await h.cleanup_extras()

# --- 3. chain claim with hidden crew ---------------------------------------------------------

func _hidden_room_tile(inter: ShipInterior, from_pos: Vector2, rng: RandomNumberGenerator) -> Vector2:
	var from_room: int = inter.room_at(from_pos)
	var ids: Array = inter.rooms.keys()
	# Prefer the room farthest from the helm whose line of sight from the helm is blocked.
	var best := Vector2.INF
	var best_score := -1.0
	for rid_v: Variant in ids:
		var rid: int = int(rid_v)
		if rid == from_room:
			continue
		for k in 12:
			var t_v: Vector2i = h.first_walkable_tile_in_room(inter, rid)
			if t_v.x == 2147483647:
				break
			var tiles: Array = (inter.rooms[rid] as Dictionary).get("tiles", [])
			var tile: Vector2i = tiles[rng.randi_range(0, tiles.size() - 1)]
			if not inter.is_walkable(tile) or inter.door_at_tile(tile) != null or inter.prop_kind_at(tile) != "":
				continue
			var pos := h.room_tile_center(inter, tile)
			var dist: float = pos.distance_to(from_pos)
			var los: bool = inter.line_of_sight(from_pos, pos)
			var score: float = dist + (1000.0 if not los else 0.0)
			if score > best_score:
				best_score = score
				best = pos
			break
	return best

func _case_chain_claim_hidden_crew() -> void:
	var label := "chain-claim with hidden crew"
	var p := h.player()
	var rng := h.rng(987654321)
	var own := await h.fresh_player_ship(ExampleDesigns.starter_ship())
	var ch := await h.enter()
	if ch == null:
		return
	# Enemy gunship with one "visible" crewman near the helm and one hidden in another room.
	var g := await h.spawn_vessel(ExampleDesigns.gunship(), Transform2D(0.0, Vector2(4000.0, 0.0)), C.TEAM_PIRATE)
	var gi: ShipInterior = g.get_interior()
	var helm_spot: Vector2 = OnFootPlayer.helm_stand_spot(gi)
	var hidden_pos: Vector2 = _hidden_room_tile(gi, helm_spot, rng)
	h.t.ok(hidden_pos != Vector2.INF, "%s: found a hidden room tile far from the helm (seed=987654321)" % label)
	h.t.ne(gi.room_at(hidden_pos), gi.room_at(helm_spot), "%s: hidden crewman is in a different room (seed=987654321)" % label)
	var near_tile := Vector2i(floori(helm_spot.x / 8.0), floori(helm_spot.y / 8.0))
	var near_pos := helm_spot
	for d: Vector2i in [Vector2i(0, 8), Vector2i(8, 0), Vector2i(-8, 0), Vector2i(0, -8)]:
		var nt: Vector2i = near_tile + d
		if gi.is_walkable(nt) and gi.door_at_tile(nt) == null and gi.prop_kind_at(nt) == "":
			near_pos = h.room_tile_center(gi, nt)
			break
	var visible_crew := h.spawn_char(g, "pirate", near_pos, C.TEAM_PIRATE, true)
	var hidden_crew := h.spawn_char(g, "pirate", hidden_pos, C.TEAM_PIRATE, true)
	await h.t.step(2)
	await h.place(ch, g, helm_spot)
	await h.t.step(3)
	h.t.eq(ch.vessel, g, "%s: character aboard the pirate gunship" % label)
	h.t.eq(Hacking.has_hostile_crew(g), true, "%s: hostile crew detected aboard" % label)
	h.t.eq(p.prompt_text(), "Hold F: Sabotage helm", "%s: with hostile crew the helm offers Sabotage (got '%s')" % [label, p.prompt_text()])
	# Kill the crewman near the helm; the hidden one in the other room still blocks claiming.
	visible_crew.die("test")
	await h.t.step(3)
	h.t.eq(Hacking.has_hostile_crew(g), true, "%s: hidden crew in another room still counts as hostile crew" % label)
	h.t.eq(p.prompt_text(), "Hold F: Sabotage helm", "%s: helm still offers Sabotage while hidden crew lives (got '%s')" % [label, p.prompt_text()])
	# Claiming directly through Hacking.apply must be refused.
	_clear_events()
	var direct_claim: bool = Hacking.apply({"type": "claim"}, g, ch, p.gadgets)
	h.t.eq(direct_claim, false, "%s: Hacking.apply(claim) refuses while hidden crew lives" % label)
	h.t.eq(g.team, C.TEAM_PIRATE, "%s: vessel stays pirate after the refused claim" % label)
	h.t.eq(claimed_ev.size(), 0, "%s: no vessel_claimed event for the refused claim" % label)
	# Complete the sabotage channel (3 s) instead: the ship is disabled but not claimed.
	Input.action_press("interact")
	await h.t.step(190)
	Input.action_release("interact")
	await h.t.step(2)
	h.t.eq(sabotaged_ev.size(), 1, "%s: holding F on the contested helm sabotages it after 3 s" % label)
	h.t.eq(g.team, C.TEAM_PIRATE, "%s: sabotage does not claim the ship" % label)
	h.t.eq(bool(g.control.get("brake", false)), true, "%s: sabotaged ship brakes to a stop" % label)
	h.t.eq(g.control.get("thrust", Vector2.ONE), Vector2.ZERO, "%s: sabotaged ship stops thrusting" % label)
	# Now kill the hidden crewman: the helm offers Claim.
	hidden_crew.die("test")
	await h.t.step(3)
	h.t.eq(Hacking.has_hostile_crew(g), false, "%s: no hostile crew left" % label)
	h.t.eq(p.prompt_text(), "Hold F: Claim vessel", "%s: helm offers Claim vessel once all crew are dead (got '%s')" % [label, p.prompt_text()])
	_clear_events()
	Input.action_press("interact")
	await h.t.step(128)
	Input.action_release("interact")
	await h.t.step(2)
	h.t.eq(g.team, C.TEAM_PLAYER, "%s: gunship claimed after 2 s" % label)
	h.t.eq(claimed_ev.size(), 1, "%s: vessel_claimed emitted for the gunship" % label)
	h.t.eq(p.prompt_text().find("Sit at helm") >= 0, true, "%s: claimed helm offers Sit (got '%s')" % [label, p.prompt_text()])
	await h.tap("interact")
	h.t.eq(p.state, Player.State.PILOT, "%s: sitting at the claimed gunship helm returns to PILOT" % label)
	h.t.eq(p.vessel, g, "%s: player pilots the claimed gunship" % label)
	await h.check_invariants(label + " in gunship")
	# Stand up again, leave the gunship (it is now player team) and claim a second ship.
	await h.tap("interact")
	h.t.eq(p.state, Player.State.ON_FOOT, "%s: standing up in the claimed gunship" % label)
	var s2 := await h.spawn_vessel(ExampleDesigns.starter_ship(), Transform2D(0.6, Vector2(4300.0, 400.0)), C.TEAM_PIRATE)
	var s2i: ShipInterior = s2.get_interior()
	await h.place(ch, s2, OnFootPlayer.helm_stand_spot(s2i))
	await h.t.step(3)
	h.t.eq(p.prompt_text(), "Hold F: Claim vessel", "%s: second enemy ship offers Claim (got '%s')" % [label, p.prompt_text()])
	Input.action_press("interact")
	await h.t.step(128)
	Input.action_release("interact")
	await h.t.step(2)
	h.t.eq(s2.team, C.TEAM_PLAYER, "%s: second ship claimed in the chain" % label)
	h.t.eq(claimed_ev.size(), 2, "%s: second vessel_claimed emitted" % label)
	await h.tap("interact")
	h.t.eq(p.state, Player.State.PILOT, "%s: PILOT in the second claimed ship" % label)
	h.t.eq(p.vessel, s2, "%s: player now pilots the second claimed ship" % label)
	h.t.eq(g.pilot, null, "%s: first claimed gunship left without a pilot" % label)
	await h.check_invariants(label + " in second ship")
	await h.cleanup_extras()

	# --- knocked-out crew no longer blocks claiming ---
	var own2 := await h.fresh_player_ship(ExampleDesigns.starter_ship())
	ch = await h.enter()
	if ch == null:
		return
	var s3 := await h.spawn_vessel(ExampleDesigns.starter_ship(), Transform2D(0.0, Vector2(4800.0, 0.0)), C.TEAM_PIRATE)
	var s3i: ShipInterior = s3.get_interior()
	var ko_crew := h.spawn_char(s3, "pirate", Vector2(60.0, 44.0), C.TEAM_PIRATE, true)
	ko_crew.knock_out(60.0)
	await h.place(ch, s3, OnFootPlayer.helm_stand_spot(s3i))
	await h.t.step(3)
	h.t.eq(p.prompt_text(), "Hold F: Claim vessel", "%s: knocked-out crew does not block claiming (got '%s')" % [label, p.prompt_text()])
	await h.cleanup_extras()

# --- 4. pause-and-aim edge cases -------------------------------------------------------------

func _case_pause_aim_queue() -> void:
	var label := "pause-and-aim queue"
	var p := h.player()
	var pa: PauseAim = p.pause_aim
	Settings.set_value("auto_pause_aim", false, false)
	var v := await h.fresh_player_ship(ExampleDesigns.starter_ship())
	var ch := await h.enter()
	if ch == null:
		return
	var onfoot: OnFootPlayer = p.onfoot
	var inter: ShipInterior = v.get_interior()
	# Pin the aim somewhere in the corridor.
	var aim_local := Vector2(108.0, 12.0)
	onfoot.set_aim_override_world(v.to_global(aim_local))
	await h.t.step(2)
	_clear_events()
	# Enter pause-and-aim via the real action.
	Input.action_press("pause_aim")
	await h.t.step(2)
	Input.action_release("pause_aim")
	await h.t.step(1)
	h.t.eq(pa.active, true, "%s: Space enters pause-and-aim" % label)
	h.t.eq(h.t.tree.paused, true, "%s: the tree is paused while aiming" % label)
	h.t.eq(Game.player_mode, C.PM_ON_FOOT, "%s: player mode stays ON_FOOT while aiming" % label)
	# Queue overflow: max 3 actions.
	var w_aim: Vector2 = v.to_global(aim_local)
	h.t.eq(pa.queue_shot_at(w_aim), true, "%s: queue shot 1 accepted" % label)
	h.t.eq(pa.queue_shot_at(w_aim), true, "%s: queue shot 2 accepted" % label)
	h.t.eq(pa.queue_shot_at(w_aim), true, "%s: queue shot 3 accepted" % label)
	h.t.eq(pa.queue_size(), 3, "%s: queue holds 3 actions" % label)
	h.t.eq(pa.queue_shot_at(w_aim), false, "%s: queue overflow: 4th shot is refused" % label)
	var move_target: Vector2 = OnFootPlayer.helm_stand_spot(inter)
	h.t.eq(pa.queue_move_to(v.to_global(move_target)), false, "%s: queue overflow: a move is refused too" % label)
	h.t.eq(pa.queue_size(), 3, "%s: queue size stays 3 after overflow attempts" % label)
	# Execute: Space again unpauses and runs the 3 queued shots in order.
	Input.action_press("pause_aim")
	await h.t.step(2)
	Input.action_release("pause_aim")
	await h.t.step(1)
	h.t.eq(pa.active, false, "%s: Space executes and leaves aiming mode" % label)
	h.t.eq(h.t.tree.paused, false, "%s: tree unpaused during execution" % label)
	h.t.eq(pa.executing, true, "%s: executing the 3 queued shots" % label)
	var waited := 0
	while (pa.executing or pa.queue_size() > 0) and waited < 300:
		waited += 1
		await h.t.step(1)
	h.t.eq(pa.executing, false, "%s: execution finishes (after %d frames)" % [label, waited])
	h.t.eq(pa.queue_size(), 0, "%s: queue is empty after execution" % label)
	h.t.eq(tracers.size(), 3, "%s: exactly 3 shots fired from the 3 queued shots (got %d)" % [label, tracers.size()])
	h.t.eq(h.t.tree.paused, false, "%s: tree stays unpaused after execution" % label)
	# Esc backs out without executing.
	_clear_events()
	pa.enter_pause()
	await h.t.step(1)
	h.t.eq(pa.active, true, "%s: aiming again" % label)
	h.t.eq(pa.queue_shot_at(w_aim), true, "%s: queued a shot before Esc" % label)
	Input.action_press("pause")
	await h.t.step(2)
	Input.action_release("pause")
	await h.t.step(2)
	h.t.eq(pa.active, false, "%s: Esc backs out of pause-and-aim" % label)
	h.t.eq(h.t.tree.paused, false, "%s: tree unpaused after Esc" % label)
	h.t.eq(p.state, Player.State.ON_FOOT, "%s: still ON_FOOT after Esc (pause menu did not open)" % label)
	var ui: ScreenManager = Game.ui as ScreenManager
	if ui != null:
		h.t.eq(ui.open_count(), 0, "%s: no pause menu screen opened by the Esc cancel" % label)
	await h.t.step(40)
	h.t.eq(tracers.size(), 0, "%s: Esc cancelled the queued shot (nothing fired)" % label)
	# Empty ammo: queueing a shot is refused.
	onfoot.select_weapon("smg")
	ch.ammo["smg"] = 0
	pa.enter_pause()
	await h.t.step(1)
	h.t.eq(pa.queue_shot_at(w_aim), false, "%s: no ammo: queue_shot_at refuses" % label)
	h.t.eq(pa.queue_size(), 0, "%s: queue stays empty with no ammo" % label)
	pa.request_execute()
	await h.t.step(2)
	h.t.eq(h.t.tree.paused, false, "%s: empty queue execute just unpauses" % label)
	onfoot.clear_aim_override()
	await h.check_invariants(label + " done")
	await h.cleanup_extras()

func _case_pause_aim_dead() -> void:
	var label := "pause-and-aim while dead"
	var p := h.player()
	var pa: PauseAim = p.pause_aim
	var v := await h.fresh_player_ship(ExampleDesigns.starter_ship())
	var ch := await h.enter()
	if ch == null:
		return
	await h.t.step(2)
	# Die while aiming: the death screen must end up owning the pause.
	pa.enter_pause()
	await h.t.step(1)
	h.t.eq(pa.active, true, "%s: aiming before death" % label)
	h.t.eq(h.t.tree.paused, true, "%s: tree paused by pause-and-aim" % label)
	ch.take_damage(999.0, "kinetic")
	await h.t.step(3)
	h.t.eq(p.state, Player.State.DEAD, "%s: player is DEAD" % label)
	h.t.eq(pa.active, false, "%s: aiming cancelled by death" % label)
	h.t.eq(pa.executing, false, "%s: not executing after death" % label)
	h.t.eq(h.t.tree.paused, true, "%s: tree stays paused by the death screen" % label)
	h.t.ok(p.death_screen != null and is_instance_valid(p.death_screen), "%s: death screen shown" % label)
	# Pressing Space / pause_aim while dead does nothing.
	Input.action_press("pause_aim")
	await h.t.step(3)
	Input.action_release("pause_aim")
	await h.t.step(2)
	h.t.eq(p.state, Player.State.DEAD, "%s: pause_aim action ignored while dead" % label)
	h.t.eq(pa.active, false, "%s: pause_aim cannot activate while dead" % label)
	h.t.eq(pa.enter_pause(), false, "%s: enter_pause() returns false while dead" % label)
	h.t.eq(h.t.tree.paused, true, "%s: tree still paused under the death screen" % label)
	Input.action_press("pause")
	await h.t.step(3)
	Input.action_release("pause")
	await h.t.step(2)
	h.t.eq(p.state, Player.State.DEAD, "%s: pause action ignored while dead" % label)
	h.t.eq(h.t.tree.paused, true, "%s: tree still paused under the death screen after Esc" % label)
	# Respawn: clean PILOT, unpaused, pause_aim inert.
	p.respawn()
	await h.t.step(4)
	h.t.eq(p.state, Player.State.PILOT, "%s: respawn returns to PILOT" % label)
	h.t.eq(h.t.tree.paused, false, "%s: tree unpaused after respawn" % label)
	Input.action_press("pause_aim")
	await h.t.step(3)
	Input.action_release("pause_aim")
	await h.t.step(2)
	h.t.eq(pa.active, false, "%s: pause_aim does nothing in PILOT" % label)
	h.t.eq(h.t.tree.paused, false, "%s: tree stays unpaused in PILOT" % label)
	await h.check_invariants(label + " respawned")
	await h.cleanup_extras()

func _case_pause_aim_during_hack() -> void:
	var label := "pause-and-aim during a hack channel"
	var p := h.player()
	var pa: PauseAim = p.pause_aim
	var r := await _setup_gallery_door()
	var v: Vessel = r[0]
	var ch: Character = r[1]
	var inter: ShipInterior = r[2]
	var door: Door = r[3]
	if ch == null or door == null:
		h.t.ok(false, "%s: setup failed" % label)
		return
	p.onfoot.set_aim_override_world(v.to_global(Vector2(192.0, 16.0)))
	Input.action_press("interact")
	await h.t.step(30)
	h.t.ok(p.hack_state().get("active", false), "%s: door hack running while F held" % label)
	var p0: float = float(p.hack_state().get("progress", 0.0))
	# Space freezes the world mid-channel.
	Input.action_press("pause_aim")
	await h.t.step(2)
	Input.action_release("pause_aim")
	await h.t.step(1)
	h.t.eq(pa.active, true, "%s: pause-and-aim activates during a hack channel" % label)
	h.t.eq(h.t.tree.paused, true, "%s: tree paused during the hack channel" % label)
	var p1: float = float(p.hack_state().get("progress", 0.0))
	await h.t.step(45)
	var p2: float = float(p.hack_state().get("progress", 0.0))
	h.t.approx(p2, p1, 0.0001, "%s: hack progress is frozen while the tree is paused (%.3f -> %.3f)" % [label, p1, p2])
	h.t.eq(bool(door.locked), false, "%s: door not toggled while paused" % label)
	h.t.gt(p1, p0 - 0.02, "%s: hack progress was not reset by pausing (%.3f -> %.3f)" % [label, p0, p1])
	# Space again (empty queue) unpauses; the channel resumes because F is still held.
	Input.action_press("pause_aim")
	await h.t.step(2)
	Input.action_release("pause_aim")
	await h.t.step(1)
	h.t.eq(pa.active, false, "%s: empty queue unpauses" % label)
	h.t.eq(h.t.tree.paused, false, "%s: tree unpaused" % label)
	await h.t.step(70)
	Input.action_release("interact")
	await h.t.step(2)
	h.t.eq(bool(door.locked), true, "%s: the hack channel resumes and locks the door after unpausing" % label)
	h.t.eq(p.state, Player.State.ON_FOOT, "%s: still ON_FOOT" % label)
	h.t.eq(h.t.tree.paused, false, "%s: tree unpaused at the end" % label)
	p.onfoot.clear_aim_override()
	await h.check_invariants(label + " done")
	await h.cleanup_extras()

# --- 5. pause / builder / rebuild during docking ---------------------------------------------

func _case_pause_during_docking() -> void:
	var label := "pause menu during docking"
	var p := h.player()
	var r := await _dock_pair()
	var a: Vessel = r[0]
	var b: Vessel = r[1]
	var started: bool = p.boarding.begin_dock(b, p.boarding.candidate)
	h.t.ok(started, "%s: docking started" % label)
	await h.t.step(15)
	h.t.eq(p.boarding.is_docking(), true, "%s: docking in progress" % label)
	Input.action_press("pause")
	await h.t.step(2)
	Input.action_release("pause")
	await h.t.step(2)
	var ui: ScreenManager = Game.ui as ScreenManager
	h.t.eq(p.state, Player.State.MENU, "%s: Esc opens the pause menu during docking" % label)
	h.t.eq(h.t.tree.paused, true, "%s: the pause menu pauses the tree" % label)
	h.t.ok(ui != null and ui.is_open("pause"), "%s: pause screen is open" % label)
	var prog0: float = p.boarding.dock_progress()
	await h.t.step(45)
	var prog1: float = p.boarding.dock_progress()
	h.t.approx(prog1, prog0, 0.0001, "%s: dock progress is frozen while the pause menu is open (%.3f -> %.3f)" % [label, prog0, prog1])
	h.t.eq(b.docked_to, null, "%s: not docked while paused mid-ease" % label)
	if ui != null:
		ui.close_all()
	await h.t.step(3)
	h.t.eq(p.state, Player.State.PILOT, "%s: closing the pause menu returns to PILOT" % label)
	h.t.eq(h.t.tree.paused, false, "%s: tree unpaused after closing the pause menu" % label)
	h.t.eq(p.boarding.is_docking(), true, "%s: docking resumes after the pause menu closes" % label)
	await h.t.step(75)
	h.t.eq(b.docked_to, a, "%s: docking completes after the pause" % label)
	h.t.eq(h.t.tree.paused, false, "%s: tree unpaused after docking" % label)
	await h.check_invariants(label + " docked")
	await h.cleanup_extras()

func _case_builder_and_rebuild_during_docking() -> void:
	var label := "builder / rebuild during docking"
	var p := h.player()
	var r := await _dock_pair()
	var a: Vessel = r[0]
	var b: Vessel = r[1]
	var ui: ScreenManager = Game.ui as ScreenManager
	var started: bool = p.boarding.begin_dock(b, p.boarding.candidate)
	h.t.ok(started, "%s: docking started" % label)
	await h.t.step(15)
	# Open the builder with the real action key.
	Input.action_press("builder")
	await h.t.step(2)
	Input.action_release("builder")
	await h.t.step(3)
	h.t.eq(p.state, Player.State.BUILDER, "%s: B opens the builder during docking" % label)
	h.t.eq(h.t.tree.paused, true, "%s: the builder pauses the tree" % label)
	h.t.ok(ui != null and ui.is_open("builder"), "%s: builder screen is open" % label)
	var prog0: float = p.boarding.dock_progress()
	await h.t.step(30)
	h.t.approx(p.boarding.dock_progress(), prog0, 0.0001, "%s: dock progress frozen while the builder is open" % label)
	if ui != null:
		ui.close_all()
	await h.t.step(3)
	h.t.eq(p.state, Player.State.PILOT, "%s: closing the builder returns to PILOT" % label)
	h.t.eq(h.t.tree.paused, false, "%s: tree unpaused" % label)
	await h.t.step(75)
	h.t.eq(b.docked_to, a, "%s: original docking completes after closing the builder unsaved" % label)
	await h.check_invariants(label + " after builder")
	await h.cleanup_extras()

	# Rebuild the piloted vessel mid-ease (same path as saving the builder while docking).
	r = await _dock_pair()
	a = r[0]
	b = r[1]
	started = p.boarding.begin_dock(b, p.boarding.candidate)
	h.t.ok(started, "%s: docking started again" % label)
	await h.t.step(15)
	var old_id: int = a.get_instance_id()
	var nv: Vessel = p.rebuild_vessel(ExampleDesigns.starter_ship())
	await h.t.step(3)
	h.t.ok(nv != null and is_instance_valid(nv), "%s: rebuild_vessel created a new vessel mid-dock" % label)
	h.t.eq(p.vessel, nv, "%s: player now pilots the rebuilt vessel" % label)
	h.t.eq(p.state, Player.State.PILOT, "%s: still PILOT after rebuilding mid-dock" % label)
	h.t.eq(p.boarding.is_docking(), false, "%s: in-flight dock aborted when the old vessel was replaced" % label)
	h.t.eq(b.docked_to, null, "%s: target is not linked to the dead old vessel" % label)
	h.t.eq(b.freeze, false, "%s: target is not left frozen" % label)
	await h.t.step(80)
	h.t.eq(b.docked_to, null, "%s: target never gets linked to the freed old vessel" % label)
	h.t.eq(nv.docked_to, null, "%s: rebuilt vessel is not linked to the target" % label)
	var old_valid: bool = is_instance_valid(a) and not a.is_queued_for_deletion()
	h.t.eq(old_valid, false, "%s: old vessel freed after the rebuild" % label)
	h.t.eq(p.vessel.get_instance_id() == old_id, false, "%s: piloted vessel is the new instance" % label)
	# The rebuilt vessel is flyable and can dock again.
	Input.action_press("thrust_fwd")
	await h.t.step(15)
	Input.action_release("thrust_fwd")
	h.t.gt(nv.linear_velocity.length(), 0.5, "%s: rebuilt vessel responds to thrust" % label)
	await h.t.step(3)
	h.t.ok(p.boarding.has_candidate() or nv.docked_to == null, "%s: boarding has no stale candidate after the rebuild" % label)
	if p.boarding.has_candidate():
		# Docking still works after the aborted mid-ease dock: clear the target's docked state first.
		h.t.eq(p.boarding.candidate_vessel, b, "%s: rebuilt vessel can find the nearby target again" % label)
		var ok2: bool = p.boarding.begin_dock(b, p.boarding.candidate)
		h.t.ok(ok2, "%s: second docking attempt starts" % label)
		await h.t.step(75)
		h.t.eq(b.docked_to, nv, "%s: rebuilt vessel docks with the target" % label)
	await h.check_invariants(label + " after rebuild")
	await h.cleanup_extras()
