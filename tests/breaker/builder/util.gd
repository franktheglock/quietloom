extends RefCounted
## Shared helpers for the builder breaker suites (loaded with preload(), no class_name).

const SENSOR_TYPES_REF := ["enemy_in_range", "hull_pct", "shield_pct", "heat_pct", "cargo_pct", "fuel_pct", "distance", "always"]
const SENSOR_OPS_REF := ["<", ">", "<=", ">="]
const GATE_TYPES_REF := ["and", "or", "xor", "not"]
const CHANNELS_REF := ["ch1", "ch2", "enemy_near", "A_z09", "abcdefghijklmnop", "go"]
const NAME_POOL := [
	"Wren", "Kestrel", "Ünïcødé ✦", "tab\tname", "quote\"back\\slash",
	"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx", "", "  spaces  ", "line\nbreak", "日本語",
]
const STAT_KEYS := [
	"mass", "com", "inertia", "thrust_fwd", "thrust_back", "thrust_left", "thrust_right", "torque",
	"power_gen", "power_draw", "battery", "fuel_cap", "heat_cap", "heat_diss", "shield_cap",
	"shield_regen", "cargo_cap", "sensor_range", "hp_total", "part_count", "cost", "weapons", "dps",
	"accel_fwd", "turn_accel",
]

static func part_ids() -> Array[String]:
	var out: Array[String] = []
	for k: Variant in DB.parts:
		out.append(str(k))
	out.sort()
	return out

static func mod_ids() -> Array[String]:
	var out: Array[String] = []
	for k: Variant in DB.mods:
		out.append(str(k))
	out.sort()
	return out

static func logic_part_ids() -> Array[String]:
	var out: Array[String] = []
	for k: Variant in DB.parts:
		if (DB.parts[k] as Dictionary).has("logic"):
			out.append(str(k))
	out.sort()
	return out

static func weapon_part_ids() -> Array[String]:
	var out: Array[String] = []
	for k: Variant in DB.parts:
		var d: Dictionary = DB.parts[k]
		if d.has("weapon") and str(d.get("weapon", "")) != "":
			out.append(str(k))
	out.sort()
	return out

static func multi_cell_ids() -> Array[String]:
	var out: Array[String] = []
	for k: Variant in DB.parts:
		var s: Array = (DB.parts[k] as Dictionary).get("size", [1, 1])
		if int(s[0]) > 1 or int(s[1]) > 1:
			out.append(str(k))
	out.sort()
	return out

static func random_name(rng: RandomNumberGenerator) -> String:
	return NAME_POOL[rng.randi_range(0, NAME_POOL.size() - 1)]

static func decorate_part(rng: RandomNumberGenerator, d: ShipDesign, uid: int) -> void:
	if not d.parts.has(uid):
		return
	var p: Dictionary = d.parts[uid]
	if rng.randf() < 0.15:
		p["key"] = "part_%d" % rng.randi_range(1, 12)
	if rng.randf() < 0.3:
		p["toggle"] = true
	if rng.randf() < 0.2:
		p["channel"] = CHANNELS_REF[rng.randi_range(0, CHANNELS_REF.size() - 1)]
	p["paint"] = rng.randi_range(0, 15)
	var def: Dictionary = DB.parts.get(str(p.get("def", "")), {})
	if def.has("weapon"):
		var mods: Array = []
		for mid: String in mod_ids():
			if mods.size() >= 3:
				break
			if rng.randf() < 0.22:
				var mx := maxi(1, int((DB.mods[mid] as Dictionary).get("max", 1)))
				mods.append({"id": mid, "n": rng.randi_range(1, mx)})
		p["mods"] = mods
	if def.has("logic"):
		var lt := str(def.get("logic", ""))
		var ch := "ch%d" % rng.randi_range(1, 8)
		if lt == "sensor":
			p["custom"] = {
				"type": SENSOR_TYPES_REF[rng.randi_range(0, SENSOR_TYPES_REF.size() - 1)],
				"op": SENSOR_OPS_REF[rng.randi_range(0, SENSOR_OPS_REF.size() - 1)],
				"value": rng.randi_range(-50, 500),
				"channel": ch,
			}
		elif lt == "timer":
			p["custom"] = {"interval": float(rng.randi_range(1, 20)) * 0.25, "duty": 0.25 * float(rng.randi_range(1, 4)), "channel": ch}
		elif lt == "gate":
			var gate: String = GATE_TYPES_REF[rng.randi_range(0, GATE_TYPES_REF.size() - 1)]
			p["custom"] = {
				"gate": gate,
				"in_a": "ch1",
				"in_b": "" if gate == "not" else "ch2",
				"channel": ch,
			}
	elif rng.randf() < 0.08:
		p["custom"] = {"note": "n%d" % rng.randi_range(0, 99), "v": [1, 2.5, true, null], "nested": {"k": "v"}}

