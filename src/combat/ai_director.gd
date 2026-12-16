class_name AIDirector
extends Node
## Encounter director for the arena: spawns generated enemy waves around the player, paces an
## optional automatic wave timer, despawns enemies that drift far away, and keeps a few neutral
## traders flying between arena points.
##
## Events: "wave_spawned" {strength, team, vessels} and "wave_cleared" {strength, team}.

const TEAM_PAINTS: Dictionary = {
	C.TEAM_PLAYER: 0,
	C.TEAM_MERIDIAN: 1,
	C.TEAM_PIRATE: 2,
	C.TEAM_VAEL: 3,
	C.TEAM_KORRUN: 4,
	C.TEAM_SWARM: 5,
	C.TEAM_NEUTRAL: 6,
}

# --- configuration --------------------------------------------------------------------------
var auto_waves: bool = true
var ambient_traders: bool = true
var first_wave_delay: float = 40.0
var min_interval: float = 60.0
var max_interval: float = 90.0
var base_strength: int = 4
var growth_every: int = 3         # +1 wave strength every N spawned waves
var max_strength: int = 14
var despawn_distance: float = 7000.0
var ring_min: float = 2000.0
var ring_max: float = 2600.0
var trader_target: int = 3
var trader_respawn_min: float = 0.75
var trader_respawn_max: float = 1.5

# --- state ----------------------------------------------------------------------------------
var wave_timer: float = 40.0
var waves_spawned: int = 0

var _rng: RandomNumberGenerator = RandomNumberGenerator.new()
var _waves: Array[Dictionary] = []
var _owned: Array[Vessel] = []      # armed / hostile vessels spawned by the director
var _traders: Array[Vessel] = []    # neutral trader vessels spawned by the director
var _trader_timer: float = 0.5
var _seed_counter: int = 1
var _spawning_owned: bool = false
var _frags: Array[Vessel] = []        # split fragments under cleanup (bounded by age/distance)
var _frag_age: Dictionary = {}        # vessel instance id -> seconds since spawn
var frag_lifetime: float = 45.0

func _ready() -> void:
	_rng.randomize()
	_seed_counter = _rng.randi_range(1, 0x3FFFFFFF)
	wave_timer = first_wave_delay
	Ev.on("vessel_spawned", _on_vessel_spawned)

func _exit_tree() -> void:
	Ev.off("vessel_spawned", _on_vessel_spawned)

## Tracks split fragments (created by Vessel._split_after_loss outside spawn_ship) in a bounded
## cleanup list: they are freed when far from the player or once their wreck lifetime expires,
## so derelicts never accumulate wave after wave.
func _on_vessel_spawned(data: Dictionary) -> void:
	if _spawning_owned:
		return
	var vv: Variant = data.get("vessel", null)
	if not (vv is Vessel) or not is_instance_valid(vv):
		return
	var v: Vessel = vv
	if not bool(v.get_meta("fragment", false)) or _frags.has(v):
		return
	_frags.append(v)
	_frag_age[v.get_instance_id()] = 0.0

func _update_frags(delta: float, player_pos: Vector2) -> void:
	var i: int = _frags.size() - 1
	while i >= 0:
		var v: Vessel = _frags[i]
		if not is_instance_valid(v) or v.is_queued_for_deletion():
			_frags.remove_at(i)
			i -= 1
			continue
		var vid: int = v.get_instance_id()
		var age: float = float(_frag_age.get(vid, 0.0)) + delta
		_frag_age[vid] = age
		if age >= frag_lifetime or Targeting.center(v).distance_to(player_pos) > despawn_distance:
			_frag_age.erase(vid)
			_frags.remove_at(i)
			v.queue_free()
		i -= 1

static func team_paint(team: int) -> int:
	return int(TEAM_PAINTS.get(team, C.TEAM_NEUTRAL))

# --- public API -----------------------------------------------------------------------------

