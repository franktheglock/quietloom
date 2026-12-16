class_name Descriptions
extends RefCounted
## Deterministic, id-seeded lore text for discoveries. All fragments and sentence templates live
## in data/lore.json (DB table "lore"); every kind has its own templates so no two kinds reuse a
## sentence. Descriptions are 1-3 sentences; facts are 2-4 plain lines such as
## "Gravity: 1.2 g" or "Behaviour: skittish, nocturnal".

const FALLBACK_REWARD := 50

static var _lore_cache: Dictionary = {}
static var _lore_ready: bool = false

# --- lore access ------------------------------------------------------------------------------

static func lore() -> Dictionary:
	if not _lore_ready:
		_lore_ready = true
		var t: Variant = DB.table("lore")
		if t is Dictionary and not (t as Dictionary).is_empty():
			_lore_cache = t as Dictionary
		else:
			_lore_cache = _minimal_lore()
	return _lore_cache

static func reload_lore() -> void:
	_lore_ready = false
	_lore_cache = {}

static func _minimal_lore() -> Dictionary:
	return {
		"species_prefixes": ["Vesper", "Thal", "Oren", "Kesta", "Luma", "Sable", "Quel", "Gloam"],
		"flora_kind_words": {},
		"creature_kind_words": {},
		"biome_words": {},
		"star_classes": {"G": "G-type yellow dwarf", "K": "K-type orange dwarf", "M": "M-type red dwarf"},
		"star_colours": {"G": "warm yellow", "K": "soft orange", "M": "dull red"},
		"star_temperatures": {"G": 5800, "K": 4300, "M": 3100},
		"anomaly_class": {"lens": "gravitational lens", "quiet_pocket": "quiet pocket", "cradle": "Lanternkeeper cradle", "signal": "repeating beacon signal"},
		"anomaly_fragments": {},
		"poi_hides": {},
		"wreck_cargo": ["sealed fuel cells and a crate of copper wire"],
		"ruin_inscriptions": ["WE KEPT THE LIGHTS"],
		"behaviour": {"passive": ["placid, grazing"], "skittish": ["skittish, nocturnal"], "defensive": ["territorial"], "predator": ["stalk-and-ambush hunter"]},
		"kinds": {
			"generic": {
				"fragments": ["an unusual reading with no ready explanation"],
				"openers": ["{name} is {frag}."],
				"closers": ["Further study is recommended."]
			}
		}
	}

# --- randomness -------------------------------------------------------------------------------

static func _rng_for(kind: String, id: String, salt: int) -> RandomNumberGenerator:
	var rng := RandomNumberGenerator.new()
	var h: int = (kind + "|" + id + "|" + str(salt)).hash()
	rng.seed = (h & 0x7fffffff) * 2654435761 + salt * 40503 + 17
	return rng

static func _pick(arr: Array, rng: RandomNumberGenerator, fallback: String = "") -> String:
	if arr.is_empty():
		return fallback
	return str(arr[rng.randi_range(0, arr.size() - 1)])

# --- descriptions -----------------------------------------------------------------------------