## Random connected design: starts from the right core and grows by attaching random parts to
## random neighbour cells of existing parts, so validate() accepts it (unless cut off by failure).
static func random_connected_design(rng: RandomNumberGenerator, max_parts: int = 60, kind: String = "ship", decorate: bool = true) -> ShipDesign:
	var d := ShipDesign.new()
	d.kind = kind
	d.name = random_name(rng)
	d.paint = rng.randi_range(0, 7)
	var core_id := "cockpit"
	if kind == "drone":
		core_id = "drone_core"
	elif kind == "station":
		core_id = "st_core"
	elif kind == "mothership":
		core_id = "cockpit"
	var core_uid := d.add_part(core_id, Vector2i.ZERO, rng.randi_range(0, 3))
	if core_uid < 0:
		return d
	var ids := part_ids()
	var target := rng.randi_range(1, maxi(1, max_parts))
	if kind == "drone":
		target = mini(target, 24)
	var guard := 0
	while d.part_count() < target and guard < target * 30 + 50:
		guard += 1
		var uids: Array = d.parts.keys()
		var puid := int(uids[rng.randi_range(0, uids.size() - 1)])
		var pcells: Array[Vector2i] = d.part_cells(puid)
		if pcells.is_empty():
			continue
		var base: Vector2i = pcells[rng.randi_range(0, pcells.size() - 1)]
		var dir: Vector2i = ShipDesign.DIRS4[rng.randi_range(0, 3)]
		var anchor := base + dir
		var def_id: String = ids[rng.randi_range(0, ids.size() - 1)]
		var rot := rng.randi_range(0, 3)
		var uid := d.add_part(def_id, anchor, rot)
		if uid < 0:
			continue
	# Random positive offset shift so designs are not always centred on the origin.
	if rng.randf() < 0.5:
		var shift := Vector2i(rng.randi_range(-4, 4), rng.randi_range(-4, 4))
		if shift != Vector2i.ZERO:
			var uids2: Array = d.parts.keys()
			for uid_v: Variant in uids2:
				var u := int(uid_v)
				var p: Dictionary = d.parts[u]
				d.move_part(u, (p.get("cell", Vector2i.ZERO) as Vector2i) + shift, int(p.get("rot", 0)))
	if decorate:
		for uid_v: Variant in d.parts.keys():
			decorate_part(rng, d, int(uid_v))
	return d

