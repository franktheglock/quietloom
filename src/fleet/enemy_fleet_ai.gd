class_name EnemyFleetAI
extends Node
## Group AI for hostile fleet vessels (carrier / escort / drone). Lives as a child of a Vessel and
## writes `vessel.control` each physics tick. Fleets approach together: escorts hold formation on
## the carrier until a hostile (player, owned ships/drones) is in range, then the group engages;
## drones orbit and harass; carriers stand off and fire. The FleetDirector handles drone launches,
## boarding attempts and despawn.

const ENGAGE_RANGE := 2800.0
const FIRE_CONE := 0.19

var vessel: Vessel = null
var role: String = "escort"
var leader: Vessel = null
var director: FleetDirector = null
var team: int = C.TEAM_PIRATE
var formation_index: int = 0

var _weapons: Array[Dictionary] = []
var _slot_keys: Array[String] = []
var _self_radius: float = 70.0
var _accel_max: float = 100.0
var _max_speed: float = 240.0
var _aim_speed: float = 1000.0
var _weapon_range: float = 0.0
var _profile_dirty: bool = true
var _attached: bool = false
var _time: float = 0.0
var _target: Vessel = null
var _target_timer: float = 0.0
var _orbit_sign: float = 1.0
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()

func _init() -> void:
	_rng.randomize()
	_orbit_sign = 1.0 if (_rng.randf() < 0.5) else -1.0

func _ready() -> void:
	if vessel == null:
		var p: Node = get_parent()
		if p is Vessel:
			vessel = p as Vessel
	_attach()

func _exit_tree() -> void:
	if _attached and vessel != null and is_instance_valid(vessel):
		if vessel.structure_changed.is_connected(_on_structure_changed):
			vessel.structure_changed.disconnect(_on_structure_changed)
	_attached = false

func _attach() -> void:
	if _attached or vessel == null or not is_instance_valid(vessel):
		return
	_attached = true
	if not vessel.structure_changed.is_connected(_on_structure_changed):
		vessel.structure_changed.connect(_on_structure_changed)
	_profile_dirty = true

func _on_structure_changed() -> void:
	_profile_dirty = true

func _rebuild_profile() -> void:
	_profile_dirty = false
	if vessel == null or not is_instance_valid(vessel) or vessel.design == null:
		return
	_self_radius = maxf(Targeting.radius(vessel), 16.0)
	_weapons.clear()
	_slot_keys.clear()
	_weapon_range = 0.0
	_aim_speed = 0.0
	var d: ShipDesign = vessel.design
	for uid_v: Variant in d.parts.keys():
		var uid: int = int(uid_v)
		var p: Dictionary = d.parts[uid]
		var def: Dictionary = DB.parts.get(str(p.get("def", "")), {})
		if not def.has("weapon"):
			continue
		var wdef: Dictionary = DB.weapons.get(str(def.get("weapon", "")), {})
		if wdef.is_empty():
			continue
		var speed: float = float(wdef.get("speed", 600.0))
		var life: float = float(wdef.get("life", 1.0))
		var rng_w: float = maxf(speed * life, 160.0)
		var key: String = str(p.get("key", ""))
		if key == "":
			key = ShipGenerator.WEAPON_SLOT
			p["key"] = key
			var wc := _controller()
			if wc != null:
				wc.call("_on_structure_changed")
		_weapons.append({
			"uid": uid,
			"key": key,
			"range": rng_w,
			"rot": float(posmod(int(p.get("rot", 0)), 4)) * PI * 0.5,
		})
		if not _slot_keys.has(key):
			_slot_keys.append(key)
		_weapon_range = maxf(_weapon_range, rng_w)
		_aim_speed = maxf(_aim_speed, speed)
	if _aim_speed <= 1.0:
		_aim_speed = 1000.0
	var st: Dictionary = vessel.stats
	var mass: float = maxf(float(st.get("mass", 1.0)), 0.001)
	var th: float = maxf(maxf(float(st.get("thrust_fwd", 0.0)), float(st.get("thrust_back", 0.0))), maxf(float(st.get("thrust_left", 0.0)), float(st.get("thrust_right", 0.0))))
	_accel_max = maxf(th / mass, 5.0)
	var base_acc: float = maxf(float(st.get("accel_fwd", 0.0)), _accel_max * 0.5)
	_max_speed = clampf(base_acc * 1.5, 70.0, 300.0)
	if role == "carrier":
		_max_speed = minf(_max_speed, 200.0)

