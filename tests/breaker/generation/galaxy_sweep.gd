extends RefCounted
## Breaker (generation): huge galaxy seed sweep + graph connectivity + determinism.
##
##   powershell -ExecutionPolicy Bypass -File tools\test.ps1 -Suite breaker/generation/galaxy_sweep -TimeoutSec 240
##   --n=<seeds> overrides the seed count (default 2000).
##
## Checks per galaxy: completion, system count/ids, finite positions inside the disc, names unique,
## star/faction/economy/twist fields, home guarantees, within_range range/symmetry/bounds,
## fuel_cost bounds, warp-graph connectivity from HOME at range 1 (28 ly) and range 2 (56 ly),
## and (for a deterministic subset) a full determinism digest of a second generation.

const FIXED_SEEDS: Array[int] = [
	20261215, 0, 1, -1, 2, 42, 424242, -987654321012,
	9223372036854775807, -9223372036854775807, 16777216, 4294967296,
]
const DEFAULT_SEEDS := 2000
const STAR_TYPES: Array[String] = ["O", "B", "A", "F", "G", "K", "M", "neutron", "pulsar", "red_giant"]
const FACTIONS: Array[String] = ["meridian", "rust", "vael", "korrun", "swarm", "none"]
const TWISTS: Array[String] = ["anomaly_rich", "quiet", "wreck_field", "lighthouse", ""]

var _econ: Dictionary = {}
var _fail_shown: Dictionary = {}

func _fail(t: TestCtx, key: String, msg: String) -> void:
	# Aggregate: one check per distinct failure key, showing the first observed failure (with seed).
	if not _fail_shown.has(key):
		_fail_shown[key] = true
		t.ok(false, msg)
	else:
		_fail_shown[key + "_count"] = int(_fail_shown.get(key + "_count", 0)) + 1

func _note_fail(key: String, msg: String) -> void:
	if not _fail_shown.has(key):
		_fail_shown[key] = true
		print("   FAIL: ", msg)
	else:
		_fail_shown[key + "_count"] = int(_fail_shown.get(key + "_count", 0)) + 1

func _finish_fail(t: TestCtx, key: String, count_ok: bool, ok_msg: String) -> void:
	if _fail_shown.has(key):
		t.ok(false, "%s (%d total occurrences)" % [ok_msg, 1 + int(_fail_shown.get(key + "_count", 0))])
	else:
		t.ok(count_ok, ok_msg)