## Independent recomputation of the DESIGN.md 3.2 stats dictionary straight from DB data.
static func expected_stats(d: ShipDesign) -> Dictionary:
	var total_mass := 0.0
	var sum_mx := 0.0
	var sum_my := 0.0
	var sum_m_r2 := 0.0
	var sum_m_shape := 0.0
	var sum_cx := 0.0
	var sum_cy := 0.0
	var centres_count := 0
	var thrust_fwd := 0.0
	var thrust_back := 0.0
	var thrust_left := 0.0
	var thrust_right := 0.0
	var torque := 0.0
	var power_gen := 0.0
	var power_draw := 0.0
	var battery := 0.0
	var fuel_cap := 0.0
	var heat_cap := 0.0
	var heat_diss := 0.0
	var shield_cap := 0.0
	var shield_regen := 0.0
	var cargo_cap := 0.0
	var sensor_range := 0.0
	var hp_total := 0.0
	var cost: Dictionary = {}
	var weapons: Array = []
	var dps := 0.0
	for uid_v: Variant in d.parts:
		var uid := int(uid_v)
		var p: Dictionary = d.parts[uid_v]
		var def_id := str(p.get("def", ""))
		if not DB.parts.has(def_id):
			continue
		var def: Dictionary = DB.part(def_id)
		var rot := posmod(int(p.get("rot", 0)), 4)
		var cell: Vector2i = p.get("cell", Vector2i.ZERO)
		var sz: Array = def.get("size", [1, 1])
		var dw := int(sz[0])
		var dh := int(sz[1])
		var w := float(dh) if (rot & 1) == 1 else float(dw)
		var h := float(dw) if (rot & 1) == 1 else float(dh)
		var cx := (float(cell.x) + w * 0.5) * float(C.PART)
		var cy := (float(cell.y) + h * 0.5) * float(C.PART)
		var m := float(def.get("mass", 0.0))
		total_mass += m
		sum_mx += m * cx
		sum_my += m * cy
		sum_m_r2 += m * (cx * cx + cy * cy)
		sum_m_shape += m * (w * w + h * h) * (float(C.PART) * float(C.PART) / 12.0)
		sum_cx += cx
		sum_cy += cy
		centres_count += 1
		var th := float(def.get("thrust", 0.0))
		if th > 0.0:
			if bool(def.get("omni", false)):
				thrust_fwd += th
				thrust_back += th
				thrust_left += th
				thrust_right += th
			else:
				if rot == 0:
					thrust_fwd += th
				elif rot == 1:
					thrust_right += th
				elif rot == 2:
					thrust_back += th
				else:
					thrust_left += th
		torque += float(def.get("torque", 0.0))
		var pw := float(def.get("power", 0.0))
		if pw > 0.0:
			power_gen += pw
		elif pw < 0.0:
			power_draw -= pw
		battery += float(def.get("energy_cap", 0.0))
		fuel_cap += float(def.get("fuel_cap", 0.0))
		heat_cap += float(def.get("heat_cap", 0.0))
		heat_diss += float(def.get("heat_diss", 0.0))
		shield_cap += float(def.get("shield", 0.0))
		shield_regen += float(def.get("shield_regen", 0.0))
		cargo_cap += float(def.get("cargo", 0.0))
		sensor_range = maxf(sensor_range, float(def.get("sensor", 0.0)))
		hp_total += float(def.get("hp", 0.0))
		var cdef: Variant = def.get("cost", {})
		if cdef is Dictionary:
			for rid_v: Variant in (cdef as Dictionary):
				var rid := str(rid_v)
				cost[rid] = int(cost.get(rid, 0)) + int((cdef as Dictionary)[rid_v])
		if def.has("weapon") and str(def.get("weapon", "")) != "":
			weapons.append(uid)
			var wdef: Dictionary = DB.weapon(str(def.get("weapon", "")))
			if not wdef.is_empty():
				dps += float(wdef.get("dmg", 0.0)) * float(wdef.get("rate", 0.0)) * float(wdef.get("pellets", 1.0))
	var com := Vector2.ZERO
	if total_mass > 0.0:
		com = Vector2(sum_mx / total_mass, sum_my / total_mass)
	elif centres_count > 0:
		com = Vector2(sum_cx / float(centres_count), sum_cy / float(centres_count))
	var inertia := 0.0
	if total_mass > 0.0:
		inertia = sum_m_r2 - total_mass * com.length_squared() + sum_m_shape
	inertia = maxf(inertia, 0.0)
	var accel_fwd := thrust_fwd / total_mass if total_mass > 0.0 else 0.0
	var turn_accel := torque * clampf(0.5 + total_mass / 100.0, 0.5, 8.0) / inertia if inertia > 0.0 else 0.0
	return {
		"mass": total_mass, "com": com, "inertia": inertia,
		"thrust_fwd": thrust_fwd, "thrust_back": thrust_back, "thrust_left": thrust_left, "thrust_right": thrust_right,
		"torque": torque, "power_gen": power_gen, "power_draw": power_draw, "battery": battery,
		"fuel_cap": fuel_cap, "heat_cap": heat_cap, "heat_diss": heat_diss, "shield_cap": shield_cap,
		"shield_regen": shield_regen, "cargo_cap": cargo_cap, "sensor_range": sensor_range,
		"hp_total": hp_total, "part_count": d.parts.size(), "cost": cost, "weapons": weapons,
		"dps": dps, "accel_fwd": accel_fwd, "turn_accel": turn_accel,
	}

static func _close(a: float, b: float, rel: float, abs_eps: float) -> bool:
	if not is_finite(a) or not is_finite(b):
		return false
	return absf(a - b) <= maxf(abs_eps, rel * maxf(absf(a), absf(b)))

