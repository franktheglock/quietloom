class_name BaseManager
extends Node
## Owns every player planet outpost: placement rules, power/storage/production simulation,
## landing-pad services, respawn anchors, defense delegation, procedural views and save/load.
##
## Persistence: Save.register(self, "bases"). Bases are keyed by system + body + seed + planet
## tile footprints; module origins are planet tile coordinates (16 px tiles relative to the
## planet's tile-world origin). Only bases on the planet the player is currently landed on are
## simulated (no offline simulation); other bases keep their stored state until visited.
##
## Module dictionary keys: id, def, origin, size, hp, enabled, storage, recipe, tick, custom.
## Storage model: modules flagged `pool` in data/base_parts.json (outpost_core, storage_vault)
## form the base's shared pool; other modules have their own small buffers. Mining/production
## deposit into the shared pool first and overflow into module buffers.

const SAVE_KEY := "bases"
const SAVE_VERSION := 1
const BASE_ID_PREFIX := "base_"
const MINER_TIME := 3.0
const PRODUCER_TIME := 4.0
const SHIELD_CAP := 400.0
const TRACER_LIFE := 0.12
const MAX_TRACERS := 64

## Optional explicit inventory (defaults to Inventory.current()).
var inventory: Inventory = null
## Optional parent for BaseView nodes (defaults to Game.world).
var view_parent: Node = null
## Planet context used when place_part/can_place are called without an explicit planet argument.
var build_planet: Node2D = null
## Extra world-space ship rectangles to treat as blocking placements (test hook).
var extra_ship_rects: Array[Rect2] = []
## Registered planets by key (weak refs) so standalone/offline worlds can resolve bases.
var registered_planets: Dictionary = {}
var defense: BaseDefense = null

var _bases: Dictionary = {}          # id -> PlayerBase (insertion order)
var _next_id: int = 1
var _save_registered: bool = false
var _tracer_scratch: Array = []

func _init() -> void:
	defense = BaseDefense.new()

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_PAUSABLE
	_ensure_save()

func _exit_tree() -> void:
	if _save_registered:
		var cur: Variant = Save.providers.get(SAVE_KEY, null)
		if cur == self:
			Save.unregister(SAVE_KEY)
		_save_registered = false
	for base: PlayerBase in _bases.values():
		if base.view != null and is_instance_valid(base.view):
			base.view.queue_free()
		base.view = null
		base.planet_node = null

func _ensure_save() -> void:
	if _save_registered:
		return
	Save.register(self, SAVE_KEY)
	_save_registered = true

func _physics_process(delta: float) -> void:
	if _bases.is_empty():
		return
	tick_all(delta, _active_planet_from_player())

func _active_planet_from_player() -> Node2D:
	var pv: Variant = Game.player
	if pv != null and is_instance_valid(pv):
		if pv.has_method("landed_planet"):
			var r: Variant = pv.call("landed_planet")
			if r is Node2D and is_instance_valid(r):
				return r as Node2D
	return null

# =============================================================================================
# Planet identity / resolution
# =============================================================================================

func _current_system() -> StarSystem:
	if Game.world is StarSystem and is_instance_valid(Game.world):
		return Game.world as StarSystem
	if Game.system is StarSystem and is_instance_valid(Game.system):
		return Game.system as StarSystem
	return null

func planet_key_for(planet: Object) -> String:
	if planet == null or not is_instance_valid(planet):
		return ""
	if planet.has_meta("base_planet_key"):
		return str(planet.get_meta("base_planet_key"))
	var sid := 0
	var kind := "planet"
	var pid := 0
	var sv := 0
	var seed_v: Variant = planet.get("seed_value")
	if seed_v is int or seed_v is float:
		sv = int(seed_v)
	var sys := _current_system()
	if sys != null:
		sid = maxi(0, sys.sid)
		for entry: Dictionary in sys.body_entries:
			if entry.get("node") == planet:
				kind = str(entry.get("kind", "planet"))
				pid = int(entry.get("id", 0))
				sv = int(entry.get("seed_value", sv))
				break
	return "%d:%s:%d:%d" % [sid, kind, pid, sv]

## Registers a planet node for key-based base resolution and returns its key.
func register_planet(planet: Node2D) -> String:
	if planet == null or not is_instance_valid(planet):
		return ""
	var key := planet_key_for(planet)
	if key != "":
		registered_planets[key] = weakref(planet)
	return key

func _entry_key(sys: StarSystem, entry: Dictionary) -> String:
	return "%d:%s:%d:%d" % [maxi(0, sys.sid), str(entry.get("kind", "planet")), int(entry.get("id", 0)), int(entry.get("seed_value", 0))]

func _planet_info(planet: Node2D) -> Dictionary:
	var key := planet_key_for(planet)
	var out := {"key": key, "system_id": 0, "kind": "planet", "id": 0, "seed": 0}
	var parts := key.split(":")
	if parts.size() >= 4:
		if parts[0].is_valid_int():
			out["system_id"] = int(parts[0])
		out["kind"] = parts[1]
		if parts[2].is_valid_int():
			out["id"] = int(parts[2])
		if parts[3].is_valid_int():
			out["seed"] = int(parts[3])
	if planet != null and is_instance_valid(planet):
		var kv: Variant = planet.get("kind")
		if kv is String and str(kv) != "":
			out["kind"] = str(kv)
		var sv: Variant = planet.get("seed_value")
		if sv is int or sv is float:
			out["seed"] = int(sv)
	var sys := _current_system()
	if sys != null:
		out["system_id"] = maxi(0, sys.sid)
		for entry: Dictionary in sys.body_entries:
			if entry.get("node") == planet:
				out["kind"] = str(entry.get("kind", "planet"))
				out["id"] = int(entry.get("id", 0))
				out["seed"] = int(entry.get("seed_value", int(out["seed"])))
				break
	return out

func _resolve_planet(base: PlayerBase) -> Node2D:
	if base == null:
		return null
	if base.planet_node != null and is_instance_valid(base.planet_node) and base.planet_node.is_inside_tree():
		return base.planet_node
	base.planet_node = null
	var key := base.planet_key
	if key == "":
		return null
	var sys := _current_system()
	if sys != null:
		for entry: Dictionary in sys.body_entries:
			if _entry_key(sys, entry) != key:
				continue
			var nv: Variant = entry.get("node", null)
			if nv is Node2D and is_instance_valid(nv):
				base.planet_node = nv as Node2D
				return base.planet_node
	var reg_v: Variant = registered_planets.get(key, null)
	if reg_v is WeakRef:
		var pv: Variant = (reg_v as WeakRef).get_ref()
		if pv is Node2D and is_instance_valid(pv):
			base.planet_node = pv as Node2D
			return base.planet_node
	return null

# =============================================================================================
# Queries
# =============================================================================================

func all_bases() -> Array:
	var out: Array = []
	for b_v: Variant in _bases.values():
		out.append(b_v)
	return out

func base_by_id(id: String) -> PlayerBase:
	if id == "":
		return null
	var v: Variant = _bases.get(id, null)
	if v is PlayerBase:
		return v as PlayerBase
	return null

func has_base(id: String) -> bool:
	return _bases.has(id)

func _as_base(base: Variant) -> PlayerBase:
	if base is PlayerBase:
		return base as PlayerBase
	if base is String:
		return base_by_id(str(base))
	return null

func bases_on_planet(planet: Node2D) -> Array:
	var out: Array = []
	if planet == null or not is_instance_valid(planet):
		return out
	var key := planet_key_for(planet)
	for b_v: Variant in _bases.values():
		var base: PlayerBase = b_v as PlayerBase
		if base.planet_key == key or base.planet_node == planet:
			base.planet_node = planet
			out.append(base)
	return out

