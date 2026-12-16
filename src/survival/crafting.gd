class_name Crafting
extends RefCounted
## Refining, crafting and gear-upgrade helpers over Inventory. Data comes from data/recipes.json
## (object id -> {name, cat, desc, inputs, output | upgrade}) and data/upgrades.json (object id ->
## {name, desc, max_level, costs, effect, per_level}; keys starting with "_" are metadata).
## Creative mode: crafting is free (no inputs consumed) and upgrades cost nothing.

const CATEGORIES: Array[String] = ["refine", "component", "ammo", "consumable"]
const EFFECTS: Array[String] = ["mining_power", "harvest_bonus", "o2_cap", "hazard_cap", "weapon_damage", "melee_power", "cargo_cap", "suit_armor"]
const MAX_CRAFT_UNITS := 100000

static func recipes() -> Dictionary:
	var t: Variant = DB.table("recipes")
	return t if t is Dictionary else {}

static func recipe(recipe_id: String) -> Dictionary:
	var r: Variant = recipes().get(recipe_id, {})
	return r if r is Dictionary else {}

static func upgrades() -> Dictionary:
	return Inventory.upgrade_table()

static func upgrade_info(upgrade_id: String) -> Dictionary:
	var info: Variant = upgrades().get(upgrade_id, {})
	return info if info is Dictionary else {}

## Cost dictionary for buying level `next_level` (1-based) of upgrade id, or {} when out of range.
static func upgrade_cost(upgrade_id: String, next_level: int) -> Dictionary:
	var info := upgrade_info(upgrade_id)
	if info.is_empty():
		return {}
	var costs_v: Variant = info.get("costs", [])
	if not (costs_v is Array) or next_level < 1 or next_level > (costs_v as Array).size():
		return {}
	var c: Variant = (costs_v as Array)[next_level - 1]
	return c if c is Dictionary else {}

# --- gear bonus helpers ------------------------------------------------------------------------

static func gear_level(inv: Inventory, upgrade_id: String) -> int:
	return inv.gear_level(upgrade_id) if inv != null else 0

static func mining_mult(inv: Inventory) -> float:
	return inv.mining_power_mult() if inv != null else 1.0

static func harvest_bonus(inv: Inventory) -> int:
	return inv.harvest_bonus() if inv != null else 0

static func o2_cap(inv: Inventory) -> float:
	return inv.o2_capacity() if inv != null else 100.0

static func hazard_cap(inv: Inventory) -> float:
	return inv.hazard_capacity() if inv != null else 100.0

static func weapon_damage_mult(inv: Inventory) -> float:
	return inv.weapon_damage_mult() if inv != null else 1.0

static func melee_power_mult(inv: Inventory) -> float:
	return inv.melee_power_mult() if inv != null else 1.0

static func cargo_bonus(inv: Inventory) -> int:
	return inv.cargo_bonus() if inv != null else 0

static func suit_armor(inv: Inventory) -> float:
	return inv.suit_armor() if inv != null else 0.0

# --- crafting ----------------------------------------------------------------------------------

static func _inputs_of(rec: Dictionary) -> Dictionary:
	var iv: Variant = rec.get("inputs", {})
	return iv if iv is Dictionary else {}

static func _output_of(rec: Dictionary) -> Dictionary:
	var ov: Variant = rec.get("output", {})
	return ov if ov is Dictionary else {}

## Shortages for one unit of recipe_id: {resource id | "credits": missing qty}. Empty when craftable.
static func missing(inv: Inventory, recipe_id: String) -> Dictionary:
	var out: Dictionary = {}
	var rec := recipe(recipe_id)
	if rec.is_empty() or inv == null:
		return out
	if Game.is_creative():
		return out
	var inputs := _inputs_of(rec)
	for k_v: Variant in inputs:
		var key := str(k_v)
		var need := maxi(0, int(inputs[k_v]))
		if need <= 0:
			continue
		var have := inv.credits if key == "credits" else inv.count(key)
		if have < need:
			out[key] = need - have
	return out

static func can_craft(inv: Inventory, recipe_id: String) -> bool:
	if inv == null:
		return false
	var rec := recipe(recipe_id)
	if rec.is_empty():
		return false
	if rec.has("upgrade"):
		# Upgrade "recipes" are bought through buy_upgrade(); they are always listed as craftable
		# only when the next level exists and can be afforded.
		var uid := str(rec.get("upgrade", ""))
		var info := upgrade_info(uid)
		if info.is_empty():
			return false
		var lv := inv.gear_level(uid)
		if lv >= int(info.get("max_level", 0)):
			return false
		if Game.is_creative():
			return true
		return inv.can_afford(upgrade_cost(uid, lv + 1))
	return missing(inv, recipe_id).is_empty()

