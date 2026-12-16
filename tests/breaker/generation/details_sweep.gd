extends RefCounted
## Breaker (generation): system_details sweep over 50 galaxy seeds x 500 systems.
##
##   powershell -ExecutionPolicy Bypass -File tools\test.ps1 -Suite breaker/generation/details_sweep -TimeoutSec 240
##   --n=<galaxy seeds> overrides the seed count (default 50).
##
## Checks per system: planet/moon/station/field/wreck/anomaly counts & fields, biome ids in
## biomes.json, orbit ordering & bounds, body-disc overlaps (adjacent planets, moons inside
## planets, stations inside planets, spawn point inside a body), names, station rules, twist rules,
## finite values everywhere, and determinism / cache isolation of system_details.

const GALAXY_SEED := 20261215
const DEFAULT_SEEDS := 50
const FACTIONS: Array[String] = ["meridian", "rust", "vael", "korrun", "swarm", "none"]
const DESIGNS: Array[String] = ["meridian", "rust", "vael", "korrun", "independent"]
const SERVICES: Array[String] = ["market", "missions", "shipyard", "hangar", "crew", "bar"]
const ANOMALY_KINDS: Array[String] = ["lens", "quiet_pocket", "cradle", "signal"]
const STAR_RADII: Dictionary = {
	"O": 1.34, "B": 1.24, "A": 1.14, "F": 1.06, "G": 1.0, "K": 0.94, "M": 0.84,
	"neutron": 1.2, "pulsar": 1.25, "red_giant": 1.55,
}

var _biomes: Dictionary = {}
var _econ: Dictionary = {}
var _first: Dictionary = {}
var _counts: Dictionary = {}

func _bad(key: String, msg: String) -> void:
	_counts[key] = int(_counts.get(key, 0)) + 1
	if not _first.has(key):
		_first[key] = msg
		print("   FAIL[%s]: %s" % [key, msg])

func _assert_clean(t: TestCtx, key: String, ok_msg: String) -> void:
	if _first.has(key):
		t.ok(false, "%s — %d occurrences; first: %s" % [ok_msg, int(_counts.get(key, 0)), str(_first[key])])
	else:
		t.ok(true, ok_msg)

