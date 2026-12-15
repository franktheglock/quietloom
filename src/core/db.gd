extends Node
## Loads every data/*.json table at start and offers lookups that never return null.

const DATA_DIR := "res://data/"

var tables: Dictionary = {}        # basename -> parsed JSON
var parts: Dictionary = {}         # id -> part def (the key is also stored as "id")
var weapons: Dictionary = {}
var mods: Dictionary = {}
var resources: Dictionary = {}
var tiles: Array = []              # index = tile id
var tile_by_key: Dictionary = {}
var _warned: Dictionary = {}

func _ready() -> void:
	load_all()

func load_all() -> void:
	tables.clear()
	var dir := DirAccess.open(DATA_DIR)
	if dir == null:
		push_error("DB: cannot open " + DATA_DIR)
		return
	var files: Array = []
	for f in dir.get_files():
		if f.ends_with(".json"):
			files.append(f)
	files.sort()
	for f: String in files:
		var path := DATA_DIR + f
		var text := FileAccess.get_file_as_string(path)
		var parsed: Variant = JSON.parse_string(text)
		if parsed == null:
			push_error("DB: bad JSON in " + path)
			continue
		tables[f.get_basename()] = parsed
	_index()

func _index() -> void:
	parts.clear()
	weapons.clear()
	mods.clear()
	resources.clear()
	tiles.clear()
	tile_by_key.clear()
	for id: String in table("parts"):
		var d: Dictionary = table("parts")[id]
		d["id"] = id
		parts[id] = d
	for id: String in table("weapons"):
		var d: Dictionary = table("weapons")[id]
		d["id"] = id
		weapons[id] = d
	for id: String in table("mods"):
		var d: Dictionary = table("mods")[id]
		d["id"] = id
		mods[id] = d
	for id: String in table("resources"):
		var d: Dictionary = table("resources")[id]
		d["id"] = id
		resources[id] = d
	var t: Variant = table("tiles")
	if t is Array:
		tiles.resize(256)
		for i in 256:
			tiles[i] = {}
		for d: Dictionary in t:
			var id := int(d.get("id", 0))
			if id <= 0 or id >= 256:
				push_error("DB: tile id out of range: %s" % str(d))
				continue
			var mask := 0
			var names: Array = d.get("flags", [])
			for n: Variant in names:
				match str(n):
					"floor":
						mask |= C.T_FLOOR
					"solid":
						mask |= C.T_SOLID
					"liquid":
						mask |= C.T_LIQUID
					"hazard":
						mask |= C.T_HAZARD
					"door":
						mask |= C.T_DOOR
					"glass":
						mask |= C.T_GLASS
					"breach":
						mask |= C.T_BREACH
					"vision":
						mask |= C.T_VISION
					_:
						push_warning("DB: unknown tile flag '%s' on tile %d" % [str(n), id])
			d["flags_mask"] = mask
			tiles[id] = d
			tile_by_key[str(d.get("key", ""))] = id

func table(table_name: String) -> Variant:
	return tables.get(table_name, {})

func has_table(table_name: String) -> bool:
	return tables.has(table_name)

func part(id: String) -> Dictionary:
	return _lookup(parts, id, "part")

func weapon(id: String) -> Dictionary:
	return _lookup(weapons, id, "weapon")

func mod(id: String) -> Dictionary:
	return _lookup(mods, id, "mod")

func res(id: String) -> Dictionary:
	if id.begins_with("part:"):
		var p := part(id.substr(5))
		if p.is_empty():
			return {}
		return {"id": id, "name": p.get("name", id), "cat": "part", "value": part_value(id.substr(5)), "color": [0.6, 0.7, 0.8]}
	return _lookup(resources, id, "resource")

func tile(id: int) -> Dictionary:
	if id <= 0 or id >= tiles.size():
		return {}
	return tiles[id]

func tile_id(key: String) -> int:
	return int(tile_by_key.get(key, 0))

func tile_flags(id: int) -> int:
	return int(tile(id).get("flags_mask", 0))

## Credits value of a part (sum of its resource costs).
func part_value(part_id: String) -> int:
	var total := 0
	var cost: Dictionary = part(part_id).get("cost", {})
	for r: String in cost:
		total += int(res(r).get("value", 0)) * int(cost[r])
	return total

## Footprint size [w, h] of a part after rotation.
func part_size(part_id: String, rot: int) -> Vector2i:
	var s: Array = part(part_id).get("size", [1, 1])
	var w := int(s[0])
	var h := int(s[1])
	return Vector2i(h, w) if (rot & 1) == 1 else Vector2i(w, h)

func _lookup(dict: Dictionary, id: String, what: String) -> Dictionary:
	if dict.has(id):
		return dict[id]
	if id != "" and not _warned.has(what + ":" + id):
		_warned[what + ":" + id] = true
		push_warning("DB: unknown %s '%s'" % [what, id])
	return {}
