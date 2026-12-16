class_name CrewBrain
extends Node
## Enemy / NPC crew AI (Milestone 3). Lives as a child of a Character and drives it through the
## Character API only (`move_local`, `face_local`, `fire_weapon`, `melee_attack`, `tick`) plus the
## interior's path queries.
##
## States: "patrol", "guard", "investigate", "combat", "search", "flee", "down".
##
## Events emitted:
##   "detection"   {character, level, state}  - ~10 Hz, for the crew member most aware of the player.
##   "crew_alert"  {vessel, pos, by}          - a crew member entered combat.
##   "ship_alarm"  {vessel}                   - after 3 s of sustained combat (max once per 20 s).
## Events consumed:
##   "noise" {vessel, pos, radius, kind, source}, "crew_alert", "ship_alarm".

const PERCEIVE_INTERVAL := 0.1
const RISE_RATE := 1.4
const FALL_RATE := 0.25
const NEAR_DIST := 60.0
const FAR_DISTANCE_FACTOR := 0.35

const WALK_SPEED := 55.0
const INVESTIGATE_SPEED := 80.0
const CHASE_SPEED := 90.0
const SEARCH_SPEED := 75.0
const FLEE_SPEED := 110.0
const RUSH_SPEED := 85.0
const PATROL_PAUSE_MIN := 1.0
const PATROL_PAUSE_MAX := 4.0
const INVESTIGATE_LOOK_TIME := 3.0
const COMBAT_LOST_TIME := 6.0
const SEARCH_TIME := 10.0
const SEARCH_ROOM_COUNT := 3
const SEARCH_BOOST_TIME := 30.0
const SEARCH_BOOST_MULT := 1.5
const ALARM_AFTER := 3.0
const ALARM_COOLDOWN := 20.0
const REACTION_DELAY := 0.5
const BURST_PAUSE := 0.4
const SMG_BURST_MIN := 3
const SMG_BURST_MAX := 5
const MELEE_RANGE := 14.0
const MELEE_COOLDOWN := 0.8
const MELEE_CONE_DEG := 35.0
const TURN_RATE := 9.0
const AIM_CONE := deg_to_rad(9.0)
const CREW_ALERT_RADIUS := 220.0
const GUARD_NOISE_RADIUS := 200.0
const FLEE_HP_FRAC := 0.3
const PATROL_MIN_DIST := 20.0
const DETECT_MIN_LEVEL := 0.05
const DETECT_MIN_INTERVAL := 0.085

# Static registry of all live brains so the best-aware crew member can emit "detection".
static var _registry: Array = []
static var _detect_last: Dictionary = {}       # vessel instance id -> Game.time of last emit

# --- configuration ---------------------------------------------------------------------------
var character: Character = null
var skill: float = 0.6
var is_guard: bool = false
var is_pilot: bool = false
var is_pacifist: bool = false
var has_post: bool = false
var post_pos: Vector2 = Vector2.ZERO
var post_face: float = 0.0
var frozen: bool = false

# --- observable state ------------------------------------------------------------------------
var state: String = "patrol"
var awareness: Dictionary = {}                 # Character -> 0..1
var player_awareness: float = 0.0
var player_char: Character = null

# --- internals -------------------------------------------------------------------------------
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()
var _perceive_accum: float = 0.0
var _detect_accum: float = 0.0
var _visible: Dictionary = {}                  # Character -> bool (last perception)
var _known_bodies: Dictionary = {}             # instance id -> Character
var _alert_boost: float = 0.0
var _melee_cd: float = 0.0
var _bound: bool = false

# combat
var _act_target: Character = null
var _act_target_visible: bool = false
var _reaction_left: float = 0.0
var _burst_left: int = 0
var _burst_cd: float = 0.0
var _combat_time: float = 0.0
var _no_sight_time: float = 0.0
var _last_known: Vector2 = Vector2.ZERO
var _has_last_known: bool = false

# investigate / look-around
var _return_state: String = "patrol"
var _poi: Vector2 = Vector2.ZERO
var _inv_phase: int = 0                        # 0 = moving to POI, 1 = looking around
var _inv_look_left: float = 0.0
var _look_base: float = 0.0
var _look_time: float = 0.0

# patrol / guard
var _patrol_wait: float = 0.0
var _guard_retry: float = 0.0

# search
var _search_points: Array[Vector2] = []
var _search_index: int = 0
var _search_left: float = 0.0

# flee
var _flee_retarget: float = 0.0
var _flee_check: float = 0.0

# navigation
var _path: PackedVector2Array = PackedVector2Array()
var _path_i: int = 0
var _nav_dest: Vector2 = Vector2.ZERO
var _has_nav: bool = false
var _stuck_timer: float = 0.0

func _init() -> void:
	_rng.randomize()
	_perceive_accum = -_rng.randf_range(0.0, PERCEIVE_INTERVAL)
	_detect_accum = -_rng.randf_range(0.0, PERCEIVE_INTERVAL)

func _enter_tree() -> void:
	if character == null:
		var par: Node = get_parent()
		if par is Character:
			character = par as Character
	if not _registry.has(self):
		_registry.append(self)
	_bind_events()
	if is_guard and has_post and state == "patrol" and character != null and is_instance_valid(character):
		_enter_guard()

func _ready() -> void:
	if character == null:
		var par: Node = get_parent()
		if par is Character:
			character = par as Character
	_bind_events()

func _exit_tree() -> void:
	_unbind_events()
	_registry.erase(self)
	if character != null and is_instance_valid(character):
		character.set_meta("in_combat", false)
		# Stop cleanly: removing a brain must not leave a half-moving character behind.
		if character.is_inside_tree() and not character.is_queued_for_deletion():
			var v: Vessel = character.vessel
			if v != null and is_instance_valid(v) and not v.is_queued_for_deletion():
				character.move_local(Vector2.ZERO, 0.0, 0.0)
		character.vel = Vector2.ZERO
	character = null