func _controller() -> WeaponController:
	if vessel == null or not is_instance_valid(vessel):
		return null
	var cv: Variant = Game.combat
	if cv != null and is_instance_valid(cv) and cv is Object and (cv as Object).has_method("controller_for"):
		var res: Variant = (cv as Object).call("controller_for", vessel)
		if res is WeaponController:
			return res as WeaponController
	var child: Node = vessel.get_node_or_null("WeaponController")
	if child is WeaponController:
		return child as WeaponController
	return null

func _center() -> Vector2:
	return Targeting.center(vessel)

func _apply_neutral() -> void:
	if vessel == null or not is_instance_valid(vessel):
		return
	var c: Dictionary = vessel.control
	c["thrust"] = Vector2.ZERO
	c["turn"] = 0.0
	c["boost"] = false
	c["brake"] = false
	c["fire"] = {}

func _clear_fire() -> void:
	var fv: Variant = vessel.control.get("fire", null)
	if fv is Dictionary:
		var f: Dictionary = fv
		for k_v: Variant in f.keys():
			f[k_v] = false

func _fire_dict() -> Dictionary:
	var fv: Variant = vessel.control.get("fire", null)
	if fv is Dictionary:
		return fv as Dictionary
	var nd: Dictionary = {}
	vessel.control["fire"] = nd
	return nd

func _steer_heading(desired_angle: float) -> void:
	if not is_finite(desired_angle):
		vessel.control["turn"] = 0.0
		return
	var rot: float = vessel.global_rotation
	var err: float = wrapf(desired_angle - rot, -PI, PI)
	if not is_finite(err):
		vessel.control["turn"] = 0.0
		return
	var accel: float = 1.0
	if not vessel.stats.is_empty():
		accel = float(vessel.stats.get("turn_accel", 1.0))
	accel = maxf(accel * maxf(vessel.power_ratio, 0.2), 0.05)
	var omega: float = vessel.angular_velocity
	if not is_finite(omega):
		omega = 0.0
	var max_omega: float = minf(8.0, sqrt(maxf(accel * absf(err) * 2.2, 0.0)))
	var want: float = clampf(err * 6.0, -max_omega, max_omega)
	var turn: float = clampf((want - omega) * 7.0 / accel, -1.0, 1.0)
	if absf(err) < 0.015 and absf(omega) < 0.12:
		turn = 0.0
	if not is_finite(turn):
		turn = 0.0
	vessel.control["turn"] = turn

func _apply_velocity(desired_vel: Vector2, allow_brake: bool = false) -> void:
	if not is_finite(desired_vel.x) or not is_finite(desired_vel.y):
		desired_vel = Vector2.ZERO
	var vel: Vector2 = vessel.linear_velocity
	if not is_finite(vel.x) or not is_finite(vel.y):
		vel = Vector2.ZERO
	var err: Vector2 = desired_vel - vel
	var accel: float = maxf(_accel_max * maxf(vessel.power_ratio, 0.15), 8.0)
	var local: Vector2 = err.rotated(-vessel.global_rotation) / (accel * 0.9)
	if not is_finite(local.x) or not is_finite(local.y):
		local = Vector2.ZERO
	local.x = clampf(local.x, -1.0, 1.0)
	local.y = clampf(local.y, -1.0, 1.0)
	if allow_brake and local.x < -0.35 and vel.length_squared() > 900.0:
		vessel.control["thrust"] = Vector2.ZERO
		vessel.control["brake"] = true
	else:
		vessel.control["thrust"] = local
		vessel.control["brake"] = false

