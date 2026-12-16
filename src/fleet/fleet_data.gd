class_name FleetData
extends RefCounted
## Read-only access to data/fleet.json (crew roles, drone tuning, enemy fleet budgets, tactical
## map keys) with safe defaults so a missing or malformed table can never break fleet systems.

const DEFAULT_CREW: Dictionary = {
	"mechanic": {"name": "Mechanic", "cost": 180, "desc": "", "repair_hp_per_sec": 6.0, "out_of_combat_range": 1400.0},
	"gunner": {"name": "Gunner", "cost": 220, "desc": "", "fire_rate_bonus": 0.25},
	"marine": {"name": "Marine", "cost": 160, "desc": "", "boarder_dps": 6.0, "stun_every": 2.5, "stun_seconds": 1.0},
}

const DEFAULT_ORDERS: Dictionary = {
	"move": {"label": "Move", "key": "", "desc": "Fly to the marked point and hold."},
	"attack": {"label": "Attack", "key": "", "desc": "Engage the marked vessel."},
	"guard": {"label": "Guard", "key": "G", "desc": "Hold near a point or escort a vessel."},
	"mine": {"label": "Mine", "key": "M", "desc": "Mine the marked planet, asteroid field or rock."},
	"salvage": {"label": "Salvage", "key": "V", "desc": "Collect the marked salvage pickup or wreck."},
	"return": {"label": "Return", "key": "R", "desc": "Dock back into the carrier."},
	"auto": {"label": "Auto", "key": "A", "desc": "Act autonomously around the carrier."},
}

const DEFAULT_DRONE: Dictionary = {
	"recover_range": 420.0,
	"launch_offset": 70.0,
	"guard_radius": 150.0,
	"attack_band": 260.0,
	"guard_engage_range": 720.0,
	"mine_range": 140.0,
	"salvage_range": 80.0,
	"mine_tick": 0.2,
	"mine_power": 1.0,
	"salvage_tick": 0.25,
	"auto_min_range": 700.0,
	"max_speed": 300.0,
}

const DEFAULT_ENEMY: Dictionary = {
	"enabled": true,
	"first_wave_delay": 55.0,
	"min_interval": 80.0,
	"max_interval": 120.0,
	"max_fleets": 1,
	"escorts_min": 2,
	"escorts_max": 4,
	"drones": 3,
	"max_drones_spawned": 6,
	"ring_min": 2200.0,
	"ring_max": 2800.0,
	"spawn_clear_px": 170.0,
	"despawn_distance": 8000.0,
	"leader_dead_timeout": 25.0,
	"drone_launch_interval": 22.0,
	"drone_launch_range": 3200.0,
	"board_range": 560.0,
	"board_cooldown": 24.0,
	"board_party_size": 2,
	"board_max_total": 6,
	"board_slow_speed": 70.0,
	"board_hull_frac": 0.55,
	"tier_budgets": {
		"1": {"carrier": 14500, "escort_gunship": 4600, "escort_fighter": 2800, "drone": 1200},
		"2": {"carrier": 17500, "escort_gunship": 5800, "escort_fighter": 3400, "drone": 1450},
		"3": {"carrier": 21000, "escort_gunship": 7200, "escort_fighter": 4200, "drone": 1800},
	},
}

const DEFAULT_TACTICAL: Dictionary = {
	"view_radius": 3500.0,
	"panel_width": 384.0,
	"pick_radius_px": 18.0,
	"order_keys": {"guard": "G", "mine": "M", "salvage": "V", "return": "R", "auto": "A", "take_control": "C"},
}

static func table() -> Dictionary:
	var t: Variant = DB.table("fleet")
	return t if t is Dictionary else {}

static func section(key: String) -> Dictionary:
	var d: Variant = table().get(key, {})
	return d if d is Dictionary else {}

static func crew_defs() -> Dictionary:
	var src := section("crew")
	var out: Dictionary = {}
	for k_v: Variant in DEFAULT_CREW:
		var key := str(k_v)
		var base: Dictionary = (DEFAULT_CREW[key] as Dictionary).duplicate(true)
		var over_v: Variant = src.get(key, null)
		if over_v is Dictionary:
			for f_v: Variant in (over_v as Dictionary):
				base[str(f_v)] = (over_v as Dictionary)[f_v]
		out[key] = base
	# Keep only known, well-formed roles with positive integer costs.
	for k2_v: Variant in out.keys():
		var def: Dictionary = out[k2_v]
		var cost := _num(def.get("cost", 0), 0.0)
		def["cost"] = maxi(0, int(cost))
		def["name"] = _str(def.get("name", str(k2_v)))
		def["desc"] = _str(def.get("desc", ""))
	return out

static func crew_role(role: String) -> Dictionary:
	var defs := crew_defs()
	return defs.get(role, {})

static func roles() -> Array[String]:
	var out: Array[String] = []
	for k_v: Variant in crew_defs():
		out.append(str(k_v))
	out.sort()
	return out

static func cost_for(role: String) -> int:
	var def := crew_role(role)
	return int(def.get("cost", 0)) if not def.is_empty() else -1

static func drone_tuning() -> Dictionary:
	var out: Dictionary = DEFAULT_DRONE.duplicate(true)
	var src := section("drone")
	for k_v: Variant in src:
		out[str(k_v)] = src[k_v]
	return out

static func drone_num(key: String, fallback: float = 0.0) -> float:
	var t := drone_tuning()
	return _num(t.get(key, fallback), fallback)

static func enemy_tuning() -> Dictionary:
	var out: Dictionary = DEFAULT_ENEMY.duplicate(true)
	var src := section("enemy_fleets")
	for k_v: Variant in src:
		if str(k_v) == "tier_budgets":
			continue
		out[str(k_v)] = src[k_v]
	var tb := _tier_budgets(src.get("tier_budgets", null))
	out["tier_budgets"] = tb
	return out

static func enemy_num(key: String, fallback: float = 0.0) -> float:
	var t := enemy_tuning()
	return _num(t.get(key, fallback), fallback)

static func _tier_budgets(v: Variant) -> Dictionary:
	var out: Dictionary = {}
	for tier in [1, 2, 3]:
		var def: Dictionary = (DEFAULT_ENEMY["tier_budgets"] as Dictionary).get(str(tier), {}).duplicate(true)
		if v is Dictionary:
			var src_v: Variant = (v as Dictionary).get(str(tier), null)
			if src_v is Dictionary:
				for k_v: Variant in (src_v as Dictionary):
					def[str(k_v)] = (src_v as Dictionary)[k_v]
		out[str(tier)] = def
	return out

static func _num(v: Variant, fallback: float) -> float:
	if v is int:
		return float(v)
	if v is float:
		return float(v) if is_finite(float(v)) else fallback
	return fallback

static func _str(v: Variant) -> String:
	if v is String:
		return v
	if v is StringName:
		return String(v)
	return ""
