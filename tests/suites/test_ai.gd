extends RefCounted
## AI tests: engaging and firing, fleeing, ignoring neutrals, stopping when derelict, asteroid
## avoidance over a long run, targeting helpers and the player's TargetState.

const COMBAT_MANAGER_PATH := "res://src/combat/combat_manager.gd"

var _world: Node2D = null
var _combat: Node = null
var _combat_available: bool = false
var _player: Player = null
var _saved_world: Variant = null
var _saved_player: Variant = null
var _saved_camera: Variant = null
var _saved_projectiles: Variant = null
var _saved_combat: Variant = null

func run(t: TestCtx) -> void:
	await t.step(1)
	_saved_world = Game.world
	_saved_player = Game.player
	_saved_camera = Game.camera
	_saved_projectiles = Game.get("projectiles")
	_saved_combat = Game.get("combat")
	_world = Node2D.new()
	_world.name = "AIWorld"
	t.tree.root.add_child(_world)
	Game.world = _world
	Game.player = null
	# Attach the real combat manager when this branch has it (it is written in parallel).
	if _saved_projectiles == null and ResourceLoader.exists(COMBAT_MANAGER_PATH):
		var cs: GDScript = load(COMBAT_MANAGER_PATH) as GDScript
		if cs != null and cs.can_instantiate():
			_combat = cs.new() as Node
			if _combat != null:
				t.tree.root.add_child(_combat)
				await t.step(2)
	_combat_available = Game.get("projectiles") != null or _saved_combat != null
	await t.step(1)

	await _test_engage(t)
	await _test_reaction_delay_and_fire_slots(t)
	await _test_flee(t)
	await _test_outgunned_and_structure_change(t)
	await _test_ignores_neutral(t)
	await _test_derelict_stops(t)
	await _test_lost_target_search(t)
	await _test_targeting_and_target_state(t)
	await _test_long_random_run(t)

	# --- cleanup ---
	await _clear_world(t)
	if _player != null and is_instance_valid(_player):
		_player.set_vessel(null)
		_player.queue_free()
		_player = null
	if _combat != null and is_instance_valid(_combat):
		_combat.queue_free()
		_combat = null
		await t.step(2)
	Game.world = _saved_world
	Game.player = _saved_player
	Game.camera = _saved_camera
	Game.set("projectiles", _saved_projectiles)
	Game.set("combat", _saved_combat)
	if _world != null and is_instance_valid(_world):
		_world.queue_free()
	await t.step(3)

# --- helpers --------------------------------------------------------------------------------

func _clear_world(t: TestCtx) -> void:
	if _world == null or not is_instance_valid(_world):
		return
	for c: Node in _world.get_children():
		c.queue_free()
	await t.step(3)

func _spawn(parent: Node, design: ShipDesign, pos: Vector2, rot: float, team: int, vel: Vector2 = Vector2.ZERO) -> Vessel:
	var v := Vessel.new()
	parent.add_child(v)
	v.setup(design, {"team": team, "pos": pos, "rot": rot, "vel": vel})
	return v

func _attach_brain(v: Vessel, opts: Dictionary = {}) -> AIBrain:
	var b := AIBrain.new()
	b.name = "Brain"
	b.vessel = v
	b.home = opts.get("home", Targeting.center(v))
	b.skill = float(opts.get("skill", 0.7))
	b.aggression = float(opts.get("aggression", 0.5))
	b.pacifist = bool(opts.get("pacifist", false))
	if opts.has("reaction_delay"):
		b.reaction_delay = float(opts["reaction_delay"])
	if opts.has("aim_wobble"):
		b.aim_wobble = float(opts["aim_wobble"])
	if opts.has("flee_hull"):
		b.flee_hull = float(opts["flee_hull"])
	v.add_child(b)
	v.brain = b
	return b

func _dummy_design(armed: bool = false) -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "Target Barge"
	d.kind = "ship"
	d.add_part("hull", Vector2i(0, 0))
	d.add_part("cockpit", Vector2i(1, 0))
	d.add_part("reactor_s", Vector2i(0, 1))
	d.add_part("hull", Vector2i(1, 1))
	d.add_part("hull", Vector2i(0, -1))
	d.add_part("hull", Vector2i(1, -1))
	if armed:
		var uid := d.add_part("wpn_pulse", Vector2i(2, 0))
		if uid > 0:
			d.parts[uid]["key"] = "part_1"
	return d