func _bind_events() -> void:
	if _bound:
		return
	_bound = true
	Ev.on("noise", _on_noise)
	Ev.on("crew_alert", _on_crew_alert)
	Ev.on("ship_alarm", _on_ship_alarm)

func _unbind_events() -> void:
	if not _bound:
		return
	_bound = false
	Ev.off("noise", _on_noise)
	Ev.off("crew_alert", _on_crew_alert)
	Ev.off("ship_alarm", _on_ship_alarm)

# =============================================================================================
# Main tick
# =============================================================================================

func _physics_process(delta: float) -> void:
	if character == null or not is_instance_valid(character):
		return
	if frozen:
		return
	if delta <= 0.0:
		return
	character.tick(delta)
	if not character.alive:
		_enter_down_state()
		_down_tick(delta)
		return
	if not character.can_act():
		_enter_down_state()
		_down_tick(delta)
		return
	if state == "down":
		_leave_down()
	var vessel: Vessel = character.vessel
	if vessel == null or not is_instance_valid(vessel) or vessel.is_queued_for_deletion():
		return
	if _alert_boost > 0.0:
		_alert_boost = maxf(0.0, _alert_boost - delta)
	if _burst_cd > 0.0:
		_burst_cd = maxf(0.0, _burst_cd - delta)
	if _melee_cd > 0.0:
		_melee_cd = maxf(0.0, _melee_cd - delta)
	# Perception at 10 Hz, staggered between crew by the initial accumulator phase.
	_perceive_accum += delta
	if _perceive_accum >= PERCEIVE_INTERVAL:
		var pdt: float = _perceive_accum
		_perceive_accum = 0.0
		_perceive(pdt)
	# Detection emission at about 10 Hz.
	_detect_accum += delta
	if _detect_accum >= PERCEIVE_INTERVAL:
		_detect_accum = 0.0
		_maybe_emit_detection()
	_update_state(delta)
	_update_behavior(delta)
	_sync_combat_meta()

func _sync_combat_meta() -> void:
	if character == null or not is_instance_valid(character):
		return
	var want: bool = state == "combat"
	if bool(character.get_meta("in_combat", false)) != want:
		character.set_meta("in_combat", want)

func _interior() -> ShipInterior:
	if character == null or not is_instance_valid(character):
		return null
	var v: Vessel = character.vessel
	if v == null or not is_instance_valid(v):
		return null
	return v.get_interior()

# =============================================================================================
# Perception
# =============================================================================================

func _perceive(dt: float) -> void:
	if character == null or not is_instance_valid(character):
		return
	if is_pacifist or not character.alive or not character.can_act():
		return
	var vessel: Vessel = character.vessel
	if vessel == null or not is_instance_valid(vessel):
		return
	var interior: ShipInterior = vessel.get_interior()
	if interior == null:
		return
	var occ: Array = interior.occupants
	var present: Dictionary = {}
	var player_found: Character = null
	for o_v: Variant in occ:
		if not is_instance_valid(o_v):
			continue
		if not (o_v is Character):
			continue
		var c: Character = o_v
		if c.vessel != vessel:
			continue
		present[c.get_instance_id()] = c
		if c.is_player:
			player_found = c
	# Prune awareness / visibility for characters that left, died or are no longer hostile.
	for k_v: Variant in awareness.keys():
		if not (k_v is Character):
			awareness.erase(k_v)
			continue
		var kc: Character = k_v
		if not is_instance_valid(kc) or not present.has(kc.get_instance_id()) or not kc.alive or not C.hostile(character.team, kc.team):
			awareness.erase(k_v)
			_visible.erase(k_v)
	for k_v2: Variant in _visible.keys():
		if not (k_v2 is Character):
			_visible.erase(k_v2)
			continue
		if not present.has((k_v2 as Character).get_instance_id()):
			_visible.erase(k_v2)
	# Awareness of every living hostile in the vessel.
	for id_v: Variant in present:
		var h: Character = present[id_v]
		if h == character or not h.alive:
			continue
		if not C.hostile(character.team, h.team):
			continue
		var old_lvl: float = float(awareness.get(h, 0.0))
		var see: bool = Vision.can_see(character, h, interior)
		var lvl: float = old_lvl
		if see:
			var dist: float = character.interior_pos.distance_to(h.interior_pos)
			var max_r: float = Vision.sight_range(character, h, interior)
			var factor: float = 1.0
			if max_r > NEAR_DIST:
				factor = lerpf(1.0, FAR_DISTANCE_FACTOR, clampf((dist - NEAR_DIST) / (max_r - NEAR_DIST), 0.0, 1.0))
			var gain: float = RISE_RATE * Vision.exposure(h, interior) * factor
			if _alert_boost > 0.0:
				gain *= SEARCH_BOOST_MULT
			lvl = minf(1.0, old_lvl + gain * dt)
		else:
			lvl = maxf(0.0, old_lvl - FALL_RATE * dt)
		if lvl > 0.0001:
			awareness[h] = lvl
		else:
			awareness.erase(h)
		_visible[h] = see
	# The player's awareness (for the HUD detection meter).
	player_char = player_found
	if player_found != null and is_instance_valid(player_found) and player_found.alive:
		player_awareness = float(awareness.get(player_found, 0.0))
	else:
		player_awareness = 0.0
	_update_bodies(interior, occ)

