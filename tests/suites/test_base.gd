extends RefCounted
## Planet bases (Milestone 5b): data validity, placement rules (overlap, disc, terrain, spacing,
## ship, costs/creative, refunds, core deconstruction), power math (solar day/night, wind, reactor
## fuel, battery charge/discharge, brownout scaling), storage pools + transfers, auto-miner,
## refiner and fabricator production, landing pad services (refuel, repair, cargo store, respawn
## anchor), persistence round-trip across planets, 500 seeded random operations with invariant
## checks, and a real-main integration run (galaxy -> land -> on foot -> B build mode -> place core,
## solar, miner on ore, refiner -> 30 s simulated -> plates -> BasePanel -> land on pad damaged).

const MAIN_SCENE := "res://src/main.tscn"
const BASE_SCRIPT_DIR := "res://src/base/"
const REQUIRED_PARTS: Array[String] = [
	"outpost_core", "solar_panel", "wind_turbine", "reactor", "battery", "storage_vault",
	"refiner", "fabricator", "miner", "landing_pad", "turret", "shield_projector", "lamp",
	"wall", "drone_pad",
]
const ALLOWED_CATS: Array[String] = ["core", "power", "storage", "production", "landing", "defense", "utility"]

class FakePlanet extends Node2D:
	var center: Vector2 = Vector2.ZERO
	var radius: float = 1600.0
	var biome: Dictionary = {"windy": false}
	var biome_id: String = "verdant"
	var seed_value: int = 1
	var kind: String = "planet"
	var daylight_value: float = 1.0
	var blocked: Dictionary = {}
	var terrain_creatures: Array = []

	func setup_fake(p_seed: int, p_center: Vector2 = Vector2.ZERO, p_radius: float = 1600.0) -> void:
		seed_value = p_seed
		center = p_center
		radius = p_radius
		position = p_center
		set_meta("base_planet_key", "%d:planet:%d:%d" % [p_seed, p_seed, p_seed])

	func daylight() -> float:
		return daylight_value

	func _origin() -> Vector2:
		return center - Vector2(radius, radius)

	func tile_to_world(tx: int, ty: int) -> Vector2:
		return _origin() + Vector2((float(tx) + 0.5) * 16.0, (float(ty) + 0.5) * 16.0)

	func world_to_tile(world_pos: Vector2) -> Vector2i:
		var o := _origin()
		return Vector2i(floori((world_pos.x - o.x) / 16.0), floori((world_pos.y - o.y) / 16.0))

	func contains_world(p: Vector2) -> bool:
		return p.distance_squared_to(center) <= radius * radius

	func is_walkable_at(p: Vector2) -> bool:
		if not contains_world(p):
			return false
		return not blocked.has(world_to_tile(p))

	func get_creatures() -> Array:
		return terrain_creatures.duplicate()

var _junk: Array[Node] = []
var _toasts: Array[String] = []

func run(t: TestCtx) -> void:
	await t.step(1)
	var prev_mode := Game.mode
	Game.mode = C.GAME_NORMAL
	Ev.on("toast", _on_toast)
	_test_data(t)
	_test_place_rules(t)
	_test_creative(t)
	_test_power(t)
	_test_storage_and_transfer(t)
	_test_refiner_and_fabricator(t)
	_free_junk(t)
	await t.step(1)
	_test_miner(t)
	_free_junk(t)
	await t.step(1)
	_test_landing_pad(t)
	_free_junk(t)
	await t.step(1)
	_test_persistence(t)
	_free_junk(t)
	await t.step(1)
	_test_random_ops(t)
	_free_junk(t)
	await t.step(1)
	Game.mode = prev_mode
	await _test_real_main_integration(t)
	Ev.off("toast", _on_toast)
	_free_junk(t)
	await t.step(2)

func _on_toast(d: Dictionary) -> void:
	var text := str(d.get("text", ""))
	if text != "":
		_toasts.append(text)
		while _toasts.size() > 120:
			_toasts.remove_at(0)

func _free_junk(t: TestCtx) -> void:
	for n_v: Variant in _junk:
		if n_v is Node and is_instance_valid(n_v):
			var n: Node = n_v as Node
			if n.is_inside_tree():
				if n.get_parent() != null:
					n.get_parent().remove_child(n)
				n.queue_free()
			else:
				n.free()
	_junk.clear()
	if t.tree.paused:
		t.tree.paused = false

func _track(n: Node) -> Node:
	_junk.append(n)
	return n

func _rich_inv() -> Inventory:
	var inv := Inventory.new(false)
	for rid_v: Variant in DB.resources.keys():
		inv.bank[str(rid_v)] = 100000
	inv.credits = 100000
	return inv

func _new_env(t: TestCtx, seed_state: int = 11, radius: float = 1600.0) -> Dictionary:
	var planet := FakePlanet.new()
	planet.name = "FakePlanet_%d" % seed_state
	planet.setup_fake(seed_state, Vector2.ZERO, radius)
	t.tree.root.add_child(planet)
	_track(planet)
	var mgr := BaseManager.new()
	mgr.inventory = _rich_inv()
	mgr.register_planet(planet)
	_track(mgr)
	return {"manager": mgr, "inventory": mgr.inventory, "planet": planet}

func _module_ids_of(base: PlayerBase) -> Dictionary:
	var out: Dictionary = {}
	for id: String in base.module_ids():
		out[id] = int(out.get(id, 0)) + 1
	return out

# =============================================================================================
# 1. Data validity
# =============================================================================================

func _test_data(t: TestCtx) -> void:
	print("   -- base part data --")
	var defs := BaseBuild.defs()
	t.ok(defs.size() >= 14, "base_parts.json defines 14+ modules (%d)" % defs.size())
	for pid: String in REQUIRED_PARTS:
		t.ok(BaseBuild.has_part(pid), "module '%s' exists" % pid)
	var all_valid := true
	for id_v: Variant in defs.keys():
		var pid := str(id_v)
		var d: Dictionary = defs[id_v] as Dictionary
		if str(d.get("name", "")) == "" or str(d.get("desc", "")) == "":
			all_valid = false
			print("   bad name/desc: ", pid)
		var size_v: Variant = d.get("size", null)
		if not (size_v is Array) or (size_v as Array).size() != 2:
			all_valid = false
			print("   bad size: ", pid)
		else:
			var w := int((size_v as Array)[0])
			var h := int((size_v as Array)[1])
			if not ((w == 1 and h == 1) or (w == 2 and h == 2) or (w == 3 and h == 3)):
				all_valid = false
				print("   size not 1x1/2x2/3x3: ", pid)
		var cat := str(d.get("cat", ""))
		if not ALLOWED_CATS.has(cat):
			all_valid = false
			print("   bad cat: ", pid, " ", cat)
		if float(d.get("hp", 0.0)) <= 0.0:
			all_valid = false
			print("   bad hp: ", pid)
		var cost_v: Variant = d.get("cost", null)
		if not (cost_v is Dictionary) or (cost_v as Dictionary).is_empty():
			all_valid = false
			print("   bad cost: ", pid)
		else:
			for r_v: Variant in (cost_v as Dictionary).keys():
				var rid := str(r_v)
				if int((cost_v as Dictionary)[r_v]) <= 0:
					all_valid = false
					print("   bad cost qty: ", pid, " ", rid)
				if rid != "credits" and not DB.resources.has(rid):
					all_valid = false
					print("   unknown cost resource: ", pid, " ", rid)
		if int(d.get("build_time", 0)) != 0:
			all_valid = false
			print("   build_time must be 0 (instant): ", pid)
	t.ok(all_valid, "every module has valid name/desc/size/cat/hp/cost and instant build_time")
	var core := BaseBuild.def("outpost_core")
	t.eq(BaseBuild.footprint("outpost_core"), Vector2i(3, 3), "outpost core is 3x3")
	t.eq(int(core.get("storage", 0)), 200, "outpost core stores 200")
	t.gt(float(core.get("power", 0.0)), 0.0, "outpost core provides small power")
	t.eq(BaseBuild.footprint("solar_panel"), Vector2i(1, 1), "solar panel is 1x1")
	t.eq(float(BaseBuild.def("solar_panel").get("power", 0.0)), 6.0, "solar panel nominal power 6")
	t.eq(float(BaseBuild.def("wind_turbine").get("power", 0.0)), 5.0, "wind turbine nominal power 5")
	t.eq(BaseBuild.footprint("reactor"), Vector2i(2, 2), "reactor is 2x2")
	t.eq(float(BaseBuild.def("reactor").get("power", 0.0)), 25.0, "reactor power 25")
	t.eq(int(BaseBuild.def("battery").get("power_cap", 0)), 120, "battery cap 120")
	t.eq(BaseBuild.footprint("storage_vault"), Vector2i(2, 2), "vault is 2x2")
	t.eq(int(BaseBuild.def("storage_vault").get("storage", 0)), 400, "vault stores 400")
	t.eq(float(BaseBuild.def("refiner").get("power", 0.0)), -8.0, "refiner draws 8")
	t.eq(float(BaseBuild.def("fabricator").get("power", 0.0)), -12.0, "fabricator draws 12")
	t.eq(float(BaseBuild.def("miner").get("power", 0.0)), -5.0, "miner draws 5")
	t.eq(BaseBuild.footprint("landing_pad"), Vector2i(3, 3), "landing pad is 3x3")
	t.eq(float(BaseBuild.def("turret").get("dmg", 0.0)), 14.0, "turret damage 14")
	t.eq(float(BaseBuild.def("turret").get("rate", 0.0)), 2.0, "turret rate 2/s")
	t.eq(BaseBuild.footprint("shield_projector"), Vector2i(2, 2), "shield projector is 2x2")
	t.eq(float(BaseBuild.def("shield_projector").get("power", 0.0)), -20.0, "shield projector draws 20")
	t.eq(float(BaseBuild.def("lamp").get("power", 0.0)), -1.0, "lamp draws 1")
	t.eq(float(BaseBuild.def("wall").get("hp", 0.0)), 300.0, "wall has 300 hp")
	t.eq(float(BaseBuild.def("wall").get("power", 0.0)), 0.0, "wall needs no power")
	t.eq(BaseBuild.footprint("drone_pad"), Vector2i(2, 2), "drone pad is 2x2")
	t.ok(BaseBuild.refine_recipes().has("ferrite_plate"), "refiner recipe list exposes refine recipes")
	t.ok(BaseBuild.fabricate_recipes().has("ammo_rounds") and BaseBuild.fabricate_recipes().has("medkit"), "fabricator recipe list exposes ammo + consumables")
	t.eq(BaseBuild.recipe_valid_for("refiner", "ammo_rounds"), false, "refiner rejects ammo recipes")
	t.eq(BaseBuild.recipe_valid_for("fabricator", "ferrite_plate"), false, "fabricator rejects refine recipes")
	t.eq(BaseBuild.refund_cost({"ferrite_plate": 5, "copper_wire": 1, "credits": 31}), {"ferrite_plate": 2, "credits": 15}, "refund is 50% rounded down")

# =============================================================================================
# 2. Placement rules
# =============================================================================================