## Compares every field of DESIGN 3.2 between got and expected. `tag` identifies the case in
## failure messages (include the seed).
static func check_stats(t: TestCtx, got: Dictionary, exp: Dictionary, tag: String, rel: float = 1e-9, abs_eps: float = 1e-6) -> int:
	var fails := 0
	for k: String in STAT_KEYS:
		if not got.has(k):
			fails += 1
			t.ok(false, "%s: missing stats key '%s'" % [tag, k])
	if not got.has("weapons") and not got.has("cost"):
		pass
	for k: String in ["mass", "inertia", "thrust_fwd", "thrust_back", "thrust_left", "thrust_right", "torque",
			"power_gen", "power_draw", "battery", "fuel_cap", "heat_cap", "heat_diss", "shield_cap",
			"shield_regen", "cargo_cap", "sensor_range", "hp_total", "dps", "accel_fwd", "turn_accel"]:
		if not got.has(k):
			continue
		var gv: Variant = got[k]
		var ev: Variant = exp[k]
		var okv: bool = (gv is float or gv is int) and _close(float(gv), float(ev), rel, abs_eps)
		if not okv:
			fails += 1
		t.ok(okv, "%s: %s got %s want %s" % [tag, k, str(gv), str(ev)])
	if got.has("com"):
		var gc: Variant = got["com"]
		var ec: Vector2 = exp["com"]
		var okc: bool = gc is Vector2 and _close((gc as Vector2).x, ec.x, rel, abs_eps) and _close((gc as Vector2).y, ec.y, rel, abs_eps)
		if not okc:
			fails += 1
		t.ok(okc, "%s: com got %s want %s" % [tag, str(gc), str(ec)])
	if got.has("part_count"):
		var okp: bool = int(got["part_count"]) == int(exp["part_count"])
		if not okp:
			fails += 1
		t.ok(okp, "%s: part_count got %s want %s" % [tag, str(got["part_count"]), str(exp["part_count"])])
	if got.has("cost"):
		var okcost: bool = got["cost"] == exp["cost"]
		if not okcost:
			fails += 1
		t.ok(okcost, "%s: cost got %s want %s" % [tag, str(got["cost"]), str(exp["cost"])])
	if got.has("weapons"):
		var okw: bool = got["weapons"] == exp["weapons"]
		if not okw:
			fails += 1
		t.ok(okw, "%s: weapons got %s want %s" % [tag, str(got["weapons"]), str(exp["weapons"])])
	return fails

## Returns "" when the stats dict is internally sane, else a description.
static func stats_sanity_problem(d: ShipDesign, s: Dictionary) -> String:
	for k: String in ["mass", "inertia", "thrust_fwd", "thrust_back", "thrust_left", "thrust_right", "torque",
			"power_gen", "power_draw", "battery", "fuel_cap", "heat_cap", "heat_diss", "shield_cap",
			"shield_regen", "cargo_cap", "sensor_range", "hp_total", "dps", "accel_fwd", "turn_accel"]:
		if not s.has(k):
			return "missing key %s" % k
		var v: Variant = s[k]
		if not (v is float or v is int):
			return "%s is not a number: %s" % [k, str(v)]
		if not is_finite(float(v)):
			return "%s is not finite: %s" % [k, str(v)]
		if float(v) < 0.0 and k != "torque":
			return "%s is negative: %s" % [k, str(v)]
	var com_v: Variant = s.get("com")
	if not (com_v is Vector2):
		return "com is not a Vector2: %s" % str(com_v)
	var com: Vector2 = com_v
	if not is_finite(com.x) or not is_finite(com.y):
		return "com is not finite: %s" % str(com)
	if d.parts.is_empty():
		if float(s["mass"]) != 0.0:
			return "empty design mass %s" % str(s["mass"])
		if s["cost"] != {} or s["weapons"] != []:
			return "empty design has cost/weapons"
		return ""
	if float(s["mass"]) <= 0.0:
		return "mass <= 0: %s" % str(s["mass"])
	if float(s["inertia"]) < 0.0:
		return "inertia < 0: %s" % str(s["inertia"])
	var b: Rect2i = d.bounds()
	var lo := Vector2(float(b.position.x) * C.PART, float(b.position.y) * C.PART)
	var hi := Vector2(float(b.position.x + b.size.x) * C.PART, float(b.position.y + b.size.y) * C.PART)
	var eps := 1e-4
	if com.x < lo.x - eps or com.x > hi.x + eps or com.y < lo.y - eps or com.y > hi.y + eps:
		return "com %s outside bounds px [%s, %s]" % [str(com), str(lo), str(hi)]
	if s["cost"] is not Dictionary:
		return "cost not a Dictionary"
	for rid_v: Variant in (s["cost"] as Dictionary):
		if not (rid_v is String) or not ((s["cost"] as Dictionary)[rid_v] is int or (s["cost"] as Dictionary)[rid_v] is float):
			return "cost entry bad: %s" % str(rid_v)
	if not (s["weapons"] is Array):
		return "weapons not an array"
	return ""