## Spawns one encounter wave of generated ships on a ring around the player. Returns the vessels.
func spawn_wave(strength: int, team: int = C.TEAM_PIRATE) -> Array[Vessel]:
	var out: Array[Vessel] = []
	var s := clampi(strength, 1, max_strength)
	var player_pos := _player_pos()
	var tier := 1
	if s >= 10:
		tier = 3
	elif s >= 6:
		tier = 2
	# Composition: fighters, a gunship or two when strong enough, and drones.
	var plan: Array[String] = []
	var n_fighters := clampi(1 + (s + 1) / 2, 1, 5)
	var n_gunships := 0
	if s >= 3:
		n_gunships = clampi(1 + (s - 3) / 4, 1, 3)
	var n_drones := clampi(1 + (s - 1) / 3, 1, 4)
	for i in n_fighters:
		plan.append("fighter")
	for i in n_gunships:
		plan.append("gunship")
	for i in n_drones:
		plan.append("drone")
	# Shuffle the plan with the director rng.
	for i in range(plan.size() - 1, 0, -1):
		var j := _rng.randi_range(0, i)
		var tmp := plan[i]
		plan[i] = plan[j]
		plan[j] = tmp
	var base_angle := _pick_spawn_angle(player_pos)
	var spread := 0.10
	for i in plan.size():
		var role: String = plan[i]
		var seed_v := _next_seed()
		var budget := 2400 + s * 120 + tier * 200
		if role == "gunship":
			budget = 4900 + s * 150 + tier * 300
		elif role == "drone":
			budget = 1200 + s * 60 + tier * 100
		var design := ShipGenerator.generate(role, budget, seed_v, tier)
		# Each ship gets its own point on the ring, roughly grouped around base_angle.
		var pos := Vector2.ZERO
		var angle := base_angle
		for attempt in 8:
			var half := (float(i) - float(plan.size() - 1) * 0.5) * spread
			angle = base_angle + half + _rng.randf_range(-spread * 0.4, spread * 0.4)
			var radius := _rng.randf_range(ring_min, ring_max)
			pos = player_pos + Vector2(cos(angle), sin(angle)) * radius
			if _spot_clear(pos, 170.0):
				break
		var rot := (player_pos - pos).angle()
		var v := spawn_ship(design, pos, team, {
			"rot": rot,
			"brain": true,
			"skill": clampf(0.35 + _rng.randf_range(0.0, 0.35), 0.0, 1.0),
			"aggression": clampf(0.3 + _rng.randf_range(0.0, 0.45), 0.0, 1.0),
			"vel": Vector2.ZERO,
		})
		if v != null:
			out.append(v)
	_waves.append({"vessels": out, "strength": s, "team": team})
	waves_spawned += 1
	Ev.emit("wave_spawned", {"strength": s, "team": team, "vessels": out})
	return out

## The single spawn path: adds the vessel to the world, applies the team paint, sets it up and
## attaches an AIBrain unless the vessel is a derelict. `opts` may hold rot, derelict, brain,
## vel, skill, aggression, pacifist, waypoints.
func spawn_ship(design: ShipDesign, pos: Vector2, team: int, opts: Dictionary = {}) -> Vessel:
	if design == null:
		return null
	var world := _world()
	if world == null:
		return null
	var d: ShipDesign = design
	d.paint = team_paint(team)
	var rot := 0.0
	var rv: Variant = opts.get("rot", 0.0)
	if rv is float or rv is int:
		rot = float(rv)
	var vel := Vector2.ZERO
	var vv: Variant = opts.get("vel", Vector2.ZERO)
	if vv is Vector2:
		vel = vv
	var derelict := bool(opts.get("derelict", false))
	var v := Vessel.new()
	v.name = "Ship"
	_spawning_owned = true
	world.add_child(v)
	v.setup(d, {"team": team, "pos": pos, "rot": rot, "derelict": derelict, "vel": vel})
	_spawning_owned = false
	if not v.is_derelict:
		_stock_ammo(v)
	var pacifist := bool(opts.get("pacifist", false))
	if not v.is_derelict and bool(opts.get("brain", true)):
		var b := AIBrain.new()
		b.name = "Brain"
		b.vessel = v
		b.home = pos
		b.skill = clampf(float(opts.get("skill", 0.5)), 0.0, 1.0)
		b.aggression = clampf(float(opts.get("aggression", 0.5)), 0.0, 1.0)
		b.pacifist = pacifist
		var wps_v: Variant = opts.get("waypoints", null)
		if wps_v is Array:
			for wp_v: Variant in (wps_v as Array):
				if wp_v is Vector2:
					b.waypoints.append(wp_v as Vector2)
		v.add_child(b)
		v.brain = b
	if not v.is_derelict:
		if pacifist:
			_traders.append(v)
		elif team != C.TEAM_PLAYER:
			_owned.append(v)
	else:
		if team != C.TEAM_PLAYER:
			_owned.append(v)
	return v

