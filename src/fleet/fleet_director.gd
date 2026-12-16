class_name FleetDirector
extends Node
## Spawns hostile fleets (carrier + escorts + drones) around the player in arena and galaxy mode,
## paces automatic waves, launches replacement drones, sends hostile boarding parties aboard the
## player's vessel when it is slow/disabled/close, and despawns fleets that drift far away or whose
## carrier has been dead long enough so vessel/node counts stay bounded.
##
## Events: "enemy_fleet_spawned" {fleet, team, tier, carrier},
##         "enemy_fleet_cleared" {id, team},
##         "boarding_party_spawned" {vessel, team, characters, fleet}.

const CREW_KINDS: Dictionary = {
	C.TEAM_PLAYER: "player",
	C.TEAM_PIRATE: "pirate",
	C.TEAM_MERIDIAN: "meridian",
	C.TEAM_VAEL: "vael",
	C.TEAM_KORRUN: "korrun",
	C.TEAM_SWARM: "swarm",
	C.TEAM_NEUTRAL: "civilian",
}
const MAX_PARTY_AGE := 150.0
const MAX_LAUNCHED_DRONES := 8

var auto_waves: bool = true
var enabled: bool = true
var first_wave_delay: float = 55.0
var min_interval: float = 80.0
var max_interval: float = 120.0
var max_fleets: int = 1
var escorts_min: int = 2
var escorts_max: int = 4
var drones_target: int = 3
var max_drones_spawned: int = 6
var ring_min: float = 2200.0
var ring_max: float = 2800.0
var spawn_clear_px: float = 170.0
var despawn_distance: float = 8000.0
var leader_dead_timeout: float = 25.0
var drone_launch_interval: float = 22.0
var drone_launch_range: float = 3200.0
var board_range: float = 560.0
var board_cooldown: float = 24.0
var board_party_size: int = 2
var board_max_total: int = 6
var board_slow_speed: float = 70.0
var board_hull_frac: float = 0.55

var wave_timer: float = 55.0
var waves_spawned: int = 0
var fleets: Array[Dictionary] = []

var _rng: RandomNumberGenerator = RandomNumberGenerator.new()
var _seed_counter: int = 1
var _next_fleet_id: int = 1
var _tuning: Dictionary = {}
var _spawned_vessels: Array[int] = []

func _init() -> void:
	_tuning = FleetData.enemy_tuning()
	enabled = bool(_tuning.get("enabled", true))
	first_wave_delay = float(_tuning.get("first_wave_delay", 55.0))
	min_interval = float(_tuning.get("min_interval", 80.0))
	max_interval = float(_tuning.get("max_interval", 120.0))
	max_fleets = maxi(1, int(_tuning.get("max_fleets", 1)))
	escorts_min = clampi(int(_tuning.get("escorts_min", 2)), 0, 6)
	escorts_max = clampi(int(_tuning.get("escorts_max", 4)), escorts_min, 6)
	drones_target = clampi(int(_tuning.get("drones", 3)), 0, 4)
	max_drones_spawned = maxi(drones_target, int(_tuning.get("max_drones_spawned", 6)))
	ring_min = float(_tuning.get("ring_min", 2200.0))
	ring_max = maxf(ring_min + 100.0, float(_tuning.get("ring_max", 2800.0)))
	spawn_clear_px = float(_tuning.get("spawn_clear_px", 170.0))
	despawn_distance = maxf(1500.0, float(_tuning.get("despawn_distance", 8000.0)))
	leader_dead_timeout = maxf(1.0, float(_tuning.get("leader_dead_timeout", 25.0)))
	drone_launch_interval = maxf(1.0, float(_tuning.get("drone_launch_interval", 22.0)))
	drone_launch_range = maxf(500.0, float(_tuning.get("drone_launch_range", 3200.0)))
	board_range = maxf(100.0, float(_tuning.get("board_range", 560.0)))
	board_cooldown = maxf(1.0, float(_tuning.get("board_cooldown", 24.0)))
	board_party_size = clampi(int(_tuning.get("board_party_size", 2)), 1, 4)
	board_max_total = clampi(int(_tuning.get("board_max_total", 6)), board_party_size, 12)
	board_slow_speed = maxf(0.0, float(_tuning.get("board_slow_speed", 70.0)))
	board_hull_frac = clampf(float(_tuning.get("board_hull_frac", 0.55)), 0.05, 1.0)

func _ready() -> void:
	_rng.randomize()
	_seed_counter = _rng.randi_range(1, 0x3FFFFFFF)
	wave_timer = first_wave_delay

func _next_seed() -> int:
	_seed_counter = (_seed_counter * 1103515245 + 12345) & 0x7FFFFFFF
	return _seed_counter

func _budget_for(tier: int, key: String, fallback: int) -> int:
	var tb_v: Variant = _tuning.get("tier_budgets", {})
	if tb_v is Dictionary:
		var tier_v: Variant = (tb_v as Dictionary).get(str(clampi(tier, 1, 3)), null)
		if tier_v is Dictionary:
			var bv: Variant = (tier_v as Dictionary).get(key, null)
			if bv is int or bv is float:
				return maxi(0, int(bv))
	return fallback