func _test_place_rules(t: TestCtx) -> void:
	print("   -- placement rules --")
	var env := _new_env(t, 21, 1600.0)
	var mgr: BaseManager = env["manager"]
	var inv: Inventory = env["inventory"]
	var planet: FakePlanet = env["planet"]
	var o := Vector2i(60, 60)
	t.eq(mgr.can_place("", "solar_panel", o, planet).get("ok", false), false, "non-core cannot start a base")
	t.eq(str(mgr.can_place("", "solar_panel", o, planet).get("reason", "")), "Place an Outpost Core first", "non-core reason mentions core")
	t.eq(mgr.can_place("", "nope_part", o, planet).get("ok", false), false, "unknown module rejected")
	t.eq(mgr.can_place("", "outpost_core", o, planet).get("ok", false), true, "core can_place ok on walkable ground")
	var core_cost := BaseBuild.cost_of("outpost_core", false)
	var before_plate := inv.count("ferrite_plate")
	var before_wire := inv.count("copper_wire")
	var res := mgr.place_part("", "outpost_core", o, planet)
	t.eq(bool(res.get("ok", false)), true, "placing the first core succeeds")
	var base_id := str(res.get("base_id", ""))
	t.eq(base_id, "base_1", "first base gets id base_1")
	t.eq(mgr.all_bases().size(), 1, "one base exists")
	var base := mgr.base_by_id(base_id)
	t.ok(base != null, "base_by_id finds the new base")
	if base == null:
		return
	t.eq(inv.count("ferrite_plate"), before_plate - int(core_cost.get("ferrite_plate", 0)), "core placement spent ferrite plate")
	t.eq(inv.count("copper_wire"), before_wire - int(core_cost.get("copper_wire", 0)), "core placement spent copper wire")
	# One core per base.
	var second_core := mgr.place_part(base_id, "outpost_core", o + Vector2i(5, 0), planet)
	t.eq(bool(second_core.get("ok", true)), false, "second core in the same base is rejected")
	t.eq(str(second_core.get("reason", "")), "One core per base", "second core reason")
	# Overlap existing module.
	var overlap := mgr.can_place(base_id, "solar_panel", o, planet)
	t.eq(bool(overlap.get("ok", true)), false, "module overlapping core footprint is rejected")
	t.eq(str(overlap.get("reason", "")), "Overlaps another module", "overlap reason")
	t.eq(bool(mgr.can_place(base_id, "wall", o + Vector2i(2, 2), planet).get("ok", false)), false, "overlap at core corner rejected")
	# Valid solar adjacent.
	var solar_o := o + Vector2i(4, 0)
	t.eq(bool(mgr.place_part(base_id, "solar_panel", solar_o, planet).get("ok", false)), true, "solar can be placed next to the core")
	t.eq(bool(mgr.can_place(base_id, "wall", o + Vector2i(4, 1), planet).get("ok", false)), true, "1 tile gap placement ok")
	# Trade: explored, then check a non-walkable solid.
	var solid_o := o + Vector2i(4, 2)
	planet.blocked[solid_o] = true
	var terr := mgr.can_place(base_id, "wall", solid_o, planet)
	t.eq(bool(terr.get("ok", true)), false, "placement on solid terrain is rejected")
	t.eq(str(terr.get("reason", "")), "Blocked by terrain", "terrain reason")
	planet.blocked.erase(solid_o)
	t.eq(bool(mgr.can_place(base_id, "wall", solid_o, planet).get("ok", false)), true, "blocked tile becomes buildable once clear")
	# Off-disc rim.
	var disc_reason := ""
	for k in 300:
		var tx := 60 + k + 100
		var wp: Vector2 = planet.tile_to_world(tx, 60)
		if wp.distance_to(planet.center) > planet.radius * 0.955:
			disc_reason = str(mgr.can_place(base_id, "wall", Vector2i(tx, 60), planet).get("reason", ""))
			break
	t.eq(disc_reason, "Outside the buildable disc", "placement near the planet rim is rejected")
	var off := mgr.can_place("", "outpost_core", Vector2i(-50, -50), planet)
	t.eq(bool(off.get("ok", true)), false, "off-disc core rejected")
	# Landed ship rectangle overlap.
	var ship_rect := BaseBuild.rect_from_tiles(planet, o + Vector2i(6, 0), Vector2i(2, 2))
	mgr.extra_ship_rects = [ship_rect]
	var ship_res := mgr.can_place(base_id, "solar_panel", o + Vector2i(6, 0), planet)
	t.eq(bool(ship_res.get("ok", true)), false, "placement overlapping the landed ship is rejected")
	t.eq(str(ship_res.get("reason", "")), "Blocked by your ship", "ship overlap reason")
	mgr.extra_ship_rects.clear()
	# Spacing between bases (3 tiles apart).
	var close_o := o + Vector2i(9, 0)   # core footprint o.x 60..62; close core x 69..71 -> gap 6? within 3 of solar? use near solar at 64
	close_o = Vector2i(o.x + 8, o.y)    # core 68..70; solar at 64; gap = 3 tiles (65,66,67) -> allowed? wait core starts 68, solar ends 64 -> gap 3 allowed!
	var too_close := Vector2i(o.x + 7, o.y)  # core 67..69; gap 2 from solar 64 -> blocked
	var sp := mgr.can_place("", "outpost_core", too_close, planet)
	t.eq(bool(sp.get("ok", true)), false, "new base less than 3 tiles from another base rejected")
	t.eq(str(sp.get("reason", "")), "Too close to another base", "base spacing reason")
	var far_core := mgr.place_part("", "outpost_core", Vector2i(o.x + 30, o.y), planet)
	t.eq(bool(far_core.get("ok", false)), true, "second base placed far away succeeds")
	t.eq(mgr.all_bases().size(), 2, "two bases exist on the planet")
	var base2 := mgr.base_by_id(str(far_core.get("base_id", "")))
	t.ok(base2 != null and base2.id == "base_2", "second base has id base_2")
	# Base 1 module too close to base 2: place base2 wall then try base1 module within 2 tiles.
	if base2 != null:
		var b2_o := Vector2i(o.x + 30, o.y)
		t.eq(bool(mgr.place_part(base2.id, "wall", b2_o + Vector2i(3, 0), planet).get("ok", false)), true, "base2 module placed")
		var near_other := mgr.can_place(base_id, "wall", b2_o + Vector2i(-1, 0), planet)
		t.eq(bool(near_other.get("ok", true)), false, "base1 module within 2 tiles of base2 is rejected")
		t.eq(str(near_other.get("reason", "")), "Too close to another base", "cross-base spacing reason")
	# Cost / bank.
	var cost := BaseBuild.cost_of("wall", false)
	inv.bank.erase("ferrite_plate")
	var poor := mgr.place_part(base_id, "wall", o + Vector2i(4, 1), planet)
	t.eq(bool(poor.get("ok", true)), false, "placement fails when the bank cannot pay")
	t.eq(str(poor.get("reason", "")), "Not enough resources", "poor reason")
	t.eq(base.modules.has(o + Vector2i(4, 1)), false, "failed placement adds no module")
	inv.add("ferrite_plate", int(cost.get("ferrite_plate", 0)))
	t.eq(bool(mgr.place_part(base_id, "wall", o + Vector2i(4, 1), planet).get("ok", false)), true, "placement succeeds with exact cost")
	t.eq(inv.count("ferrite_plate"), 0, "exact cost leaves 0 ferrite plate")
	# Refund on remove (50 %) + module contents returned.
	inv.bank.clear()
	var wall_origin := o + Vector2i(4, 1)
	t.eq(mgr.remove_part(base_id, wall_origin), true, "remove_part removes a wall")
	t.eq(inv.count("ferrite_plate"), 1, "removing the wall refunds 50% (1 of 2 plates)")
	t.eq(base.modules.has(wall_origin), false, "removed wall is gone from the base")
	t.eq(mgr.remove_part(base_id, Vector2i(-999, -999)), false, "removing an empty tile returns false")
	# Storage contents returned when picking up a module, and core removal deconstructs the base.
	var solar_origin := solar_o
	if base.modules.has(solar_origin):
		var sm: Dictionary = base.modules[solar_origin]
		(sm["storage"] as Dictionary)["silicate"] = 3
		inv.bank.erase("silicate")
		t.eq(mgr.remove_part(base_id, solar_origin), true, "solar removed")
		t.eq(inv.count("silicate"), 5, "solar storage contents (3) + 50% cost refund (2 silica) are returned on removal")
	# Put some resources into base storage, then remove the core: whole base deconstructs.
	inv.bank.clear()
	inv.add("ferrite_ore", 7)
	t.eq(mgr.transfer(inv, base, "ferrite_ore", 7), 7, "resources stored in base before deconstruction")
	t.eq(inv.count("ferrite_ore"), 0, "bank emptied into base")
	var module_count_before := base.modules.size()
	t.ok(module_count_before >= 1, "base still has modules before core removal")
	var before_plate2 := inv.count("ferrite_plate")
	t.eq(mgr.remove_part(base_id, o), true, "removing the outpost core succeeds")
	t.eq(mgr.base_by_id(base_id), null, "removing the core deconstructs the base")
	t.eq(mgr.all_bases().size(), 1, "only the other base remains")
	t.eq(inv.count("ferrite_ore"), 7, "core removal returns all stored resources")
	t.eq(inv.count("ferrite_plate") - before_plate2, 4, "core removal refunds 50% cost (4 ferrite plate)")
	t.eq(inv.count("copper_wire") >= 2, true, "core removal refunds copper wire too")
	t.eq(bool(mgr.can_place(base_id, "solar_panel", solar_o, planet).get("ok", false)), false, "removed base id is gone")

func _test_creative(t: TestCtx) -> void:
	print("   -- creative mode --")
	var env := _new_env(t, 22)
	var mgr: BaseManager = env["manager"]
	var inv: Inventory = env["inventory"]
	var planet: FakePlanet = env["planet"]
	inv.bank.clear()
	inv.credits = 0
	Game.mode = C.GAME_CREATIVE
	var o := Vector2i(40, 40)
	var res := mgr.place_part("", "outpost_core", o, planet)
	t.eq(bool(res.get("ok", false)), true, "creative places a core with an empty bank")
	t.eq(inv.total_value(), 0, "creative placement costs nothing")
	var base_id := str(res.get("base_id", ""))
	for pid: String in ["solar_panel", "refiner", "lamp", "turret"]:
		var pr := mgr.place_part(base_id, pid, _free_spot(base_id, mgr, pid, planet, o))
		t.eq(bool(pr.get("ok", false)), true, "creative places %s for free" % pid)
	t.eq(inv.total_value(), 0, "all creative modules are free")
	var base := mgr.base_by_id(base_id)
	planet.daylight_value = 0.0
	mgr.tick_all(1.0, planet)
	t.eq(base.power_ratio, 1.0, "creative power never browns out at night with no battery")
	t.eq(mgr.module_powered(base, _origin_of(base, "lamp")), true, "creative lamps stay powered")
	mgr.remove_part(base_id, _origin_of(base, "lamp"))
	t.eq(inv.total_value(), 0, "creative removal gives no refund")
	Game.mode = C.GAME_NORMAL

