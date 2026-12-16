class_name ShipGenerator
extends RefCounted
## Procedural ship / station / wreck generator.
##
## Designs are built on a grid whose left/right mirror axis runs through row y = 0: every part
## footprint is placed together with its mirror image (or is self-symmetric when centred on the
## axis: odd-height parts at y = -(h-1)/2), and every cell of the hull outline stays occupied by
## some part, so connectivity to the core is structural. All placements go through `add_part()`
## and respect the part tier, the budget (sum of part values) and the drone part limit.
##
## Tier rules: mobile roles only use parts with tier <= tier. Stations are the exception: every
## st_* part is tier 3, so stations always use st_* regardless of `tier` (the tier is recorded in
## meta). Carriers need tier 2 parts for their hangar / drone bay; a tier-1 carrier is an escort
## carrier without a hangar.

const ROLES: Array[String] = ["fighter", "gunship", "drone", "hauler", "carrier", "station"]
const MIRROR_ROT: Array[int] = [0, 3, 2, 1]
const WEAPON_SLOT := "part_1"
const WEDGE_VALUE_HINT := 16

const SYL_A: Array[String] = ["vex", "kae", "dros", "nyx", "tor", "vel", "brak", "syl", "mor", "quen", "zar", "ith", "kor", "ra", "thal", "or", "fen", "gal", "lun", "mir", "sab", "tess", "ul", "vor", "wren", "xan", "zel", "ash", "bel", "corm", "dun", "eri"]
const SYL_B: Array[String] = ["ra", "ve", "li", "no", "ta", "sa", "mi", "ko", "zu", "da", "ri", "the", "na", "lo", "shi", "gra", "ke", "va", "do", "me", "pa", "so", "tu", "ze"]
const SYL_C: Array[String] = ["k", "n", "x", "th", "s", "r", "l", "m", "v", "d", "sk", "rn", "st", "ph"]
const ROLE_NOUNS: Dictionary = {
	"fighter": ["Lancer", "Talon", "Wasp", "Shrike", "Dart", "Raptor", "Sting"],
	"gunship": ["Bulwark", "Mauler", "Reaver", "Bastion", "Marauder", "Havoc"],
	"drone": ["Gnat", "Mite", "Spark", "Wisp", "Tick", "Ember"],
	"hauler": ["Mule", "Pilgrim", "Dray", "Caravan", "Packman", "Toter"],
	"carrier": ["Cradle", "Ark", "Hive", "Matriarch", "Nest", "Brood"],
	"station": ["Waystation", "Haven", "Lantern", "Anchor", "Crossroads", "Refuge"],
}

static var _value_cache: Dictionary = {}

# --- public API -----------------------------------------------------------------------------

static func generate(role: String, budget: int, seed_value: int, tier: int = 1) -> ShipDesign:
	var rl := role.to_lower()
	if not ROLES.has(rl):
		rl = "fighter"
	var t := clampi(tier, 1, 3)
	var b := maxi(budget, 0)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var d: ShipDesign = null
	match rl:
		"fighter":
			d = _build_fighter(b, t, rng)
		"gunship":
			d = _build_gunship(b, t, rng)
		"drone":
			d = _build_drone(b, t, rng)
		"hauler":
			d = _build_hauler(b, t, rng)
		"carrier":
			d = _build_carrier(b, t, rng)
		"station":
			d = _build_station(b, t, rng)
		_:
			d = _build_fighter(b, t, rng)
	if d == null:
		d = _build_fighter(b, t, rng)
	if rl != "station" and d != null:
		_ensure_battery(d, b, rl)
	if rl != "station" and _design_cost(d) > b:
		# Very small budgets: fall back to a compact core + light kit that still respects the budget.
		d = _build_compact(rl, b, t)
		_ensure_battery(d, b, rl)
	_finalize(d, rl, t, seed_value, b, rng)
	return d