func _total_hp(v: Vessel) -> float:
	var s := 0.0
	for uid_v: Variant in v.hp.keys():
		s += float(v.hp[uid_v])
	return s

func _any_fire(v: Vessel) -> bool:
	var fv: Variant = v.control.get("fire", {})
	if not (fv is Dictionary):
		return false
	for k_v: Variant in (fv as Dictionary).keys():
		if bool((fv as Dictionary)[k_v]):
			return true
	return false

func _hull_frac(v: Vessel) -> float:
	var cur := 0.0
	var mx := 0.0
	for uid_v: Variant in v.design.parts.keys():
		var uid: int = int(uid_v)
		mx += v.part_hp_max(uid)
		cur += maxf(v.part_hp(uid), 0.0)
	return cur / maxf(mx, 0.001)

func _set_hull_frac(v: Vessel, frac: float) -> void:
	for uid_v: Variant in v.design.parts.keys():
		var uid: int = int(uid_v)
		v.hp[uid] = maxf(0.2, v.part_hp_max(uid) * frac)

# --- 1. engage a stationary hostile target --------------------------------------------------

func _test_engage(t: TestCtx) -> void:
	await _clear_world(t)
	var target := _spawn(_world, _dummy_design(false), Vector2(720.0, 400.0), 0.0, C.TEAM_PLAYER)
	var ship := _spawn(_world, ShipGenerator.generate("fighter", 2600, 11, 1), Vector2.ZERO, 0.0, C.TEAM_PIRATE)
	var brain := _attach_brain(ship, {"home": Vector2.ZERO, "skill": 0.75, "aggression": 0.6})
	await t.step(2)
	t.eq(brain.state, "engage", "brain enters engage when a hostile is in sensor range")
	t.eq(brain.target, target, "brain targets the hostile vessel")
	t.ok(brain.band_min > 0.0 and brain.band_max > brain.band_min, "preferred band is computed from the weapons")
	# Fighter: pulse laser range 1500 * 1.1 = 1650, sensor 900 -> band clamped to the sensor.
	t.approx(brain.band_min, 630.0, 5.0, "band min is about 55% of weapon range clamped by sensor")
	t.approx(brain.band_max, 810.0, 5.0, "band max is about 75% of weapon range clamped by sensor")

	var start_hp := _total_hp(target)
	var first_fire_frame := -1
	var min_angle_err := 999.0
	var min_dist := INF
	var ever_in_band := false
	var fire_seen := false
	var fire_key_ok := false
	var frames := 0
	var ram_dist := brain._self_radius + Targeting.radius(target) + 80.0
	for i in 1200:
		await t.step(1)
		frames += 1
		var sp := Targeting.center(ship)
		var tp := Targeting.center(target)
		var dist := sp.distance_to(tp)
		min_dist = minf(min_dist, dist)
		if dist < 1500.0:
			var to_t := (tp - sp).angle()
			var err := absf(wrapf(to_t - ship.global_rotation, -PI, PI))
			min_angle_err = minf(min_angle_err, err)
		if dist >= brain.band_min - 70.0 and dist <= brain.band_max + 70.0:
			ever_in_band = true
		var fv: Variant = ship.control.get("fire", {})
		if fv is Dictionary:
			var f: Dictionary = fv
			if f.has("part_1") and bool(f["part_1"]):
				fire_seen = true
				fire_key_ok = true
				if first_fire_frame < 0:
					first_fire_frame = frames
		if fire_seen and ever_in_band and frames > 120 and (not _combat_available or _total_hp(target) < start_hp - 0.5):
			break
	t.eq(brain.state, "engage", "stays in engage while the target lives")
	t.eq(brain.target, target, "keeps the same hostile target")
	t.lt(min_angle_err, deg_to_rad(12.0), "turns to face the target (min error %.1f deg)" % rad_to_deg(min_angle_err))
	t.ok(ever_in_band, "closes to its preferred distance band (min dist %.0f, band %.0f..%.0f)" % [min_dist, brain.band_min, brain.band_max])
	t.ok(fire_seen, "fires when aimed and in range")
	t.ok(fire_key_ok, "fire dictionary is keyed by the weapon slot (part_1)")
	if first_fire_frame >= 0:
		t.ok(first_fire_frame >= int(brain.reaction_delay * 60.0) - 2, "reaction delay respected before the first shot (frame %d)" % first_fire_frame)
	t.ok(min_dist > ram_dist - 30.0, "does not ram the target (min dist %.0f, ram dist %.0f)" % [min_dist, ram_dist])
	if ResourceLoader.exists(COMBAT_MANAGER_PATH):
		t.ok(_combat_available, "real CombatManager loaded for the damage check")
	if _combat_available:
		t.gt(start_hp - _total_hp(target), 0.0, "the target takes damage from AI fire (WeaponController present)")
	else:
		t.ok(true, "WeaponController not present in this branch; fire slots checked only")

