class_name Galaxy
extends RefCounted
## Seeded procedural galaxy: ~500 star systems on a spiral disc (2-4 arms, core bulge, outliers),
## in light-year coordinates (Vector2, disc radius ~260 ly). Everything about a system is derived
## deterministically from the 64-bit galaxy seed and the system id / per-system seed.
##
## Persistence: `Galaxy.SaveProvider` is a tiny object with save_data()/load_data() that main.gd
## registers with the Save autoload under the key "galaxy" (the provider callbacks live in main).

const SYSTEM_COUNT := 500
const DISC_RADIUS := 260.0
const CORE_RADIUS := 25.0
const HOME_ID := 0
## The starting system is handcrafted and identical for every galaxy seed: same name, star,
## station names/positions, planet layout and spawn point. Only the planets themselves (their
## terrain seeds / biomes / descriptions) vary with the galaxy seed.
const HOME_NAME := "Meridian Anchorage"
const HOME_SYSTEM_SEED := 0x4D45524944414E21
const HOME_HOMEWORLD_INDEX := 1
const HOME_SPAWN_ORBIT := 700.0
const DEFAULT_SEED := 20261215
const CORE_COUNT := 48
const OUTLIER_COUNT := 68
const STATION_NEAR_FIELD := 70000.0

const FACTIONS: Array[String] = ["meridian", "rust", "vael", "korrun", "swarm", "none"]
const FACTION_NAMES: Dictionary = {
	"meridian": "Meridian Compact",
	"rust": "Rust Choir",
	"vael": "Vael",
	"korrun": "Korrun",
	"swarm": "Machine Swarm",
	"none": "Unclaimed",
}
const FACTION_COLORS: Dictionary = {
	"meridian": Color(0.30, 0.78, 0.95),
	"rust": Color(1.0, 0.48, 0.26),
	"vael": Color(0.72, 0.46, 1.0),
	"korrun": Color(0.52, 0.86, 0.42),
	"swarm": Color(0.95, 0.32, 0.62),
	"none": Color(0.62, 0.66, 0.72),
}
const TWISTS: Array[String] = ["anomaly_rich", "quiet", "wreck_field", "lighthouse"]

const STAR_ORDER: Array[String] = ["M", "K", "G", "F", "A", "B", "O", "red_giant", "neutron", "pulsar"]
const STAR_WEIGHTS: Array[float] = [30.0, 20.0, 14.0, 9.0, 6.0, 3.0, 1.2, 3.0, 2.2, 1.6]
const STAR_COLORS: Dictionary = {
	"O": [0.56, 0.68, 1.0],
	"B": [0.66, 0.78, 1.0],
	"A": [0.80, 0.88, 1.0],
	"F": [0.98, 0.96, 0.90],
	"G": [1.0, 0.90, 0.66],
	"K": [1.0, 0.74, 0.48],
	"M": [1.0, 0.52, 0.36],
	"neutron": [0.78, 0.86, 1.0],
	"pulsar": [0.68, 0.94, 1.0],
	"red_giant": [1.0, 0.38, 0.22],
}
const STAR_RADII: Dictionary = {
	"O": 1.34, "B": 1.24, "A": 1.14, "F": 1.06, "G": 1.0, "K": 0.94, "M": 0.84,
	"neutron": 1.2, "pulsar": 1.25, "red_giant": 1.55,
}
const STAR_LUMINOSITY: Dictionary = {
	"O": 1.32, "B": 1.24, "A": 1.14, "F": 1.06, "G": 1.0, "K": 0.92, "M": 0.82,
	"neutron": 0.6, "pulsar": 0.7, "red_giant": 1.4,
}
const BIOME_IDS: Array[String] = [
	"verdant", "jungle", "desert", "tundra", "frozen", "volcanic", "toxic",
	"fungal", "crystal", "barren", "ocean", "stormlocked", "machine",
]
const BIOME_NAMES: Dictionary = {
	"verdant": "Verdant", "jungle": "Jungle", "desert": "Desert", "tundra": "Tundra",
	"frozen": "Frozen", "volcanic": "Volcanic", "toxic": "Toxic", "fungal": "Fungal",
	"crystal": "Crystal", "barren": "Barren", "ocean": "Ocean",
	"stormlocked": "Storm-locked", "machine": "Machine",
}
const SERVICES: Array[String] = ["market", "missions", "shipyard", "hangar", "crew", "bar"]
const WARP_RANGE_1 := 28.0
const WARP_RANGE_2 := 56.0
const LONG_JUMP_LY := 22.0

## Small save provider registered with Save.register(provider, "galaxy"). Callbacks live in main.gd.
class SaveProvider extends RefCounted:
	var save_cb: Callable
	var load_cb: Callable
	var key: String = "galaxy"

	func save_data() -> Dictionary:
		if save_cb.is_valid():
			var d: Variant = save_cb.call()
			if d is Dictionary:
				return d as Dictionary
		return {}

	func load_data(d: Dictionary) -> void:
		if load_cb.is_valid():
			load_cb.call(d)

	func save_key() -> String:
		return key

var seed_value: int = 0
var systems: Array[Dictionary] = []
var by_name: Dictionary = {}          # lower-case name -> id
var quiet_center: Vector2 = Vector2.ZERO
var quiet_radius: float = 72.0
var visited: Dictionary = {}          # sid -> true
var known_stations: Dictionary = {}   # sid (int) -> Array[String]

var _details_cache: Dictionary = {}   # sid -> details Dictionary
var _names: Dictionary = {}
var _economies: Dictionary = {}
var _used_names: Dictionary = {}

# --- construction ----------------------------------------------------------------------------

static func generate(p_seed: int) -> Galaxy:
	var g := Galaxy.new()
	g._build(p_seed)
	return g

static func home_id(_galaxy: Galaxy) -> int:
	return HOME_ID

static func warp_range_ly(warp_range: int) -> float:
	match warp_range:
		1:
			return WARP_RANGE_1
		2:
			return WARP_RANGE_2
		_:
			if warp_range <= 0:
				return 0.0
			return float(warp_range) * WARP_RANGE_1

static func faction_display(faction_id: String) -> String:
	var pretty := str(FACTION_NAMES.get(faction_id, ""))
	if pretty == "":
		return faction_id.capitalize()
	return pretty

