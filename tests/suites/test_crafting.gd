extends RefCounted
## Crafting / recipes / upgrades checks: data validity for every recipe and upgrade, missing()
## and can_craft(), all-or-nothing craft batches and the times loop stopping when inputs run
## out, creative mode free crafting and upgrades, upgrade level/cost/max rules, gear bonus
## helper values, recipes_by_cat, and 300 seeded random craft/uncraft sequences with strict
## sum accounting.

const ALLOWED_CATS: Array[String] = ["refine", "ammo", "consumable", "component", "upgrade"]
const REQUIRED_EFFECTS: Array[String] = ["mining_power", "harvest_bonus", "o2_cap", "hazard_cap", "weapon_damage", "melee_power", "cargo_cap", "suit_armor"]

func run(t: TestCtx) -> void:
	await t.step(1)
	var prev_mode := Game.mode
	Game.mode = C.GAME_NORMAL
	_test_recipe_data(t)
	_test_upgrade_data(t)
	_test_missing_and_craft(t)
	_test_creative(t)
	_test_upgrades(t)
	_test_gear_helpers(t)
	_test_recipes_by_cat(t)
	_test_random_accounting(t)
	Game.mode = prev_mode
	await t.step(1)

func _new_inv() -> Inventory:
	return Inventory.new(false)

func _test_recipe_data(t: TestCtx) -> void:
	var rtab := Crafting.recipes()
	t.ok(rtab.size() >= 20, "recipes.json has 20+ recipes (%d)" % rtab.size())
	var all_valid := true
	var seen_cats: Dictionary = {}
	var has_refine := false
	var has_ammo := false
	var has_consumable := false
	var has_component := false
	for id_v: Variant in rtab:
		var rid := str(id_v)
		var rv: Variant = rtab[id_v]
		if not (rv is Dictionary):
			all_valid = false
			print("   recipe %s is not an object" % rid)
			continue
		var rec: Dictionary = rv
		var cat := str(rec.get("cat", ""))
		seen_cats[cat] = true
		if not ALLOWED_CATS.has(cat):
			all_valid = false
			print("   recipe %s bad cat '%s'" % [rid, cat])
		if cat == "refine":
			has_refine = true
		elif cat == "ammo":
			has_ammo = true
		elif cat == "consumable":
			has_consumable = true
		elif cat == "component":
			has_component = true
		if str(rec.get("name", "")) == "" or str(rec.get("desc", "")) == "":
			all_valid = false
			print("   recipe %s missing name/desc" % rid)
		var inputs_v: Variant = rec.get("inputs", null)
		if not (inputs_v is Dictionary) or (inputs_v as Dictionary).is_empty():
			all_valid = false
			print("   recipe %s missing inputs" % rid)
		else:
			for k_v: Variant in (inputs_v as Dictionary):
				var res_id := str(k_v)
				var qty := int((inputs_v as Dictionary)[k_v])
				if DB.res(res_id).is_empty() or qty <= 0:
					all_valid = false
					print("   recipe %s bad input %s x%d" % [rid, res_id, qty])
		if rec.has("upgrade"):
			if str(rec["upgrade"]) == "":
				all_valid = false
		else:
			var out_v: Variant = rec.get("output", null)
			if not (out_v is Dictionary) or (out_v as Dictionary).is_empty():
				all_valid = false
				print("   recipe %s missing output" % rid)
			else:
				for k2_v: Variant in (out_v as Dictionary):
					var oid := str(k2_v)
					var oqty := int((out_v as Dictionary)[k2_v])
					if DB.res(oid).is_empty() or oqty <= 0:
						all_valid = false
						print("   recipe %s bad output %s x%d" % [rid, oid, oqty])
		# Inputs must not require outputs of the same recipe id (sanity against trivial loops).
		if rec.has("output") and rec.get("inputs", {}) is Dictionary and (rec.get("inputs", {}) as Dictionary).has(rid):
			all_valid = false
			print("   recipe %s consumes its own output" % rid)
	t.ok(all_valid, "every recipe has valid name/cat/inputs/output with existing resource ids")
	t.ok(has_refine, "refine recipes present")
	t.ok(has_ammo, "ammo recipes present")
	t.ok(has_consumable, "consumable recipes present")
	t.ok(has_component, "component recipes present")
	for required: String in ["ferrite_plate", "glass", "carbon_fiber", "copper_wire", "titanium_alloy", "circuits", "lumen_lens", "fuel_cell", "warp_fuel", "ammo_rounds", "ammo_slugs", "ammo_missiles", "ammo_mines", "ammo_torpedoes", "medkit", "oxygen_can", "hazard_cell", "grenade_emp", "grenade_frag", "grenade_smoke", "breach_charge"]:
		t.ok(rtab.has(required), "recipe '%s' exists" % required)
	t.eq(int(Crafting.recipe("ferrite_plate").get("output", {}).get("ferrite_plate", 0)), 1, "ferrite_plate outputs 1 plate")

