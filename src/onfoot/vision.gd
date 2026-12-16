class_name Vision
extends RefCounted
## Stealth vision helpers for on-foot crew (Milestone 3).
##
## Sight is a 2D cone (60 degree half-angle around the observer's facing) with a short "sense"
## radius, affected by room lighting, sneaking, smoke and the observer's combat state.
## All helpers are static and allocation-light; hot callers (CrewBrain) gate on cheap range /
## field-of-view checks before asking the interior for a line of sight.

const BASE_RANGE := 190.0
const FOV_HALF_ANGLE_DEG := 60.0
const FOV_COS := 0.5                  # cos(60 deg)
const SENSE_RADIUS := 22.0
const DARK_RANGE_MULT := 0.45
const SNEAK_RANGE_MULT := 0.6
const COMBAT_RANGE_MULT := 1.3
const SMOKE_SIGHT := 24.0
const SHOT_EXPOSURE_TIME := 0.6
const BODY_RANGE := 190.0

# Exposure multipliers.
const EXPOSURE_LIT := 1.0
const EXPOSURE_DARK := 0.4
const EXPOSURE_SNEAK_MULT := 0.5
const EXPOSURE_SPRINT_MULT := 1.4
const EXPOSURE_SHOT_MULT := 2.0
const EXPOSURE_FIRE_MULT := 3.0

static func _room_dict(interior: ShipInterior, ch: Character) -> Dictionary:
	if interior == null or ch == null:
		return {}
	var rid: int = interior.room_at(ch.interior_pos)
	if rid < 0:
		return {}
	var rooms: Dictionary = interior.rooms
	if not rooms.has(rid):
		return {}
	var rv: Variant = rooms[rid]
	if rv is Dictionary:
		return rv as Dictionary
	return {}

## True while the observer is in the "combat" state (set by CrewBrain as meta "in_combat").
static func _observer_in_combat(observer: Character) -> bool:
	if observer == null or not is_instance_valid(observer):
		return false
	return bool(observer.get_meta("in_combat", false))

static func _in_field_of_view(observer: Character, target_local: Vector2, dist: float) -> bool:
	if dist <= SENSE_RADIUS:
		return true
	if dist < 0.0001:
		return true
	var to_target: Vector2 = target_local - observer.interior_pos
	if to_target.length_squared() < 1e-8:
		return true
	var fwd: Vector2 = Vector2.RIGHT.rotated(observer.facing)
	return fwd.dot(to_target / dist) >= FOV_COS - 0.000001

## Effective sight range from `observer` to `target` (before smoke, which is a hard 24 px cap).
static func sight_range(observer: Character, target: Character, interior: ShipInterior) -> float:
	if observer == null or target == null or not is_instance_valid(observer) or not is_instance_valid(target):
		return 0.0
	var r := BASE_RANGE
	var room: Dictionary = _room_dict(interior, target)
	if not room.is_empty() and not bool(room.get("lit", true)):
		r *= DARK_RANGE_MULT
	if target.sneaking:
		r *= SNEAK_RANGE_MULT
	if _observer_in_combat(observer):
		r *= COMBAT_RANGE_MULT
	return r

## Whether `observer` can see `target` inside `interior` right now.
static func can_see(observer: Character, target: Character, interior: ShipInterior) -> bool:
	if observer == null or target == null or interior == null:
		return false
	if not is_instance_valid(observer) or not is_instance_valid(target):
		return false
	if not observer.alive or not target.alive:
		return false
	if observer == target:
		return false
	if observer.vessel == null or observer.vessel != target.vessel:
		return false
	var dist: float = observer.interior_pos.distance_to(target.interior_pos)
	var max_range: float = sight_range(observer, target, interior)
	if dist > max_range:
		return false
	# Smoke in the target's room blocks sight beyond 24 px.
	var room: Dictionary = _room_dict(interior, target)
	if not room.is_empty() and float(room.get("smoke", 0.0)) > 0.0 and dist > SMOKE_SIGHT:
		return false
	if not _in_field_of_view(observer, target.interior_pos, dist):
		return false
	return interior.line_of_sight(observer.eye_local(), target.interior_pos)

## How noticeable `target` is (multiplies how fast awareness rises).
static func exposure(target: Character, interior: ShipInterior) -> float:
	if target == null or not is_instance_valid(target):
		return 0.0
	var e := EXPOSURE_LIT
	var room: Dictionary = _room_dict(interior, target)
	if not room.is_empty() and not bool(room.get("lit", true)):
		e = EXPOSURE_DARK
	if target.sneaking:
		e *= EXPOSURE_SNEAK_MULT
	if target.sprinting:
		e *= EXPOSURE_SPRINT_MULT
	if Game.time - target.last_shot_time <= SHOT_EXPOSURE_TIME:
		e *= EXPOSURE_SHOT_MULT
	if _standing_in_fire(target, interior, room):
		e *= EXPOSURE_FIRE_MULT
	return e

static func _standing_in_fire(target: Character, interior: ShipInterior, room: Dictionary) -> bool:
	if interior == null or room.is_empty():
		return false
	var fv: Variant = room.get("fire", null)
	if not (fv is Dictionary):
		return false
	var fire: Dictionary = fv
	if fire.is_empty():
		return false
	var tile := Vector2i(floori(target.interior_pos.x / float(C.ITILE)), floori(target.interior_pos.y / float(C.ITILE)))
	if not fire.has(tile):
		return false
	var left_v: Variant = fire[tile]
	return (left_v is float or left_v is int) and float(left_v) > 0.0

## True when `observer` can see a dead or knocked-out crewmate lying in view.
static func sees_body(observer: Character, body: Character, interior: ShipInterior) -> bool:
	if observer == null or body == null or interior == null:
		return false
	if not is_instance_valid(observer) or not is_instance_valid(body):
		return false
	if observer == body:
		return false
	if not observer.alive or observer.knocked_out:
		return false
	if body.alive and not body.knocked_out:
		return false
	if observer.vessel == null or observer.vessel != body.vessel:
		return false
	if body.team != observer.team:
		return false
	var dist: float = observer.interior_pos.distance_to(body.interior_pos)
	var max_range := BODY_RANGE
	if _observer_in_combat(observer):
		max_range *= COMBAT_RANGE_MULT
	var room: Dictionary = _room_dict(interior, body)
	if not room.is_empty():
		if not bool(room.get("lit", true)):
			max_range *= DARK_RANGE_MULT
		if float(room.get("smoke", 0.0)) > 0.0 and dist > SMOKE_SIGHT:
			return false
	if dist > max_range:
		return false
	if not _in_field_of_view(observer, body.interior_pos, dist):
		return false
	return interior.line_of_sight(observer.eye_local(), body.interior_pos)