## Guarantees at least one energy-storage part (battery) on generated mobile ships so energy
## weapons have power to draw from at spawn. Candidates are 1x1 parts replaced in place, either
## on the centreline or as a left/right mirrored pair, so the design stays symmetric, every cell
## stays occupied and connectivity is unchanged. Role-required parts (armor/sensor/fuel on a
## fighter, etc.) and cargo bays are never replaced, and a replacement is only made when its
## cost delta fits in the remaining budget (cheaper parts like armor can fund a battery).
static func _ensure_battery(d: ShipDesign, budget: int, role: String = "") -> void:
	if d == null or d.parts.is_empty():
		return
	for uid_v: Variant in d.parts:
		var p: Dictionary = d.parts[uid_v]
		var def: Dictionary = DB.parts.get(str(p.get("def", "")), {})
		if float(def.get("energy_cap", 0.0)) > 0.0:
			return
	var slack: int = budget - _design_cost(d)
	var protected: Array[String] = ["cargo_s", "cargo_l"]
	match role:
		"fighter":
			protected.append_array(["sensor", "sensor_l", "fuel_tank", "fuel_tank_l", "armor"])
		"hauler":
			protected.append_array(["sensor", "sensor_l", "armor"])
		"gunship":
			protected.append_array(["armor", "shield_s"])
	var order: Array[String] = ["hull", "armor", "gyro", "radiator", "rcs", "quarters", "fuel_tank", "sensor"]
	# Pass 1: single 1x1 part on the centreline (self-symmetric cell).
	for want: String in order:
		if protected.has(want):
			continue
		for uid_v2: Variant in d.parts:
			var uid: int = int(uid_v2)
			var p2: Dictionary = d.parts[uid]
			var def_id: String = str(p2.get("def", ""))
			if def_id != want:
				continue
			var sz: Vector2i = DB.part_size(def_id, int(p2.get("rot", 0)))
			if sz.x != 1 or sz.y != 1:
				continue
			var cell: Vector2i = p2.get("cell", Vector2i.ZERO)
			if cell.y != 0:
				continue
			if _value("battery") - _value(def_id) > slack:
				continue
			d.remove_part(uid)
			if d.add_part("battery", cell, 0) < 0:
				d.add_part(def_id, cell, int(p2.get("rot", 0)))
			return
	# Pass 2: mirrored pair of identical 1x1 parts.
	for want2: String in order:
		if protected.has(want2):
			continue
		for uid_v3: Variant in d.parts:
			var uid2: int = int(uid_v3)
			var p3: Dictionary = d.parts[uid2]
			var def_id2: String = str(p3.get("def", ""))
			if def_id2 != want2:
				continue
			var sz2: Vector2i = DB.part_size(def_id2, int(p3.get("rot", 0)))
			if sz2.x != 1 or sz2.y != 1:
				continue
			var cell2: Vector2i = p3.get("cell", Vector2i.ZERO)
			if cell2.y <= 0:
				continue
			var mirror := Vector2i(cell2.x, -cell2.y)
			var muid: int = d.part_at(mirror)
			if muid == 0 or muid == uid2:
				continue
			var mp: Dictionary = d.parts[muid]
			if str(mp.get("def", "")) != def_id2:
				continue
			var msz: Vector2i = DB.part_size(def_id2, int(mp.get("rot", 0)))
			if msz.x != 1 or msz.y != 1:
				continue
			if 2 * (_value("battery") - _value(def_id2)) > slack:
				continue
			var rot_a: int = int(p3.get("rot", 0))
			var rot_b: int = int(mp.get("rot", 0))
			d.remove_part(uid2)
			d.remove_part(muid)
			var ok_a: bool = d.add_part("battery", cell2, 0) >= 0
			var ok_b: bool = ok_a and d.add_part("battery", mirror, 0) >= 0
			if not ok_b:
				# Roll back whatever was placed.
				if ok_a:
					var au: int = d.part_at(cell2)
					if au != 0:
						d.remove_part(au)
				d.add_part(def_id2, cell2, rot_a)
				d.add_part(def_id2, mirror, rot_b)
			return

static func _design_cost(d: ShipDesign) -> int:
	var total := 0
	for uid_v: Variant in d.parts.keys():
		total += _value(str((d.parts[uid_v] as Dictionary).get("def", "")))
	return total