func _origin_of(base: PlayerBase, part_id: String) -> Vector2i:
	for o_v: Vector2i in base.sorted_origins():
		if str((base.modules[o_v] as Dictionary).get("id", "")) == part_id:
			return o_v
	return Vector2i(-9999, -9999)

func _free_spot(base_id: String, mgr: BaseManager, part_id: String, planet: FakePlanet, near_origin: Vector2i) -> Vector2i:
	for r in range(0, 40):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r:
					continue
				var cand := near_origin + Vector2i(dx, dy)
				if bool(mgr.can_place(base_id, part_id, cand, planet).get("ok", false)):
					return cand
	return near_origin

# =============================================================================================
# 3. Power math
# =============================================================================================

func _test_power(t: TestCtx) -> void:
	print("   -- power math --")
	var env := _new_env(t, 31)
	var mgr: BaseManager = env["manager"]
	var planet: FakePlanet = env["planet"]
	var inv: Inventory = env["inventory"]
	var o := Vector2i(50, 50)
	var rid := str(mgr.place_part("", "outpost_core", o, planet).get("base_id", ""))
	var base := mgr.base_by_id(rid)
	# Base A: core (+4), solar (+6), battery (cap 120), refiner (-8).
	mgr.place_part(rid, "solar_panel", o + Vector2i(4, 0), planet)
	mgr.place_part(rid, "battery", o + Vector2i(4, 1), planet)
	mgr.place_part(rid, "refiner", o + Vector2i(6, 0), planet)
	planet.daylight_value = 1.0
	planet.biome = {"windy": false}
	mgr.tick_all(10.0, planet)
	t.approx(base.power_gen, 10.0, 0.01, "day: core 4 + solar 6 = 10 generation")
	t.approx(base.power_demand, 8.0, 0.01, "demand is refiner 8")
	t.approx(base.power_ratio, 1.0, 0.001, "day ratio 1.0 (surplus)")
	t.approx(base.battery_cap, 120.0, 0.01, "battery capacity 120")
	t.approx(base.battery, 20.0, 0.05, "battery charges by surplus 2/s for 10 s")
	t.eq(mgr.module_powered(base, o + Vector2i(4, 0)), true, "solar powered in daylight")
	# Night: solar 0, deficit 4/s from battery.
	planet.daylight_value = 0.0
	mgr.tick_all(1.0, planet)
	t.approx(base.power_gen, 4.0, 0.01, "night: solar 0, core 4 generation")
	t.approx(base.power_ratio, 1.0, 0.001, "battery covers night deficit (ratio 1)")
	t.approx(base.battery, 16.0, 0.05, "battery discharges 4/s for 1 s")
	t.eq(mgr.module_powered(base, o + Vector2i(4, 0)), false, "solar unpowered at night")
	# Drain battery dry in one long tick: ratio scales to (gen + battery)/demand.
	mgr.tick_all(5.0, planet)
	t.approx(base.battery, 0.0, 0.01, "battery empties after prolonged deficit")
	t.approx(base.power_ratio, 0.9, 0.08, "brownout ratio covers only part of demand")
	# Empty battery, night: ratio = gen/demand = 4/8 = 0.5.
	mgr.tick_all(1.0, planet)
	t.approx(base.battery, 0.0, 0.01, "battery stays at 0 during brownout")
	t.approx(base.power_ratio, 0.5, 0.01, "brownout ratio = 0.5 when gen 4 demand 8")
	t.eq(mgr.module_powered(base, o + Vector2i(4, 0)), false, "consumer below power threshold is not powered")
	# Brownout scaling: refiner progress accrues at ratio speed.
	var ref_o := o + Vector2i(6, 0)
	mgr.transfer(inv, base, "ferrite_ore", 4)
	mgr.tick_all(4.0, planet)
	t.eq(mgr.base_count(base, "ferrite_plate"), 0, "half-speed refiner has not finished a batch after 4 s")
	t.approx(float(base.modules[ref_o].get("tick", 0.0)), 2.5, 0.05, "refiner tick accrues at half speed under brownout (0.5 + 2.0)")
	mgr.tick_all(4.0, planet)
	t.eq(mgr.base_count(base, "ferrite_plate"), 1, "half-speed refiner finishes one batch after 8 s")
	# Day again charges battery to cap.
	planet.daylight_value = 1.0
	mgr.tick_all(100.0, planet)
	t.approx(base.battery, 120.0, 0.01, "battery is clamped at capacity 120")
	t.approx(base.power_ratio, 1.0, 0.001, "ratio returns to 1 in daylight")
	# Wind turbine: windy biome 5, calm 2.
	var env2 := _new_env(t, 32)
	var mgr2: BaseManager = env2["manager"]
	var planet2: FakePlanet = env2["planet"]
	var rid2 := str(mgr2.place_part("", "outpost_core", Vector2i(50, 50), planet2).get("base_id", ""))
	mgr2.place_part(rid2, "wind_turbine", Vector2i(54, 50), planet2)
	var base_w := mgr2.base_by_id(rid2)
	planet2.biome = {"windy": true}
	planet2.daylight_value = 0.0
	mgr2.tick_all(1.0, planet2)
	t.approx(base_w.power_gen, 9.0, 0.01, "windy biome: core 4 + turbine 5 = 9")
	t.eq(mgr2.module_powered(base_w, Vector2i(54, 50)), true, "wind turbine powered on windy biome")
	planet2.biome = {"windy": false, "weather": {"storm": 0, "blizzard": 0}}
	mgr2.tick_all(1.0, planet2)
	t.approx(base_w.power_gen, 6.0, 0.01, "calm biome: core 4 + turbine 2 = 6")
	# Reactor fuel drain.
	var env3 := _new_env(t, 33)
	var mgr3: BaseManager = env3["manager"]
	var planet3: FakePlanet = env3["planet"]
	var inv3: Inventory = env3["inventory"]
	var rid3 := str(mgr3.place_part("", "outpost_core", Vector2i(50, 50), planet3).get("base_id", ""))
	mgr3.place_part(rid3, "reactor", Vector2i(54, 50), planet3)
	var base_r := mgr3.base_by_id(rid3)
	planet3.daylight_value = 0.0
	mgr3.tick_all(1.0, planet3)
	t.approx(base_r.power_gen, 4.0, 0.01, "reactor without fuel adds nothing (core 4 only)")
	t.eq(mgr3.module_powered(base_r, Vector2i(54, 50)), false, "unfuelled reactor is not powered")
	inv3.bank["fuel_cell"] = 2
	mgr3.transfer(inv3, base_r, "fuel_cell", 2)
	t.eq(mgr3.base_count(base_r, "fuel_cell"), 2, "reactor has 2 fuel cells in storage")
	mgr3.tick_all(60.0, planet3)
	t.approx(base_r.power_gen, 29.0, 0.01, "fuelled reactor adds 25 (core 4 + 25 = 29)")
	t.eq(mgr3.base_count(base_r, "fuel_cell"), 1, "reactor consumed 1 fuel cell over 60 s")
	t.eq(mgr3.module_powered(base_r, Vector2i(54, 50)), true, "fuelled reactor powered")
	mgr3.tick_all(60.0, planet3)
	t.eq(mgr3.base_count(base_r, "fuel_cell"), 0, "reactor consumed the second fuel cell after another 60 s")
	mgr3.tick_all(1.0, planet3)
	t.approx(base_r.power_gen, 4.0, 0.01, "reactor stops generating when fuel runs out")
	t.eq(mgr3.module_powered(base_r, Vector2i(54, 50)), false, "reactor unpowered without fuel")

# =============================================================================================
# 4. Storage pools and transfers
# =============================================================================================

func _test_storage_and_transfer(t: TestCtx) -> void:
	print("   -- storage pools & transfers --")
	var env := _new_env(t, 41, 1600.0)
	var mgr: BaseManager = env["manager"]
	var inv: Inventory = env["inventory"]
	var planet: FakePlanet = env["planet"]
	inv.bank.clear()
	inv.bank["ferrite_plate"] = 200
	inv.bank["copper_wire"] = 200
	inv.bank["carbon_fiber"] = 50
	var o := Vector2i(50, 50)
	var rid := str(mgr.place_part("", "outpost_core", o, planet).get("base_id", ""))
	var base := mgr.base_by_id(rid)
	t.eq(mgr.pool_capacity(base), 200, "core pool capacity 200")
	t.eq(mgr.pool_used(base), 0, "pool starts empty")
	inv.add("ferrite_ore", 50)
	t.eq(mgr.transfer(inv, base, "ferrite_ore", 20), 20, "transfer +20 moves bank -> base")
	t.eq(inv.count("ferrite_ore"), 30, "bank lost 20")
	t.eq(mgr.pool_count(base, "ferrite_ore"), 20, "pool holds 20")
	t.eq(mgr.pool_used(base), 20, "pool used 20")
	t.eq(mgr.transfer(inv, base, "ferrite_ore", -5), 5, "transfer -5 withdraws base -> bank")
	t.eq(inv.count("ferrite_ore"), 35, "bank regained 5")
	t.eq(mgr.pool_count(base, "ferrite_ore"), 15, "pool holds 15")
	t.eq(mgr.transfer(inv, base, "ferrite_ore", -999), 15, "withdraw more than stored moves only what exists")
	t.eq(mgr.pool_count(base, "ferrite_ore"), 0, "pool empty after over-withdraw")
	t.eq(mgr.transfer(inv, base, "ferrite_ore", -1), 0, "withdraw from empty pool moves 0")
	t.eq(mgr.transfer(inv, base, "ferrite_ore", 99999), 50, "deposit more than bank holds moves only bank count")
	t.eq(inv.count("ferrite_ore"), 0, "bank drained exactly")
	t.eq(mgr.pool_used(base), 50, "pool holds all 50")
	# Capacity limit.
	inv.add("silicate", 500)
	t.eq(mgr.transfer(inv, base, "silicate", 500), 150, "transfer clamps to remaining pool capacity (200 - 50 = 150)")
	t.eq(mgr.pool_used(base), 200, "pool exactly full at 200")
	t.eq(inv.count("silicate"), 350, "unmoved 350 stays in bank")
	t.eq(mgr.transfer(inv, base, "silicate", 10), 0, "full pool rejects deposit")
	# Vault extends pool.
	var vault_o := o + Vector2i(4, 0)
	t.eq(bool(mgr.place_part(rid, "storage_vault", vault_o, planet).get("ok", false)), true, "storage vault placed")
	t.eq(mgr.pool_capacity(base), 600, "pool capacity becomes 600 with vault")
	t.eq(mgr.transfer(inv, base, "silicate", 100), 100, "vault accepts more resources")
	t.eq(mgr.pool_used(base), 300, "pool used 300")
	t.eq(mgr.transfer(inv, base, "silicate", -100), 100, "withdraw works from pool with vault")
	# Per-module buffers: refiner has storage 80. Fill the pool completely then overflow into the refiner.
	inv.bank.clear()
	inv.bank["carbon"] = 500
	inv.bank["ferrite_plate"] = 100
	inv.bank["copper_wire"] = 100
	inv.bank["silicate"] = 100
	inv.bank["titanium_ore"] = 1000
	var core_used := mgr.pool_used(base)
	var free_in_pool := mgr.pool_capacity(base) - core_used
	t.ok(free_in_pool > 0, "pool has free space")
	# Fill the pool completely first.
	var to_fill := mgr.pool_capacity(base) - mgr.pool_used(base)
	t.eq(mgr.transfer(inv, base, "titanium_ore", to_fill), to_fill, "pool topped up to capacity")
	var ref_o := o + Vector2i(4, 2)
	t.eq(bool(mgr.place_part(rid, "refiner", ref_o, planet).get("ok", false)), true, "refiner placed with its own 80 buffer")
	t.eq(mgr.transfer(inv, base, "carbon", 60), 60, "overflow transfer fills refiner's module buffer when pool is full")
	t.eq(mgr.pool_used(base), mgr.pool_capacity(base), "pool remains exactly full")
	var ref_storage: Dictionary = base.modules[ref_o]["storage"]
	t.eq(BaseBuild.storage_used(ref_storage), 60, "refiner buffer stores 60")
	t.eq(BaseBuild.storage_count(ref_storage, "carbon"), 60, "refiner buffer holds carbon")
	t.eq(mgr.pool_count(base, "carbon"), 0, "carbon did not go into the full pool")
	t.eq(mgr.base_count(base, "carbon"), 60, "base_count includes module buffers")
	t.eq(mgr.transfer(inv, base, "carbon", -60), 60, "withdrawing pulls carbon back from module buffer")
	t.eq(BaseBuild.storage_used(ref_storage), 0, "module buffer empty after withdrawal")
	t.eq(mgr.transfer(inv, base, "carbon", 500), 80, "overflow fills the 80-unit refiner buffer exactly")
	t.eq(BaseBuild.storage_used(ref_storage), 80, "refiner buffer exactly full")
	t.eq(mgr.transfer(inv, base, "carbon", 10), 0, "overflow blocked once module buffer is full")
	t.eq(mgr.transfer(inv, base, "carbon", -80), 80, "withdraw the full refiner buffer")
	# Non-negative storage invariant after over-withdraw.
	var ti_stored := mgr.base_count(base, "titanium_ore")
	t.eq(mgr.transfer(inv, base, "titanium_ore", -999999), ti_stored, "mass withdrawal returns all stored titanium")
	t.eq(mgr.pool_count(base, "titanium_ore"), 0, "titanium count 0 after full withdrawal")
	var sil_stored := mgr.base_count(base, "silicate")
	t.eq(mgr.transfer(inv, base, "silicate", -999999), sil_stored, "withdraw all silicate")
	var ore_stored := mgr.base_count(base, "ferrite_ore")
	t.eq(mgr.transfer(inv, base, "ferrite_ore", -999999), ore_stored, "withdraw all ferrite ore")
	t.eq(mgr.pool_used(base), 0, "pool used back to 0")
	var all_nonneg := true
	for o_v: Variant in base.modules:
		var sv: Dictionary = (base.modules[o_v] as Dictionary).get("storage", {})
		for k_v: Variant in sv:
			if int(sv[k_v]) < 0:
				all_nonneg = false
	t.ok(all_nonneg, "no storage entry is negative")

