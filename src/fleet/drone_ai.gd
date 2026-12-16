class_name DroneAI
extends Node
## Order executor for owned AI vessels (drones, escorts, captured ships, stored ships). Lives as a
## child of the vessel and writes `vessel.control` every physics tick, the same protocol Player and
## AIBrain use. Reads the vessel's current order from FleetManager (`order_of(vessel)`) so orders
## issued on the tactical map or through FleetManager.issue_order() take effect immediately.
##
## Orders: move, attack, guard (point or vessel), mine (planet / asteroid field / rock / point),
## salvage (pickup / point / wreck), return (dock back into the carrier), auto (engage hostiles in
## sensor range, otherwise guard the carrier).

const ATTACK_FIRE_CONE := 0.30
const ARRIVE_RADIUS := 36.0

var vessel: Vessel = null
var fleet: FleetManager = null

var _weapons: Array[Dictionary] = []
var _slot_keys: Array[String] = []
var _self_radius: float = 60.0
var _accel_max: float = 100.0
var _max_speed: float = 260.0
var _aim_speed: float = 1000.0
var _weapon_range: float = 0.0
var _attack_band: float = 260.0
var _profile_dirty: bool = true
var _attached: bool = false
var _time: float = 0.0
var _orbit_sign: float = 1.0
var _home_point: Vector2 = Vector2.ZERO
var _has_home: bool = false
var _mine_acc: float = 0.0
var _salvage_acc: float = 0.0
var _wreck_yield: int = 0
var _last_order_type: String = ""
var _reaction: float = 0.0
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
	_home_point = Targeting.center(vessel)
	_has_home = true
	_profile_dirty = true

func _on_structure_changed() -> void:
	_profile_dirty = true

# --- profile -----------------------------------------------------------------------------------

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
			# Unbound weapon: bind to the primary slot so the weapon controller can fire it.
			key = "part_1"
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
	var cap: float = FleetData.drone_num("max_speed", 300.0)
	_max_speed = clampf(base_acc * 1.5, 80.0, maxf(cap, 80.0))
	var band: float = FleetData.drone_num("attack_band", 260.0)
	if _weapon_range > 1.0:
		band = clampf(_weapon_range * 0.62, 110.0, 700.0)
	_attack_band = band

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

func _has_weapons() -> bool:
	return not _weapons.is_empty()

# --- control helpers ---------------------------------------------------------------------------

func _center() -> Vector2:
	return Targeting.center(vessel)

func _apply_dead() -> void:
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

func _hold_position() -> void:
	if vessel == null or not is_instance_valid(vessel):
		return
	vessel.control["thrust"] = Vector2.ZERO
	vessel.control["turn"] = 0.0
	vessel.control["boost"] = false
	vessel.control["brake"] = vessel.linear_velocity.length() > 10.0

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
	var look: float = 260.0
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
		var min_d: float = ar + _self_radius + 60.0
		var rel: Vector2 = pos - ap
		var d: float = rel.length()
		if d < 0.001:
			rel = -out
			d = 1.0
		if d < min_d:
			push_total += (rel / d) * ((min_d - d) / min_d) * 2.0
		var to_a: Vector2 = ap - pos
		var along: float = to_a.dot(out)
		if along > -min_d * 0.1 and along < look + min_d:
			var perp_vec: Vector2 = to_a - out * along
			var perp: float = perp_vec.length()
			var danger: float = ar + _self_radius + 50.0
			if perp < danger:
				var side := Vector2(-out.y, out.x)
				if perp > 1.0:
					side = perp_vec / perp
				var near_f: float = 1.0 - clampf(along / (look + min_d), 0.0, 1.0)
				push_total += (-side) * ((danger - perp) / danger) * 1.5 * (0.4 + 0.6 * near_f)
	var res: Vector2 = out + push_total
	if res.length_squared() < 0.0001:
		res = out
	if not is_finite(res.x) or not is_finite(res.y):
		return out
	return res.normalized()

