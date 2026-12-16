class_name ShipDesign
extends RefCounted
## One ship model for the builder, runtime, saves and enemies (DESIGN.md 3.1 / 3.2).

const BLUEPRINT_PREFIX := "QL1:"
const KINDS: Array[String] = ["ship", "mothership", "drone", "station"]
const MAX_PARTS := 6000
const WARN_PARTS := 5000
const MAX_PAYLOAD_BYTES := 400 * 1024
const MAX_RAW_BYTES := 16 * 1024 * 1024
const MAX_CELL_COORD := 10000
const DIRS4: Array[Vector2i] = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]
const MOBILE_KINDS: Array[String] = ["ship", "mothership", "drone"]
const REQUIRED_CORE := {
	"ship": "pilot",
	"mothership": "pilot",
	"drone": "drone",
	"station": "station",
}

var name: String = "Untitled"
var kind: String = "ship"
var parts: Dictionary = {}         # uid:int -> part Dictionary
var next_uid: int = 1
var paint: int = 0
var meta: Dictionary = {}

var _cell_index: Dictionary = {}   # Vector2i -> uid
var _stats_valid: bool = false
var _stats_cache: Dictionary = {}

# --- geometry -------------------------------------------------------------------------------

func footprint(def_id: String, cell: Vector2i, rot: int) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	if not DB.parts.has(def_id):
		return out
	var r := posmod(rot, 4)
	var size: Vector2i = DB.part_size(def_id, r)
	for dy in size.y:
		for dx in size.x:
			out.append(cell + Vector2i(dx, dy))
	return out

func part_cells(uid: int) -> Array[Vector2i]:
	if not parts.has(uid):
		return []
	var p: Dictionary = parts[uid]
	return footprint(str(p.get("def", "")), p.get("cell", Vector2i.ZERO), int(p.get("rot", 0)))

func part_at(cell: Vector2i) -> int:
	return int(_cell_index.get(cell, 0))

func get_part(uid: int) -> Dictionary:
	if not parts.has(uid):
		return {}
	return parts[uid]

func bounds() -> Rect2i:
	if parts.is_empty():
		return Rect2i(0, 0, 0, 0)
	var first := true
	var min_x := 0
	var min_y := 0
	var max_x := 0
	var max_y := 0
	for uid_v: Variant in parts:
		var p: Dictionary = parts[uid_v]
		var def_id := str(p.get("def", ""))
		if not DB.parts.has(def_id):
			continue
		var cell: Vector2i = p.get("cell", Vector2i.ZERO)
		var size: Vector2i = DB.part_size(def_id, int(p.get("rot", 0)))
		var x0 := cell.x
		var y0 := cell.y
		var x1 := cell.x + size.x - 1
		var y1 := cell.y + size.y - 1
		if first:
			first = false
			min_x = x0
			min_y = y0
			max_x = x1
			max_y = y1
		else:
			min_x = mini(min_x, x0)
			min_y = mini(min_y, y0)
			max_x = maxi(max_x, x1)
			max_y = maxi(max_y, y1)
	if first:
		return Rect2i(0, 0, 0, 0)
	return Rect2i(min_x, min_y, max_x - min_x + 1, max_y - min_y + 1)

func part_count() -> int:
	return parts.size()

func core_uids() -> Array[int]:
	var out: Array[int] = []
	for uid_v: Variant in parts:
		var p: Dictionary = parts[uid_v]
		var def: Dictionary = DB.parts.get(str(p.get("def", "")), {})
		if not str(def.get("core", "")).is_empty():
			out.append(int(uid_v))
	return out

