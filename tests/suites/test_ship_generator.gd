extends RefCounted
## ShipGenerator tests: 200 seeds per role and three tiers, validation, budget, symmetry, core,
## determinism, role features and wreck generation.

const ROLES: Array[String] = ["fighter", "gunship", "drone", "hauler", "carrier", "station"]
const TIERS: Array[int] = [1, 2, 3]
const SEEDS := 200
const BUDGET_BASE: Dictionary = {
	"fighter": 2400,
	"gunship": 4900,
	"drone": 1400,
	"hauler": 4000,
	"carrier": 10000,
	"station": 17500,
}
const BUDGET_PER_TIER: Dictionary = {
	"fighter": 200,
	"gunship": 300,
	"drone": 200,
	"hauler": 200,
	"carrier": 500,
	"station": 500,
}

func _budget(role: String, tier: int) -> int:
	return int(BUDGET_BASE[role]) + int(BUDGET_PER_TIER[role]) * tier

func _cost(d: ShipDesign) -> int:
	var total := 0
	for uid_v: Variant in d.parts.keys():
		total += DB.part_value(str((d.parts[uid_v] as Dictionary).get("def", "")))
	return total

func _defs(d: ShipDesign) -> Array[String]:
	var out: Array[String] = []
	for uid_v: Variant in d.parts.keys():
		out.append(str((d.parts[uid_v] as Dictionary).get("def", "")))
	return out

func _has(d: ShipDesign, def_id: String) -> bool:
	for uid_v: Variant in d.parts.keys():
		if str((d.parts[uid_v] as Dictionary).get("def", "")) == def_id:
			return true
	return false

func _has_any(d: ShipDesign, ids: Array) -> bool:
	for id_v: Variant in ids:
		if _has(d, str(id_v)):
			return true
	return false

func _has_cat(d: ShipDesign, cat: String) -> bool:
	for uid_v: Variant in d.parts.keys():
		var def_id := str((d.parts[uid_v] as Dictionary).get("def", ""))
		if str(DB.parts.get(def_id, {}).get("cat", "")) == cat:
			return true
	return false

func _has_weapon(d: ShipDesign) -> bool:
	for uid_v: Variant in d.parts.keys():
		var def_id := str((d.parts[uid_v] as Dictionary).get("def", ""))
		if DB.parts.get(def_id, {}).has("weapon"):
			return true
	return false

func _symmetry_ok(d: ShipDesign) -> bool:
	var cell_def: Dictionary = {}
	for uid_v: Variant in d.parts.keys():
		var p: Dictionary = d.parts[uid_v]
		var def_id := str(p.get("def", ""))
		var cell_v: Variant = p.get("cell", Vector2i.ZERO)
		var cell: Vector2i = cell_v if cell_v is Vector2i else Vector2i.ZERO
		for c: Vector2i in d.footprint(def_id, cell, int(p.get("rot", 0))):
			cell_def[c] = def_id
	if cell_def.is_empty():
		return false
	for c_v: Variant in cell_def.keys():
		var c: Vector2i = c_v
		var m := Vector2i(c.x, -c.y)
		if not cell_def.has(m):
			return false
		if str(cell_def[m]) != str(cell_def[c]):
			return false
	var b := d.bounds()
	if b.size.y <= 0:
		return false
	if b.position.y != -(b.position.y + b.size.y - 1):
		return false
	return true

func _core_ok(role: String, d: ShipDesign) -> bool:
	var want_kind := "ship"
	var want_core := "pilot"
	if role == "drone":
		want_kind = "drone"
		want_core = "drone"
	elif role == "carrier":
		want_kind = "mothership"
	elif role == "station":
		want_kind = "station"
		want_core = "station"
	if d.kind != want_kind:
		return false
	var cores := d.core_uids()
	if cores.is_empty():
		return false
	for uid: int in cores:
		var def_id := str((d.parts[uid] as Dictionary).get("def", ""))
		if str(DB.parts.get(def_id, {}).get("core", "")) == want_core:
			return true
	return false