func nearest_base_on_planet(planet: Node2D, world_pos: Vector2) -> PlayerBase:
	var best: PlayerBase = null
	var best_d := INF
	for b_v: Variant in bases_on_planet(planet):
		var base: PlayerBase = b_v as PlayerBase
		var d := INF
		if base.modules.is_empty():
			d = 0.0
		for o_v: Variant in base.modules:
			var m: Dictionary = base.modules[o_v]
			var r := base.module_world_rect(m)
			var cx := clampf(world_pos.x, r.position.x, r.end.x)
			var cy := clampf(world_pos.y, r.position.y, r.end.y)
			var dd := Vector2(world_pos.x - cx, world_pos.y - cy).length()
			if dd < d:
				d = dd
		if d < best_d:
			best_d = d
			best = base
	return best

func nearest_base(world_pos: Vector2, max_dist: float = 260.0) -> Dictionary:
	var best: Dictionary = {}
	var best_d := maxf(max_dist, 0.0)
	for b_v: Variant in _bases.values():
		var base: PlayerBase = b_v as PlayerBase
		var p := _resolve_planet(base)
		if p == null:
			continue
		if p.has_method("contains_world"):
			var cv: Variant = p.call("contains_world", world_pos)
			if cv is bool and not bool(cv):
				continue
		for o_v: Variant in base.modules:
			var m: Dictionary = base.modules[o_v]
			var r := base.module_world_rect(m)
			var cx := clampf(world_pos.x, r.position.x, r.end.x)
			var cy := clampf(world_pos.y, r.position.y, r.end.y)
			var d := Vector2(world_pos.x - cx, world_pos.y - cy).length()
			if d <= best_d:
				best_d = d
				var ov: Variant = m.get("origin", Vector2i.ZERO)
				best = {
					"base": base, "id": base.id, "name": base.name, "dist": d,
					"part": ov as Vector2i if ov is Vector2i else Vector2i.ZERO, "module": m,
				}
	return best

func base_at(world_pos: Vector2) -> PlayerBase:
	for b_v: Variant in _bases.values():
		var base: PlayerBase = b_v as PlayerBase
		var p := _resolve_planet(base)
		if p == null:
			continue
		var inside := true
		if p.has_method("contains_world"):
			var cv: Variant = p.call("contains_world", world_pos)
			if cv is bool:
				inside = bool(cv)
		if not inside:
			continue
		for o_v: Variant in base.modules:
			var m: Dictionary = base.modules[o_v]
			var r := base.module_world_rect(m)
			if r.grow(4.0).has_point(world_pos):
				return base
	return null

## Module footprint hit at a world position on `planet`, or {} when none.
func module_at_world(planet: Node2D, world_pos: Vector2) -> Dictionary:
	if planet == null or not is_instance_valid(planet):
		return {}
	var tile := BaseBuild.tile_of(planet, world_pos)
	for base_v: Variant in bases_on_planet(planet):
		var base: PlayerBase = base_v as PlayerBase
		for o_v: Variant in base.modules:
			var m: Dictionary = base.modules[o_v]
			if BaseBuild.module_has_tile(m, tile.x, tile.y):
				var ov: Variant = m.get("origin", Vector2i.ZERO)
				return {"base": base, "origin": ov as Vector2i if ov is Vector2i else Vector2i.ZERO, "module": m}
	return {}

## World-space solid rectangles of base modules near `world_pos` (for on-foot collision).
## Landing pads are flat and excluded.
func solid_rects_near(world_pos: Vector2, margin: float = 120.0) -> Array[Rect2]:
	var out: Array[Rect2] = []
	if _bases.is_empty():
		return out
	for b_v: Variant in _bases.values():
		var base: PlayerBase = b_v as PlayerBase
		var p := base.planet_node
		if p == null or not is_instance_valid(p):
			p = _resolve_planet(base)
		if p == null:
			continue
		if p.has_method("contains_world"):
			var cv: Variant = p.call("contains_world", world_pos)
			if cv is bool and not bool(cv):
				continue
		for o_v: Variant in base.modules:
			var m: Dictionary = base.modules[o_v]
			if str(m.get("id", "")) == "landing_pad":
				continue
			var r := base.module_world_rect(m)
			if r.grow(margin).has_point(world_pos):
				out.append(r)
	return out

func module_powered(base: PlayerBase, tile_origin: Vector2i) -> bool:
	if base == null:
		return false
	var mv: Variant = base.modules.get(tile_origin, null)
	if not (mv is Dictionary):
		return false
	var m: Dictionary = mv as Dictionary
	if not bool(m.get("enabled", true)):
		return false
	return bool(base.powered.get(tile_origin, false))

func player_base_count() -> int:
	return _bases.size()

# =============================================================================================
# Placement / removal / recipes / transfer
# =============================================================================================

func _inv() -> Inventory:
	if inventory != null:
		return inventory
	return Inventory.current()

func _context_planet(base_id: String) -> Node2D:
	var b := base_by_id(base_id) if base_id != "" else null
	if b != null:
		var p := b.planet_node
		if p != null and is_instance_valid(p):
			return p
		return _resolve_planet(b)
	if build_planet != null and is_instance_valid(build_planet):
		return build_planet
	var ap := _active_planet_from_player()
	if ap != null:
		return ap
	return null

func _tile_walkable(planet: Node2D, tx: int, ty: int) -> bool:
	if planet.has_method("_ensure_tile_loaded"):
		planet.call("_ensure_tile_loaded", tx, ty)
	var wp: Vector2 = planet.call("tile_to_world", tx, ty)
	if planet.has_method("is_walkable_at"):
		var wv: Variant = planet.call("is_walkable_at", wp)
		if wv is bool:
			return bool(wv)
	# Fallback: flag test via tile_at_tile / tile_at.
	var tid := 0
	if planet.has_method("tile_at_tile"):
		var tv: Variant = planet.call("tile_at_tile", tx, ty)
		if tv is int:
			tid = int(tv)
	elif planet.has_method("tile_at"):
		var tv2: Variant = planet.call("tile_at", wp)
		if tv2 is int:
			tid = int(tv2)
	if tid <= 0:
		return false
	var f := TileWorld.flags_of(tid)
	return (f & C.T_FLOOR) != 0 and (f & C.T_SOLID) == 0 and (f & C.T_LIQUID) == 0 and (f & C.T_HAZARD) == 0

func _ship_rects(planet: Node2D) -> Array[Rect2]:
	var out: Array[Rect2] = []
	for r: Rect2 in extra_ship_rects:
		out.append(r)
	var pv: Variant = Game.player
	if pv != null and is_instance_valid(pv) and pv is Player:
		var pl := pv as Player
		if pl.has_method("is_landed") and pl.is_landed() and pl.has_method("landed_planet") and pl.landed_planet() == planet:
			var v: Vessel = pl.vessel
			if v != null and is_instance_valid(v) and v.design != null:
				var b := v.design.bounds()
				if b.size.x > 0 and b.size.y > 0:
					var ps := float(C.PART)
					var local_rect := Rect2(float(b.position.x) * ps, float(b.position.y) * ps, float(b.size.x) * ps, float(b.size.y) * ps)
					var corners: Array[Vector2] = [
						local_rect.position, Vector2(local_rect.end.x, local_rect.position.y),
						Vector2(local_rect.position.x, local_rect.end.y), local_rect.end,
					]
					var first := true
					var lo := Vector2.ZERO
					var hi := Vector2.ZERO
					for c: Vector2 in corners:
						var w: Vector2 = v.to_global(c)
						if first:
							first = false
							lo = w
							hi = w
						else:
							lo.x = minf(lo.x, w.x)
							lo.y = minf(lo.y, w.y)
							hi.x = maxf(hi.x, w.x)
							hi.y = maxf(hi.y, w.y)
					out.append(Rect2(lo, hi - lo))
	return out