# --- 2. reaction delay & fire slots ---------------------------------------------------------

func _test_reaction_delay_and_fire_slots(t: TestCtx) -> void:
	await _clear_world(t)
	var target := _spawn(_world, _dummy_design(false), Vector2(520.0, 0.0), 0.0, C.TEAM_PLAYER)
	var ship := _spawn(_world, ShipGenerator.generate("fighter", 2600, 12, 1), Vector2.ZERO, 0.0, C.TEAM_PIRATE)
	var brain := _attach_brain(ship, {"home": Vector2.ZERO, "skill": 1.0, "reaction_delay": 0.5, "aim_wobble": 0.0})
	# Already facing the target and inside weapon range: only the reaction delay holds fire.
	var first_fire := -1
	for i in 120:
		await t.step(1)
		if first_fire < 0 and _any_fire(ship):
			first_fire = i + 1
			break
	t.ok(first_fire >= 29, "no shot before the 0.5 s reaction delay (first fire frame %d)" % first_fire)
	t.ok(first_fire <= 45, "fires soon after the reaction delay (first fire frame %d)" % first_fire)
	t.eq(brain.target, target, "target kept")

# --- 3. flee at low hull --------------------------------------------------------------------

func _test_flee(t: TestCtx) -> void:
	await _clear_world(t)
	var target := _spawn(_world, _dummy_design(false), Vector2(500.0, 0.0), 0.0, C.TEAM_PLAYER)
	var ship := _spawn(_world, ShipGenerator.generate("fighter", 2600, 21, 1), Vector2(-300.0, 0.0), 0.0, C.TEAM_PIRATE)
	_set_hull_frac(ship, 0.1)
	var brain := _attach_brain(ship, {"home": Vector2(-300.0, 0.0), "skill": 0.6, "aggression": 0.5})
	await t.step(2)
	t.eq(brain.state, "flee", "flees when hull is low")
	var start_dist := Targeting.center(ship).distance_to(Targeting.center(target))
	var boosted := false
	var ever_fired := false
	var fled := false
	for i in 420:
		await t.step(1)
		if bool(ship.control.get("boost", false)):
			boosted = true
		if _any_fire(ship):
			ever_fired = true
		var away_now := (Targeting.center(ship) - Targeting.center(target)).normalized()
		var fwd_now := Vector2.RIGHT.rotated(ship.global_rotation)
		var closing := (ship.linear_velocity).dot(away_now) > 30.0
		if fwd_now.dot(away_now) > 0.7 and closing:
			fled = true
		if fled and i >= 240:
			break
	var end_dist := Targeting.center(ship).distance_to(Targeting.center(target))
	var away := (Targeting.center(ship) - Targeting.center(target)).normalized()
	var fwd := Vector2.RIGHT.rotated(ship.global_rotation)
	t.ok(fled, "turns away and accelerates directly away from the threat")
	t.gt(end_dist, start_dist + 120.0, "runs away from the threat (%.0f -> %.0f)" % [start_dist, end_dist])
	t.ok(boosted, "boosts while fleeing (has fuel)")
	t.gt(fwd.dot(away), 0.5, "faces directly away")
	t.ok(not ever_fired, "does not fire while fleeing")
	t.eq(brain.state, "flee", "stays in flee state")