## Vivid 1-3 sentence description for a discovery, deterministic from its id.
static func describe(kind: String, id: String, base_name: String, meta: Dictionary = {}) -> String:
	var l := lore()
	var kinds: Dictionary = l.get("kinds", {})
	var kdef: Dictionary = kinds.get(kind, kinds.get("generic", {}))
	var rng := _rng_for(kind, id, 1)
	var name_s := base_name.strip_edges()
	if name_s == "":
		name_s = kind.capitalize()
	var biome := str(meta.get("biome", ""))
	var biome_name := str(meta.get("biome_name", ""))
	if biome_name == "" and biome != "":
		biome_name = Galaxy.biome_display(biome)
	var biome_l := (biome_name if biome_name != "" else "temperate").to_lower()
	if biome_l.ends_with(" world"):
		biome_l = biome_l.substr(0, biome_l.length() - 6)
	while biome_l.ends_with(" world"):
		biome_l = biome_l.substr(0, biome_l.length() - 6)
	var biome_words: Dictionary = l.get("biome_words", {})
	var biome_word := str(biome_words.get(biome, biome_l + " terrain"))
	var planet_name := str(meta.get("planet", meta.get("where", "a nameless world")))
	# Fragments.
	var frags: Array = kdef.get("fragments", [])
	if kind == "anomaly":
		var ak := str(meta.get("anomaly_kind", ""))
		var af: Dictionary = l.get("anomaly_fragments", {})
		if af.has(ak) and af[ak] is Array and not (af[ak] as Array).is_empty():
			frags = af[ak]
	var frag := _pick(frags, rng, "it defies easy description")
	# Kind-specific pieces.
	var star_type := str(meta.get("star_type", "G"))
	var star_classes: Dictionary = l.get("star_classes", {})
	var star_class := str(meta.get("star_class", star_classes.get(star_type, star_type + "-type star")))
	var temp := int(meta.get("temperature", l.get("star_temperatures", {}).get(star_type, 5000)))
	var anomaly_kind := str(meta.get("anomaly_kind", ""))
	var anomaly_class := str(l.get("anomaly_class", {}).get(anomaly_kind, anomaly_kind.replace("_", " ") if anomaly_kind != "" else "anomaly"))
	var temperament := str(meta.get("temperament", "passive"))
	var behaviour_entries: Dictionary = l.get("behaviour", {})
	var behaviour := str(meta.get("behaviour", _pick(behaviour_entries.get(temperament, ["quiet, wary"]), rng, "quiet, wary")))
	var faction := str(meta.get("faction_name", meta.get("faction", "Independent")))
	if faction == "none" or faction == "":
		faction = "Unclaimed"
	var ctx := {
		"name": name_s,
		"system": str(meta.get("where", meta.get("system", "this system"))),
		"biome": biome_l,
		"biome_word": biome_word,
		"planet": planet_name,
		"class": str(meta.get("class", meta.get("ship_class", "civilian"))),
		"frag": frag,
		"anomaly": anomaly_class,
		"anomaly_frag": frag,
		"star_class": star_class,
		"star_frag": frag,
		"temp": str(temp),
		"faction": faction,
		"behaviour": behaviour,
		"threat": str(meta.get("threat", "moderate")),
		"hull": str(int(meta.get("hull_pct", 100))),
		"word": str(meta.get("word", ""))
	}
	var openers: Array = kdef.get("openers", [])
	var closers: Array = kdef.get("closers", [])
	var text := _fill(_pick(openers, rng, "{name} is {frag}."), ctx)
	if not closers.is_empty() and rng.randf() < 0.72:
		text += " " + _fill(_pick(closers, rng, ""), ctx)
	text = text.strip_edges()
	if text == "":
		text = "%s is a %s discovery." % [name_s, kind]
	return text

static func _fill(template: String, ctx: Dictionary) -> String:
	var out := template
	var keys: Array = ctx.keys()
	# Several passes so nested placeholders inside fragment values ({frag} -> "{biome_word}")
	# resolve regardless of dictionary order.
	for _pass in 3:
		var changed := false
		for k_v: Variant in keys:
			var key := str(k_v)
			var needle := "{" + key + "}"
			if out.find(needle) >= 0:
				out = out.replace(needle, str(ctx[k_v]))
				changed = true
		if not changed:
			break
	return out

# --- facts ------------------------------------------------------------------------------------