func _tile_rect(m_or_origin: Variant, size: Vector2i) -> Rect2i:
	if m_or_origin is Dictionary:
		var m: Dictionary = m_or_origin as Dictionary
		var ov: Variant = m.get("origin", Vector2i.ZERO)
		var sv: Variant = m.get("size", Vector2i.ONE)
		var o: Vector2i = ov as Vector2i if ov is Vector2i else Vector2i.ZERO
		var s: Vector2i = sv as Vector2i if sv is Vector2i else Vector2i.ONE
		return Rect2i(o, s)
	var o2: Vector2i = m_or_origin as Vector2i if m_or_origin is Vector2i else Vector2i.ZERO
	return Rect2i(o2, size)

## Validates placement. `planet` is required when creating a new base (base_id == "") unless
## manager.build_planet / the landed player planet is available.
func can_place(base_id: String, part_id: String, tile_origin: Vector2i, planet: Variant = null) -> Dictionary:
	var out := {"ok": false, "reason": ""}
	if not BaseBuild.has_part(part_id):
		out["reason"] = "Unknown module"
		return out
	var base: PlayerBase = null
	if base_id != "":
		base = base_by_id(base_id)
		if base == null:
			out["reason"] = "Unknown base"
			return out
	var p: Node2D = null
	if planet is Node2D:
		p = planet as Node2D
	if base != null:
		if part_id == "outpost_core":
			out["reason"] = "One core per base"
			return out
		var bp := base.planet_node
		if bp != null and is_instance_valid(bp):
			p = bp
		else:
			p = _resolve_planet(base)
	elif p == null:
		p = build_planet if (build_planet != null and is_instance_valid(build_planet)) else _active_planet_from_player()
	if p == null or not is_instance_valid(p):
		out["reason"] = "No planet below"
		return out
	if base == null and part_id != "outpost_core":
		out["reason"] = "Place an Outpost Core first"
		return out
	var size := BaseBuild.footprint(part_id)
	# Footprint must be inside the disc and on walkable ground.
	var pcenter_v: Variant = p.get("center") if p.has_method("get") else null
	var pradius_v: Variant = p.get("radius") if p.has_method("get") else null
	var has_disc: bool = (pcenter_v is Vector2) and (pradius_v is int or pradius_v is float)
	for ty in range(tile_origin.y, tile_origin.y + size.y):
		for tx in range(tile_origin.x, tile_origin.x + size.x):
			if has_disc:
				var wp: Vector2 = p.call("tile_to_world", tx, ty)
				if wp.distance_to(pcenter_v as Vector2) > float(pradius_v) * (1.0 - BaseBuild.RIM_FRACTION):
					out["reason"] = "Outside the buildable disc"
					return out
			if not _tile_walkable(p, tx, ty):
				out["reason"] = "Blocked by terrain"
				return out
	var fp_tiles := Rect2i(tile_origin, size)
	var fp_world := BaseBuild.rect_from_tiles(p, tile_origin, size)
	# Landed ship overlap.
	for sr: Rect2 in _ship_rects(p):
		if sr.size.x > 0.0 and sr.size.y > 0.0 and sr.intersects(fp_world):
			out["reason"] = "Blocked by your ship"
			return out
	# Existing modules + spacing from other bases.
	var key := planet_key_for(p)
	var expanded := Rect2i(tile_origin - Vector2i(BaseBuild.MIN_BASE_GAP_TILES, BaseBuild.MIN_BASE_GAP_TILES), size + Vector2i(BaseBuild.MIN_BASE_GAP_TILES * 2, BaseBuild.MIN_BASE_GAP_TILES * 2))
	for b_v: Variant in _bases.values():
		var other: PlayerBase = b_v as PlayerBase
		if other.id != base_id and other.planet_key != key and other.planet_node != p:
			continue
		var same_base := base != null and other.id == base.id
		for o_v: Variant in other.modules:
			var m: Dictionary = other.modules[o_v]
			var mr := _tile_rect(m, Vector2i.ONE)
			if fp_tiles.intersects(mr):
				out["reason"] = "Overlaps another module"
				return out
			if not same_base and expanded.intersects(mr):
				out["reason"] = "Too close to another base"
				return out
	# Cost.
	if not Game.is_creative():
		var cost := BaseBuild.cost_of(part_id, false)
		if not cost.is_empty():
			var inv := _inv()
			if inv == null or not inv.can_afford(cost):
				out["reason"] = "Not enough resources"
				return out
	out["ok"] = true
	out["reason"] = ""
	return out

func place_part(base_id: String, part_id: String, tile_origin: Vector2i, planet: Variant = null) -> Dictionary:
	var p: Node2D = null
	if planet is Node2D:
		p = planet as Node2D
	if base_id != "":
		var eb := base_by_id(base_id)
		if eb != null:
			if eb.planet_node != null and is_instance_valid(eb.planet_node):
				p = eb.planet_node
			elif p == null:
				p = _resolve_planet(eb)
	if p == null:
		p = build_planet if (build_planet != null and is_instance_valid(build_planet)) else _active_planet_from_player()
	if p != null and is_instance_valid(p):
		register_planet(p)
		if planet == null:
			planet = p
	var chk := can_place(base_id, part_id, tile_origin, planet)
	if not bool(chk.get("ok", false)):
		return {"ok": false, "reason": str(chk.get("reason", "Cannot place"))}
	if p == null or not is_instance_valid(p):
		return {"ok": false, "reason": "No planet below"}
	var creative := Game.is_creative()
	var inv := _inv()
	if not creative:
		var cost := BaseBuild.cost_of(part_id, false)
		if not cost.is_empty():
			if inv == null or not inv.spend(cost):
				return {"ok": false, "reason": "Not enough resources"}
	var target: PlayerBase = base_by_id(base_id) if base_id != "" else null
	if target == null:
		target = _create_base(p)
	_add_module(target, part_id, tile_origin)
	_refresh_base_state(target)
	Ev.emit("base_changed")
	return {"ok": true, "reason": "", "base_id": target.id, "id": target.id, "origin": tile_origin}

func _create_base(planet: Node2D) -> PlayerBase:
	var info := _planet_info(planet)
	var key := str(info.get("key", ""))
	var num := _next_id
	_next_id += 1
	var base := PlayerBase.new()
	base.id = "%s%d" % [BASE_ID_PREFIX, num]
	base.name = "Outpost %d" % num
	base.system_id = int(info.get("system_id", 0))
	base.planet_key = key
	base.planet_id = int(info.get("id", 0))
	base.planet_kind = str(info.get("kind", "planet"))
	base.planet_seed = int(info.get("seed", 0))
	base.planet_node = planet
	base.battery = 0.0
	base.shield = 0.0
	base.power_ratio = 1.0
	base.power_gen = 0.0
	base.power_demand = 0.0
	_bases[base.id] = base
	return base

func _add_module(base: PlayerBase, part_id: String, origin: Vector2i) -> Dictionary:
	var d := BaseBuild.def(part_id).duplicate(true)
	var custom: Dictionary = {}
	if part_id == "reactor":
		custom["burn_left"] = 0.0
	var m := {
		"id": part_id, "def": d, "origin": origin, "size": BaseBuild.footprint(part_id),
		"hp": BaseBuild.hp_of(part_id), "enabled": true, "storage": {},
		"recipe": BaseBuild.default_recipe(part_id), "tick": 0.0, "custom": custom,
	}
	base.modules[origin] = m
	if part_id == "shield_projector" and base.shield <= 0.0:
		base.shield = SHIELD_CAP
	return m