func _fly_to_point(point: Vector2, speed: float, stop_dist: float) -> void:
	var pos: Vector2 = _center()
	var to: Vector2 = point - pos
	var dist: float = to.length()
	if dist <= stop_dist:
		_hold_position()
		return
	var dir: Vector2 = to / maxf(dist, 0.001)
	dir = _avoid_asteroids(pos, dir)
	if dir.length_squared() > 0.0001:
		_steer_heading(dir.angle())
	var spd: float = minf(maxf(speed, 30.0), maxf(30.0, (dist - stop_dist) * 1.4))
	_apply_velocity(dir * spd, false)
	vessel.control["boost"] = false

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
	# The player directly pilots this vessel: never fight the player's controls.
	if Game.player != null and is_instance_valid(Game.player):
		var pv: Variant = Game.player.get("vessel")
		if pv == vessel:
			return
	if vessel.is_derelict or vessel.team != C.TEAM_PLAYER:
		_apply_dead()
		return
	if fleet == null or not is_instance_valid(fleet):
		fleet = FleetManager.current()
		if fleet == null:
			_apply_dead()
			return
	if not fleet.is_owned(vessel):
		_apply_dead()
		return
	var order: Dictionary = fleet.order_of(vessel)
	var t: String = DroneOrders.type_of(order)
	if t != _last_order_type:
		_last_order_type = t
		_mine_acc = 0.0
		_salvage_acc = 0.0
		_wreck_yield = 0
		_reaction = 0.2
	_clear_fire()
	if _reaction > 0.0:
		_reaction = maxf(0.0, _reaction - delta)
	match t:
		DroneOrders.MOVE:
			_tick_move(order)
		DroneOrders.ATTACK:
			var tv: Variant = order.get("target", null)
			if not _tick_attack(tv, delta):
				_hold_position()
		DroneOrders.GUARD:
			_tick_guard(order, delta)
		DroneOrders.MINE:
			_tick_mine(order, delta)
		DroneOrders.SALVAGE:
			_tick_salvage(order, delta)
		DroneOrders.RETURN:
			_tick_return(order, delta)
		DroneOrders.AUTO:
			_tick_auto(delta)
		_:
			_hold_position()

# --- move --------------------------------------------------------------------------------------

func _tick_move(order: Dictionary) -> void:
	var tv: Variant = order.get("target", Vector2.ZERO)
	var point: Vector2 = tv if tv is Vector2 else Vector2.ZERO
	if not is_finite(point.x) or not is_finite(point.y):
		_hold_position()
		return
	_fly_to_point(point, _max_speed * 0.8, ARRIVE_RADIUS)

# --- attack ------------------------------------------------------------------------------------

func _tick_attack(tv: Variant, delta: float) -> bool:
	if not is_instance_valid(tv) or not (tv is Vessel):
		return false
	var target: Vessel = tv as Vessel
	if target == vessel or target.is_queued_for_deletion() or target.design == null:
		return false
	return _fight_target(target, delta)

func _fight_target(target: Vessel, delta: float) -> bool:
	if target == null or not is_instance_valid(target) or target.is_queued_for_deletion() or target.design == null:
		return false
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
	var lead_time: float = dist / maxf(_aim_speed, 200.0)
	var lead: Vector2 = tcenter + tvel * lead_time
	var true_angle: float = (lead - pos).angle()
	var own_dps: float = float(vessel.stats.get("dps", 0.0))
	var target_armed: bool = false
	if target.stats != null:
		target_armed = float(target.stats.get("dps", 0.0)) > 0.01
	var t_radius: float = Targeting.radius(target)
	var ram_dist: float = _self_radius + t_radius + 70.0
	var max_speed: float = _max_speed
	var orbit_dir: Vector2 = Vector2(-dir_to.y, dir_to.x) * _orbit_sign
	var closing: float = (vessel.linear_velocity - tvel).dot(dir_to)
	var band_min: float = maxf(_attack_band * 0.65, 90.0)
	var band_max: float = maxf(_attack_band, band_min + 50.0)
	var emergency: bool = dist < ram_dist + 65.0
	var retreating: bool = dist < band_min or emergency
	var desired_vel: Vector2 = Vector2.ZERO
	var desired_angle: float = true_angle
	if own_dps <= 0.01 and not target_armed and not _has_weapons():
		# Unarmed drone ordered to attack: hold off at a safe distance instead of ramming.
		desired_vel = -dir_to * max_speed * 0.5 + orbit_dir * 0.2 * max_speed
		desired_angle = true_angle
	elif emergency:
		desired_vel = -dir_to * max_speed * 1.1 + orbit_dir * 0.25 * max_speed
		if dist < ram_dist + 15.0:
			desired_angle = (-dir_to).angle()
	elif retreating:
		desired_vel = -dir_to * max_speed * 0.8 + orbit_dir * 0.35 * max_speed
	elif dist > band_max:
		var closing_speed: float = clampf((dist - band_max) * 1.6, 35.0, max_speed)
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
	if _reaction <= 0.0 and _has_weapons() and dist <= _weapon_range * 1.05:
		var rot: float = vessel.global_rotation
		var fire: Dictionary = _fire_dict()
		for w_v: Variant in _weapons:
			var w: Dictionary = w_v
			if dist > float(w["range"]) * 0.98:
				continue
			var wang: float = rot + float(w["rot"])
			var err: float = absf(wrapf(true_angle - wang, -PI, PI))
			if err <= ATTACK_FIRE_CONE:
				fire[str(w["key"])] = true
	return true