## Maximum number of units craftable right now, capped at `limit`.
static func max_craftable(inv: Inventory, recipe_id: String, limit: int = MAX_CRAFT_UNITS) -> int:
	var rec := recipe(recipe_id)
	if rec.is_empty() or inv == null or limit <= 0:
		return 0
	if rec.has("upgrade"):
		var uid := str(rec.get("upgrade", ""))
		var info := upgrade_info(uid)
		if info.is_empty():
			return 0
		if Game.is_creative():
			return mini(limit, int(info.get("max_level", 0)) - inv.gear_level(uid))
		var n := 0
		var lv := inv.gear_level(uid)
		var probe := inv
		while n < limit and lv < int(info.get("max_level", 0)):
			if not probe.can_afford(upgrade_cost(uid, lv + 1)):
				break
			n += 1
			lv += 1
		return n
	if Game.is_creative():
		return mini(limit, MAX_CRAFT_UNITS)
	var inputs := _inputs_of(rec)
	var units := limit
	for k_v: Variant in inputs:
		var key := str(k_v)
		var need := int(inputs[k_v])
		if need <= 0:
			continue
		var have := inv.credits if key == "credits" else inv.count(key)
		units = mini(units, have / need)
		if units <= 0:
			return 0
	return maxi(units, 0)

## Crafts up to `times` units, all-or-nothing per unit; the loop stops when inputs run out.
## Returns the number of units crafted. Creative mode crafts `times` units for free.
static func craft(inv: Inventory, recipe_id: String, times: int = 1) -> int:
	if inv == null or times <= 0:
		return 0
	var rec := recipe(recipe_id)
	if rec.is_empty():
		return 0
	if rec.has("upgrade"):
		var uid := str(rec.get("upgrade", ""))
		var bought := 0
		for i in times:
			if not buy_upgrade(inv, uid):
				break
			bought += 1
		return bought
	var output := _output_of(rec)
	if output.is_empty():
		return 0
	if Game.is_creative():
		var n := mini(times, MAX_CRAFT_UNITS)
		_add_output(inv, output, n)
		return n
	var units := max_craftable(inv, recipe_id, times)
	if units <= 0:
		return 0
	var inputs := _inputs_of(rec)
	# All-or-nothing per unit, with one atomic spend for the whole batch.
	var total_cost: Dictionary = {}
	for k_v: Variant in inputs:
		total_cost[str(k_v)] = int(inputs[k_v]) * units
	if not inv.spend(total_cost):
		return 0
	_add_output(inv, output, units)
	Ev.emit("crafted", {"recipe": recipe_id, "times": units})
	return units

static func _add_output(inv: Inventory, output: Dictionary, units: int) -> void:
	for k_v: Variant in output:
		var rid := str(k_v)
		var qty := int(output[k_v]) * units
		if qty > 0:
			inv.add(rid, qty)

## Craft as many units as possible (bounded by MAX_CRAFT_UNITS).
static func craft_all(inv: Inventory, recipe_id: String) -> int:
	return craft(inv, recipe_id, max_craftable(inv, recipe_id, MAX_CRAFT_UNITS))

## Recipes of a category ("all"/"" for everything) with craftable/missing info for the UI.
## Each entry: {id, name, cat, desc, inputs, output, upgrade, craftable, missing, max_times}.
static func recipes_by_cat(inv: Inventory, cat: String) -> Array:
	var out: Array = []
	var rtab := recipes()
	for id_v: Variant in rtab:
		var rid := str(id_v)
		var rec_v: Variant = rtab[id_v]
		if not (rec_v is Dictionary):
			continue
		var rec: Dictionary = rec_v
		var rcat := str(rec.get("cat", ""))
		if cat != "" and cat != "all" and rcat != cat:
			continue
		var miss := missing(inv, rid)
		out.append({
			"id": rid,
			"name": str(rec.get("name", rid)),
			"cat": rcat,
			"desc": str(rec.get("desc", "")),
			"inputs": _inputs_of(rec).duplicate(),
			"output": _output_of(rec).duplicate(),
			"upgrade": str(rec.get("upgrade", "")),
			"craftable": can_craft(inv, rid),
			"missing": miss,
			"max_times": max_craftable(inv, rid, MAX_CRAFT_UNITS),
		})
	return out

# --- upgrades ----------------------------------------------------------------------------------

## Buys the next level of upgrade_id. Respects max_level and the per-level cost (resources +
## credits). Creative mode levels up for free.
static func buy_upgrade(inv: Inventory, upgrade_id: String) -> bool:
	if inv == null:
		return false
	var info := upgrade_info(upgrade_id)
	if info.is_empty():
		return false
	var max_lv := int(info.get("max_level", 0))
	var lv := inv.gear_level(upgrade_id)
	if lv >= max_lv:
		return false
	if not Game.is_creative():
		var cost := upgrade_cost(upgrade_id, lv + 1)
		if cost.is_empty():
			return false
		if not inv.spend(cost):
			return false
	inv.gear_levels[upgrade_id] = lv + 1
	Sfx.play("levelup", 0.5)
	Ev.emit("upgrade_bought", {"id": upgrade_id, "level": lv + 1})
	return true