func remove_part(base_id: String, tile_origin: Vector2i) -> bool:
	var base := base_by_id(base_id)
	if base == null or not base.modules.has(tile_origin):
		return false
	var m: Dictionary = base.modules[tile_origin]
	var id := str(m.get("id", ""))
	var inv := _inv()
	var creative := Game.is_creative()
	if id == "outpost_core":
		# Deconstruct the entire base back to materials (50 %) and return all contents.
		for o_v: Variant in base.sorted_origins():
			var om: Dictionary = base.modules[o_v]
			_return_module_storage(om, inv)
			if not creative and inv != null:
				inv.refund(BaseBuild.refund_cost(BaseBuild.cost_of(str(om.get("id", "")), false)))
		_free_base(base)
		Ev.emit("base_deconstructed", {"base_id": base.id})
		Ev.emit("base_changed")
		return true
	_return_module_storage(m, inv)
	if not creative and inv != null:
		inv.refund(BaseBuild.refund_cost(BaseBuild.cost_of(id, false)))
	base.modules.erase(tile_origin)
	base.powered.erase(tile_origin)
	base.tracers.clear()
	# Losing the last projector collapses the shield pool.
	if not base.has_module_id("shield_projector"):
		base.shield = 0.0
	if base.planet_node != null and is_instance_valid(base.planet_node):
		_refresh_base_state(base)
	Ev.emit("base_changed")
	return true

func _return_module_storage(m: Dictionary, inv: Inventory) -> void:
	if inv == null:
		return
	var sv: Variant = m.get("storage", null)
	if not (sv is Dictionary):
		return
	for k_v: Variant in (sv as Dictionary).keys():
		var rid := str(k_v)
		var q := int((sv as Dictionary).get(k_v, 0))
		if q > 0 and not DB.resources.has(rid):
			continue
		if q > 0:
			inv.add(rid, q)
	(sv as Dictionary).clear()

func _free_base(base: PlayerBase) -> void:
	if base == null:
		return
	if base.view != null and is_instance_valid(base.view):
		base.view.queue_free()
	base.view = null
	base.planet_node = null
	_bases.erase(base.id)

## Called by BaseDefense when the outpost core is destroyed by damage: removes the whole base.
func destroy_base_after_core(base: PlayerBase) -> void:
	if base == null:
		return
	_free_base(base)
	Ev.emit("base_destroyed", {"base_id": base.id})
	Ev.emit("base_changed")

func toggle_part(base_id: String, tile_origin: Vector2i) -> bool:
	var base := base_by_id(base_id)
	if base == null or not base.modules.has(tile_origin):
		return false
	var m: Dictionary = base.modules[tile_origin]
	var en := bool(m.get("enabled", true))
	m["enabled"] = not en
	_refresh_base_state(base)
	Ev.emit("base_changed")
	return true

func rename_base(base: Variant, new_name: String) -> bool:
	var b := _as_base(base)
	if b == null:
		return false
	var nm := new_name.strip_edges()
	if nm == "":
		return false
	if nm.length() > 40:
		nm = nm.substr(0, 40)
	b.name = nm
	Ev.emit("base_changed")
	return true

func set_recipe(base: Variant, tile_origin: Vector2i, recipe_id: String) -> bool:
	var b := _as_base(base)
	if b == null or not b.modules.has(tile_origin):
		return false
	var m: Dictionary = b.modules[tile_origin]
	var id := str(m.get("id", ""))
	if not BaseBuild.recipe_valid_for(id, recipe_id):
		return false
	m["recipe"] = recipe_id
	m["tick"] = 0.0
	Ev.emit("base_changed")
	return true

func refiner_recipes() -> Array[String]:
	return BaseBuild.refine_recipes()

func fabricator_recipes() -> Array[String]:
	return BaseBuild.fabricate_recipes()

## Signed transfer between the player bank and a base: n > 0 moves bank -> base, n < 0 moves
## base -> bank. Returns the amount actually moved.
func transfer(inv: Variant, base: Variant, res_id: String, n: int) -> int:
	var b := _as_base(base)
	if b == null or res_id == "" or n == 0 or not DB.resources.has(res_id):
		return 0
	var inv2: Inventory = inv as Inventory if inv is Inventory else _inv()
	if inv2 == null:
		return 0
	var moved := 0
	if n > 0:
		var want := mini(n, inv2.count(res_id))
		if want <= 0:
			return 0
		moved = _add_resource_to_base(b, res_id, want)
		if moved > 0:
			inv2.remove(res_id, moved)
	else:
		var want2 := mini(-n, _total_count(b, res_id))
		if want2 <= 0:
			return 0
		moved = _take_resource(b, res_id, want2)
		if moved > 0:
			inv2.add(res_id, moved)
	if moved > 0:
		Ev.emit("base_changed")
	return moved

func transfer_to_base(inv: Variant, base: Variant, res_id: String, n: int) -> int:
	return transfer(inv, base, res_id, absi(n))

func transfer_to_bank(inv: Variant, base: Variant, res_id: String, n: int) -> int:
	return transfer(inv, base, res_id, -absi(n))

# =============================================================================================
# Storage helpers
# =============================================================================================

func pool_capacity(base: PlayerBase) -> int:
	if base == null:
		return 0
	var total := 0
	for o_v: Variant in base.modules:
		var m: Dictionary = base.modules[o_v]
		if _is_pool_module(m):
			total += BaseBuild.storage_of(str(m.get("id", "")))
	return total

func _is_pool_module(m: Dictionary) -> bool:
	var dv: Variant = m.get("def", null)
	if dv is Dictionary and (dv as Dictionary).has("pool"):
		return bool((dv as Dictionary)["pool"])
	var id := str(m.get("id", ""))
	return id == "outpost_core" or id == "storage_vault"

func _sorted_pool_first(base: PlayerBase) -> Array[Vector2i]:
	var pool: Array[Vector2i] = []
	var rest: Array[Vector2i] = []
	for o_v: Variant in base.sorted_origins():
		var m: Dictionary = base.modules[o_v]
		if _is_pool_module(m):
			pool.append(o_v)
		else:
			rest.append(o_v)
	pool.append_array(rest)
	return pool

func pool_used(base: PlayerBase) -> int:
	if base == null:
		return 0
	var total := 0
	for o_v: Variant in base.modules:
		var m: Dictionary = base.modules[o_v]
		if _is_pool_module(m):
			var sv: Variant = m.get("storage", {})
			if sv is Dictionary:
				total += BaseBuild.storage_used(sv as Dictionary)
	return total

func total_storage_used(base: PlayerBase) -> int:
	if base == null:
		return 0
	var total := 0
	for o_v: Variant in base.modules:
		var m: Dictionary = base.modules[o_v]
		var sv: Variant = m.get("storage", {})
		if sv is Dictionary:
			total += BaseBuild.storage_used(sv as Dictionary)
	return total

func total_storage_capacity(base: PlayerBase) -> int:
	if base == null:
		return 0
	var total := 0
	for o_v: Variant in base.modules:
		var m: Dictionary = base.modules[o_v]
		total += BaseBuild.storage_of(str(m.get("id", "")))
	return total

func pool_count(base: PlayerBase, res_id: String) -> int:
	if base == null:
		return 0
	var total := 0
	for o_v: Variant in base.modules:
		var m: Dictionary = base.modules[o_v]
		if not _is_pool_module(m):
			continue
		var sv: Variant = m.get("storage", {})
		if sv is Dictionary:
			total += BaseBuild.storage_count(sv as Dictionary, res_id)
	return total

func base_count(base: PlayerBase, res_id: String) -> int:
	if base == null:
		return 0
	var total := 0
	for o_v: Variant in base.modules:
		var m: Dictionary = base.modules[o_v]
		var sv: Variant = m.get("storage", {})
		if sv is Dictionary:
			total += BaseBuild.storage_count(sv as Dictionary, res_id)
	return total

func _total_count(base: PlayerBase, res_id: String) -> int:
	return base_count(base, res_id)

## Total free resource units across every module's storage.
func free_capacity(base: PlayerBase) -> int:
	if base == null:
		return 0
	var free := 0
	for o_v: Variant in base.modules:
		var m: Dictionary = base.modules[o_v]
		var cap := BaseBuild.storage_of(str(m.get("id", "")))
		if cap <= 0:
			continue
		var sv: Variant = m.get("storage", {})
		var used := BaseBuild.storage_used(sv as Dictionary) if sv is Dictionary else 0
		free += maxi(0, cap - used)
	return free