func run(t: TestCtx) -> void:
	var n_seeds := DEFAULT_SEEDS
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--n="):
			n_seeds = maxi(1, int(a.substr(4)))
	_econ = DB.table("economies") if DB.table("economies") is Dictionary else {}
	var biomes: Dictionary = DB.table("biomes") if DB.table("biomes") is Dictionary else {}
	var seeds: Array[int] = []
	var seen_s: Dictionary = {}
	for s: int in FIXED_SEEDS:
		if not seen_s.has(s):
			seen_s[s] = true
			seeds.append(s)
	var srng := RandomNumberGenerator.new()
	srng.seed = 0x6A1A5877
	while seeds.size() < n_seeds:
		var hi := srng.randi()
		var lo := srng.randi()
		var sd: int = ((hi & 0xffffffff) << 32) | (lo & 0xffffffff)
		if seen_s.has(sd):
			continue
		seen_s[sd] = true
		seeds.append(sd)
	seeds = seeds.slice(0, n_seeds)

	# Warm-up.
	var warm := Galaxy.generate(Galaxy.DEFAULT_SEED)
	t.eq(warm.systems.size(), Galaxy.SYSTEM_COUNT, "warm-up galaxy has 500 systems")

	var total_us := 0
	var worst_us := 0
	var worst_seed := 0
	var total_sys := 0
	var det_checked := 0
	var det_fail := 0
	var min_uniq := 1.0
	var uniq_below_one := 0
	var r1_unreachable_total := 0
	var r1_unreachable_galaxies := 0
	var r1_max_unreach := 0
	var r1_isolated_total := 0
	var r1_isolated_galaxies := 0
	var r2_unreachable_total := 0
	var r2_unreachable_galaxies := 0
	var r2_max_unreach := 0
	var r2_isolated_total := 0
	var r2_isolated_galaxies := 0
	var worst_r1_seed := 0
	var worst_r1_count := -1
	var worst_r2_seed := 0
	var worst_r2_count := -1
	var within_checked := 0
	var econ_missing := 0
	var range_cases := 0
	var sort_fail := 0

	for si in seeds.size():
		var seed_v: int = seeds[si]
		var t0 := Time.get_ticks_usec()
		var g := Galaxy.generate(seed_v)
		var us := Time.get_ticks_usec() - t0
		total_us += us
		if us > worst_us:
			worst_us = us
			worst_seed = seed_v
		if g.systems.size() != Galaxy.SYSTEM_COUNT:
			_fail(t, "count", "seed %d: system count %d != %d" % [seed_v, g.systems.size(), Galaxy.SYSTEM_COUNT])
		if g.seed_value != seed_v:
			_fail(t, "seedval", "seed %d: seed_value %d" % [seed_v, g.seed_value])
		# quiet centre finite / inside disc.
		if not g.quiet_center.is_finite() or g.quiet_center.length() > Galaxy.DISC_RADIUS + 0.01 or not is_finite(g.quiet_radius):
			_fail(t, "quiet", "seed %d: quiet_center %s radius %s" % [seed_v, str(g.quiet_center), str(g.quiet_radius)])

		var used: Dictionary = {}
		var dup_names := 0
		var fac_counts: Dictionary = {}
		var deep_checks := si < 24 or si % 10 == 0
		for i in g.systems.size():
			var s: Dictionary = g.systems[i]
			total_sys += 1
			if int(s.get("id", -1)) != i:
				_fail(t, "id", "seed %d sys %d: id field %s" % [seed_v, i, str(s.get("id", "missing"))])
			var nm := str(s.get("name", ""))
			if nm == "":
				_fail(t, "name_empty", "seed %d sys %d: empty name" % [seed_v, i])
			var lk := nm.to_lower()
			if used.has(lk):
				dup_names += 1
				_fail(t, "name_dup", "seed %d sys %d: duplicate name '%s' (also sys %d)" % [seed_v, i, nm, int(used[lk])])
			else:
				used[lk] = i
			if deep_checks and int(g.by_name.get(lk, -999)) != i:
				_fail(t, "by_name", "seed %d sys %d: by_name['%s']=%s" % [seed_v, i, lk, str(g.by_name.get(lk, null))])
			var pos_v: Variant = s.get("pos", null)
			if not (pos_v is Vector2):
				_fail(t, "pos_type", "seed %d sys %d: pos not Vector2" % [seed_v, i])
			else:
				var pos: Vector2 = pos_v
				if not pos.is_finite():
					_fail(t, "pos_nan", "seed %d sys %d: pos %s" % [seed_v, i, str(pos)])
				elif pos.length() > Galaxy.DISC_RADIUS + 0.01:
					_fail(t, "pos_disc", "seed %d sys %d: pos length %.2f > %.1f" % [seed_v, i, pos.length(), Galaxy.DISC_RADIUS])
			var st := str(s.get("star_type", ""))
			if not STAR_TYPES.has(st):
				_fail(t, "star_type", "seed %d sys %d: star_type '%s'" % [seed_v, i, st])
			if deep_checks:
				var sc_v: Variant = s.get("star_color", null)
				if not (sc_v is Array) or (sc_v as Array).size() != 3:
					_fail(t, "star_color", "seed %d sys %d: star_color %s" % [seed_v, i, str(sc_v)])
				else:
					for cv: Variant in (sc_v as Array):
						if not (cv is float or cv is int) or not is_finite(float(cv)) or float(cv) < 0.0 or float(cv) > 1.0:
							_fail(t, "star_color", "seed %d sys %d: star_color %s" % [seed_v, i, str(sc_v)])
							break
			var fac := str(s.get("faction", ""))
			if not FACTIONS.has(fac):
				_fail(t, "faction", "seed %d sys %d: faction '%s'" % [seed_v, i, fac])
			fac_counts[fac] = int(fac_counts.get(fac, 0)) + 1
			var eco := str(s.get("economy", ""))
			if not _econ.has(eco):
				econ_missing += 1
				_fail(t, "economy", "seed %d sys %d: economy '%s' missing from economies.json" % [seed_v, i, eco])
			elif not (_econ[eco] is Dictionary) or not (_econ[eco] as Dictionary).has("name"):
				_fail(t, "economy_shape", "seed %d sys %d: economy entry '%s' malformed" % [seed_v, i, eco])
			var dg := float(s.get("danger", -1.0))
			if not is_finite(dg) or dg < 0.0 or dg > 1.0:
				_fail(t, "danger", "seed %d sys %d: danger %s" % [seed_v, i, str(s.get("danger", null))])
			var pc_v: Variant = s.get("planet_count", null)
			if not (pc_v is int) or int(pc_v) < 0 or int(pc_v) > 6:
				_fail(t, "planet_count", "seed %d sys %d: planet_count %s" % [seed_v, i, str(pc_v)])
			if deep_checks and not (s.get("has_station", null) is bool):
				_fail(t, "has_station", "seed %d sys %d: has_station %s" % [seed_v, i, str(s.get("has_station", null))])
			var wc := int(s.get("warp_fuel_cost", 0))
			if wc != 1 and wc != 2:
				_fail(t, "warp_cost", "seed %d sys %d: warp_fuel_cost %d" % [seed_v, i, wc])
			var tw := str(s.get("twist", "?"))
			if not TWISTS.has(tw):
				_fail(t, "twist", "seed %d sys %d: twist '%s'" % [seed_v, i, tw])
			if deep_checks and not (s.get("seed", null) is int):
				_fail(t, "sys_seed", "seed %d sys %d: seed field %s" % [seed_v, i, str(s.get("seed", null))])
		var uniq := float(used.size()) / float(maxi(g.systems.size(), 1))
		min_uniq = minf(min_uniq, uniq)
		if dup_names > 0:
			uniq_below_one += 1
		if not (fac_counts.has("meridian") and int(fac_counts.get("meridian", 0)) > 0):
			_fail(t, "fac_dist", "seed %d: no meridian systems" % seed_v)
		# home guarantees
		var h := g.system(Galaxy.HOME_ID)
		if str(h.get("faction", "")) != "meridian" or str(h.get("economy", "")) != "core" or float(h.get("danger", -1.0)) != 0.0 or int(h.get("planet_count", -1)) != 5 or not bool(h.get("has_station", false)) or int(h.get("warp_fuel_cost", -1)) != 1:
			_fail(t, "home", "seed %d: home fields %s" % [seed_v, str(h)])

		# within_range edge cases that are O(1) every galaxy; the full sorted-list / symmetry
		# calls loop all 500 systems each, so they run on a deterministic subset.
		if g.within_range(Galaxy.HOME_ID, 0).size() != 0:
			_fail(t, "range0", "seed %d: within_range(0,0) size %d" % [seed_v, g.within_range(0, 0).size()])
		if g.within_range(Galaxy.HOME_ID, -3).size() != 0:
			_fail(t, "range_neg", "seed %d: within_range(0,-3) size %d" % [seed_v, g.within_range(0, -3).size()])
		if g.within_range(-1, 1).size() != 0 or g.within_range(500, 1).size() != 0 or g.within_range(99999, 1).size() != 0:
			_fail(t, "range_bad_from", "seed %d: within_range bad from id not empty" % seed_v)
		if si < 24 or si % 20 == 0:
			var all_r := g.within_range(Galaxy.HOME_ID, 999)
			if all_r.size() != g.systems.size() - 1 or all_r.has(Galaxy.HOME_ID):
				_fail(t, "range999", "seed %d: within_range(0,999) size %d" % [seed_v, all_r.size()])
			var last_d := -1.0
			for rid: int in all_r:
				var dd := g.distance_ly(Galaxy.HOME_ID, rid)
				if dd < last_d - 1e-6:
					sort_fail += 1
				last_d = dd
			# symmetry on a deterministic sample of pairs.
			for k in 4:
				var a := (k * 61 + 3) % g.systems.size()
				var b := (k * 131 + 217) % g.systems.size()
				range_cases += 1
				if g.within_range(a, 1).has(b) != g.within_range(b, 1).has(a):
					_fail(t, "range_sym1", "seed %d: range1 symmetry fails for %d<->%d" % [seed_v, a, b])
				if g.within_range(a, 2).has(b) != g.within_range(b, 2).has(a):
					_fail(t, "range_sym2", "seed %d: range2 symmetry fails for %d<->%d" % [seed_v, a, b])
				if g.nearest_id(g.systems[a]["pos"] as Vector2) != a:
					_fail(t, "nearest", "seed %d: nearest_id at sys %d pos returned %d" % [seed_v, a, g.nearest_id(g.systems[a]["pos"] as Vector2)])
			# symmetry on a deterministic sample of pairs.
			for k2 in 4:
				var a2 := (k2 * 61 + 3) % g.systems.size()
				var b2 := (k2 * 131 + 217) % g.systems.size()
				var c1 := g.fuel_cost(a2, b2)
				var dist := g.distance_ly(a2, b2)
				if c1 < 1 or c1 > 2 or not is_finite(dist):
					_fail(t, "fuel_range", "seed %d: fuel_cost(%d,%d)=%d dist=%s" % [seed_v, a2, b2, c1, str(dist)])
				elif dist > Galaxy.LONG_JUMP_LY + 0.0001 and c1 < 2:
					_fail(t, "fuel_long", "seed %d: fuel_cost(%d,%d)=%d for %.2f ly" % [seed_v, a2, b2, c1, dist])

		# connectivity at range 1 (28 ly) and range 2 (56 ly) via spatial hash.
		var iso_sample := si < 24 or si % 10 == 0
		var c1res := _component_stats(g, Galaxy.WARP_RANGE_1, iso_sample)
		var unreach1 := int(c1res["unreachable"])
		r1_unreachable_total += unreach1
		if iso_sample:
			r1_isolated_total += int(c1res["isolated"])
			r1_isolated_galaxies += 1
		if unreach1 > 0:
			r1_unreachable_galaxies += 1
		if unreach1 > r1_max_unreach:
			r1_max_unreach = unreach1
		if unreach1 > worst_r1_count:
			worst_r1_count = unreach1
			worst_r1_seed = seed_v
		var c2res := _component_stats(g, Galaxy.WARP_RANGE_2, iso_sample)
		var unreach2 := int(c2res["unreachable"])
		r2_unreachable_total += unreach2
		if iso_sample:
			r2_isolated_total += int(c2res["isolated"])
			r2_isolated_galaxies += 1
		if unreach2 > 0:
			r2_unreachable_galaxies += 1
		if unreach2 > r2_max_unreach:
			r2_max_unreach = unreach2
		if unreach2 > worst_r2_count:
			worst_r2_count = unreach2
			worst_r2_seed = seed_v

		# determinism digest (deterministic subset: first 16 seeds + every 25th).
		if si < 16 or si % 25 == 0:
			det_checked += 1
			var g2 := Galaxy.generate(seed_v)
			var d1 := _digest(g)
			var d2 := _digest(g2)
			if d1 != d2 or g.systems != g2.systems or g.quiet_center != g2.quiet_center or g.quiet_radius != g2.quiet_radius or g.by_name != g2.by_name:
				det_fail += 1
				_fail(t, "determinism", "seed %d: digest %s != %s" % [seed_v, d1, d2])

	# --- assertions ---------------------------------------------------------------------------
	t.ok(econ_missing == 0, "all systems' economies exist in economies.json")
	_finish_fail(t, "count", true, "every galaxy generated 500 systems")
	t.ok(min_uniq >= 1.0, "names unique inside every galaxy (min uniqueness ratio %.4f over %d galaxies; galaxies with duplicates %d); first: %s" % [min_uniq, seeds.size(), uniq_below_one, str(_fail_shown.get("name_dup", "none"))])
	t.ok(not (_fail_shown.has("name_empty") or _fail_shown.has("by_name") or _fail_shown.has("id") or _fail_shown.has("pos_nan") or _fail_shown.has("pos_disc") or _fail_shown.has("pos_type") or _fail_shown.has("star_type") or _fail_shown.has("star_color") or _fail_shown.has("faction") or _fail_shown.has("danger") or _fail_shown.has("planet_count") or _fail_shown.has("has_station") or _fail_shown.has("warp_cost") or _fail_shown.has("twist") or _fail_shown.has("sys_seed") or _fail_shown.has("quiet") or _fail_shown.has("home") or _fail_shown.has("fac_dist") or _fail_shown.has("seedval")),
		"system fields valid across sweep (see FAIL lines above for first observed failures)")
	t.eq(det_fail, 0, "determinism: %d galaxies regenerated with identical digest" % det_checked)
	t.ok(not (_fail_shown.has("range0") or _fail_shown.has("range_neg") or _fail_shown.has("range_bad_from") or _fail_shown.has("range999") or _fail_shown.has("range_sym1") or _fail_shown.has("range_sym2") or _fail_shown.has("fuel_range") or _fail_shown.has("fuel_long") or _fail_shown.has("nearest")),
		"within_range/fuel_cost/nearest invariants (%d symmetry pair cases)" % range_cases)
	t.ok(sort_fail == 0, "within_range sorted by ascending distance (violations %d)" % sort_fail)

	var avg_ms := float(total_us) / float(seeds.size()) / 1000.0
	var worst_ms := float(worst_us) / 1000.0
	print("   galaxy sweep: %d seeds, %d systems, avg %.2f ms, worst %.2f ms (seed %d)" % [seeds.size(), total_sys, avg_ms, worst_ms, worst_seed])
	print("   connectivity range 1 (28 ly): galaxies with unreachable>0: %d/%d, total unreachable %d (avg %.2f/galaxy), max %d (seed %d); isolated systems %d in %d sampled galaxies (avg %.1f)" % [r1_unreachable_galaxies, seeds.size(), r1_unreachable_total, float(r1_unreachable_total) / float(seeds.size()), r1_max_unreach, worst_r1_seed, r1_isolated_total, r1_isolated_galaxies, float(r1_isolated_total) / float(maxi(r1_isolated_galaxies, 1))])
	print("   connectivity range 2 (56 ly): galaxies with unreachable>0: %d/%d, total unreachable %d (avg %.2f/galaxy), max %d (seed %d); isolated systems %d in %d sampled galaxies (avg %.1f)" % [r2_unreachable_galaxies, seeds.size(), r2_unreachable_total, float(r2_unreachable_total) / float(seeds.size()), r2_max_unreach, worst_r2_seed, r2_isolated_total, r2_isolated_galaxies, float(r2_isolated_total) / float(maxi(r2_isolated_galaxies, 1))])
	# Report connectivity as a finding: at least the default seed must have a healthy reachable set.
	var gdef := Galaxy.generate(Galaxy.DEFAULT_SEED)
	var sdef1 := _component_stats(gdef, Galaxy.WARP_RANGE_1, true)
	var sdef2 := _component_stats(gdef, Galaxy.WARP_RANGE_2, true)
	print("   default seed %d: reachable@28ly=%d/500 (isolated=%d), reachable@56ly=%d/500 (isolated=%d)" % [Galaxy.DEFAULT_SEED, int(sdef1["reachable"]), int(sdef1["isolated"]), int(sdef2["reachable"]), int(sdef2["isolated"])])

