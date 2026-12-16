class_name DroneOrders
extends RefCounted
## Drone / owned-ship order constants, validation, normalisation and labels shared by
## FleetManager, DroneAI, the tactical map and UI panels.

const MOVE := "move"
const ATTACK := "attack"
const GUARD := "guard"
const MINE := "mine"
const SALVAGE := "salvage"
const RETURN := "return"
const AUTO := "auto"

const TYPES: Array[String] = [MOVE, ATTACK, GUARD, MINE, SALVAGE, RETURN, AUTO]
## Tactical map action keys (physical key code -> order action). Keep in sync with data/fleet.json.
const TACTICAL_KEY_ACTIONS: Dictionary = {
	"guard": "guard",
	"mine": "mine",
	"salvage": "salvage",
	"return": "return",
	"auto": "auto",
	"take_control": "take_control",
}

static func is_valid_type(t: String) -> bool:
	return TYPES.has(t)

## Validates and normalises an order dictionary for `vessel` (optional). Empty dictionary is
## returned when the order is not valid, so callers can check `if normalized.is_empty()`.
static func normalize(order: Dictionary, vessel: Vessel = null) -> Dictionary:
	if order.is_empty():
		return {}
	var tv: Variant = order.get("type", null)
	if not (tv is String or tv is StringName):
		return {}
	var t := str(tv)
	if not is_valid_type(t):
		return {}
	match t:
		MOVE:
			var p_v: Variant = order.get("target", null)
			var p: Variant = _point_or_null(p_v, false)
			if p == null:
				return {}
			return {"type": MOVE, "target": p}
		ATTACK:
			var av: Variant = order.get("target", null)
			if not is_instance_valid(av) or not (av is Vessel):
				return {}
			var at: Vessel = av as Vessel
			if vessel != null and at == vessel:
				return {}
			if at.is_queued_for_deletion() or at.design == null:
				return {}
			return {"type": ATTACK, "target": at}
		GUARD:
			var gv: Variant = order.get("target", Vector2.ZERO)
			if is_instance_valid(gv) and gv is Vessel:
				var gt: Vessel = gv as Vessel
				if vessel != null and gt == vessel:
					return {"type": GUARD, "target": Targeting.center(vessel)}
				if gt.is_queued_for_deletion():
					return {}
				return {"type": GUARD, "target": gt}
			var gp: Variant = _point_or_null(gv, true)
			if gp == null:
				return {}
			return {"type": GUARD, "target": gp}
		MINE:
			return _normalize_target_order(MINE, order)
		SALVAGE:
			var sv: Variant = order.get("target", null)
			if sv is Dictionary:
				if not (sv as Dictionary).has("pos"):
					return {}
				return {"type": SALVAGE, "target": sv}
			if sv is Vector2 or (is_instance_valid(sv) and (sv is Vessel or sv is Node2D)):
				return _normalize_target_order(SALVAGE, order)
			# Optional: salvage whatever pickup is nearest to this point.
			var sp: Variant = _point_or_null(sv, false)
			if sp == null:
				return {}
			return {"type": SALVAGE, "target": sp}
		RETURN:
			if order.has("carrier"):
				var cv: Variant = order.get("carrier", null)
				if not is_instance_valid(cv) or not (cv is Vessel):
					return {}
				var carrier: Vessel = cv as Vessel
				if vessel != null and carrier == vessel:
					return {}
				if carrier.is_queued_for_deletion():
					return {}
				return {"type": RETURN, "carrier": carrier}
			return {"type": RETURN}
		AUTO:
			return {"type": AUTO}
	return {}

static func _normalize_target_order(t: String, order: Dictionary) -> Dictionary:
	var tv: Variant = order.get("target", null)
	if tv is Vector2:
		var p: Vector2 = tv
		if not _finite(p):
			return {}
		return {"type": t, "target": p}
	if is_instance_valid(tv) and tv is Node:
		return {"type": t, "target": tv}
	if tv is Dictionary:
		if not (tv as Dictionary).has("pos"):
			return {}
		return {"type": t, "target": tv}
	return {}

static func _point_or_null(v: Variant, allow_zero_default: bool = false) -> Variant:
	if v is Vector2:
		return v if _finite(v as Vector2) else null
	if is_instance_valid(v) and v is Vessel:
		return Targeting.center(v as Vessel)
	if is_instance_valid(v) and v is Node2D:
		return (v as Node2D).global_position
	if allow_zero_default and v == null:
		return Vector2.ZERO
	return null

static func _finite(p: Vector2) -> bool:
	return is_finite(p.x) and is_finite(p.y)

static func type_of(order: Dictionary) -> String:
	var tv: Variant = order.get("type", "")
	if tv is String or tv is StringName:
		var t := str(tv)
		return t if is_valid_type(t) else ""
	return ""