static func generate_wreck(seed_value: int, tier: int = 1) -> ShipDesign:
	var t := clampi(tier, 1, 3)
	var rng := RandomNumberGenerator.new()
	rng.seed = (seed_value ^ 0x45D9F3B) & 0x7FFFFFFF
	var roles: Array[String] = ["hauler", "gunship"]
	var role: String = roles[rng.randi_range(0, roles.size() - 1)]
	var budget := 4000 + t * 250
	if role == "gunship":
		budget = 5200 + t * 300
	var base := generate(role, budget, (seed_value ^ 0x5A5A) & 0x7FFFFFFF, t)
	var result: ShipDesign = null
	for attempt in 4:
		var frac := rng.randf_range(0.24, 0.42) * (1.0 - 0.35 * float(attempt))
		result = _wreck_attempt(base, frac, rng, t, seed_value)
		if result != null:
			break
	if result == null:
		result = base.clone()
		for uid: int in result.core_uids():
			result.remove_part(uid)
	result.name = "Derelict " + base.name
	result.paint = 0
	result.meta = {"role": "wreck", "base_role": role, "tier": t, "seed": seed_value, "derelict": true}
	return result

# --- naming / finalize ----------------------------------------------------------------------

static func _cap(s: String) -> String:
	if s.is_empty():
		return s
	return s.substr(0, 1).to_upper() + s.substr(1)

static func _generate_name(role: String, rng: RandomNumberGenerator) -> String:
	var a: String = SYL_A[rng.randi_range(0, SYL_A.size() - 1)]
	var b: String = SYL_B[rng.randi_range(0, SYL_B.size() - 1)]
	var c: String = SYL_C[rng.randi_range(0, SYL_C.size() - 1)]
	var nouns: Array = ROLE_NOUNS.get(role, ROLE_NOUNS["fighter"])
	var noun: String = str(nouns[rng.randi_range(0, nouns.size() - 1)])
	return "%s%s-%s %s" % [_cap(a + b), c, noun, role.capitalize()]

static func _finalize(d: ShipDesign, role: String, tier: int, seed_value: int, budget: int, rng: RandomNumberGenerator) -> void:
	# Bind every weapon to a firing slot so weapon controllers can fire them from control.fire.
	for uid_v: Variant in d.parts.keys():
		var uid: int = int(uid_v)
		var p: Dictionary = d.parts[uid]
		var pdef: Dictionary = DB.parts.get(str(p.get("def", "")), {})
		if pdef.has("weapon"):
			p["key"] = WEAPON_SLOT
	d.name = _generate_name(role, rng)
	var paint := C.TEAM_PIRATE
	if role == "hauler":
		paint = C.TEAM_NEUTRAL
	elif role == "station":
		paint = C.TEAM_MERIDIAN
	d.paint = paint
	d.meta = {"role": role, "tier": tier, "seed": seed_value, "budget": budget}

# --- placement engine -----------------------------------------------------------------------

static func _value(def_id: String) -> int:
	if _value_cache.has(def_id):
		return int(_value_cache[def_id])
	var v := DB.part_value(def_id)
	_value_cache[def_id] = v
	return v

static func _outline(profile: Array) -> Dictionary:
	var cells: Dictionary = {}
	for x in profile.size():
		var h := int(profile[x])
		for y in range(-h, h + 1):
			cells[Vector2i(x, y)] = true
	return cells

static func _begin(profile: Array, kind: String, budget: int, tier: int) -> Dictionary:
	var cells := _outline(profile)
	var d := ShipDesign.new()
	d.kind = kind
	for c_v: Variant in cells.keys():
		d.add_part("hull", c_v as Vector2i, 0)
	var hv := _value("hull")
	var st := {
		"budget": budget,
		"tier": tier,
		"hull_value": hv,
		"spent": cells.size() * hv,
		"hull_cells": cells.duplicate(),
		"ignore_tier": false,
	}
	return {"d": d, "st": st}