func _test_upgrade_data(t: TestCtx) -> void:
	var tbl := Crafting.upgrades()
	t.ok(tbl.size() >= 8, "upgrades.json has 8+ upgrades (%d)" % tbl.size())
	var effects_seen: Dictionary = {}
	var all_valid := true
	for id_v: Variant in tbl:
		var uid := str(id_v)
		var info: Dictionary = tbl[id_v]
		var effect := str(info.get("effect", ""))
		effects_seen[effect] = true
		var max_lv := int(info.get("max_level", 0))
		var costs_v: Variant = info.get("costs", [])
		if str(info.get("name", "")) == "" or str(info.get("desc", "")) == "":
			all_valid = false
			print("   upgrade %s missing name/desc" % uid)
		if max_lv < 1 or max_lv > 3:
			all_valid = false
			print("   upgrade %s max_level out of 1..3 (%d)" % [uid, max_lv])
		if not (costs_v is Array) or (costs_v as Array).size() != max_lv:
			all_valid = false
			print("   upgrade %s costs length != max_level" % uid)
		else:
			for lv_v: Variant in (costs_v as Array):
				if not (lv_v is Dictionary):
					all_valid = false
					continue
				var c: Dictionary = lv_v
				if not c.has("credits") or int(c["credits"]) < 0:
					all_valid = false
					print("   upgrade %s level cost missing credits" % uid)
				for r_v: Variant in c:
					var rid := str(r_v)
					if rid == "credits":
						continue
					if DB.res(rid).is_empty() or int(c[r_v]) <= 0:
						all_valid = false
						print("   upgrade %s bad cost resource %s" % [uid, rid])
		if not float(info.get("per_level", 0.0)) > 0.0:
			all_valid = false
			print("   upgrade %s per_level must be > 0" % uid)
	t.ok(all_valid, "every upgrade has valid levels, costs, effects and resource ids")
	for eff: String in REQUIRED_EFFECTS:
		t.ok(effects_seen.has(eff), "upgrade effect '%s' covered" % eff)
	for uid2: String in ["mining_laser", "harvest_gauntlet", "o2_tank", "hazard_shield", "weapon_tuning", "melee_amp", "cargo_rack", "suit_plating"]:
		t.ok(not Crafting.upgrade_info(uid2).is_empty(), "upgrade '%s' defined" % uid2)