func _update_bodies(interior: ShipInterior, occ: Array) -> void:
	if is_pacifist:
		return
	# Forget bodies that revived or left the vessel so a later KO announces itself again.
	for id_v: Variant in _known_bodies.keys():
		var bv: Variant = _known_bodies[id_v]
		if not (bv is Character):
			_known_bodies.erase(id_v)
			continue
		var b: Character = bv
		if not is_instance_valid(b) or b.vessel != character.vessel or (b.alive and not b.knocked_out):
			_known_bodies.erase(id_v)
	for o_v: Variant in occ:
		if not is_instance_valid(o_v) or not (o_v is Character):
			continue
		var body: Character = o_v
		if body == character:
			continue
		if body.alive and not body.knocked_out:
			continue
		if not Vision.sees_body(character, body, interior):
			continue
		var id: int = body.get_instance_id()
		if _known_bodies.has(id):
			continue
		_known_bodies[id] = body
		_react_to_body(body, interior)

func _react_to_body(body: Character, interior: ShipInterior) -> void:
	var rid: int = interior.room_at(body.interior_pos)
	var occ: Array = interior.occupants
	for o_v: Variant in occ:
		if not is_instance_valid(o_v) or not (o_v is Character):
			continue
		var h: Character = o_v
		if h == character or not h.alive:
			continue
		if not C.hostile(character.team, h.team):
			continue
		if interior.room_at(h.interior_pos) == rid:
			var cur: float = float(awareness.get(h, 0.0))
			awareness[h] = minf(1.0, cur + 0.5)
	if state == "patrol" or state == "guard" or state == "investigate" or state == "search":
		_begin_investigate(body.interior_pos)

# =============================================================================================
# State selection
# =============================================================================================

func _target_valid(c: Character) -> bool:
	if c == null or not is_instance_valid(c):
		return false
	if not c.alive or c.knocked_out:
		return false
	if character == null or not is_instance_valid(character) or character.vessel == null:
		return false
	if c.vessel != character.vessel:
		return false
	return true

func _best_aware(threshold: float) -> Character:
	var best: Character = null
	var best_lvl: float = threshold - 0.000001
	for k_v: Variant in awareness.keys():
		if not (k_v is Character):
			continue
		var c: Character = k_v
		if not _target_valid(c):
			continue
		var lvl: float = float(awareness[k_v])
		if lvl < threshold - 0.000001:
			continue
		var take := false
		if best == null:
			take = true
		elif lvl > best_lvl + 0.000001:
			take = true
		elif absf(lvl - best_lvl) <= 0.000001:
			var cv: bool = bool(_visible.get(c, false))
			var bv: bool = bool(_visible.get(best, false))
			if cv and not bv:
				take = true
			elif cv == bv:
				var d1: float = character.interior_pos.distance_squared_to(c.interior_pos)
				var d2: float = character.interior_pos.distance_squared_to(best.interior_pos)
				if d1 < d2 - 0.0001:
					take = true
		if take:
			best = c
			best_lvl = lvl
	return best

func _update_state(_delta: float) -> void:
	if is_pacifist:
		if state != "patrol":
			_enter_patrol()
		return
	# Flee: hp below 30 %, not a guard / pilot.
	var hp_frac: float = character.hp / maxf(character.max_hp, 0.001)
	if not is_guard and not is_pilot and hp_frac < FLEE_HP_FRAC:
		if state != "flee":
			_enter_flee()
		return
	if state == "flee":
		_exit_combat_tracking()
		_to_base_state()
		return
	var challenger: Character = _best_aware(1.0)
	if state == "combat":
		if not _target_valid(_act_target):
			var lk: Vector2 = _last_known
			var had_lk: bool = _has_last_known
			_exit_combat_tracking()
			if challenger != null and _target_valid(challenger):
				_enter_combat(challenger, false)
			else:
				var susp: Character = _best_aware(0.35)
				if susp != null and _target_valid(susp):
					_begin_investigate(susp.interior_pos)
				elif had_lk and not (is_guard or is_pilot):
					_begin_investigate(lk)
				else:
					_to_base_state()
			return
		if challenger != null and challenger != _act_target and _target_valid(challenger):
			if bool(_visible.get(challenger, false)) and not bool(_visible.get(_act_target, false)):
				_switch_combat_target(challenger)
		return
	if challenger != null and _target_valid(challenger):
		_enter_combat(challenger, false)
		return
	var suspicious: Character = _best_aware(0.35)
	if state == "investigate":
		# While walking toward the point of interest, keep it on a visible suspicious target;
		# once arrived, let the 3 s look-around finish instead of restarting it every frame.
		if _inv_phase == 0 and suspicious != null and _target_valid(suspicious) and bool(_visible.get(suspicious, false)):
			if _poi.distance_squared_to(suspicious.interior_pos) > 14.0 * 14.0:
				_begin_investigate(suspicious.interior_pos)
		return
	if suspicious != null and _target_valid(suspicious):
		_begin_investigate(suspicious.interior_pos)

func _enter_combat(c: Character, emit_alert: bool = true) -> void:
	var was_combat: bool = state == "combat"
	state = "combat"
	_act_target = c
	_act_target_visible = bool(_visible.get(c, false))
	_last_known = c.interior_pos
	_has_last_known = true
	_no_sight_time = 0.0
	_reaction_left = REACTION_DELAY
	_burst_left = 0
	_burst_cd = 0.0
	_clear_nav()
	if not was_combat:
		_combat_time = 0.0
	character.set_meta("in_combat", true)
	if not was_combat or emit_alert:
		if character.vessel != null and is_instance_valid(character.vessel):
			Ev.emit("crew_alert", {"vessel": character.vessel, "pos": c.interior_pos, "by": character})

func _switch_combat_target(c: Character) -> void:
	_act_target = c
	_act_target_visible = bool(_visible.get(c, false))
	_last_known = c.interior_pos
	_has_last_known = true
	_no_sight_time = 0.0
	_reaction_left = REACTION_DELAY
	_burst_left = 0
	_burst_cd = 0.0
	_clear_nav()

func _exit_combat_tracking() -> void:
	_act_target = null
	_act_target_visible = false
	_reaction_left = 0.0
	_burst_left = 0
	_burst_cd = 0.0
	_combat_time = 0.0
	_no_sight_time = 0.0
	if character != null and is_instance_valid(character):
		character.set_meta("in_combat", false)

