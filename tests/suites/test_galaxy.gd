extends RefCounted
## Galaxy generation and system-details tests: 300 seeds of 500 systems each, determinism, timing
## (< 60 ms per galaxy), ranges, names, factions, economy/danger fields, home system guarantees,
## system_details determinism/validity (biomes, orbits, moons, stations, asteroid fields, wrecks,
## anomalies) and the home spawn/arrival points.

const SEED_COUNT := 300
const GALAXY_SEED := 20261215
const STAR_TYPES: Array[String] = ["O", "B", "A", "F", "G", "K", "M", "neutron", "pulsar", "red_giant"]
const FACTIONS: Array[String] = ["meridian", "rust", "vael", "korrun", "swarm", "none"]
const DESIGNS: Array[String] = ["meridian", "rust", "vael", "korrun", "independent"]
const SERVICES: Array[String] = ["market", "missions", "shipyard", "hangar", "crew", "bar"]
const ANOMALY_KINDS: Array[String] = ["lens", "quiet_pocket", "cradle", "signal"]
const TWISTS: Array[String] = ["anomaly_rich", "quiet", "wreck_field", "lighthouse", ""]

var _worst_us := 0
var _details_worst_us := 0

func run(t: TestCtx) -> void:
	print("   -- galaxy generation (300 seeds x 500 systems) --")
	# Warm-up (class loading / first allocations are not counted).
	var warm := Galaxy.generate(GALAXY_SEED)
	t.eq(warm.systems.size(), Galaxy.SYSTEM_COUNT, "galaxy has 500 systems")

	var seeds: Array[int] = [GALAXY_SEED, -987654321012, 424242]
	var srng := RandomNumberGenerator.new()
	srng.seed = 0x6A1A5877
	while seeds.size() < SEED_COUNT:
		var hi := srng.randi()
		var lo := srng.randi()
		seeds.append(((hi & 0xffffffff) << 32) | (lo & 0xffffffff))

	var total_us := 0
	_worst_us = 0
	var all_ok_counts := true
	var all_ok_names := true
	var all_ok_stars := true
	var all_ok_factions := true
	var all_ok_pos := true
	var all_ok_fields := true
	var all_deterministic := true
	var worst_detail := ""
	var worst_name_uniq := 1.0

	for si in seeds.size():
		var sd: int = seeds[si]
		var t0 := Time.get_ticks_usec()
		var g1 := Galaxy.generate(sd)
		var us := Time.get_ticks_usec() - t0
		total_us += us
		if us > _worst_us:
			_worst_us = us
		if g1.systems.size() != Galaxy.SYSTEM_COUNT:
			all_ok_counts = false
			worst_detail = "seed %d count %d" % [sd, g1.systems.size()]
		# Determinism: a second generation from the same seed must be identical.
		if si < 30 or si % 10 == 0:
			var g2 := Galaxy.generate(sd)
			if g1.systems != g2.systems or g1.seed_value != g2.seed_value or g1.quiet_center != g2.quiet_center:
				all_deterministic = false
				worst_detail = "seed %d not deterministic" % sd
		# Field checks.
		var used_names: Dictionary = {}
		for i in g1.systems.size():
			var s: Dictionary = g1.systems[i]
			if int(s.get("id", -1)) != i:
				all_ok_counts = false
			var nm := str(s.get("name", ""))
			if nm == "":
				all_ok_names = false
			used_names[nm.to_lower()] = true
			if not STAR_TYPES.has(str(s.get("star_type", ""))):
				all_ok_stars = false
			if not FACTIONS.has(str(s.get("faction", ""))):
				all_ok_factions = false
			if not TWISTS.has(str(s.get("twist", "?"))):
				all_ok_fields = false
			var pos: Vector2 = s.get("pos", Vector2(1e9, 1e9))
			if pos.length() > Galaxy.DISC_RADIUS + 0.01:
				all_ok_pos = false
			var sc: Array = s.get("star_color", [])
			if sc.size() != 3:
				all_ok_fields = false
			var dg := float(s.get("danger", -1.0))
			if dg < 0.0 or dg > 1.0:
				all_ok_fields = false
			var pc := int(s.get("planet_count", -1))
			if pc < 0 or pc > 6:
				all_ok_fields = false
			var wc := int(s.get("warp_fuel_cost", 0))
			if wc != 1 and wc != 2:
				all_ok_fields = false
			if not (s.get("has_station", null) is bool):
				all_ok_fields = false
			var seed_v: Variant = s.get("seed", null)
			if not (seed_v is int):
				all_ok_fields = false
		var uniq := float(used_names.size()) / float(maxi(g1.systems.size(), 1))
		worst_name_uniq = minf(worst_name_uniq, uniq)

	var avg_ms := float(total_us) / float(seeds.size()) / 1000.0
	var worst_ms := float(_worst_us) / 1000.0
	print("   galaxy generation: 300 seeds, avg %.2f ms, worst %.2f ms, name uniqueness min %.3f" % [avg_ms, worst_ms, worst_name_uniq])
	t.ok(worst_ms < 60.0, "every galaxy generation < 60 ms (worst %.2f ms)" % worst_ms)
	t.ok(all_ok_counts, "500 systems, sequential ids " + worst_detail)
	t.ok(all_ok_names and worst_name_uniq >= 0.97, "names non-empty and mostly unique (min ratio %.3f)" % worst_name_uniq)
	t.ok(all_ok_stars, "all star types valid")
	t.ok(all_ok_factions, "all factions valid")
	t.ok(all_ok_pos, "all positions within the disc radius")
	t.ok(all_ok_fields, "danger / planet_count / warp_fuel_cost / star_color / twist / seed fields valid")
	t.ok(all_deterministic, "same seed generates identical systems " + worst_detail)

	# --- a few specific galaxy facts ---------------------------------------------------------
	var g := Galaxy.generate(GALAXY_SEED)
	t.eq(g.seed_value, GALAXY_SEED, "seed_value stored")
	t.eq(Galaxy.home_id(g), 0, "home_id is system 0")
	var sum := g.summary()
	t.eq(int(sum.get("total", -1)), 500, "summary total")
	var st_counts: Dictionary = sum.get("star_types", {})
	var fa_counts: Dictionary = sum.get("factions", {})
	var st_total := 0
	for k: Variant in st_counts:
		st_total += int(st_counts[k])
	var fa_total := 0
	for k2: Variant in fa_counts:
		fa_total += int(fa_counts[k2])
	t.eq(st_total, 500, "summary star type counts sum to 500")
	t.eq(fa_total, 500, "summary faction counts sum to 500")
	t.ok(int(fa_counts.get("meridian", 0)) > int(fa_counts.get("vael", 0)), "Meridian is the dominant core faction")
	t.ok(int(fa_counts.get("rust", 0)) + int(fa_counts.get("none", 0)) > 20, "rim has pirate / unclaimed systems")
	t.ok(st_counts.size() >= 8, "at least 8 star types appear in the galaxy")

	# --- range / distance / names / nearest ---------------------------------------------------
	var home := g.system(Galaxy.HOME_ID)
	t.eq(float(home.get("danger", 1.0)), 0.0, "home system is safe (danger 0)")
	t.eq(str(home.get("faction", "")), "meridian", "home system is Meridian")
	t.eq(str(home.get("economy", "")), "core", "home economy is core")
	t.eq(bool(home.get("has_station", false)), true, "home has a station")
	t.eq(int(home.get("warp_fuel_cost", 0)), 1, "home warp fuel cost is 1")

	var near1 := g.within_range(0, 1)
	var near2 := g.within_range(0, 2)
	t.ok(near1.size() > 0, "range 1 reaches some systems from home (got %d)" % near1.size())
	t.ok(near2.size() > near1.size(), "range 2 reaches farther than range 1")
	t.ok(not near1.has(0), "within_range excludes the origin system")
	t.eq(g.within_range(0, 0).size(), 0, "range 0 reaches nothing")
	var check_ok := true
	var sym_ok := true
	var sorted_ok := true
	var prev_d := -1.0
	var brute1 := 0
	var brute2 := 0
	for i in g.systems.size():
		if i == 0:
			continue
		var d := g.distance_ly(0, i)
		if d <= 28.0 + 0.0001:
			brute1 += 1
		if d <= 56.0 + 0.0001:
			brute2 += 1
	t.eq(near1.size(), brute1, "range 1 list matches the 28 ly distance rule")
	t.eq(near2.size(), brute2, "range 2 list matches the 56 ly distance rule")
	for id: int in near1:
		var d2 := g.distance_ly(0, id)
		if d2 > 28.0 + 0.0001:
			check_ok = false
		if d2 < prev_d:
			sorted_ok = false
		prev_d = d2
		if not g.within_range(id, 1).has(0):
			sym_ok = false
	t.ok(check_ok, "range 1 distances all within 28 ly")
	t.ok(sorted_ok, "within_range sorted by distance")
	t.ok(sym_ok, "within_range is symmetric")
	var sym2_ok := true
	for id2: int in near2:
		if not g.within_range(id2, 2).has(0):
			sym2_ok = false
	t.ok(sym2_ok, "range 2 symmetry")

	# distance_ly agrees with positions.
	var dist_ok := true
	for i in 20:
		var a := (i * 37) % g.systems.size()
		var b := (i * 91 + 13) % g.systems.size()
		var want: float = (g.systems[a]["pos"] as Vector2).distance_to(g.systems[b]["pos"] as Vector2)
		if absf(g.distance_ly(a, b) - want) > 0.0001:
			dist_ok = false
	t.ok(dist_ok, "distance_ly matches system positions")

	# fuel cost: 1 or 2, 2 for long jumps.
	var cost_ok := true
	for i in g.systems.size():
		if i == 0:
			continue
		var d3 := g.distance_ly(0, i)
		var c := g.fuel_cost(0, i)
		if c < 1 or c > 2:
			cost_ok = false
		if d3 > 22.0 + 0.0001 and c < 2:
			cost_ok = false
	t.ok(cost_ok, "fuel cost is 1 or 2 and 2 for jumps over 22 ly")
	var long_target := -1
	for i in 30:
		if g.distance_ly(0, i) > 22.0:
			long_target = i
			break
	t.ok(long_target >= 0, "found a long-jump target for cost checks")

	# nearest_id.
	var near_ok := true
	for i in g.systems.size():
		if i % 17 != 0:
			continue
		if g.nearest_id(g.systems[i]["pos"] as Vector2) != i:
			near_ok = false
	if g.nearest_id(Vector2(0.0, 0.0)) < 0:
		near_ok = false
	t.ok(near_ok, "nearest_id finds the closest system")

	# find_by_name.
	var nm0 := str(g.system(7)["name"])
	t.eq(g.find_by_name(nm0), 7, "find_by_name exact match")
	t.eq(g.find_by_name(nm0.to_lower()), 7, "find_by_name is case-insensitive")
	# A prefix shared by several systems is ambiguous; find a 3-char prefix that is unique in
	# this galaxy and check it resolves to its own system.
	var uniq_prefix := ""
	var uniq_id := -1
	for si: int in g.systems.size():
		var pre := str(g.system(si)["name"]).substr(0, 3)
		if g.find_by_name(pre) == si:
			uniq_prefix = pre
			uniq_id = si
			break
	t.ok(uniq_prefix != "" and g.find_by_name(uniq_prefix) == uniq_id, "find_by_name accepts a unique prefix")
	t.eq(g.find_by_name("zzzz-not-a-system"), -1, "find_by_name returns -1 for unknown names")

	# catalogue-style designations exist for deep space.
	var catalogue := 0
	for s2: Dictionary in g.systems:
		if str(s2["name"]).find("-") >= 0:
			catalogue += 1
	t.ok(catalogue > 5, "some deep-space systems use X-### catalogue designations (got %d)" % catalogue)

	# --- system_details ----------------------------------------------------------------------
	var biomes_tab: Variant = DB.table("biomes")
	var has_biomes := biomes_tab is Dictionary and not (biomes_tab as Dictionary).is_empty()
	if not has_biomes:
		print("   (data/biomes.json not present yet: skipping biome-id membership check)")
	var economies_tab: Variant = DB.table("economies")
	t.ok(economies_tab is Dictionary and (economies_tab as Dictionary).size() >= 8, "data/economies.json loaded with multiple economy types")
	var detail_count := 0
	var d_ok := true
	var d_err := ""
	var biome_ok := true
	var station_ok := true
	var fields_near_ok := true
	var moons_ok := true
	var details_deterministic := true
	var details_ok_count := true
	_details_worst_us = 0
	for si2 in 200:
		var sid := (si2 * 13 + 3) % 500
		if si2 == 0:
			sid = 0
		var t0d := Time.get_ticks_usec()
		var det: Dictionary = g.system_details(sid)
		var dus := Time.get_ticks_usec() - t0d
		if dus > _details_worst_us:
			_details_worst_us = dus
		detail_count += 1
		var sys := g.system(sid)
		var planets: Array = det.get("planets", [])
		if planets.size() != int(sys.get("planet_count", -1)):
			details_ok_count = false
			d_err = "sid %d planet count" % sid
		var prev_orbit := 0.0
		for pi in planets.size():
			var p: Dictionary = planets[pi]
			var orb := float(p.get("orbit", 0.0))
			if orb <= prev_orbit or orb < 44000.0 or orb > 48000.0 + 6.0 * 36000.0 + 4000.0:
				d_ok = false
				d_err = "sid %d orbit %.1f" % [sid, orb]
			prev_orbit = orb
			var r := float(p.get("radius", 0.0))
			if r < 9000.0 or r > 18000.0:
				d_ok = false
				d_err = "sid %d radius %.1f" % [sid, r]
			var grav := float(p.get("gravity", 0.0))
			if grav < 0.6 - 0.001 or grav > 1.6 + 0.001:
				d_ok = false
				d_err = "sid %d gravity %.3f" % [sid, grav]
			var per := float(p.get("orbit_period", 0.0))
			if per < 280.0 or per > 840.0:
				d_ok = false
				d_err = "sid %d period %.1f" % [sid, per]
			if str(p.get("name", "")) == "" or str(p.get("description", "")) == "":
				d_ok = false
				d_err = "sid %d missing name/description" % sid
			if not bool(p.get("is_landable", false)):
				d_ok = false
				d_err = "sid %d planet not landable" % sid
			if not (p.get("seed_value", null) is int):
				d_ok = false
				d_err = "sid %d seed not int" % sid
			var bid := str(p.get("biome", ""))
			if not Galaxy.BIOME_IDS.has(bid):
				biome_ok = false
				d_err = "sid %d bad biome %s" % [sid, bid]
			if has_biomes and not (biomes_tab as Dictionary).has(bid):
				biome_ok = false
				d_err = "sid %d biome %s missing from biomes.json" % [sid, bid]
			for m_v: Variant in (p.get("moons", []) as Array):
				var m: Dictionary = m_v
				var mr := float(m.get("radius", 0.0))
				var mo := float(m.get("orbit", 0.0))
				var mg := float(m.get("gravity", 0.0))
				if mr < 2500.0 or mr > 5000.0:
					moons_ok = false
				if mo <= r + mr or mo > 50000.0:
					moons_ok = false
				if mg < 0.25 or mg > 1.0:
					moons_ok = false
				if not Galaxy.BIOME_IDS.has(str(m.get("biome", ""))) or str(m.get("name", "")) == "":
					moons_ok = false
				if not (m.get("seed_value", null) is int):
					moons_ok = false
		var ms := float(det.get("moons_share", -1.0))
		if ms < 0.0 or ms > 1.0:
			d_ok = false
		# stations
		var stations: Array = det.get("stations", [])
		var fac_sys := str(sys.get("faction", "none"))
		if fac_sys == "none" or fac_sys == "swarm":
			if stations.size() > 1:
				station_ok = false
				d_err = "sid %d station count %d" % [sid, stations.size()]
		elif stations.size() < 1 or stations.size() > 3:
			station_ok = false
			d_err = "sid %d station count %d" % [sid, stations.size()]
		if sid == 0 and stations.size() != 2:
			station_ok = false
			d_err = "home stations %d" % stations.size()
		for s_v: Variant in stations:
			var st: Dictionary = s_v
			var off := float(st.get("offset", 0.0))
			if off < 30000.0 or off > 90000.0:
				station_ok = false
				d_err = "sid %d station offset %.0f" % [sid, off]
			if not FACTIONS.has(str(st.get("faction", ""))):
				station_ok = false
			if not DESIGNS.has(str(st.get("design", ""))):
				station_ok = false
			if str(st.get("name", "")) == "":
				station_ok = false
			if not (economies_tab as Dictionary).has(str(st.get("economy", ""))):
				station_ok = false
			var svcs: Array = st.get("services", [])
			if svcs.is_empty():
				station_ok = false
			var seen_s: Dictionary = {}
			for sv_v: Variant in svcs:
				if not SERVICES.has(str(sv_v)) or seen_s.has(str(sv_v)):
					station_ok = false
				seen_s[str(sv_v)] = true
		# asteroid fields
		var flds: Array = det.get("asteroid_fields", [])
		if flds.size() > 2:
			d_ok = false
		for f_v: Variant in flds:
			var f: Dictionary = f_v
			var c: Vector2 = f.get("center", Vector2.ZERO)
			var cl := c.length()
			if cl < 60000.0 - 0.5 or cl > 200000.0 + 0.5:
				d_ok = false
				d_err = "sid %d field radius-from-star %.0f" % [sid, cl]
			var fr := float(f.get("radius", 0.0))
			if fr < 900.0 or fr > 2600.0:
				d_ok = false
		if not flds.is_empty() and not stations.is_empty():
			var st0: Dictionary = stations[0]
			var spos := Vector2(float(st0.get("offset", 0.0)), 0.0).rotated(float(st0.get("angle", 0.0)))
			var nearest_f := INF
			for f2_v: Variant in flds:
				nearest_f = minf(nearest_f, spos.distance_to((f2_v as Dictionary).get("center", Vector2.ZERO) as Vector2))
			if nearest_f > 70000.0 + 0.5:
				fields_near_ok = false
				d_err = "sid %d nearest field %.0f from main station" % [sid, nearest_f]
		# wrecks
		var wrecks: Array = det.get("wrecks", [])
		if wrecks.size() > 2:
			d_ok = false
		for w_v: Variant in wrecks:
			var w: Dictionary = w_v
			var tier := int(w.get("tier", 0))
			if tier < 1 or tier > 3:
				d_ok = false
			if not (w.get("seed_value", null) is int):
				d_ok = false
		# anomalies
		var anomalies: Array = det.get("anomalies", [])
		if anomalies.size() > 3:
			d_ok = false
		for a_v: Variant in anomalies:
			var a: Dictionary = a_v
			if not ANOMALY_KINDS.has(str(a.get("kind", ""))):
				d_ok = false
			if str(a.get("name", "")) == "":
				d_ok = false
		var home_pt: Variant = det.get("home", null)
		var arr_pt: Variant = det.get("arrival", null)
		if not (home_pt is Vector2) or not (arr_pt is Vector2) or not (home_pt as Vector2).is_finite() or not (arr_pt as Vector2).is_finite():
			d_ok = false
			d_err = "sid %d home/arrival invalid" % sid
		# determinism (fresh galaxy object with the same seed gives identical details)
		if si2 < 12:
			var g_other := Galaxy.generate(GALAXY_SEED)
			if g_other.system_details(sid) != det:
				details_deterministic = false
			if g.system_details(sid) != det:
				details_deterministic = false
	print("   system_details: 200 systems, worst %.2f ms" % (float(_details_worst_us) / 1000.0))
	t.eq(detail_count, 200, "generated details for 200 systems")
	t.ok(d_ok, "planets orbits ordered & sized; fields/wrecks/anomalies valid " + d_err)
	t.ok(details_ok_count, "planet counts match system summaries " + d_err)
	t.ok(biome_ok, "all planet/moon biome ids valid " + d_err)
	t.ok(station_ok, "stations: 1..3 (home 2), valid offsets, designs, services, economies " + d_err)
	t.ok(fields_near_ok, "at least one asteroid field within 70,000 px of the main station " + d_err)
	t.ok(moons_ok, "moons within size/orbit/gravity margins " + d_err)
	t.ok(details_deterministic, "system_details deterministic across galaxy instances")

	# --- home system guarantees ---------------------------------------------------------------
	var hd := g.system_details(Galaxy.HOME_ID)
	var hplanets: Array = hd.get("planets", [])
	t.ok(hplanets.size() >= 1, "home has planets")
	var home_ok := false
	for p2_v: Variant in hplanets:
		var p2: Dictionary = p2_v
		var bid2 := str(p2.get("biome", ""))
		if (bid2 == "verdant" or bid2 == "desert") and bool(p2.get("is_landable", false)):
			home_ok = true
	t.ok(home_ok, "home has a landable verdant or desert planet")
	var hstations: Array = hd.get("stations", [])
	t.eq(hstations.size(), 2, "home system has 2 stations")
	var hfields: Array = hd.get("asteroid_fields", [])
	t.ok(hfields.size() >= 1 and hfields.size() <= 2, "home has 1-2 asteroid fields")
	if not hfields.is_empty():
		var hst: Dictionary = hstations[0]
		var hsp := Vector2(float(hst.get("offset", 0.0)), 0.0).rotated(float(hst.get("angle", 0.0)))
		var dmin := INF
		for f3_v: Variant in hfields:
			dmin = minf(dmin, hsp.distance_to((f3_v as Dictionary).get("center", Vector2.ZERO) as Vector2))
		t.ok(dmin <= 70000.0 + 0.5, "home asteroid field is within 70,000 px of the main station (%.0f)" % dmin)
	var harr: Vector2 = hd.get("arrival", Vector2.ZERO)
	t.approx(harr.length(), 16000.0, 1.0, "home arrival point is 16,000 px from the star")
	t.ok(harr.length() > 7200.0, "arrival is outside the star's corona")
	var hhome: Vector2 = hd.get("home", Vector2.ZERO)
	t.ok(hhome.length() > 30000.0 - 3000.0, "home spawn point is near the main station")
	var hdet := g.system_details(Galaxy.HOME_ID)
	t.eq(hdet["home"], hhome, "home spawn point is deterministic")

	# station count rule for none / swarm systems (sample all systems).
	var none_station_ok := true
	for s3: Dictionary in g.systems:
		var fac := str(s3.get("faction", ""))
		if fac == "none" or fac == "swarm":
			var d3 := g.system_details(int(s3["id"]))
			var stn: Array = d3.get("stations", [])
			if stn.size() > 1:
				none_station_ok = false
	t.ok(none_station_ok, "unclaimed / swarm systems have at most 1 station")
	print("   RESULT test_galaxy worst galaxy %.2f ms, worst details %.2f ms" % [worst_ms, float(_details_worst_us) / 1000.0])