# =============================================================================================
# 5. Refiner / fabricator production
# =============================================================================================

func _test_refiner_and_fabricator(t: TestCtx) -> void:
	print("   -- refiner & fabricator --")
	var env := _new_env(t, 51)
	var mgr: BaseManager = env["manager"]
	var inv: Inventory = env["inventory"]
	var planet: FakePlanet = env["planet"]
	inv.bank.clear()
	inv.bank["ferrite_plate"] = 200
	inv.bank["copper_wire"] = 200
	inv.bank["carbon_fiber"] = 50
	inv.bank["silicate"] = 100
	inv.bank["circuits"] = 50
	planet.daylight_value = 1.0
	planet.biome = {"windy": false}
	var o := Vector2i(40, 40)
	var rid := str(mgr.place_part("", "outpost_core", o, planet).get("base_id", ""))
	var base := mgr.base_by_id(rid)
	mgr.place_part(rid, "solar_panel", o + Vector2i(4, 0), planet)
	mgr.place_part(rid, "solar_panel", o + Vector2i(4, 1), planet)
	mgr.place_part(rid, "solar_panel", o + Vector2i(4, 2), planet)
	var ref_o := o + Vector2i(6, 0)
	var fab_o := o + Vector2i(6, 3)
	mgr.place_part(rid, "refiner", ref_o, planet)
	mgr.place_part(rid, "fabricator", fab_o, planet)
	# core 4 + 3 solar 18 = 22 gen, refiner 8 + fabricator 12 = 20 demand -> ratio 1.
	mgr.tick_all(0.5, planet)
	t.approx(base.power_ratio, 1.0, 0.001, "refiner + fabricator fully powered")
	t.eq(str(base.modules[ref_o].get("recipe", "")), "ferrite_plate", "refiner default recipe is ferrite_plate")
	t.eq(str(base.modules[fab_o].get("recipe", "")), "ammo_rounds", "fabricator default recipe is ammo_rounds")
	# Refiner converts 2 ferrite ore -> 1 plate per 4 s.
	inv.bank["ferrite_ore"] = 4
	mgr.transfer(inv, base, "ferrite_ore", 4)
	mgr.tick_all(4.0, planet)
	t.eq(mgr.base_count(base, "ferrite_plate"), 1, "refiner converts 2 ore -> 1 plate after 4 s")
	t.eq(mgr.base_count(base, "ferrite_ore"), 2, "refiner consumed 2 ore")
	mgr.tick_all(4.0, planet)
	t.eq(mgr.base_count(base, "ferrite_plate"), 2, "refiner runs a second batch")
	t.eq(mgr.base_count(base, "ferrite_ore"), 0, "refiner used all ore")
	mgr.tick_all(20.0, planet)
	t.eq(mgr.base_count(base, "ferrite_plate"), 2, "refiner stops when inputs run out")
	t.eq(mgr.base_count(base, "ferrite_ore"), 0, "no negative inputs when idle")
	t.eq(float(base.modules[ref_o].get("tick", 0.0)), 0.0, "refiner accumulator resets when idle")
	# Recipe switching: glass from silicate.
	t.eq(mgr.set_recipe(rid, ref_o, "glass"), true, "set_recipe switches refiner to glass")
	t.eq(mgr.set_recipe(rid, ref_o, "ammo_rounds"), false, "refiner refuses ammo recipe")
	t.eq(str(base.modules[ref_o].get("recipe", "")), "glass", "recipe stays glass after invalid attempt")
	inv.bank["silicate"] = 2
	mgr.transfer(inv, base, "silicate", 2)
	mgr.tick_all(4.0, planet)
	t.eq(mgr.base_count(base, "glass"), 1, "refiner makes glass from 2 silicate")
	t.eq(mgr.base_count(base, "silicate"), 0, "silicate consumed")
	inv.bank["silicate"] = 1
	mgr.transfer(inv, base, "silicate", 1)
	mgr.tick_all(10.0, planet)
	t.eq(mgr.base_count(base, "glass"), 1, "refiner does not craft with only 1 of 2 inputs")
	t.eq(mgr.base_count(base, "silicate"), 1, "partial input is left untouched")
	# Fabricator crafts ammo: ferrite_plate 1 + sulfur 1 -> ammo_rounds 10 (drain plates made earlier first).
	var drained_plates := mgr.transfer(inv, base, "ferrite_plate", -999)
	t.eq(drained_plates, 2, "two plates made by the refiner moved to the bank")
	t.eq(mgr.base_count(base, "ferrite_plate"), 0, "base has no ferrite plates before the fabricator test")
	inv.bank["ferrite_plate"] = 1
	inv.bank["sulfur"] = 1
	mgr.transfer(inv, base, "ferrite_plate", 1)
	mgr.transfer(inv, base, "sulfur", 1)
	mgr.tick_all(4.0, planet)
	t.eq(mgr.base_count(base, "ammo_rounds"), 10, "fabricator crafts 10 cannon rounds")
	t.eq(mgr.base_count(base, "ferrite_plate"), 0, "fabricator consumed ferrite plate")
	t.eq(mgr.base_count(base, "sulfur"), 0, "fabricator consumed sulfur")
	# Fabricator consumes from shared pool when inputs are in the pool; switch to medkit.
	t.eq(mgr.set_recipe(rid, fab_o, "medkit"), true, "fabricator switches to medkit recipe")
	t.eq(mgr.set_recipe(rid, fab_o, "ferrite_plate"), false, "fabricator refuses refine recipe")
	inv.bank["biomass"] = 2
	inv.bank["sulfur"] = 1
	mgr.transfer(inv, base, "biomass", 2)
	mgr.transfer(inv, base, "sulfur", 1)
	mgr.tick_all(4.0, planet)
	t.eq(mgr.base_count(base, "medkit"), 1, "fabricator crafts a medkit")
	mgr.tick_all(20.0, planet)
	t.eq(mgr.base_count(base, "medkit"), 1, "fabricator stops with no inputs")
	# Exposed recipe lists.
	t.ok(mgr.refiner_recipes().has("ferrite_plate") and mgr.refiner_recipes().has("titanium_alloy"), "refiner_recipes() lists refine recipes")
	t.ok(mgr.fabricator_recipes().has("ammo_rounds") and mgr.fabricator_recipes().has("medkit"), "fabricator_recipes() lists ammo + consumables")

# =============================================================================================
# 6. Auto-miner (real Planet terrain)
# =============================================================================================

func _flatten_planet_patch(planet: Planet, tc: Vector2i, half_w: int, half_h: int) -> void:
	var ground_id := int(planet.gen.dirt_id)
	if planet.gen.ground_ids.size() > 0:
		ground_id = int(planet.gen.ground_ids[0])
	for ty in range(tc.y - half_h, tc.y + half_h + 1):
		for tx in range(tc.x - half_w, tc.x + half_w + 1):
			planet._ensure_tile_loaded(tx, ty)
			planet.world.set_tile(tx, ty, ground_id)
			planet.store.record_edit(tx, ty, ground_id)
	planet.store.consume_dirty()

func _set_planet_tile(planet: Planet, tx: int, ty: int, tid: int) -> void:
	planet._ensure_tile_loaded(tx, ty)
	planet.world.set_tile(tx, ty, tid)
	planet.store.record_edit(tx, ty, tid)
	planet.store.consume_dirty()

func _make_real_planet(t: TestCtx, seed_state: int, p_radius: float = 900.0, p_center: Vector2 = Vector2.ZERO) -> Planet:
	var planet := Planet.new()
	planet.name = "BaseTestPlanet_%d" % seed_state
	planet.setup(seed_state, "verdant", p_radius, p_center, {"name": "Base Test World", "time_of_day": 0.25})
	t.tree.root.add_child(planet)
	_track(planet)
	return planet