# =============================================================================================
# Public API
# =============================================================================================

func active_fleet_count() -> int:
	var n := 0
	for fleet: Dictionary in fleets:
		if bool(fleet.get("_dead", false)):
			continue
		var team: int = int(fleet.get("team", C.TEAM_PIRATE))
		var vs_v: Variant = fleet.get("vessels", [])
		if vs_v is Array:
			for v_v: Variant in (vs_v as Array):
				if is_instance_valid(v_v) and v_v is Vessel:
					var v: Vessel = v_v as Vessel
					if not v.is_queued_for_deletion() and v.team == team and not v.is_derelict and v.design != null:
						n += 1
						break
	return n

## Spawns a hostile fleet around the player: a carrier (with hangar + drone bay), escorts, and
## drones. Returns the fleet dictionary (see the file header and `fleet_summary`).
func spawn_fleet(tier: int = 1, team: int = C.TEAM_PIRATE) -> Dictionary:
	if not enabled:
		return {}
	var world := _world()
	if world == null:
		return {}
	var t: int = clampi(tier, 1, 3)
	var player_pos: Vector2 = _player_pos()
	var base_angle: float = _pick_spawn_angle(player_pos)
	var carrier_pos: Vector2 = player_pos + Vector2(cos(base_angle), sin(base_angle)) * _rng.randf_range(ring_min, ring_max)
	for attempt in 10:
		if _spot_clear(carrier_pos, 360.0):
			break
		var ang: float = _rng.randf_range(0.0, TAU)
		carrier_pos = player_pos + Vector2(cos(ang), sin(ang)) * _rng.randf_range(ring_min, ring_max)
	var carrier_rot: float = (player_pos - carrier_pos).angle()
	var carrier_budget: int = _budget_for(t, "carrier", 14500 + t * 1500)
	var carrier_seed: int = _next_seed()
	var carrier_tier: int = maxi(t, 2)
	var carrier_design: ShipDesign = ShipGenerator.generate("carrier", carrier_budget, carrier_seed, carrier_tier)
	if carrier_design == null or not _has_carrier_facilities(carrier_design):
		carrier_design = ExampleDesigns.mothership()
		carrier_design.name = "Pirate Carrier"
		carrier_design.set_meta("role", "carrier")
		carrier_design.set_meta("tier", carrier_tier)
		carrier_design.set_meta("seed", carrier_seed)
	var fleet := {
		"id": _next_fleet_id,
		"team": team,
		"tier": t,
		"carrier": null,
		"escorts": [],
		"drones": [],
		"vessels": [],
		"age": 0.0,
		"leader_dead": 0.0,
		"board_cd": 1.0,
		"board_parties": [],
		"state": "approach",
		"drones_spawned": 0,
		"drone_timer": drone_launch_interval,
		"seed": carrier_seed,
		"_dead": false,
	}
	_next_fleet_id += 1
	var carrier := _spawn_fleet_ship(carrier_design, carrier_pos, carrier_rot, team, "carrier", null, 0)
	if carrier == null:
		return {}
	fleet["carrier"] = carrier
	(fleet["vessels"] as Array).append(carrier)
	var carrier_radius: float = maxf(Targeting.radius(carrier), 120.0)
	var dir_to_player: Vector2 = (player_pos - carrier_pos).normalized()
	if dir_to_player.length_squared() < 0.5:
		dir_to_player = Vector2.RIGHT.rotated(carrier_rot)
	var perp: Vector2 = Vector2(-dir_to_player.y, dir_to_player.x)
	# --- escorts, spread behind and to the flanks of the carrier ---
	var n_escorts: int = _rng.randi_range(escorts_min, escorts_max)
	for i in n_escorts:
		var is_gunship: bool = (i % 2 == 0)
		var role_key: String = "escort_gunship" if is_gunship else "escort_fighter"
		var esc_budget: int = _budget_for(t, role_key, 4600 if is_gunship else 2800)
		var esc_design: ShipDesign = ShipGenerator.generate("gunship" if is_gunship else "fighter", esc_budget, _next_seed(), t)
		if esc_design == null:
			continue
		var side: float = 1.0 if (i & 1) == 0 else -1.0
		var rank: int = i >> 1
		var esc_pos: Vector2 = carrier_pos - dir_to_player * (carrier_radius + 150.0 + 110.0 * float(rank)) + perp * side * (140.0 + 70.0 * float(rank))
		esc_pos = _clear_near(esc_pos, 130.0)
		var esc_rot: float = (player_pos - esc_pos).angle()
		var esc_v := _spawn_fleet_ship(esc_design, esc_pos, esc_rot, team, "escort", carrier, i)
		if esc_v != null:
			(fleet["escorts"] as Array).append(esc_v)
			(fleet["vessels"] as Array).append(esc_v)
	# --- initial drone screen ---
	var want_drones: int = mini(drones_target, _drone_slots_of_design(carrier_design))
	for di in want_drones:
		var dd: ShipDesign = ShipGenerator.generate("drone", _budget_for(t, "drone", 1200 + t * 150), _next_seed(), t)
		if dd == null:
			continue
		var d_off_ang: float = (-0.55 + 1.1 * (float(di) / maxf(float(maxi(want_drones - 1, 1)), 1.0)))
		var d_pos: Vector2 = carrier_pos + dir_to_player.rotated(d_off_ang) * (carrier_radius + 130.0 + 45.0 * float(di % 2))
		d_pos = _clear_near(d_pos, 60.0)
		var dv := _spawn_fleet_ship(dd, d_pos, dir_to_player.angle(), team, "drone", carrier, di)
		if dv != null:
			(fleet["drones"] as Array).append(dv)
			(fleet["vessels"] as Array).append(dv)
			fleet["drones_spawned"] = int(fleet.get("drones_spawned", 0)) + 1
	fleets.append(fleet)
	waves_spawned += 1
	Ev.emit("enemy_fleet_spawned", {"fleet": fleet, "team": team, "tier": t, "carrier": carrier})
	return fleet

