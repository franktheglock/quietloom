extends RefCounted
## AIDirector tests: wave spawning (ring distance, brains, paint), wave_cleared once, auto-wave
## pacing and blocking while a wave is alive, far despawn, team paints, wrecks and neutral traders.

var _world: Node2D = null
var _player: Player = null
var _player_vessel: Vessel = null
var _wave_spawned: Array = []
var _wave_cleared: Array = []
var _saved_world: Variant = null
var _saved_player: Variant = null
var _saved_camera: Variant = null

func run(t: TestCtx) -> void:
	await t.step(1)
	_saved_world = Game.world
	_saved_player = Game.player
	_saved_camera = Game.camera
	_world = Node2D.new()
	_world.name = "DirectorWorld"
	t.tree.root.add_child(_world)
	Game.world = _world
	Game.player = null
	Game.camera = null
	_player = Player.new()
	_player.name = "TestPlayer"
	t.tree.root.add_child(_player)
	Game.player = _player
	Ev.on("wave_spawned", _on_wave_spawned)
	Ev.on("wave_cleared", _on_wave_cleared)
	await t.step(1)

	await _test_spawn_wave(t)
	await _test_paints_and_wreck(t)
	await _test_far_despawn(t)
	await _test_auto_waves(t)
	await _test_traders(t)

	# --- cleanup ---
	Ev.off("wave_spawned", _on_wave_spawned)
	Ev.off("wave_cleared", _on_wave_cleared)
	if _player != null and is_instance_valid(_player):
		_player.set_vessel(null)
		_player.queue_free()
		_player = null
	if _world != null and is_instance_valid(_world):
		_world.queue_free()
	await t.step(3)
	Game.world = _saved_world
	Game.player = _saved_player
	Game.camera = _saved_camera

# --- helpers --------------------------------------------------------------------------------

func _on_wave_spawned(data: Dictionary) -> void:
	_wave_spawned.append(data)

func _on_wave_cleared(data: Dictionary) -> void:
	_wave_cleared.append(data)

func _fresh(t: TestCtx) -> void:
	for c: Node in _world.get_children():
		c.queue_free()
	await t.step(3)
	_wave_spawned.clear()
	_wave_cleared.clear()
	_player_vessel = Vessel.new()
	_world.add_child(_player_vessel)
	_player_vessel.setup(ExampleDesigns.starter_ship(), {"team": C.TEAM_PLAYER, "pos": Vector2(100.0, 50.0), "rot": 0.0})
	_player.set_vessel(_player_vessel)
	await t.step(1)

func _make_director(t: TestCtx, auto_waves: bool, ambient_traders: bool) -> AIDirector:
	var d := AIDirector.new()
	d.name = "Director"
	d.auto_waves = auto_waves
	d.ambient_traders = ambient_traders
	_world.add_child(d)
	return d

func _dir_of_role(d: ShipDesign) -> String:
	if d.core_uids().is_empty():
		return ""
	for uid: int in d.core_uids():
		var def_id := str((d.parts[uid] as Dictionary).get("def", ""))
		match def_id:
			"drone_core":
				return "drone"
			"cockpit":
				return "ship"
			"st_core":
				return "station"
	return ""

func _has_def(d: ShipDesign, def_id: String) -> bool:
	for uid_v: Variant in d.parts.keys():
		if str((d.parts[uid_v] as Dictionary).get("def", "")) == def_id:
			return true
	return false

# --- 1. spawn_wave --------------------------------------------------------------------------