# --- 4. outgunned and structure_changed (weapons destroyed) --------------------------------

func _test_outgunned_and_structure_change(t: TestCtx) -> void:
	await _clear_world(t)
	var target := _spawn(_world, _dummy_design(true), Vector2(800.0, 0.0), 0.0, C.TEAM_PLAYER)
	var ship := _spawn(_world, ShipGenerator.generate("fighter", 2600, 33, 1), Vector2.ZERO, 0.0, C.TEAM_PIRATE)
	var brain := _attach_brain(ship, {"home": Vector2.ZERO, "skill": 0.6, "aggression": 0.5})
	await t.step(3)
	t.eq(brain.state, "engage", "armed fighter engages an armed target")
	# Blow off every weapon: structure_changed fires, the brain has no guns left and flees.
	var weapon_uids: Array[int] = []
	for uid_v: Variant in ship.design.parts.keys():
		var uid: int = int(uid_v)
		var def_id := str((ship.design.parts[uid] as Dictionary).get("def", ""))
		if DB.parts.get(def_id, {}).has("weapon"):
			weapon_uids.append(uid)
	t.ok(weapon_uids.size() >= 2, "fighter starts with weapons")
	for uid: int in weapon_uids:
		ship.destroy_part(uid, "test")
	await t.step(3)
	t.ok(ship.design != null and not _has_weapon(ship.design), "all weapons are gone")
	t.eq(brain.state, "flee", "unarmed ship flees from an armed target after structure_changed")
	t.eq(brain.weapon_range, 0.0, "weapon profile rebuilt after losing the guns")
	# Unarmed vs unarmed: it does not run, it rams (stays in engage / does not flee).
	await _clear_world(t)
	var inert := _spawn(_world, _dummy_design(false), Vector2(900.0, 0.0), 0.0, C.TEAM_PLAYER)
	var d := ShipGenerator.generate("fighter", 2600, 34, 1)
	for uid_v: Variant in d.parts.keys().duplicate():
		var uid: int = int(uid_v)
		var def_id := str((d.parts[uid] as Dictionary).get("def", ""))
		if DB.parts.get(def_id, {}).has("weapon"):
			d.remove_part(uid)
	var rammer := _spawn(_world, d, Vector2.ZERO, 0.0, C.TEAM_PIRATE)
	var b2 := _attach_brain(rammer, {"home": Vector2.ZERO, "skill": 0.5})
	await t.step(3)
	t.ok(b2.state == "engage", "unarmed ship engages an unarmed target by ramming")
	t.ok(bool(rammer.control.get("thrust", Vector2.ZERO).x > 0.5), "ramming ship thrusts forward")
	t.ok(inert != null, "inert target exists")

func _has_weapon(d: ShipDesign) -> bool:
	for uid_v: Variant in d.parts.keys():
		var def_id := str((d.parts[uid_v] as Dictionary).get("def", ""))
		if DB.parts.get(def_id, {}).has("weapon"):
			return true
	return false

# --- 5. ignores neutral ships ---------------------------------------------------------------

func _test_ignores_neutral(t: TestCtx) -> void:
	await _clear_world(t)
	var neutral := _spawn(_world, ShipGenerator.generate("hauler", 4200, 5, 1), Vector2(300.0, 0.0), 3.14, C.TEAM_NEUTRAL)
	var pirate := _spawn(_world, ShipGenerator.generate("fighter", 2600, 31, 1), Vector2.ZERO, 0.0, C.TEAM_PIRATE)
	var brain := _attach_brain(pirate, {"home": Vector2.ZERO, "skill": 0.7})
	var nbrain := _attach_brain(neutral, {"home": Vector2(300.0, 0.0), "pacifist": true})
	var pirate_fired := false
	var neutral_fired := false
	var bad_state := false
	for i in 240:
		await t.step(1)
		if _any_fire(pirate):
			pirate_fired = true
		if _any_fire(neutral):
			neutral_fired = true
		if brain.state == "engage" or nbrain.state == "engage":
			bad_state = true
	t.eq(brain.target, null, "pirate ignores a neutral hauler even at 300 px")
	t.eq(nbrain.target, null, "pacifist trader ignores a hostile pirate")
	t.ok(not bad_state, "neither enters engage")
	t.ok(not pirate_fired, "pirate does not shoot the neutral")
	t.ok(not neutral_fired, "trader does not shoot")
	t.eq(brain.state, "patrol", "pirate stays on patrol")