## Adds up to `n` of res_id into base storage (pool first, then module buffers). Returns added.
func _add_resource_to_base(base: PlayerBase, res_id: String, n: int) -> int:
	if base == null or n <= 0 or not DB.resources.has(res_id):
		return 0
	var remaining := n
	var added := 0
	for o_v: Vector2i in _sorted_pool_first(base):
		if remaining <= 0:
			break
		var m: Dictionary = base.modules[o_v]
		var id := str(m.get("id", ""))
		var cap := BaseBuild.storage_of(id)
		if cap <= 0:
			continue
		var sv: Variant = m.get("storage", null)
		if not (sv is Dictionary):
			sv = {}
			m["storage"] = sv
		var storage: Dictionary = sv as Dictionary
		var used := BaseBuild.storage_used(storage)
		var space := cap - used
		if space <= 0:
			continue
		var take := mini(remaining, space)
		storage[res_id] = BaseBuild.storage_count(storage, res_id) + take
		remaining -= take
		added += take
	return added

## Removes up to `n` of res_id from base storage (pool first). Returns removed; never negative.
func _take_resource(base: PlayerBase, res_id: String, n: int) -> int:
	if base == null or n <= 0 or res_id == "":
		return 0
	var remaining := n
	var taken := 0
	for o_v: Vector2i in _sorted_pool_first(base):
		if remaining <= 0:
			break
		var m: Dictionary = base.modules[o_v]
		var sv: Variant = m.get("storage", null)
		if not (sv is Dictionary):
			continue
		var storage: Dictionary = sv as Dictionary
		var have := BaseBuild.storage_count(storage, res_id)
		if have <= 0:
			continue
		var got := mini(remaining, have)
		if got >= have:
			storage.erase(res_id)
		else:
			storage[res_id] = have - got
		remaining -= got
		taken += got
	return taken

# =============================================================================================
# Simulation
# =============================================================================================

## Advances every base on `active_planet` by delta; other bases just keep state (views synced).
func tick_all(delta: float, active_planet: Node2D = null) -> void:
	for b_v: Variant in _bases.values():
		var base: PlayerBase = b_v as PlayerBase
		var p := _resolve_planet(base)
		if p != null:
			base.planet_node = p
		_ensure_view(base, p)
		if active_planet != null and p != null and p == active_planet:
			_tick_base(base, p, delta)

func _tick_base(base: PlayerBase, planet: Node2D, delta: float) -> void:
	if base == null or base.modules.is_empty():
		return
	_tick_tracers(base, delta)
	_recompute_power(base, planet, delta)
	_tick_production(base, planet, delta)
	defense.tick(self, base, planet, delta)
	_sync_view_now(base)

func _tick_tracers(base: PlayerBase, delta: float) -> void:
	if base.tracers.is_empty():
		return
	var i := base.tracers.size() - 1
	while i >= 0:
		var tr: Dictionary = base.tracers[i]
		var age := float(tr.get("age", 0.0)) + delta
		var life := float(tr.get("life", TRACER_LIFE))
		if age >= life:
			base.tracers.remove_at(i)
		else:
			tr["age"] = age
		i -= 1

func _recompute_power(base: PlayerBase, planet: Node2D, delta: float) -> void:
	var day := BaseBuild.daylight_of(planet)
	var windy := BaseBuild.is_windy(planet)
	var creative := Game.is_creative()
	var gen := 0.0
	var demand := 0.0
	var battery_cap := 0.0
	var burning: Dictionary = {}
	for o_v: Vector2i in base.sorted_origins():
		if not base.modules.has(o_v):
			continue
		var m: Dictionary = base.modules[o_v]
		if not bool(m.get("enabled", true)):
			continue
		var id := str(m.get("id", ""))
		var d_v: Variant = m.get("def", BaseBuild.def(id))
		var d: Dictionary = d_v if d_v is Dictionary else BaseBuild.def(id)
		var pwr := float(d.get("power", 0.0))
		var custom_v: Variant = m.get("custom", null)
		if not (custom_v is Dictionary):
			custom_v = {}
			m["custom"] = custom_v
		var custom: Dictionary = custom_v as Dictionary
		var cap_pwr := float(d.get("power_cap", 0.0))
		if cap_pwr > 0.0:
			battery_cap += cap_pwr
		match id:
			"solar_panel":
				gen += pwr * day
			"wind_turbine":
				gen += pwr * (1.0 if windy else 0.4)
			"reactor":
				var burn := float(custom.get("burn_left", 0.0))
				var is_burning := burn > 0.0
				if creative:
					burn = float(d.get("fuel_time", 60.0))
					is_burning = true
				elif delta > 0.0:
					if burn <= 0.0:
						var fuel_id := str(d.get("fuel", "fuel_cell"))
						if _take_resource(base, fuel_id, 1) > 0:
							burn = float(d.get("fuel_time", 60.0))
							is_burning = true
					if is_burning:
						burn = maxf(0.0, burn - delta)
				custom["burn_left"] = burn
				burning[o_v] = is_burning
				if is_burning:
					gen += pwr
			_:
				if pwr > 0.0:
					gen += pwr
				elif pwr < 0.0:
					demand += -pwr
	if battery_cap <= 0.0 or not is_finite(battery_cap):
		battery_cap = 0.0
		base.battery = 0.0
	else:
		if not is_finite(base.battery):
			base.battery = 0.0
		base.battery = clampf(base.battery, 0.0, battery_cap)
		if delta > 0.0:
			if creative:
				base.battery = minf(battery_cap, base.battery + maxf(gen - demand, 0.0) * delta)
			elif demand <= gen:
				base.battery = minf(battery_cap, base.battery + (gen - demand) * delta)
	var ratio := 1.0
	if creative:
		ratio = 1.0
	elif delta > 0.0:
		if demand <= gen:
			ratio = 1.0
		else:
			var deficit := (demand - gen) * delta
			var drain := minf(base.battery, deficit)
			base.battery = maxf(0.0, base.battery - drain)
			ratio = clampf((gen * delta + drain) / maxf(demand * delta, 0.0000001), 0.0, 1.0)
	else:
		if demand <= gen:
			ratio = 1.0
		elif base.battery > 0.0:
			ratio = 1.0
		else:
			ratio = clampf(gen / maxf(demand, 0.0001), 0.0, 1.0)
	base.power_gen = gen
	base.power_demand = demand
	base.battery_cap = battery_cap
	base.power_ratio = ratio
	base.powered.clear()
	for o2_v: Vector2i in base.sorted_origins():
		if not base.modules.has(o2_v):
			continue
		var m2: Dictionary = base.modules[o2_v]
		var enabled := bool(m2.get("enabled", true))
		var id2 := str(m2.get("id", ""))
		var d2_v: Variant = m2.get("def", BaseBuild.def(id2))
		var d2: Dictionary = d2_v if d2_v is Dictionary else BaseBuild.def(id2)
		var pwr2 := float(d2.get("power", 0.0))
		var pw := false
		if enabled:
			if creative and pwr2 < 0.0:
				pw = true
			elif id2 == "solar_panel":
				pw = pwr2 * day > 0.01
			elif id2 == "wind_turbine":
				pw = true
			elif id2 == "reactor":
				pw = bool(burning.get(o2_v, false))
			elif pwr2 < 0.0:
				pw = ratio > 0.05
			else:
				pw = true
		base.powered[o2_v] = pw

func _tick_production(base: PlayerBase, planet: Node2D, delta: float) -> void:
	if delta <= 0.0:
		return
	var ratio := clampf(base.power_ratio, 0.0, 1.0)
	var origins := base.sorted_origins()
	for o_v: Vector2i in origins:
		if not base.modules.has(o_v):
			continue
		var m: Dictionary = base.modules[o_v]
		if not bool(m.get("enabled", true)):
			continue
		var id := str(m.get("id", ""))
		if id == "refiner" or id == "fabricator":
			_tick_producer(base, m, ratio, delta)
		elif id == "miner":
			_tick_miner(base, planet, m, o_v, ratio, delta)