# --- guard / auto ------------------------------------------------------------------------------

func _guard_anchor(point: Vector2, follow: Vessel) -> Vector2:
	if follow != null and is_instance_valid(follow) and not follow.is_queued_for_deletion() and follow != vessel:
		var off := Vector2(-120.0 - 30.0 * float(get_instance_id() % 2), 105.0 * _orbit_sign)
		return Targeting.center(follow) + off.rotated(follow.global_rotation)
	return point

func _station_keep(point: Vector2, follow: Vessel) -> void:
	var pos: Vector2 = _center()
	var anchor: Vector2 = _guard_anchor(point, follow)
	var follow_vel: Vector2 = Vector2.ZERO
	if follow != null and is_instance_valid(follow) and follow != vessel:
		follow_vel = follow.linear_velocity
		if not is_finite(follow_vel.x) or not is_finite(follow_vel.y):
			follow_vel = Vector2.ZERO
	var to: Vector2 = anchor - pos
	var dist: float = to.length()
	var desired: Vector2 = follow_vel
	var guard_r: float = FleetData.drone_num("guard_radius", 150.0)
	var hold_r: float = minf(40.0, guard_r * 0.35)
	if dist > hold_r:
		desired = follow_vel + to.normalized() * clampf(dist * 1.3, 25.0, _max_speed * 0.8)
		var max_v: float = _max_speed
		if desired.length() > max_v:
			desired = desired.normalized() * max_v
	if desired.length_squared() > 64.0:
		var vdir: Vector2 = _avoid_asteroids(pos, desired.normalized())
		_steer_heading(vdir.angle())
	else:
		vessel.control["turn"] = 0.0
	_apply_velocity(desired, follow == null)
	vessel.control["boost"] = false
	if follow == null and desired.length_squared() <= 64.0 and vessel.linear_velocity.length() > 8.0:
		vessel.control["brake"] = true

func _tick_guard(order: Dictionary, delta: float) -> void:
	var tv: Variant = order.get("target", Vector2.ZERO)
	var follow: Vessel = null
	var point: Vector2 = Vector2.ZERO
	if is_instance_valid(tv) and tv is Vessel:
		follow = tv as Vessel
		point = Targeting.center(follow)
	elif tv is Vector2:
		point = tv
	else:
		point = _home_point if _has_home else _center()
	if not is_finite(point.x) or not is_finite(point.y):
		_hold_position()
		return
	if _has_weapons():
		var engage_range: float = FleetData.drone_num("guard_engage_range", 720.0)
		var hostile: Vessel = Targeting.nearest_hostile(_center(), vessel.team, engage_range)
		if hostile != null and hostile != follow:
			if _fight_target(hostile, delta):
				return
	_station_keep(point, follow)