func _test_miner(t: TestCtx) -> void:
	print("   -- auto-miner --")
	var planet := _make_real_planet(t, 61)
	var inv := _rich_inv()
	var mgr := BaseManager.new()
	_junk.append(mgr)
	mgr.inventory = inv
	mgr.register_planet(planet)
	planet.time_of_day = 0.25
	planet.day_length = 1.0e9
	var tc := planet.world_to_tile(planet.center)
	var patch_center := tc + Vector2i(-4, -4)
	_flatten_planet_patch(planet, patch_center, 12, 9)
	var o := tc + Vector2i(-8, -6)
	# Layout: core 3x3 at o; solar at o+(4,0) and o+(4,1); miner at o+(4,2); ore at (5,2),(4,3),(3,2).
	t.eq(bool(mgr.place_part("", "outpost_core", o, planet).get("ok", false)), true, "bases on a real planet: core placed")
	var base := mgr.all_bases()[0] as PlayerBase
	var rid := base.id
	t.eq(bool(mgr.place_part(rid, "solar_panel", o + Vector2i(4, 0), planet).get("ok", false)), true, "solar 1 placed on real terrain")
	t.eq(bool(mgr.place_part(rid, "solar_panel", o + Vector2i(4, 1), planet).get("ok", false)), true, "solar 2 placed on real terrain")
	t.eq(bool(mgr.place_part(rid, "miner", o + Vector2i(4, 2), planet).get("ok", false)), true, "miner placed on real terrain")
	var ore_tiles: Array[Vector2i] = [o + Vector2i(5, 2), o + Vector2i(4, 3), o + Vector2i(3, 2)]
	var ore_id := DB.tile_id("ore_ferrite")
	for ot: Vector2i in ore_tiles:
		_set_planet_tile(planet, ot.x, ot.y, ore_id)
	mgr.tick_all(0.1, planet)
	t.approx(base.power_ratio, 1.0, 0.001, "miner rig fully powered (core 4 + 2 solar 12 >= miner 5)")
	# Tick 30 s in 0.1 s steps.
	for i in 300:
		mgr.tick_all(0.1, planet)
	var mined := mgr.base_count(base, "ferrite_ore")
	t.eq(mined, 3, "miner harvests all 3 ore vein tiles into the base pool")
	var ore_left := 0
	for ot2: Vector2i in ore_tiles:
		if planet.tile_at_tile(ot2.x, ot2.y) == ore_id:
			ore_left += 1
	t.eq(ore_left, 0, "all three ore tiles were mined out")
	for i in 100:
		mgr.tick_all(0.1, planet)
	t.eq(mgr.base_count(base, "ferrite_ore"), mined, "miner stops when no ore tiles remain")
	t.eq(planet.tile_at_tile(ore_tiles[0].x, ore_tiles[0].y) != ore_id, true, "mined tile turned into ground")
	# Storage-full stop: fill core, place miner + ore; nothing mined while full; free space resumes.
	var inv2 := _rich_inv()
	var mgr2 := BaseManager.new()
	_junk.append(mgr2)
	mgr2.inventory = inv2
	mgr2.register_planet(planet)
	var o2 := tc + Vector2i(2, 4)
	t.eq(bool(mgr2.place_part("", "outpost_core", o2, planet).get("ok", false)), true, "second test base core placed")
	var base2 := mgr2.all_bases()[0] as PlayerBase
	inv2.bank["silicate"] = 200
	t.eq(mgr2.transfer(inv2, base2, "silicate", 200), 200, "core storage filled to 200")
	t.eq(mgr2.free_capacity(base2), 0, "base free capacity is 0")
	t.eq(bool(mgr2.place_part(base2.id, "miner", o2 + Vector2i(4, 0), planet).get("ok", false)), true, "miner placed on second base")
	_set_planet_tile(planet, o2.x + 5, o2.y, ore_id)
	for i in 80:
		mgr2.tick_all(0.1, planet)
	t.eq(planet.tile_at_tile(o2.x + 5, o2.y), ore_id, "miner does not mine while storage is full")
	# Free space: withdraw one resource -> next ore can be stored.
	t.eq(mgr2.transfer(inv2, base2, "silicate", -10), 10, "withdraw 10 to free capacity")
	for i in 80:
		mgr2.tick_all(0.1, planet)
	t.eq(planet.tile_at_tile(o2.x + 5, o2.y) != ore_id, true, "miner resumes once storage space opens")
	t.eq(mgr2.base_count(base2, "ferrite_ore"), 1, "mined ore stored into the pool")
	# "Nearest storage vault when base storage is full": core full, vault added empty, miner fills the vault.
	var inv3 := _rich_inv()
	var mgr3 := BaseManager.new()
	_junk.append(mgr3)
	mgr3.inventory = inv3
	mgr3.register_planet(planet)
	var o3 := tc + Vector2i(-8, 6)
	t.eq(bool(mgr3.place_part("", "outpost_core", o3, planet).get("ok", false)), true, "vault test base core placed")
	var base3 := mgr3.all_bases()[0] as PlayerBase
	inv3.bank["silicate"] = 200
	mgr3.transfer(inv3, base3, "silicate", 200)
	var vault_o := o3 + Vector2i(4, 0)
	t.eq(bool(mgr3.place_part(base3.id, "storage_vault", vault_o, planet).get("ok", false)), true, "vault placed next to full core")
	t.eq(bool(mgr3.place_part(base3.id, "miner", o3 + Vector2i(4, 3), planet).get("ok", false)), true, "miner placed near vault")
	_set_planet_tile(planet, o3.x + 5, o3.y + 3, ore_id)
	for i in 80:
		mgr3.tick_all(0.1, planet)
	var vault_storage: Dictionary = base3.modules[vault_o]["storage"]
	t.eq(BaseBuild.storage_count(vault_storage, "ferrite_ore"), 1, "when core is full the miner deposits into the nearest vault")
	t.eq(planet.tile_at_tile(o3.x + 5, o3.y + 3) != ore_id, true, "vault test ore tile mined")

# =============================================================================================
# 7. Landing pad effects
# =============================================================================================

func _test_landing_pad(t: TestCtx) -> void:
	print("   -- landing pad effects --")
	var env := _new_env(t, 71)
	var mgr: BaseManager = env["manager"]
	var inv: Inventory = env["inventory"]
	var planet: FakePlanet = env["planet"]
	var o := Vector2i(40, 40)
	var rid := str(mgr.place_part("", "outpost_core", o, planet).get("base_id", ""))
	var base := mgr.base_by_id(rid)
	var pad_o := o + Vector2i(4, 0)
	t.eq(bool(mgr.place_part(rid, "landing_pad", pad_o, planet).get("ok", false)), true, "landing pad placed")
	var pad_center := BaseBuild.rect_center(planet, pad_o, Vector2i(3, 3))
	# Build a ship in a small world node.
	var world := Node2D.new()
	world.name = "BaseTestShipWorld"
	t.tree.root.add_child(world)
	track_ship_world(t, world)
	var ship := Vessel.new()
	ship.name = "BaseTestShip"
	world.add_child(ship)
	ship.setup(ExampleDesigns.starter_ship(), {"team": C.TEAM_PLAYER, "pos": pad_center})
	ship.cargo.clear()
	var fuel_cap := float(ship.stats.get("fuel_cap", 0.0))
	t.gt(fuel_cap, 0.0, "starter ship has a fuel capacity")
	ship.fuel = fuel_cap * 0.5
	# Damage two parts.
	var living := ship.living_parts()
	t.ok(living.size() >= 2, "ship has living parts")
	var dmg_a := int(living[0])
	var dmg_b := int(living[1]) if living.size() > 1 else -1
	ship.hp[dmg_a] = maxf(ship.part_hp_max(dmg_a) - 30.0, 1.0)
	if dmg_b >= 0:
		ship.hp[dmg_b] = maxf(ship.part_hp_max(dmg_b) - 10.0, 1.0)
	ship.cargo["ferrite_ore"] = 5
	var res := mgr.on_player_landed(planet, ship, pad_center)
	t.eq(bool(res.get("on_pad", false)), true, "landing on the pad is detected")
	t.eq(str(res.get("base_id", "")), rid, "landed-pad result names the base")
	t.eq(bool(res.get("refuelled", false)), true, "pad refuels the ship")
	t.approx(ship.fuel, fuel_cap, 0.01, "ship fuel is restored to full for free")
	t.eq(int(res.get("cargo_stored", 0)), 5, "pad stores 5 cargo units")
	t.eq(int(ship.cargo.get("ferrite_ore", 0)), 0, "ship cargo hold is emptied into the base")
	t.eq(mgr.base_count(base, "ferrite_ore"), 5, "stored cargo appears in the base pool")
	t.eq(inv.last_safe_station, rid, "pad sets Inventory.last_safe_station to the base id")
	t.eq(base.visited, true, "landing marks the base visited")
	t.ok(_has_toast("refuelled"), "pad emits a refuelled toast")
	t.ok(_has_toast("Stored 5 cargo"), "pad emits a cargo stored toast")
	# Repair over time while landed: 20 hp/s total on the most damaged part.
	def_check_missing(t, ship, dmg_a, 30.0, "most damaged part starts 30 hp down before service")
	var repaired := mgr.tick_landed_pad(rid, ship, 1.0)
	t.approx(repaired, 20.0, 0.05, "pad repairs 20 hp in 1 s")
	t.approx(ship.part_hp(dmg_a), ship.part_hp_max(dmg_a) - 10.0, 0.05, "most damaged part repaired first by 20 hp")
	if dmg_b >= 0:
		t.approx(ship.part_hp(dmg_b), ship.part_hp_max(dmg_b) - 10.0, 0.05, "less damaged part untouched in the first second")
	mgr.tick_landed_pad(rid, ship, 5.0)
	t.approx(ship.part_hp(dmg_a), ship.part_hp_max(dmg_a), 0.01, "first part fully repaired")
	if dmg_b >= 0:
		t.approx(ship.part_hp(dmg_b), ship.part_hp_max(dmg_b), 0.01, "second part fully repaired over time")
	t.approx(mgr.tick_landed_pad(rid, ship, 1.0), 0.0, 0.001, "no repair once all parts are at full hp")
	# Landing off the pad does nothing.
	var ship2 := Vessel.new()
	ship2.name = "BaseTestShip2"
	world.add_child(ship2)
	ship2.setup(ExampleDesigns.starter_ship(), {"team": C.TEAM_PLAYER, "pos": pad_center + Vector2(600.0, 0.0)})
	ship2.fuel = fuel_cap * 0.25
	ship2.cargo["ferrite_ore"] = 3
	var res2 := mgr.on_player_landed(planet, ship2, pad_center + Vector2(600.0, 0.0))
	t.eq(bool(res2.get("on_pad", true)), false, "landing away from the pad is not a pad landing")
	t.approx(ship2.fuel, fuel_cap * 0.25, 0.01, "off-pad ship is not refuelled")
	t.eq(int(ship2.cargo.get("ferrite_ore", 0)), 3, "off-pad cargo is not auto-stored")
	# Disabled pad does nothing.
	t.eq(mgr.toggle_part(rid, pad_o), true, "toggling the landing pad succeeds")
	t.eq(bool(mgr.on_player_landed(planet, ship, pad_center).get("on_pad", true)), false, "disabled pad does not service ships")
	t.eq(mgr.toggle_part(rid, pad_o), true, "toggling the landing pad back succeeds")
	# Respawn anchor requires last_safe_station to name a base with a live pad.
	var anchor := mgr.respawn_anchor_for_player()
	t.eq(bool(anchor.get("ok", false)), true, "respawn anchor resolves for the pad base")
	t.eq(str(anchor.get("base_id", "")), rid, "respawn anchor names the base")
	var apos_v: Variant = anchor.get("pos", Vector2.ZERO)
	t.ok(apos_v is Vector2 and (apos_v as Vector2).distance_to(pad_center) < 1.0, "respawn anchor pos is the pad centre")
	inv.last_safe_station = "base_999"
	t.eq(mgr.respawn_anchor_for_player().is_empty(), true, "unknown last safe base gives no anchor")
	inv.last_safe_station = rid
	t.eq(mgr.toggle_part(rid, pad_o), true, "disable pad for anchor test")
	t.eq(mgr.respawn_anchor_for_player().is_empty(), true, "disabled pad gives no respawn anchor")
	t.eq(mgr.toggle_part(rid, pad_o), true, "re-enable pad")