func connected_groups() -> Array:
	var groups: Array = []
	if parts.is_empty():
		return groups
	var visited: Dictionary = {}
	var stack: Array[int] = []
	for uid_v: Variant in parts.keys():
		var start: int = int(uid_v)
		if visited.has(start):
			continue
		var group: Array[int] = []
		stack.clear()
		stack.append(start)
		visited[start] = true
		while not stack.is_empty():
			var cur: int = stack.pop_back()
			group.append(cur)
			var p: Dictionary = parts[cur]
			var def_id := str(p.get("def", ""))
			if not DB.parts.has(def_id):
				continue
			var cell: Vector2i = p.get("cell", Vector2i.ZERO)
			var size: Vector2i = DB.part_size(def_id, int(p.get("rot", 0)))
			for dy in size.y:
				for dx in size.x:
					var c := Vector2i(cell.x + dx, cell.y + dy)
					for d: Vector2i in DIRS4:
						var n: int = int(_cell_index.get(c + d, 0))
						if n != 0 and not visited.has(n):
							visited[n] = true
							stack.append(n)
		groups.append(group)
	return groups

# --- editing --------------------------------------------------------------------------------

func add_part(def_id: String, cell: Vector2i, rot: int = 0) -> int:
	if not DB.parts.has(def_id):
		return -1
	if parts.size() >= MAX_PARTS:
		return -1
	if absi(cell.x) > MAX_CELL_COORD or absi(cell.y) > MAX_CELL_COORD:
		return -1
	var r := posmod(rot, 4)
	var cells: Array[Vector2i] = footprint(def_id, cell, r)
	if cells.is_empty():
		return -1
	for c: Vector2i in cells:
		if _cell_index.has(c):
			return -1
	var uid := maxi(next_uid, 1)
	while parts.has(uid):
		uid += 1
	next_uid = uid + 1
	parts[uid] = {
		"def": def_id,
		"cell": cell,
		"rot": r,
		"key": "",
		"toggle": false,
		"channel": "",
		"mods": [],
		"paint": 0,
		"custom": {},
	}
	for c: Vector2i in cells:
		_cell_index[c] = uid
	_invalidate()
	return uid

func remove_part(uid: int) -> bool:
	if not parts.has(uid):
		return false
	var p: Dictionary = parts[uid]
	var cells: Array[Vector2i] = footprint(str(p.get("def", "")), p.get("cell", Vector2i.ZERO), int(p.get("rot", 0)))
	for c: Vector2i in cells:
		if int(_cell_index.get(c, 0)) == uid:
			_cell_index.erase(c)
	parts.erase(uid)
	_invalidate()
	return true

func move_part(uid: int, cell: Vector2i, rot: int) -> bool:
	if not parts.has(uid):
		return false
	if absi(cell.x) > MAX_CELL_COORD or absi(cell.y) > MAX_CELL_COORD:
		return false
	var p: Dictionary = parts[uid]
	var def_id := str(p.get("def", ""))
	var r := posmod(rot, 4)
	var new_cells: Array[Vector2i] = footprint(def_id, cell, r)
	if new_cells.is_empty():
		return false
	for c: Vector2i in new_cells:
		var occ: int = int(_cell_index.get(c, 0))
		if occ != 0 and occ != uid:
			return false
	var old_cells: Array[Vector2i] = footprint(def_id, p.get("cell", Vector2i.ZERO), int(p.get("rot", 0)))
	for c: Vector2i in old_cells:
		if int(_cell_index.get(c, 0)) == uid:
			_cell_index.erase(c)
	p["cell"] = cell
	p["rot"] = r
	for c: Vector2i in new_cells:
		_cell_index[c] = uid
	_invalidate()
	return true

func _rebuild_index() -> void:
	_cell_index.clear()
	for uid_v: Variant in parts:
		var uid: int = int(uid_v)
		var p: Dictionary = parts[uid_v]
		var cells: Array[Vector2i] = footprint(str(p.get("def", "")), p.get("cell", Vector2i.ZERO), int(p.get("rot", 0)))
		for c: Vector2i in cells:
			_cell_index[c] = uid
	_invalidate()

func _invalidate() -> void:
	_stats_valid = false
	_stats_cache = {}

# --- validation -----------------------------------------------------------------------------