func _features_ok(role: String, tier: int, d: ShipDesign) -> bool:
	match role:
		"fighter":
			return _has(d, "cockpit") and _has_cat(d, "propulsion") and _has_cat(d, "weapons") and _has(d, "reactor_s") and _has(d, "sensor") and _has(d, "fuel_tank") and _has(d, "armor")
		"gunship":
			return _has(d, "cockpit") and _has_cat(d, "propulsion") and _has_any(d, ["wpn_pulse", "wpn_plasma"]) and _has(d, "wpn_missile") and _has(d, "reactor_s") and _has(d, "shield_s") and _has(d, "armor")
		"drone":
			return _has(d, "drone_core") and _has_cat(d, "propulsion") and _has_cat(d, "weapons") and _has(d, "reactor_s") and d.part_count() <= 24
		"hauler":
			return _has(d, "cockpit") and _has_cat(d, "cargo") and _has_weapon(d) and _has(d, "sensor") and _has(d, "armor")
		"carrier":
			if not (_has(d, "cockpit") and _has_weapon(d) and _has_any(d, ["sensor", "sensor_l"])):
				return false
			if tier >= 2:
				return _has(d, "hangar") and _has(d, "drone_bay") and _has(d, "sensor_l")
			return true
		"station":
			return _has(d, "st_core") and _has(d, "st_dock") and _has(d, "st_market") and _has(d, "st_missions") and _has_any(d, ["st_shipyard", "st_hangar"]) and _has(d, "st_crew") and _has(d, "st_bar") and _has_any(d, ["st_solar", "st_reactor"]) and _has_any(d, ["sensor", "sensor_l"]) and _has_weapon(d)
	return false

func run(t: TestCtx) -> void:
	await t.step(1)
	_test_roles(t)
	_test_low_budgets(t)
	_test_wrecks(t)

func _test_low_budgets(t: TestCtx) -> void:
	for role: String in ["fighter", "gunship", "drone", "hauler", "carrier"]:
		for budget: int in [300, 500, 800, 1200, 1600]:
			var d := ShipGenerator.generate(role, budget, 77, 1)
			var tag := "%s b%d" % [role, budget]
			t.ok(bool(d.validate().get("ok", false)), tag + " low budget validates")
			t.ok(_cost(d) <= budget, tag + " low budget respected (%d <= %d)" % [_cost(d), budget])
			t.ok(_symmetry_ok(d), tag + " low budget symmetric")
			t.ok(_core_ok(role, d), tag + " low budget right core/kind")