func _tick_producer(base: PlayerBase, m: Dictionary, ratio: float, delta: float) -> void:
	var id := str(m.get("id", ""))
	var recipe_id := str(m.get("recipe", ""))
	if recipe_id == "" or not BaseBuild.recipe_valid_for(id, recipe_id):
		m["tick"] = 0.0
		return
	if ratio <= 0.0001:
		return
	var tick := float(m.get("tick", 0.0)) + ratio * delta
	var guard := 0
	while tick >= PRODUCER_TIME and guard < 2:
		guard += 1
		if _craft_in_base(base, recipe_id):
			tick -= PRODUCER_TIME
		else:
			tick = 0.0
			break
	m["tick"] = maxf(0.0, tick)

func _craft_in_base(base: PlayerBase, recipe_id: String) -> bool:
	var rec := Crafting.recipe(recipe_id)
	if rec.is_empty() or rec.has("upgrade"):
		return false
	var inputs_v: Variant = rec.get("inputs", {})
	var outputs_v: Variant = rec.get("output", {})
	if not (inputs_v is Dictionary) or not (outputs_v is Dictionary):
		return false
	var inputs: Dictionary = inputs_v as Dictionary
	var outputs: Dictionary = outputs_v as Dictionary
	if inputs.is_empty() or outputs.is_empty():
		return false
	# Check all inputs are available in base storage.
	for k_v: Variant in inputs:
		var rid := str(k_v)
		var need := maxi(0, int(inputs[k_v]))
		if need <= 0 or rid == "credits":
			continue
		if _total_count(base, rid) < need:
			return false
	# Check output capacity before consuming anything.
	var out_units := 0
	for k2_v: Variant in outputs:
		var oid := str(k2_v)
		if not DB.resources.has(oid):
			return false
		out_units += maxi(0, int(outputs[k2_v]))
	if out_units <= 0 or free_capacity(base) < out_units:
		return false
	# Consume inputs atomically (counts already verified).
	for k3_v: Variant in inputs:
		var rid3 := str(k3_v)
		var need3 := maxi(0, int(inputs[k3_v]))
		if need3 <= 0 or rid3 == "credits":
			continue
		_take_resource(base, rid3, need3)
	# Produce outputs.
	for k4_v: Variant in outputs:
		var oid4 := str(k4_v)
		var qty4 := maxi(0, int(outputs[k4_v]))
		if qty4 > 0:
			_add_resource_to_base(base, oid4, qty4)
	return true

func _tick_miner(base: PlayerBase, planet: Node2D, m: Dictionary, origin: Vector2i, ratio: float, delta: float) -> void:
	if planet == null or not is_instance_valid(planet):
		return
	if ratio <= 0.0001:
		return
	var tick := float(m.get("tick", 0.0)) + ratio * delta
	var guard := 0
	while tick >= MINER_TIME and guard < 2:
		guard += 1
		if _mine_one(base, planet, origin):
			tick -= MINER_TIME
		else:
			tick = 0.0
			break
	m["tick"] = maxf(0.0, tick)

func _tile_at_tile(planet: Node2D, tx: int, ty: int) -> int:
	if planet.has_method("tile_at_tile"):
		var v: Variant = planet.call("tile_at_tile", tx, ty)
		if v is int:
			return int(v)
	if planet.has_method("tile_to_world") and planet.has_method("tile_at"):
		var wp: Vector2 = planet.call("tile_to_world", tx, ty)
		var v2: Variant = planet.call("tile_at", wp)
		if v2 is int:
			return int(v2)
	return 0

func _mine_one(base: PlayerBase, planet: Node2D, origin: Vector2i) -> bool:
	if not planet.has_method("mine_tile"):
		return false
	var offs: Array[Vector2i] = [
		Vector2i(0, 0),
		Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1),
		Vector2i(1, 1), Vector2i(1, -1), Vector2i(-1, 1), Vector2i(-1, -1),
	]
	for off: Vector2i in offs:
		var tx := origin.x + off.x
		var ty := origin.y + off.y
		if planet.has_method("_ensure_tile_loaded"):
			planet.call("_ensure_tile_loaded", tx, ty)
		var tid := _tile_at_tile(planet, tx, ty)
		if tid <= 0:
			continue
		var flags := TileWorld.flags_of(tid)
		if (flags & C.T_LIQUID) != 0:
			continue
		var tdef := DB.tile(tid)
		var drops_v: Variant = tdef.get("drop", null)
		if not (drops_v is Dictionary) or (drops_v as Dictionary).is_empty():
			continue
		if int(tdef.get("hard", 0)) <= 0:
			continue
		var drop_id := ""
		if planet.has_method("_pick_drop"):
			drop_id = str(planet.call("_pick_drop", tdef, tx, ty))
		if drop_id == "":
			var keys: Array = (drops_v as Dictionary).keys()
			keys.sort()
			drop_id = str(keys[0])
		if drop_id == "" or not DB.resources.has(drop_id):
			continue
		if free_capacity(base) <= 0:
			return false
		var wp: Vector2 = planet.call("tile_to_world", tx, ty)
		var res_v: Variant = planet.call("mine_tile", wp, 1000.0)
		if not (res_v is Dictionary):
			continue
		var res: Dictionary = res_v as Dictionary
		if not bool(res.get("broken", false)):
			# Still digging (very hard tile): let it retry next cycle.
			return false
		var got := str(res.get("drop", ""))
		if got == "" or not DB.resources.has(got):
			got = drop_id
		return _add_resource_to_base(base, got, 1) > 0
	return false

# =============================================================================================
# Landing pad / respawn / defense hooks
# =============================================================================================

func _base_pad_at(planet: Node2D, pos: Vector2) -> PlayerBase:
	if planet == null or not is_instance_valid(planet):
		return null
	var tile := BaseBuild.tile_of(planet, pos)
	for b_v: Variant in bases_on_planet(planet):
		var base: PlayerBase = b_v as PlayerBase
		for o_v: Variant in base.modules:
			var m: Dictionary = base.modules[o_v]
			if str(m.get("id", "")) != "landing_pad":
				continue
			if not bool(m.get("enabled", true)):
				continue
			if BaseBuild.module_has_tile(m, tile.x, tile.y):
				return base
	return null

## Landing hook called by Player when a ship touches down: if it sits on an enabled landing pad,
## refuels it, auto-stores cargo into the base pool and makes the base the last safe station.
func on_player_landed(planet: Variant, vessel: Vessel, pos: Vector2) -> Dictionary:
	var result := {"ok": false, "on_pad": false, "base_id": "", "base": null, "refuelled": false, "cargo_stored": 0}
	if not (planet is Node2D) or vessel == null or not is_instance_valid(vessel):
		return result
	var p := planet as Node2D
	var base := _base_pad_at(p, pos)
	if base == null:
		return result
	base.visited = true
	result["ok"] = true
	result["on_pad"] = true
	result["base_id"] = base.id
	result["base"] = base
	var inv := _inv()
	if inv != null:
		inv.last_safe_station = base.id
	var fuel_cap := float(vessel.stats.get("fuel_cap", 0.0))
	var refuelled := false
	if fuel_cap > 0.0 and vessel.fuel < fuel_cap - 0.001:
		vessel.fuel = fuel_cap
		refuelled = true
	result["refuelled"] = refuelled
	# Auto-store ship cargo into base storage.
	var stored := 0
	var keys: Array = vessel.cargo.keys()
	for k_v: Variant in keys:
		var rid := str(k_v)
		var qty := int(vessel.cargo.get(k_v, 0))
		if qty <= 0 or DB.res(rid).is_empty():
			continue
		var added := _add_resource_to_base(base, rid, qty)
		if added > 0:
			vessel.take_cargo(rid, added)
			stored += added
	result["cargo_stored"] = stored
	if refuelled:
		Ev.toast("Landing pad: ship refuelled", "good")
	if stored > 0:
		Ev.toast("Stored %d cargo at %s" % [stored, base.name], "good")
	Ev.emit("base_changed")
	return result