## Gives a freshly spawned non-derelict ship a starting stock of every ammo type its weapons
## need, split evenly across the available cargo space (so AI ships are not spawned dry).
func _stock_ammo(v: Vessel) -> void:
	if v == null or v.design == null:
		return
	var ids: Array[String] = []
	for uid_v: Variant in v.design.parts:
		var p: Dictionary = v.design.parts[uid_v]
		var def: Dictionary = DB.parts.get(str(p.get("def", "")), {})
		if not def.has("weapon"):
			continue
		var wdef: Dictionary = DB.weapons.get(str(def.get("weapon", "")), {})
		var av: Variant = wdef.get("ammo", null)
		if av is String and str(av) != "" and not ids.has(str(av)):
			ids.append(str(av))
	if ids.is_empty():
		return
	var cap: int = int(v.stats.get("cargo_cap", 0.0))
	if cap <= 0:
		return
	var per: int = maxi(4, cap / ids.size())
	for id: String in ids:
		v.add_cargo(id, per)

## Number of waves that still have at least one living, non-derelict vessel.
func active_wave_count() -> int:
	var n := 0
	for w: Dictionary in _waves:
		if _wave_alive(w):
			n += 1
	return n

## Strength the next automatic wave would have (grows slowly with every spawned wave).
func next_wave_strength() -> int:
	return clampi(base_strength + int(floor(float(waves_spawned) / float(maxi(growth_every, 1)))), 1, max_strength)

## Removes every live hostile wave vessel and restarts the calm countdown (used on respawn so a
## dead player never wakes up in the middle of the fight that killed them).
func clear_waves() -> void:
	for v: Vessel in _owned:
		if is_instance_valid(v) and not v.is_queued_for_deletion():
			v.queue_free()
	_owned.clear()
	_waves.clear()
	wave_timer = first_wave_delay

# --- tick -----------------------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	var player_pos := _player_pos()
	_update_waves()
	_despawn_far(player_pos)
	_update_frags(delta, player_pos)
	if auto_waves:
		wave_timer -= delta
		if wave_timer <= 0.0:
			if not _has_alive_wave():
				var s := next_wave_strength()
				spawn_wave(s, C.TEAM_PIRATE)
				wave_timer = _rng.randf_range(min_interval, max_interval)
			else:
				# A wave is still alive: hold the timer and try again once it is cleared.
				wave_timer = 0.0
	_update_traders(delta, player_pos)

# --- waves / despawn ------------------------------------------------------------------------

func _wave_alive(w: Dictionary) -> bool:
	var vessels_v: Variant = w.get("vessels", [])
	if not (vessels_v is Array):
		return false
	for v_v: Variant in (vessels_v as Array):
		if not is_instance_valid(v_v):
			continue
		if not (v_v is Vessel):
			continue
		var v: Vessel = v_v
		if v.is_queued_for_deletion():
			continue
		if v.design != null and not v.is_derelict:
			return true
	return false

func _has_alive_wave() -> bool:
	for w: Dictionary in _waves:
		if _wave_alive(w):
			return true
	return false

func _update_waves() -> void:
	var i := _waves.size() - 1
	while i >= 0:
		var w: Dictionary = _waves[i]
		if not _wave_alive(w):
			var data := {"strength": int(w.get("strength", 0)), "team": int(w.get("team", C.TEAM_PIRATE))}
			_waves.remove_at(i)
			Ev.emit("wave_cleared", data)
		i -= 1

func _despawn_far(player_pos: Vector2) -> void:
	var i := _owned.size() - 1
	while i >= 0:
		var v: Vessel = _owned[i]
		if not is_instance_valid(v) or v.is_queued_for_deletion():
			_owned.remove_at(i)
			i -= 1
			continue
		if Targeting.center(v).distance_to(player_pos) > despawn_distance:
			v.queue_free()
			_owned.remove_at(i)
		i -= 1

# --- traders --------------------------------------------------------------------------------

func _update_traders(delta: float, player_pos: Vector2) -> void:
	if _trader_timer > 0.0:
		_trader_timer -= delta
	# Prune gone traders and recycle any that drifted far away.
	var i := _traders.size() - 1
	while i >= 0:
		var v: Vessel = _traders[i]
		if not is_instance_valid(v) or v.is_queued_for_deletion():
			_traders.remove_at(i)
		elif Targeting.center(v).distance_to(player_pos) > despawn_distance + 2000.0:
			v.queue_free()
			_traders.remove_at(i)
		i -= 1
	if not ambient_traders:
		return
	if _traders.size() >= trader_target or _trader_timer > 0.0:
		return
	_spawn_trader(player_pos)
	_trader_timer = _rng.randf_range(trader_respawn_min, trader_respawn_max)