func _tick_auto(delta: float) -> void:
	var range: float = maxf(float(vessel.stats.get("sensor_range", 0.0)), FleetData.drone_num("auto_min_range", 700.0))
	var hostile: Vessel = Targeting.nearest_hostile(_center(), vessel.team, range)
	if hostile != null and _has_weapons():
		if _fight_target(hostile, delta):
			return
	var carrier: Vessel = null
	if fleet != null and is_instance_valid(fleet):
		carrier = fleet.carrier_of(vessel)
	if carrier == null or not is_instance_valid(carrier) or carrier == vessel:
		var pv: Variant = Game.player.get("vessel") if (Game.player != null and is_instance_valid(Game.player)) else null
		if is_instance_valid(pv) and pv is Vessel and pv != vessel:
			carrier = pv as Vessel
	var point: Vector2 = _home_point if _has_home else _center()
	if carrier != null and is_instance_valid(carrier):
		point = Targeting.center(carrier)
	_station_keep(point, carrier)

# --- mining ------------------------------------------------------------------------------------

func _drill_bonus() -> float:
	if vessel == null or vessel.design == null:
		return 0.0
	var bonus: float = 0.0
	for uid_v: Variant in vessel.design.parts:
		var p: Dictionary = vessel.design.parts[uid_v]
		var def: Dictionary = DB.parts.get(str(p.get("def", "")), {})
		var dv: Variant = def.get("drill", 0.0)
		if (dv is float or dv is int) and float(dv) > 0.0:
			bonus += maxf(1.0, float(dv))
	return bonus

func _mine_point_for(host: Object, tv: Variant) -> Vector2:
	if host == null or not is_instance_valid(host):
		return Vector2.INF
	if host.has_method("mine_tile"):
		if host.has_method("ensure_generated"):
			host.call("ensure_generated")
		var blobs_v: Variant = host.get("blobs")
		if blobs_v is Array and not (blobs_v as Array).is_empty():
			var ctr: Vector2 = Vector2.ZERO
			if host is Node2D:
				ctr = (host as Node2D).global_position
			var cv: Variant = host.get("center")
			if cv is Vector2:
				ctr = cv as Vector2
			var blob_v: Variant = (blobs_v as Array)[0]
			if blob_v is Dictionary:
				var bc_v: Variant = (blob_v as Dictionary).get("center", null)
				if bc_v is Vector2:
					# AsteroidFieldNode blobs store their centre in world coordinates.
					var bcw: Vector2 = bc_v as Vector2
					if bcw.distance_to(ctr) > maxf(float((blob_v as Dictionary).get("radius", 300.0)) * 2.0, 1000.0):
						return ctr + bcw
					return bcw
			return ctr
		var cv2: Variant = host.get("center")
		if cv2 is Vector2:
			return cv2 as Vector2
		if host is Node2D:
			return (host as Node2D).global_position
		return Vector2.ZERO
	if host is Node2D:
		return (host as Node2D).global_position
	if tv is Vector2:
		return tv as Vector2
	return Vector2.INF

func _find_mine_host_near(point: Vector2) -> Object:
	if not is_finite(point.x) or not is_finite(point.y):
		return null
	if not is_inside_tree():
		return null
	for n_v: Node in get_tree().get_nodes_in_group("asteroids"):
		if is_instance_valid(n_v) and n_v is Node2D:
			var rv: Variant = n_v.get("radius")
			var ar: float = float(rv) if (rv is float or rv is int) else 80.0
			if (n_v as Node2D).global_position.distance_to(point) <= ar + 300.0:
				return n_v as Object
	var sys_v: Variant = Game.system
	if sys_v is StarSystem and is_instance_valid(sys_v):
		var sys := sys_v as StarSystem
		var fields_v: Variant = sys.get("fields")
		if fields_v is Array:
			for f_v: Variant in (fields_v as Array):
				if is_instance_valid(f_v) and f_v is Node2D:
					var ctr_v: Variant = f_v.get("center")
					var ctr: Vector2 = ctr_v if ctr_v is Vector2 else (f_v as Node2D).global_position
					var fr_v: Variant = f_v.get("field_radius")
					var fr: float = float(fr_v) if (fr_v is float or fr_v is int) else 1200.0
					if ctr.distance_to(point) <= fr + 300.0:
						return f_v as Object
		var planets_v: Variant = sys.get("planet_nodes")
		if planets_v is Array:
			for p_v: Variant in (planets_v as Array):
				if is_instance_valid(p_v) and p_v is Node2D:
					if p_v.has_method("contains_world") and bool(p_v.call("contains_world", point)):
						return p_v as Object
	var world_v: Variant = Game.world
	if is_instance_valid(world_v) and world_v is Node2D:
		var pl_v: Variant = (world_v as Object).get("planet_nodes")
		if pl_v is Array:
			for p2_v: Variant in (pl_v as Array):
				if is_instance_valid(p2_v) and p2_v is Node2D and p2_v.has_method("contains_world") and bool(p2_v.call("contains_world", point)):
					return p2_v as Object
	return null