func _test_spawn_wave(t: TestCtx) -> void:
	await _fresh(t)
	var director := _make_director(t, false, false)
	await t.step(1)
	t.approx(director.wave_timer, 40.0, 0.6, "first automatic wave is scheduled for about 40 s")
	t.eq(director.auto_waves, false, "auto waves off by configuration")
	var player_center := Targeting.center(_player_vessel)
	var wave := director.spawn_wave(4, C.TEAM_PIRATE)
	t.ok(wave.size() >= 4, "a strength-4 wave spawns several vessels (got %d)" % wave.size())
	t.eq(_wave_spawned.size(), 1, "wave_spawned emitted once")
	if _wave_spawned.size() == 1:
		var sd: Dictionary = _wave_spawned[0]
		t.eq(int(sd.get("strength", 0)), 4, "wave_spawned carries strength")
		t.eq(int(sd.get("team", -1)), C.TEAM_PIRATE, "wave_spawned carries team")
	t.eq(director.active_wave_count(), 1, "director tracks the live wave")
	var has_ship := false
	var has_drone := false
	var ring_ok := true
	var brain_ok := true
	var facing_ok := true
	var paint_ok := true
	var parent_ok := true
	var team_ok := true
	for v_v: Variant in wave:
		var v: Vessel = v_v
		if not is_instance_valid(v):
			brain_ok = false
			continue
		if v.get_parent() != _world:
			parent_ok = false
		if v.team != C.TEAM_PIRATE:
			team_ok = false
		if v.design.paint != 2:
			paint_ok = false
		if v.brain == null or not (v.brain is AIBrain) or (v.brain as AIBrain).vessel != v:
			brain_ok = false
		if v.is_derelict:
			brain_ok = false
		var dist := Targeting.center(v).distance_to(player_center)
		if dist < director.ring_min - 0.5 or dist > director.ring_max + 0.5:
			ring_ok = false
		var fwd := Vector2.RIGHT.rotated(v.global_rotation)
		var to_player := (player_center - Targeting.center(v)).normalized()
		if fwd.dot(to_player) < 0.98:
			facing_ok = false
		if _has_def(v.design, "drone_core"):
			has_drone = true
		else:
			has_ship = true
	t.eq(parent_ok, true, "wave vessels live in Game.world")
	t.eq(team_ok, true, "wave vessels are on the wave team")
	t.eq(paint_ok, true, "pirates are painted team colour 2")
	t.eq(brain_ok, true, "every wave vessel has an AIBrain attached and is active")
	t.eq(ring_ok, true, "wave vessels spawn on the 2000..2600 px ring around the player")
	t.eq(facing_ok, true, "wave vessels face the player")
	t.eq(has_ship, true, "wave includes ships")
	t.eq(has_drone, true, "a strength-4 wave includes drones")
	await t.step(2)

	# Wave cleared exactly once when every vessel is destroyed or derelict.
	for i in wave.size():
		var v: Vessel = wave[i]
		if i % 2 == 0:
			v.is_derelict = true
		else:
			v.queue_free()
	await t.step(3)
	t.eq(_wave_cleared.size(), 1, "wave_cleared emitted exactly once")
	if _wave_cleared.size() == 1:
		var cd: Dictionary = _wave_cleared[0]
		t.eq(int(cd.get("strength", 0)), 4, "wave_cleared carries strength")
		t.eq(int(cd.get("team", -1)), C.TEAM_PIRATE, "wave_cleared carries team")
	t.eq(director.active_wave_count(), 0, "no live waves left")
	await t.step(20)
	t.eq(_wave_cleared.size(), 1, "wave_cleared is not emitted twice")
	director.queue_free()
	await t.step(2)

# --- 2. team paints, spawn_ship and wrecks --------------------------------------------------

func _test_paints_and_wreck(t: TestCtx) -> void:
	await _fresh(t)
	var director := _make_director(t, false, false)
	await t.step(1)
	t.eq(AIDirector.team_paint(C.TEAM_PIRATE), 2, "pirate paint index")
	t.eq(AIDirector.team_paint(C.TEAM_SWARM), 5, "swarm paint index")
	t.eq(AIDirector.team_paint(C.TEAM_MERIDIAN), 1, "Meridian paint index")
	t.eq(AIDirector.team_paint(C.TEAM_VAEL), 3, "Vael paint index")
	t.eq(AIDirector.team_paint(C.TEAM_KORRUN), 4, "Korrun paint index")
	var cases: Array = [[C.TEAM_PIRATE, 2], [C.TEAM_SWARM, 5], [C.TEAM_MERIDIAN, 1], [C.TEAM_VAEL, 3], [C.TEAM_KORRUN, 4]]
	for i in cases.size():
		var team := int(cases[i][0])
		var want := int(cases[i][1])
		var d := ShipGenerator.generate("fighter", 2600, 300 + i, 1)
		var v := director.spawn_ship(d, Vector2(-900.0 - i * 60.0, 800.0), team, {"brain": false, "rot": 0.0})
		t.ok(v != null and v.get_parent() == _world, "spawn_ship adds the vessel to Game.world (%d)" % team)
		t.eq(v.team, team, "spawn_ship sets the team")
		t.eq(v.design.paint, want, "team colour index %d for team %d" % [want, team])
	# Derelict option / wreck: no brain attached.
	var wreck_design := ShipGenerator.generate_wreck(9, 1)
	var wreck := director.spawn_ship(wreck_design, Vector2(900.0, 900.0), C.TEAM_PIRATE)
	t.ok(wreck != null and wreck.is_derelict, "generate_wreck spawns a derelict vessel")
	t.eq(wreck.brain, null, "derelict wreck gets no brain")
	t.eq(wreck.design.paint, 2, "wreck takes the team paint")
	var flagged := director.spawn_ship(ShipGenerator.generate("fighter", 2600, 55, 1), Vector2(-1200.0, 900.0), C.TEAM_PIRATE, {"derelict": true})
	t.ok(flagged != null and flagged.is_derelict and flagged.brain == null, "derelict option skips the brain")
	director.queue_free()
	await t.step(2)