## Places `def_id` at `cell` together with its left/right mirror image (unless the footprint is
## self-symmetric about row 0). Only hull cells can be replaced. Returns the first uid or -1.
static func _place(d: ShipDesign, st: Dictionary, def_id: String, cell: Vector2i, rot: int = 0, force: bool = false) -> int:
	if not DB.parts.has(def_id):
		return -1
	var pdef: Dictionary = DB.parts[def_id]
	if not force:
		if not bool(st.get("ignore_tier", false)) and int(pdef.get("tier", 1)) > int(st["tier"]):
			return -1
	var r := posmod(rot, 4)
	var size: Vector2i = DB.part_size(def_id, r)
	var hull_cells: Dictionary = st["hull_cells"]
	var fp1: Array[Vector2i] = []
	for dy in size.y:
		for dx in size.x:
			var c := cell + Vector2i(dx, dy)
			if not hull_cells.has(c):
				return -1
			fp1.append(c)
	var mirror_cell := Vector2i(cell.x, -cell.y - (size.y - 1))
	var self_sym := mirror_cell == cell
	var r2 := r
	var fp2: Array[Vector2i] = []
	if not self_sym:
		r2 = MIRROR_ROT[r]
		for dy in size.y:
			for dx in size.x:
				var c2 := mirror_cell + Vector2i(dx, dy)
				if not hull_cells.has(c2) or fp1.has(c2):
					return -1
				fp2.append(c2)
	var val := _value(def_id)
	var hv := int(st["hull_value"])
	var delta := val - fp1.size() * hv
	if not self_sym:
		delta *= 2
	var new_spent := int(st["spent"]) + delta
	if not force and new_spent > int(st["budget"]):
		return -1
	for c: Vector2i in fp1:
		var hu := d.part_at(c)
		if hu != 0:
			d.remove_part(hu)
	if not self_sym:
		for c: Vector2i in fp2:
			var hu2 := d.part_at(c)
			if hu2 != 0:
				d.remove_part(hu2)
	var uid1 := d.add_part(def_id, cell, r)
	if uid1 < 0:
		return -1
	if not self_sym:
		var uid2 := d.add_part(def_id, mirror_cell, r2)
		if uid2 < 0:
			d.remove_part(uid1)
			return -1
	for c: Vector2i in fp1:
		hull_cells.erase(c)
	for c: Vector2i in fp2:
		hull_cells.erase(c)
	st["spent"] = new_spent
	return uid1

## Convenience wrapper: place at (x, y) with the mirror handled by `_place`.
static func _put(d: ShipDesign, st: Dictionary, def_id: String, x: int, y: int, rot: int = 0, force: bool = false) -> int:
	return _place(d, st, def_id, Vector2i(x, y), rot, force)

# --- compact fallback for very small budgets -------------------------------------------------

static func _build_compact(role: String, budget: int, tier: int) -> ShipDesign:
	var kind := "ship"
	var core_def := "cockpit"
	if role == "drone":
		kind = "drone"
		core_def = "drone_core"
	elif role == "carrier":
		kind = "mothership"
	var hv := _value("hull")
	var full_profile: Array[int] = [1, 1, 1, 1]
	var full_cost := full_profile.size() * 3 * hv + (_value(core_def) - hv)
	var profile: Array[int] = full_profile
	if budget < full_cost:
		profile = [0]
	var b := _begin(profile, kind, budget, tier)
	var d: ShipDesign = b["d"]
	var st: Dictionary = b["st"]
	if profile.size() == 1:
		_put(d, st, core_def, 0, 0, 0, true)
		return d
	_put(d, st, core_def, 2, 0, 0, true)
	_put(d, st, "thruster_s", 0, 0)
	_put(d, st, "reactor_s", 1, 0)
	var w := "wpn_pulse"
	if tier >= 2 and budget >= 1200:
		w = "wpn_plasma"
	if _put(d, st, w, 2, -1) < 0:
		_put(d, st, "wpn_pulse", 2, -1)
	if role == "hauler":
		_put(d, st, "cargo_s", 3, 0)
	else:
		_put(d, st, "fuel_tank", 3, 0)
	_put(d, st, "rcs", 0, -1)
	_put(d, st, "radiator", 1, -1)
	_put(d, st, "armor", 3, -1)
	return d

# --- fighter --------------------------------------------------------------------------------