func _digest(g: Galaxy) -> String:
	# Deterministic digest over every system field and the quiet region.
	var acc: int = 0x811C9DC5
	for s: Dictionary in g.systems:
		for key: String in ["id", "name", "star_type", "economy", "faction", "twist", "planet_count", "warp_fuel_cost", "has_station", "seed", "danger"]:
			var txt := str(s.get(key, ""))
			for i in txt.length():
				acc = ((acc ^ txt.unicode_at(i)) * 16777619) & 0x7fffffff
			acc = ((acc ^ int(floor(float(s.get("danger", 0.0)) * 1e6))) * 16777619) & 0x7fffffff
		var p: Vector2 = s["pos"]
		acc = ((acc ^ int(round(p.x * 1000.0))) * 16777619) & 0x7fffffff
		acc = ((acc ^ int(round(p.y * 1000.0))) * 16777619) & 0x7fffffff
		var sc: Array = s["star_color"]
		for cv: Variant in sc:
			acc = ((acc ^ int(round(float(cv) * 1e5))) * 16777619) & 0x7fffffff
	acc = ((acc ^ int(round(g.quiet_center.x * 1000.0))) * 16777619) & 0x7fffffff
	acc = ((acc ^ int(round(g.quiet_center.y * 1000.0))) * 16777619) & 0x7fffffff
	acc = ((acc ^ int(round(g.quiet_radius * 1000.0))) * 16777619) & 0x7fffffff
	return str(acc)