func _to_base_state() -> void:
	if is_guard or is_pilot:
		_enter_guard()
	else:
		_enter_patrol()

func _enter_patrol() -> void:
	state = "patrol"
	_clear_nav()
	_has_last_known = false
	_patrol_wait = _rng.randf_range(0.05, 0.45)
	_look_base = character.facing
	_look_time = 0.0

func _enter_guard() -> void:
	state = "guard"
	_clear_nav()
	_guard_retry = 0.0
	if has_post and character.interior_pos.distance_to(post_pos) > 4.0:
		_nav_to(post_pos)

func _enter_search(last_known: Vector2) -> void:
	state = "search"
	_clear_nav()
	_search_points.clear()
	_search_index = 0
	_search_left = SEARCH_TIME
	_has_last_known = false
	character.set_meta("in_combat", false)
	var interior: ShipInterior = _interior()
	if interior == null or interior.rooms.is_empty():
		_finish_search()
		return
	var start: Vector2 = _snap_walkable(last_known, interior)
	_search_points.append(start)
	var start_tile := Vector2i(floori(start.x / float(C.ITILE)), floori(start.y / float(C.ITILE)))
	var last_rid: int = interior.tile_room_id(start_tile)
	var rooms_out: Array = []
	for rid_v: Variant in interior.rooms:
		var rid: int = int(rid_v)
		if rid == last_rid:
			continue
		var rv: Variant = interior.rooms[rid_v]
		if not (rv is Dictionary):
			continue
		var center_v: Variant = (rv as Dictionary).get("center", Vector2.ZERO)
		if not (center_v is Vector2):
			continue
		rooms_out.append({"rid": rid, "d": (center_v as Vector2).distance_squared_to(start)})
	rooms_out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["d"]) < float(b["d"]))
	var taken := 0
	for entry_v: Variant in rooms_out:
		if taken >= SEARCH_ROOM_COUNT:
			break
		var e: Dictionary = entry_v
		var rid2: int = int(e["rid"])
		var pt: Vector2 = interior.random_point_in_room(rid2, _rng)
		if pt.distance_squared_to(start) < 12.0 * 12.0:
			continue
		_search_points.append(_snap_walkable(pt, interior))
		taken += 1
	if not _nav_to(_search_points[0]):
		_search_index = 1

func _finish_search() -> void:
	_clear_nav()
	_alert_boost = SEARCH_BOOST_TIME
	if is_guard or is_pilot:
		_enter_guard()
	else:
		_enter_patrol()

func _enter_flee() -> void:
	var threat: Vector2 = _current_threat_pos()
	if threat != Vector2.INF:
		_last_known = threat
		_has_last_known = true
	_exit_combat_tracking()
	state = "flee"
	_clear_nav()
	_flee_retarget = 0.0
	_flee_check = 0.6

func _current_threat_pos() -> Vector2:
	if _act_target != null and is_instance_valid(_act_target) and _act_target.alive and character.vessel != null and _act_target.vessel == character.vessel:
		return _act_target.interior_pos
	var best: Character = _best_aware(0.05)
	if best != null:
		return best.interior_pos
	if _has_last_known:
		return _last_known
	return Vector2.INF

func _enter_down_state() -> void:
	if state == "down":
		return
	state = "down"
	_exit_combat_tracking()
	_clear_nav()
	_burst_left = 0
	_burst_cd = 0.0
	_melee_cd = 0.0
	if character != null and is_instance_valid(character):
		character.set_meta("in_combat", false)

func _leave_down() -> void:
	_clear_nav()
	if is_guard or is_pilot:
		_enter_guard()
	else:
		_enter_patrol()

func _down_tick(delta: float) -> void:
	if character == null or not is_instance_valid(character):
		return
	if not character.alive:
		awareness.clear()
		_visible.clear()
		_known_bodies.clear()
		player_awareness = 0.0
		return
	# Knocked out / stunned: awareness fades, no perception.
	for k_v: Variant in awareness.keys():
		if not (k_v is Character) or not is_instance_valid(k_v):
			awareness.erase(k_v)
			continue
		var lvl: float = maxf(0.0, float(awareness[k_v]) - FALL_RATE * delta)
		if lvl > 0.0001:
			awareness[k_v] = lvl
		else:
			awareness.erase(k_v)
	if player_char != null and is_instance_valid(player_char) and player_char.alive:
		player_awareness = float(awareness.get(player_char, 0.0))
	else:
		player_awareness = 0.0
	_detect_accum += delta
	if _detect_accum >= PERCEIVE_INTERVAL:
		_detect_accum = 0.0
		_maybe_emit_detection()

# =============================================================================================
# Behaviour
# =============================================================================================

func _update_behavior(delta: float) -> void:
	match state:
		"guard":
			_tick_guard(delta)
		"investigate":
			_tick_investigate(delta)
		"combat":
			_tick_combat(delta)
		"search":
			_tick_search(delta)
		"flee":
			_tick_flee(delta)
		"patrol":
			_tick_patrol(delta)
		_:
			pass

# --- patrol ---------------------------------------------------------------------------------

func _tick_patrol(delta: float) -> void:
	if _has_nav:
		var st: int = _move_nav(WALK_SPEED, delta, 4.0)
		if st == 1:
			_clear_nav()
			_patrol_wait = _rng.randf_range(PATROL_PAUSE_MIN, PATROL_PAUSE_MAX)
			_look_base = character.facing
			_look_time = 0.0
		elif st == 2:
			_clear_nav()
			_patrol_wait = 0.15
		return
	character.move_local(Vector2.ZERO, 0.0, delta)
	_patrol_wait -= delta
	_look_time += delta
	character.face_local(_look_base + sin(_look_time * 2.2) * 1.15)
	if _patrol_wait <= 0.0:
		_pick_patrol_destination()