func track_ship_world(t: TestCtx, w: Node2D) -> void:
	_junk.append(w)

func def_check_missing(t: TestCtx, ship: Vessel, uid: int, missing: float, msg: String) -> void:
	t.approx(ship.part_hp_max(uid) - ship.part_hp(uid), missing, 0.01, msg)

func _has_toast(needle: String) -> bool:
	for s: String in _toasts:
		if s.find(needle) >= 0:
			return true
	return false

# =============================================================================================
# 8. Persistence round-trip
# =============================================================================================

func _test_persistence(t: TestCtx) -> void:
	print("   -- persistence --")
	var p1 := FakePlanet.new()
	p1.name = "PersistPlanetA"
	p1.setup_fake(101, Vector2.ZERO, 3000.0)
	t.tree.root.add_child(p1)
	_track(p1)
	var p2 := FakePlanet.new()
	p2.name = "PersistPlanetB"
	p2.setup_fake(202, Vector2(9000.0, 0.0), 3000.0)
	t.tree.root.add_child(p2)
	_track(p2)
	var mgr := BaseManager.new()
	_junk.append(mgr)
	mgr.inventory = _rich_inv()
	mgr.register_planet(p1)
	mgr.register_planet(p2)
	var o1 := Vector2i(200, 180)
	var r1 := mgr.place_part("", "outpost_core", o1, p1)
	var b1 := mgr.base_by_id(str(r1.get("base_id", "")))
	mgr.place_part(b1.id, "solar_panel", o1 + Vector2i(4, 0), p1)
	mgr.place_part(b1.id, "storage_vault", o1 + Vector2i(4, 1), p1)
	var ref_o := o1 + Vector2i(4, 4)
	mgr.place_part(b1.id, "refiner", ref_o, p1)
	mgr.place_part(b1.id, "lamp", o1 + Vector2i(7, 1), p1)
	mgr.place_part(b1.id, "landing_pad", o1 + Vector2i(0, 4), p1)
	mgr.rename_base(b1.id, "Alpha Outpost")
	mgr.toggle_part(b1.id, o1 + Vector2i(4, 0))
	mgr.set_recipe(b1.id, ref_o, "glass")
	var o2 := Vector2i(200, 180)
	var r2 := mgr.place_part("", "outpost_core", o2, p2)
	var b2 := mgr.base_by_id(str(r2.get("base_id", "")))
	mgr.place_part(b2.id, "turret", o2 + Vector2i(4, 0), p2)
	mgr.place_part(b2.id, "battery", o2 + Vector2i(4, 1), p2)
	mgr.place_part(b2.id, "shield_projector", o2 + Vector2i(4, 2), p2)
	mgr.inventory.bank["ferrite_ore"] = 15
	mgr.transfer(mgr.inventory, b1, "ferrite_ore", 12)
	mgr.damage_module(b2, o2 + Vector2i(4, 0), 30.0)
	mgr.damage_module(b1, o1 + Vector2i(7, 1), 12.0)
	b1.visited = true
	var id1 := b1.id
	var id2 := b2.id
	var b2_shield := b2.shield
	var lamp_hp := float(b1.modules[o1 + Vector2i(7, 1)]["hp"])
	var data := mgr.save_data()
	t.eq(Save.check(data), "", "save_data contains only JSON-safe values")
	t.eq(id1, "base_1", "first base id base_1")
	t.eq(id2, "base_2", "second base id base_2")
	# JSON round-trip turns numbers into floats, exactly like the real save system.
	var json_text := JSON.stringify(data)
	var parsed: Variant = JSON.parse_string(json_text)
	t.ok(parsed is Dictionary, "saved bases JSON parses")
	var mgr2 := BaseManager.new()
	_junk.append(mgr2)
	mgr2.inventory = _rich_inv()
	mgr2.register_planet(p1)
	mgr2.register_planet(p2)
	mgr2.load_data(parsed as Dictionary)
	t.eq(mgr2.all_bases().size(), 2, "both bases restored from JSON save")
	var lb1 := mgr2.base_by_id(id1)
	var lb2 := mgr2.base_by_id(id2)
	t.ok(lb1 != null and lb2 != null, "base ids are stable across save/load")
	if lb1 == null or lb2 == null:
		return
	t.eq(lb1.name, "Alpha Outpost", "base name persisted")
	t.eq(lb1.planet_key, mgr.planet_key_for(p1), "base planet key persisted")
	t.eq(lb2.planet_key != lb1.planet_key, true, "bases on different planets keep distinct keys")
	t.eq(_module_ids_of(lb1), {"outpost_core": 1, "solar_panel": 1, "storage_vault": 1, "refiner": 1, "lamp": 1, "landing_pad": 1}, "loaded module list matches the saved modules")
	t.eq(lb1.modules.size(), 6, "base1 has all 6 modules after load")
	t.eq(lb2.modules.size(), 4, "base2 has all 4 modules after load")
	t.eq(bool(lb1.modules[o1 + Vector2i(4, 0)].get("enabled", true)), false, "disabled solar module stays disabled")
	t.eq(str(lb1.modules[ref_o].get("recipe", "")), "glass", "refiner recipe persisted")
	t.eq(mgr2.pool_count(lb1, "ferrite_ore"), 12, "stored resources persisted")
	t.approx(float(lb2.shield), b2_shield, 0.01, "shield pool persisted")
	t.approx(float(lb1.modules[o1 + Vector2i(7, 1)]["hp"]), lamp_hp, 0.01, "module hp persisted")
	t.eq(lb1.visited, true, "visited flag persisted")
	t.eq(lb1.planet_node, p1, "loaded base resolves its planet again")
	t.eq(lb2.planet_node, p2, "second loaded base resolves its planet")
	# Base id generator continues after the loaded ids.
	var r3 := mgr2.place_part("", "outpost_core", Vector2i(150, 150), p1)
	t.eq(bool(r3.get("ok", false)), true, "can place a new base after load (reason: %s)" % str(r3.get("reason", "")))
	t.eq(str(r3.get("base_id", "")), "base_3", "new base id continues after the highest existing id")
	t.eq(mgr2.all_bases().size(), 3, "three bases after placing post-load")
	# Corrupt / hostile save data is tolerated.
	var mgr3 := BaseManager.new()
	_junk.append(mgr3)
	mgr3.inventory = _rich_inv()
	mgr3.load_data({
		"version": 99, "next_id": -5,
		"bases": [
			{"id": "base_7", "name": 123, "modules": [
				{"origin": [0, 0], "id": "solar_panel", "hp": -4, "storage": {"bogus": 5}},
				{"origin": [1, 1], "id": "unknown_part", "hp": 10},
			]},
			{"id": "base_8", "modules": [
				{"origin": [2, 2], "id": "storage_vault", "hp": 50, "storage": {"ferrite_ore": -8, "silicate": 99999, "nope": 3}},
				{"origin": [2, 2], "id": "wall", "hp": 300},
			]},
			"not a base",
		],
	})
	t.ok(mgr3.all_bases().size() <= 2, "corrupt base entries are skipped or sanitized without crashing")
	var nonneg := true
	for b_v: Variant in mgr3.all_bases():
		var cb: PlayerBase = b_v as PlayerBase
		for o_v: Variant in cb.modules:
			var st: Dictionary = (cb.modules[o_v] as Dictionary).get("storage", {})
			for k_v: Variant in st:
				if int(st[k_v]) < 0:
					nonneg = false
			if cb.modules[o_v] is Dictionary and float((cb.modules[o_v] as Dictionary).get("hp", 0.0)) <= 0.0:
				nonneg = false
	t.ok(nonneg, "sanitized load keeps storage non-negative and positive hp")
	var ok_next := mgr3.place_part("", "outpost_core", Vector2i(150, 150), p1)
	t.ok(bool(ok_next.get("ok", false)), "manager remains usable after corrupt load (reason: %s)" % str(ok_next.get("reason", "")))
	t.eq(Save.check(mgr3.save_data()), "", "re-saved sanitized data is JSON-safe")
	# Save provider registration lifecycle.
	var tm := BaseManager.new()
	t.tree.root.add_child(tm)
	t.eq(Save.providers.get("bases"), tm, "BaseManager registers itself as the 'bases' save provider")
	t.tree.root.remove_child(tm)
	tm.queue_free()
	await t.step(1)
	t.ok(not Save.providers.has("bases"), "freed BaseManager unregisters its save provider")

# =============================================================================================
# 9. 500 random operations consistency
# =============================================================================================