static func _build_fighter(budget: int, tier: int, _rng: RandomNumberGenerator) -> ShipDesign:
	var profile: Array[int] = [1, 1, 2, 2, 2, 2, 1, 1]
	var b := _begin(profile, "ship", budget, tier)
	var d: ShipDesign = b["d"]
	var st: Dictionary = b["st"]
	_put(d, st, "hull_wedge", 7, 0)
	_put(d, st, "cockpit", 6, 0, 0, true)
	if _put(d, st, "thruster_m", 0, 0) < 0:
		_put(d, st, "thruster_s", 0, 0, 0, true)
	_put(d, st, "reactor_s", 1, 0)
	_put(d, st, "reactor_s", 2, 0)
	_put(d, st, "fuel_tank", 3, 0)
	_put(d, st, "cargo_s", 4, 0)
	_put(d, st, "sensor", 5, 0)
	# Weapons on the flanks, facing forward.
	var primary := "wpn_pulse"
	if tier >= 2 and budget >= 3000:
		primary = "wpn_plasma"
	if _put(d, st, primary, 4, -2) < 0:
		_put(d, st, "wpn_pulse", 4, -2)
	var secondary := "wpn_autocannon"
	if tier >= 2 and budget >= 3200:
		secondary = "wpn_railgun"
	if _put(d, st, secondary, 5, -2) < 0:
		_put(d, st, "wpn_autocannon", 5, -2)
	_put(d, st, "radiator", 2, -1)
	_put(d, st, "rcs", 3, -2)
	_put(d, st, "armor", 6, -1)
	# Optional extras.
	_put(d, st, "thruster_s", 0, -1)
	_put(d, st, "shield_s", 4, -1)
	return d

# --- gunship --------------------------------------------------------------------------------

static func _build_gunship(budget: int, tier: int, _rng: RandomNumberGenerator) -> ShipDesign:
	var profile: Array[int] = [2, 2, 2, 3, 3, 3, 3, 3, 2, 2, 1]
	var b := _begin(profile, "ship", budget, tier)
	var d: ShipDesign = b["d"]
	var st: Dictionary = b["st"]
	_put(d, st, "hull_wedge", 10, 0)
	_put(d, st, "cockpit", 9, 0, 0, true)
	# Engines.
	_put(d, st, "thruster_m", 0, -1, 0, true)
	_put(d, st, "thruster_m", 1, -1, 0, true)
	# Power: five small reactors.
	_put(d, st, "reactor_s", 2, 0, 0, true)
	_put(d, st, "reactor_s", 2, -1, 0, true)
	_put(d, st, "reactor_s", 3, -1)
	# Fuel.
	if tier >= 2 and budget >= 6000:
		_put(d, st, "fuel_tank_l", 3, 0)
	else:
		_put(d, st, "fuel_tank", 4, 0)
	# Systems.
	_put(d, st, "gyro", 7, 0)
	_put(d, st, "sensor", 8, -1)
	_put(d, st, "cargo_s", 7, -2)
	_put(d, st, "rcs", 3, -3)
	_put(d, st, "radiator", 0, -2)
	_put(d, st, "radiator", 1, -2)
	# Armor on the front faces.
	_put(d, st, "armor", 9, -1)
	_put(d, st, "armor", 9, -2)
	# Weapons on the flanks, facing forward.
	var primary := "wpn_pulse"
	if tier >= 2 and budget >= 5600:
		primary = "wpn_plasma"
	if _put(d, st, primary, 4, -3) < 0:
		_put(d, st, "wpn_pulse", 4, -3)
	var secondary := "wpn_autocannon"
	if tier >= 2 and budget >= 6200:
		secondary = "wpn_railgun"
	if _put(d, st, secondary, 5, -3) < 0:
		_put(d, st, "wpn_autocannon", 5, -3)
	_put(d, st, "wpn_missile", 6, -3)
	# Shields.
	_put(d, st, "shield_s", 8, -2)
	# Optional upgrade / flavour.
	if tier >= 2 and budget >= 6800:
		_put(d, st, "sensor_l", 5, 0)
	if tier >= 2 and budget >= 6400:
		_put(d, st, "thruster_m", 0, -2)
		_put(d, st, "thruster_m", 1, -2)
	return d

# --- drone ----------------------------------------------------------------------------------