# --- 6. derelict stops ----------------------------------------------------------------------

func _test_derelict_stops(t: TestCtx) -> void:
	await _clear_world(t)
	var target := _spawn(_world, _dummy_design(false), Vector2(900.0, 0.0), 0.0, C.TEAM_PLAYER)
	var ship := _spawn(_world, ShipGenerator.generate("fighter", 2600, 41, 1), Vector2.ZERO, 0.0, C.TEAM_PIRATE)
	var brain := _attach_brain(ship, {"home": Vector2.ZERO, "skill": 0.7})
	await t.step(5)
	t.eq(brain.state, "engage", "engaged before going derelict")
	# Destroy the cockpit (the core).
	var core_uid := 0
	for uid: int in ship.design.core_uids():
		core_uid = uid
		break
	t.ok(core_uid != 0, "ship has a core")
	ship.destroy_part(core_uid, "test")
	await t.step(2)
	t.ok(ship.is_derelict, "destroying the core makes the vessel derelict")
	t.eq(brain.state, "dead", "brain goes dead when the vessel is derelict")
	t.eq(brain.target, null, "dead brain drops its target")
	var tv: Variant = ship.control.get("thrust", Vector2.ZERO)
	t.eq(tv, Vector2.ZERO, "dead brain stops thrusting")
	t.approx(float(ship.control.get("turn", 1.0)), 0.0, 0.0001, "dead brain stops turning")
	t.eq(bool(ship.control.get("boost", false)), false, "dead brain stops boosting")
	t.eq(bool(ship.control.get("brake", false)), false, "dead brain stops braking")
	t.ok(not _any_fire(ship), "dead brain stops firing")
	await t.step(30)
	t.eq(brain.state, "dead", "stays dead")
	t.ok(not _any_fire(ship), "still not firing 30 frames later")
	t.ok(target != null, "target survives")

# --- 7. lost target -> search -> patrol -----------------------------------------------------

func _test_lost_target_search(t: TestCtx) -> void:
	await _clear_world(t)
	var target := _spawn(_world, _dummy_design(false), Vector2(500.0, 0.0), 0.0, C.TEAM_PLAYER)
	var ship := _spawn(_world, ShipGenerator.generate("fighter", 2600, 51, 1), Vector2.ZERO, 0.0, C.TEAM_PIRATE)
	var brain := _attach_brain(ship, {"home": Vector2.ZERO, "skill": 0.5})
	await t.step(3)
	t.eq(brain.state, "engage", "engaged before the target escapes")
	# Teleport the target far out of the 900 px sensor range.
	target.global_position += Vector2(5000.0, 0.0)
	target.reset_physics_interpolation()
	await t.step(3)
	t.eq(brain.target, null, "target dropped when it leaves sensor range")
	t.eq(brain.state, "search", "brain searches the last known position")
	t.gt(brain.last_known_pos.x, 200.0, "last known position remembered")
	t.ok(brain.last_known_vel is Vector2, "last known velocity remembered")
	# Stay out of range and let the search time out.
	for i in 520:
		await t.step(1)
		if brain.state == "patrol":
			break
	t.eq(brain.state, "patrol", "gives up the search after a while")

# --- 8. targeting helpers + TargetState -----------------------------------------------------