func _check_invariants(t: TestCtx, mgr: BaseManager, inv: Inventory) -> bool:
	var bases := mgr.all_bases()
	var seen_ids: Dictionary = {}
	for b_v: Variant in bases:
		var b: PlayerBase = b_v as PlayerBase
		if b.id == "" or seen_ids.has(b.id):
			return false
		seen_ids[b.id] = true
		if b.battery < -0.001 or not is_finite(b.battery) or not is_finite(b.power_ratio):
			return false
		if b.shield < -0.001 or b.shield > BaseDefense.SHIELD_CAP + 0.01:
			return false
		var origins := b.sorted_origins()
		for i in origins.size():
			var oi := origins[i]
			if not b.modules.has(oi):
				return false
			var mi: Dictionary = b.modules[oi]
			if mi.get("origin", null) != oi:
				return false
			var si_v: Variant = mi.get("size", null)
			if not (si_v is Vector2i):
				return false
			var ri := Rect2i(oi, si_v as Vector2i)
			var cap := BaseBuild.storage_of(str(mi.get("id", "")))
			var sv: Dictionary = mi.get("storage", {})
			for k_v: Variant in sv:
				var q := int(sv[k_v])
				if q < 0:
					return false
			if BaseBuild.storage_used(sv) > cap:
				return false
			if float(mi.get("hp", 0.0)) <= 0.0:
				return false
			for j in range(i + 1, origins.size()):
				var oj := origins[j]
				var mj: Dictionary = b.modules[oj]
				var s_mj_v: Variant = mj.get("size", Vector2i.ONE)
				var s_mj: Vector2i = s_mj_v as Vector2i if s_mj_v is Vector2i else Vector2i.ONE
				if ri.intersects(Rect2i(oj, s_mj)):
					return false
		# Cross-base spacing: at least 3 empty tiles between modules of different bases.
		for b2_v: Variant in bases:
			var b2: PlayerBase = b2_v as PlayerBase
			if b2 == b or b2.id <= b.id:
				continue
			for oa_v: Vector2i in origins:
				var s_ra_v: Variant = (b.modules[oa_v] as Dictionary).get("size", Vector2i.ONE)
				var s_ra: Vector2i = s_ra_v as Vector2i if s_ra_v is Vector2i else Vector2i.ONE
				var ra := Rect2i(oa_v, s_ra)
				for ob_v: Vector2i in b2.sorted_origins():
					var s_rb_v: Variant = (b2.modules[ob_v] as Dictionary).get("size", Vector2i.ONE)
					var s_rb: Vector2i = s_rb_v as Vector2i if s_rb_v is Vector2i else Vector2i.ONE
					var rb := Rect2i(ob_v, s_rb)
					var dx := 0
					if ra.end.x <= rb.position.x:
						dx = rb.position.x - ra.end.x
					elif rb.end.x <= ra.position.x:
						dx = ra.position.x - rb.end.x
					var dy := 0
					if ra.end.y <= rb.position.y:
						dy = rb.position.y - ra.end.y
					elif rb.end.y <= ra.position.y:
						dy = ra.position.y - rb.end.y
					if dx <= 0 and dy <= 0:
						return false
					if dx < 3 and dy < 3:
						return false
	for rid_v: Variant in inv.bank.keys():
		if int(inv.bank[rid_v]) < 0:
			return false
	if inv.credits < 0:
		return false
	return true

func _test_random_ops(t: TestCtx) -> void:
	print("   -- 500 random placements/operations --")
	var env := _new_env(t, 91, 9000.0)
	var mgr: BaseManager = env["manager"]
	var inv: Inventory = env["inventory"]
	var planet: FakePlanet = env["planet"]
	inv.bank.clear()
	inv.credits = 100000
	for rid_v: Variant in DB.resources.keys():
		inv.bank[str(rid_v)] = 50000
	var rng := RandomNumberGenerator.new()
	rng.seed = 424242
	var part_ids := BaseBuild.ids()
	var tradable: Array[String] = ["ferrite_ore", "silicate", "carbon", "fuel_cell", "ferrite_plate", "glass", "ammo_rounds"]
	var all_ok := true
	var first_fail := ""
	var fail_at := -1
	var ops: int = 500
	var center := Vector2i(450, 450)
	for step_i in ops:
		var op := rng.randi_range(0, 7)
		var bases := mgr.all_bases()
		match op:
			0, 1, 2:
				var pid: String = part_ids[rng.randi_range(0, part_ids.size() - 1)]
				if rng.randf() < 0.22:
					pid = "outpost_core"
				var origin := center + Vector2i(rng.randi_range(-14, 22), rng.randi_range(-14, 20))
				var target_id := ""
				if pid != "outpost_core" and not bases.is_empty():
					target_id = (bases[rng.randi_range(0, bases.size() - 1)] as PlayerBase).id
				var res := mgr.place_part(target_id, pid, origin, planet)
				if not (res is Dictionary):
					all_ok = false
			3:
				if not bases.is_empty():
					var b: PlayerBase = bases[rng.randi_range(0, bases.size() - 1)] as PlayerBase
					var origins := b.sorted_origins()
					if not origins.is_empty():
						mgr.remove_part(b.id, origins[rng.randi_range(0, origins.size() - 1)])
			4:
				if not bases.is_empty():
					var b2: PlayerBase = bases[rng.randi_range(0, bases.size() - 1)] as PlayerBase
					var origins2 := b2.sorted_origins()
					if not origins2.is_empty():
						mgr.toggle_part(b2.id, origins2[rng.randi_range(0, origins2.size() - 1)])
			5:
				if not bases.is_empty():
					var b3: PlayerBase = bases[rng.randi_range(0, bases.size() - 1)] as PlayerBase
					var rid2: String = tradable[rng.randi_range(0, tradable.size() - 1)]
					var n := rng.randi_range(-25, 25)
					if n == 0:
						n = 7
					mgr.transfer(inv, b3, rid2, n)
			6:
				if not bases.is_empty():
					var b4: PlayerBase = bases[rng.randi_range(0, bases.size() - 1)] as PlayerBase
					var origins4 := b4.sorted_origins()
					if not origins4.is_empty():
						var o4: Vector2i = origins4[rng.randi_range(0, origins4.size() - 1)]
						var mid := str((b4.modules[o4] as Dictionary).get("id", ""))
						var recs := BaseBuild.recipes_for_module(mid)
						if not recs.is_empty():
							mgr.set_recipe(b4, o4, recs[rng.randi_range(0, recs.size() - 1)])
			7:
				if not bases.is_empty():
					var b5: PlayerBase = bases[rng.randi_range(0, bases.size() - 1)] as PlayerBase
					var origins5 := b5.sorted_origins()
					if not origins5.is_empty():
						mgr.damage_module(b5, origins5[rng.randi_range(0, origins5.size() - 1)], rng.randf_range(0.0, 35.0))
				mgr.tick_all(rng.randf_range(0.05, 0.5), planet)
		if not _check_invariants(t, mgr, inv):
			all_ok = false
			fail_at = step_i
			break
	t.ok(all_ok, "500 random placements/removals/toggles/transfers/crafts/damage keep invariants (fail at %d)" % fail_at)
	t.eq(Save.check(mgr.save_data()), "", "random-operation state still saves cleanly")
	var bases_final := mgr.all_bases()
	t.ok(bases_final.size() >= 1, "at least one base survives the random operations")
	var reload_mgr := BaseManager.new()
	_junk.append(reload_mgr)
	reload_mgr.inventory = inv
	reload_mgr.register_planet(planet)
	var parsed_v: Variant = JSON.parse_string(JSON.stringify(mgr.save_data()))
	reload_mgr.load_data(parsed_v as Dictionary)
	t.eq(reload_mgr.all_bases().size(), bases_final.size(), "random state round-trips through JSON with the same base count")

# =============================================================================================
# 10. Real-main integration
# =============================================================================================