static func order_keys() -> Dictionary:
	var src := FleetData.section("tactical")
	var kv: Variant = src.get("order_keys", null)
	if kv is Dictionary:
		var out: Dictionary = {}
		for k_v: Variant in kv:
			out[str(k_v)] = str((kv as Dictionary)[k_v])
		if not out.is_empty():
			return out
	return (FleetData.DEFAULT_TACTICAL["order_keys"] as Dictionary).duplicate()

static func label_of(order_type: String) -> String:
	var src := FleetData.section("orders")
	var ov: Variant = src.get(order_type, null)
	if ov is Dictionary:
		var nm: Variant = (ov as Dictionary).get("label", null)
		if nm is String and str(nm) != "":
			return str(nm).to_upper()
	var def: Dictionary = FleetData.DEFAULT_ORDERS.get(order_type, {})
	return str(def.get("label", order_type.capitalize())).to_upper()

static func key_label(order_type: String) -> String:
	var keys := order_keys()
	if order_type == ATTACK:
		return "RMB"
	if order_type == MOVE:
		return "RMB"
	if keys.has(order_type):
		return str(keys[order_type])
	var src := FleetData.section("orders")
	var ov: Variant = src.get(order_type, null)
	if ov is Dictionary:
		return str((ov as Dictionary).get("key", ""))
	return str((FleetData.DEFAULT_ORDERS.get(order_type, {}) as Dictionary).get("key", ""))

static func _target_name(v: Variant) -> String:
	if is_instance_valid(v) and v is Vessel:
		var ves: Vessel = v as Vessel
		if ves.design != null and ves.design.name.strip_edges() != "":
			return ves.design.name
		return "vessel"
	if is_instance_valid(v) and v is Node:
		var n := v as Node
		if n.name != StringName(""):
			return str(n.name)
	return "target"

static func describe(order: Dictionary) -> String:
	var t := type_of(order)
	if t == "":
		return "NO ORDER"
	if t == GUARD and not order.has("target"):
		return "GUARD"
	if t == MOVE or t == GUARD:
		var tv: Variant = order.get("target", Vector2.ZERO)
		if is_instance_valid(tv) and tv is Vessel:
			return "%s %s" % [label_of(t), _target_name(tv)]
		if tv is Vector2:
			var p: Vector2 = tv
			return "%s %d, %d" % [label_of(t), roundi(p.x), roundi(p.y)]
		return label_of(t)
	if t == ATTACK:
		return "%s %s" % [label_of(t), _target_name(order.get("target", null))]
	if t == MINE:
		var mv: Variant = order.get("target", null)
		if mv is Vector2:
			var mp: Vector2 = mv
			return "%s %d, %d" % [label_of(t), roundi(mp.x), roundi(mp.y)]
		return "%s %s" % [label_of(t), _target_name(mv)]
	if t == SALVAGE:
		var sv: Variant = order.get("target", null)
		if sv is Dictionary:
			return "SALVAGE pickup"
		if sv is Vector2:
			var sp: Vector2 = sv
			return "%s %d, %d" % [label_of(t), roundi(sp.x), roundi(sp.y)]
		return "%s %s" % [label_of(t), _target_name(sv)]
	if t == RETURN:
		if order.has("carrier"):
			return "RETURN %s" % _target_name(order.get("carrier", null))
		return "RETURN"
	return label_of(t)

## World point an order is heading for, or Vector2.INF when the order has no fixed point.
static func target_point(order: Dictionary) -> Vector2:
	var t := type_of(order)
	var tv: Variant = order.get("target", null)
	if t == ATTACK or t == GUARD or t == MOVE:
		if tv is Vector2:
			return tv
		if is_instance_valid(tv) and tv is Vessel:
			return Targeting.center(tv as Vessel)
		if is_instance_valid(tv) and tv is Node2D:
			return (tv as Node2D).global_position
	if t == MINE or t == SALVAGE:
		if tv is Vector2:
			return tv
		if tv is Dictionary:
			var pv: Variant = (tv as Dictionary).get("pos", null)
			return pv if pv is Vector2 else Vector2.INF
		if is_instance_valid(tv) and tv is Vessel:
			return Targeting.center(tv as Vessel)
		if is_instance_valid(tv) and tv is Node2D:
			var node := tv as Node2D
			# Planets / asteroid fields keep their centre in `center` when it exists.
			var cv: Variant = node.get("center")
			if cv is Vector2:
				return cv as Vector2
			return node.global_position
	if t == RETURN and order.has("carrier"):
		var cv2: Variant = order.get("carrier", null)
		if is_instance_valid(cv2) and cv2 is Vessel:
			return Targeting.center(cv2 as Vessel)
	return Vector2.INF