## Per-tick pad service while landed: repairs the most damaged parts at 20 hp/s total.
func tick_landed_pad(base_id: String, vessel: Vessel, delta: float) -> float:
	var base := base_by_id(base_id)
	if base == null or vessel == null or not is_instance_valid(vessel) or delta <= 0.0:
		return 0.0
	if not _has_enabled_module(base, "landing_pad"):
		return 0.0
	var d := BaseBuild.def("landing_pad")
	var rate := float(d.get("repair_rate", 20.0))
	return repair_vessel(vessel, rate * delta)

## Spends `budget` hp repairing the most damaged living parts of a vessel. Returns hp repaired.
func repair_vessel(vessel: Vessel, budget: float) -> float:
	if vessel == null or not is_instance_valid(vessel) or vessel.design == null or budget <= 0.0:
		return 0.0
	var repaired := 0.0
	var remaining := budget
	var guard := 0
	while remaining > 0.0001 and guard < 64:
		guard += 1
		var worst_uid := -1
		var worst_missing := 0.0
		for uid_v: Variant in vessel.living_parts():
			var uid := int(uid_v)
			var missing := vessel.part_hp_max(uid) - vessel.part_hp(uid)
			if missing > worst_missing + 0.0001:
				worst_missing = missing
				worst_uid = uid
		if worst_uid < 0:
			break
		var amt := minf(remaining, worst_missing)
		var before := vessel.part_hp(worst_uid)
		vessel.repair_part(worst_uid, amt)
		var done := vessel.part_hp(worst_uid) - before
		if done <= 0.00001:
			break
		repaired += done
		remaining -= done
	return repaired

func _has_enabled_module(base: PlayerBase, part_id: String) -> bool:
	if base == null:
		return false
	for o_v: Variant in base.modules:
		var m: Dictionary = base.modules[o_v]
		if str(m.get("id", "")) == part_id and bool(m.get("enabled", true)):
			return true
	return false

func _first_module_origin(base: PlayerBase, part_id: String) -> Vector2i:
	if base == null:
		return Vector2i.ZERO
	for o_v: Vector2i in base.sorted_origins():
		if str((base.modules[o_v] as Dictionary).get("id", "")) == part_id:
			return o_v
	return Vector2i.ZERO

## Respawn anchor for Player.respawn(): the base named by Inventory.last_safe_station when it is
## in the current star system and has an enabled landing pad. Returns {} when unavailable.
func respawn_anchor_for_player() -> Dictionary:
	var inv := _inv()
	if inv == null:
		return {}
	var sid := str(inv.last_safe_station)
	if sid == "":
		return {}
	var base := base_by_id(sid)
	if base == null:
		return {}
	if not _has_enabled_module(base, "landing_pad"):
		return {}
	var planet := _resolve_planet(base)
	if planet == null or not is_instance_valid(planet):
		return {}
	var sys := _current_system()
	if sys != null and base.system_id != maxi(0, sys.sid):
		return {}
	var entry: Dictionary = {}
	if sys != null:
		for e: Dictionary in sys.body_entries:
			if e.get("node") == planet:
				entry = e
				break
	if entry.is_empty():
		entry = {"node": planet, "name": str(planet.name), "key": base.planet_key, "kind": base.planet_kind, "id": base.planet_id, "seed_value": base.planet_seed}
	var pad_origin := _first_module_origin(base, "landing_pad")
	var pos := BaseBuild.rect_center(planet, pad_origin, BaseBuild.footprint("landing_pad"))
	return {
		"ok": true, "base": base, "base_id": base.id, "planet": planet, "entry": entry,
		"pos": pos, "system_id": base.system_id,
	}

func damage_module(base: Variant, tile_origin: Vector2i, amount: float, p_type: String = "kinetic") -> Dictionary:
	var b := _as_base(base)
	if b == null:
		return {"ok": false, "absorbed": 0.0, "dealt": 0.0, "destroyed": false, "hp": 0.0, "shield": 0.0, "blocked": false}
	return defense.damage_module(self, b, tile_origin, amount, p_type)

# =============================================================================================
# Views
# =============================================================================================

func _view_host() -> Node:
	if view_parent != null and is_instance_valid(view_parent) and view_parent.is_inside_tree():
		return view_parent
	if Game.world != null and is_instance_valid(Game.world) and Game.world.is_inside_tree():
		return Game.world
	return null

func _planet_view_visible(planet: Node2D) -> bool:
	if planet == null or not is_instance_valid(planet):
		return false
	if planet.has_method("get"):
		var vm: Variant = planet.get("view_mode")
		if vm is String:
			return str(vm) != "orbit"
	return true

func _bind_new_view(base: PlayerBase, planet: Node2D) -> void:
	var host := _view_host()
	if host == null or planet == null or not (planet is Node2D):
		return
	var view := BaseView.new()
	view.name = "BaseView_" + base.id
	host.add_child(view)
	view.position = Vector2.ZERO
	base.view = view
	view.bind(base, planet)
	view.visible = _planet_view_visible(planet)

func _ensure_view(base: PlayerBase, planet: Node2D) -> void:
	var host := _view_host()
	if planet == null or host == null:
		if base.view != null and is_instance_valid(base.view):
			base.view.queue_free()
		base.view = null
		return
	var need := base.view == null or not is_instance_valid(base.view) or base.view.base != base or base.view.planet != planet or base.view.get_parent() != host
	if not need:
		var vis := _planet_view_visible(planet)
		if base.view.visible != vis:
			base.view.visible = vis
		return
	if base.view != null and is_instance_valid(base.view):
		base.view.queue_free()
	base.view = null
	_bind_new_view(base, planet)

func sync_base_view(base: PlayerBase) -> void:
	if base == null:
		return
	var p := base.planet_node
	if p == null or not is_instance_valid(p):
		p = _resolve_planet(base)
	if p != null:
		base.planet_node = p
	_ensure_view(base, p)
	_sync_view_now(base)

func _sync_view_now(base: PlayerBase) -> void:
	if base == null:
		return
	if base.view != null and is_instance_valid(base.view):
		base.view.sync_lamps()
		base.view.queue_redraw()

func add_tracer(base: PlayerBase, from: Vector2, to: Vector2, color: Color, life: float = TRACER_LIFE) -> void:
	if base == null:
		return
	base.tracers.append({"from": from, "to": to, "color": color, "age": 0.0, "life": maxf(life, 0.02)})
	while base.tracers.size() > MAX_TRACERS:
		base.tracers.remove_at(0)
	if base.view != null and is_instance_valid(base.view):
		base.view.queue_redraw()

func _refresh_base_state(base: PlayerBase) -> void:
	if base == null:
		return
	var p := _resolve_planet(base)
	if p != null:
		base.planet_node = p
		_recompute_power(base, p, 0.0)
	_ensure_view(base, p)
	_sync_view_now(base)

# =============================================================================================
# Persistence
# =============================================================================================