func _build(p_seed: int) -> void:
	seed_value = p_seed
	systems.clear()
	by_name.clear()
	_details_cache.clear()
	visited.clear()
	known_stations.clear()
	_used_names.clear()
	_read_tables()
	var rng := RandomNumberGenerator.new()
	rng.seed = p_seed
	var gseed := int(p_seed & 0x7fffffff)

	# The Quiet: a dim purple region on the rim (angle picked from the seed).
	var quiet_angle := rng.randf_range(0.55, 1.45)
	quiet_center = Vector2(cos(quiet_angle), sin(quiet_angle)) * (DISC_RADIUS - 48.0)
	quiet_radius = rng.randf_range(64.0, 80.0)

	var positions := _layout_positions(rng)

	_used_names[HOME_NAME.to_lower()] = true
	# Per-system seeds are drawn from the galaxy rng in id order after the layout, so positions
	# and seeds are both deterministic for a given galaxy seed. One RNG object is reused.
	var srng := RandomNumberGenerator.new()
	for id in positions.size():
		var pos: Vector2 = positions[id]
		var seed_hi := rng.randi()
		var seed_lo := rng.randi()
		var sys_seed: int = ((seed_hi & 0xffffffff) << 32) | (seed_lo & 0xffffffff)
		var is_home: bool = id == HOME_ID
		if is_home:
			sys_seed = HOME_SYSTEM_SEED
		srng.seed = sys_seed
		var nm := HOME_NAME if is_home else _make_system_name(rng, srng, pos, is_home)
		var star_type := "G" if is_home else _pick_star_type(srng.randf())
		var twist := ""
		if not is_home and srng.randf() < 0.07:
			twist = TWISTS[srng.randi_range(0, TWISTS.size() - 1)]
		var faction := _faction_for(pos, id, gseed, srng)
		if is_home:
			faction = "meridian"
		var danger := _danger_for(pos, faction, gseed)
		if is_home:
			danger = 0.0
		var economy := _economy_for(pos, faction, gseed, srng, is_home)
		if is_home:
			economy = "core"
		var planet_count := _planet_count_for(sys_seed, is_home)
		var warp_cost := 1
		if not is_home and (pos.length() > 205.0 or faction == "none" or faction == "swarm" or twist == "quiet"):
			warp_cost = 2 if srng.randf() < 0.65 else 1
		var has_station := _station_count_for(faction, sys_seed, is_home, twist) > 0
		var entry := {
			"id": id,
			"name": nm,
			"pos": pos,
			"star_type": star_type,
			"star_color": STAR_COLORS.get(star_type, [1.0, 0.9, 0.7]),
			"economy": economy,
			"danger": danger,
			"faction": faction,
			"seed": sys_seed,
			"planet_count": planet_count,
			"has_station": has_station,
			"warp_fuel_cost": warp_cost,
			"twist": twist,
		}
		systems.append(entry)
		by_name[nm.to_lower()] = id
	visited[HOME_ID] = true

func _read_tables() -> void:
	var n: Variant = DB.table("names")
	_names = n if n is Dictionary else {}
	var e: Variant = DB.table("economies")
	_economies = e if e is Dictionary else {}

# --- layout ----------------------------------------------------------------------------------