func _avoid_asteroids(pos: Vector2, dir: Vector2) -> Vector2:
	if not is_finite(dir.x) or not is_finite(dir.y):
		return Vector2.RIGHT
	var dl: float = dir.length()
	if dl < 0.0001:
		return Vector2.ZERO
	var out: Vector2 = dir / dl
	var world_v: Variant = Game.world
	if world_v == null or not is_instance_valid(world_v):
		return out
	var list_v: Variant = (world_v as Object).get("asteroids")
	if not (list_v is Array):
		return out
	var look: float = 320.0
	var push_total: Vector2 = Vector2.ZERO
	for a_v: Variant in (list_v as Array):
		if not is_instance_valid(a_v) or not (a_v is Node2D):
			continue
		var a: Node2D = a_v as Node2D
		var rv: Variant = a.get("radius")
		var ar: float = float(rv) if (rv is float or rv is int) else 80.0
		if not is_finite(ar):
			ar = 80.0
		var ap: Vector2 = a.global_position
		var min_d: float = ar + _self_radius + 70.0
		var rel: Vector2 = pos - ap
		var d: float = rel.length()
		if d < 0.001:
			rel = -out
			d = 1.0
		if d < min_d:
			push_total += (rel / d) * ((min_d - d) / min_d) * 2.2
		var to_a: Vector2 = ap - pos
		var along: float = to_a.dot(out)
		if along > -min_d * 0.1 and along < look + min_d:
			var perp_vec: Vector2 = to_a - out * along
			var perp: float = perp_vec.length()
			var danger: float = ar + _self_radius + 55.0
			if perp < danger:
				var side := Vector2(-out.y, out.x)
				if perp > 1.0:
					side = perp_vec / perp
				var near_f: float = 1.0 - clampf(along / (look + min_d), 0.0, 1.0)
				push_total += (-side) * ((danger - perp) / danger) * 1.6 * (0.4 + 0.6 * near_f)
	var res: Vector2 = out + push_total
	if res.length_squared() < 0.0001:
		res = out
	if not is_finite(res.x) or not is_finite(res.y):
		return out
	return res.normalized()

# --- main tick ---------------------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	if vessel == null or not is_instance_valid(vessel) or vessel.is_queued_for_deletion():
		return
	if vessel.design == null or not vessel.is_inside_tree():
		return
	if not _attached:
		_attach()
	if _profile_dirty:
		_rebuild_profile()
	_time += delta
	if vessel.team != team or vessel.is_derelict:
		_apply_neutral()
		return
	if Game.player != null and is_instance_valid(Game.player):
		var pv: Variant = Game.player.get("vessel")
		if pv == vessel:
			_apply_neutral()
			return
	_clear_fire()
	_update_target(delta)
	var target: Vessel = _target
	if target != null and is_instance_valid(target) and not target.is_queued_for_deletion() and target.design != null and not target.is_derelict and C.hostile(team, target.team):
		match role:
			"carrier":
				_fight(target, 760.0, 1180.0, false, delta)
			"drone":
				_fight(target, 150.0, 280.0, false, delta)
			_:
				_fight(target, 220.0, 400.0, false, delta)
		return
	match role:
		"carrier":
			_approach_point(_player_pos(), 420.0, 0.55, 0.0, delta)
		"drone":
			_orbit_leader(delta)
		_:
			_hold_formation(delta)

func _player_pos() -> Vector2:
	if director != null and is_instance_valid(director):
		var pp: Vector2 = director._player_pos()
		return pp
	if Game.player != null and is_instance_valid(Game.player):
		var pv: Variant = Game.player.get("vessel")
		if is_instance_valid(pv) and pv is Vessel:
			return Targeting.center(pv as Vessel)
	return Vector2.ZERO