# --- 3. despawn far vessels -----------------------------------------------------------------

func _test_far_despawn(t: TestCtx) -> void:
	await _fresh(t)
	var director := _make_director(t, false, false)
	await t.step(1)
	var player_center := Targeting.center(_player_vessel)
	var near := director.spawn_ship(ShipGenerator.generate("fighter", 2600, 71, 1), player_center + Vector2(3000.0, 0.0), C.TEAM_PIRATE, {"brain": false})
	var far := director.spawn_ship(ShipGenerator.generate("fighter", 2600, 72, 1), player_center + Vector2(6000.0, 0.0), C.TEAM_PIRATE, {"brain": false})
	await t.step(2)
	t.ok(is_instance_valid(near) and not near.is_queued_for_deletion(), "ship at 3000 px stays")
	t.ok(is_instance_valid(far) and not far.is_queued_for_deletion(), "ship at 6000 px stays")
	# Drift the near one beyond 7000 px; the 6000 px one must stay.
	near.global_position += Vector2(4500.0, 0.0)
	near.reset_physics_interpolation()
	await t.step(3)
	t.ok(not is_instance_valid(near) or near.is_queued_for_deletion(), "ship beyond 7000 px is despawned (freed)")
	t.ok(is_instance_valid(far) and not far.is_queued_for_deletion(), "ship at 6000 px is still alive")
	# A wave that drifts away is despawned and fires wave_cleared once.
	var wave := director.spawn_wave(2, C.TEAM_PIRATE)
	await t.step(1)
	_wave_cleared.clear()
	var pc := Targeting.center(_player_vessel)
	for v_v: Variant in wave:
		var v: Vessel = v_v
		var vc := Targeting.center(v)
		var dir_out := (vc - pc).normalized()
		if dir_out.length_squared() < 0.5:
			dir_out = Vector2.RIGHT
		var origin_offset := v.global_position - vc
		v.global_position = pc + dir_out * 9500.0 + origin_offset
		v.reset_physics_interpolation()
	await t.step(3)
	t.eq(_wave_cleared.size(), 1, "a far-drifted wave fires wave_cleared once")
	t.eq(director.active_wave_count(), 0, "despawned wave no longer counts as alive")
	await t.step(10)
	t.eq(_wave_cleared.size(), 1, "despawned wave does not fire wave_cleared again")
	director.queue_free()
	await t.step(2)

# --- 4. auto waves --------------------------------------------------------------------------

func _test_auto_waves(t: TestCtx) -> void:
	await _fresh(t)
	var director := _make_director(t, true, false)
	# wave_timer is initialised in _ready before the first physics tick.
	t.approx(director.wave_timer, 40.0, 0.0001, "auto wave timer starts at the first-wave delay")
	t.eq(_wave_spawned.size(), 0, "no wave before the timer expires")
	# Fast-forward the first timer.
	director.wave_timer = 0.01
	await t.step(3)
	t.eq(_wave_spawned.size(), 1, "auto waves spawn the first wave when the timer expires")
	var first_strength := int((_wave_spawned[0] as Dictionary).get("strength", 0))
	t.eq(first_strength, director.base_strength, "first wave has the base strength")
	t.ok(director.wave_timer >= 59.0 and director.wave_timer <= 90.0, "next wave scheduled 60..90 s later (got %.1f)" % director.wave_timer)
	t.eq(director.active_wave_count(), 1, "one live wave")
	# While the wave is alive the timer must not spawn another wave.
	director.wave_timer = 0.01
	await t.step(6)
	t.eq(_wave_spawned.size(), 1, "auto waves stop spawning while a wave is still alive")
	t.ok(director.wave_timer <= 0.0001, "ready timer waits at zero while the wave is alive")
	# Clear it: wave_cleared fires once and a new wave spawns.
	var current: Array = (_wave_spawned[0] as Dictionary).get("vessels", [])
	for v_v: Variant in current:
		if is_instance_valid(v_v):
			(v_v as Vessel).is_derelict = true
	await t.step(3)
	t.eq(_wave_cleared.size(), 1, "cleared wave emits wave_cleared once")
	t.eq(_wave_spawned.size(), 2, "a new wave spawns after the previous one is cleared")
	var second_strength := int((_wave_spawned[1] as Dictionary).get("strength", 0))
	t.ok(second_strength >= first_strength, "wave strength never decreases")
	t.eq(director.active_wave_count(), 1, "exactly one live wave after respawn")
	# Free the cleared vessels to keep the scene tidy.
	for v_v: Variant in current:
		if is_instance_valid(v_v):
			(v_v as Vessel).queue_free()
	await t.step(2)
	# Strength grows slowly over several waves, still one spawn and one clear per cycle.
	var strengths: Array[int] = [first_strength, second_strength]
	var cleared_seen := _wave_cleared.size()
	var spawned_seen := _wave_spawned.size()
	for round_i in 9:
		director.wave_timer = 0.01
		await t.step(2)
		# While the wave is alive no new wave may spawn.
		if _wave_spawned.size() != spawned_seen:
			t.ok(false, "extra wave spawned while wave alive")
		var live: Array = (_wave_spawned[spawned_seen - 1] as Dictionary).get("vessels", [])
		for v_v2: Variant in live:
			if is_instance_valid(v_v2):
				(v_v2 as Vessel).is_derelict = true
		await t.step(3)
		if _wave_cleared.size() != cleared_seen + 1:
			t.ok(false, "expected exactly one wave_cleared per cleared wave")
		if _wave_spawned.size() != spawned_seen + 1:
			t.ok(false, "expected exactly one new wave per cleared wave")
		cleared_seen = _wave_cleared.size()
		spawned_seen = _wave_spawned.size()
		if spawned_seen > 0:
			strengths.append(int((_wave_spawned[spawned_seen - 1] as Dictionary).get("strength", 0)))
		t.ok(director.wave_timer >= 59.0 and director.wave_timer <= 90.0, "interval reset to 60..90 s (round %d)" % round_i)
		for v_v3: Variant in live:
			if is_instance_valid(v_v3):
				(v_v3 as Vessel).queue_free()
		await t.step(1)
	var monotonic := true
	for i in range(1, strengths.size()):
		if strengths[i] < strengths[i - 1]:
			monotonic = false
	t.eq(monotonic, true, "wave strengths are non-decreasing: %s" % str(strengths))
	t.gt(float(strengths[strengths.size() - 1]), float(strengths[0]), "wave strength grows slowly over time")
	t.eq(director.active_wave_count(), 1, "one live wave at the end of the pacing run")
	director.queue_free()
	await t.step(2)