## Launches up to `count` replacement drones from the fleet carrier (bounded by the carrier's drone
## slot capacity and the fleet's lifetime drone cap).
func launch_fleet_drones(fleet: Dictionary, count: int = 1) -> Array[Vessel]:
	var out: Array[Vessel] = []
	if fleet.is_empty() or bool(fleet.get("_dead", false)):
		return out
	var carrier_v: Variant = fleet.get("carrier", null)
	if not is_instance_valid(carrier_v) or not (carrier_v is Vessel):
		return out
	var carrier: Vessel = carrier_v as Vessel
	if carrier.is_queued_for_deletion() or carrier.is_derelict or carrier.design == null:
		return out
	var team: int = int(fleet.get("team", C.TEAM_PIRATE))
	if carrier.team != team:
		return out
	var t: int = int(fleet.get("tier", 1))
	var drones: Array = fleet.get("drones", [])
	# Prune dead drones before counting active slots.
	var alive := 0
	for i in range(drones.size() - 1, -1, -1):
		var dv0: Variant = drones[i]
		if not is_instance_valid(dv0) or not (dv0 is Vessel) or (dv0 as Vessel).is_queued_for_deletion() or (dv0 as Vessel).team != team:
			drones.remove_at(i)
		else:
			alive += 1
	var slots: int = _drone_slots_of_design(carrier.design)
	var spawned: int = int(fleet.get("drones_spawned", 0))
	var cap: int = mini(max_drones_spawned, MAX_LAUNCHED_DRONES)
	var n: int = clampi(count, 0, 4)
	var dir_to_player: Vector2 = (_player_pos() - Targeting.center(carrier)).normalized()
	if dir_to_player.length_squared() < 0.5:
		dir_to_player = Vector2.RIGHT.rotated(carrier.global_rotation)
	var carrier_radius: float = maxf(Targeting.radius(carrier), 120.0)
	for i in n:
		if spawned >= cap or alive >= slots:
			break
		var dd: ShipDesign = ShipGenerator.generate("drone", _budget_for(t, "drone", 1200 + t * 150), _next_seed(), t)
		if dd == null:
			break
		var ang_off: float = _rng.randf_range(-0.8, 0.8)
		var d_pos: Vector2 = Targeting.center(carrier) + dir_to_player.rotated(ang_off) * (carrier_radius + 110.0 + 35.0 * float(i))
		d_pos = _clear_near(d_pos, 55.0)
		var v := _spawn_fleet_ship(dd, d_pos, dir_to_player.angle(), team, "drone", carrier, alive + i)
		if v == null:
			break
		drones.append(v)
		var vessels_v: Variant = fleet.get("vessels", null)
		if vessels_v is Array:
			(vessels_v as Array).append(v)
		fleet["drones"] = drones
		spawned += 1
		alive += 1
		out.append(v)
	fleet["drones_spawned"] = spawned
	if not out.is_empty():
		Ev.emit("enemy_drones_launched", {"fleet": fleet, "drones": out, "carrier": carrier})
	return out

func _crew_kind_for(team: int) -> String:
	return str(CREW_KINDS.get(team, "pirate"))

