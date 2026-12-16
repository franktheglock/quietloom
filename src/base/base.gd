class_name PlayerBase
extends RefCounted
## One player-built planet outpost: identity, module grid (planet tile coords -> module dictionary),
## power/shield state and a saved-persistent record. Runtime simulation lives in BaseManager /
## BaseDefense; visuals live in BaseView.
##
## Module dictionary keys (per the Milestone 5b brief):
##   id: String, def: Dictionary, origin: Vector2i, size: Vector2i, hp: float, enabled: bool,
##   storage: Dictionary (resource id -> qty), recipe: String, tick: float, custom: Dictionary

var id: String = ""
var name: String = "Outpost"
var system_id: int = 0
var planet_key: String = ""
var planet_id: int = 0
var planet_kind: String = "planet"
var planet_seed: int = 0
var modules: Dictionary = {}          # Vector2i -> module Dictionary

# Transient runtime state (not saved).
var planet_node: Node2D = null
var view: BaseView = null
var powered: Dictionary = {}           # Vector2i -> bool (transient, recomputed each tick)
var tracers: Array[Dictionary] = []    # [{from, to, color, age}]
var defense_acc: float = 0.0
var attack_toast_cd: float = 0.0

# Mirrored / saved runtime values.
var battery: float = 0.0
var battery_cap: float = 0.0
var shield: float = 0.0
var power_gen: float = 0.0
var power_demand: float = 0.0
var power_ratio: float = 1.0
var visited: bool = false

func module_at_tile(tile: Vector2i) -> Dictionary:
	for o_v: Variant in modules:
		var m: Dictionary = modules[o_v]
		if BaseBuild.module_has_tile(m, tile.x, tile.y):
			return m
	return {}

func module_origin_at_tile(tile: Vector2i) -> Vector2i:
	for o_v: Variant in modules:
		var m: Dictionary = modules[o_v]
		if BaseBuild.module_has_tile(m, tile.x, tile.y):
			var ov: Variant = m.get("origin", Vector2i.ZERO)
			return ov as Vector2i if ov is Vector2i else Vector2i.ZERO
	return Vector2i(-999999, -999999)

func has_module_id(part_id: String) -> bool:
	for o_v: Variant in modules:
		var m: Dictionary = modules[o_v]
		if str(m.get("id", "")) == part_id:
			return true
	return false

func module_ids() -> Array[String]:
	var out: Array[String] = []
	for o_v: Variant in modules:
		out.append(str((modules[o_v] as Dictionary).get("id", "")))
	return out

func sorted_origins() -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for o_v: Variant in modules:
		if o_v is Vector2i:
			out.append(o_v as Vector2i)
	out.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		if a.y != b.y:
			return a.y < b.y
		return a.x < b.x
	)
	return out

func module_world_rect(m: Dictionary) -> Rect2:
	var p: Variant = planet_node
	var ov: Variant = m.get("origin", Vector2i.ZERO)
	var sv: Variant = m.get("size", Vector2i.ONE)
	var o: Vector2i = ov as Vector2i if ov is Vector2i else Vector2i.ZERO
	var s: Vector2i = sv as Vector2i if sv is Vector2i else Vector2i.ONE
	return BaseBuild.rect_from_tiles(p, o, s)

func module_world_center(m: Dictionary) -> Vector2:
	var r := module_world_rect(m)
	return r.position + r.size * 0.5

func module_world_center_at(origin: Vector2i) -> Vector2:
	var m_v: Variant = modules.get(origin, null)
	if m_v is Dictionary:
		return module_world_center(m_v as Dictionary)
	return Vector2.ZERO

## Bounding box of every module footprint in tiles.
func tile_bounds() -> Rect2i:
	if modules.is_empty():
		return Rect2i()
	var first := true
	var lo := Vector2i.ZERO
	var hi := Vector2i.ZERO
	for o_v: Variant in modules:
		var m: Dictionary = modules[o_v]
		var ov: Variant = m.get("origin", Vector2i.ZERO)
		var sv: Variant = m.get("size", Vector2i.ONE)
		var o: Vector2i = ov as Vector2i if ov is Vector2i else Vector2i.ZERO
		var s: Vector2i = sv as Vector2i if sv is Vector2i else Vector2i.ONE
		if first:
			first = false
			lo = o
			hi = o + s
		else:
			lo.x = mini(lo.x, o.x)
			lo.y = mini(lo.y, o.y)
			hi.x = maxi(hi.x, o.x + s.x)
			hi.y = maxi(hi.y, o.y + s.y)
	return Rect2i(lo, hi - lo)