func save_data() -> Dictionary:
	var bases_out: Array = []
	for b_v: Variant in _bases.values():
		var base: PlayerBase = b_v as PlayerBase
		var mods: Array = []
		for origin: Vector2i in base.sorted_origins():
			var m: Dictionary = base.modules[origin]
			var storage_out: Dictionary = {}
			var sv: Variant = m.get("storage", null)
			if sv is Dictionary:
				for k_v: Variant in (sv as Dictionary).keys():
					var rid := str(k_v)
					var q := int((sv as Dictionary).get(k_v, 0))
					if q > 0 and DB.resources.has(rid):
						storage_out[rid] = q
			var custom_out: Dictionary = {}
			var cv: Variant = m.get("custom", null)
			if cv is Dictionary:
				for k2_v: Variant in (cv as Dictionary).keys():
					var key := str(k2_v)
					var val: Variant = (cv as Dictionary)[k2_v]
					if val is int or val is bool or val is String:
						custom_out[key] = val
					elif val is float:
						if is_finite(float(val)):
							custom_out[key] = float(val)
			var hp := float(m.get("hp", 0.0))
			var tick := float(m.get("tick", 0.0))
			mods.append({
				"origin": [origin.x, origin.y],
				"id": str(m.get("id", "")),
				"hp": hp if is_finite(hp) else 0.0,
				"enabled": bool(m.get("enabled", true)),
				"recipe": str(m.get("recipe", "")),
				"tick": tick if is_finite(tick) else 0.0,
				"storage": storage_out,
				"custom": custom_out,
			})
		var batt := base.battery if is_finite(base.battery) else 0.0
		var sh := base.shield if is_finite(base.shield) else 0.0
		bases_out.append({
			"id": base.id,
			"name": base.name,
			"system_id": base.system_id,
			"planet_key": base.planet_key,
			"planet_id": base.planet_id,
			"planet_kind": base.planet_kind,
			"planet_seed": base.planet_seed,
			"battery": batt,
			"shield": sh,
			"visited": base.visited,
			"modules": mods,
		})
	return {"version": SAVE_VERSION, "next_id": _next_id, "bases": bases_out}

func load_data(d: Dictionary) -> void:
	for b_v: Variant in _bases.values():
		var old: PlayerBase = b_v as PlayerBase
		if old.view != null and is_instance_valid(old.view):
			old.view.queue_free()
		old.view = null
		old.planet_node = null
	_bases.clear()
	_next_id = maxi(1, _to_int(d.get("next_id", 1), 1))
	var bases_v: Variant = d.get("bases", null)
	if not (bases_v is Array):
		Ev.emit("base_changed")
		return
	for entry_v: Variant in (bases_v as Array):
		if not (entry_v is Dictionary):
			continue
		var entry: Dictionary = entry_v as Dictionary
		var base := _load_base(entry)
		if base != null:
			_bases[base.id] = base
	# Ensure next_id is beyond any loaded id.
	for id_v: Variant in _bases.keys():
		var num := _parse_base_num(str(id_v))
		if num >= _next_id:
			_next_id = num + 1
	# Resolve planets, compute power state, build views.
	for b2_v: Variant in _bases.values():
		var base2: PlayerBase = b2_v as PlayerBase
		var p := _resolve_planet(base2)
		base2.planet_node = p
		if p != null:
			_recompute_power(base2, p, 0.0)
		_ensure_view(base2, p)
		_sync_view_now(base2)
	Ev.emit("base_changed")

func _load_base(entry: Dictionary) -> PlayerBase:
	var id := str(entry.get("id", "")) if entry.get("id", "") is String else ""
	if id == "":
		id = "%s%d" % [BASE_ID_PREFIX, _next_id]
		_next_id += 1
	var modules_v: Variant = entry.get("modules", null)
	if not (modules_v is Array):
		return null
	var mods: Dictionary = {}
	for mv: Variant in (modules_v as Array):
		if not (mv is Dictionary):
			continue
		var md: Dictionary = mv as Dictionary
		var mid := str(md.get("id", ""))
		if not BaseBuild.has_part(mid):
			continue
		var origin := _to_v2i(md.get("origin", null))
		if mods.has(origin):
			continue
		var size := BaseBuild.footprint(mid)
		var max_hp := BaseBuild.hp_of(mid)
		var hp := clampf(_to_float(md.get("hp", max_hp), max_hp), 0.0, max_hp)
		if hp <= 0.0:
			continue
		var recipe := str(md.get("recipe", "")) if md.get("recipe", "") is String else ""
		if not BaseBuild.recipes_for_module(mid).is_empty() and not BaseBuild.recipe_valid_for(mid, recipe):
			recipe = BaseBuild.default_recipe(mid)
		var storage: Dictionary = {}
		var cap := BaseBuild.storage_of(mid)
		var used := 0
		var sv: Variant = md.get("storage", null)
		if sv is Dictionary:
			for k_v: Variant in (sv as Dictionary).keys():
				var rid := str(k_v)
				if not DB.resources.has(rid):
					continue
				var q := _to_int((sv as Dictionary)[k_v], 0)
				if q <= 0:
					continue
				if used + q > cap:
					q = maxi(0, cap - used)
				if q > 0:
					storage[rid] = q
					used += q
		var custom: Dictionary = {}
		var cv: Variant = md.get("custom", null)
		if cv is Dictionary:
			for k2_v: Variant in (cv as Dictionary).keys():
				var ckey := str(k2_v)
				var val: Variant = (cv as Dictionary)[k2_v]
				if val is int or val is bool or val is String:
					custom[ckey] = val
				elif val is float and is_finite(float(val)):
					custom[ckey] = float(val)
		var tick := maxf(0.0, _to_float(md.get("tick", 0.0), 0.0))
		mods[origin] = {
			"id": mid, "def": BaseBuild.def(mid).duplicate(true), "origin": origin, "size": size,
			"hp": hp, "enabled": bool(md.get("enabled", true)) if (md.get("enabled", true) is bool) else true,
			"storage": storage, "recipe": recipe, "tick": tick, "custom": custom,
		}
	if mods.is_empty():
		return null
	var base := PlayerBase.new()
	base.id = id
	var nm := str(entry.get("name", "Outpost")) if entry.get("name", "Outpost") is String else "Outpost"
	if nm.strip_edges() == "":
		nm = "Outpost"
	base.name = nm.substr(0, 40)
	base.system_id = maxi(0, _to_int(entry.get("system_id", 0), 0))
	base.planet_key = str(entry.get("planet_key", "")) if entry.get("planet_key", "") is String else ""
	base.planet_id = _to_int(entry.get("planet_id", 0), 0)
	base.planet_kind = str(entry.get("planet_kind", "planet")) if entry.get("planet_kind", "planet") is String else "planet"
	base.planet_seed = _to_int(entry.get("planet_seed", 0), 0)
	base.modules = mods
	base.battery = maxf(0.0, _to_float(entry.get("battery", 0.0), 0.0))
	if entry.has("shield"):
		base.shield = clampf(_to_float(entry.get("shield", 0.0), 0.0), 0.0, SHIELD_CAP)
	else:
		base.shield = SHIELD_CAP if base.has_module_id("shield_projector") else 0.0
	base.visited = bool(entry.get("visited", false)) if (entry.get("visited", false) is bool) else false
	return base

func _parse_base_num(id: String) -> int:
	if id.begins_with(BASE_ID_PREFIX):
		var suffix := id.substr(BASE_ID_PREFIX.length())
		if suffix.is_valid_int():
			return suffix.to_int()
	return 0

static func _to_int(v: Variant, default_value: int = 0) -> int:
	if v is bool:
		return default_value
	if v is int:
		return int(v)
	if v is float:
		return int(v) if is_finite(float(v)) else default_value
	if v is String and (v as String).is_valid_int():
		return (v as String).to_int()
	return default_value

static func _to_float(v: Variant, default_value: float = 0.0) -> float:
	if v is bool:
		return default_value
	if v is float:
		return float(v) if is_finite(float(v)) else default_value
	if v is int:
		return float(v)
	if v is String and (v as String).is_valid_float():
		return (v as String).to_float()
	return default_value

static func _to_v2i(v: Variant) -> Vector2i:
	if v is Array and (v as Array).size() >= 2:
		return Vector2i(_to_int((v as Array)[0], 0), _to_int((v as Array)[1], 0))
	if v is Vector2i:
		return v as Vector2i
	return Vector2i.ZERO