## Spawns hostile crew inside `target`'s interior (walkable points in its rooms) with CrewBrain AI.
## When `fleet` is non-empty the characters are tracked on the fleet and freed when it despawns.
func spawn_boarding_party(target: Vessel, team: int = C.TEAM_PIRATE, count: int = 2, fleet: Dictionary = {}) -> Array[Character]:
	var out: Array[Character] = []
	if target == null or not is_instance_valid(target) or target.is_queued_for_deletion() or target.design == null:
		return out
	if team == C.TEAM_PLAYER:
		return out
	if target.kind == "station" or Inventory.is_station(target):
		return out
	var inter: ShipInterior = target.get_interior()
	if inter == null or inter.rooms.is_empty():
		return out
	var n: int = clampi(count, 1, 8)
	var chars: Array = []
	var kind: String = _crew_kind_for(team)
	for i in n:
		var pos: Vector2 = _random_walk_point(inter, chars)
		if not is_finite(pos.x) or not is_finite(pos.y):
			break
		var c := Character.new()
		c.name = "Boarder"
		c.setup(kind, team, target, pos)
		c.alive_crew = true
		var smg: bool = _rng.randf() < 0.45
		c.weapon = "smg" if smg else "pistol"
		if smg:
			c.ammo["smg"] = maxi(int(c.ammo.get("smg", 0)), 90)
		c.face_local(_rng.randf_range(-PI, PI))
		var b := CrewBrain.new()
		b.name = "CrewBrain"
		b.character = c
		b.skill = 0.55
		b.is_guard = false
		b.is_pilot = false
		b.is_pacifist = false
		c.add_child(b)
		out.append(c)
		chars.append(c)
	if not out.is_empty():
		if not fleet.is_empty():
			var parties: Array = []
			var pv: Variant = fleet.get("board_parties", null)
			if pv is Array:
				parties = pv as Array
			fleet["board_parties"] = parties
			parties.append({"vessel": target, "chars": chars, "age": 0.0})
		Ev.emit("boarding_party_spawned", {"vessel": target, "team": team, "characters": out, "fleet": fleet})
	return out

## Conditions checked before a fleet boards: a fleet vessel is close, the target is slow /
## frozen / disabled / badly damaged, and the target has a walkable interior with room for more
## hostile boarders.
func can_board(fleet: Dictionary, target: Vessel) -> bool:
	if fleet.is_empty() or target == null or not is_instance_valid(target) or target.is_queued_for_deletion() or target.design == null:
		return false
	if target.team != C.TEAM_PLAYER or target.kind == "station" or Inventory.is_station(target):
		return false
	if target.kind == "drone" or target.design.kind == "drone":
		return false
	if not target.is_inside_tree():
		return false
	var team: int = int(fleet.get("team", C.TEAM_PIRATE))
	var near: bool = false
	var tcenter: Vector2 = Targeting.center(target)
	var lists: Array = [fleet.get("escorts", []), fleet.get("drones", [])]
	var carrier_v: Variant = fleet.get("carrier", null)
	if is_instance_valid(carrier_v) and carrier_v is Vessel:
		if (carrier_v as Vessel).team == team and not (carrier_v as Vessel).is_queued_for_deletion():
			if Targeting.center(carrier_v as Vessel).distance_to(tcenter) <= board_range:
				near = true
	for list_v: Variant in lists:
		if not (list_v is Array):
			continue
		for v_v: Variant in (list_v as Array):
			if not is_instance_valid(v_v) or not (v_v is Vessel):
				continue
			var v: Vessel = v_v as Vessel
			if v.is_queued_for_deletion() or v.team != team:
				continue
			if Targeting.center(v).distance_to(tcenter) <= board_range:
				near = true
				break
		if near:
			break
	if not near:
		return false
	var slow_or_disabled: bool = target.linear_velocity.length() < board_slow_speed
	if not slow_or_disabled:
		slow_or_disabled = target.freeze or target.is_derelict or target.power_ratio < 0.15
	if not slow_or_disabled:
		var mx := 0.0
		var cur := 0.0
		for uid_v: Variant in target.design.parts.keys():
			var uid: int = int(uid_v)
			mx += target.part_hp_max(uid)
			cur += maxf(target.part_hp(uid), 0.0)
		if mx > 0.0 and cur / mx < board_hull_frac:
			slow_or_disabled = true
	if not slow_or_disabled:
		return false
	var inter: ShipInterior = target.get_interior()
	if inter == null or inter.rooms.is_empty():
		return false
	if _hostile_aboard_count(target, team) >= board_max_total:
		return false
	return true

## Full boarding attempt: spawns a party when `can_board` passes and the fleet's cooldown is ready.
func try_boarding(fleet: Dictionary, target: Vessel) -> bool:
	if fleet.is_empty() or bool(fleet.get("_dead", false)):
		return false
	if float(fleet.get("board_cd", 0.0)) > 0.0:
		return false
	if not can_board(fleet, target):
		return false
	var alive := _hostile_aboard_count(target, int(fleet.get("team", C.TEAM_PIRATE)))
	var n: int = clampi(board_party_size, 1, maxi(1, board_max_total - alive))
	var chars: Array[Character] = spawn_boarding_party(target, int(fleet.get("team", C.TEAM_PIRATE)), n, fleet)
	if chars.is_empty():
		return false
	fleet["board_cd"] = board_cooldown
	fleet["state"] = "boarding"
	Ev.emit("boarding_started", {"vessel": target, "team": int(fleet.get("team", C.TEAM_PIRATE)), "count": chars.size(), "fleet": fleet})
	Ev.toast("Hostile boarding party aboard!", "bad")
	return true

