extends RefCounted
## Screenshot scenario: seeds the real home system objects + ~40 familiar discoveries into the
## main Discoveries provider, advances the story a few steps so clues and the signal card have
## content, then opens the Logbook screen. Optional args after `--`:
##   --category=<id>   category to show (default all)
##   --select=<id>     record id to select (default: the first real planet)
##   --search=<text>   pre-fill the search field

func setup(root: Node) -> void:
	var tree := root.get_tree()
	await tree.process_frame
	await tree.process_frame
	var disc := root.get("discoveries") as Discoveries
	var sys := Game.system as StarSystem
	if disc == null or sys == null:
		return
	# --- real home-system bodies through the real ScanTargets builder ---
	for entry: Dictionary in sys.body_entries:
		var kind := str(entry.get("kind", "planet"))
		var id := ""
		if kind == "moon":
			id = "moon:%d:%d:%d" % [sys.sid, int(entry.get("parent_planet_id", 0)), int(entry.get("moon_id", 0))]
		else:
			id = "planet:%d:%d" % [sys.sid, int(entry.get("id", 0))]
		var center: Vector2 = entry.get("center", Vector2.ZERO)
		var cand := ScanTargets._cand(kind, id, str(entry.get("name", "Body")), center, 0.0, 0.0, str(entry.get("key", "")), entry)
		disc.register_scan(ScanTargets.build_target(cand, sys, sys.galaxy, disc))
	if sys.star != null and is_instance_valid(sys.star):
		var star_cand := ScanTargets._cand("star", "star:%d" % sys.sid, disc.system_name(sys.sid), sys.star_pos, 0.0, 0.0, "star:%d" % sys.sid, null, {"overview": false})
		disc.register_scan(ScanTargets.build_target(star_cand, sys, sys.galaxy, disc))
	for st_v: Variant in sys.station_list:
		var st := st_v as Vessel
		if st == null:
			continue
		var sc := ScanTargets._cand("station", "station:%d:%d" % [sys.sid, int(st.get_meta("station_id", 0))], str(st.get_meta("station_name", st.design.name)), Targeting.center(st), 0.0, 0.0, "station:%d" % int(st.get_meta("station_id", 0)), st)
		disc.register_scan(ScanTargets.build_target(sc, sys, sys.galaxy, disc))
	for a_v: Variant in sys.anomaly_nodes:
		var an := a_v as AsteroidFieldNode.Anomaly
		if an == null:
			continue
		var ac := ScanTargets._cand("anomaly", "anomaly:%d:%d" % [sys.sid, an.anomaly_id], an.display_name(), an.global_position, 0.0, 0.0, "anomaly:%d" % an.anomaly_id, an)
		disc.register_scan(ScanTargets.build_target(ac, sys, sys.galaxy, disc))
	for f_v: Variant in sys.fields:
		var fn := f_v as AsteroidFieldNode
		if fn == null:
			continue
		var fc := ScanTargets._cand("asteroid", "asteroid:%d:%d" % [sys.sid, fn.field_id], "%s Belt %s" % [disc.system_name(sys.sid), ScanTargets._roman(fn.field_id + 1)], fn.center, 0.0, 0.0, "asteroid:%d" % fn.field_id, fn, {"field_id": fn.field_id})
		disc.register_scan(ScanTargets.build_target(fc, sys, sys.galaxy, disc))
	# --- synthetic but plausible entries so the logbook is rich (~40+ total) ---
	var where := disc.system_name(sys.sid)
	var extra: Array[Dictionary] = [
		{"id": "flora:%d:1:bloom" % sys.sid, "kind": "flora", "base_name": "Vesper Thornlily", "meta": {"biome": "verdant", "planet": "%s II" % where}},
		{"id": "flora:%d:1:fern" % sys.sid, "kind": "flora", "base_name": "Thal Fernfrond", "meta": {"biome": "verdant", "planet": "%s II" % where}},
		{"id": "flora:%d:2:cactus" % sys.sid, "kind": "flora", "base_name": "Sable Thirstcrown", "meta": {"biome": "desert", "planet": "%s III" % where}},
		{"id": "creature:%d:1:grazer" % sys.sid, "kind": "creature", "base_name": "Rimeback Duskmane", "meta": {"biome": "verdant", "planet": "%s II" % where, "temperament": "passive"}},
		{"id": "creature:%d:1:flitter" % sys.sid, "kind": "creature", "base_name": "Lumeneye Glimmerwing", "meta": {"biome": "verdant", "planet": "%s II" % where, "temperament": "skittish"}},
		{"id": "creature:%d:2:stalker" % sys.sid, "kind": "creature", "base_name": "Gloamstep Nightstalker", "meta": {"biome": "desert", "planet": "%s III" % where, "temperament": "predator"}},
		{"id": "mineral:%d:1:ore_ferrite" % sys.sid, "kind": "mineral", "base_name": "Ferrite Vein", "meta": {"ore_name": "Ferrite Ore", "hardness": 3, "biome": "verdant", "planet": "%s II" % where}},
		{"id": "mineral:%d:1:ore_copper" % sys.sid, "kind": "mineral", "base_name": "Copper Vein", "meta": {"ore_name": "Copper Ore", "hardness": 3, "biome": "verdant", "planet": "%s II" % where}},
		{"id": "mineral:%d:2:ore_titanium" % sys.sid, "kind": "mineral", "base_name": "Titanium Vein", "meta": {"ore_name": "Titanium Ore", "hardness": 4, "biome": "desert", "planet": "%s III" % where}},
		{"id": "poi:%d:1:glyph" % sys.sid, "kind": "poi", "base_name": "Lantern Glyph", "meta": {"poi_kind": "ruins", "biome": "verdant", "planet": "%s II" % where}},
		{"id": "poi:%d:1:ruins_0" % sys.sid, "kind": "poi", "base_name": "Sunken Archive", "meta": {"poi_kind": "ruins", "biome": "verdant", "planet": "%s II" % where}},
		{"id": "poi:%d:2:monolith_1" % sys.sid, "kind": "poi", "base_name": "Humming Monolith", "meta": {"poi_kind": "monolith", "biome": "desert", "planet": "%s III" % where}},
		{"id": "ship:raider:2", "kind": "ship", "base_name": "Rust Choir Raider", "meta": {"class": "Raider", "ship_class": "Raider", "faction_name": "Rust Choir", "threat": "high - armed and hostile", "hull_pct": 76}, "where": "KX-441"},
		{"id": "ship:trader:1", "kind": "ship", "base_name": "Meridian Hauler", "meta": {"class": "Hauler", "ship_class": "Hauler", "faction_name": "Meridian Compact", "threat": "low - non-hostile", "hull_pct": 97}, "where": "Oren Reach"},
		{"id": "wreck:0:0", "kind": "wreck", "base_name": "Derelict Halo", "meta": {"class": "Derelict Halo", "tier": 2, "hull_pct": 41, "cargo_hint": "sealed fuel cells and a crate of copper wire"}, "where": "Vess Gate"},
		{"id": "wreck:0:1", "kind": "wreck", "base_name": "Derelict Lantern", "meta": {"class": "Derelict Lantern", "tier": 3, "hull_pct": 27, "cargo_hint": "a locked strongbox giving off a faint warp-fuel glow"}, "where": "Sable Deep"},
		{"id": "station:0:1", "kind": "station", "base_name": "Far Harbor Relay", "meta": {"faction_name": "Vael", "services": ["market", "barista"], "economy_name": "Research"}, "where": "Oren Reach"},
		{"id": "anomaly:0:7", "kind": "anomaly", "base_name": "The Sleeping Cradle", "meta": {"anomaly_kind": "cradle", "radius": 1050.0}, "where": "Sable Deep"},
		{"id": "anomaly:0:8", "kind": "anomaly", "base_name": "The Weeping Lens", "meta": {"anomaly_kind": "lens", "radius": 1400.0}, "where": "KX-441"},
		{"id": "anomaly:0:9", "kind": "anomaly", "base_name": "The Hush", "meta": {"anomaly_kind": "quiet_pocket", "radius": 1250.0}, "where": "DR-207"},
		{"id": "anomaly:0:10", "kind": "anomaly", "base_name": "The Last Lighthouse", "meta": {"anomaly_kind": "signal", "radius": 900.0}, "where": "DR-207"},
		{"id": "star:11", "kind": "star", "base_name": "Kessa", "meta": {"star_type": "K"}, "where": "Kessa"},
		{"id": "star:12", "kind": "star", "base_name": "Oren", "meta": {"star_type": "M"}, "where": "Oren"},
		{"id": "asteroid:0:1", "kind": "asteroid", "base_name": "%s Belt II" % where, "meta": {"ore_hints": ["Iron", "Copper", "Crystal"]}, "where": where},
		{"id": "planet:5:1", "kind": "planet", "base_name": "Kessa II", "meta": {"biome": "frozen", "gravity": 0.78, "weather": ["blizzard"], "resources": ["Water Ice", "Helium-3"], "life": false}, "where": "Kessa"},
		{"id": "planet:5:2", "kind": "planet", "base_name": "Kessa III", "meta": {"biome": "ocean", "gravity": 1.12, "weather": ["rain", "storm"], "resources": ["Biomass", "Water Ice"], "life": true}, "where": "Kessa"},
		{"id": "moon:5:2:0", "kind": "moon", "base_name": "Kessa III a", "meta": {"biome": "barren", "gravity": 0.4, "planet": "Kessa III"}, "where": "Kessa"},
		{"id": "planet:6:1", "kind": "planet", "base_name": "Oren II", "meta": {"biome": "volcanic", "gravity": 1.35, "weather": ["ashfall"], "resources": ["Sulfur", "Ferrite Ore"], "life": false}, "where": "Oren"},
	]
	var idx := 0
	for tgt: Dictionary in extra:
		var t2: Dictionary = tgt.duplicate(true)
		t2["system_id"] = sys.sid
		t2["body_id"] = "planet:%d:1" % sys.sid
		if not t2.has("where"):
			t2["where"] = where
		disc.register_scan(t2)
		idx += 1
	# Rename a couple of entries so the logbook shows player-named discoveries + a system name.
	var first_planet_id := "planet:%d:1" % sys.sid
	if disc.has_entry(first_planet_id) and not disc.entry(first_planet_id).is_empty():
		# Keep the real generated name for the first planet but mark one flora/creature renamed.
		pass
	if disc.has_entry("creature:%d:1:grazer" % sys.sid):
		disc.rename("creature:%d:1:grazer" % sys.sid, "Mossback Grazer")
	if disc.has_entry("planet:5:2"):
		disc.rename("planet:5:2", "Pearl Tide")
	# A few entries have been "seen" (scanned tick instead of the NEW badge) for variety.
	for seen_id: String in ["star:%d" % sys.sid, "planet:5:2", "flora:%d:1:bloom" % sys.sid, "ship:trader:1", "anomaly:0:0"]:
		disc.mark_seen(seen_id)
	# Advance the story three steps through real notifications (lens scan, quiet pocket, ruins).
	disc.notify("anomaly_scanned", {"kind": "lens"})
	disc.notify("system_entered", {"twist": "quiet"})
	disc.notify("poi_scanned", {"kind": "ruins"})
	# Open the logbook through the ScreenManager.
	var cat := "all"
	var sel := ""
	var search := ""
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--category="):
			cat = a.substr(11)
		elif a.begins_with("--select="):
			sel = a.substr(9)
		elif a.begins_with("--search="):
			search = a.substr(9)
	var ui := Game.ui as ScreenManager
	if ui == null:
		return
	var node := ui.open("logbook")
	await tree.process_frame
	await tree.process_frame
	var screen := node as LogbookScreen
	if screen == null:
		return
	screen.set_category(cat)
	if search != "":
		screen.set_search(search)
	if sel == "":
		for i in screen.records.size():
			var r: Dictionary = screen.records[i]
			if str(r.get("kind", "")) == "planet":
				sel = str(r.get("id", ""))
				break
	if sel != "" and not screen.select_id(sel):
		# Not in this category: pick the first row.
		if not screen.records.is_empty():
			screen.select_index(0)
	await tree.process_frame
	await tree.process_frame