## 2-4 plain fact lines for a discovery, deterministic from its id.
static func facts(kind: String, id: String, meta: Dictionary = {}) -> Array[String]:
	var rng := _rng_for(kind, id, 2)
	var out: Array[String] = []
	match kind:
		"planet", "moon":
			var atmo := str(meta.get("atmosphere", ""))
			if atmo == "":
				atmo = str(["thin, breathable", "dense, unbreathable", "trace, sealed suit advised", "corrosive, unbreathable"][rng.randi_range(0, 3)])
			out.append("Atmosphere: " + atmo)
			var g := float(meta.get("gravity", 0.0))
			if g <= 0.0:
				g = snappedf(rng.randf_range(0.55, 1.65), 0.01)
			out.append("Gravity: %.2f g" % g)
			var weather: Array = meta.get("weather", [])
			if weather is Array and not (weather as Array).is_empty():
				out.append("Weather: " + _join_names(weather, 2))
			else:
				out.append("Weather: " + str(["clear skies", "acid rain", "electrical storms", "drifting spores"][rng.randi_range(0, 3)]))
			if bool(meta.get("life", false)):
				out.append("Life: present")
			else:
				out.append("Life: none detected")
			var res: Array = meta.get("resources", [])
			if res is Array and not (res as Array).is_empty():
				out.append("Resources: " + _join_names(res, 3))
		"star":
			var st := str(meta.get("star_type", "G"))
			var classes: Dictionary = lore().get("star_classes", {})
			var cols: Dictionary = lore().get("star_colours", {})
			var temps: Dictionary = lore().get("star_temperatures", {})
			out.append("Class: " + str(meta.get("star_class", classes.get(st, st + "-type star"))))
			out.append("Colour: " + str(meta.get("colour", cols.get(st, "pale"))))
			out.append("Temperature: ~%s K" % _thousands(int(meta.get("temperature", temps.get(st, 5000)))))
			var tw := str(meta.get("twist", ""))
			if tw == "quiet":
				out.append("Anomaly: the star's light is dimmed by a Quiet pocket")
			elif tw == "lighthouse":
				out.append("Anomaly: a Lanternkeeper lighthouse signal")
		"station":
			out.append("Faction: " + str(meta.get("faction_name", "Unclaimed")))
			var svc: Array = meta.get("services", [])
			out.append("Services: " + (_join_names(svc, 4) if svc is Array and not svc.is_empty() else "docking only"))
			out.append("Economy: " + str(meta.get("economy_name", meta.get("economy", "frontier"))).capitalize())
		"wreck":
			out.append("Class: " + str(meta.get("class", "derelict freighter")))
			var hull := float(meta.get("hull_pct", -1.0))
			if hull < 0.0:
				hull = float(rng.randi_range(18, 64))
			out.append("Hull integrity: %d%%" % roundi(hull))
			out.append("Cargo hint: " + str(meta.get("cargo_hint", _pick(lore().get("wreck_cargo", []), rng, "scattered scrap"))))
			if meta.has("tier"):
				out.append("Salvage tier: %d" % int(meta.get("tier", 1)))
		"anomaly":
			var ak := str(meta.get("anomaly_kind", "signal"))
			var classes2: Dictionary = lore().get("anomaly_class", {})
			out.append("Classification: " + str(classes2.get(ak, ak.replace("_", " "))))
			var rad := float(meta.get("radius", 0.0))
			if rad > 0.0:
				out.append("Radius: %d px" % roundi(rad))
			else:
				out.append("Radius: %d px" % rng.randi_range(600, 1600))
			out.append("Behaviour: " + _pick(meta.get("facts_extra", []), rng, str(["bends sensor returns", "echoes scans back", "resists long-range study", "shifts when unobserved"][rng.randi_range(0, 3)])))
			if ak == "lens":
				out.append("Hazard: gravity shear pulls hulls inward")
			elif ak == "quiet_pocket":
				out.append("Hazard: communications and light dim inside")
			elif ak == "cradle":
				out.append("Origin: Lanternkeeper manufacture")
			elif ak == "signal":
				out.append("Pattern: repeating prime-count pulse")
		"ship":
			out.append("Class: " + str(meta.get("ship_class", meta.get("class", "civilian craft"))))
			out.append("Faction: " + str(meta.get("faction_name", "Independent")))
			out.append("Threat: " + str(meta.get("threat", "moderate")))
			if meta.has("hull_pct"):
				out.append("Hull: %d%%" % int(meta.get("hull_pct", 100)))
		"asteroid":
			var hints: Array = meta.get("ore_hints", [])
			out.append("Contents: " + (_join_names(hints, 4) if hints is Array and not hints.is_empty() else "iron, silicate, trace ice"))
			var fr := float(meta.get("field_radius", 0.0))
			if fr > 0.0:
				out.append("Field radius: %d px" % roundi(fr))
			out.append("Mining note: " + str(["loose ore in the outer rocks", "richest veins near the centre", "dense core, careful of collisions", "ice-rich shards on the rim"][rng.randi_range(0, 3)]))
		"flora":
			out.append("Habitat: " + _biome_place(meta, rng))
			out.append("Form: " + str(meta.get("form", _pick(["leafy fronds", "fleshy blooms", "hardy stalks", "spore-bearing caps", "crystalline petals"], rng))))
			out.append("Uses: " + str(meta.get("uses", _pick(["biomass and simple medicines", "tonics and dyes", "food paste, if you are brave", "fiber and mild sedatives"], rng))))
			if meta.has("value"):
				out.append("Value: %d credits" % int(meta.get("value")))
		"creature":
			var temp := str(meta.get("temperament", "passive"))
			var beh: Dictionary = lore().get("behaviour", {})
			out.append("Behaviour: " + str(meta.get("behaviour", _pick(beh.get(temp, ["watchful"]), rng, "watchful"))))
			out.append("Temperament: " + temp)
			if meta.has("size_cm"):
				out.append("Size: %d cm at the shoulder" % int(meta.get("size_cm")))
			if meta.has("value"):
				out.append("Value: %d credits" % int(meta.get("value")))
		"mineral":
			var ore_name := str(meta.get("ore_name", meta.get("ore", "ore")))
			out.append("Composition: " + ore_name + (", trace silicates" if rng.randf() < 0.5 else ", crystalline inclusions"))
			var hard := int(meta.get("hardness", 0))
			if hard <= 0:
				hard = rng.randi_range(1, 5)
			out.append("Hardness: %d (drill rating)" % hard)
			out.append("Context: " + _biome_place(meta, rng))
			if meta.has("value"):
				out.append("Value: %d credits" % int(meta.get("value")))
		"poi":
			var pk := str(meta.get("poi_kind", "ruins"))
			out.append("Site: " + pk.capitalize())
			out.append("Region: " + _biome_place(meta, rng))
			var hides: Dictionary = lore().get("poi_hides", {})
			out.append("Hides: " + str(meta.get("hides", hides.get(pk, "something worth a closer look"))))
			if pk == "ruins":
				var ins: Array = lore().get("ruin_inscriptions", [])
				if not ins.is_empty():
					out.append("Inscription: \"" + str(ins[rng.randi_range(0, ins.size() - 1)]) + "\"")
		"species":
			out.append("Language: " + str(meta.get("language_name", "Unknown")))
			out.append("Biome affinity: " + _join_names(meta.get("biome_affinity", []), 3))
			out.append("Traits: " + _join_names(meta.get("traits", []), 4))
		_:
			out.append("Kind: " + kind.capitalize())
			out.append("Logged from: " + str(meta.get("where", meta.get("system", "unknown space"))))
			if meta.has("value"):
				out.append("Value: %d credits" % int(meta.get("value")))
	# Optional value line for planets / moons / stations too (only when there is room).
	if meta.has("value") and out.size() < 4 and kind in ["planet", "moon", "station"]:
		out.append("Value: %d credits" % int(meta.get("value")))
	# Keep 2..4 lines.
	while out.size() > 4:
		out.remove_at(out.size() - 1)
	if out.size() < 2:
		out.append("Recorded by the survey log")
	if out.size() < 2:
		out.append("Value: %d credits" % FALLBACK_REWARD)
	var cleaned: Array[String] = []
	for line_v: Variant in out:
		var line := str(line_v).strip_edges()
		if line != "" and not cleaned.has(line):
			cleaned.append(line)
	while cleaned.size() < 2:
		cleaned.append("Logged at %s" % ("first scan" if cleaned.is_empty() else "survey time"))
	return cleaned