func _test_targeting_and_target_state(t: TestCtx) -> void:
	await _clear_world(t)
	var pv := _spawn(_world, ExampleDesigns.starter_ship(), Vector2.ZERO, 0.0, C.TEAM_PLAYER)
	_player = Player.new()
	_player.name = "TestPlayer"
	t.tree.root.add_child(_player)
	_player.set_vessel(pv)
	Game.player = _player
	var e1 := _spawn(_world, _dummy_design(false), Vector2(300.0, 0.0), 0.0, C.TEAM_PIRATE)
	var e2 := _spawn(_world, _dummy_design(false), Vector2(0.0, -500.0), 0.0, C.TEAM_SWARM)
	var _e3 := _spawn(_world, _dummy_design(false), Vector2(0.0, 1500.0), 0.0, C.TEAM_PIRATE)
	var neutral := _spawn(_world, _dummy_design(false), Vector2(100.0, 0.0), 0.0, C.TEAM_NEUTRAL)
	await t.step(3)
	var origin := Vector2.ZERO
	t.eq(Targeting.nearest_hostile(origin, C.TEAM_PLAYER, 900.0), e1, "nearest_hostile picks the closest hostile, ignoring neutrals")
	t.eq(Targeting.nearest_hostile(origin, C.TEAM_PLAYER, 900.0, e1), e2, "nearest_hostile honours exclude")
	var inr := Targeting.in_range(origin, C.TEAM_PLAYER, 900.0)
	t.eq(inr.size(), 2, "in_range lists hostiles in sensor range only")
	if inr.size() == 2:
		t.eq(inr[0], e1, "in_range is sorted nearest first (0)")
		t.eq(inr[1], e2, "in_range is sorted nearest first (1)")
	t.eq(Targeting.in_range(origin, C.TEAM_PLAYER, 200.0).size(), 0, "in_range empty when out of range")
	t.eq(Targeting.nearest_hostile(origin, C.TEAM_PLAYER, 900.0, null) == neutral, false, "neutral is never hostile")
	# Cycle by angle: e1 at angle 0, e2 at -PI/2.
	t.eq(Targeting.cycle(origin, C.TEAM_PLAYER, 900.0, e1), e2, "cycle moves to the next hostile by angle")
	t.eq(Targeting.cycle(origin, C.TEAM_PLAYER, 900.0, e2), e1, "cycle wraps around")
	t.eq(Targeting.cycle(origin, C.TEAM_PLAYER, 900.0, null), e1, "cycle with no current picks the nearest")

	var st := Targeting.TargetState.new()
	st.name = "TargetState"
	t.tree.root.add_child(st)
	await t.step(1)
	t.eq(st.target_next(), e1, "target_next selects the nearest hostile in sensor range")
	t.eq(st.target, e1, "TargetState stores the target")
	t.eq(st.target_next(), e2, "target_next cycles to the next hostile")
	# Input action path (Tab).
	var ev := InputEventAction.new()
	ev.action = "target_next"
	ev.pressed = true
	st._unhandled_input(ev)
	t.eq(st.target, e1, "target_next input action cycles back")
	# Cleared when the target dies.
	e1.queue_free()
	await t.step(3)
	t.eq(st.target, null, "target cleared when the target dies")
	# e2 at 500 px is still in range; select it, then move it out of sensor range.
	st.target = e2
	await t.step(1)
	t.eq(st.target, e2, "e2 stays selected while in range")
	e2.global_position += Vector2(5000.0, 0.0)
	e2.reset_physics_interpolation()
	await t.step(3)
	t.eq(st.target, null, "target cleared when it leaves sensor range")
	# Only a neutral nearby: no target.
	neutral.global_position = Vector2(120.0, 0.0)
	t.eq(st.target_next(), null, "neutral vessels are never targeted by the player")
	st.queue_free()
	await t.step(2)

# --- 9. long random run with asteroids ------------------------------------------------------