func validate() -> Dictionary:
	var errors: Array[String] = []
	var warnings: Array[String] = []
	var count := parts.size()
	var req_core: String = str(REQUIRED_CORE.get(kind, "pilot"))
	var core_found := false
	var has_thrust := false
	var has_power_src := false
	var has_fuel := false
	var has_drive := false
	var drive_name := ""
	var drive_cell := Vector2i.ZERO
	var unknown_parts: Array[int] = []

	for uid_v: Variant in parts:
		var uid: int = int(uid_v)
		var p: Dictionary = parts[uid_v]
		var def_id := str(p.get("def", ""))
		var cell: Vector2i = p.get("cell", Vector2i.ZERO)
		if not DB.parts.has(def_id):
			unknown_parts.append(uid)
			errors.append("Unknown part '%s' at %s" % [def_id, _cell_text(cell)])
			continue
		var def: Dictionary = DB.parts[def_id]
		var pname := str(def.get("name", def_id))
		if str(def.get("core", "")) == req_core:
			core_found = true
		if float(def.get("thrust", 0.0)) > 0.0:
			has_thrust = true
		if float(def.get("power", 0.0)) > 0.0:
			has_power_src = true
		if float(def.get("fuel_cap", 0.0)) > 0.0:
			has_fuel = true
		if (def.has("warp_range") or def_id == "cruise_drive") and not has_drive:
			has_drive = true
			drive_name = pname
			drive_cell = cell
		if def.has("weapon"):
			var mods_v: Variant = p.get("mods", [])
			if mods_v is Array:
				for m_v: Variant in mods_v:
					if not (m_v is Dictionary):
						continue
					var mid := str((m_v as Dictionary).get("id", ""))
					if not DB.mods.has(mid):
						warnings.append("Weapon %s at %s has unknown mod '%s'" % [pname, _cell_text(cell), mid])

	if not core_found:
		errors.append("No %s core: a %s needs a '%s' core" % [req_core, kind, req_core])

	if count > 0:
		var groups: Array = connected_groups()
		for group_v: Variant in groups:
			var group: Array = group_v
			var group_has_core := false
			for u_v: Variant in group:
				var u: int = int(u_v)
				if unknown_parts.has(u):
					continue
				var gd: Dictionary = DB.parts.get(str((parts[u] as Dictionary).get("def", "")), {})
				if not str(gd.get("core", "")).is_empty():
					group_has_core = true
					break
			if not group_has_core:
				var first_uid: int = int(group[0])
				var fp: Dictionary = parts[first_uid]
				var fdef_id := str(fp.get("def", ""))
				var fcell: Vector2i = fp.get("cell", Vector2i.ZERO)
				var fname := str(DB.parts.get(fdef_id, {}).get("name", fdef_id))
				errors.append("%d part(s) not connected to a core, e.g. %s at %s" % [group.size(), fname, _cell_text(fcell)])

	if kind == "drone" and count > 24:
		errors.append("Drone has %d parts (limit is 24)" % count)

	if count > WARN_PARTS:
		warnings.append("Design has %d parts (over %d); performance may suffer" % [count, WARN_PARTS])

	if MOBILE_KINDS.has(kind) and not has_thrust:
		warnings.append("No thruster: this %s cannot move" % kind)
	if not has_power_src:
		warnings.append("No power source: add a reactor, solar panel or station core")
	if has_drive and not has_fuel:
		warnings.append("%s at %s has no fuel tank" % [drive_name, _cell_text(drive_cell)])

	# Airlocks and docking clamps need an open cell in front of them to be usable.
	for uid_v: Variant in parts:
		var p2: Dictionary = parts[uid_v]
		var d2: Dictionary = DB.parts.get(str(p2.get("def", "")), {})
		if not (bool(d2.get("dock", false)) or bool(d2.get("airlock", false))):
			continue
		var rot2 := posmod(int(p2.get("rot", 0)), 4)
		var f2 := C.facing(rot2)
		var dv := Vector2i(roundi(f2.x), roundi(f2.y))
		var own2: Dictionary = {}
		var cells2: Array[Vector2i] = footprint(str(p2.get("def", "")), p2.get("cell", Vector2i.ZERO), rot2)
		for c2: Vector2i in cells2:
			own2[c2] = true
		for c2: Vector2i in cells2:
			var front := c2 + dv
			if own2.has(front):
				continue
			if int(_cell_index.get(front, 0)) != 0:
				warnings.append("%s at %s is blocked by another part in front of it" % [str(d2.get("name", "")), _cell_text(p2.get("cell", Vector2i.ZERO))])
				break

	return {"ok": errors.is_empty(), "errors": errors, "warnings": warnings}