func run(t: TestCtx) -> void:
	var n_seeds := DEFAULT_SEEDS
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--n="):
			n_seeds = maxi(1, int(a.substr(4)))
	_biomes = DB.table("biomes") if DB.table("biomes") is Dictionary else {}
	_econ = DB.table("economies") if DB.table("economies") is Dictionary else {}
	var biomes_tab := _biomes
	var seeds: Array[int] = [GALAXY_SEED, -1, 0, 424242]
	var srng := RandomNumberGenerator.new()
	srng.seed = 0xD37A115
	while seeds.size() < n_seeds:
		var hi := srng.randi()
		var lo := srng.randi()
		var sd: int = ((hi & 0xffffffff) << 32) | (lo & 0xffffffff)
		if not seeds.has(sd):
			seeds.append(sd)
	seeds = seeds.slice(0, n_seeds)

	var systems_checked := 0
	var planets_checked := 0
	var moons_checked := 0
	var stations_checked := 0
	var fields_checked := 0
	var wrecks_checked := 0
	var anomalies_checked := 0
	var det_checked := 0
	var overlap_systems := 0
	var planet_overlap_pairs := 0
	var planet_overlap_ratio_num := 0
	var planet_overlap_ratio_den := 0
	var moon_inside_planet := 0
	var moon_total := 0
	var station_inside_planet := 0
	var station0_inside_planet := 0
	var station_total := 0
	var home_inside_body := 0
	var home_systems_checked := 0
	var arrival_inside_body := 0
	var field_station_overlap := 0
	var min_planet_gap := INF
	var min_planet_gap_desc := ""
	var min_station_planet_clear := INF
	var min_station_planet_desc := ""
	var min_moon_orbit := INF

	for si in seeds.size():
		var seed_v: int = seeds[si]
		var g := Galaxy.generate(seed_v)
		for sid in g.systems.size():
			var sys := g.system(sid)
			var det := g.system_details(sid)
			systems_checked += 1
			var tag := "seed %d sid %d" % [seed_v, sid]
			if det.is_empty():
				_bad("empty", "%s: empty details" % tag)
				continue
			if int(det.get("id", -1)) != sid:
				_bad("detail_id", "%s: details id %s" % [tag, str(det.get("id", null))])
			if str(det.get("name", "")) != str(sys.get("name", "")):
				_bad("detail_name", "%s: details name '%s' != system name '%s'" % [tag, str(det.get("name", "")), str(sys.get("name", ""))])
			# finite scan (shallow recursive)
			var fin_err := _first_non_finite(det, "details")
			if fin_err != "":
				_bad("nonfinite", "%s: non-finite value at %s" % [tag, fin_err])

			var sys_fac := str(sys.get("faction", "none"))
			var sys_twist := str(sys.get("twist", ""))
			var star_type := str(sys.get("star_type", "G"))
			var star_r := 2400.0 * float(STAR_RADII.get(star_type, 1.0))
			var star_corona := star_r * 3.0

			# --- planets ---
			var planets: Array = det.get("planets", [])
			if planets.size() != int(sys.get("planet_count", -1)):
				_bad("planet_count", "%s: details planets %d != planet_count %d" % [tag, planets.size(), int(sys.get("planet_count", -1))])
			if sid == 0 and planets.size() != 5:
				_bad("home_planets", "%s: home planets %d != 5" % [tag, planets.size()])
			var prev_orbit := 0.0
			var seen_angles: Array = []
			var pnames: Dictionary = {}
			var moons_with_moons := 0
			var sys_has_overlap := false
			for pi in planets.size():
				var p: Dictionary = planets[pi]
				planets_checked += 1
				var ptag := "%s planet %d (%s)" % [tag, pi, str(p.get("biome", "?"))]
				if int(p.get("id", -1)) != pi:
					_bad("planet_id", "%s: id %s" % [ptag, str(p.get("id", null))])
				var orb := float(p.get("orbit", 0.0))
				if orb <= prev_orbit:
					_bad("orbit_order", "%s: orbit %.1f not > previous %.1f" % [ptag, orb, prev_orbit])
				if orb < 44500.0 or orb > 48000.0 + 6.0 * 36000.0 + 4000.0:
					_bad("orbit_bounds", "%s: orbit %.1f out of bounds" % [ptag, orb])
				var r := float(p.get("radius", 0.0))
				if r < 9000.0 or r > 18000.0:
					_bad("planet_radius", "%s: radius %.1f" % [ptag, r])
				if orb - r <= star_corona:
					_bad("planet_star", "%s: inner disc edge %.1f <= star corona %.1f" % [ptag, orb - r, star_corona])
				if pi > 0:
					var prev: Dictionary = planets[pi - 1]
					var orb_prev := float(prev.get("orbit", 0.0))
					var r_prev := float(prev.get("radius", 0.0))
					var gap := (orb - r) - (orb_prev + r_prev)
					var gap_center := orb - orb_prev
					if gap_center < min_planet_gap:
						min_planet_gap = gap_center
						min_planet_gap_desc = "%s planets %d-%d orbit gap %.1f (r %.0f + %.0f)" % [tag, pi - 1, pi, gap_center, r_prev, r]
					planet_overlap_ratio_den += 1
					if gap <= 0.0:
						planet_overlap_ratio_num += 1
						planet_overlap_pairs += 1
						sys_has_overlap = true
						_bad("planet_overlap", "%s: planets %d (orbit %.0f r %.0f) and %d (orbit %.0f r %.0f) overlap discs by %.0f px" % [tag, pi - 1, orb_prev, r_prev, pi, orb, r, -gap])
				if seen_angles.has(orb):
					_bad("same_orbit", "%s: duplicate orbit %.3f" % [ptag, orb])
				seen_angles.append(orb)
				var pang := float(p.get("angle", 0.0))
				if not is_finite(pang) or pang < 0.0 or pang >= TAU + 0.001:
					_bad("planet_angle", "%s: angle %.4f" % [ptag, pang])
				var pname := str(p.get("name", ""))
				if pname == "":
					_bad("planet_name", "%s: empty name" % ptag)
				elif pnames.has(pname.to_lower()):
					_bad("planet_name_dup", "%s: duplicate planet name '%s'" % [ptag, pname])
				pnames[pname.to_lower()] = true
				var bid := str(p.get("biome", ""))
				if not Galaxy.BIOME_IDS.has(bid) or not _biomes.has(bid) or not _biomes.has(bid):
					_bad("biome", "%s: biome '%s' not in biomes.json" % [ptag, bid])
				var grav := float(p.get("gravity", 0.0))
				if not is_finite(grav) or grav < 0.6 - 0.001 or grav > 1.6 + 0.001:
					_bad("planet_gravity", "%s: gravity %.3f" % [ptag, grav])
				var per := float(p.get("orbit_period", 0.0))
				if not is_finite(per) or per < 280.0 or per > 840.0:
					_bad("planet_period", "%s: orbit_period %.1f" % [ptag, per])
				if not (p.get("seed_value", null) is int):
					_bad("planet_seed", "%s: seed %s" % [ptag, str(p.get("seed_value", null))])
				if str(p.get("description", "")) == "":
					_bad("planet_desc", "%s: empty description" % ptag)
				if not bool(p.get("is_landable", false)):
					_bad("planet_landable", "%s: is_landable false" % ptag)
				if not (p.get("has_ring", null) is bool):
					_bad("planet_ring", "%s: has_ring not bool" % ptag)
				# same orbit + same angle guard
				for prev_p_v: Variant in planets.slice(0, pi):
					var prev_p: Dictionary = prev_p_v
					if absf(float(prev_p.get("orbit", 0.0)) - orb) < 1.0 and absf(wrapf(float(prev_p.get("angle", 0.0)) - pang, -PI, PI)) < 0.01:
						_bad("same_orbit_angle", "%s: same orbit and angle as planet %d" % [ptag, int(prev_p.get("id", -1))])
				# --- moons ---
				var moons: Array = p.get("moons", [])
				if not moons.is_empty():
					moons_with_moons += 1
				if moons.size() > 2:
					_bad("moon_count", "%s: %d moons" % [ptag, moons.size()])
				var mnames: Dictionary = {}
				for mi in moons.size():
					var m: Dictionary = moons[mi]
					moons_checked += 1
					moon_total += 1
					var mtag := "%s moon %d" % [ptag, mi]
					if int(m.get("id", -1)) != mi:
						_bad("moon_id", "%s: id %s" % [mtag, str(m.get("id", null))])
					var mr := float(m.get("radius", 0.0))
					var mo := float(m.get("orbit", 0.0))
					var mg := float(m.get("gravity", 0.0))
					var mang := float(m.get("angle", 0.0))
					if mr < 2500.0 or mr > 5000.0:
						_bad("moon_radius", "%s: radius %.1f" % [mtag, mr])
					# Body-scale layout (Bgeneration-03): moon orbit must clear the parent planet's
					# disc (mo > r + mr, checked below) and stay within the outer moon band.
					if mo < 1000.0 or mo > 50000.0:
						_bad("moon_orbit_range", "%s: orbit %.1f" % [mtag, mo])
					if mo < min_moon_orbit:
						min_moon_orbit = mo
					if not is_finite(mg) or mg < 0.25 or mg > 1.0:
						_bad("moon_gravity", "%s: gravity %.3f" % [mtag, mg])
					if not is_finite(mang) or mang < 0.0 or mang >= TAU + 0.001:
						_bad("moon_angle", "%s: angle %.3f" % [mtag, mang])
					var mname := str(m.get("name", ""))
					if mname == "":
						_bad("moon_name", "%s: empty name" % mtag)
					elif mnames.has(mname.to_lower()):
						_bad("moon_name_dup", "%s: duplicate moon name '%s'" % [mtag, mname])
					mnames[mname.to_lower()] = true
					var mbid := str(m.get("biome", ""))
					if not Galaxy.BIOME_IDS.has(mbid) or not _biomes.has(mbid):
						_bad("biome", "%s: moon biome '%s' not in biomes.json" % [mtag, mbid])
					if not (m.get("seed_value", null) is int):
						_bad("moon_seed", "%s: seed %s" % [mtag, str(m.get("seed_value", null))])
					# Body-scale layout: a moon orbiting at 260..600 px around a 9,000..18,000 px
					# planet sits inside the planet's disc (moon disc overlaps/inside planet disc).
					if mo < r + mr:
						moon_inside_planet += 1
						_bad("moon_inside_planet", "%s: moon orbit %.0f px (radius %.0f) vs parent planet radius %.0f px -> moon disc is inside the planet (orbit < planet_radius + moon_radius = %.0f)" % [mtag, mo, mr, r, r + mr])
				prev_orbit = orb
			if sys_has_overlap:
				overlap_systems += 1
			var ms := float(det.get("moons_share", -1.0))
			var want_ms := float(moons_with_moons) / float(maxi(planets.size(), 1))
			if not is_finite(ms) or ms < -0.0001 or ms > 1.0001 or absf(ms - want_ms) > 0.0001:
				_bad("moons_share", "%s: moons_share %.3f want %.3f" % [tag, ms, want_ms])

			# --- stations ---
			var stations: Array = det.get("stations", [])
			stations_checked += stations.size()
			if sys_fac == "none" or sys_fac == "swarm":
				if stations.size() > 1:
					_bad("station_count", "%s: %s system has %d stations" % [tag, sys_fac, stations.size()])
			else:
				if stations.size() < 1 or stations.size() > 3:
					_bad("station_count", "%s: %s system has %d stations" % [tag, sys_fac, stations.size()])
			if sid == 0 and stations.size() != 2:
				_bad("home_stations", "%s: home stations %d" % [tag, stations.size()])
			var stnames: Dictionary = {}
			for sti in stations.size():
				var st: Dictionary = stations[sti]
				station_total += 1
				var stag := "%s station %d" % [tag, sti]
				var sname := str(st.get("name", ""))
				if sname == "":
					_bad("station_name", "%s: empty name" % stag)
				elif stnames.has(sname.to_lower()):
					_bad("station_name_dup", "%s: duplicate '%s'" % [stag, sname])
				stnames[sname.to_lower()] = true
				var soff := float(st.get("offset", 0.0))
				if not is_finite(soff) or soff < 30000.0 or soff > 90000.0:
					_bad("station_offset", "%s: offset %.1f" % [stag, soff])
				var sang := float(st.get("angle", 0.0))
				if not is_finite(sang) or sang < 0.0 or sang >= TAU + 0.001:
					_bad("station_angle", "%s: angle %.3f" % [stag, sang])
				var sfac := str(st.get("faction", ""))
				if not FACTIONS.has(sfac):
					_bad("station_faction", "%s: faction '%s'" % [stag, sfac])
				var sdesign := str(st.get("design", ""))
				if not DESIGNS.has(sdesign):
					_bad("station_design", "%s: design '%s'" % [stag, sdesign])
				if sdesign == "independent" and sfac != "none":
					_bad("independent_faction", "%s: independent design but faction %s" % [stag, sfac])
				if str(st.get("economy", "")) == "" or not _econ.has(str(st.get("economy", ""))):
					_bad("station_econ", "%s: economy '%s'" % [stag, str(st.get("economy", ""))])
				var svcs: Array = st.get("services", [])
				if svcs.is_empty():
					_bad("station_services", "%s: no services" % stag)
				var seen_s: Dictionary = {}
				for sv_v: Variant in svcs:
					var sv := str(sv_v)
					if not SERVICES.has(sv) or seen_s.has(sv):
						_bad("station_services", "%s: bad/dup service '%s'" % [stag, sv])
					seen_s[sv] = true
				if sti == 0 and not (seen_s.has("market") and seen_s.has("missions")):
					_bad("station0_services", "%s: main station lacks market/missions (%s)" % [stag, str(svcs)])
				if sid == 0 and sti == 0 and seen_s.size() != SERVICES.size():
					_bad("home_services", "%s: home main station services %s" % [stag, str(svcs)])
				# station vs planet discs (station is ~10-20 tiles, use 320 px clearance)
				var st_pos := Vector2(soff, 0.0).rotated(sang)
				var inside_any := false
				for pv2: Variant in planets:
					var p2: Dictionary = pv2
					var p2_pos := Vector2(float(p2.get("orbit", 0.0)), 0.0).rotated(float(p2.get("angle", 0.0)))
					var d_pp := st_pos.distance_to(p2_pos)
					var clearance := d_pp - float(p2.get("radius", 0.0)) - 320.0
					if clearance < min_station_planet_clear:
						min_station_planet_clear = clearance
						min_station_planet_desc = "%s station %d vs planet %d: centre dist %.0f, planet r %.0f, clearance %.0f" % [tag, sti, int(p2.get("id", -1)), d_pp, float(p2.get("radius", 0.0)), clearance]
					if d_pp <= float(p2.get("radius", 0.0)) + 320.0:
						inside_any = true
						if sti == 0:
							station0_inside_planet += 1
						_bad("station_inside_planet", "%s: station centre %.0f px from planet %d centre (planet radius %.0f, moon %s) -> inside/touching planet disc" % [stag, d_pp, int(p2.get("id", -1)), float(p2.get("radius", 0.0)), "yes" if not (p2.get("moons", []) as Array).is_empty() else "no"])
						break
				if inside_any:
					station_inside_planet += 1
				if st_pos.length() <= star_corona:
					_bad("station_star", "%s: station inside star corona (%.0f <= %.0f)" % [stag, st_pos.length(), star_corona])

			# --- asteroid fields ---
			var flds: Array = det.get("asteroid_fields", [])
			fields_checked += flds.size()
			if flds.size() > 2:
				_bad("field_count", "%s: %d fields" % [tag, flds.size()])
			if sid == 0 and (flds.is_empty() or flds.size() > 2):
				_bad("home_fields", "%s: home fields %d" % [tag, flds.size()])
			for fi in flds.size():
				var f: Dictionary = flds[fi]
				var fcenter: Vector2 = f.get("center", Vector2.ZERO)
				var fr := float(f.get("radius", 0.0))
				if not fcenter.is_finite() or fcenter.length() < 60000.0 - 0.5 or fcenter.length() > 195000.0 + 0.5:
					_bad("field_center", "%s field %d: center %s length %.0f" % [tag, fi, str(fcenter), fcenter.length()])
				if fr < 900.0 or fr > 2600.0:
					_bad("field_radius", "%s field %d: radius %.0f" % [tag, fi, fr])
				if not (f.get("seed_value", null) is int):
					_bad("field_seed", "%s field %d: seed %s" % [tag, fi, str(f.get("seed_value", null))])
				for fj in range(fi + 1, flds.size()):
					var f2: Dictionary = flds[fj]
					if fcenter.distance_to(f2.get("center", Vector2.ZERO) as Vector2) < fr + float(f2.get("radius", 0.0)):
						_bad("field_overlap", "%s: fields %d and %d overlap (dist %.0f < %.0f)" % [tag, fi, fj, fcenter.distance_to(f2.get("center", Vector2.ZERO) as Vector2), fr + float(f2.get("radius", 0.0))])
				# field vs stations: a field swallowing a station centre
				for stv: Variant in stations:
					var st2: Dictionary = stv
					var sp2 := Vector2(float(st2.get("offset", 0.0)), 0.0).rotated(float(st2.get("angle", 0.0)))
					if fcenter.distance_to(sp2) < fr + 200.0:
						field_station_overlap += 1
						_bad("field_station_overlap", "%s field %d contains/touches station '%s' (dist %.0f < field r %.0f)" % [tag, fi, str(st2.get("name", "")), fcenter.distance_to(sp2), fr])
			if not flds.is_empty() and not stations.is_empty():
				var st0: Dictionary = stations[0]
				var spos := Vector2(float(st0.get("offset", 0.0)), 0.0).rotated(float(st0.get("angle", 0.0)))
				var nearest_f := INF
				for f3_v: Variant in flds:
					nearest_f = minf(nearest_f, spos.distance_to((f3_v as Dictionary).get("center", Vector2.ZERO) as Vector2))
				if nearest_f > 70000.0 + 0.5:
					_bad("field_near_station", "%s: nearest field %.0f px from main station > 70000" % [tag, nearest_f])

			# --- wrecks ---
			var wrecks: Array = det.get("wrecks", [])
			wrecks_checked += wrecks.size()
			if wrecks.size() > 2:
				_bad("wreck_count", "%s: %d wrecks" % [tag, wrecks.size()])
			if sid == 0 and not wrecks.is_empty():
				_bad("home_wrecks", "%s: home has %d wrecks" % [tag, wrecks.size()])
			if sys_twist == "wreck_field" and sid != 0 and wrecks.size() < 2:
				_bad("twist_wreck", "%s: wreck_field twist but %d wrecks" % [tag, wrecks.size()])
			for wi in wrecks.size():
				var w: Dictionary = wrecks[wi]
				var woff := float(w.get("offset", 0.0))
				var wang := float(w.get("angle", 0.0))
				var wtier := int(w.get("tier", 0))
				if woff < 36000.0 or woff > 165000.0:
					_bad("wreck_offset", "%s wreck %d: offset %.0f" % [tag, wi, woff])
				if not is_finite(wang) or wang < 0.0 or wang >= TAU + 0.001:
					_bad("wreck_angle", "%s wreck %d: angle %.3f" % [tag, wi, wang])
				if wtier < 1 or wtier > 3:
					_bad("wreck_tier", "%s wreck %d: tier %d" % [tag, wi, wtier])
				if not (w.get("seed_value", null) is int):
					_bad("wreck_seed", "%s wreck %d: seed %s" % [tag, wi, str(w.get("seed_value", null))])

			# --- anomalies ---
			var anomalies: Array = det.get("anomalies", [])
			anomalies_checked += anomalies.size()
			if anomalies.size() > 3:
				_bad("anomaly_count", "%s: %d anomalies" % [tag, anomalies.size()])
			var kinds: Array = []
			for ai in anomalies.size():
				var a: Dictionary = anomalies[ai]
				var ak := str(a.get("kind", ""))
				kinds.append(ak)
				if not ANOMALY_KINDS.has(ak):
					_bad("anomaly_kind", "%s anomaly %d: kind '%s'" % [tag, ai, ak])
				if str(a.get("name", "")) == "":
					_bad("anomaly_name", "%s anomaly %d: empty name" % [tag, ai])
				var aoff := float(a.get("offset", 0.0))
				var aang := float(a.get("angle", 0.0))
				if aoff < 42000.0 or aoff > 168000.0:
					_bad("anomaly_offset", "%s anomaly %d: offset %.0f" % [tag, ai, aoff])
				if not is_finite(aang) or aang < 0.0 or aang >= TAU + 0.001:
					_bad("anomaly_angle", "%s anomaly %d: angle %.3f" % [tag, ai, aang])
				if not (a.get("seed_value", null) is int):
					_bad("anomaly_seed", "%s anomaly %d: seed %s" % [tag, ai, str(a.get("seed_value", null))])
			if sid == 0:
				if kinds != ["signal"] and not kinds.has("signal"):
					_bad("home_anomaly", "%s: home anomalies %s" % [tag, str(kinds)])
			elif sys_twist == "anomaly_rich" and (anomalies.size() < 2 or anomalies.size() > 3):
				_bad("twist_anomaly", "%s: anomaly_rich twist has %d anomalies" % [tag, anomalies.size()])
			elif sys_twist == "quiet" and not kinds.has("quiet_pocket"):
				_bad("twist_quiet", "%s: quiet twist lacks quiet_pocket (%s)" % [tag, str(kinds)])
			elif sys_twist == "lighthouse" and not kinds.has("signal"):
				_bad("twist_light", "%s: lighthouse twist lacks signal (%s)" % [tag, str(kinds)])

			# --- home / arrival ---
			var home_v: Variant = det.get("home", null)
			var arr_v: Variant = det.get("arrival", null)
			if not (home_v is Vector2) or not (home_v as Vector2).is_finite():
				_bad("home_pt", "%s: home %s" % [tag, str(home_v)])
			if not (arr_v is Vector2) or not (arr_v as Vector2).is_finite():
				_bad("arrival_pt", "%s: arrival %s" % [tag, str(arr_v)])
			if home_v is Vector2 and arr_v is Vector2:
				var home: Vector2 = home_v
				var arrp: Vector2 = arr_v
				if arrp.length() <= star_corona:
					_bad("arrival_star", "%s: arrival %.0f inside star corona %.0f" % [tag, arrp.length(), star_corona])
				home_systems_checked += 1
				var in_body := false
				for pv3: Variant in planets:
					var p3: Dictionary = pv3
					var c3 := Vector2(float(p3.get("orbit", 0.0)), 0.0).rotated(float(p3.get("angle", 0.0)))
					var r3 := float(p3.get("radius", 0.0))
					if home.distance_to(c3) <= r3 + r3 * 0.18:
						in_body = true
						_bad("home_in_body", "%s: home spawn %s is inside planet %d atmosphere (dist %.0f <= r %.0f + atmo %.0f)" % [tag, str(home), int(p3.get("id", -1)), home.distance_to(c3), r3, r3 * 0.18])
						break
					if arrp.distance_to(c3) <= r3 + r3 * 0.18:
						in_body = true
						_bad("arrival_in_body", "%s: arrival %s is inside planet %d atmosphere (dist %.0f <= r %.0f + atmo %.0f)" % [tag, str(arrp), int(p3.get("id", -1)), arrp.distance_to(c3), r3, r3 * 0.18])
						break
				if home.length() <= star_corona:
					_bad("home_star", "%s: home spawn %.0f inside star corona %.0f" % [tag, home.length(), star_corona])
				if in_body:
					home_inside_body += 1
				if not stations.is_empty():
					var st0b: Dictionary = stations[0]
					var sp0 := Vector2(float(st0b.get("offset", 0.0)), 0.0).rotated(float(st0b.get("angle", 0.0)))
					if home.distance_to(sp0) > 4200.0:
						_bad("home_far_station", "%s: home spawn %.0f px from main station (expected ~2000)" % [tag, home.distance_to(sp0)])

			# --- determinism + cache isolation on a subset ---
			if si == 0 and sid < 10 or (si == 1 and sid % 100 == 0):
				det_checked += 1
				var stations_before := stations.size()
				var planets_before := planets.size()
				var det2 := g.system_details(sid)
				if det2 != det:
					_bad("details_repeat", "%s: repeated system_details differs" % tag)
				# mutate the returned dict deeply; cache must stay untouched.
				var planets_mut: Array = det["planets"]
				if not planets_mut.is_empty():
					(planets_mut[0] as Dictionary)["biome"] = "MUTATED"
					(planets_mut[0] as Dictionary)["orbit"] = -12345.0
				(det["stations"] as Array).clear()
				var det3 := g.system_details(sid)
				var p3_ok := (det3.get("planets", []) as Array).size() == planets_before
				if p3_ok and not (det3.get("planets", []) as Array).is_empty():
					p3_ok = str(((det3["planets"] as Array)[0] as Dictionary).get("biome", "")) != "MUTATED"
				if not p3_ok or (det3.get("stations", []) as Array).size() != stations_before:
					_bad("cache_mutation", "%s: mutating returned details corrupted the cache" % tag)
				# restore same-system view for later checks (det is mutated; reload fresh copy)
				det = g.system_details(sid)

	# --- summary / assertions ---
	print("   details sweep: %d galaxy seeds, %d systems, %d planets, %d moons, %d stations, %d fields, %d wrecks, %d anomalies, %d determinism/cache checks" % [seeds.size(), systems_checked, planets_checked, moons_checked, stations_checked, fields_checked, wrecks_checked, anomalies_checked, det_checked])
	print("   layout: planet overlap pairs %d/%d adjacent pairs (%.1f%%), systems with any overlap %d; moons inside parent planet %d/%d (%.1f%%); stations inside/touching planet %d/%d (station0 %d); home spawn inside a body %d/%d; arrival inside a body %d" % [planet_overlap_pairs, planet_overlap_ratio_den, 100.0 * float(planet_overlap_ratio_num) / float(maxi(planet_overlap_ratio_den, 1)), overlap_systems, moon_inside_planet, moon_total, 100.0 * float(moon_inside_planet) / float(maxi(moon_total, 1)), station_inside_planet, station_total, station0_inside_planet, home_inside_body, home_systems_checked, arrival_inside_body])
	print("   min adjacent planet centre gap: %.1f (%s); min moon orbit: %.1f px; min station-planet clearance: %.1f px (%s)" % [min_planet_gap, min_planet_gap_desc, min_moon_orbit, min_station_planet_clear, min_station_planet_desc])

	_assert_clean(t, "empty", "every system returned non-empty details")
	t.ok(not (_first.has("detail_id") or _first.has("detail_name") or _first.has("nonfinite") or _first.has("planet_count") or _first.has("home_planets") or _first.has("planet_id") or _first.has("orbit_order") or _first.has("orbit_bounds") or _first.has("planet_radius") or _first.has("planet_star") or _first.has("same_orbit") or _first.has("planet_angle") or _first.has("planet_name") or _first.has("planet_name_dup") or _first.has("biome") or _first.has("planet_gravity") or _first.has("planet_period") or _first.has("planet_seed") or _first.has("planet_desc") or _first.has("planet_landable") or _first.has("planet_ring") or _first.has("same_orbit_angle") or _first.has("moon_id") or _first.has("moon_radius") or _first.has("moon_orbit_range") or _first.has("moon_gravity") or _first.has("moon_angle") or _first.has("moon_name") or _first.has("moon_name_dup") or _first.has("moon_seed") or _first.has("moon_count") or _first.has("moons_share")),
		"planet / moon / orbit / biome / name invariants hold")
	t.ok(not (_first.has("station_count") or _first.has("home_stations") or _first.has("station_name") or _first.has("station_name_dup") or _first.has("station_offset") or _first.has("station_faction") or _first.has("station_design") or _first.has("independent_faction") or _first.has("station_econ") or _first.has("station_services") or _first.has("station0_services") or _first.has("home_services") or _first.has("station_star")),
		"station count / fields / services / faction invariants hold")
	_assert_clean(t, "station_angle", "station angles normalised to [0, TAU)")
	_assert_clean(t, "planet_overlap", "adjacent planet discs do not overlap")
	t.ok(not (_first.has("field_count") or _first.has("home_fields") or _first.has("field_center") or _first.has("field_radius") or _first.has("field_seed") or _first.has("field_overlap") or _first.has("field_near_station") or _first.has("wreck_count") or _first.has("home_wrecks") or _first.has("twist_wreck") or _first.has("wreck_offset") or _first.has("wreck_angle") or _first.has("wreck_tier") or _first.has("wreck_seed") or _first.has("anomaly_count") or _first.has("anomaly_kind") or _first.has("anomaly_name") or _first.has("anomaly_offset") or _first.has("anomaly_angle") or _first.has("anomaly_seed") or _first.has("home_anomaly") or _first.has("twist_anomaly") or _first.has("twist_quiet") or _first.has("twist_light") or _first.has("home_pt") or _first.has("arrival_pt") or _first.has("arrival_star") or _first.has("home_star") or _first.has("home_far_station")),
		"fields / wrecks / anomalies / home-arrival point invariants hold")
	_assert_clean(t, "moon_inside_planet", "moon orbits clear of their parent planet disc")
	_assert_clean(t, "station_inside_planet", "stations clear of planet discs")
	_assert_clean(t, "home_in_body", "home spawn points clear of planet atmospheres")
	_assert_clean(t, "arrival_in_body", "arrival points clear of planet atmospheres")
	_assert_clean(t, "field_station_overlap", "asteroid fields clear of station centres")
	t.eq(det_checked > 0, true, "determinism / cache isolation checks ran (%d)" % det_checked)
	t.ok(not (_first.has("details_repeat") or _first.has("cache_mutation")), "system_details is deterministic and returns an isolated copy")

func _first_non_finite(v: Variant, path: String, depth: int = 0) -> String:
	if depth > 7:
		return ""
	match typeof(v):
		TYPE_FLOAT:
			return "" if is_finite(float(v)) else path
		TYPE_VECTOR2:
			var vv: Vector2 = v
			return "" if (is_finite(vv.x) and is_finite(vv.y)) else path
		TYPE_DICTIONARY:
			for k_v: Variant in (v as Dictionary):
				var r := _first_non_finite((v as Dictionary)[k_v], path + "." + str(k_v), depth + 1)
				if r != "":
					return r
		TYPE_ARRAY:
			var arr: Array = v
			for i in arr.size():
				var r2 := _first_non_finite(arr[i], "%s[%d]" % [path, i], depth + 1)
				if r2 != "":
					return r2
	return ""