## Test / scenario helper: forces a boarding party aboard `target` immediately, bypassing distance,
## speed and cooldown checks (still respects the hostile occupancy cap).
func force_board(fleet: Dictionary, target: Vessel, count: int = 2) -> Array[Character]:
	var team: int = int(fleet.get("team", C.TEAM_PIRATE)) if not fleet.is_empty() else C.TEAM_PIRATE
	var alive := _hostile_aboard_count(target, team)
	var room: int = maxi(0, board_max_total - alive)
	var n: int = mini(count, room)
	if n <= 0:
		return []
	return spawn_boarding_party(target, team, n, fleet)

## Short summary for tactical map / HUD panels.
func fleet_summary(fleet: Dictionary) -> Dictionary:
	var team: int = int(fleet.get("team", C.TEAM_PIRATE))
	var carrier_v: Variant = fleet.get("carrier", null)
	var carrier: Vessel = carrier_v as Vessel if (is_instance_valid(carrier_v) and carrier_v is Vessel) else null
	var esc := 0
	for e_v: Variant in (fleet.get("escorts", []) as Array):
		if is_instance_valid(e_v) and e_v is Vessel and not (e_v as Vessel).is_queued_for_deletion() and (e_v as Vessel).team == team:
			esc += 1
	var dr := 0
	for d_v: Variant in (fleet.get("drones", []) as Array):
		if is_instance_valid(d_v) and d_v is Vessel and not (d_v as Vessel).is_queued_for_deletion() and (d_v as Vessel).team == team:
			dr += 1
	var hr := 0.0
	if carrier != null and carrier.design != null and not carrier.is_derelict:
		var mx := 0.0
		var cur := 0.0
		for uid_v: Variant in carrier.design.parts.keys():
			var uid: int = int(uid_v)
			mx += carrier.part_hp_max(uid)
			cur += maxf(carrier.part_hp(uid), 0.0)
		if mx > 0.0:
			hr = clampf(cur / mx, 0.0, 1.0)
	return {
		"id": int(fleet.get("id", 0)),
		"team": team,
		"state": str(fleet.get("state", "approach")),
		"carrier": carrier,
		"carrier_name": str(carrier.design.name) if (carrier != null and carrier.design != null and not carrier.is_derelict) else "",
		"carrier_hull": hr,
		"escorts": esc,
		"drones": dr,
		"tier": int(fleet.get("tier", 1)),
	}

## Frees every vessel and boarder belonging to `fleet` and removes it. Claimed vessels (now on the
## player's team) are left alone.
func despawn_fleet(fleet: Dictionary) -> void:
	if fleet.is_empty():
		return
	if bool(fleet.get("_dead", false)) and not fleets.has(fleet):
		return
	fleet["_dead"] = true
	var team: int = int(fleet.get("team", C.TEAM_PIRATE))
	var to_free: Array[Vessel] = []
	var seen: Dictionary = {}
	var add_v := func(v_v: Variant) -> void:
		if is_instance_valid(v_v) and v_v is Vessel and not (v_v as Vessel).is_queued_for_deletion():
			var v: Vessel = v_v as Vessel
			var vid: int = v.get_instance_id()
			if not seen.has(vid) and v.team == team:
				seen[vid] = true
				to_free.append(v)
	var cv: Variant = fleet.get("carrier", null)
	add_v.call(cv)
	for list_key: String in ["escorts", "drones", "vessels"]:
		var lv: Variant = fleet.get(list_key, [])
		if lv is Array:
			for v_v2: Variant in (lv as Array):
				add_v.call(v_v2)
	for v2 in to_free:
		if is_instance_valid(v2) and not v2.is_queued_for_deletion():
			v2.queue_free()
	var parties_v: Variant = fleet.get("board_parties", [])
	if parties_v is Array:
		for party_v: Variant in (parties_v as Array):
			if not (party_v is Dictionary):
				continue
			var chars_v: Variant = (party_v as Dictionary).get("chars", [])
			if chars_v is Array:
				for c_v: Variant in (chars_v as Array):
					if is_instance_valid(c_v) and c_v is Character and not (c_v as Character).is_queued_for_deletion():
						(c_v as Character).queue_free()
		(parties_v as Array).clear()
	fleet["carrier"] = null
	fleet["escorts"] = []
	fleet["drones"] = []
	fleet["vessels"] = []
	fleets.erase(fleet)
	for i in range(_spawned_vessels.size() - 1, -1, -1):
		var sid: int = _spawned_vessels[i]
		if not is_instance_id_valid(sid):
			_spawned_vessels.remove_at(i)
	Ev.emit("enemy_fleet_cleared", {"id": int(fleet.get("id", 0)), "team": team})

## Clears every fleet (new game / system change).
func reset() -> void:
	var copy: Array = fleets.duplicate()
	fleets.clear()
	for f_v: Variant in copy:
		if f_v is Dictionary:
			despawn_fleet(f_v as Dictionary)
	fleets.clear()
	waves_spawned = 0
	wave_timer = first_wave_delay
	_spawned_vessels.clear()

