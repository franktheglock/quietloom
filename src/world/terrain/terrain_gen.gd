class_name TerrainGen
extends RefCounted
## Pure deterministic terrain model for one planet. Tile coordinates are relative to the
## planet's tile grid origin (world px = origin + tile * 16). Everything is a function of
## (seed, biome, tile); nothing depends on previously generated chunks.

const TILE_PX := 16.0
const CHUNK_TILES := 32
const INV_255 := 0.00392156862745098

# Tuning constants (see tests/suites/test_terrain.gd for the measured distributions).
const SEA_BASE := -0.272    # sea threshold at water_level 0
const SEA_SLOPE := 0.64     # extra sea threshold per 1.0 of water_level
const WALL_LEVEL := 0.135   # elevation threshold for rock highlands (~14 % of land)
const ORE_LEVEL := 0.455    # ore noise threshold (~6 % of tiles)
const LANDMARK_CHANCE := 8  # out of 1024 2x2-tile cells (~0.8 % landmark tiles)
const RIM_DEPTH := 0.85
const RIM_SHARE := 0.45     # share of the liquid budget spent on the outer rim
const GROUND_HEIGHT_HI := 9.0
const GROUND_HEIGHT_LO := -5.0

var seed_value: int = 1
var biome: Dictionary = {}
var biome_id: String = ""
var radius: float = 9000.0
var origin: Vector2 = Vector2.ZERO

var ground_ids: PackedInt32Array = PackedInt32Array()
var dirt_id: int = 0
var wall_id: int = 0
var liquid_id: int = 0
var dug_id: int = 0
var special_id: int = 0
var special_solid: bool = false
var ore_ids: PackedInt32Array = PackedInt32Array()
var water_level: float = 0.12
var sea_level: float = -0.15
var rim_start: float = 0.96
var rim_end: float = 0.99
var clearings: Array = []          # Array of {tx:int, ty:int, r:float} in tile coordinates

var _elev: FastNoiseLite = null      # domain-warped 4-octave fBm elevation
var _ore_n: FastNoiseLite = null     # ore vein mask
var _moist_n: FastNoiseLite = null   # ground variety
var _noise_ready: bool = false
var _color_a: Color = Color(0.3, 0.5, 0.3)
var _color_b: Color = Color(0.5, 0.6, 0.4)
var _liquid_col: Color = Color(0.2, 0.45, 0.8)
var _wall_col: Color = Color(0.5, 0.5, 0.5)
var _ground_col: Color = Color(0.4, 0.5, 0.4)

func _init(p_seed: int = 1, p_biome: Dictionary = {}, p_radius: float = 9000.0) -> void:
	seed_value = p_seed
	biome = p_biome
	biome_id = str(p_biome.get("id", ""))
	radius = maxf(p_radius, 64.0)
	_build_noise()
	_resolve_tiles()
	water_level = clampf(float(biome.get("water_level", 0.12)), 0.0, 0.3)
	sea_level = SEA_BASE + SEA_SLOPE * water_level
	var rim_share := water_level * RIM_SHARE
	# Always keep a visible liquid rim band inside the disc (even for water_level 0 biomes);
	# with RIM_DEPTH = 0.85 every tile whose centre lies at >= 0.999 R is below sea level.
	rim_start = minf(1.0 - (1.0 - sqrt(maxf(1.0 - rim_share, 0.0))), 0.97)
	rim_end = 1.0
	var cc: Array = biome.get("color", [0.3, 0.5, 0.3])
	var c2: Array = biome.get("color2", [0.5, 0.6, 0.4])
	_color_a = Color(float(cc[0]), float(cc[1]), float(cc[2]))
	_color_b = Color(float(c2[0]), float(c2[1]), float(c2[2]))
	_liquid_col = _tile_color(liquid_id, _color_a)
	_wall_col = _tile_color(wall_id, _color_a)
	_ground_col = _tile_color(ground_ids[0] if ground_ids.size() > 0 else dirt_id, _color_a)

static func _tile_color(id: int, fallback: Color) -> Color:
	var d := DB.tile(id)
	var arr: Variant = d.get("color", null)
	if arr is Array and (arr as Array).size() >= 3:
		return Color(float(arr[0]), float(arr[1]), float(arr[2]))
	return fallback