func _pick_patrol_destination() -> void:
	var interior: ShipInterior = _interior()
	if interior == null or interior.rooms.is_empty():
		_patrol_wait = 1.0
		return
	var ids: Array = interior.rooms.keys()
	var cur_room: int = interior.room_at(character.interior_pos)
	for attempt in 12:
		var rid: int = int(ids[_rng.randi_range(0, ids.size() - 1)])
		if attempt < 8 and ids.size() > 1 and rid == cur_room:
			continue
		var pt: Vector2 = interior.random_point_in_room(rid, _rng)
		if not _point_walkable(interior, pt):
			continue
		if pt.distance_squared_to(character.interior_pos) < PATROL_MIN_DIST * PATROL_MIN_DIST:
			continue
		if _nav_to(pt):
			return
	_patrol_wait = 0.5

# --- guard ----------------------------------------------------------------------------------

func _tick_guard(delta: float) -> void:
	if not has_post:
		character.move_local(Vector2.ZERO, 0.0, delta)
		character.face_local(_turn_toward(character.facing, post_face, TURN_RATE * delta))
		return
	var dist: float = character.interior_pos.distance_to(post_pos)
	if dist > 5.0:
		if not _has_nav:
			_guard_retry -= delta
			if _guard_retry <= 0.0:
				_guard_retry = 0.6
				_nav_to(post_pos)
		if _has_nav:
			var st: int = _move_nav(65.0, delta, 3.5)
			if st == 1 or st == 2:
				_clear_nav()
			return
		character.move_local(Vector2.ZERO, 0.0, delta)
		character.face_local(_turn_toward(character.facing, post_face, TURN_RATE * delta))
		return
	_clear_nav()
	character.move_local(Vector2.ZERO, 0.0, delta)
	character.face_local(_turn_toward(character.facing, post_face, TURN_RATE * delta))

# --- investigate ----------------------------------------------------------------------------

func _begin_investigate(point: Vector2) -> void:
	if is_pacifist:
		return
	if state == "down" or state == "combat" or state == "flee":
		return
	if state == "investigate":
		pass
	elif is_guard or state == "guard":
		_return_state = "guard"
	else:
		_return_state = "patrol"
	state = "investigate"
	_inv_phase = 0
	_inv_look_left = 0.0
	_clear_nav()
	var interior: ShipInterior = _interior()
	if interior == null:
		_inv_phase = 1
		_inv_look_left = INVESTIGATE_LOOK_TIME
		_look_base = character.facing
		_look_time = 0.0
		return
	_poi = _snap_walkable(point, interior)
	_look_base = character.facing
	_look_time = 0.0
	if not _nav_to(point):
		# Unreachable (locked door, wall noise...): look around from where we are, facing it.
		_inv_phase = 1
		_inv_look_left = INVESTIGATE_LOOK_TIME
		var to_pt: Vector2 = point - character.interior_pos
		if to_pt.length_squared() > 0.0001:
			_look_base = to_pt.angle()
		else:
			_look_base = character.facing

func _tick_investigate(delta: float) -> void:
	if _inv_phase == 0:
		var st: int = _move_nav(INVESTIGATE_SPEED, delta, 9.0)
		if st == 1 or st == 2:
			_clear_nav()
			_inv_phase = 1
			_inv_look_left = INVESTIGATE_LOOK_TIME
			_look_base = character.facing
			_look_time = 0.0
		return
	character.move_local(Vector2.ZERO, 0.0, delta)
	_inv_look_left -= delta
	_look_time += delta
	character.face_local(_look_base + sin(_look_time * 2.4) * 1.15)
	if _inv_look_left <= 0.0:
		if _return_state == "guard" or is_guard or is_pilot:
			_enter_guard()
		else:
			_enter_patrol()

# --- combat ---------------------------------------------------------------------------------

func aim_error_deg(moving: bool = false) -> float:
	var e := 2.0 + 6.0 * (1.0 - clampf(skill, 0.0, 1.0))
	if moving:
		e += 4.0
	return e

func _has_ammo() -> bool:
	if character == null or not is_instance_valid(character):
		return false
	var w: String = character.weapon
	var wdef: Dictionary = OnFootData.weapon(w)
	if wdef.is_empty():
		return false
	if not bool(wdef.get("ammo", true)):
		return true
	return int(character.ammo.get(w, 0)) > 0

## True when the target is unable to act, has the crew member outside its 60 degree vision cone
## (the 22 px "sense" radius does not count here: melee needs the target truly unaware), or has
## no line of sight to the crew member.
func _is_unaware(target: Character, interior: ShipInterior) -> bool:
	if target == null or not is_instance_valid(target):
		return true
	if not target.can_act():
		return true
	var to_crew: Vector2 = character.interior_pos - target.interior_pos
	var dist: float = to_crew.length()
	if dist > 0.0001:
		var fwd: Vector2 = Vector2.RIGHT.rotated(target.facing)
		if fwd.dot(to_crew / dist) < Vision.FOV_COS - 0.000001:
			return true
	if interior == null:
		return false
	return not interior.line_of_sight(target.eye_local(), character.interior_pos)