static func _biome_place(meta: Dictionary, rng: RandomNumberGenerator) -> String:
	var biome := str(meta.get("biome", ""))
	var bname := ""
	if biome != "":
		bname = Galaxy.biome_display(biome).replace(" World", "").to_lower()
	if bname == "":
		bname = str(["temperate lowlands", "wind-scoured plains", "rocky highlands", "damp hollows"][rng.randi_range(0, 3)])
	var planet_name := str(meta.get("planet", ""))
	if planet_name != "":
		return "%s on %s" % [bname, planet_name]
	return bname

static func _join_names(arr: Variant, limit: int) -> String:
	if not (arr is Array):
		return str(arr)
	var list: Array = arr
	var parts: Array[String] = []
	for i in mini(limit, list.size()):
		var s := str(list[i]).strip_edges()
		if s != "":
			parts.append(s.capitalize() if s == s.to_lower() else s)
	if parts.is_empty():
		return "none"
	return ", ".join(parts)

static func _thousands(n: int) -> String:
	var s := str(maxi(n, 0))
	var out := ""
	while s.length() > 3:
		out = "," + s.substr(s.length() - 3) + out
		s = s.substr(0, s.length() - 3)
	return s + out

# --- names ------------------------------------------------------------------------------------

## Consistent generated species name for a planet + species kind: "<Prefix> <KindWord>", e.g.
## "Vesper Thornlily". Seeded by (planet seed, family, kind id) so every instance of the same
## species on the same planet gets the same name.
static func species_name(planet_seed: int, family: String, kind_id: String, fallback: String = "") -> String:
	var l := lore()
	var words_key := "flora_kind_words" if family == "flora" else "creature_kind_words"
	var words: Dictionary = l.get(words_key, {})
	var list: Array = words.get(kind_id, []) if words.get(kind_id, []) is Array else []
	var word := ""
	if not list.is_empty():
		var wi: int = TerrainGen.hash_int(planet_seed, (family + ":word:" + kind_id).hash(), 0x571) % list.size()
		if wi < 0:
			wi = -wi
		word = str(list[wi])
	else:
		word = fallback.strip_edges() if fallback.strip_edges() != "" else kind_id.capitalize()
	var prefixes: Array = l.get("species_prefixes", ["Vesper"])
	if prefixes.is_empty():
		prefixes = ["Vesper"]
	var pi: int = TerrainGen.hash_int(planet_seed, (family + ":prefix:" + kind_id).hash(), 0x9E3) % prefixes.size()
	if pi < 0:
		pi = -pi
	return "%s %s" % [str(prefixes[pi]), word]

## Star class phrase ("G-type yellow dwarf") for a star type, from lore.json.
static func star_class(star_type: String) -> String:
	var classes: Dictionary = lore().get("star_classes", {})
	return str(classes.get(star_type, star_type.capitalize() + "-type star"))

## One-line deep scan summary of a star (used by the fallback overview target and descriptions).
static func deep_scan_star(system_name: String, star_type: String) -> String:
	return "Deep scan of %s star: %s" % [system_name, star_class(star_type)]