func _gain_resources(drops: Dictionary) -> void:
	if drops.is_empty() or vessel == null or not is_instance_valid(vessel):
		return
	var inv: Inventory = Inventory.current()
	for k_v: Variant in drops.keys():
		var id: String = str(k_v)
		var qty: int = int(drops[k_v])
		if qty <= 0:
			continue
		var took: int = vessel.add_cargo(id, qty)
		var left: int = qty - took
		if left > 0 and inv != null:
			if not id.begins_with("part:"):
				left -= inv.add(id, left)
		if left > 0:
			# No cargo bay / no bank: keep the yield on the hull so salvage and mining never
			# silently vanish for tiny unarmed drones.
			vessel.cargo[id] = int(vessel.cargo.get(id, 0)) + left

func _tick_mine(order: Dictionary, delta: float) -> void:
	var tv: Variant = order.get("target", null)
	var host: Object = null
	var point: Vector2 = Vector2.INF
	if tv is Vector2:
		point = tv as Vector2
		host = _find_mine_host_near(point)
	elif tv is Object and is_instance_valid(tv):
		host = tv as Object
		point = _mine_point_for(host, tv)
	elif tv is Dictionary:
		var pv: Variant = (tv as Dictionary).get("pos", null)
		if pv is Vector2:
			point = pv as Vector2
			host = _find_mine_host_near(point)
	if host == null or not is_finite(point.x) or not is_finite(point.y):
		_hold_position()
		return
	var pos: Vector2 = _center()
	var dist: float = pos.distance_to(point)
	var mine_range: float = FleetData.drone_num("mine_range", 140.0)
	# Keep clear of solid rock: field blobs / arena rocks are mined from just outside their hull.
	if host.has_method("mine_tile"):
		var blobs_v: Variant = host.get("blobs")
		if blobs_v is Array and not (blobs_v as Array).is_empty():
			var bl0_v: Variant = (blobs_v as Array)[0]
			if bl0_v is Dictionary:
				var br: float = float((bl0_v as Dictionary).get("radius", 100.0))
				mine_range = maxf(mine_range, br + 110.0)
	else:
		var rr_v: Variant = host.get("radius")
		if rr_v is float or rr_v is int:
			mine_range = maxf(mine_range, float(rr_v) + 100.0)
	if dist > mine_range:
		_fly_to_point(point, _max_speed * 0.7, mine_range * 0.75)
		return
	# Face the work point and hold station.
	if dist > 0.5:
		_steer_heading((point - pos).angle())
	else:
		vessel.control["turn"] = 0.0
	_apply_velocity(Vector2.ZERO, true)
	vessel.control["boost"] = false
	_mine_acc += delta
	var tick: float = maxf(FleetData.drone_num("mine_tick", 0.2), 0.05)
	var guard := 0
	while _mine_acc >= tick and guard < 6:
		guard += 1
		_mine_acc -= tick
		_mine_once(host, point)