func _test_roles(t: TestCtx) -> void:
	for role: String in ROLES:
		for tier: int in TIERS:
			var budget := _budget(role, tier)
			var ok_validate := 0
			var ok_budget := 0
			var ok_sym := 0
			var ok_core := 0
			var ok_tier := 0
			var ok_feat := 0
			var ok_det := 0
			var bad_example := ""
			for s in SEEDS:
				var seed_value := s * 7919 + 13
				var d := ShipGenerator.generate(role, budget, seed_value, tier)
				var v := d.validate()
				if bool(v.get("ok", false)):
					ok_validate += 1
				elif bad_example == "":
					bad_example = "validate %s" % str(v.get("errors", []))
				if _cost(d) <= budget:
					ok_budget += 1
				elif bad_example == "":
					bad_example = "budget %d > %d" % [_cost(d), budget]
				if _symmetry_ok(d):
					ok_sym += 1
				elif bad_example == "":
					bad_example = "symmetry"
				if _core_ok(role, d):
					ok_core += 1
				elif bad_example == "":
					bad_example = "core kind=%s cores=%s" % [d.kind, str(d.core_uids())]
				var tier_ok := true
				for def_id: String in _defs(d):
					var part_tier := int(DB.parts.get(def_id, {}).get("tier", 1))
					if role == "station":
						# Every st_* part is tier 3 by data design, so stations always use tier-3
						# station parts regardless of the requested tier (meta records the tier).
						if part_tier > 3:
							tier_ok = false
							break
						continue
					if part_tier > tier:
						tier_ok = false
						break
				if tier_ok:
					ok_tier += 1
				elif bad_example == "":
					bad_example = "tier"
				if _features_ok(role, tier, d):
					ok_feat += 1
				elif bad_example == "":
					bad_example = "features"
				# Determinism: the same arguments must give the exact same ship.
				if s < 40 or s == SEEDS - 1:
					var d2 := ShipGenerator.generate(role, budget, seed_value, tier)
					if d2.to_blueprint() == d.to_blueprint():
						ok_det += 1
					elif bad_example == "":
						bad_example = "determinism"
			var tag := "%s t%d b%d" % [role, tier, budget]
			t.eq(ok_validate, SEEDS, tag + " validates " + bad_example)
			t.eq(ok_budget, SEEDS, tag + " within budget")
			t.eq(ok_sym, SEEDS, tag + " symmetric left/right")
			t.eq(ok_core, SEEDS, tag + " right core and kind")
			t.eq(ok_tier, SEEDS, tag + " respects part tiers")
			t.eq(ok_feat, SEEDS, tag + " role features " + bad_example)
			t.eq(ok_det, 41, tag + " deterministic")
			t.eq(d_dummy_kind(role), ShipGenerator.generate(role, budget, 4242, tier).kind, tag + " kind stable")
			# Names and paint.
			var sample := ShipGenerator.generate(role, budget, 4242, tier)
			t.ok(sample.name != "" and sample.name.length() >= 3, tag + " gets a name")
			t.ok(sample.paint >= 0 and sample.paint <= 6, tag + " paint is a team colour index")
			t.eq(str(sample.meta.get("role", "")), role, tag + " meta role")

func d_dummy_kind(role: String) -> String:
	match role:
		"drone":
			return "drone"
		"carrier":
			return "mothership"
		"station":
			return "station"
	return "ship"

func _test_wrecks(t: TestCtx) -> void:
	for tier: int in TIERS:
		var ok_core := 0
		var ok_cargo := 0
		var ok_weapon := 0
		var ok_connected := 0
		var ok_det := 0
		var ok_derelict := 0
		var ok_size := 0
		var total := 0
		for s in 12:
			var seed_value := s * 101 + 7
			var d := ShipGenerator.generate_wreck(seed_value, tier)
			total += 1
			if d.core_uids().is_empty():
				ok_core += 1
			if _has_cat(d, "cargo"):
				ok_cargo += 1
			if _has_weapon(d):
				ok_weapon += 1
			if d.connected_groups().size() == 1:
				ok_connected += 1
			if d.part_count() >= 4 and d.part_count() < 80:
				ok_size += 1
			var d2 := ShipGenerator.generate_wreck(seed_value, tier)
			if d2.to_blueprint() == d.to_blueprint():
				ok_det += 1
			# A wreck is a derelict when spawned as a vessel.
			var v := Vessel.new()
			v.setup(d, {"team": C.TEAM_PIRATE, "derelict": true})
			if v.is_derelict and v.design != null and v.design.core_uids().is_empty():
				ok_derelict += 1
			v.free()
		t.eq(ok_core, total, "wreck t%d has no core" % tier)
		t.eq(ok_cargo, total, "wreck t%d keeps cargo bays" % tier)
		t.eq(ok_weapon, total, "wreck t%d keeps weapons" % tier)
		t.eq(ok_connected, total, "wreck t%d is one connected piece" % tier)
		t.eq(ok_size, total, "wreck t%d is a sensible size" % tier)
		t.eq(ok_det, total, "wreck t%d deterministic" % tier)
		t.eq(ok_derelict, total, "wreck t%d spawns derelict" % tier)
	# Unknown role falls back to a valid ship.
	var fallback := ShipGenerator.generate("not_a_role", 2600, 9, 1)
	t.ok(bool(fallback.validate().get("ok", false)) and fallback.kind == "ship", "unknown role falls back to a valid ship")