func _tick_combat(delta: float) -> void:
	var target: Character = _act_target
	if target == null or not is_instance_valid(target):
		return
	_combat_time += delta
	_check_alarm()
	if _reaction_left > 0.0:
		_reaction_left = maxf(0.0, _reaction_left - delta)
	var interior: ShipInterior = _interior()
	var visible: bool = false
	if interior != null and _target_valid(target):
		visible = Vision.can_see(character, target, interior)
	_visible[target] = visible
	_act_target_visible = visible
	if visible:
		_no_sight_time = 0.0
		_last_known = target.interior_pos
		_has_last_known = true
		_clear_nav()
		character.move_local(Vector2.ZERO, 0.0, delta)
		var to_t: Vector2 = target.interior_pos - character.interior_pos
		var dist: float = to_t.length()
		var desired: float = to_t.angle() if dist > 0.0001 else character.facing
		var new_face: float = _turn_toward(character.facing, desired, TURN_RATE * delta)
		character.face_local(new_face)
		var err: float = absf(wrapf(desired - new_face, -PI, PI))
		var has_ammo: bool = _has_ammo()
		var unaware: bool = _is_unaware(target, interior)
		if dist <= MELEE_RANGE and err <= deg_to_rad(MELEE_CONE_DEG) and _reaction_left <= 0.0 and _melee_cd <= 0.0 and (not has_ammo or unaware):
			character.melee_attack()
			_melee_cd = MELEE_COOLDOWN
			_burst_left = 0
			return
		if not has_ammo:
			if dist > MELEE_RANGE:
				_rush_melee(target, delta)
			return
		if _reaction_left > 0.0:
			return
		if err > AIM_CONE:
			return
		_try_fire(desired, false)
		return
	# Target not visible.
	_no_sight_time += delta
	_burst_left = 0
	_burst_cd = 0.0
	if is_guard or is_pilot:
		_clear_nav()
		character.move_local(Vector2.ZERO, 0.0, delta)
		var to_lk: Vector2 = _last_known - character.interior_pos
		if to_lk.length_squared() > 0.0001:
			character.face_local(_turn_toward(character.facing, to_lk.angle(), TURN_RATE * delta))
	else:
		if not _has_nav or _nav_dest.distance_squared_to(_last_known) > 18.0 * 18.0:
			if not _nav_to(_last_known):
				_clear_nav()
		if _has_nav:
			var st: int = _move_nav(CHASE_SPEED, delta, 10.0)
			if st == 1 or st == 2:
				_clear_nav()
		else:
			character.move_local(Vector2.ZERO, 0.0, delta)
			var to_lk2: Vector2 = _last_known - character.interior_pos
			if to_lk2.length_squared() > 0.0001:
				character.face_local(_turn_toward(character.facing, to_lk2.angle(), TURN_RATE * delta))
	if _no_sight_time >= COMBAT_LOST_TIME:
		var lk: Vector2 = _last_known
		_exit_combat_tracking()
		if is_guard or is_pilot:
			_enter_guard()
		else:
			_enter_search(lk)

func _rush_melee(target: Character, delta: float) -> void:
	var dist_now: float = character.interior_pos.distance_to(target.interior_pos)
	if dist_now <= MELEE_RANGE - 1.0:
		_clear_nav()
		character.move_local(Vector2.ZERO, 0.0, delta)
		var to_t: Vector2 = target.interior_pos - character.interior_pos
		if to_t.length_squared() > 0.0001:
			character.face_local(_turn_toward(character.facing, to_t.angle(), TURN_RATE * delta))
		return
	if not _has_nav or _nav_dest.distance_squared_to(target.interior_pos) > 12.0 * 12.0:
		if not _nav_to(target.interior_pos):
			_clear_nav()
	if _has_nav:
		var st: int = _move_nav(RUSH_SPEED, delta, 8.0)
		if st == 1 or st == 2:
			_clear_nav()
	else:
		character.move_local(Vector2.ZERO, 0.0, delta)
		var to_t2: Vector2 = target.interior_pos - character.interior_pos
		if to_t2.length_squared() > 0.0001:
			character.face_local(_turn_toward(character.facing, to_t2.angle(), TURN_RATE * delta))

func _try_fire(desired: float, moving: bool) -> void:
	if character == null or not is_instance_valid(character) or not character.can_act():
		return
	var w: String = character.weapon
	var wdef: Dictionary = OnFootData.weapon(w)
	if wdef.is_empty():
		return
	var uses_ammo: bool = bool(wdef.get("ammo", true))
	if uses_ammo and int(character.ammo.get(w, 0)) <= 0:
		return
	var err: float = deg_to_rad(aim_error_deg(moving))
	if w == "smg":
		if _burst_cd > 0.0:
			return
		if _burst_left <= 0:
			_burst_left = _rng.randi_range(SMG_BURST_MIN, SMG_BURST_MAX)
		var shot_angle: float = desired + _rng.randf_range(-err, err)
		var res: Dictionary = character.fire_weapon(Vector2.RIGHT.rotated(shot_angle))
		if bool(res.get("fired", false)):
			_burst_left -= 1
			if _burst_left <= 0:
				_burst_cd = BURST_PAUSE
		elif int(character.ammo.get(w, 0)) <= 0:
			_burst_left = 0
			_burst_cd = 0.0
	else:
		var shot_angle2: float = desired + _rng.randf_range(-err, err)
		character.fire_weapon(Vector2.RIGHT.rotated(shot_angle2))

func _check_alarm() -> void:
	if character == null or not is_instance_valid(character):
		return
	var v: Vessel = character.vessel
	if v == null or not is_instance_valid(v):
		return
	if _combat_time < ALARM_AFTER:
		return
	var last: float = float(v.get_meta("_crew_alarm_time", -99999.0))
	if Game.time - last < ALARM_COOLDOWN:
		return
	v.set_meta("_crew_alarm_time", Game.time)
	if _has_last_known:
		v.set_meta("_crew_alarm_pos", _last_known)
	else:
		v.set_meta("_crew_alarm_pos", character.interior_pos)
	Ev.emit("ship_alarm", {"vessel": v})

# --- search ---------------------------------------------------------------------------------