static func _cell_text(cell: Vector2i) -> String:
	return "(%d,%d)" % [cell.x, cell.y]

# --- stats ----------------------------------------------------------------------------------

## Reaction wheels scale with the ship they turn, so big hulls are not hopelessly sluggish while
## mass placed far from the centre still costs turn rate through the inertia. The runtime uses the
## same factor when it applies the torque.
static func torque_scale_for(total_mass: float) -> float:
	return clampf(0.5 + total_mass / 100.0, 0.5, 8.0)

func compute_stats() -> Dictionary:
	if _stats_valid:
		return _stats_cache.duplicate(true)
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
	var cos_half_cell := C.PART * C.PART / 12.0

	for uid_v: Variant in parts:
		var uid: int = int(uid_v)
		var p: Dictionary = parts[uid_v]
		var def_id := str(p.get("def", ""))
		if not DB.parts.has(def_id):
			continue
		var def: Dictionary = DB.parts[def_id]
		var rot := posmod(int(p.get("rot", 0)), 4)
		var cell: Vector2i = p.get("cell", Vector2i.ZERO)
		var size: Vector2i = DB.part_size(def_id, rot)
		var w := float(size.x)
		var h := float(size.y)
		var cx := (float(cell.x) + w * 0.5) * float(C.PART)
		var cy := (float(cell.y) + h * 0.5) * float(C.PART)
		var m := float(def.get("mass", 0.0))
		total_mass += m
		sum_mx += m * cx
		sum_my += m * cy
		sum_m_r2 += m * (cx * cx + cy * cy)
		sum_m_shape += m * (w * w + h * h) * cos_half_cell
		sum_cx += cx
		sum_cy += cy
		centres_count += 1

		var thrust_v := float(def.get("thrust", 0.0))
		if thrust_v > 0.0:
			if bool(def.get("omni", false)):
				thrust_fwd += thrust_v
				thrust_back += thrust_v
				thrust_left += thrust_v
				thrust_right += thrust_v
			else:
				match rot:
					0:
						thrust_fwd += thrust_v
					1:
						thrust_right += thrust_v
					2:
						thrust_back += thrust_v
					3:
						thrust_left += thrust_v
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
			for r_v: Variant in (cdef as Dictionary):
				var rid := str(r_v)
				cost[rid] = int(cost.get(rid, 0)) + int((cdef as Dictionary)[r_v])
		if def.has("weapon"):
			var wid := str(def.get("weapon", ""))
			if wid != "":
				weapons.append(uid)
				var wdef: Dictionary = DB.weapons.get(wid, {})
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
	var turn_accel := torque * torque_scale_for(total_mass) / inertia if inertia > 0.0 else 0.0

	var stats: Dictionary = {
		"mass": total_mass,
		"com": com,
		"inertia": inertia,
		"thrust_fwd": thrust_fwd,
		"thrust_back": thrust_back,
		"thrust_left": thrust_left,
		"thrust_right": thrust_right,
		"torque": torque,
		"power_gen": power_gen,
		"power_draw": power_draw,
		"battery": battery,
		"fuel_cap": fuel_cap,
		"heat_cap": heat_cap,
		"heat_diss": heat_diss,
		"shield_cap": shield_cap,
		"shield_regen": shield_regen,
		"cargo_cap": cargo_cap,
		"sensor_range": sensor_range,
		"hp_total": hp_total,
		"part_count": parts.size(),
		"cost": cost,
		"weapons": weapons,
		"dps": dps,
		"accel_fwd": accel_fwd,
		"turn_accel": turn_accel,
	}
	_stats_cache = stats
	_stats_valid = true
	return stats.duplicate(true)