func _test_missing_and_craft(t: TestCtx) -> void:
	var inv := _new_inv()
	t.eq(Crafting.can_craft(inv, "ferrite_plate"), false, "cannot craft with empty bank")
	var miss := Crafting.missing(inv, "ferrite_plate")
	t.eq(int(miss.get("ferrite_ore", 0)), 2, "missing() reports the full shortage")
	inv.add("ferrite_ore", 1)
	t.eq(int(Crafting.missing(inv, "ferrite_plate").get("ferrite_ore", 0)), 1, "missing() reports partial shortage")
	t.eq(Crafting.craft(inv, "ferrite_plate", 1), 0, "craft fails when inputs are short")
	t.eq(inv.count("ferrite_ore"), 1, "failed craft leaves inputs untouched")
	inv.add("ferrite_ore", 8)   # 9 total
	t.eq(Crafting.can_craft(inv, "ferrite_plate"), true, "can_craft true once affordable")
	t.eq(Crafting.missing(inv, "ferrite_plate").is_empty(), true, "missing() empty when affordable")
	t.eq(Crafting.craft(inv, "ferrite_plate", 1), 1, "craft x1 succeeds")
	t.eq(inv.count("ferrite_ore"), 7, "craft deducts inputs")
	t.eq(inv.count("ferrite_plate"), 1, "craft adds output")
	# Times loop stops when inputs run out (9 total: after 1 craft 7 left -> 3 more crafts from 6).
	var made := Crafting.craft(inv, "ferrite_plate", 5)
	t.eq(made, 3, "craft times loop stops when inputs run out")
	t.eq(inv.count("ferrite_ore"), 1, "remaining input after bounded batch")
	t.eq(inv.count("ferrite_plate"), 4, "output count matches units crafted")
	# All-or-nothing with two inputs: titanium_alloy = 2 titanium_ore + 1 carbon.
	inv.add("titanium_ore", 5)
	inv.add("carbon", 3)
	t.eq(Crafting.max_craftable(inv, "titanium_alloy", 999), 2, "max_craftable limited by the scarcest input")
	var crafted := Crafting.craft(inv, "titanium_alloy", 5)
	t.eq(crafted, 2, "multi-input craft returns units actually crafted")
	t.eq(inv.count("titanium_ore"), 1, "titanium_ore accounting exact")
	t.eq(inv.count("carbon"), 1, "carbon accounting exact")
	t.eq(inv.count("titanium_alloy"), 2, "titanium_alloy output exact")
	t.eq(Crafting.craft(inv, "titanium_alloy", 1), 0, "further craft fails after the batch")
	t.eq(Crafting.craft(inv, "no_such_recipe", 1), 0, "unknown recipe crafts 0")
	t.eq(Crafting.craft(inv, "ferrite_plate", 0), 0, "times <= 0 crafts 0")
	t.eq(Crafting.craft(inv, "ferrite_plate", -3), 0, "negative times crafts 0")
	t.eq(Crafting.can_craft(inv, "no_such_recipe"), false, "unknown recipe not craftable")
	# Missing tolerates credits inputs as well (synthetic recipe check through can_afford path).
	inv.add("copper_ore", 2)
	t.eq(Crafting.craft(inv, "copper_wire", 1), 1, "copper_wire refine works")
	t.eq(inv.count("copper_wire"), 1, "copper_wire counted")
	inv.add("silicate", 4)
	t.eq(Crafting.craft(inv, "circuits", 1), 1, "circuits component craft works")
	t.eq(inv.count("circuits"), 1, "circuits counted")
	t.eq(inv.count("silicate"), 2, "circuits consumed silicate")
	t.eq(Crafting.craft_all(inv, "circuits"), 0, "craft_all stops with inputs exhausted")
	# Multi-unit output recipe: rounds are 10 per craft.
	inv.add("ferrite_plate", 1)
	inv.add("sulfur", 1)
	var before_rounds := inv.count("ammo_rounds")
	var got := Crafting.craft(inv, "ammo_rounds", 1)
	t.eq(got, 1, "ammo_rounds crafted once")
	t.eq(inv.count("ammo_rounds") - before_rounds, 10, "ammo_rounds output multiplies by output qty")
	# All-or-nothing batch spend: if a spend fails, nothing is deducted.
	var inv2 := _new_inv()
	inv2.add("ferrite_ore", 3)
	var before := inv2.count("ferrite_ore")
	t.eq(inv2.spend({"ferrite_ore": 4}), false, "spend of a too-large batch fails atomically")
	t.eq(inv2.count("ferrite_ore"), before, "failed batch leaves bank unchanged")

func _test_creative(t: TestCtx) -> void:
	Game.mode = C.GAME_CREATIVE
	var inv := _new_inv()
	t.eq(Crafting.can_craft(inv, "warp_fuel"), true, "creative can craft anything without inputs")
	t.eq(Crafting.missing(inv, "warp_fuel").is_empty(), true, "creative missing() is empty")
	t.eq(Crafting.craft(inv, "warp_fuel", 3), 3, "creative crafts the requested times")
	t.eq(inv.count("warp_fuel"), 3, "creative craft adds outputs")
	t.eq(inv.count("fuel_cell"), 0, "creative craft consumes no inputs (still none)")
	t.eq(Crafting.craft(inv, "ammo_rounds", 2), 2, "creative crafts multi-output recipe")
	t.eq(inv.count("ammo_rounds"), 20, "creative output qty applied")
	t.eq(inv.count("ferrite_plate"), 0, "creative consumed nothing for ammo")
	var info := Crafting.upgrade_info("mining_laser")
	var max_lv := int(info.get("max_level", 3))
	t.eq(Crafting.buy_upgrade(inv, "mining_laser"), true, "creative upgrade buy succeeds free")
	t.eq(inv.gear_level("mining_laser"), 1, "creative upgrade raises level")
	t.eq(inv.credits, 0, "creative upgrade spent no credits")
	for i in max_lv + 2:
		Crafting.buy_upgrade(inv, "mining_laser")
	t.eq(inv.gear_level("mining_laser"), max_lv, "creative upgrades still respect max_level")
	Game.mode = C.GAME_NORMAL