func _tick_search(delta: float) -> void:
	_search_left -= delta
	if _search_left <= 0.0:
		_finish_search()
		return
	if _search_points.is_empty():
		_finish_search()
		return
	if _search_index >= _search_points.size():
		# All points were checked: keep watch at the last one until the 10 s budget is spent.
		character.move_local(Vector2.ZERO, 0.0, delta)
		_look_time += delta
		character.face_local(_look_base + sin(_look_time * 2.0) * 1.05)
		return
	if not _has_nav:
		if not _nav_to(_search_points[_search_index]):
			_search_index += 1
			_look_base = character.facing
			_look_time = 0.0
			return
	var st: int = _move_nav(SEARCH_SPEED, delta, 4.0)
	if st == 1 or st == 2:
		_clear_nav()
		_search_index += 1
		_look_base = character.facing
		_look_time = 0.0

# --- flee -----------------------------------------------------------------------------------

func _tick_flee(delta: float) -> void:
	var threat: Vector2 = _current_threat_pos()
	if threat != Vector2.INF:
		_last_known = threat
		_has_last_known = true
	if _has_nav:
		_flee_check -= delta
		if _flee_check <= 0.0 and threat != Vector2.INF:
			_flee_check = 0.7
			var best_rid: int = _farthest_room(threat)
			var dtile := Vector2i(floori(_nav_dest.x / float(C.ITILE)), floori(_nav_dest.y / float(C.ITILE)))
			var interior: ShipInterior = _interior()
			if interior != null and best_rid >= 0 and interior.tile_room_id(dtile) != best_rid:
				_clear_nav()
				_flee_retarget = 0.0
		if _has_nav:
			var st: int = _move_nav(FLEE_SPEED, delta, 4.0)
			if st == 1 or st == 2:
				_clear_nav()
				_flee_retarget = 1.0
			return
	_flee_retarget -= delta
	character.move_local(Vector2.ZERO, 0.0, delta)
	if _flee_retarget <= 0.0:
		_flee_retarget = 0.0
		if not _pick_flee_destination(threat):
			_flee_retarget = 0.8
		else:
			_flee_check = 0.7

func _farthest_room(threat: Vector2) -> int:
	var interior: ShipInterior = _interior()
	if interior == null or interior.rooms.is_empty():
		return -1
	var best_rid := -1
	var best_d := -1.0
	for rid_v: Variant in interior.rooms:
		var rv: Variant = interior.rooms[rid_v]
		if not (rv is Dictionary):
			continue
		var cv: Variant = (rv as Dictionary).get("center", Vector2.ZERO)
		if not (cv is Vector2):
			continue
		var d: float = (cv as Vector2).distance_squared_to(threat)
		if d > best_d:
			best_d = d
			best_rid = int(rid_v)
	return best_rid

func _pick_flee_destination(threat: Vector2) -> bool:
	var interior: ShipInterior = _interior()
	if interior == null or interior.rooms.is_empty():
		return false
	var anchor: Vector2 = threat if threat != Vector2.INF else character.interior_pos
	var order: Array = []
	for rid_v: Variant in interior.rooms:
		var rv: Variant = interior.rooms[rid_v]
		if not (rv is Dictionary):
			continue
		var cv: Variant = (rv as Dictionary).get("center", Vector2.ZERO)
		if not (cv is Vector2):
			continue
		order.append({"rid": int(rid_v), "d": (cv as Vector2).distance_squared_to(anchor)})
	order.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["d"]) > float(b["d"]))
	for entry_v: Variant in order:
		var e: Dictionary = entry_v
		var pt: Vector2 = interior.random_point_in_room(int(e["rid"]), _rng)
		if _nav_to(pt):
			return true
	return false

# =============================================================================================
# Navigation helpers
# =============================================================================================

func _clear_nav() -> void:
	_path = PackedVector2Array()
	_path_i = 0
	_has_nav = false
	_stuck_timer = 0.0

func _point_walkable(interior: ShipInterior, p: Vector2) -> bool:
	if interior == null:
		return false
	var tile := Vector2i(floori(p.x / float(C.ITILE)), floori(p.y / float(C.ITILE)))
	return interior.is_walkable(tile)

## Centre of the walkable tile at `p`, or of the nearest walkable tile, or `p` if none is found.
func _snap_walkable(p: Vector2, interior: ShipInterior) -> Vector2:
	if interior == null:
		return p
	var t0 := Vector2i(floori(p.x / float(C.ITILE)), floori(p.y / float(C.ITILE)))
	if interior.is_walkable(t0):
		return Vector2((float(t0.x) + 0.5) * float(C.ITILE), (float(t0.y) + 0.5) * float(C.ITILE))
	for r in range(1, 8):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if absi(dx) != r and absi(dy) != r:
					continue
				var t: Vector2i = t0 + Vector2i(dx, dy)
				if interior.is_walkable(t):
					return Vector2((float(t.x) + 0.5) * float(C.ITILE), (float(t.y) + 0.5) * float(C.ITILE))
	return p

func _nav_to(dest: Vector2) -> bool:
	_has_nav = false
	_path = PackedVector2Array()
	_path_i = 0
	_stuck_timer = 0.0
	var interior: ShipInterior = _interior()
	if interior == null:
		return false
	var snapped: Vector2 = _snap_walkable(dest, interior)
	if not _point_walkable(interior, snapped):
		return false
	var path: PackedVector2Array = interior.path(character.interior_pos, snapped, false)
	if path.is_empty():
		return false
	_path = path
	_path_i = 1 if _path.size() > 1 else 0
	_nav_dest = snapped
	_has_nav = true
	_stuck_timer = 0.0
	return true