# --- serialisation --------------------------------------------------------------------------

func to_dict() -> Dictionary:
	var out_parts: Array = []
	for uid_v: Variant in parts:
		var uid: int = int(uid_v)
		var p: Dictionary = parts[uid_v]
		var cell: Vector2i = p.get("cell", Vector2i.ZERO)
		var mods_out: Array = []
		var mods_v: Variant = p.get("mods", [])
		if mods_v is Array:
			for m_v: Variant in mods_v:
				if m_v is Dictionary:
					mods_out.append({"id": str((m_v as Dictionary).get("id", "")), "n": int((m_v as Dictionary).get("n", 1))})
		var custom_v: Variant = p.get("custom", {})
		var custom_out: Variant = _sanitize_json(custom_v) if custom_v is Dictionary else {}
		out_parts.append({
			"uid": uid,
			"def": str(p.get("def", "")),
			"cell": [cell.x, cell.y],
			"rot": posmod(int(p.get("rot", 0)), 4),
			"key": str(p.get("key", "")),
			"toggle": bool(p.get("toggle", false)),
			"channel": str(p.get("channel", "")),
			"mods": mods_out,
			"paint": int(p.get("paint", 0)),
			"custom": custom_out,
		})
	return {
		"v": 1,
		"name": name,
		"kind": kind,
		"next_uid": next_uid,
		"paint": paint,
		"meta": _sanitize_json(meta),
		"parts": out_parts,
	}

static func from_dict(d: Dictionary) -> ShipDesign:
	var ds := ShipDesign.new()
	var nv: Variant = d.get("name", "Untitled")
	ds.name = str(nv) if (nv is String or nv is StringName) else "Untitled"
	var kv: Variant = d.get("kind", "ship")
	if kv is String and KINDS.has(kv):
		ds.kind = kv
	else:
		ds.kind = "ship"
	ds.paint = maxi(0, _to_int(d.get("paint", 0), 0))
	ds.next_uid = maxi(1, _to_int(d.get("next_uid", 1), 1))
	var mv: Variant = d.get("meta", {})
	ds.meta = _sanitize_json(mv) if mv is Dictionary else {}

	var raw_parts: Variant = d.get("parts", [])
	var entries: Array = []
	if raw_parts is Array:
		entries = raw_parts
	elif raw_parts is Dictionary:
		for k_v: Variant in raw_parts:
			var v_v: Variant = (raw_parts as Dictionary)[k_v]
			if v_v is Dictionary:
				var copy: Dictionary = (v_v as Dictionary).duplicate(true)
				if not copy.has("uid"):
					var kuid := _to_int(k_v, 0)
					if kuid <= 0 and k_v is String and (k_v as String).is_valid_int():
						kuid = int(k_v)
					copy["uid"] = kuid
				entries.append(copy)

	for e_v: Variant in entries:
		if ds.parts.size() >= MAX_PARTS:
			break
		if not (e_v is Dictionary):
			continue
		var ed: Dictionary = e_v
		var uid := _to_int(ed.get("uid", 0), 0)
		if uid <= 0 or ds.parts.has(uid):
			continue
		var dv: Variant = ed.get("def", "")
		if not (dv is String or dv is StringName):
			continue
		var def_id := str(dv)
		if not DB.parts.has(def_id):
			continue
		var cell_v: Variant = _parse_cell(ed.get("cell", null))
		if cell_v == null:
			continue
		var cell: Vector2i = cell_v
		if absi(cell.x) > MAX_CELL_COORD or absi(cell.y) > MAX_CELL_COORD:
			continue
		var rot := clampi(_to_int(ed.get("rot", 0), 0), 0, 3)
		var cells: Array[Vector2i] = ds.footprint(def_id, cell, rot)
		if cells.is_empty():
			continue
		var blocked := false
		for c: Vector2i in cells:
			if ds._cell_index.has(c):
				blocked = true
				break
		if blocked:
			continue
		var key := _clean_key(ed.get("key", ""))
		var tog_v: Variant = ed.get("toggle", false)
		var toggle: bool = tog_v if tog_v is bool else false
		var ch_v: Variant = ed.get("channel", "")
		var channel: String = str(ch_v) if (ch_v is String or ch_v is StringName) else ""
		var mods := _clean_mods(ed.get("mods", []))
		var paint_i := maxi(0, _to_int(ed.get("paint", 0), 0))
		var cu_v: Variant = ed.get("custom", {})
		var custom: Dictionary = _sanitize_json(cu_v) if cu_v is Dictionary else {}
		ds.parts[uid] = {
			"def": def_id,
			"cell": cell,
			"rot": rot,
			"key": key,
			"toggle": toggle,
			"channel": channel,
			"mods": mods,
			"paint": paint_i,
			"custom": custom,
		}
		for c: Vector2i in cells:
			ds._cell_index[c] = uid
		if uid >= ds.next_uid:
			ds.next_uid = uid + 1
	ds.next_uid = maxi(ds.next_uid, 1)
	ds._invalidate()
	return ds

