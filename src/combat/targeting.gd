class_name Targeting
extends RefCounted
## Target helpers shared by AI brains, the player's target state and the HUD.
## A vessel's world position for targeting is the world position of its centre of mass.


## Tiny node holding the player's selected target. `target_next()` (Tab) cycles hostile vessels
## within the player's sensor range; the target is cleared when it dies or leaves that range.
class TargetState extends Node:
	var target: Vessel = null

	func _ready() -> void:
		process_mode = Node.PROCESS_MODE_ALWAYS

	func _unhandled_input(event: InputEvent) -> void:
		if not event.is_action_pressed("target_next"):
			return
		if is_inside_tree() and get_tree().paused:
			return
		target_next()
		if get_viewport() != null:
			get_viewport().set_input_as_handled()

	func _physics_process(_delta: float) -> void:
		if target != null and not is_valid_target(target):
			target = null

	func clear() -> void:
		target = null

	## The vessel currently flown by the player, or null.
	func _player_vessel() -> Vessel:
		if Game.player == null or not is_instance_valid(Game.player):
			return null
		var pv: Variant = Game.player.get("vessel")
		if pv is Vessel and is_instance_valid(pv):
			var v: Vessel = pv
			if v.design != null and not v.is_derelict and not v.is_queued_for_deletion():
				return v
		return null

	## Effective sensor range of the player's vessel (never below 600 px).
	func sensor_range(v: Vessel) -> float:
		if v == null or v.stats.is_empty():
			return 600.0
		return maxf(float(v.stats.get("sensor_range", 0.0)), 600.0)

	func is_valid_target(t: Vessel) -> bool:
		var pv := _player_vessel()
		if pv == null or t == null or not is_instance_valid(t):
			return false
		if t.is_queued_for_deletion() or t.design == null or t.is_derelict:
			return false
		if not C.hostile(pv.team, t.team):
			return false
		return Targeting.center(pv).distance_to(Targeting.center(t)) <= sensor_range(pv)

	## Selects the next hostile vessel (Tab). Returns the new target, or null when none is in range.
	func target_next() -> Vessel:
		var pv := _player_vessel()
		if pv == null:
			target = null
			return null
		if target != null and not is_valid_target(target):
			target = null
		var pos := Targeting.center(pv)
		var rng := sensor_range(pv)
		if target == null:
			target = Targeting.nearest_hostile(pos, pv.team, rng)
		else:
			var nxt := Targeting.cycle(pos, pv.team, rng, target)
			if nxt != null:
				target = nxt
		return target


## World position of a vessel's centre of mass (its "centre" for range checks and aiming).
static func center(v: Vessel) -> Vector2:
	if v == null or not is_instance_valid(v):
		return Vector2.ZERO
	if v.stats.is_empty():
		return v.global_position
	var com_v: Variant = v.stats.get("com", Vector2.ZERO)
	var com: Vector2 = com_v if com_v is Vector2 else Vector2.ZERO
	return v.global_transform * com

## Half-diagonal of a vessel's footprint in world pixels (its bounding radius).
static func radius(v: Vessel) -> float:
	if v == null or not is_instance_valid(v) or v.design == null:
		return 0.0
	var b: Rect2i = v.design.bounds()
	if b.size.x <= 0 or b.size.y <= 0:
		return 0.0
	var w := float(b.size.x * C.PART)
	var h := float(b.size.y * C.PART)
	return 0.5 * sqrt(w * w + h * h)

static func _all_targets() -> Array[Vessel]:
	var out: Array[Vessel] = []
	var loop := Engine.get_main_loop()
	if not (loop is SceneTree):
		return out
	var tree: SceneTree = loop
	for n: Node in tree.get_nodes_in_group("vessels"):
		if not (n is Vessel):
			continue
		var v: Vessel = n
		if not is_instance_valid(v) or v.is_queued_for_deletion():
			continue
		if v.design == null or v.is_derelict:
			continue
		out.append(v)
	return out

## Hostile, living vessels within `max_range` of `pos`, nearest first.
static func in_range(pos: Vector2, team: int, max_range: float) -> Array[Vessel]:
	var out: Array[Vessel] = []
	if max_range <= 0.0:
		return out
	var r2 := max_range * max_range
	for v: Vessel in _all_targets():
		if not C.hostile(team, v.team):
			continue
		if pos.distance_squared_to(center(v)) <= r2:
			out.append(v)
	out.sort_custom(func(a: Vessel, b: Vessel) -> bool:
		return pos.distance_squared_to(center(a)) < pos.distance_squared_to(center(b)))
	return out

## Nearest hostile vessel within `max_range`, optionally ignoring `exclude`.
static func nearest_hostile(pos: Vector2, team: int, max_range: float, exclude: Variant = null) -> Vessel:
	var best: Vessel = null
	var best_d := INF
	var r2 := max_range * max_range
	var ex: Vessel = null
	if exclude is Vessel and is_instance_valid(exclude):
		ex = exclude as Vessel
	for v: Vessel in _all_targets():
		if v == ex:
			continue
		if not C.hostile(team, v.team):
			continue
		var d := pos.distance_squared_to(center(v))
		if d <= r2 and d < best_d:
			best_d = d
			best = v
	return best

## Next hostile vessel in angular order around `pos` after `current` (wraps around).
## When `current` is null / invalid / not in range, returns the nearest hostile in range.
static func cycle(pos: Vector2, team: int, max_range: float, current: Variant) -> Vessel:
	var list: Array[Vessel] = in_range(pos, team, max_range)
	if list.is_empty():
		return null
	var cur: Vessel = null
	if current is Vessel and is_instance_valid(current):
		cur = current as Vessel
	if cur == null:
		return list[0]
	var cur_ang := (center(cur) - pos).angle()
	var best: Vessel = null
	var best_delta := TAU + 1.0
	for v: Vessel in list:
		if v == cur:
			continue
		var ang := (center(v) - pos).angle()
		var delta := wrapf(ang - cur_ang, 0.0, TAU)
		if delta < 0.00001:
			delta = TAU
		if delta < best_delta:
			best_delta = delta
			best = v
	if best == null:
		# Only the current target is in range: keep it selected.
		return cur
	return best