func _update_target(delta: float) -> void:
	_target_timer -= delta
	if _target != null:
		if not is_instance_valid(_target) or _target.is_queued_for_deletion() or _target.design == null or _target.is_derelict or not C.hostile(team, _target.team):
			_target = null
		else:
			var td: float = _center().distance_to(Targeting.center(_target))
			if td > ENGAGE_RANGE * 1.35:
				_target = null
	if _target == null and _target_timer <= 0.0:
		_target_timer = 0.45
		_target = Targeting.nearest_hostile(_center(), team, ENGAGE_RANGE)

func _fight(target: Vessel, band_min: float, band_max: float, _allow_brake: bool, _delta: float) -> void:
	var pos: Vector2 = _center()
	var tcenter: Vector2 = Targeting.center(target)
	var to_t: Vector2 = tcenter - pos
	var dist: float = to_t.length()
	if dist < 0.001:
		to_t = Vector2.RIGHT.rotated(vessel.global_rotation)
		dist = 0.001
	var dir_to: Vector2 = to_t / dist
	var tvel: Vector2 = target.linear_velocity
	if not is_finite(tvel.x) or not is_finite(tvel.y):
		tvel = Vector2.ZERO
	var true_angle: float = (tcenter - pos).angle()
	if _weapon_range > 1.0:
		var lead_time: float = dist / maxf(_aim_speed, 200.0)
		true_angle = (tcenter + tvel * lead_time - pos).angle()
	var wob: float = sin(_time * 1.3 + float(get_instance_id() % 17)) * 0.06
	var desired_angle: float = true_angle + wob
	var t_radius: float = Targeting.radius(target)
	var ram_dist: float = _self_radius + t_radius + 70.0
	var max_speed: float = _max_speed
	var orbit_dir: Vector2 = Vector2(-dir_to.y, dir_to.x) * _orbit_sign
	var closing: float = (vessel.linear_velocity - tvel).dot(dir_to)
	var emergency: bool = dist < ram_dist + 65.0
	var retreating: bool = dist < band_min or emergency
	var desired_vel: Vector2 = Vector2.ZERO
	if emergency:
		desired_vel = -dir_to * max_speed * 1.1 + orbit_dir * 0.25 * max_speed
		if dist < ram_dist + 15.0:
			desired_angle = (-dir_to).angle()
	elif retreating:
		desired_vel = -dir_to * max_speed * 0.8 + orbit_dir * 0.35 * max_speed
	elif dist > band_max:
		var closing_speed: float = clampf((dist - band_max) * 1.5, 35.0, max_speed)
		desired_vel = dir_to * closing_speed
	else:
		var mid: float = (band_min + band_max) * 0.5
		var radial: float = clampf((dist - mid) * 0.7, -0.6, 0.6)
		desired_vel = orbit_dir * (0.5 * max_speed) + dir_to * (radial * max_speed)
	var dv_len: float = desired_vel.length()
	if dv_len > 0.001:
		var dv_dir: Vector2 = _avoid_asteroids(pos, desired_vel / dv_len)
		desired_vel = dv_dir * dv_len
	if is_finite(desired_angle):
		_steer_heading(desired_angle)
	_apply_velocity(desired_vel, retreating and closing > 10.0)
	vessel.control["boost"] = false
	if _has_weapons() and dist <= _weapon_range * 1.05:
		var rot: float = vessel.global_rotation
		var fire: Dictionary = _fire_dict()
		for w_v: Variant in _weapons:
			var w: Dictionary = w_v
			if dist > float(w["range"]) * 0.98:
				continue
			var wang: float = rot + float(w["rot"])
			var err: float = absf(wrapf(true_angle - wang, -PI, PI))
			if err <= FIRE_CONE:
				fire[str(w["key"])] = true

func _has_weapons() -> bool:
	return not _weapons.is_empty()