# =============================================================================================
# Tick
# =============================================================================================

func _physics_process(delta: float) -> void:
	if not enabled:
		return
	var player_pos: Vector2 = _player_pos()
	# Iterate backwards so a despawn that removes the current entry keeps indices valid.
	for i in range(fleets.size() - 1, -1, -1):
		var fleet: Dictionary = fleets[i]
		_tick_fleet(fleet, delta, player_pos)
		if bool(fleet.get("_dead", false)):
			despawn_fleet(fleet)
	if auto_waves:
		wave_timer -= delta
		if wave_timer <= 0.0:
			if fleets.is_empty():
				var tier: int = clampi(1 + waves_spawned / 2, 1, 3)
				if not spawn_fleet(tier, C.TEAM_PIRATE).is_empty():
					wave_timer = _rng.randf_range(min_interval, max_interval)
				else:
					wave_timer = maxf(min_interval * 0.5, 5.0)
			else:
				wave_timer = 0.0
	_prune_spawn_ledger()

func _prune_spawn_ledger() -> void:
	if _spawned_vessels.size() > 64:
		var keep: Array[int] = []
		for i in range(_spawned_vessels.size() - 1, -1, -1):
			if is_instance_id_valid(_spawned_vessels[i]) and keep.size() < 64:
				keep.append(_spawned_vessels[i])
		_spawned_vessels = keep

func _tick_fleet(fleet: Dictionary, delta: float, player_pos: Vector2) -> void:
	var team: int = int(fleet.get("team", C.TEAM_PIRATE))
	fleet["age"] = float(fleet.get("age", 0.0)) + delta
	var carrier_v: Variant = fleet.get("carrier", null)
	var carrier: Vessel = null
	if is_instance_valid(carrier_v) and carrier_v is Vessel:
		var cv_ves: Vessel = carrier_v as Vessel
		if not cv_ves.is_queued_for_deletion() and cv_ves.team == team:
			carrier = cv_ves
	if carrier == null:
		fleet["carrier"] = null
	# Prune lists: freed / claimed vessels are dropped (claimed vessels are not freed here).
	for key: String in ["escorts", "drones"]:
		var arr_v: Variant = fleet.get(key, [])
		if not (arr_v is Array):
			arr_v = []
			fleet[key] = arr_v
		var arr: Array = arr_v as Array
		for i in range(arr.size() - 1, -1, -1):
			var v_v: Variant = arr[i]
			if is_instance_valid(v_v) and v_v is Vessel:
				var v: Vessel = v_v as Vessel
				if v.is_queued_for_deletion() or v.team != team:
					arr.remove_at(i)
					continue
				if Targeting.center(v).distance_to(player_pos) > despawn_distance + 1200.0:
					arr.remove_at(i)
					v.queue_free()
					continue
			else:
				arr.remove_at(i)
	var escorts: Array = fleet.get("escorts", []) as Array
	var drones: Array = fleet.get("drones", []) as Array
	var alive_list: Array = []
	if carrier != null:
		alive_list.append(carrier)
	for e_v: Variant in escorts:
		alive_list.append(e_v)
	for d_v: Variant in drones:
		alive_list.append(d_v)
	fleet["vessels"] = alive_list
	# prune boarding parties
	var parties_v: Variant = fleet.get("board_parties", [])
	if parties_v is Array:
		var parties: Array = parties_v as Array
		for i in range(parties.size() - 1, -1, -1):
			var party_v: Variant = parties[i]
			if not (party_v is Dictionary):
				parties.remove_at(i)
				continue
			var party: Dictionary = party_v as Dictionary
			var chars_v: Variant = party.get("chars", [])
			var chars: Array = chars_v as Array if chars_v is Array else []
			for j in range(chars.size() - 1, -1, -1):
				var c_v: Variant = chars[j]
				if not is_instance_valid(c_v) or not (c_v is Character) or (c_v as Character).is_queued_for_deletion():
					chars.remove_at(j)
			party["chars"] = chars
			party["age"] = float(party.get("age", 0.0)) + delta
			if chars.is_empty():
				parties.remove_at(i)
				continue
			if float(party["age"]) >= MAX_PARTY_AGE:
				for c_v2: Variant in chars:
					if is_instance_valid(c_v2) and c_v2 is Character and not (c_v2 as Character).is_queued_for_deletion():
						(c_v2 as Character).queue_free()
				parties.remove_at(i)
		fleet["board_parties"] = parties
	# carrier dead / claimed handling
	if carrier == null or carrier.is_derelict:
		fleet["leader_dead"] = float(fleet.get("leader_dead", 0.0)) + delta
		if carrier == null and escorts.is_empty() and drones.is_empty():
			fleet["_dead"] = true
			return
		if float(fleet.get("leader_dead", 0.0)) >= leader_dead_timeout:
			fleet["_dead"] = true
			return
	else:
		fleet["leader_dead"] = 0.0
		if Targeting.center(carrier).distance_to(player_pos) > despawn_distance:
			fleet["_dead"] = true
			return
	# boarding attempts
	var cd: float = float(fleet.get("board_cd", 0.0)) - delta
	fleet["board_cd"] = maxf(cd, 0.0)
	if cd <= 0.0:
		var target: Vessel = _player_vessel()
		if target != null and can_board(fleet, target):
			try_boarding(fleet, target)
	# replacement drone launches when the fight is close
	if carrier != null and not carrier.is_derelict and carrier.team == team:
		var dt: float = float(fleet.get("drone_timer", drone_launch_interval)) - delta
		fleet["drone_timer"] = dt
		if dt <= 0.0:
			var pdist: float = Targeting.center(carrier).distance_to(player_pos)
			var live_drones := 0
			for d_v2: Variant in drones:
				if is_instance_valid(d_v2) and d_v2 is Vessel and not (d_v2 as Vessel).is_queued_for_deletion() and (d_v2 as Vessel).team == team:
					live_drones += 1
			if pdist <= drone_launch_range and live_drones < drones_target and int(fleet.get("drones_spawned", 0)) < max_drones_spawned:
				if not launch_fleet_drones(fleet, 1).is_empty():
					drones = fleet.get("drones", []) as Array
					fleet["drone_timer"] = drone_launch_interval
				else:
					fleet["drone_timer"] = 5.0
			else:
				fleet["drone_timer"] = 5.0
	# state label
	var nearest_d := INF
	for v_v2: Variant in alive_list:
		if is_instance_valid(v_v2) and v_v2 is Vessel:
			var dd: float = Targeting.center(v_v2 as Vessel).distance_to(player_pos)
			if dd < nearest_d:
				nearest_d = dd
	var any_party := false
	var parties_v2: Variant = fleet.get("board_parties", [])
	if parties_v2 is Array:
		for p_v: Variant in (parties_v2 as Array):
			if p_v is Dictionary and not ((p_v as Dictionary).get("chars", []) as Array).is_empty():
				any_party = true
				break
	if any_party:
		fleet["state"] = "boarding"
	elif carrier == null:
		fleet["state"] = "dispersed"
	elif nearest_d < 1800.0:
		fleet["state"] = "engaged"
	else:
		fleet["state"] = "approach"