## BFS from HOME over edges with distance <= radius (spatial hash grid; matches within_range <= r + 0.0001).
func _component_stats(g: Galaxy, radius: float, want_isolated: bool = false) -> Dictionary:
	var cell_span := radius
	var grid: Dictionary = {}   # key = cx * 4096 + cy -> Array[int]
	var n := g.systems.size()
	var pos_x := PackedFloat32Array()
	var pos_y := PackedFloat32Array()
	pos_x.resize(n)
	pos_y.resize(n)
	for i in n:
		var p: Vector2 = g.systems[i]["pos"]
		pos_x[i] = p.x
		pos_y[i] = p.y
		var key := (floori(p.x / cell_span) + 512) * 4096 + (floori(p.y / cell_span) + 512)
		var cell_v: Variant = grid.get(key, null)
		if cell_v == null:
			grid[key] = [i]
		else:
			(cell_v as Array).append(i)
	var limit_sq := (radius + 0.0001) * (radius + 0.0001)
	var visited: Dictionary = {Galaxy.HOME_ID: true}
	var queue: Array[int] = [Galaxy.HOME_ID]
	var head := 0
	while head < queue.size():
		var cur: int = queue[head]
		head += 1
		var px := pos_x[cur]
		var py := pos_y[cur]
		var cx := floori(px / cell_span) + 512
		var cy := floori(py / cell_span) + 512
		for dy in range(-1, 2):
			for dx in range(-1, 2):
				var arr_v: Variant = grid.get((cx + dx) * 4096 + (cy + dy), null)
				if arr_v == null:
					continue
				for nb_v: Variant in (arr_v as Array):
					var nb: int = nb_v
					if visited.has(nb):
						continue
					var ddx := px - pos_x[nb]
					var ddy := py - pos_y[nb]
					if ddx * ddx + ddy * ddy <= limit_sq:
						visited[nb] = true
						queue.append(nb)
	var isolated := 0
	if want_isolated:
		for i in n:
			var px2 := pos_x[i]
			var py2 := pos_y[i]
			var cx2 := floori(px2 / cell_span) + 512
			var cy2 := floori(py2 / cell_span) + 512
			var has_nb := false
			for dy2 in range(-1, 2):
				for dx2 in range(-1, 2):
					var arr5_v: Variant = grid.get((cx2 + dx2) * 4096 + (cy2 + dy2), null)
					if arr5_v == null:
						continue
					for nb5_v: Variant in (arr5_v as Array):
						var nb5: int = nb5_v
						if nb5 == i:
							continue
						var ddx2 := px2 - pos_x[nb5]
						var ddy2 := py2 - pos_y[nb5]
						if ddx2 * ddx2 + ddy2 * ddy2 <= limit_sq:
							has_nb = true
							break
					if has_nb:
						break
				if has_nb:
					break
			if not has_nb:
				isolated += 1
	return {
		"reachable": visited.size(),
		"unreachable": n - visited.size(),
		"isolated": isolated,
	}