func _mine_once(host: Object, point: Vector2) -> void:
	if host == null or not is_instance_valid(host):
		return
	if not host.has_method("mine_tile"):
		# Arena rocks have no tile grid: mine them directly into ore yields.
		var ore_pick: Array[String] = ["ferrite_ore", "copper_ore", "silicate"]
		var idx: int = posmod(int(_time * 2.0) + get_instance_id(), ore_pick.size())
		var drops: Dictionary = {ore_pick[idx]: 1}
		_gain_resources(drops)
		Ev.emit("fleet_mined", {"vessel": vessel, "drops": drops, "pos": point})
		return
	var power: float = FleetData.drone_num("mine_power", 1.0) + _drill_bonus()
	var res_v: Variant = host.call("mine_tile", point, power)
	if not (res_v is Dictionary):
		return
	var res: Dictionary = res_v as Dictionary
	if not bool(res.get("broken", false)):
		return
	var drops: Dictionary = {}
	var multi_v: Variant = res.get("drops", null)
	if multi_v is Dictionary and not (multi_v as Dictionary).is_empty():
		for k_v: Variant in (multi_v as Dictionary):
			drops[str(k_v)] = int((multi_v as Dictionary)[k_v])
	else:
		var drop_id: String = str(res.get("drop", ""))
		if drop_id != "":
			var broken_tid: int = int(res.get("tile", 0))
			var hard: int = int(DB.tile(broken_tid).get("hard", 1))
			drops[drop_id] = 1 + (1 if hard >= 4 else 0)
	if drops.is_empty():
		return
	_gain_resources(drops)
	Ev.emit("fleet_mined", {"vessel": vessel, "drops": drops, "pos": point})

# --- salvage -----------------------------------------------------------------------------------

func _salvage_node() -> Node:
	var cv: Variant = Game.combat
	if cv != null and is_instance_valid(cv) and cv is Object:
		var sv: Variant = (cv as Object).get("salvage")
		if is_instance_valid(sv) and sv is Node:
			return sv as Node
	return null

func _nearest_pickup(pos: Vector2, radius: float) -> Dictionary:
	var salv := _salvage_node()
	if salv == null:
		return {}
	var arr_v: Variant = salv.get("pickups")
	if not (arr_v is Array):
		return {}
	var best: Dictionary = {}
	var best_d: float = radius
	for pk_v: Variant in (arr_v as Array):
		if not (pk_v is Dictionary):
			continue
		var pk: Dictionary = pk_v as Dictionary
		var pv: Variant = pk.get("pos", null)
		if not (pv is Vector2):
			continue
		var d: float = pos.distance_to(pv as Vector2)
		if d <= best_d:
			best_d = d
			best = pk
	return best

func _pickup_alive(pickup: Dictionary) -> bool:
	var salv := _salvage_node()
	if salv == null:
		return false
	var arr_v: Variant = salv.get("pickups")
	if not (arr_v is Array):
		return false
	for pk_v: Variant in (arr_v as Array):
		if pk_v is Dictionary and is_same(pk_v, pickup):
			return true
	return false

func _try_collect_pickup(pickup: Dictionary) -> bool:
	var salv := _salvage_node()
	if salv == null:
		return false
	var arr_v: Variant = salv.get("pickups")
	if not (arr_v is Array):
		return false
	var arr: Array = arr_v as Array
	var idx := -1
	for i in arr.size():
		if arr[i] is Dictionary and is_same(arr[i], pickup):
			idx = i
			break
	if idx < 0:
		return false
	var items_v: Variant = pickup.get("items", {})
	var items: Dictionary = items_v if items_v is Dictionary else {}
	var got: Dictionary = {}
	var inv: Inventory = Inventory.current()
	for id_v: Variant in items.keys():
		var id: String = str(id_v)
		var qty: int = int(items[id_v])
		if qty <= 0:
			items.erase(id_v)
			continue
		var initial: int = qty
		var took: int = vessel.add_cargo(id, qty)
		var left: int = qty - took
		if left > 0 and inv != null and not id.begins_with("part:"):
			left -= inv.add(id, left)
		if left > 0:
			# No cargo bay / no bank: store the yield on the hull so salvage never vanishes.
			vessel.cargo[id] = int(vessel.cargo.get(id, 0)) + left
			left = 0
		var moved: int = initial - left
		if moved > 0:
			got[id] = int(got.get(id, 0)) + moved
		if left > 0:
			items[id_v] = left
		else:
			items.erase(id_v)
	if not got.is_empty():
		Ev.emit("cargo_collected", {"vessel": vessel, "items": got})
	if items.is_empty():
		if salv.has_method("_remove_at"):
			salv.call("_remove_at", idx)
		else:
			var spr_v: Variant = pickup.get("sprite", null)
			if spr_v != null and is_instance_valid(spr_v) and spr_v is Node:
				(spr_v as Node).queue_free()
			arr.remove_at(idx)
		return true
	return false