func _hostile_aboard_count(vessel: Vessel, team: int) -> int:
	if vessel == null or not is_instance_valid(vessel) or vessel.design == null:
		return 0
	var iv: Variant = vessel.get("_interior")
	if iv == null or not is_instance_valid(iv) or not (iv is Object):
		return 0
	var ov: Variant = (iv as Object).get("occupants")
	if not (ov is Array):
		return 0
	var n := 0
	for o_v: Variant in (ov as Array):
		if not is_instance_valid(o_v) or not (o_v is Character):
			continue
		var c: Character = o_v as Character
		if not c.alive or c.vessel != vessel or c.is_player:
			continue
		if C.hostile(vessel.team, c.team) or c.team == team:
			n += 1
	return n

# =============================================================================================
# Spawning helpers
# =============================================================================================

func _has_carrier_facilities(d: ShipDesign) -> bool:
	if d == null:
		return false
	var has_bay := false
	var has_hangar := false
	for uid_v: Variant in d.parts:
		var p: Dictionary = d.parts[uid_v]
		var def_id: String = str(p.get("def", ""))
		if def_id == "drone_bay":
			has_bay = true
		elif def_id == "hangar":
			has_hangar = true
	return has_bay and has_hangar

func _drone_slots_of_design(d: ShipDesign) -> int:
	if d == null:
		return 0
	var n := 0
	for uid_v: Variant in d.parts:
		var p: Dictionary = d.parts[uid_v]
		var def: Dictionary = DB.parts.get(str(p.get("def", "")), {})
		var dv: Variant = def.get("drones", 0)
		if dv is int or dv is float:
			n += int(dv)
	return n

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
		if (av is String or av is StringName) and str(av) != "" and not ids.has(str(av)):
			ids.append(str(av))
	if ids.is_empty():
		return
	var cap: int = int(v.stats.get("cargo_cap", 0.0))
	if cap <= 0:
		return
	var per: int = maxi(4, cap / ids.size())
	for id: String in ids:
		v.add_cargo(id, per)

func _spawn_fleet_ship(design: ShipDesign, pos: Vector2, rot: float, team: int, role: String, leader: Vessel, formation_index: int = 0) -> Vessel:
	if design == null:
		return null
	var world := _world()
	if world == null:
		return null
	design.paint = AIDirector.team_paint(team)
	var v := Vessel.new()
	v.name = role.capitalize()
	world.add_child(v)
	v.setup(design, {"team": team, "pos": pos, "rot": rot, "vel": Vector2.ZERO})
	_stock_ammo(v)
	var ai := EnemyFleetAI.new()
	ai.name = "FleetAI"
	ai.vessel = v
	ai.role = role
	ai.leader = leader
	ai.director = self
	ai.team = team
	ai.formation_index = formation_index
	v.add_child(ai)
	v.brain = ai
	_spawned_vessels.append(v.get_instance_id())
	return v