static func _build_drone(budget: int, tier: int, _rng: RandomNumberGenerator) -> ShipDesign:
	var profile: Array[int] = [1, 1, 2, 1, 1]
	var b := _begin(profile, "drone", budget, tier)
	var d: ShipDesign = b["d"]
	var st: Dictionary = b["st"]
	_put(d, st, "hull_wedge", 4, 0)
	_put(d, st, "drone_core", 3, 0, 0, true)
	_put(d, st, "thruster_s", 0, 0, 0, true)
	_put(d, st, "reactor_s", 1, 0)
	_put(d, st, "rcs", 1, -1)
	var primary := "wpn_pulse"
	if tier >= 2 and budget >= 1350:
		primary = "wpn_plasma"
	if _put(d, st, primary, 2, -2) < 0:
		_put(d, st, "wpn_pulse", 2, -2)
	_put(d, st, "sensor", 3, -1)
	_put(d, st, "armor", 2, -1)
	# Drones are capped at 24 parts; extras are only added while under the limit.
	if d.part_count() + 2 <= 24:
		_put(d, st, "thruster_s", 0, -1)
	if d.part_count() + 2 <= 24:
		_put(d, st, "thruster_s", 1, -1)
	return d

# --- hauler ---------------------------------------------------------------------------------

static func _build_hauler(budget: int, tier: int, _rng: RandomNumberGenerator) -> ShipDesign:
	var profile: Array[int] = [2, 3, 3, 3, 3, 3, 3, 3, 2, 2, 1]
	var b := _begin(profile, "ship", budget, tier)
	var d: ShipDesign = b["d"]
	var st: Dictionary = b["st"]
	_put(d, st, "hull_wedge", 10, 0)
	_put(d, st, "cockpit", 9, 0, 0, true)
	# Engine and power along the centre row.
	if _put(d, st, "thruster_m", 0, 0) < 0:
		_put(d, st, "thruster_s", 0, 0, 0, true)
	_put(d, st, "reactor_s", 1, 0)
	_put(d, st, "reactor_s", 2, 0)
	if tier >= 2 and budget >= 4600:
		_put(d, st, "fuel_tank_l", 3, 0)
	else:
		_put(d, st, "fuel_tank", 3, 0)
	_put(d, st, "shield_s", 4, 0)
	_put(d, st, "sensor", 8, 0)
	_put(d, st, "gyro", 7, 0)
	# Cooling and strafing jets.
	_put(d, st, "radiator", 1, -1)
	_put(d, st, "rcs", 0, -1)
	_put(d, st, "rcs", 8, -1)
	# Front armor.
	_put(d, st, "armor", 9, -1)
	_put(d, st, "armor", 9, -2)
	# Light defensive guns on the front flanks.
	_put(d, st, "wpn_autocannon", 7, -3)
	# Cargo: big holds at tier 2+, small bays everywhere, flanking and in the outer rows.
	if tier >= 2:
		_put(d, st, "cargo_l", 2, -2)
		_put(d, st, "cargo_l", 5, -2)
		_put(d, st, "cargo_s", 2, -3)
		_put(d, st, "cargo_s", 3, -3)
		_put(d, st, "cargo_s", 5, -3)
		_put(d, st, "cargo_s", 6, -3)
	else:
		_put(d, st, "cargo_s", 2, -1)
		_put(d, st, "cargo_s", 3, -1)
		_put(d, st, "cargo_s", 4, -1)
		_put(d, st, "cargo_s", 5, -1)
		_put(d, st, "cargo_s", 6, -1)
		_put(d, st, "cargo_s", 7, -1)
		_put(d, st, "cargo_s", 2, -2)
		_put(d, st, "cargo_s", 3, -2)
		_put(d, st, "cargo_s", 5, -2)
		_put(d, st, "cargo_s", 6, -2)
		_put(d, st, "cargo_s", 2, -3)
		_put(d, st, "cargo_s", 3, -3)
		_put(d, st, "cargo_s", 5, -3)
		_put(d, st, "cargo_s", 6, -3)
	_put(d, st, "cargo_s", 7, -1)
	_put(d, st, "cargo_s", 6, 0)
	# Optional extras.
	_put(d, st, "radiator", 5, 0)
	_put(d, st, "thruster_s", 0, -2)
	_put(d, st, "shield_s", 4, -1)
	return d

# --- carrier --------------------------------------------------------------------------------