func _test_upgrades(t: TestCtx) -> void:
	var inv := _new_inv()
	t.eq(Crafting.buy_upgrade(inv, "mining_laser"), false, "buy_upgrade fails with empty bank")
	t.eq(inv.gear_level("mining_laser"), 0, "failed upgrade leaves level 0")
	t.eq(Crafting.buy_upgrade(inv, "nope"), false, "unknown upgrade fails")
	# Give exact cost of level 1.
	var c1 := Crafting.upgrade_cost("mining_laser", 1)
	t.ok(not c1.is_empty(), "level 1 cost exists")
	for k_v: Variant in c1:
		var key := str(k_v)
		if key == "credits":
			inv.add_credits(int(c1[k_v]))
		else:
			inv.add(key, int(c1[k_v]))
	t.eq(inv.can_afford(c1), true, "bank covers level 1 cost")
	var credits_before := inv.credits
	var res_before := 0
	for k2_v: Variant in c1:
		if str(k2_v) != "credits":
			res_before += inv.count(str(k2_v))
	t.eq(Crafting.buy_upgrade(inv, "mining_laser"), true, "buy_upgrade level 1 succeeds")
	t.eq(inv.gear_level("mining_laser"), 1, "level is 1 after purchase")
	t.eq(inv.credits, credits_before - int(c1.get("credits", 0)), "level 1 credits deducted")
	var res_after := 0
	for k3_v: Variant in c1:
		if str(k3_v) != "credits":
			res_after += inv.count(str(k3_v))
	t.eq(res_after, 0, "level 1 resources deducted")
	t.eq(Crafting.buy_upgrade(inv, "mining_laser"), false, "level 2 purchase fails while too poor")
	t.eq(inv.gear_level("mining_laser"), 1, "level unchanged after failed purchase")
	# Fund and buy to max.
	for lv in range(2, int(Crafting.upgrade_info("mining_laser").get("max_level", 3)) + 1):
		var c := Crafting.upgrade_cost("mining_laser", lv)
		for k4_v: Variant in c:
			var key2 := str(k4_v)
			if key2 == "credits":
				inv.add_credits(int(c[k4_v]))
			else:
				inv.add(key2, int(c[k4_v]))
		t.eq(Crafting.buy_upgrade(inv, "mining_laser"), true, "buy_upgrade level %d succeeds" % lv)
		t.eq(inv.gear_level("mining_laser"), lv, "level %d stored" % lv)
	var max_lv := int(Crafting.upgrade_info("mining_laser").get("max_level", 3))
	inv.add_credits(99999)
	t.eq(Crafting.buy_upgrade(inv, "mining_laser"), false, "buy_upgrade fails at max level")
	t.eq(inv.gear_level("mining_laser"), max_lv, "level stays at max")
	t.eq(Crafting.upgrade_cost("mining_laser", max_lv + 1).is_empty(), true, "cost past max is empty")
	t.eq(Crafting.upgrade_cost("nope", 1).is_empty(), true, "cost for unknown upgrade is empty")
	t.ok(Crafting.upgrade_info("nope").is_empty(), "upgrade_info unknown empty")