func to_blueprint() -> String:
	var text := JSON.stringify(to_dict())
	# Godot 4.8 exposes deflate through PackedByteArray.compress() (zlib-wrapped deflate).
	var packed: PackedByteArray = text.to_utf8_buffer().compress(FileAccess.COMPRESSION_DEFLATE)
	var payload := Marshalls.raw_to_base64(packed)
	var sum := _checksum16(payload)
	return "%s%s-%04x" % [BLUEPRINT_PREFIX, payload, sum]

static func from_blueprint(s: String) -> ShipDesign:
	if not s.begins_with(BLUEPRINT_PREFIX):
		return null
	var dash := s.rfind("-")
	var prefix_len := BLUEPRINT_PREFIX.length()
	if dash <= prefix_len or s.length() - dash - 1 != 4:
		return null
	var b64 := s.substr(prefix_len, dash - prefix_len)
	var hex := s.substr(dash + 1)
	if b64.is_empty() or not _is_hex4(hex):
		return null
	var max_b64 := (MAX_PAYLOAD_BYTES * 4) / 3 + 8
	if b64.length() > max_b64:
		return null
	if not _valid_base64(b64):
		return null
	if _checksum16(b64) != hex.to_lower().hex_to_int():
		return null
	var payload: PackedByteArray = Marshalls.base64_to_raw(b64)
	if payload.size() < 2 or payload.size() > MAX_PAYLOAD_BYTES:
		return null
	# Sanity-check the zlib header before handing garbage to the decompressor.
	var cmf: int = payload[0]
	var flg: int = payload[1]
	if (cmf & 0x0F) != 8 or ((cmf * 256 + flg) % 31) != 0:
		return null
	var raw: PackedByteArray = payload.decompress_dynamic(MAX_RAW_BYTES, FileAccess.COMPRESSION_DEFLATE)
	if raw.is_empty() or raw.size() > MAX_RAW_BYTES:
		return null
	var text := raw.get_string_from_utf8()
	if text.is_empty():
		return null
	var json := JSON.new()
	if json.parse(text) != OK:
		return null
	var parsed: Variant = json.data
	if not (parsed is Dictionary):
		return null
	return from_dict(parsed)

# --- copying --------------------------------------------------------------------------------

