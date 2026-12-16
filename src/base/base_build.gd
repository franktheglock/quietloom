class_name BaseBuild
extends RefCounted
## Static helpers for planet base parts: definitions from data/base_parts.json, footprints, costs,
## recipe lists, tile/world rectangle conversions and circle-vs-rectangle collision resolution.
## Shared by BaseManager, BaseDefense, BaseView, BasePanel and the on-foot build mode.

const PART_TABLE := "base_parts"
const MIN_BASE_GAP_TILES := 3
const RIM_FRACTION := 0.05
const TILE_PX := 16.0

static func defs() -> Dictionary:
	var t: Variant = DB.table(PART_TABLE)
	if t is Dictionary:
		return t as Dictionary
	return {}

static func ids() -> Array[String]:
	var out: Array[String] = []
	var table := defs()
	for id_v: Variant in table:
		if table[id_v] is Dictionary:
			out.append(str(id_v))
	return out

static func def(part_id: String) -> Dictionary:
	var table := defs()
	var v: Variant = table.get(part_id, null)
	if v is Dictionary:
		return v as Dictionary
	return {}

static func has_part(part_id: String) -> bool:
	return not def(part_id).is_empty()

## Footprint in tiles (x = width, y = height).
static func footprint(part_id: String) -> Vector2i:
	var d := def(part_id)
	var sv: Variant = d.get("size", [1, 1])
	if sv is Array and (sv as Array).size() >= 2:
		var a: Array = sv as Array
		return Vector2i(maxi(1, int(a[0])), maxi(1, int(a[1])))
	return Vector2i(1, 1)

static func part_name(part_id: String) -> String:
	var d := def(part_id)
	return str(d.get("name", part_id.capitalize()))

static func power_of(part_id: String) -> float:
	return float(def(part_id).get("power", 0.0))

static func storage_of(part_id: String) -> int:
	return maxi(0, int(def(part_id).get("storage", 0)))

static func hp_of(part_id: String) -> float:
	return maxf(1.0, float(def(part_id).get("hp", 100.0)))

static func pool_cap_of(part_id: String) -> int:
	return maxi(0, int(def(part_id).get("power_cap", 0)))

static func category_of(part_id: String) -> String:
	return str(def(part_id).get("cat", "utility"))

## Cost dictionary of a part ({} in Creative mode).
static func cost_of(part_id: String, creative: bool = false) -> Dictionary:
	if creative:
		return {}
	var cv: Variant = def(part_id).get("cost", {})
	return (cv as Dictionary).duplicate() if cv is Dictionary else {}