# --- 5. neutral traders ---------------------------------------------------------------------

func _test_traders(t: TestCtx) -> void:
	await _fresh(t)
	var director := _make_director(t, false, true)
	var fired := 0
	var engaged := 0
	var moved := 0
	for f in 480:
		await t.step(1)
		for c: Node in _world.get_children():
			if not (c is Vessel):
				continue
			var v: Vessel = c
			if v == _player_vessel or v.team != C.TEAM_NEUTRAL:
				continue
			var fv: Variant = v.control.get("fire", {})
			if fv is Dictionary:
				for k_v: Variant in (fv as Dictionary).keys():
					if bool((fv as Dictionary)[k_v]):
						fired += 1
			if v.brain is AIBrain:
				var b: AIBrain = v.brain
				if b.state == "engage" or b.target != null:
					engaged += 1
			if v.linear_velocity.length() > 25.0:
				moved += 1
	var traders: Array[Vessel] = []
	for c: Node in _world.get_children():
		if c is Vessel:
			var v: Vessel = c
			if v != _player_vessel and v.team == C.TEAM_NEUTRAL:
				traders.append(v)
	t.ok(traders.size() >= 1, "ambient traders spawn (got %d)" % traders.size())
	t.ok(traders.size() <= director.trader_target + 1, "trader count stays near the target (%d)" % traders.size())
	for tr_v: Vessel in traders:
		var tr: Vessel = tr_v
		t.eq(tr.design.paint, 6, "trader is painted neutral colour 6")
		t.eq(tr.design.kind, "ship", "trader is a hauler ship")
		t.ok(tr.brain is AIBrain, "trader has a brain")
		if tr.brain is AIBrain:
			var tb: AIBrain = tr.brain
			t.ok(tb.pacifist, "trader brain is a pacifist")
			t.ok(tb.waypoints.size() >= 3, "trader has arena waypoints to fly between")
	t.eq(fired, 0, "traders never fire")
	t.eq(engaged, 0, "traders never engage")
	t.gt(float(moved), 0.0, "traders actually fly between their waypoints")
	# Turning ambient traders off stops new spawns.
	director.ambient_traders = false
	var count_now := traders.size()
	# Remove one trader to make room; no replacement should spawn.
	if traders.size() > 0:
		traders[0].queue_free()
	await t.step(180)
	var count_after := 0
	for c2: Node in _world.get_children():
		if c2 is Vessel and c2 != _player_vessel and (c2 as Vessel).team == C.TEAM_NEUTRAL:
			count_after += 1
	t.ok(count_after <= count_now, "no new traders spawn once ambient_traders is off")
	director.queue_free()
	await t.step(2)