## 0 = still moving, 1 = arrived, 2 = failed / stuck. Uses the Character movement API only.
func _move_nav(speed: float, delta: float, accept_radius: float) -> int:
	if not _has_nav:
		return 2
	var pos: Vector2 = character.interior_pos
	if pos.distance_squared_to(_nav_dest) <= accept_radius * accept_radius:
		return 1
	if _path.is_empty():
		return 2
	while _path_i < _path.size() - 1:
		var wp: Vector2 = _path[_path_i]
		if pos.distance_squared_to(wp) <= 9.0:
			_path_i += 1
		else:
			break
	if _path_i >= _path.size():
		return 1
	var wp2: Vector2 = _path[_path_i]
	var to: Vector2 = wp2 - pos
	var dir: Vector2 = to.normalized() if to.length_squared() > 0.000001 else Vector2.ZERO
	var expected: float = speed * delta
	character.move_local(dir, speed, delta)
	if dir.length_squared() > 0.01:
		character.face_local(_turn_toward(character.facing, dir.angle(), TURN_RATE * delta))
	var moved: float = character.interior_pos.distance_to(pos)
	if moved < expected * 0.2:
		_stuck_timer += delta
	else:
		_stuck_timer = maxf(0.0, _stuck_timer - delta * 0.5)
	if _stuck_timer > 0.75:
		_stuck_timer = 0.0
		var dest: Vector2 = _nav_dest
		if not _nav_to(dest):
			return 2
	return 0

func _turn_toward(from_angle: float, to_angle: float, max_step: float) -> float:
	var diff: float = wrapf(to_angle - from_angle, -PI, PI)
	if absf(diff) <= max_step:
		return to_angle
	return from_angle + signf(diff) * max_step

# =============================================================================================
# Event handlers
# =============================================================================================

func _on_noise(data: Dictionary) -> void:
	if character == null or not is_instance_valid(character):
		return
	if is_pacifist or state == "down" or state == "combat" or state == "flee":
		return
	var v: Vessel = character.vessel
	if v == null or not is_instance_valid(v):
		return
	if data.get("vessel") != v:
		return
	var src_v: Variant = data.get("source", null)
	if src_v == character:
		return
	var kind: String = str(data.get("kind", ""))
	# Automatic interior doors emit source-less "door" noise around the crew member opening them.
	if kind == "door" and src_v == null:
		return
	var rv: Variant = data.get("radius", 0.0)
	if not (rv is int or rv is float):
		return
	var radius: float = float(rv)
	if radius <= 0.0:
		return
	var pv: Variant = data.get("pos", Vector2.ZERO)
	if not (pv is Vector2):
		return
	var pos: Vector2 = pv
	if character.interior_pos.distance_to(pos) > radius:
		return
	if (is_guard or is_pilot) and radius < GUARD_NOISE_RADIUS:
		return
	_begin_investigate(pos)

func _on_crew_alert(data: Dictionary) -> void:
	if character == null or not is_instance_valid(character):
		return
	if is_pacifist or state == "down" or state == "flee" or state == "combat":
		return
	var v: Vessel = character.vessel
	if v == null or not is_instance_valid(v):
		return
	if data.get("vessel") != v:
		return
	var by_v: Variant = data.get("by", null)
	if by_v == character:
		return
	var pv: Variant = data.get("pos", Vector2.ZERO)
	if not (pv is Vector2):
		return
	var pos: Vector2 = pv
	var interior: ShipInterior = v.get_interior()
	if interior == null:
		return
	var alert_pos: Vector2 = pos
	if by_v is Character and is_instance_valid(by_v) and (by_v as Character).vessel == v:
		alert_pos = (by_v as Character).interior_pos
	var same_room := false
	var ra: int = interior.room_at(alert_pos)
	var rb: int = interior.room_at(character.interior_pos)
	if ra >= 0 and ra == rb:
		same_room = true
	if same_room or character.interior_pos.distance_to(alert_pos) <= CREW_ALERT_RADIUS:
		_begin_investigate(pos)

func _on_ship_alarm(data: Dictionary) -> void:
	if character == null or not is_instance_valid(character):
		return
	if is_pacifist or state == "down" or state == "flee":
		return
	var v: Vessel = character.vessel
	if v == null or not is_instance_valid(v):
		return
	if data.get("vessel") != v:
		return
	if is_guard or is_pilot:
		return
	var pv: Variant = v.get_meta("_crew_alarm_pos", character.interior_pos)
	if not (pv is Vector2):
		pv = character.interior_pos
	var pos: Vector2 = pv
	if state == "combat":
		_last_known = pos
		_has_last_known = true
		return
	_begin_investigate(pos)

# =============================================================================================
# Detection emission
# =============================================================================================

func detection_state() -> String:
	if state == "combat" or player_awareness >= 1.0:
		return "alert"
	if state == "investigate" or state == "search" or player_awareness >= 0.35:
		return "suspicious"
	return "unaware"

func _maybe_emit_detection() -> void:
	if character == null or not is_instance_valid(character) or not character.alive:
		return
	var vessel: Vessel = character.vessel
	if vessel == null or not is_instance_valid(vessel):
		return
	var best: CrewBrain = null
	var best_level: float = 0.0
	var i: int = _registry.size() - 1
	while i >= 0:
		var b_v: Variant = _registry[i]
		if not is_instance_valid(b_v) or not (b_v is CrewBrain):
			_registry.remove_at(i)
			i -= 1
			continue
		var b: CrewBrain = b_v
		if b.character != null and is_instance_valid(b.character) and b.character.alive and b.character.vessel == vessel:
			var lvl: float = b.player_awareness
			var take := false
			if best == null:
				take = true
			elif lvl > best_level + 0.000001:
				take = true
			elif absf(lvl - best_level) <= 0.000001 and b.get_instance_id() < best.get_instance_id():
				take = true
			if take:
				best = b
				best_level = lvl
		i -= 1
	if best == null or best_level <= DETECT_MIN_LEVEL:
		return
	var vid: int = vessel.get_instance_id()
	var last: float = float(_detect_last.get(vid, -99999.0))
	if Game.time - last < DETECT_MIN_INTERVAL:
		return
	if _detect_last.size() > 512:
		_detect_last.clear()
	_detect_last[vid] = Game.time
	Ev.emit("detection", {
		"character": best.character,
		"level": clampf(best_level, 0.0, 1.0),
		"state": best.detection_state(),
	})