static func _build_carrier(budget: int, tier: int, _rng: RandomNumberGenerator) -> ShipDesign:
	var profile: Array[int] = [2, 2, 3, 3, 3, 4, 4, 4, 4, 4, 3, 3, 3, 2, 2]
	var b := _begin(profile, "mothership", budget, tier)
	var d: ShipDesign = b["d"]
	var st: Dictionary = b["st"]
	_put(d, st, "hull_wedge", 14, 0)
	_put(d, st, "cockpit", 13, 0, 0, true)
	# Engines and reactors.
	if tier >= 2:
		_put(d, st, "thruster_l", 0, -2, 0, true)
		_put(d, st, "thruster_m", 0, 0)
		_put(d, st, "thruster_m", 1, 0)
		_put(d, st, "reactor_l", 2, -2, 0, true)
		_put(d, st, "reactor_s", 2, 0)
		_put(d, st, "reactor_s", 3, 0)
	else:
		_put(d, st, "thruster_m", 0, 0, 0, true)
		_put(d, st, "thruster_m", 1, 0, 0, true)
		_put(d, st, "thruster_m", 0, -2)
		_put(d, st, "thruster_m", 1, -2)
		_put(d, st, "reactor_s", 2, 0)
		_put(d, st, "reactor_s", 3, 0)
		_put(d, st, "reactor_s", 2, -1)
		_put(d, st, "reactor_s", 3, -1)
	# Mothership facilities.
	if tier >= 2:
		_put(d, st, "hangar", 6, -1, 0, true)
		_put(d, st, "drone_bay", 5, -3, 0, true)
	_put(d, st, "quarters", 9, 0)
	if tier >= 2:
		_put(d, st, "sensor_l", 11, 0)
	else:
		_put(d, st, "sensor", 11, 0)
		_put(d, st, "sensor", 12, 0)
	if tier >= 2 and budget >= 10600:
		_put(d, st, "drone_factory", 8, -3)
	# Cooling and manoeuvring.
	_put(d, st, "gyro", 4, 0)
	_put(d, st, "radiator", 4, -3)
	_put(d, st, "radiator", 4, -1)
	_put(d, st, "radiator", 5, -4)
	_put(d, st, "rcs", 2, -3)
	_put(d, st, "cargo_s", 5, 0)
	_put(d, st, "cargo_s", 7, -4)
	_put(d, st, "fuel_tank", 12, -1)
	# Front armor.
	_put(d, st, "armor", 13, -1)
	_put(d, st, "armor", 13, -2)
	_put(d, st, "armor", 12, -2)
	# Flank guns facing forward.
	var primary := "wpn_pulse"
	if tier >= 2 and budget >= 11500:
		primary = "wpn_plasma"
	_put(d, st, primary, 10, -3)
	var secondary := "wpn_autocannon"
	if tier >= 2 and budget >= 12200:
		secondary = "wpn_railgun"
	if _put(d, st, secondary, 11, -3) < 0:
		_put(d, st, "wpn_autocannon", 11, -3)
	_put(d, st, "shield_s", 11, -1)
	# Optional: extra hold and armor.
	_put(d, st, "cargo_l", 9, -2)
	_put(d, st, "armor", 12, -3)
	return d

# --- station --------------------------------------------------------------------------------

static func _build_station(budget: int, tier: int, _rng: RandomNumberGenerator) -> ShipDesign:
	# Stations use st_* parts, which are all tier 3; the requested tier is recorded in meta.
	var full_profile: Array[int] = [2, 2, 3, 3, 3, 3, 3, 3, 3, 3, 1]
	var full_base := _outline(full_profile).size() * _value("hull")
	# Two st_core parts (the 2x2 core needs a mirrored pair) plus the outline hull.
	var core_delta := 2 * (_value("st_core") - 4 * _value("hull"))
	var use_full := budget >= full_base + core_delta
	var profile: Array[int] = full_profile
	if not use_full:
		profile = []
		profile.append(2)
		profile.append(2)
	var b := _begin(profile, "station", budget, tier)
	var d: ShipDesign = b["d"]
	var st: Dictionary = b["st"]
	st["ignore_tier"] = true
	# Core (a pair, flanking the centreline).
	_put(d, st, "st_core", 0, -2, 0, true)
	# Sensors along the centreline at the rear.
	_put(d, st, "sensor_l", 0, 0)
	if not use_full:
		return d
	# Services.
	_put(d, st, "st_hangar", 2, -1)
	_put(d, st, "st_market", 5, -1)
	_put(d, st, "st_missions", 2, -3)
	_put(d, st, "st_crew", 4, -3)
	_put(d, st, "st_bar", 8, -2)
	# Power.
	_put(d, st, "st_solar", 8, 0)
	_put(d, st, "st_reactor", 6, -3)
	# Docks and defensive turrets.
	_put(d, st, "st_dock", 10, -1)
	_put(d, st, "wpn_pulse", 10, 0)
	_put(d, st, "wpn_pulse", 8, -3)
	_put(d, st, "wpn_pulse", 9, -3)
	return d