# =============================================================================================
# Helpers
# =============================================================================================

func _world() -> Node:
	var wv: Variant = Game.world
	if wv != null and is_instance_valid(wv) and wv is Node:
		return wv as Node
	var par: Node = get_parent()
	if par != null and is_instance_valid(par):
		return par
	return null

func _player_vessel() -> Vessel:
	if Game.player != null and is_instance_valid(Game.player):
		var pv: Variant = Game.player.get("vessel")
		if is_instance_valid(pv) and pv is Vessel and not (pv as Vessel).is_queued_for_deletion() and (pv as Vessel).design != null:
			return pv as Vessel
	return null

func _player_pos() -> Vector2:
	var pv := _player_vessel()
	if pv != null:
		return Targeting.center(pv)
	var wv: Variant = Game.world
	if wv != null and is_instance_valid(wv):
		var spv: Variant = (wv as Object).get("spawn_point")
		if spv is Vector2:
			return spv as Vector2
	if Game.camera != null and is_instance_valid(Game.camera):
		var cc: Variant = Game.camera.call("get_screen_center_position") if Game.camera.has_method("get_screen_center_position") else Vector2.ZERO
		if cc is Vector2:
			return cc as Vector2
	return Vector2.ZERO

func _random_walk_point(inter: ShipInterior, avoid_chars: Array) -> Vector2:
	if inter == null or inter.rooms.is_empty():
		return Vector2.INF
	var ids: Array = inter.rooms.keys()
	for attempt in 32:
		var rid: int = int(ids[_rng.randi_range(0, ids.size() - 1)])
		var pt: Vector2 = inter.random_point_in_room(rid, _rng)
		if not is_finite(pt.x) or not is_finite(pt.y):
			continue
		var tile := Vector2i(floori(pt.x / float(C.ITILE)), floori(pt.y / float(C.ITILE)))
		if not inter.is_walkable(tile):
			continue
		var ok := true
		var iv: Variant = inter.get("occupants")
		if iv is Array:
			for o_v: Variant in (iv as Array):
				if is_instance_valid(o_v) and o_v is Character:
					var oc: Character = o_v as Character
					if oc.vessel == inter.vessel and oc.alive and oc.interior_pos.distance_squared_to(pt) < 196.0:
						ok = false
						break
		for av_v: Variant in avoid_chars:
			if is_instance_valid(av_v) and av_v is Character and (av_v as Character).interior_pos.distance_squared_to(pt) < 196.0:
				ok = false
				break
		if ok:
			return pt
	for rid_v: Variant in ids:
		var room_v: Variant = inter.rooms[rid_v]
		if room_v is Dictionary:
			var tiles_v: Variant = (room_v as Dictionary).get("tiles", [])
			if tiles_v is Array:
				for t_v: Variant in (tiles_v as Array):
					if t_v is Vector2i and inter.is_walkable(t_v as Vector2i):
						var t2: Vector2i = t_v as Vector2i
						return Vector2((float(t2.x) + 0.5) * float(C.ITILE), (float(t2.y) + 0.5) * float(C.ITILE))
	return Vector2.INF

func _spot_clear(pos: Vector2, margin: float) -> bool:
	var world := _world()
	if world == null:
		return true
	var list_v: Variant = (world as Object).get("asteroids")
	if not (list_v is Array):
		return true
	for a_v: Variant in (list_v as Array):
		if not is_instance_valid(a_v) or not (a_v is Node2D):
			continue
		var a: Node2D = a_v as Node2D
		var rv: Variant = a.get("radius")
		var ar: float = float(rv) if (rv is float or rv is int) else 80.0
		if pos.distance_to(a.global_position) < ar + margin:
			return false
	return true

func _clear_near(pos: Vector2, margin: float) -> Vector2:
	if _spot_clear(pos, margin):
		return pos
	for attempt in 8:
		var ang: float = TAU * float(attempt) / 8.0
		var cand: Vector2 = pos + Vector2(cos(ang), sin(ang)) * (margin + 160.0)
		if _spot_clear(cand, margin):
			return cand
	return pos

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

func _pick_spawn_angle(player_pos: Vector2) -> float:
	var best: float = _rng.randf_range(0.0, TAU)
	var best_score := -1
	for attempt in 18:
		var ang: float = _rng.randf_range(0.0, TAU)
		var pos: Vector2 = player_pos + Vector2(cos(ang), sin(ang)) * _rng.randf_range(ring_min, ring_max)
		var score := 0
		if not _in_view(pos):
			score += 2
		if _spot_clear(pos, 360.0):
			score += 2
		if score > best_score:
			best_score = score
			best = ang
		if score == 4:
			break
	return best