## 50 % refund of a cost dictionary, rounded down per entry.
static func refund_cost(cost: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	for k_v: Variant in cost:
		var key := str(k_v)
		var qty := int(cost[k_v])
		if qty <= 0:
			continue
		var half := qty / 2
		if half > 0:
			out[key] = half
	return out

## Human-readable cost string, e.g. "6 Ferrite Plate, 2 Circuits  ·  40 cr". "FREE" when empty.
static func cost_text(cost: Dictionary) -> String:
	if cost.is_empty():
		return "FREE"
	var keys: Array = cost.keys()
	keys.sort()
	var parts: Array[String] = []
	for k_v: Variant in keys:
		var key := str(k_v)
		var qty := int(cost[k_v])
		if qty <= 0:
			continue
		if key == "credits":
			parts.append("%d cr" % qty)
		else:
			parts.append("%d %s" % [qty, str(DB.res(key).get("name", key))])
	if parts.is_empty():
		return "FREE"
	return ", ".join(parts)

## Refine recipes (cat == "refine") in data/recipes.json order.
static func refine_recipes() -> Array[String]:
	var out: Array[String] = []
	var rt: Variant = DB.table("recipes")
	if not (rt is Dictionary):
		return out
	var table: Dictionary = rt as Dictionary
	for id_v: Variant in table:
		var rid := str(id_v)
		var rv: Variant = table[id_v]
		if rv is Dictionary and str((rv as Dictionary).get("cat", "")) == "refine" and not (rv as Dictionary).has("upgrade"):
			out.append(rid)
	return out

## Fabricator recipes: ammo and consumables.
static func fabricate_recipes() -> Array[String]:
	var out: Array[String] = []
	var rt: Variant = DB.table("recipes")
	if not (rt is Dictionary):
		return out
	var table: Dictionary = rt as Dictionary
	for id_v: Variant in table:
		var rid := str(id_v)
		var rv: Variant = table[id_v]
		if not (rv is Dictionary):
			continue
		var rec: Dictionary = rv as Dictionary
		if rec.has("upgrade"):
			continue
		var cat := str(rec.get("cat", ""))
		if cat == "ammo" or cat == "consumable":
			out.append(rid)
	return out

## Default recipe for a production module, or "" when not a production module.
static func default_recipe(part_id: String) -> String:
	if part_id == "refiner":
		var rr := refine_recipes()
		return rr[0] if not rr.is_empty() else ""
	if part_id == "fabricator":
		var fr := fabricate_recipes()
		return fr[0] if not fr.is_empty() else ""
	return ""

static func recipes_for_module(part_id: String) -> Array[String]:
	if part_id == "refiner":
		return refine_recipes()
	if part_id == "fabricator":
		return fabricate_recipes()
	return []

static func recipe_valid_for(part_id: String, recipe_id: String) -> bool:
	return recipes_for_module(part_id).has(recipe_id) and not Crafting.recipe(recipe_id).is_empty()

static func is_windy(planet: Variant) -> bool:
	if planet == null:
		return false
	var biome_v: Variant = planet.get("biome") if planet is Object else null
	if biome_v is Dictionary:
		var biome: Dictionary = biome_v
		if biome.has("windy"):
			return bool(biome["windy"])
		var wv: Variant = biome.get("weather", null)
		if wv is Dictionary:
			var w: Dictionary = wv
			if int(w.get("storm", 0)) >= 2 or int(w.get("blizzard", 0)) >= 2:
				return true
	var bid := ""
	if planet is Object:
		var bv: Variant = planet.get("biome_id")
		if bv is String:
			bid = str(bv)
	return bid == "tundra" or bid == "frozen" or bid == "stormlocked" or bid == "ocean"

static func daylight_of(planet: Variant) -> float:
	if planet != null and planet is Object and planet.has_method("daylight"):
		var v: Variant = planet.call("daylight")
		if v is float or v is int:
			return clampf(float(v), 0.0, 1.0)
	return 1.0

## World-space top-left of a tile's 16x16 px cell (tile_to_world returns the tile centre).
static func tile_top_left(planet: Variant, tx: int, ty: int) -> Vector2:
	if planet == null or not (planet is Object):
		return Vector2(float(tx) * TILE_PX, float(ty) * TILE_PX)
	var v: Variant = planet.call("tile_to_world", tx, ty)
	var center: Vector2 = v if v is Vector2 else Vector2(float(tx) * TILE_PX, float(ty) * TILE_PX)
	return center - Vector2(TILE_PX * 0.5, TILE_PX * 0.5)

static func rect_from_tiles(planet: Variant, origin: Vector2i, size: Vector2i) -> Rect2:
	return Rect2(tile_top_left(planet, origin.x, origin.y), Vector2(float(size.x) * TILE_PX, float(size.y) * TILE_PX))

static func rect_center(planet: Variant, origin: Vector2i, size: Vector2i) -> Vector2:
	var r := rect_from_tiles(planet, origin, size)
	return r.position + r.size * 0.5

static func tile_of(planet: Variant, world_pos: Vector2) -> Vector2i:
	if planet == null or not (planet is Object):
		return Vector2i(floori(world_pos.x / TILE_PX), floori(world_pos.y / TILE_PX))
	var v: Variant = planet.call("world_to_tile", world_pos)
	if v is Vector2i:
		return v as Vector2i
	return Vector2i.ZERO

## True when tile (tx, ty) lies inside the footprint rectangle of module m.
static func module_has_tile(m: Dictionary, tx: int, ty: int) -> bool:
	var ov: Variant = m.get("origin", Vector2i.ZERO)
	var sv: Variant = m.get("size", Vector2i.ONE)
	if not (ov is Vector2i) or not (sv is Vector2i):
		return false
	var o: Vector2i = ov as Vector2i
	var s: Vector2i = sv as Vector2i
	return tx >= o.x and ty >= o.y and tx < o.x + s.x and ty < o.y + s.y

## Circle vs axis-aligned rectangles resolution (same behaviour as SurfaceWalk.resolve_ship).
static func resolve_rects(world_pos: Vector2, radius: float, rects: Array) -> Vector2:
	if rects.is_empty() or radius <= 0.0:
		return world_pos
	var p := world_pos
	var r2 := radius * radius
	for _pass in 2:
		var moved := false
		for rv: Variant in rects:
			if not (rv is Rect2):
				continue
			var rect: Rect2 = rv as Rect2
			var cx := clampf(p.x, rect.position.x, rect.end.x)
			var cy := clampf(p.y, rect.position.y, rect.end.y)
			var dx := p.x - cx
			var dy := p.y - cy
			var d2 := dx * dx + dy * dy
			if d2 >= r2:
				continue
			moved = true
			if d2 > 1e-8:
				var d := sqrt(d2)
				p += Vector2(dx, dy) / d * (radius - d)
			else:
				var left := p.x - rect.position.x
				var right := rect.end.x - p.x
				var top := p.y - rect.position.y
				var bottom := rect.end.y - p.y
				var m := minf(minf(left, right), minf(top, bottom))
				if m == left:
					p.x = rect.position.x - radius
				elif m == right:
					p.x = rect.end.x + radius
				elif m == top:
					p.y = rect.position.y - radius
				else:
					p.y = rect.end.y + radius
		if not moved:
			break
	return p

static func storage_used(storage: Dictionary) -> int:
	var total := 0
	for k_v: Variant in storage:
		var q := int(storage[k_v])
		if q > 0:
			total += q
	return total

static func storage_count(storage: Dictionary, res_id: String) -> int:
	var q := int(storage.get(res_id, 0))
	return q if q > 0 else 0