func _test_long_random_run(t: TestCtx) -> void:
	await _clear_world(t)
	var arena := Arena.new()
	arena.name = "AITestArena"
	arena.variant = "default"
	arena.spawn_point = Vector2.ZERO
	t.tree.root.add_child(arena)
	await t.step(3)
	Game.world = arena
	var defs: Array = [
		["fighter", 2600, 1, C.TEAM_PIRATE],
		["gunship", 5200, 1, C.TEAM_PIRATE],
		["drone", 1400, 1, C.TEAM_SWARM],
		["hauler", 4200, 1, C.TEAM_NEUTRAL],
		["fighter", 2600, 1, C.TEAM_PLAYER],
		["hauler", 4200, 2, C.TEAM_MERIDIAN],
		["gunship", 5800, 2, C.TEAM_KORRUN],
	]
	var rng := RandomNumberGenerator.new()
	rng.seed = 987654321
	var brains: Array[AIBrain] = []
	var ships: Array[Vessel] = []
	for i in defs.size():
		var role: String = str(defs[i][0])
		var team := int(defs[i][3])
		var d := ShipGenerator.generate(role, int(defs[i][1]), 100 + i, int(defs[i][2]))
		var pos := Vector2(rng.randf_range(-1300.0, 1300.0), rng.randf_range(-1000.0, 1000.0))
		var v := _spawn(arena, d, pos, rng.randf_range(0.0, TAU), team, Vector2(rng.randf_range(-90.0, 90.0), rng.randf_range(-90.0, 90.0)))
		var b := _attach_brain(v, {
			"home": pos,
			"skill": rng.randf_range(0.0, 1.0),
			"aggression": rng.randf_range(0.0, 1.0),
			"pacifist": team == C.TEAM_NEUTRAL,
		})
		brains.append(b)
		ships.append(v)
	# A stationary target in the middle for ships that pick fights.
	var dummy := _spawn(arena, _dummy_design(false), Vector2(0.0, 0.0), 0.0, C.TEAM_SWARM)
	t.ok(dummy != null, "target dummy spawned")
	# A ship pointed straight at an asteroid to exercise the avoidance steering.
	if not arena.asteroids.is_empty():
		var a: Asteroid = arena.asteroids[0]
		var toward_origin := (Vector2.ZERO - a.global_position).normalized()
		if toward_origin.length_squared() < 0.5:
			toward_origin = Vector2.RIGHT
		var near_pos := a.global_position + toward_origin * (a.radius + 420.0)
		var d2 := ShipGenerator.generate("fighter", 2600, 777, 1)
		var v2 := _spawn(arena, d2, near_pos, (a.global_position - near_pos).angle(), C.TEAM_PIRATE, -toward_origin * 120.0)
		var b2 := _attach_brain(v2, {"home": near_pos, "skill": 0.7, "aggression": 0.5})
		brains.append(b2)
		ships.append(v2)
	t.ok(arena.asteroids.size() >= 10, "arena has asteroids around")
	var valid_states: Dictionary = {"patrol": true, "engage": true, "search": true, "flee": true, "dead": true}
	var bad_control := 0
	var bad_finite := 0
	var bad_state := 0
	var nonzero_thrust_frames := 0
	var frames := 1500
	for f in frames:
		await t.step(1)
		for i in ships.size():
			var v: Vessel = ships[i]
			if not is_instance_valid(v) or v.is_queued_for_deletion():
				continue
			var c: Dictionary = v.control
			var tv: Variant = c.get("thrust", Vector2.ZERO)
			var turn_v: Variant = c.get("turn", 0.0)
			if not (tv is Vector2):
				bad_control += 1
			else:
				var tvec: Vector2 = tv
				if not is_finite(tvec.x) or not is_finite(tvec.y):
					bad_control += 1
				elif tvec.length_squared() > 0.01:
					nonzero_thrust_frames += 1
				if tvec.length() > 1.75:
					bad_control += 1
			if not (turn_v is float or turn_v is int) or not is_finite(float(turn_v)) or absf(float(turn_v)) > 1.0001:
				bad_control += 1
			var fv: Variant = c.get("fire", {})
			if not (fv is Dictionary):
				bad_control += 1
			else:
				var fd: Dictionary = fv
				for k_v: Variant in fd.keys():
					if not (fd[k_v] is bool):
						bad_control += 1
			if not (c.get("boost", false) is bool) or not (c.get("brake", false) is bool):
				bad_control += 1
			if not is_finite(v.global_position.x) or not is_finite(v.global_position.y):
				bad_finite += 1
			if not is_finite(v.linear_velocity.x) or not is_finite(v.linear_velocity.y) or not is_finite(v.angular_velocity):
				bad_finite += 1
		for j in brains.size():
			if is_instance_valid(brains[j]) and not valid_states.has(brains[j].state):
				bad_state += 1
	t.eq(bad_control, 0, "no NaN or malformed control values over %d frames with asteroids" % frames)
	t.eq(bad_finite, 0, "vessel transforms and velocities stay finite")
	t.eq(bad_state, 0, "brain states stay valid")
	t.gt(float(nonzero_thrust_frames), 0.0, "ships actually fly during the run")
	Game.world = _world
	arena.queue_free()
	await t.step(3)