## Cost of a design computed straight from DB: parts + equipped mod stacks.
static func calc_cost(d: ShipDesign) -> Dictionary:
	var out: Dictionary = {}
	for uid_v: Variant in d.parts:
		var p: Dictionary = d.parts[uid_v]
		var def: Dictionary = DB.parts.get(str(p.get("def", "")), {})
		if not def.is_empty():
			var c: Variant = def.get("cost", {})
			if c is Dictionary:
				for rid_v: Variant in (c as Dictionary):
					var rid := str(rid_v)
					out[rid] = int(out.get(rid, 0)) + int((c as Dictionary)[rid_v])
		var mods_v: Variant = p.get("mods", [])
		if mods_v is Array:
			for m_v: Variant in (mods_v as Array):
				if not (m_v is Dictionary):
					continue
				var md: Dictionary = m_v
				var mid := str(md.get("id", ""))
				var n := int(md.get("n", 1))
				var mdef: Dictionary = DB.mods.get(mid, {})
				if mdef.is_empty():
					continue
				var mc: Variant = mdef.get("cost", {})
				if mc is Dictionary:
					for rid_v: Variant in (mc as Dictionary):
						var rid2 := str(rid_v)
						out[rid2] = int(out.get(rid2, 0)) + int((mc as Dictionary)[rid_v]) * n
	return out