func _tick_salvage(order: Dictionary, delta: float) -> void:
	var tv: Variant = order.get("target", null)
	var pos: Vector2 = _center()
	var salvage_range: float = FleetData.drone_num("salvage_range", 80.0)
	if tv is Dictionary:
		var pickup: Dictionary = tv as Dictionary
		if not _pickup_alive(pickup):
			_hold_position()
			return
		var pv: Variant = pickup.get("pos", Vector2.INF)
		if not (pv is Vector2):
			_hold_position()
			return
		var point: Vector2 = pv as Vector2
		if pos.distance_to(point) > salvage_range:
			_fly_to_point(point, _max_speed * 0.75, salvage_range * 0.6)
			return
		_hold_position()
		_try_collect_pickup(pickup)
		return
	var target_pos: Vector2 = Vector2.INF
	if is_instance_valid(tv) and tv is Vessel:
		target_pos = Targeting.center(tv as Vessel)
	elif is_instance_valid(tv) and tv is Node2D:
		target_pos = (tv as Node2D).global_position
	elif tv is Vector2:
		target_pos = tv as Vector2
	if not is_finite(target_pos.x) or not is_finite(target_pos.y):
		_hold_position()
		return
	if pos.distance_to(target_pos) > salvage_range * 1.5:
		_fly_to_point(target_pos, _max_speed * 0.75, salvage_range)
		return
	_hold_position()
	_salvage_acc += delta
	var tick: float = maxf(FleetData.drone_num("salvage_tick", 0.25), 0.05)
	var guard := 0
	while _salvage_acc >= tick and guard < 4:
		guard += 1
		_salvage_acc -= tick
		var pk: Dictionary = _nearest_pickup(pos, maxf(salvage_range, 140.0))
		if not pk.is_empty():
			_try_collect_pickup(pk)
			continue
		if is_instance_valid(tv) and tv is Vessel and (tv as Vessel).is_derelict and _wreck_yield < 6:
			_wreck_yield += 1
			var drops: Dictionary = {"ferrite_plate": 1}
			_gain_resources(drops)
			Ev.emit("fleet_salvaged", {"vessel": vessel, "target": tv, "drops": drops, "pos": target_pos})

# --- return ------------------------------------------------------------------------------------

func _tick_return(order: Dictionary, delta: float) -> void:
	var cv: Variant = order.get("carrier", null)
	var carrier: Vessel = null
	if is_instance_valid(cv) and cv is Vessel:
		carrier = cv as Vessel
	elif fleet != null and is_instance_valid(fleet):
		carrier = fleet.carrier_of(vessel)
	if carrier == null or not is_instance_valid(carrier) or carrier == vessel or carrier.is_queued_for_deletion():
		_hold_position()
		return
	var recover_range: float = FleetData.drone_num("recover_range", 420.0)
	var pos: Vector2 = _center()
	var ccenter: Vector2 = Targeting.center(carrier)
	var d: float = pos.distance_to(ccenter)
	if d > recover_range:
		_fly_to_point(ccenter, _max_speed * 0.8, recover_range * 0.7)
		return
	_hold_position()
	if fleet == null or not is_instance_valid(fleet):
		return
	var ok: bool = false
	if vessel.kind == "drone":
		ok = fleet.recover_drone(vessel)
	else:
		ok = fleet.recover_ship(vessel)
	if ok:
		_settle_and_die()
		return
	if d > recover_range * 0.45:
		_fly_to_point(ccenter, _max_speed * 0.6, recover_range * 0.4)

func _settle_and_die() -> void:
	if vessel != null and is_instance_valid(vessel):
		_apply_dead()
	set_physics_process(false)