func _resolve_tiles() -> void:
	var ground_keys: Array = biome.get("ground", ["dirt"])
	ground_ids.clear()
	for k_v: Variant in ground_keys:
		var id := DB.tile_id(str(k_v))
		if id > 0:
			ground_ids.append(id)
	dirt_id = DB.tile_id(str(biome.get("dirt", "dirt")))
	if dirt_id <= 0:
		dirt_id = ground_ids[0] if ground_ids.size() > 0 else DB.tile_id("dirt")
	if ground_ids.is_empty():
		ground_ids.append(dirt_id)
	wall_id = DB.tile_id(str(biome.get("wall", "rock")))
	if wall_id <= 0:
		wall_id = DB.tile_id("rock")
	liquid_id = DB.tile_id(str(biome.get("liquid", "water")))
	if liquid_id <= 0:
		liquid_id = DB.tile_id("water")
	dug_id = DB.tile_id(str(biome.get("dug", "dirt")))
	if dug_id <= 0:
		dug_id = dirt_id
	special_id = DB.tile_id(str(biome.get("special", "ruin_glyph")))
	special_solid = special_id > 0 and (TileWorld.flags_of(special_id) & C.T_SOLID) != 0
	ore_ids.clear()
	for r_v: Variant in biome.get("ore", []):
		var oid := ore_tile_for_resource(str(r_v))
		if oid > 0 and not ore_ids.has(oid):
			ore_ids.append(oid)
	if ore_ids.is_empty():
		ore_ids.append(DB.tile_id("ore_ferrite"))

static func ore_tile_for_resource(res_id: String) -> int:
	match res_id:
		"ferrite_ore":
			return DB.tile_id("ore_ferrite")
		"copper_ore":
			return DB.tile_id("ore_copper")
		"titanium_ore":
			return DB.tile_id("ore_titanium")
		"sulfur":
			return DB.tile_id("ore_sulfur")
		"lumen_crystal":
			return DB.tile_id("ore_crystal")
		"water_ice":
			return DB.tile_id("ore_ice")
		"carbon":
			return DB.tile_id("ore_carbon")
	return 0

# --- hashing / noise ------------------------------------------------------------------------

static func hash_int(a: int, b: int = 0, c: int = 0) -> int:
	var h: int = (a * 0x9E3779B1) ^ (b * 0x85EBCA77) ^ (c * 0x2C1B3C6D)
	h = (h ^ (h >> 15)) & 0x7fffffff
	h = (h * 0x2C1B3C6D) & 0x7fffffff
	h = (h ^ (h >> 12)) & 0x7fffffff
	h = (h * 0x297A2D39) & 0x7fffffff
	return (h ^ (h >> 15)) & 0x7fffffff

## Deterministic float in [0, 1) from up to three integer keys.
static func hash01(a: int, b: int = 0, c: int = 0) -> float:
	return float(hash_int(a, b, c)) * (1.0 / 2147483648.0)

func _build_noise() -> void:
	_noise_ready = true
	var s := seed_value & 0x7FFFFFFF
	_elev = FastNoiseLite.new()
	_elev.seed = s
	_elev.noise_type = FastNoiseLite.TYPE_VALUE
	_elev.frequency = 0.016
	_elev.fractal_type = FastNoiseLite.FRACTAL_FBM
	_elev.fractal_octaves = 4
	_elev.fractal_gain = 0.5
	_elev.fractal_lacunarity = 2.0
	_elev.domain_warp_enabled = true
	_elev.domain_warp_type = FastNoiseLite.DOMAIN_WARP_SIMPLEX
	_elev.domain_warp_frequency = 0.011
	_elev.domain_warp_amplitude = 22.0
	_elev.domain_warp_fractal_type = FastNoiseLite.DOMAIN_WARP_FRACTAL_NONE
	_ore_n = FastNoiseLite.new()
	_ore_n.seed = s ^ 0x5A17
	_ore_n.noise_type = FastNoiseLite.TYPE_VALUE
	_ore_n.frequency = 0.115
	_ore_n.fractal_type = FastNoiseLite.FRACTAL_FBM
	_ore_n.fractal_octaves = 2
	_ore_n.fractal_gain = 0.45
	_moist_n = FastNoiseLite.new()
	_moist_n.seed = s ^ 0x3C6E
	_moist_n.noise_type = FastNoiseLite.TYPE_VALUE
	_moist_n.frequency = 0.052
	_moist_n.fractal_type = FastNoiseLite.FRACTAL_NONE

## Smooth 2D value noise in 0..1 (used by the orb painter for spherical fields).
func field_noise(x: float, y: float, off: int = 0) -> float:
	return _moist_n.get_noise_2d(x * (12.0 + float(off)), y * (12.0 + float(off))) * 0.5 + 0.5

func _in_clearing(tx: int, ty: int) -> bool:
	for cl_v: Variant in clearings:
		var cl: Dictionary = cl_v
		var dx := float(tx - int(cl["tx"]))
		var dy := float(ty - int(cl["ty"]))
		var r := float(cl["r"])
		if dx * dx + dy * dy <= r * r:
			return true
	return false

func _ground_base(tx: int, ty: int) -> int:
	var mo := _moist_n.get_noise_2d(float(tx), float(ty))
	if mo > 0.26 and ground_ids.size() > 1:
		return ground_ids[1]
	if mo < -0.45:
		return dirt_id
	return ground_ids[0]