static func cost_delta(new_cost: Dictionary, old_cost: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	var keys: Dictionary = {}
	for k: Variant in new_cost:
		keys[str(k)] = true
	for k: Variant in old_cost:
		keys[str(k)] = true
	for k_v: Variant in keys:
		var rid := str(k_v)
		var dv := int(new_cost.get(rid, 0)) - int(old_cost.get(rid, 0))
		if dv != 0:
			out[rid] = dv
	return out

## Full structural consistency check of a ShipDesign's index/parts geometry.
static func geometry_problem(d: ShipDesign, check_channel: bool = true, check_paint_max: bool = true) -> String:
	var seen: Dictionary = {}
	var total_cells := 0
	for uid_v: Variant in d.parts:
		var uid := int(uid_v)
		if uid <= 0:
			return "non-positive uid %d" % uid
		var p: Variant = d.parts[uid_v]
		if not (p is Dictionary):
			return "part uid %d is not a Dictionary" % uid
		var pd: Dictionary = p
		var def_id := str(pd.get("def", ""))
		if not DB.parts.has(def_id):
			return "uid %d has unknown def '%s'" % [uid, def_id]
		var cell_v: Variant = pd.get("cell", Vector2i.ZERO)
		if not (cell_v is Vector2i):
			return "uid %d cell is %s" % [uid, str(cell_v)]
		var rot := int(pd.get("rot", 0))
		if rot < 0 or rot > 3:
			return "uid %d rot %d out of 0..3" % [uid, rot]
		var cells: Array[Vector2i] = d.footprint(def_id, cell_v, rot)
		var pcells: Array[Vector2i] = d.part_cells(uid)
		if pcells != cells:
			return "uid %d part_cells differs from footprint" % uid
		if cells.is_empty():
			return "uid %d has empty footprint" % uid
		for c: Vector2i in cells:
			if seen.has(c):
				return "cell %s shared by uid %d and %d" % [str(c), int(seen[c]), uid]
			seen[c] = uid
			var at := d.part_at(c)
			if at != uid:
				return "part_at(%s)=%d but belongs to uid %d" % [str(c), at, uid]
			total_cells += 1
		if int(pd.get("paint", 0)) < 0 or (check_paint_max and int(pd.get("paint", 0)) > 15):
			return "uid %d paint %s out of range" % [uid, str(pd.get("paint", 0))]
		if not (pd.get("toggle", false) is bool):
			return "uid %d toggle not bool" % uid
		if not ShipDesign.is_valid_key(str(pd.get("key", ""))):
			return "uid %d has invalid key '%s'" % [uid, str(pd.get("key", ""))]
		var ch := str(pd.get("channel", ""))
		if check_channel and ch != "" and not BuilderModel.is_valid_channel(ch):
			return "uid %d has invalid channel '%s'" % [uid, ch]
		var mv: Variant = pd.get("mods", [])
		if not (mv is Array):
			return "uid %d mods not array" % uid
		var ids: Dictionary = {}
		for m_v: Variant in (mv as Array):
			if not (m_v is Dictionary):
				return "uid %d mod entry not dict" % uid
			var m: Dictionary = m_v
			var mid := str(m.get("id", ""))
			if not DB.mods.has(mid):
				return "uid %d unknown mod '%s'" % [uid, mid]
			if ids.has(mid):
				return "uid %d duplicate mod '%s'" % [uid, mid]
			ids[mid] = true
			var maxn := maxi(1, int((DB.mods[mid] as Dictionary).get("max", 1)))
			var n := int(m.get("n", 1))
			if n < 1 or n > maxn:
				return "uid %d mod '%s' stack %d out of 1..%d" % [uid, mid, n, maxn]
		if not (pd.get("custom", {}) is Dictionary):
			return "uid %d custom not dict" % uid
	if d._cell_index.size() != total_cells:
		return "_cell_index has %d entries, parts cover %d cells" % [d._cell_index.size(), total_cells]
	for c_v: Variant in d._cell_index:
		if not (c_v is Vector2i):
			return "_cell_index holds non-Vector2i key %s" % str(c_v)
		var c: Vector2i = c_v
		var u := int(d._cell_index[c_v])
		if not seen.has(c):
			return "_cell_index cell %s does not belong to any part footprint" % str(c)
		if int(seen[c]) != u:
			return "_cell_index cell %s maps to uid %d, footprint says %d" % [str(c), u, int(seen[c])]
		if d.part_at(c) != u:
			return "part_at(%s) disagrees with _cell_index" % str(c)
	return ""

## to_dict() without the allocator counter, for history comparisons that must not depend on
## which uids have been handed out in the past.
static func dict_without_next_uid(d: ShipDesign) -> Dictionary:
	var x := d.to_dict()
	x.erase("next_uid")
	return x

static func snapshot(d: ShipDesign) -> String:
	return JSON.stringify(d.to_dict())

## Snapshot that ignores the uid allocator counter (history comparisons; see model_soak).
static func snapshot_no_nuid(d: ShipDesign) -> String:
	return JSON.stringify(dict_without_next_uid(d))

## Short human-readable summary of the first difference between two design dictionaries.
static func dict_diff(a: Dictionary, b: Dictionary) -> String:
	for k: Variant in ["name", "kind", "paint", "next_uid", "meta", "v"]:
		if a.get(k) != b.get(k):
			return "%s: %s vs %s" % [str(k), str(a.get(k)).substr(0, 60), str(b.get(k)).substr(0, 60)]
	var pa: Array = a.get("parts", [])
	var pb: Array = b.get("parts", [])
	if pa.size() != pb.size():
		var ua: Array = []
		var ub: Array = []
		for p: Variant in pa:
			ua.append(int((p as Dictionary).get("uid", 0)))
		for p: Variant in pb:
			ub.append(int((p as Dictionary).get("uid", 0)))
		return "part count %d vs %d; uids %s vs %s" % [pa.size(), pb.size(), str(ua).substr(0, 120), str(ub).substr(0, 120)]
	for i in mini(pa.size(), pb.size()):
		var x: Dictionary = pa[i]
		var y: Dictionary = pb[i]
		if x != y:
			for f: String in ["uid", "def", "cell", "rot", "key", "toggle", "channel", "mods", "paint", "custom"]:
				if x.get(f) != y.get(f):
					return "part[%d] uid %s field %s: %s vs %s" % [i, str(x.get("uid")), f, str(x.get(f)).substr(0, 80), str(y.get(f)).substr(0, 80)]
			return "part[%d] differs" % i
	return ""