# --- helpers --------------------------------------------------------------------------------

static func _has_def(d: ShipDesign, def_id: String) -> bool:
	for uid_v: Variant in d.parts:
		if str((d.parts[uid_v] as Dictionary).get("def", "")) == def_id:
			return true
	return false

# --- wreck ----------------------------------------------------------------------------------

static func _wreck_attempt(base: ShipDesign, frac: float, rng: RandomNumberGenerator, tier: int, seed_value: int) -> ShipDesign:
	var d := base.clone()
	for uid: int in d.core_uids():
		d.remove_part(uid)
	var cargo_uids: Array[int] = []
	var weapon_uids: Array[int] = []
	var others: Array[int] = []
	for uid_v: Variant in d.parts.keys():
		var uid: int = int(uid_v)
		var def_id := str((d.parts[uid] as Dictionary).get("def", ""))
		var pdef: Dictionary = DB.parts.get(def_id, {})
		if pdef.has("cargo"):
			cargo_uids.append(uid)
		elif pdef.has("weapon"):
			weapon_uids.append(uid)
		else:
			others.append(uid)
	if cargo_uids.is_empty() or weapon_uids.is_empty():
		return null
	var protected: Dictionary = {}
	protected[cargo_uids[rng.randi_range(0, cargo_uids.size() - 1)]] = true
	var wcount := mini(weapon_uids.size(), rng.randi_range(1, 2))
	for i in wcount:
		protected[weapon_uids[rng.randi_range(0, weapon_uids.size() - 1)]] = true
	var candidates: Array[int] = []
	for uid_v2: Variant in d.parts.keys():
		var uid2: int = int(uid_v2)
		if not protected.has(uid2):
			candidates.append(uid2)
	# Fisher-Yates shuffle with the seeded rng.
	for i in range(candidates.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var tmp := candidates[i]
		candidates[i] = candidates[j]
		candidates[j] = tmp
	var remove_n := clampi(int(round(float(candidates.size()) * frac)), 1, maxi(1, candidates.size() - 2))
	for i in remove_n:
		d.remove_part(candidates[i])
	# Keep the largest connected group that still holds cargo and a weapon; drop the rest.
	var groups: Array = d.connected_groups()
	var best: Array = []
	var best_score := -1
	for g_v: Variant in groups:
		var g: Array = g_v
		var has_cargo := false
		var has_weapon := false
		for u_v: Variant in g:
			var u: int = int(u_v)
			var def_id2 := str((d.parts[u] as Dictionary).get("def", ""))
			var pd: Dictionary = DB.parts.get(def_id2, {})
			if pd.has("cargo"):
				has_cargo = true
			if pd.has("weapon"):
				has_weapon = true
		var score := g.size() + (1000 if (has_cargo and has_weapon) else (100 if (has_cargo or has_weapon) else 0))
		if score > best_score:
			best_score = score
			best = g
	if best.is_empty():
		return null
	var keep: Dictionary = {}
	for u_v2: Variant in best:
		keep[int(u_v2)] = true
	for uid_v3: Variant in d.parts.keys():
		if not keep.has(int(uid_v3)):
			d.remove_part(int(uid_v3))
	# Verify the survivors still look like a wreck worth salvaging.
	var cargo_left := false
	var weapon_left := false
	for uid_v4: Variant in d.parts.keys():
		var def_id3 := str((d.parts[uid_v4] as Dictionary).get("def", ""))
		var pd2: Dictionary = DB.parts.get(def_id3, {})
		if pd2.has("cargo"):
			cargo_left = true
		if pd2.has("weapon"):
			weapon_left = true
	if not cargo_left or not weapon_left or d.part_count() < 4:
		return null
	if not d.core_uids().is_empty():
		return null
	d.meta = {"role": "wreck", "tier": tier, "seed": seed_value}
	return d