## Signed normalized elevation (~-0.5..0.5) including the rim drop toward the disc edge.
func elevation_at(tx: int, ty: int) -> float:
	var cx := (float(tx) + 0.5) * TILE_PX - radius
	var cy := (float(ty) + 0.5) * TILE_PX - radius
	var inv_r := 1.0 / radius
	var ux := cx * inv_r
	var uy := cy * inv_r
	var u2 := ux * ux + uy * uy
	if u2 > 1.0:
		return -1.0
	# clearings are flattened a little above sea level
	if not clearings.is_empty() and _in_clearing(tx, ty):
		return sea_level + 0.25
	var e := _elev.get_noise_2d(float(tx), float(ty)) * 0.5
	var u := sqrt(u2)
	if u > rim_start:
		var k := clampf((u - rim_start) / maxf(rim_end - rim_start, 0.0001), 0.0, 1.0)
		e -= k * k * (3.0 - 2.0 * k) * RIM_DEPTH
	return e

## Tile id at planet grid tile coordinates (tx, ty). Outside the disc this is 0 (space).
func tile_id(tx: int, ty: int) -> int:
	var cx := (float(tx) + 0.5) * TILE_PX - radius
	var cy := (float(ty) + 0.5) * TILE_PX - radius
	var d2 := cx * cx + cy * cy
	var r2 := radius * radius
	if d2 > r2:
		return 0
	if not clearings.is_empty() and _in_clearing(tx, ty):
		return _ground_base(tx, ty)
	# domain-warped 4-octave fBm elevation (FastNoiseLite does the warp + octaves natively)
	var e := _elev.get_noise_2d(float(tx), float(ty)) * 0.5
	var u := sqrt(d2) / radius
	if u > rim_start:
		var k := clampf((u - rim_start) / maxf(rim_end - rim_start, 0.0001), 0.0, 1.0)
		e -= k * k * (3.0 - 2.0 * k) * RIM_DEPTH
	if e < sea_level:
		return liquid_id
	# rock walls: highlands of the same elevation field (clustered by construction)
	if e > WALL_LEVEL:
		return wall_id
	# clustered ore veins with a high-frequency mask
	if not ore_ids.is_empty():
		var on := _ore_n.get_noise_2d(float(tx), float(ty))
		if on > ORE_LEVEL:
			# contiguous 8x8-tile patches pick the resource this vein carries
			var oi := (hash_int(seed_value, tx >> 3, ty >> 3) & 0x7FFFFFFF) % ore_ids.size()
			return ore_ids[oi]
	# rare landmark tiles: small deterministic 2x2 tile patches scattered over the ground
	if special_id > 0:
		var lh := (((tx >> 1) * 73856093) ^ ((ty >> 1) * 19349663) ^ seed_value) & 1023
		if lh < LANDMARK_CHANCE:
			return special_id
	return _ground_base(tx, ty)

## Generates one 32x32 chunk into a PackedByteArray (row-major, ty-major).
func generate_chunk(cc: Vector2i) -> PackedByteArray:
	var ct := CHUNK_TILES
	var out := PackedByteArray()
	out.resize(ct * ct)
	var ox := cc.x * ct
	var oy := cc.y * ct
	var i := 0
	for ly in ct:
		var ty := oy + ly
		for lx in ct:
			out[i] = tile_id(ox + lx, ty)
			i += 1
	return out

## True when the tile lies below the liquid level (mining it floods with liquid).
func is_basin(tx: int, ty: int) -> bool:
	return elevation_at(tx, ty) < sea_level + 0.02

## Pseudo terrain height in px used when resting a landed vessel on the ground.
func surface_height_px(tx: int, ty: int) -> float:
	var e := elevation_at(tx, ty)
	var n := clampf((e - sea_level) * 3.0, 0.0, 1.0)
	return lerpf(GROUND_HEIGHT_LO, GROUND_HEIGHT_HI, n)

## Biome palette colour at a world position (matches the streamed terrain logic).
func palette_color_at(wx: float, wy: float) -> Color:
	var tx_f := (wx - origin.x) / TILE_PX
	var ty_f := (wy - origin.y) / TILE_PX
	var cx := tx_f * TILE_PX - radius
	var cy := ty_f * TILE_PX - radius
	var u2 := (cx * cx + cy * cy) / (radius * radius)
	if u2 > 1.0:
		return Color(0.02, 0.025, 0.05)
	var e := _elev.get_noise_2d(tx_f, ty_f) * 0.5
	var u := sqrt(u2)
	if u > rim_start:
		var k := clampf((u - rim_start) / maxf(rim_end - rim_start, 0.0001), 0.0, 1.0)
		e -= k * k * (3.0 - 2.0 * k) * RIM_DEPTH
	if e < sea_level:
		return _liquid_col.lerp(_color_a, 0.15)
	if e > WALL_LEVEL + 0.02:
		return _wall_col.lerp(_color_b, 0.15)
	var mo := _moist_n.get_noise_2d(tx_f, ty_f) * 0.5 + 0.5
	return _color_a.lerp(_color_b, smoothstep(0.2, 0.8, mo))