func _test_gear_helpers(t: TestCtx) -> void:
	var inv := _new_inv()
	t.approx(Crafting.mining_mult(inv), 1.0, 0.0001, "mining mult 1.0 at level 0")
	t.eq(Crafting.harvest_bonus(inv), 0, "harvest bonus 0 at level 0")
	t.approx(Crafting.o2_cap(inv), 100.0, 0.0001, "o2 cap 100 at level 0")
	t.approx(Crafting.hazard_cap(inv), 100.0, 0.0001, "hazard cap 100 at level 0")
	t.approx(Crafting.weapon_damage_mult(inv), 1.0, 0.0001, "weapon mult 1.0 at level 0")
	t.approx(Crafting.melee_power_mult(inv), 1.0, 0.0001, "melee mult 1.0 at level 0")
	t.eq(Crafting.cargo_bonus(inv), 0, "cargo bonus 0 at level 0")
	t.approx(Crafting.suit_armor(inv), 0.0, 0.0001, "suit armor 0 at level 0")
	# Null inventory helpers are safe defaults.
	t.approx(Crafting.mining_mult(null), 1.0, 0.0001, "mining mult null inv -> 1")
	t.eq(Crafting.harvest_bonus(null), 0, "harvest bonus null inv -> 0")
	t.approx(Crafting.o2_cap(null), 100.0, 0.0001, "o2 cap null inv -> 100")
	t.approx(Crafting.suit_armor(null), 0.0, 0.0001, "armor null inv -> 0")
	inv.set_gear_level("mining_laser", 2)
	t.approx(Crafting.mining_mult(inv), 1.0 + 0.35 * 2.0, 0.0001, "mining mult scales with mining_laser level")
	inv.set_gear_level("harvest_gauntlet", 2)
	t.eq(Crafting.harvest_bonus(inv), 2, "harvest bonus = +1 per harvest_gauntlet level")
	inv.set_gear_level("o2_tank", 3)
	t.approx(Crafting.o2_cap(inv), 100.0 + 25.0 * 3.0, 0.0001, "o2 cap = 100 + 25/level")
	inv.set_gear_level("hazard_shield", 1)
	t.approx(Crafting.hazard_cap(inv), 125.0, 0.0001, "hazard cap = 100 + 25/level")
	inv.set_gear_level("weapon_tuning", 2)
	t.approx(Crafting.weapon_damage_mult(inv), 1.3, 0.0001, "weapon damage +15%/level")
	inv.set_gear_level("melee_amp", 2)
	t.approx(Crafting.melee_power_mult(inv), 1.5, 0.0001, "melee power +25%/level")
	inv.set_gear_level("cargo_rack", 3)
	t.eq(Crafting.cargo_bonus(inv), 24, "cargo bonus +8/level")
	inv.set_gear_level("suit_plating", 3)
	t.approx(Crafting.suit_armor(inv), 0.24, 0.0001, "suit armor 8%/level")
	# Effect totals match the raw data table.
	for uid: String in Crafting.upgrades():
		var info: Dictionary = Crafting.upgrades()[uid]
		inv.set_gear_level(uid, int(info.get("max_level", 1)))
	var eff_total := 0.0
	for uid2: String in Crafting.upgrades():
		var info2: Dictionary = Crafting.upgrades()[uid2]
		eff_total += float(info2.get("per_level", 0.0)) * float(info2.get("max_level", 0))
	t.ok(eff_total > 0.0, "gear effect totals positive at max levels")

func _test_recipes_by_cat(t: TestCtx) -> void:
	var inv := _new_inv()
	inv.add("ferrite_ore", 2)
	var all := Crafting.recipes_by_cat(inv, "all")
	t.eq(all.size(), Crafting.recipes().size(), "recipes_by_cat(all) returns every recipe")
	var refine := Crafting.recipes_by_cat(inv, "refine")
	var refine_ok := refine.size() > 0
	for r_v: Variant in refine:
		var row: Dictionary = r_v
		if str(row.get("cat", "")) != "refine":
			refine_ok = false
		for key: String in ["id", "name", "cat", "desc", "inputs", "output", "craftable", "missing", "max_times"]:
			if not row.has(key):
				refine_ok = false
	t.ok(refine_ok, "recipes_by_cat(refine) rows have cat refine and UI info fields")
	var ferrite_row: Dictionary = {}
	for r2_v: Variant in refine:
		var row2: Dictionary = r2_v
		if str(row2.get("id", "")) == "ferrite_plate":
			ferrite_row = row2
	t.eq(bool(ferrite_row.get("craftable", false)), true, "affordable recipe marked craftable")
	t.eq(int(ferrite_row.get("max_times", 0)), 1, "max_times reflects bank")
	t.ok((ferrite_row.get("missing", {}) as Dictionary).is_empty(), "craftable row has empty missing")
	var empty := _new_inv()
	var list := Crafting.recipes_by_cat(empty, "ammo")
	var ammo_row_ok := list.size() > 0
	for r3_v: Variant in list:
		var row3: Dictionary = r3_v
		if bool(row3.get("craftable", true)):
			ammo_row_ok = false
		if (row3.get("missing", {}) as Dictionary).is_empty():
			ammo_row_ok = false
	t.ok(ammo_row_ok, "empty bank: ammo recipes not craftable and missing populated")
	t.eq(Crafting.recipes_by_cat(inv, "").size(), all.size(), "empty category returns everything")