func _test_real_main_integration(t: TestCtx) -> void:
	print("   -- real-main integration --")
	await t.step(1)
	var main: Node = (load(MAIN_SCENE) as PackedScene).instantiate()
	main.set("forced_mode", "galaxy")
	t.tree.root.add_child(main)
	await t.step(6)
	var sys := Game.world as StarSystem
	var player := Game.player as Player
	var main_bm: BaseManager = main.get("bases")
	t.ok(main_bm is BaseManager, "main creates BaseManager as main.bases")
	t.ok(Game.has_meta("bases") and Game.get_meta("bases") == main_bm, "main exposes the base manager via Game meta 'bases'")
	var ui := Game.ui as ScreenManager
	t.ok(ui != null and ui.has_screen("base"), "main registers the 'base' screen")
	if sys == null or player == null or not (main_bm is BaseManager) or ui == null:
		_free_junk(t)
		main.queue_free()
		return
	# Prefer the verdant homeworld.
	var entry: Dictionary = {}
	for e: Dictionary in sys.body_entries:
		if str(e.get("kind", "")) == "planet" and str(e.get("biome", "")) == "verdant":
			entry = e
			break
	if entry.is_empty():
		for e2: Dictionary in sys.body_entries:
			if str(e2.get("kind", "")) == "planet":
				entry = e2
				break
	t.ok(not entry.is_empty(), "found a planet for the base integration")
	if entry.is_empty():
		return
	entry["orbit_period"] = 1.0e9
	var planet := entry["node"] as Planet
	# Land on the homeworld.
	var landed := await _land_player(t, player, planet)
	t.eq(landed, true, "ship lands on the homeworld")
	if not landed:
		return
	var ship: Vessel = player.vessel
	var ok_leave := player.enter_on_foot()
	await t.step(4)
	t.eq(ok_leave, true, "left the cockpit onto the surface")
	if not ok_leave:
		return
	var ch: Character = player.character
	var ofp := player.onfoot
	var inv := Inventory.current()
	t.ok(ch != null and ofp != null and inv != null, "surface character, on-foot controller and inventory exist")
	if ch == null or ofp == null or inv == null:
		return
	# Clear bank and give the materials needed for the base build.
	inv.bank.clear()
	inv.credits = 0
	inv.add("ferrite_plate", 60)
	inv.add("copper_wire", 30)
	inv.add("carbon_fiber", 10)
	inv.add("silicate", 30)
	inv.add("sulfur", 10)
	# Pick a flat build area close to the character but away from the landed ship.
	var ship_com_v: Variant = ship.stats.get("com", Vector2.ZERO)
	var ship_center: Vector2 = ship.global_transform * (ship_com_v if ship_com_v is Vector2 else Vector2.ZERO)
	var char_t := planet.world_to_tile(ch.world_pos())
	var base_o := Vector2i(-9999, -9999)
	for ring in range(5, 40):
		for dy in range(-ring, ring + 1):
			for dx in range(-ring, ring + 1):
				if maxi(absi(dx), absi(dy)) != ring:
					continue
				var cand := char_t + Vector2i(dx, dy)
				var cw := planet.tile_to_world(cand.x, cand.y)
				if cw.distance_to(planet.center) > planet.radius - 500.0:
					continue
				if cw.distance_to(ship_center) < 190.0:
					continue
				# Ensure the whole module + pad footprint stays away from the ship.
				var far_ok := true
				for cy in range(0, 10):
					for cx in range(0, 10):
						var w2 := planet.tile_to_world(cand.x + cx, cand.y + cy)
						if w2.distance_to(ship_center) < 170.0 or w2.distance_to(planet.center) > planet.radius - 450.0:
							far_ok = false
							break
					if not far_ok:
						break
				if far_ok:
					base_o = cand
					break
			if base_o.x != -9999:
				break
		if base_o.x != -9999:
			break
	t.ok(base_o.x != -9999, "found a build area clear of the landed ship")
	if base_o.x == -9999:
		return
	_flatten_planet_patch(planet, base_o + Vector2i(4, 4), 11, 11)
	# Enter build mode through the real B action on foot.
	await t.tap("builder", 2)
	await t.step(2)
	t.eq(ofp.is_build_mode(), true, "B enters base build mode on the surface")
	t.eq(bool(ofp.build_state().get("active", false)), true, "build_state reports active build mode")
	ofp.set_build_part("solar_panel")
	await t.step(1)
	t.eq(str(ofp.build_state().get("reason", "")), "Place an Outpost Core first", "non-core ghost before the first core explains to build a core")
	# Place core, two solar panels, miner, refiner via build-mode LMB (fire action).
	var solar1_o := base_o + Vector2i(4, 0)
	var solar2_o := base_o + Vector2i(4, 1)
	var miner_o := base_o + Vector2i(4, 2)
	var ref_o := base_o + Vector2i(6, 0)
	var placements: Array = [
		["outpost_core", base_o], ["solar_panel", solar1_o], ["solar_panel", solar2_o],
		["miner", miner_o], ["refiner", ref_o],
	]
	var placement_ok := true
	for pl_v: Variant in placements:
		var pl: Array = pl_v
		var pid := str(pl[0])
		var org: Vector2i = pl[1]
		ofp.set_build_part(pid)
		ofp.set_build_cursor_override_world(planet.tile_to_world(org.x, org.y))
		await t.step(1)
		var st: Dictionary = ofp.build_state()
		var ok_before := bool(st.get("ok", false))
		for frame_i in 2:
			Input.action_press("fire")
			await t.step(1)
			Input.action_release("fire")
			await t.step(1)
		if not ok_before:
			placement_ok = false
			print("   build ghost not ok for %s at %s: %s" % [pid, str(org), str(st.get("reason", ""))])
		await t.step(1)
	var bases := main_bm.all_bases()
	t.eq(bases.size(), 1, "build mode placed one base")
	if bases.is_empty():
		return
	var base := bases[0] as PlayerBase
	t.eq(base.modules.size(), 5, "build mode placed core + 2 solar + miner + refiner (5 modules)")
	t.ok(placement_ok, "every build-mode placement had a valid green ghost")
	t.eq(base.modules.has(base_o), true, "core sits at the chosen tile origin")
	t.eq(base.modules.has(solar1_o) and base.modules.has(solar2_o), true, "solar panels sit at chosen tiles")
	t.eq(base.modules.has(miner_o), true, "miner sits at the chosen tile")
	t.eq(base.modules.has(ref_o), true, "refiner sits at the chosen tile")
	# Add ore veins adjacent to the miner on the real planet.
	var ore_id := DB.tile_id("ore_ferrite")
	var ore_tiles: Array[Vector2i] = [miner_o + Vector2i(1, 0), miner_o + Vector2i(0, 1), miner_o + Vector2i(-1, 0), miner_o + Vector2i(1, 1)]
	for ot: Vector2i in ore_tiles:
		_set_planet_tile(planet, ot.x, ot.y, ore_id)
	# Ensure daylight so the solar panels produce power.
	planet.time_of_day = 0.25
	planet.day_length = 1.0e9
	await t.step(2)
	# Simulate 30 s of base time on the real planet (0.1 s ticks) and check refined plates appear.
	for i in 300:
		main_bm.tick_all(0.1, planet)
	var plates := main_bm.base_count(base, "ferrite_plate")
	t.ok(plates >= 1, "miner -> refiner chain produces ferrite plates after 30 s (%d)" % plates)
	t.ok(main_bm.pool_count(base, "ferrite_plate") >= 1, "refined plates sit in the base pool")
	t.eq(main_bm.base_count(base, "ferrite_ore") <= 1, true, "most mined ore was consumed by the refiner")
	var ore_still := 0
	for ot2: Vector2i in ore_tiles:
		if planet.tile_at_tile(ot2.x, ot2.y) == ore_id:
			ore_still += 1
	t.eq(ore_still, 0, "miner depleted the real ore tiles on the planet surface")
	# Open the BasePanel through the ScreenManager and exercise its controls.
	var panel_v: Variant = ui.open("base", {"base_id": base.id, "build_mode": false, "inventory": inv, "manager": main_bm})
	await t.step(2)
	t.ok(panel_v is BasePanel, "BasePanel opens through the ScreenManager 'base' screen")
	t.eq(t.tree.paused, true, "BasePanel pauses the world")
	var panel := panel_v as BasePanel
	if panel != null:
		t.ok(panel.row_count() >= 5, "BasePanel lists all modules (%d rows)" % panel.row_count())
		t.ok(panel.storage_row_count() >= 1, "BasePanel lists storage rows")
		t.eq(panel.rename_to("Wren's Rest"), true, "BasePanel renames the base")
		t.eq(base.name, "Wren's Rest", "renamed base keeps the new name")
		t.eq(panel.toggle_module(ref_o), true, "BasePanel toggles a module")
		t.eq(bool(base.modules[ref_o].get("enabled", true)), false, "toggled module is disabled")
		t.eq(panel.toggle_module(ref_o), true, "BasePanel re-enables the module")
		t.eq(bool(base.modules[ref_o].get("enabled", false)), true, "module enabled again")
		t.eq(panel.set_module_recipe(ref_o, "glass"), true, "BasePanel changes the refiner recipe")
		t.eq(str(base.modules[ref_o].get("recipe", "")), "glass", "recipe selector updated the module")
		t.eq(panel.set_module_recipe(ref_o, "ferrite_plate"), true, "recipe restored")
		var bank_before := inv.count("ferrite_plate")
		var base_before := main_bm.base_count(base, "ferrite_plate")
		var moved_in := panel.transfer_resource("ferrite_plate", -1)
		t.eq(moved_in, 1, "BasePanel transfers 1 plate from base to bank")
		t.eq(inv.count("ferrite_plate"), bank_before + 1, "Inventory bank gained the transferred plate")
		t.eq(main_bm.base_count(base, "ferrite_plate"), base_before - 1, "base pool lost the transferred plate")
		panel._unhandled_input(_key(KEY_ESCAPE))
		await t.step(2)
	t.ok(not ui.is_open("base"), "Esc closes the BasePanel")
	t.eq(t.tree.paused, false, "closing the BasePanel unpauses the world")
	# Place a landing pad via build mode, then test direct transfer too.
	ofp.set_build_part("landing_pad")
	var pad_o := base_o + Vector2i(1, 5)
	ofp.set_build_cursor_override_world(planet.tile_to_world(pad_o.x, pad_o.y))
	await t.step(1)
	t.eq(bool(ofp.build_state().get("ok", false)), true, "landing pad ghost is valid (%s)" % str(ofp.build_state().get("reason", "")))
	for frame_j in 2:
		Input.action_press("fire")
		await t.step(1)
		Input.action_release("fire")
		await t.step(1)
	await t.step(1)
	t.eq(base.modules.has(pad_o), true, "landing pad placed through build mode")
	# Leave build mode with B.
	await t.tap("builder", 2)
	await t.step(2)
	t.eq(ofp.is_build_mode(), false, "B leaves base build mode")
	# Direct manager transfer to bank also works.
	var inv_before2 := inv.count("ferrite_plate")
	var base_plates2 := main_bm.base_count(base, "ferrite_plate")
	if base_plates2 > 0:
		t.eq(main_bm.transfer(inv, base, "ferrite_plate", -1), 1, "manager.transfer withdraws one plate to the Inventory")
		t.eq(inv.count("ferrite_plate"), inv_before2 + 1, "withdrawn plate lands in the Inventory bank")
	# Board the ship, take off, reposition above the new pad and land damaged + half-empty.
	var boarded := player.board_surface_ship(true)
	await t.step(2)
	t.eq(boarded, true, "boarded the landed ship from the surface")
	var took_off := player.request_take_off()
	await t.step(2)
	t.eq(took_off, true, "took off from the initial landing spot")
	var pad_center := BaseBuild.rect_center(planet, pad_o, Vector2i(3, 3))
	player.place_ship(pad_center, 0.0)
	await t.step(2)
	ship = player.vessel
	t.ok(ship != null and is_instance_valid(ship), "ship exists in PILOT before landing on the pad")
	if ship != null:
		var fuel_cap := float(ship.stats.get("fuel_cap", 0.0))
		ship.fuel = fuel_cap * 0.5
		var living := ship.living_parts()
		var dmg_uid := int(living[0])
		ship.hp[dmg_uid] = maxf(ship.part_hp_max(dmg_uid) - 40.0, 1.0)
		ship.cargo.clear()
		ship.cargo["ferrite_ore"] = 4
		var base_ore_before := main_bm.base_count(base, "ferrite_ore")
		var landed_pad := player.request_land()
		await t.step(2)
		t.eq(landed_pad, true, "ship lands on its own landing pad")
		t.eq(player.state, Player.State.LANDED, "state is LANDED on the pad")
		t.approx(ship.fuel, fuel_cap, 0.01, "landing on the pad refuels the ship to full")
		t.eq(int(ship.cargo.get("ferrite_ore", 0)), 0, "landing on the pad auto-stores ship cargo")
		t.eq(main_bm.base_count(base, "ferrite_ore"), base_ore_before + 4, "ship cargo appears in the base pool")
		t.eq(inv.last_safe_station, base.id, "pad landing records the base as last safe station")
		# Repair over time while landed: 1 s of physics frames = 20 hp/s on the damaged part.
		var hp_before := ship.part_hp(dmg_uid)
		await t.step(60)
		var hp_after := ship.part_hp(dmg_uid)
		t.ok(hp_after > hp_before + 10.0, "pad repair heals the damaged part while landed (%.1f -> %.1f)" % [hp_before, hp_after])
		# Respawn at the base pad after dying in the current system.
		var old_id := ship.get_instance_id()
		player._die("test")
		await t.step(2)
		t.eq(player.state, Player.State.DEAD, "player dies for the respawn-at-pad check")
		player.respawn()
		await t.step(4)
		t.eq(t.tree.paused, false, "world unpaused after pad respawn")
		t.eq(player.state, Player.State.LANDED, "respawn at the pad lands the loaner pod at the base")
		if player.vessel != null and is_instance_valid(player.vessel):
			t.ne(player.vessel.get_instance_id(), old_id, "respawn gives a fresh pod")
			var com_v: Variant = player.vessel.stats.get("com", Vector2.ZERO)
			var pod_center: Vector2 = player.vessel.global_transform * (com_v if com_v is Vector2 else Vector2.ZERO)
			t.ok(pod_center.distance_to(pad_center) < 60.0, "respawned pod sits on the base landing pad (%.1f px)" % pod_center.distance_to(pad_center))
	# Cleanup main + overlay listeners.
	if main != null and is_instance_valid(main):
		main.queue_free()
	await t.step(4)
	main = null
	if t.tree.paused:
		t.tree.paused = false

func _land_player(t: TestCtx, player: Player, planet: Planet) -> bool:
	if planet == null or player == null or player.vessel == null:
		return false
	var v: Vessel = player.vessel
	var pcenter: Vector2 = planet.center
	var pradius := float(planet.radius)
	var footprint := float(player._landing_footprint(v))
	var com_v: Variant = v.stats.get("com", Vector2.ZERO)
	var com: Vector2 = com_v if com_v is Vector2 else Vector2.ZERO
	var ok_pos := Vector2.INF
	for ring_i in 9:
		var frac := 0.82 - 0.08 * float(ring_i)
		for a_i in 24:
			var ang := TAU * float(a_i) / 24.0
			var cand := pcenter + Vector2(cos(ang), sin(ang)) * pradius * frac
			var chk_v: Variant = planet.call("landing_check", cand, footprint)
			if chk_v is Dictionary and bool((chk_v as Dictionary).get("ok", false)):
				ok_pos = cand + com
				break
		if ok_pos.is_finite():
			break
	if not ok_pos.is_finite():
		return false
	player.place_ship(ok_pos, 0.0)
	await t.step(2)
	var ok := player.request_land()
	await t.step(2)
	return ok

func _key(code: int) -> InputEventKey:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.physical_keycode = code
	ev.pressed = true
	return ev