func _layout_positions(rng: RandomNumberGenerator) -> Array[Vector2]:
	var out: Array[Vector2] = []
	# Home system: just off the core, in Meridian space.
	var home_ang := rng.randf_range(0.0, TAU)
	var home_r := rng.randf_range(10.0, 17.0)
	# Fixed starting position on the galaxy map for every seed (keeps the rng stream above).
	out.append(Vector2(14.0, 0.0))

	# Core bulge.
	for i in CORE_COUNT - 1:
		var ang := rng.randf_range(0.0, TAU)
		var rr := CORE_RADIUS * sqrt(rng.randf()) * rng.randf_range(0.55, 1.0)
		out.append(Vector2(cos(ang), sin(ang)) * rr)

	# Spiral arms.
	var arms := rng.randi_range(2, 4)
	var arm_phase := rng.randf_range(0.0, TAU)
	var winding := rng.randf_range(2.5, 4.0)
	var arm_total := SYSTEM_COUNT - CORE_COUNT - OUTLIER_COUNT
	var per_arm: Array[int] = []
	var remaining := arm_total
	for a in arms:
		var n := arm_total / arms
		if a < arm_total % arms:
			n += 1
		per_arm.append(n)
		remaining -= n
	for a in arms:
		var base := arm_phase + TAU * float(a) / float(arms)
		for i in per_arm[a]:
			var u := rng.randf()
			# Slightly denser in the inner/mid arm, thinning toward the rim.
			var rr := lerpf(16.0, DISC_RADIUS - 6.0, pow(u, 0.86))
			var theta := base + winding * (rr / DISC_RADIUS)
			var spread := (2.2 + 0.045 * rr)
			var nr := rr + rng.randfn(0.0, 3.2)
			var nt := theta + rng.randfn(0.0, spread / maxf(rr, 12.0))
			nr = clampf(nr, 8.0, DISC_RADIUS - 1.5)
			out.append(Vector2(cos(nt), sin(nt)) * nr)

	# Scattered outliers in the outer disc.
	for i in OUTLIER_COUNT:
		var ang := rng.randf_range(0.0, TAU)
		var rr := rng.randf_range(110.0, DISC_RADIUS - 2.0)
		out.append(Vector2(cos(ang), sin(ang)) * rr)

	# Keep the home system at index 0, shuffle the rest with the same rng.
	var rest: Array[Vector2] = []
	for i in range(1, out.size()):
		rest.append(out[i])
	for i in range(rest.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var tmp := rest[i]
		rest[i] = rest[j]
		rest[j] = tmp
	var final: Array[Vector2] = [out[0]]
	final.append_array(rest)
	while final.size() < SYSTEM_COUNT:
		var ang2 := rng.randf_range(0.0, TAU)
		final.append(Vector2(cos(ang2), sin(ang2)) * rng.randf_range(30.0, DISC_RADIUS - 2.0))
	while final.size() > SYSTEM_COUNT:
		final.pop_back()
	# Guarantee warp connectivity from home: every isolated island / outlier is translated as
	# a rigid group to within one starter-drive hop of the main component (inside the disc).
	for _repair_pass in 6:
		if _connect_components(final, rng):
			break
	return final

## One union-find pass over `positions` (link distance 24 ly, comfortably inside the starter
## 28 ly warp range). Every component not containing system 0 is translated as a rigid group so
## its nearest system sits 11..19 ly from the nearest main-component system; internal links are
## preserved. Returns true once only one component remains.
func _connect_components(positions: Array[Vector2], rng: RandomNumberGenerator) -> bool:
	var n := positions.size()
	if n <= 1:
		return true
	var link_range := 24.0
	var inv_r := 1.0 / link_range
	var parent: Array[int] = []
	parent.resize(n)
	for i in n:
		parent[i] = i
	# Spatial grid keyed by integer cell ids (cell coords are small: disc radius 260 ly).
	var grid: Dictionary = {}
	for i in n:
		var p := positions[i]
		var key := (floori(p.x * inv_r) + 256) * 4096 + (floori(p.y * inv_r) + 256)
		var b_v: Variant = grid.get(key)
		if b_v == null:
			grid[key] = [i]
		else:
			(b_v as Array).append(i)
	var r2 := link_range * link_range
	for i in n:
		var p2 := positions[i]
		var base := (floori(p2.x * inv_r) + 256) * 4096 + (floori(p2.y * inv_r) + 256)
		for off: int in [-4097, -4096, -4095, -1, 0, 1, 4095, 4096, 4097]:
			var bucket_v: Variant = grid.get(base + off)
			if bucket_v == null:
				continue
			for j_v: Variant in (bucket_v as Array):
				var j: int = int(j_v)
				if j <= i:
					continue
				var dx := p2.x - positions[j].x
				var dy := p2.y - positions[j].y
				if dx * dx + dy * dy <= r2:
					_uf_union(parent, i, j)
	var comps: Dictionary = {}
	for i in n:
		var r := _uf_find(parent, i)
		var c_v: Variant = comps.get(r)
		if c_v == null:
			comps[r] = [i]
		else:
			(c_v as Array).append(i)
	if comps.size() <= 1:
		return true
	var main_root := _uf_find(parent, 0)
	var main_list: Array = comps[main_root]
	var all_attached := true
	for root_v: Variant in comps.keys():
		if int(root_v) == main_root:
			continue
		var comp: Array = comps[root_v]
		var best_d := INF
		var best_a := -1
		var best_b := -1
		for ai_v: Variant in comp:
			var ai: int = int(ai_v)
			var pa := positions[ai]
			for bi_v: Variant in main_list:
				var bi: int = int(bi_v)
				var pb := positions[bi]
				var dx := pa.x - pb.x
				var dy := pa.y - pb.y
				var dd := dx * dx + dy * dy
				if dd < best_d:
					best_d = dd
					best_a = ai
					best_b = bi
		if best_a < 0:
			all_attached = false
			continue
		var apos := positions[best_a]
		var bpos := positions[best_b]
		var dir := apos - bpos
		if dir.length_squared() < 0.0001:
			dir = Vector2.RIGHT.rotated(rng.randf_range(0.0, TAU))
		dir = dir.normalized()
		var d := rng.randf_range(link_range * 0.45, link_range * 0.8)
		var delta := (bpos + dir * d) - apos
		var fits := true
		for ai2_v: Variant in comp:
			var ai2: int = int(ai2_v)
			if (positions[ai2] + delta).length() > DISC_RADIUS - 0.5:
				fits = false
				break
		if not fits:
			for ang_off: float in [PI, PI * 0.5, -PI * 0.5, PI * 0.25, -PI * 0.25]:
				var delta2 := (bpos + dir.rotated(ang_off) * d) - apos
				var fits2 := true
				for ai3_v: Variant in comp:
					var ai3: int = int(ai3_v)
					if (positions[ai3] + delta2).length() > DISC_RADIUS - 0.5:
						fits2 = false
						break
				if fits2:
					delta = delta2
					break
		for ai5_v: Variant in comp:
			var ai5: int = int(ai5_v)
			var np := positions[ai5] + delta
			if np.length() > DISC_RADIUS - 0.5:
				np = np.normalized() * (DISC_RADIUS - 0.5)
			positions[ai5] = np
		# The island is connected to the main component when its anchor still lies within one
		# link range of the main system it was moved toward (clamping at the disc edge or an
		# overlapping island can break this, in which case the next pass repairs it).
		if positions[best_a].distance_squared_to(positions[best_b]) > r2:
			all_attached = false
		main_list.append_array(comp)
	return all_attached

static func _uf_find(parent: Array[int], i: int) -> int:
	var r := i
	while parent[r] != r:
		r = parent[r]
	while parent[i] != r:
		var nxt := parent[i]
		parent[i] = r
		i = nxt
	return r

static func _uf_union(parent: Array[int], a: int, b: int) -> void:
	var ra := _uf_find(parent, a)
	var rb := _uf_find(parent, b)
	if ra != rb:
		parent[rb] = ra

# --- per-system field rules ------------------------------------------------------------------

static func _pick_star_type(u: float) -> String:
	var total := 0.0
	for w: float in STAR_WEIGHTS:
		total += w
	var t := u * total
	for i in STAR_ORDER.size():
		t -= STAR_WEIGHTS[i]
		if t <= 0.0:
			return STAR_ORDER[i]
	return "M"

func _faction_for(pos: Vector2, id: int, gseed: int, srng: RandomNumberGenerator) -> String:
	if id == HOME_ID:
		return "meridian"
	var r := pos.length()
	var ang := pos.angle()
	var quiet_d := pos.distance_to(quiet_center)
	var n1 := _vnoise(pos.x / 58.0 + 11.3, pos.y / 58.0 - 4.7, gseed + 101)
	var n2 := _vnoise(pos.x / 58.0 - 7.1, pos.y / 58.0 + 9.4, gseed + 211)
	var n3 := _vnoise(pos.x / 46.0 + 3.3, pos.y / 46.0 + 1.7, gseed + 307)
	var n4 := _vnoise(pos.x / 40.0 - 5.2, pos.y / 40.0 - 8.8, gseed + 409)
	var n5 := _vnoise(pos.x / 40.0 + 13.9, pos.y / 40.0 - 2.6, gseed + 503)
	var n6 := _vnoise(pos.x / 34.0 - 1.4, pos.y / 34.0 + 12.2, gseed + 601)
	var d_vael := absf(wrapf(ang - 2.35, -PI, PI))
	var d_korrun := absf(wrapf(ang - 4.55, -PI, PI))
	var d_pirate := absf(wrapf(ang - 5.6, -PI, PI))
	var d_swarm := absf(wrapf(ang - 0.85, -PI, PI))

	if r < 34.0:
		# Core: mostly Meridian with small Vael and Korrun pockets.
		if n2 > 0.76:
			return "korrun"
		if n1 > 0.78:
			return "vael"
		return "meridian"

	var rim := r >= 176.0 or quiet_d < quiet_radius
	if rim:
		if quiet_d < quiet_radius * 0.85 and n3 > 0.34:
			return "rust" if n3 > 0.56 or srng.randf() < 0.55 else "none"
		if n4 > 0.66:
			return "swarm"
		if n3 > 0.56:
			return "rust"
		if n1 > 0.66:
			return "vael"
		if n2 > 0.68:
			return "korrun"
		if n5 > 0.58:
			return "none"
		return "rust" if n3 > 0.43 else "meridian"

	# Mid disc: Meridian heartland with Vael / Korrun pockets and a pirate pocket.
	if d_swarm < 0.42 and r > 118.0 and n4 > 0.6:
		return "swarm"
	if d_pirate < 0.55 and r > 104.0 and n3 > 0.52:
		return "rust"
	if d_vael < 0.8 and r > 30.0 and n1 > 0.46:
		return "vael"
	if d_korrun < 0.8 and r > 30.0 and n2 > 0.48:
		return "korrun"
	if n5 > 0.74:
		return "none"
	if n3 > 0.7 and r > 130.0:
		return "rust"
	return "meridian"

func _danger_for(pos: Vector2, faction: String, gseed: int) -> float:
	var r := pos.length()
	var rim := clampf((r - 55.0) / 205.0, 0.0, 1.0)
	var n := _vnoise(pos.x / 42.0 + 2.1, pos.y / 42.0 + 5.6, gseed + 707)
	var d := 0.04 + rim * rim * 0.42 + (n - 0.5) * 0.26
	match faction:
		"rust":
			d += 0.22
		"swarm":
			d += 0.26
		"none":
			d += 0.08
		"meridian":
			d -= 0.08
	if pos.distance_to(quiet_center) < quiet_radius:
		d += 0.12
	return clampf(d, 0.0, 1.0)

func _economy_for(pos: Vector2, faction: String, gseed: int, srng: RandomNumberGenerator, is_home: bool) -> String:
	if is_home:
		return "core"
	if faction == "none" or faction == "swarm":
		if srng.randf() < 0.8:
			return "none"
		return _weighted_pick(["frontier", "mining", "salvage"], [0.5, 0.3, 0.2], srng.randf())
	var r := pos.length()
	var n := _vnoise(pos.x / 38.0 + 9.1, pos.y / 38.0 - 3.4, gseed + 811)
	var u := srng.randf()
	if faction == "rust":
		return _weighted_pick(["salvage", "frontier", "mining", "trade"], [0.4, 0.32, 0.18, 0.1], u)
	if faction == "vael":
		return _weighted_pick(["research", "trade", "refining", "resort"], [0.34, 0.26, 0.22, 0.18], u)
	if faction == "korrun":
		return _weighted_pick(["agricultural", "mining", "industrial", "research"], [0.34, 0.24, 0.22, 0.2], u)
	if r < 62.0 or n > 0.66:
		return _weighted_pick(["core", "trade", "research", "industrial", "resort"], [0.3, 0.24, 0.16, 0.18, 0.12], u)
	if r < 150.0:
		return _weighted_pick(["industrial", "mining", "agricultural", "trade", "refining", "research", "military", "resort"], [0.2, 0.15, 0.14, 0.14, 0.12, 0.09, 0.09, 0.07], u)
	return _weighted_pick(["frontier", "mining", "salvage", "refining", "industrial", "trade", "agricultural"], [0.3, 0.2, 0.16, 0.12, 0.1, 0.07, 0.05], u)

func _planet_count_for(sys_seed: int, is_home: bool) -> int:
	if is_home:
		return 5
	var lo := int(sys_seed & 0x7fffffff)
	var hi := int((sys_seed >> 32) & 0x7fffffff)
	var u := _hash01(lo, hi, 0x3C6E)
	return _weighted_pick_int([0, 1, 2, 3, 4, 5, 6], [0.07, 0.13, 0.2, 0.23, 0.18, 0.13, 0.06], u)

func _station_count_for(faction: String, sys_seed: int, is_home: bool, twist: String) -> int:
	if is_home:
		return 2
	var lo := int(sys_seed & 0x7fffffff)
	var hi := int((sys_seed >> 32) & 0x7fffffff)
	var u := _hash01(lo, hi, 0x1F83)
	if faction == "none" or faction == "swarm":
		if twist == "lighthouse":
			return 1
		return 1 if u < 0.3 else 0
	if twist == "lighthouse":
		return 2 if u < 0.5 else 1
	if u < 0.42:
		return 1
	if u < 0.84:
		return 2
	return 3

# --- naming ----------------------------------------------------------------------------------

func _make_system_name(rng: RandomNumberGenerator, srng: RandomNumberGenerator, pos: Vector2, is_home: bool) -> String:
	var deep: bool = pos.length() > 150.0
	var n_tab: Dictionary = _names
	var prefixes: Array = n_tab.get("deep_space_prefixes", ["KX", "DR", "VX", "QN"])
	if deep and not is_home and srng.randf() < 0.38:
		for attempt in 24:
			var pre := str(prefixes[srng.randi_range(0, prefixes.size() - 1)])
			var nm := "%s-%03d" % [pre, srng.randi_range(100, 999)]
			if not _used_names.has(nm.to_lower()):
				_used_names[nm.to_lower()] = true
				return nm
	for attempt in 60:
		var syl_n := srng.randi_range(2, 4)
		var s := ""
		for i in syl_n:
			s += _syllable(srng)
		var nm2 := s.substr(0, 1).to_upper() + s.substr(1)
		if nm2.length() < 4:
			continue
		if _used_names.has(nm2.to_lower()):
			continue
		_used_names[nm2.to_lower()] = true
		return nm2
	# Extremely unlikely fallback: suffix the rng-derived roman numeral.
	var base := "System"
	var k := 1
	while _used_names.has("%s %d" % [base, k]):
		k += 1
	var fb := "%s %d" % [base, k]
	_used_names[fb.to_lower()] = true
	return fb

func _syllable(rng: RandomNumberGenerator) -> String:
	var tab: Dictionary = _names.get("syllables", {})
	var onsets: Array = tab.get("onsets", ["b", "d", "k", "l", "m", "n", "r", "s", "t", "v", "th", "sh", "br", "kr", "tr"])
	var vowels: Array = tab.get("vowels", ["a", "e", "i", "o", "u", "ae", "ia", "io", "ea", "ou", "au"])
	var codas: Array = tab.get("codas", ["", "", "", "n", "r", "l", "s", "th", "x", "m", "sh", "k"])
	var patterns: Array = tab.get("patterns", ["CV", "CVC", "CV", "CVC", "CVV", "CVCV"])
	var pat := str(patterns[rng.randi_range(0, patterns.size() - 1)])
	var out := ""
	for ch_i in pat.length():
		var ch := pat[ch_i]
		if ch == "C":
			out += str(onsets[rng.randi_range(0, onsets.size() - 1)])
		elif ch == "V":
			out += str(vowels[rng.randi_range(0, vowels.size() - 1)])
	return out

func _make_station_name(srng: RandomNumberGenerator, used: Dictionary, prefix_hint: String = "") -> String:
	var n_tab: Dictionary = _names
	var prefixes: Array = n_tab.get("station_prefixes", ["Lantern", "Harbor", "Bastion", "Anchor", "Halo", "Keel", "Wick"])
	var kinds: Array = n_tab.get("station_kinds", ["Station", "Relay", "Depot", "Dock", "Waypoint"])
	var epithets: Array = n_tab.get("station_epithets", ["High", "Deep", "Old", "Free", "Far"])
	for attempt in 30:
		var a := prefix_hint if (prefix_hint != "" and attempt == 0) else str(prefixes[srng.randi_range(0, prefixes.size() - 1)])
		var b := str(kinds[srng.randi_range(0, kinds.size() - 1)])
		var nm := "%s %s" % [a, b]
		if attempt >= 10:
			nm = "%s %s %s" % [str(epithets[srng.randi_range(0, epithets.size() - 1)]), a, b]
		if not used.has(nm.to_lower()):
			used[nm.to_lower()] = true
			return nm
	return "Station %d" % used.size()

# --- system details --------------------------------------------------------------------------

func system(id: int) -> Dictionary:
	if systems.is_empty():
		return {}
	if id < 0:
		id = 0
	elif id >= systems.size():
		id = systems.size() - 1
	return systems[id]

func system_details(sid: int) -> Dictionary:
	var sys := system(sid)
	if sys.is_empty():
		return {}
	var key := int(sys.get("id", 0))
	if not _details_cache.has(key):
		_details_cache[key] = _generate_details(key, sys)
	return (_details_cache[key] as Dictionary).duplicate(true)

func _generate_details(sid: int, sys: Dictionary) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = int(sys.get("seed", 1)) ^ 0x2545F4914F6CDD1D
	var is_home: bool = sid == HOME_ID
	var star_type := str(sys.get("star_type", "G"))
	var faction := str(sys.get("faction", "none"))
	var twist := str(sys.get("twist", ""))
	var sys_name := str(sys.get("name", "System"))
	var economy := str(sys.get("economy", "none"))
	var n_tab: Dictionary = _names
	var romans: Array = n_tab.get("roman", ["I", "II", "III", "IV", "V", "VI", "VII", "VIII"])
	var moon_letters: Array = n_tab.get("moon_letters", ["a", "b", "c", "d"])
	var lum := float(STAR_LUMINOSITY.get(star_type, 1.0))
	var star_corona := 2400.0 * float(STAR_RADII.get(star_type, 1.0)) * 3.0

	# --- planets ---
	var planet_count := int(sys.get("planet_count", 0))
	if is_home:
		planet_count = maxi(planet_count, 5)
	var gap := rng.randf_range(22000.0, 34000.0)
	var planets: Array = []
	var planets_with_moons := 0
	var prev_orbit := 0.0
	var prev_radius := 0.0
	for i in planet_count:
		# Radius first, then the orbit: adjacent planet discs never overlap and every disc
		# clears the star corona (the smallest inner edge stays well beyond it).
		var radius := rng.randf_range(9000.0, 18000.0)
		if is_home and i == 1:
			radius = rng.randf_range(11500.0, 14200.0)
		var orbit: float
		if i == 0:
			orbit = 48000.0 + rng.randf_range(0.0, 2500.0)
		else:
			# radii (<= 18000 each) + separation (<= 7500) keeps 6 planets inside 268000 px.
			var sep := rng.randf_range(4500.0, 7500.0)
			orbit = prev_orbit + prev_radius + radius + sep
		if orbit > 268000.0:
			orbit = 268000.0
		var pang := rng.randf_range(0.0, TAU)
		var eff := orbit / maxf(lum, 0.4)
		var biome := ""
		if is_home:
			biome = _home_biome(i, rng)
		else:
			biome = _pick_biome(eff, rng)
		prev_orbit = orbit
		prev_radius = radius
		var gravity := clampf(0.62 + (radius - 9000.0) / 9000.0 * 0.82 + rng.randf_range(-0.08, 0.08), 0.6, 1.6)
		var pname := "%s %s" % [sys_name, str(romans[i % romans.size()])]
		if i >= romans.size():
			pname = "%s %d" % [sys_name, i + 1]
		var pseed := _seed64(rng)
		# moons
		var m_count := 0
		var mr := rng.randf()
		if mr < 0.42:
			m_count = 0
		elif mr < 0.80:
			m_count = 1
		else:
			m_count = 2 if i != 1 or not is_home else 2
		var moons: Array = []
		for j in m_count:
			var mseed := _seed64(rng)
			var mrng_seed := mseed ^ 0x7A3B1C9D
			var mrng := RandomNumberGenerator.new()
			mrng.seed = mrng_seed
			var mb := _moon_biome(biome, mrng)
			var mrad := mrng.randf_range(2500.0, 5000.0)
			var mgrav := clampf(0.32 + (mrad - 2500.0) / 2500.0 * 0.42 + mrng.randf_range(-0.04, 0.04), 0.3, 0.95)
			# Moons orbit outside the parent planet's disc (and outside any earlier moon of
			# the same planet) so only the nearby body streams surface terrain.
			var morbit := radius + mrad + mrng.randf_range(2500.0, 6000.0)
			if not moons.is_empty():
				var pm: Dictionary = moons[moons.size() - 1]
				morbit = maxf(morbit, float(pm["orbit"]) + float(pm["radius"]) + mrad + mrng.randf_range(1500.0, 3500.0))
			moons.append({
				"id": j,
				"name": "%s %s" % [pname, str(moon_letters[j % moon_letters.size()])],
				"biome": mb,
				"radius": mrad,
				"orbit": morbit,
				"angle": mrng.randf_range(0.0, TAU),
				"seed_value": mseed,
				"gravity": mgrav,
			})
		if not moons.is_empty():
			planets_with_moons += 1
		var period := clampf(300.0 + eff / 260000.0 * 500.0 + rng.randf_range(-22.0, 22.0), 300.0, 840.0)
		if is_home and i == 1:
			period = 620.0
		var ring := rng.randf() < (0.18 if eff > 110000.0 else 0.08)
		if is_home:
			ring = i == 4
		var desc := _make_description(rng, biome, eff, n_tab)
		planets.append({
			"id": i,
			"name": pname,
			"biome": biome,
			"radius": radius,
			"orbit": orbit,
			"angle": pang,
			"gravity": gravity,
			"seed_value": pseed,
			"moons": moons,
			"orbit_period": period,
			"has_ring": ring,
			"description": desc,
			"is_landable": true,
			"homeworld": is_home and i == HOME_HOMEWORLD_INDEX,
		})
	var moons_share := float(planets_with_moons) / float(maxi(planet_count, 1))
	# Starting system: layout is fixed (same orbits, radii, stations, fields and spawn for every
	# seed), but the planets themselves are seeded from the galaxy seed so terrain, ore and
	# biomes differ per run. The homeworld (index 1) is always a safe verdant world for the first
	# landing lesson.
	if is_home:
		for pi in planets.size():
			var pd: Dictionary = planets[pi]
			var vrng := RandomNumberGenerator.new()
			vrng.seed = hash([seed_value, 0x51554C54, pi])
			var ps_hi := vrng.randi()
			var ps_lo := vrng.randi()
			pd["seed_value"] = ((ps_hi & 0xffffffff) << 32) | (ps_lo & 0xffffffff)
			if pi == HOME_HOMEWORLD_INDEX:
				pd["biome"] = "verdant"
				pd["homeworld"] = true
			else:
				var brng := RandomNumberGenerator.new()
				brng.seed = hash([seed_value, 0x42494F4D, pi])
				var peff := float(pd.get("orbit", 48000.0)) / maxf(lum, 0.4)
				var nb := _pick_biome(peff, brng)
				pd["biome"] = nb
				pd["description"] = _make_description(brng, nb, peff, n_tab)

	# --- stations ---
	var station_count := _station_count_for(faction, int(sys.get("seed", 0)), is_home, twist)
	if is_home:
		station_count = 2
	var stations: Array = []
	var used_station_names: Dictionary = {}
	var anchor: Dictionary = {}
	if not planets.is_empty():
		anchor = planets[clampi(1, 0, planets.size() - 1)]
	for i in station_count:
		var s_ang := rng.randf_range(0.0, TAU)
		var s_off := rng.randf_range(30000.0, 90000.0)
		# Stations sit in open space: at least 520 px clear of every planet disc (the breaker
		# threshold is disc + 320 px) and outside the star corona.
		if i == 0 and not anchor.is_empty():
			var a_ang := float(anchor["angle"])
			var a_orb := float(anchor["orbit"])
			var placed0 := false
			for attempt in 40:
				var d_ang := rng.randf_range(-0.28, 0.28) if attempt < 10 else rng.randf_range(-1.0, 1.0)
				var c_ang := a_ang + d_ang
				var c_off := clampf(a_orb - rng.randf_range(9000.0, 17000.0) - float(attempt) * 350.0, 30000.0, 90000.0)
				if attempt >= 10:
					c_off = rng.randf_range(30000.0, 90000.0)
				var cpos := Vector2(c_off, 0.0).rotated(c_ang)
				if cpos.length() > star_corona + 500.0 and _clear_of_planets(cpos, planets, 520.0):
					s_ang = c_ang
					s_off = c_off
					placed0 = true
					break
			if not placed0:
				for k in 64:
					var c_ang2 := a_ang + TAU * float(k) / 64.0
					for m in 13:
						var c_off2 := 30000.0 + float(m) * 5000.0
						var cpos2 := Vector2(c_off2, 0.0).rotated(c_ang2)
						if cpos2.length() > star_corona + 500.0 and _clear_of_planets(cpos2, planets, 520.0):
							s_ang = c_ang2
							s_off = c_off2
							placed0 = true
							break
					if placed0:
						break
		else:
			var placed := false
			for attempt2 in 40:
				var c_ang3 := rng.randf_range(0.0, TAU)
				var c_off3 := rng.randf_range(30000.0, 90000.0)
				var cpos3 := Vector2(c_off3, 0.0).rotated(c_ang3)
				if cpos3.length() > star_corona + 500.0 and _clear_of_planets(cpos3, planets, 520.0):
					s_ang = c_ang3
					s_off = c_off3
					placed = true
					break
			if not placed:
				for k2 in 128:
					var c_ang4 := TAU * float(k2) / 128.0
					for m2 in 13:
						var c_off4 := 30000.0 + float(m2) * 5000.0
						var cpos4 := Vector2(c_off4, 0.0).rotated(c_ang4)
						if cpos4.length() > star_corona + 500.0 and _clear_of_planets(cpos4, planets, 520.0):
							s_ang = c_ang4
							s_off = c_off4
							placed = true
							break
					if placed:
						break
		# Home station sits a little further in-system so the fixed left-of-station spawn point
		# is clear of the verdant homeworld's atmosphere (opening view: Pathfinder horizontal,
		# Meridian Station dead ahead on the right).
		if is_home and i == 0:
			s_off = maxf(30000.0, s_off - 2400.0)
		s_ang = fposmod(s_ang, TAU)
		var design := "independent"
		match faction:
			"meridian":
				design = "meridian"
			"rust":
				design = "rust"
			"vael":
				design = "vael"
			"korrun":
				design = "korrun"
		if not is_home and design != "independent" and rng.randf() < 0.18:
			design = "independent"
		var st_faction := faction
		if design == "independent":
			st_faction = "none"
		var services: Array = []
		if is_home and i == 0:
			services = SERVICES.duplicate()
		elif i == 0:
			services = ["market", "missions"]
			var pool: Array = ["shipyard", "hangar", "crew", "bar"]
			_shuffle(rng, pool)
			var extra := rng.randi_range(1, 3)
			if design == "independent" or faction == "none":
				extra = mini(extra, 2)
			for k in extra:
				services.append(pool[k])
			_shuffle(rng, services)
		else:
			var pool2: Array = SERVICES.duplicate()
			_shuffle(rng, pool2)
			services = pool2.slice(0, rng.randi_range(2, 4))
		var st_econ := economy
		if i > 0 and rng.randf() < 0.5:
			st_econ = _weighted_pick(["frontier", "trade", "mining", "refining", "none"], [0.28, 0.22, 0.18, 0.16, 0.16], rng.randf())
		var st_name := _make_station_name(rng, used_station_names)
		stations.append({
			"id": i,
			"name": st_name,
			"offset": s_off,
			"angle": s_ang,
			"faction": st_faction,
			"design": design,
			"services": services,
			"economy": st_econ,
		})

	if is_home:
		if stations.size() >= 1:
			stations[0]["name"] = "Meridian Station"
		if stations.size() >= 2:
			stations[1]["name"] = "Kade's Yard"

	# --- asteroid fields (at least one within 70,000 px of the main station) ---
	var field_count := 0
	if is_home:
		field_count = 2
	else:
		var fu := rng.randf()
		if fu < 0.26:
			field_count = 0
		elif fu < 0.72:
			field_count = 1
		else:
			field_count = 2
	var fields: Array = []
	for i in field_count:
		var center := Vector2.ZERO
		var fr := rng.randf_range(900.0, 2600.0)
		var fseed := _seed64(rng)
		var placed := false
		if i == 0 and not stations.is_empty():
			# Field 0 stays within 70,000 px of the main station (existing contract) while
			# clearing every station's hull and the star corona.
			var st0: Dictionary = stations[0]
			var rs := float(st0["offset"])
			var sang := float(st0["angle"])
			var st_pos := Vector2(rs, 0.0).rotated(sang)
			for attempt in 32:
				var delta := rng.randf_range(-0.28, 0.28) if attempt < 16 else rng.randf_range(-0.6, 0.6)
				var rf := clampf(rs + rng.randf_range(26000.0, 44000.0), 60000.0, 188000.0)
				var cand := Vector2(rf, 0.0).rotated(sang + delta)
				if _field_clear(cand, fr, stations, fields, star_corona) and cand.distance_to(st_pos) <= 69000.0:
					center = cand
					placed = true
					break
			if not placed:
				# Deterministic fallback sweep around the main station, then anywhere.
				for k in 48:
					var rf2 := 60000.0 + float(k) * 2600.0
					for m in 36:
						var cand2 := Vector2(rf2, 0.0).rotated(TAU * float(m) / 36.0)
						if _field_clear(cand2, fr, stations, fields, star_corona) and cand2.distance_to(st_pos) <= 69000.0:
							center = cand2
							placed = true
							break
					if placed:
						break
		if not placed:
			for attempt3 in 64:
				var a := rng.randf_range(0.0, TAU)
				var rr := rng.randf_range(60000.0, 195000.0)
				var cand3 := Vector2(rr, 0.0).rotated(a)
				if _field_clear(cand3, fr, stations, fields, star_corona):
					center = cand3
					placed = true
					break
		if not placed:
			for k3 in 48:
				var rr2 := 60000.0 + float(k3) * 2800.0
				for m3 in 36:
					var cand4 := Vector2(rr2, 0.0).rotated(TAU * float(m3) / 36.0)
					if _field_clear(cand4, fr, stations, fields, star_corona):
						center = cand4
						placed = true
						break
				if placed:
					break
		fields.append({
			"id": i,
			"center": center,
			"radius": fr,
			"seed_value": fseed,
		})

	# --- wrecks ---
	var wreck_count := 0
	if is_home:
		wreck_count = 0
	elif twist == "wreck_field":
		wreck_count = 2
	else:
		var wu := rng.randf()
		if wu < 0.55:
			wreck_count = 0
		elif wu < 0.86:
			wreck_count = 1
		else:
			wreck_count = 2
	var wrecks: Array = []
	for i in wreck_count:
		wrecks.append({
			"id": i,
			"offset": rng.randf_range(36000.0, 165000.0),
			"angle": rng.randf_range(0.0, TAU),
			"tier": rng.randi_range(1, 3),
			"seed_value": _seed64(rng),
		})

	# --- anomalies ---
	var anomaly_kinds: Array = []
	if is_home:
		anomaly_kinds.append("signal")
	else:
		if twist == "anomaly_rich":
			anomaly_kinds.append(_pick_anomaly_kind(rng))
			anomaly_kinds.append(_pick_anomaly_kind(rng))
			if rng.randf() < 0.5:
				anomaly_kinds.append(_pick_anomaly_kind(rng))
		elif twist == "quiet":
			anomaly_kinds.append("quiet_pocket")
			if rng.randf() < 0.4:
				anomaly_kinds.append(_pick_anomaly_kind(rng))
		elif twist == "lighthouse":
			anomaly_kinds.append("signal")
			if rng.randf() < 0.5:
				anomaly_kinds.append(_pick_anomaly_kind(rng))
		else:
			var au := rng.randf()
			var ac := 0
			if au < 0.42:
				ac = 0
			elif au < 0.78:
				ac = 1
			elif au < 0.94:
				ac = 2
			else:
				ac = 3
			# The Quiet and the rim are anomaly-rich.
			if pos_len(sys) > 185.0 and rng.randf() < 0.35:
				ac = mini(ac + 1, 3)
			for i in ac:
				anomaly_kinds.append(_pick_anomaly_kind(rng))
	var anomalies: Array = []
	var an_tab: Dictionary = n_tab.get("anomaly_names", {})
	for i in anomaly_kinds.size():
		var kind := str(anomaly_kinds[i])
		var names_list: Array = an_tab.get(kind, ["Unknown Anomaly"])
		var aname := str(names_list[rng.randi_range(0, names_list.size() - 1)])
		anomalies.append({
			"id": i,
			"offset": rng.randf_range(42000.0, 168000.0),
			"angle": rng.randf_range(0.0, TAU),
			"kind": kind,
			"name": aname,
			"seed_value": _seed64(rng),
		})

	# --- spawn / arrival points ---
	var arrival := Vector2(16000.0, 0.0).rotated(rng.randf_range(0.0, TAU))
	var home := arrival
	if not stations.is_empty():
		var st0b: Dictionary = stations[0]
		var st_pos2 := Vector2(float(st0b["offset"]), 0.0).rotated(float(st0b["angle"]))
		arrival = Vector2(16000.0, 0.0).rotated(float(st0b["angle"]) + 0.3)
		var outward := st_pos2.normalized()
		if outward.length_squared() < 0.0001:
			outward = Vector2.RIGHT
		# Home: spawn directly to the left of Meridian Station so the opening view shows the
		# Pathfinder horizontal (nose right) with the station dead ahead, not a diagonal pile.
		var base_ang := PI if is_home else (outward.angle() + 0.9)
		var home_rad := HOME_SPAWN_ORBIT if is_home else 2000.0
		home = st_pos2 + Vector2(home_rad, 0.0).rotated(base_ang)
		# Keep the home spawn in open space near the main station: clear of every planet
		# atmosphere (disc + 18 % + margin) and the star corona.
		if not _home_clear(home, planets, star_corona):
			var found_home := false
			for attempt in 48:
				var cand_h := st_pos2 + Vector2(home_rad, 0.0).rotated(base_ang + TAU * float(attempt + 1) / 48.0)
				if _home_clear(cand_h, planets, star_corona):
					home = cand_h
					found_home = true
					break
			if not found_home:
				# Stay within ~4,100 px of the main station (breaker limit 4,200 px): farther rings
				# clear even a large planet's atmosphere on the side away from the planet.
				for ring in 5:
					var hrad := home_rad + float(ring) * 525.0
					for k in 48:
						var cand_h2 := st_pos2 + Vector2(hrad, 0.0).rotated(base_ang + TAU * float(k) / 48.0)
						if _home_clear(cand_h2, planets, star_corona):
							home = cand_h2
							found_home = true
							break
					if found_home:
						break
			if not found_home:
				# Last resort: anywhere clear of atmospheres at a safe radius from the star.
				for k2 in 128:
					var cand_h3 := Vector2(1.0, 0.0).rotated(TAU * float(k2) / 128.0) * maxf(16000.0, star_corona + 4000.0)
					if _home_clear(cand_h3, planets, star_corona):
						home = cand_h3
						break

	return {
		"id": sid,
		"name": sys_name,
		"planets": planets,
		"moons_share": moons_share,
		"asteroid_fields": fields,
		"stations": stations,
		"wrecks": wrecks,
		"anomalies": anomalies,
		"home": home,
		"arrival": arrival,
		"homeworld_index": HOME_HOMEWORLD_INDEX if is_home else -1,
	}

## True when `pos` is at least `margin` px outside every planet's disc.
static func _clear_of_planets(pos: Vector2, planets: Array, margin: float) -> bool:
	for pv: Variant in planets:
		var p: Dictionary = pv
		var pc := Vector2(float(p.get("orbit", 0.0)), 0.0).rotated(float(p.get("angle", 0.0)))
		if pos.distance_to(pc) <= float(p.get("radius", 0.0)) + margin:
			return false
	return true

## True when `pos` is outside every planet atmosphere (disc + 18 % + margin) and the star corona.
static func _home_clear(pos: Vector2, planets: Array, star_corona: float) -> bool:
	if pos.length() <= star_corona + 400.0:
		return false
	for pv: Variant in planets:
		var p: Dictionary = pv
		var r := float(p.get("radius", 0.0))
		var pc := Vector2(float(p.get("orbit", 0.0)), 0.0).rotated(float(p.get("angle", 0.0)))
		if pos.distance_to(pc) <= r * 1.18 + 150.0:
			return false
	return true

## True when an asteroid field of radius `fr` at `center` stays in the allowed radial band and
## clears every station centre (fr + 400 px), other fields (fr + other + 300 px) and the corona.
static func _field_clear(center: Vector2, fr: float, stations: Array, fields: Array, star_corona: float) -> bool:
	var cl := center.length()
	if cl < 60000.0 or cl > 194999.0 or cl <= star_corona + 500.0:
		return false
	for stv: Variant in stations:
		var st: Dictionary = stv
		var sp := Vector2(float(st.get("offset", 0.0)), 0.0).rotated(float(st.get("angle", 0.0)))
		if center.distance_to(sp) < fr + 400.0:
			return false
	for fv: Variant in fields:
		var f: Dictionary = fv
		if center.distance_to(f.get("center", Vector2.ZERO) as Vector2) < fr + float(f.get("radius", 0.0)) + 300.0:
			return false
	return true

func _home_biome(i: int, rng: RandomNumberGenerator) -> String:
	match i:
		0:
			return "volcanic" if rng.randf() < 0.5 else "barren"
		1:
			return "verdant"
		2:
			return _weighted_pick(["desert", "ocean", "jungle"], [0.4, 0.3, 0.3], rng.randf())
		3:
			return _weighted_pick(["tundra", "jungle", "desert"], [0.5, 0.25, 0.25], rng.randf())
		_:
			return _weighted_pick(["frozen", "barren", "tundra"], [0.55, 0.25, 0.2], rng.randf())

func _pick_biome(eff_orbit: float, rng: RandomNumberGenerator) -> String:
	var odd := rng.randf()
	if odd < 0.16:
		var oddity := _weighted_pick(["toxic", "fungal", "crystal", "machine"], [0.28, 0.26, 0.26, 0.2], rng.randf())
		if BIOME_IDS.has(oddity):
			return oddity
	var u := rng.randf()
	if eff_orbit < 72000.0:
		return _weighted_pick(["volcanic", "barren", "stormlocked", "desert"], [0.34, 0.24, 0.24, 0.18], u)
	if eff_orbit < 150000.0:
		return _weighted_pick(["verdant", "desert", "ocean", "jungle", "tundra", "barren", "volcanic", "frozen"],
			[0.22, 0.16, 0.16, 0.15, 0.13, 0.08, 0.05, 0.05], u)
	return _weighted_pick(["frozen", "barren", "tundra", "crystal"], [0.42, 0.24, 0.2, 0.14], u)

func _moon_biome(planet_biome: String, rng: RandomNumberGenerator) -> String:
	var u := rng.randf()
	if planet_biome == "volcanic" or planet_biome == "stormlocked":
		return _weighted_pick(["barren", "volcanic", "frozen"], [0.5, 0.3, 0.2], u)
	if planet_biome == "frozen" or planet_biome == "tundra":
		return _weighted_pick(["frozen", "barren", "crystal"], [0.48, 0.32, 0.2], u)
	if planet_biome == "crystal" or planet_biome == "machine":
		return _weighted_pick(["barren", "crystal", "frozen"], [0.45, 0.35, 0.2], u)
	return _weighted_pick(["barren", "frozen", "tundra", "crystal"], [0.45, 0.25, 0.2, 0.1], u)

func _pick_anomaly_kind(rng: RandomNumberGenerator) -> String:
	return _weighted_pick(["lens", "quiet_pocket", "cradle", "signal"], [0.28, 0.2, 0.22, 0.3], rng.randf())

func _make_description(rng: RandomNumberGenerator, biome: String, eff: float, n_tab: Dictionary) -> String:
	var desc: Dictionary = n_tab.get("descriptions", {})
	var openers: Array = desc.get("openers", ["A %s %s world"])
	var middles: Array = desc.get("middles", ["whose %s draws surveyors from three sectors"])
	var ends: Array = desc.get("ends", ["."])
	var features: Array = desc.get("features", ["a slow, patient storm the size of a continent"])
	var climate := ""
	if eff < 72000.0:
		var hot: Array = desc.get("climate_hot", ["scorched"])
		climate = str(hot[rng.randi_range(0, hot.size() - 1)])
	elif eff < 150000.0:
		var mild: Array = desc.get("climate_mild", ["temperate"])
		climate = str(mild[rng.randi_range(0, mild.size() - 1)])
	else:
		var cold: Array = desc.get("climate_cold", ["frozen"])
		climate = str(cold[rng.randi_range(0, cold.size() - 1)])
	var bname := biome_display(biome).to_lower()
	var opener_t := str(openers[rng.randi_range(0, openers.size() - 1)])
	opener_t = opener_t.replace("{climate}", climate).replace("{biome}", bname)
	var middle_t := str(middles[rng.randi_range(0, middles.size() - 1)])
	middle_t = middle_t.replace("{feature}", str(features[rng.randi_range(0, features.size() - 1)]))
	var end := str(ends[rng.randi_range(0, ends.size() - 1)])
	return opener_t + " " + middle_t + end

static func biome_display(biome_id: String) -> String:
	var tab: Variant = DB.table("biomes")
	if tab is Dictionary:
		var entry: Variant = (tab as Dictionary).get(biome_id, {})
		if entry is Dictionary:
			var nm := str((entry as Dictionary).get("name", ""))
			if nm != "":
				return nm
	return str(BIOME_NAMES.get(biome_id, biome_id.capitalize()))

# --- queries ---------------------------------------------------------------------------------

func distance_ly(a: int, b: int) -> float:
	if a < 0 or b < 0 or a >= systems.size() or b >= systems.size():
		return INF
	return (systems[a]["pos"] as Vector2).distance_to(systems[b]["pos"] as Vector2)

## Warp fuel needed for a jump: 1, or 2 for jumps longer than 22 ly (and into deep/quiet systems).
func fuel_cost(a: int, b: int) -> int:
	var d := distance_ly(a, b)
	if not is_finite(d):
		return 99
	var cost := 2 if d > LONG_JUMP_LY else 1
	var sys := system(b)
	if not sys.is_empty():
		cost = maxi(cost, int(sys.get("warp_fuel_cost", 1)))
	return cost

func nearest_id(pos: Vector2) -> int:
	var best := 0
	var best_d := INF
	for i in systems.size():
		var d: float = (systems[i]["pos"] as Vector2).distance_squared_to(pos)
		if d < best_d:
			best_d = d
			best = i
	return best

func within_range(from_id: int, warp_range: int) -> Array[int]:
	var out: Array[int] = []
	var radius := warp_range_ly(warp_range)
	if radius <= 0.0 or from_id < 0 or from_id >= systems.size():
		return out
	var origin: Vector2 = systems[from_id]["pos"]
	for i in systems.size():
		if i == from_id:
			continue
		if (systems[i]["pos"] as Vector2).distance_to(origin) <= radius + 0.0001:
			out.append(i)
	out.sort_custom(func(a: int, b: int) -> bool:
		var da: float = (systems[a]["pos"] as Vector2).distance_squared_to(origin)
		var db: float = (systems[b]["pos"] as Vector2).distance_squared_to(origin)
		if da == db:
			return a < b
		return da < db
	)
	return out

func find_by_name(text: String) -> int:
	var key := text.strip_edges().to_lower()
	if key == "":
		return -1
	if by_name.has(key):
		return int(by_name[key])
	for i in systems.size():
		if str(systems[i]["name"]).to_lower().find(key) >= 0:
			return i
	return -1

func summary() -> Dictionary:
	var star_types: Dictionary = {}
	var factions: Dictionary = {}
	var economies: Dictionary = {}
	for s: Dictionary in systems:
		var st := str(s["star_type"])
		star_types[st] = int(star_types.get(st, 0)) + 1
		var fa := str(s["faction"])
		factions[fa] = int(factions.get(fa, 0)) + 1
		var ec := str(s["economy"])
		economies[ec] = int(economies.get(ec, 0)) + 1
	return {"total": systems.size(), "star_types": star_types, "factions": factions, "economies": economies}

func economy_info(economy_id: String) -> Dictionary:
	var e: Variant = _economies.get(economy_id, {})
	if e is Dictionary and not (e as Dictionary).is_empty():
		return e as Dictionary
	return {"id": economy_id, "name": economy_id.capitalize(), "desc": "", "price_modifiers": {"buy": 1.0, "sell": 1.0}, "exports": [], "imports": []}

# --- progress --------------------------------------------------------------------------------

func mark_visited(sid: int) -> void:
	if sid >= 0 and sid < systems.size():
		visited[sid] = true

func is_visited(sid: int) -> bool:
	return visited.has(sid)

func record_known_stations(sid: int, details: Dictionary, only_main: bool = true) -> void:
	var names: Array = []
	var stations: Array = details.get("stations", [])
	var limit := 1 if only_main else stations.size()
	for i in mini(limit, stations.size()):
		var st: Dictionary = stations[i]
		names.append(str(st.get("name", "")))
	if not names.is_empty():
		var prev: Array = known_stations.get(sid, [])
		for nm: String in names:
			if not prev.has(nm):
				prev.append(nm)
		known_stations[sid] = prev

func station_known(sid: int, station_name: String) -> bool:
	var arr: Variant = known_stations.get(sid, [])
	return arr is Array and (arr as Array).has(station_name)

# --- helpers ---------------------------------------------------------------------------------

static func pos_len(sys: Dictionary) -> float:
	return (sys.get("pos", Vector2.ZERO) as Vector2).length()

func _seed64(rng: RandomNumberGenerator) -> int:
	var hi := rng.randi()
	var lo := rng.randi()
	return ((hi & 0xffffffff) << 32) | (lo & 0xffffffff)

static func _shuffle(rng: RandomNumberGenerator, arr: Array) -> void:
	for i in range(arr.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var tmp: Variant = arr[i]
		arr[i] = arr[j]
		arr[j] = tmp

static func _weighted_pick(items: Array, weights: Array, u: float) -> String:
	var total := 0.0
	for w_v: Variant in weights:
		total += float(w_v)
	var t := clampf(u, 0.0, 0.999999) * total
	for i in items.size():
		t -= float(weights[i])
		if t <= 0.0:
			return str(items[i])
	return str(items[items.size() - 1])

static func _weighted_pick_int(items: Array, weights: Array, u: float) -> int:
	var total := 0.0
	for w_v: Variant in weights:
		total += float(w_v)
	var t := clampf(u, 0.0, 0.999999) * total
	for i in items.size():
		t -= float(weights[i])
		if t <= 0.0:
			return int(items[i])
	return int(items[items.size() - 1])

static func _hash01(ix: int, iy: int, sd: int) -> float:
	var h: int = (ix * 374761393 + iy * 668265263 + (sd & 0x7fffffff) * 1442695041) & 0x7fffffff
	h = ((h ^ (h >> 13)) * 1274126177) & 0x7fffffff
	h = (h ^ (h >> 16)) & 0x7fffffff
	return float(h & 0xffff) / 65535.0

static func _vnoise(x: float, y: float, sd: int) -> float:
	var x0 := floori(x)
	var y0 := floori(y)
	var fx := x - float(x0)
	var fy := y - float(y0)
	fx = fx * fx * (3.0 - 2.0 * fx)
	fy = fy * fy * (3.0 - 2.0 * fy)
	var a := _hash01(x0, y0, sd)
	var b := _hash01(x0 + 1, y0, sd)
	var c := _hash01(x0, y0 + 1, sd)
	var d := _hash01(x0 + 1, y0 + 1, sd)
	return lerpf(lerpf(a, b, fx), lerpf(c, d, fx), fy)