func clone() -> ShipDesign:
	var c := ShipDesign.new()
	c.name = name
	c.kind = kind
	c.next_uid = next_uid
	c.paint = paint
	c.meta = meta.duplicate(true)
	c._cell_index.clear()
	for uid_v: Variant in parts:
		var uid: int = int(uid_v)
		var p: Dictionary = parts[uid_v]
		var np := _copy_part(p)
		c.parts[uid] = np
		var cells: Array[Vector2i] = c.footprint(str(np["def"]), np["cell"], int(np["rot"]))
		for cc: Vector2i in cells:
			c._cell_index[cc] = uid
	if _stats_valid:
		c._stats_cache = _stats_cache.duplicate(true)
		c._stats_valid = true
	return c

## Removes the given parts from this design and returns them as a new design at the same cells.
func extract(uids: Array) -> ShipDesign:
	var out := ShipDesign.new()
	out.name = name
	out.kind = kind
	out.paint = paint
	out.meta = meta.duplicate(true)
	out.next_uid = maxi(next_uid, 1)
	var wanted: Dictionary = {}
	for u_v: Variant in uids:
		var u := _to_int(u_v, 0)
		if u > 0:
			wanted[u] = true
	var max_uid := 0
	for uid_v: Variant in parts.keys():
		var uid: int = int(uid_v)
		if not wanted.has(uid):
			continue
		var p: Dictionary = parts[uid_v]
		var np := _copy_part(p)
		out.parts[uid] = np
		var cells: Array[Vector2i] = out.footprint(str(np["def"]), np["cell"], int(np["rot"]))
		for cc: Vector2i in cells:
			out._cell_index[cc] = uid
		max_uid = maxi(max_uid, uid)
	for uid_v: Variant in wanted:
		var uid: int = int(uid_v)
		if parts.has(uid):
			remove_part(uid)
	out.next_uid = maxi(out.next_uid, max_uid + 1)
	out._invalidate()
	return out

static func _copy_part(p: Dictionary) -> Dictionary:
	var np: Dictionary = {}
	np["def"] = str(p.get("def", ""))
	np["cell"] = p.get("cell", Vector2i.ZERO)
	np["rot"] = int(p.get("rot", 0))
	np["key"] = str(p.get("key", ""))
	np["toggle"] = bool(p.get("toggle", false))
	# A malformed channel value (not a string) is ignored, never stringified into a gate that can
	# silently disable the part.
	var chv: Variant = p.get("channel", "")
	np["channel"] = _clean_channel(chv)
	var mods_out: Array = []
	var mods_v: Variant = p.get("mods", [])
	if mods_v is Array:
		for m_v: Variant in mods_v:
			if m_v is Dictionary:
				mods_out.append({"id": str((m_v as Dictionary).get("id", "")), "n": int((m_v as Dictionary).get("n", 1))})
	np["mods"] = mods_out
	np["paint"] = int(p.get("paint", 0))
	var cv: Variant = p.get("custom", {})
	np["custom"] = (cv as Dictionary).duplicate(true) if cv is Dictionary else {}
	return np

# --- helpers --------------------------------------------------------------------------------

static func is_valid_key(k: String) -> bool:
	if k == "":
		return true
	if not k.begins_with("part_"):
		return false
	var rest := k.substr(5)
	if not rest.is_valid_int():
		return false
	if rest.length() > 1 and rest.begins_with("0"):
		return false
	var n := int(rest)
	return n >= 1 and n <= C.BIND_SLOTS and ("part_%d" % n) == k

static func _clean_key(v: Variant) -> String:
	if v is String and is_valid_key(v):
		return v
	return ""

## Logic channel names: empty, or 1..16 characters of letters, digits and underscore.
static func is_valid_channel(k: String) -> bool:
	if k == "":
		return true
	if k.length() > 16:
		return false
	for i in k.length():
		var c := k.unicode_at(i)
		var ok := (c >= 48 and c <= 57) or (c >= 65 and c <= 90) or (c >= 97 and c <= 122) or c == 95
		if not ok:
			return false
	return true