func _approach_point(point: Vector2, stop_dist: float, speed_frac: float, _face_angle: float, _delta: float) -> void:
	var pos: Vector2 = _center()
	var to: Vector2 = point - pos
	var dist: float = to.length()
	if dist <= stop_dist:
		_apply_velocity(Vector2.ZERO, true)
		vessel.control["boost"] = false
		return
	var dir: Vector2 = to / maxf(dist, 0.001)
	dir = _avoid_asteroids(pos, dir)
	if dir.length_squared() > 0.0001:
		_steer_heading(dir.angle())
	var spd: float = minf(_max_speed * speed_frac, maxf(30.0, (dist - stop_dist) * 1.2))
	_apply_velocity(dir * spd, false)
	vessel.control["boost"] = false

func _hold_formation(_delta: float) -> void:
	var pos: Vector2 = _center()
	var lv: Vessel = leader
	if lv == null or not is_instance_valid(lv) or lv.is_queued_for_deletion():
		_approach_point(_player_pos(), 600.0, 0.35, 0.0, 0.0)
		return
	var lc: Vector2 = Targeting.center(lv)
	var side: float = 1.0 if (formation_index & 1) == 0 else -1.0
	var back: float = 170.0 + 55.0 * float(formation_index >> 1)
	var off: Vector2 = Vector2(-back, side * 135.0).rotated(lv.global_rotation)
	var anchor: Vector2 = lc + off
	var to: Vector2 = anchor - pos
	var dist: float = to.length()
	var follow_vel: Vector2 = lv.linear_velocity
	if follow_vel.length() > _max_speed:
		follow_vel = follow_vel.normalized() * _max_speed
	var desired: Vector2 = follow_vel
	if dist > 35.0:
		desired = follow_vel + to.normalized() * clampf(dist * 1.2, 25.0, _max_speed * 0.7)
		if desired.length() > _max_speed:
			desired = desired.normalized() * _max_speed
	if desired.length_squared() > 64.0:
		var vdir: Vector2 = _avoid_asteroids(pos, desired.normalized())
		_steer_heading(vdir.angle())
	else:
		vessel.control["turn"] = 0.0
	_apply_velocity(desired, false)
	vessel.control["boost"] = false
	# Carrier's own speed is capped lower than escorts: let escorts stay close without orbiting far.
	if dist > 500.0 and follow_vel.length() > 5.0:
		_approach_point(anchor, 260.0, 0.75, 0.0, 0.0)

func _orbit_leader(_delta: float) -> void:
	var pos: Vector2 = _center()
	var lv: Vessel = leader
	if lv == null or not is_instance_valid(lv) or lv.is_queued_for_deletion():
		var pp: Vector2 = _player_pos()
		var ang: float = _time * 0.6 + float(formation_index) * 1.7
		var anchor := pp + Vector2(cos(ang), sin(ang)) * 320.0
		_approach_point(anchor, 40.0, 0.6, 0.0, 0.0)
		return
	var lc: Vector2 = Targeting.center(lv)
	var lr: float = maxf(Targeting.radius(lv), 60.0)
	var ang2: float = _time * 0.55 + float(formation_index) * 1.4 + _orbit_sign
	var anchor2: Vector2 = lc + Vector2(cos(ang2), sin(ang2)) * (lr + 150.0)
	var to: Vector2 = anchor2 - pos
	var dist: float = to.length()
	var follow_vel: Vector2 = lv.linear_velocity
	if follow_vel.length() > _max_speed:
		follow_vel = follow_vel.normalized() * _max_speed
	var desired: Vector2 = follow_vel + (to.normalized() * clampf(dist * 1.6, 20.0, _max_speed * 0.9) if dist > 20.0 else Vector2.ZERO)
	if desired.length() > _max_speed:
		desired = desired.normalized() * _max_speed
	if desired.length_squared() > 64.0:
		var vdir: Vector2 = _avoid_asteroids(pos, desired.normalized())
		_steer_heading(vdir.angle())
	else:
		vessel.control["turn"] = 0.0
	_apply_velocity(desired, false)
	vessel.control["boost"] = false