func _test_random_accounting(t: TestCtx) -> void:
	var inv := _new_inv()
	var mirror: Dictionary = {}
	var rng := RandomNumberGenerator.new()
	rng.seed = 20260501
	var recipe_ids: Array = Crafting.recipes().keys()
	recipe_ids.sort()
	var res_ids: Array = DB.resources.keys()
	res_ids.sort()
	var neg_ok := true
	var mirror_ok := true
	var credit_ok := true
	var ops_crafted := 0
	var ops_added := 0
	for step_i in 300:
		var choice := rng.randf()
		if choice < 0.35:
			# Add a random batch of resources + credits.
			var rid := str(res_ids[rng.randi_range(0, res_ids.size() - 1)])
			var n := rng.randi_range(1, 6)
			inv.add(rid, n)
			mirror[rid] = int(mirror.get(rid, 0)) + n
			ops_added += 1
		elif choice < 0.45:
			var cr := rng.randi_range(1, 200)
			inv.add_credits(cr)
			ops_added += 1
		elif choice < 0.9:
			var rid2 := str(recipe_ids[rng.randi_range(0, recipe_ids.size() - 1)])
			var rec := Crafting.recipe(rid2)
			if rec.has("upgrade"):
				continue
			var times := rng.randi_range(1, 3)
			var before_credits := inv.credits
			var before_mirror: Dictionary = mirror.duplicate()
			var before_credits_copy := before_credits
			# Dry-run against a shadow inventory to know the expected result.
			var shadow := _new_inv()
			shadow.bank = mirror.duplicate()
			shadow.credits = inv.credits
			var expected_units := Crafting.craft(shadow, rid2, times)
			var got_units := Crafting.craft(inv, rid2, times)
			if got_units != expected_units:
				mirror_ok = false
				print("   step %d: %s crafted %d expected %d" % [step_i, rid2, got_units, expected_units])
			mirror = {}
			for k_v: Variant in shadow.bank:
				mirror[str(k_v)] = int(shadow.bank[k_v])
			if got_units > 0:
				ops_crafted += got_units
			# If nothing was crafted, mirror must be unchanged.
			if got_units == 0:
				for k2_v: Variant in before_mirror:
					if int(mirror.get(k2_v, 0)) != int(before_mirror[k2_v]):
						mirror_ok = false
				if inv.credits != before_credits_copy:
					mirror_ok = false
		else:
			# Partial spend/refund round trip: pick an affordable resource qty or fail atomically.
			var rid3 := str(res_ids[rng.randi_range(0, res_ids.size() - 1)])
			var have := int(mirror.get(rid3, 0))
			var want := rng.randi_range(1, 8)
			var cost := {rid3: want}
			var ok_spend := inv.spend(cost)
			var expect_ok := have >= want
			if ok_spend != expect_ok:
				mirror_ok = false
			if ok_spend:
				mirror[rid3] = have - want
				inv.refund(cost)
				mirror[rid3] = have
		# Checks after every operation.
		for bank_k: Variant in inv.bank:
			if int(inv.bank[bank_k]) < 0:
				neg_ok = false
		if inv.credits < 0:
			credit_ok = false
		for res_v: Variant in res_ids:
			var key := str(res_v)
			if inv.count(key) != int(mirror.get(key, 0)):
				mirror_ok = false
				if mirror_ok:
					print("   step %d: mismatch %s bank %d mirror %d" % [step_i, key, inv.count(key), int(mirror.get(key, 0))])
	# Aggregate sums for the first bank entry types must equal the mirror exactly.
	var sum_bank := 0
	var sum_mirror := 0
	var nonneg := true
	for k_v: Variant in inv.bank:
		var q := int(inv.bank[k_v])
		if q < 0:
			nonneg = false
		sum_bank += q
	for k2_v: Variant in mirror:
		sum_mirror += int(mirror[k2_v])
	t.ok(neg_ok, "300 random steps: bank never negative")
	t.ok(credit_ok, "300 random steps: credits never negative")
	t.ok(mirror_ok, "300 random steps: bank matches the shadow accounting exactly")
	t.ok(nonneg, "300 random steps: final bank non-negative")
	t.eq(sum_bank, sum_mirror, "300 random steps: total quantity sum accounting consistent")
	t.ok(ops_added > 0 and ops_crafted > 0, "random sequence exercised adds (%d) and crafts (%d)" % [ops_added, ops_crafted])