func _spawn_trader(player_pos: Vector2) -> Vessel:
	var anchor := player_pos
	var world := _world()
	if world != null:
		var spv: Variant = (world as Object).get("spawn_point")
		if spv is Vector2:
			anchor = spv as Vector2
	var waypoints: Array[Vector2] = []
	var n_points := _rng.randi_range(3, 4)
	for p in n_points:
		var wpos := anchor + Vector2.ZERO
		for attempt in 6:
			var wa := _rng.randf_range(0.0, TAU)
			var wr := _rng.randf_range(1000.0, 3200.0)
			wpos = anchor + Vector2(cos(wa), sin(wa)) * wr
			if _spot_clear(wpos, 160.0):
				break
		waypoints.append(wpos)
	# Spawn on a ring around the player, preferably outside the view.
	var base_angle := _pick_spawn_angle(player_pos)
	var pos := player_pos + Vector2(cos(base_angle), sin(base_angle)) * _rng.randf_range(1800.0, 3000.0)
	for attempt in 8:
		if _spot_clear(pos, 160.0):
			break
		var ang := _rng.randf_range(0.0, TAU)
		pos = player_pos + Vector2(cos(ang), sin(ang)) * _rng.randf_range(1800.0, 3000.0)
	var seed_v := _next_seed()
	var design := ShipGenerator.generate("hauler", 4000 + _rng.randi_range(0, 900), seed_v, 1)
	var rot := (waypoints[0] - pos).angle()
	return spawn_ship(design, pos, C.TEAM_NEUTRAL, {
		"rot": rot,
		"brain": true,
		"pacifist": true,
		"skill": clampf(_rng.randf_range(0.2, 0.5), 0.0, 1.0),
		"aggression": 0.1,
		"waypoints": waypoints,
	})

# --- helpers --------------------------------------------------------------------------------

func _world() -> Node:
	var wv: Variant = Game.world
	if wv != null and is_instance_valid(wv) and wv is Node:
		return wv as Node
	var par := get_parent()
	if par != null and is_instance_valid(par):
		return par
	return null

func _player_pos() -> Vector2:
	if Game.player != null and is_instance_valid(Game.player):
		var pv: Variant = Game.player.get("vessel")
		if pv is Vessel and is_instance_valid(pv):
			return Targeting.center(pv as Vessel)
	var wv: Variant = Game.world
	if wv != null and is_instance_valid(wv):
		var spv: Variant = (wv as Object).get("spawn_point")
		if spv is Vector2:
			return spv as Vector2
	if Game.camera != null and is_instance_valid(Game.camera):
		return Game.camera.get_screen_center_position()
	return Vector2.ZERO

func _next_seed() -> int:
	_seed_counter = (_seed_counter * 1103515245 + 12345) & 0x7FFFFFFF
	return _seed_counter

func _view_half_extents() -> Vector2:
	if Game.camera == null or not is_instance_valid(Game.camera) or Game.world_viewport == null or not is_instance_valid(Game.world_viewport):
		return Vector2.ZERO
	var z: Vector2 = Game.camera.zoom
	if z.x <= 0.001 or z.y <= 0.001:
		return Vector2.ZERO
	var px: Vector2 = Game.world_viewport.get_visible_rect().size
	return px / (2.0 * z)

func _in_view(pos: Vector2) -> bool:
	var half := _view_half_extents()
	if half.length_squared() < 1.0:
		return false
	var c: Vector2 = Game.camera.get_screen_center_position()
	return absf(pos.x - c.x) < half.x + 100.0 and absf(pos.y - c.y) < half.y + 100.0

func _spot_clear(pos: Vector2, margin: float) -> bool:
	var world := _world()
	if world == null:
		return true
	var list_v: Variant = (world as Object).get("asteroids")
	if not (list_v is Array):
		return true
	for a_v: Variant in (list_v as Array):
		if not is_instance_valid(a_v):
			continue
		if not (a_v is Node2D):
			continue
		var a: Node2D = a_v
		var rv: Variant = a.get("radius")
		var ar := float(rv) if (rv is float or rv is int) else 80.0
		if pos.distance_to(a.global_position) < ar + margin:
			return false
	return true

## Picks a ring angle whose point is outside the camera view and clear of asteroids when possible.
func _pick_spawn_angle(player_pos: Vector2) -> float:
	var best := _rng.randf_range(0.0, TAU)
	var best_score := -1
	for attempt in 18:
		var ang := _rng.randf_range(0.0, TAU)
		var pos := player_pos + Vector2(cos(ang), sin(ang)) * _rng.randf_range(ring_min, ring_max)
		var score := 0
		if not _in_view(pos):
			score += 2
		if _spot_clear(pos, 170.0):
			score += 2
		if score > best_score:
			best_score = score
			best = ang
		if score == 4:
			break
	return best