static func _clean_channel(v: Variant) -> String:
	if v is StringName:
		v = String(v)
	if not (v is String):
		return ""
	var s: String = v
	if not is_valid_channel(s):
		return ""
	return s

static func _clean_mods(v: Variant) -> Array:
	var out: Array = []
	if not (v is Array):
		return out
	for e_v: Variant in (v as Array):
		if not (e_v is Dictionary):
			continue
		var ed: Dictionary = e_v
		var idv: Variant = ed.get("id", "")
		if not (idv is String or idv is StringName):
			continue
		var id := str(idv)
		if not DB.mods.has(id):
			continue
		var md: Dictionary = DB.mods[id]
		var maxn := maxi(1, _to_int(md.get("max", 1), 1))
		var n := clampi(_to_int(ed.get("n", 1), 1), 1, maxn)
		var merged := false
		for existing_v: Variant in out:
			var existing: Dictionary = existing_v
			if str(existing.get("id", "")) == id:
				existing["n"] = mini(maxn, int(existing.get("n", 1)) + n)
				merged = true
				break
		if not merged:
			out.append({"id": id, "n": n})
	return out

## JSON round-trips numbers as floats; turn integral floats back into ints so custom/meta data
## compares equal after a blueprint round-trip and re-encodes deterministically.
static func _sanitize_json(v: Variant) -> Variant:
	if v is Dictionary:
		var out: Dictionary = {}
		for k_v: Variant in (v as Dictionary):
			var key: String = str(k_v)
			out[key] = _sanitize_json((v as Dictionary)[k_v])
		return out
	if v is Array:
		var arr: Array = []
		for item_v: Variant in (v as Array):
			arr.append(_sanitize_json(item_v))
		return arr
	if v is float:
		var fv: float = v
		if is_finite(fv) and fv == floor(fv) and absf(fv) < 1.0e15:
			return int(fv)
		return fv
	if v is int or v is String or v is bool:
		return v
	if v == null:
		return null
	return str(v)

static func _to_int(v: Variant, fallback: int) -> int:
	if v is int:
		return v
	if v is float:
		if is_finite(v):
			return int(clampf(v, -2147483000.0, 2147483000.0))
		return fallback
	if v is bool:
		return 1 if v else 0
	return fallback

static func _parse_cell(v: Variant) -> Variant:
	if v is Vector2i:
		return v
	if v is Vector2:
		var vv: Vector2 = v
		if is_finite(vv.x) and is_finite(vv.y):
			return Vector2i(roundi(vv.x), roundi(vv.y))
		return null
	if v is Array:
		var arr: Array = v
		if arr.size() >= 2:
			var xv: Variant = arr[0]
			var yv: Variant = arr[1]
			var xok: bool = xv is int or xv is float or xv is bool
			var yok: bool = yv is int or yv is float or yv is bool
			if xok and yok:
				return Vector2i(_to_int(xv, 0), _to_int(yv, 0))
	return null

static func _checksum16(s: String) -> int:
	var h := 0x811C9DC5
	var bytes: PackedByteArray = s.to_utf8_buffer()
	for b: int in bytes:
		h = ((h ^ b) * 0x01000193) & 0xFFFFFFFF
	return (h ^ (h >> 16)) & 0xFFFF

static func _is_hex4(s: String) -> bool:
	if s.length() != 4:
		return false
	for i in 4:
		var c := s.unicode_at(i)
		var digit := (c >= 48 and c <= 57) or (c >= 97 and c <= 102) or (c >= 65 and c <= 70)
		if not digit:
			return false
	return true

static func _valid_base64(s: String) -> bool:
	if s.length() % 4 != 0:
		return false
	var pad := 0
	for i in s.length():
		var c := s.unicode_at(i)
		if c == 61: # '='
			pad += 1
			if pad > 2:
				return false
		elif (c >= 65 and c <= 90) or (c >= 97 and c <= 122) or (c >= 48 and c <= 57) or c == 43 or c == 47:
			if pad > 0:
				return false
		else:
			return false
	return true
