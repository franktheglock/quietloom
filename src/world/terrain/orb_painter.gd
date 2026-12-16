class_name OrbPainter
extends RefCounted
## Orbit-view planet disc: procedural 256x256 pixel-art texture (RGB albedo + alpha height)
## generated at runtime and cached per (seed, biome), shaded by a small sphere-lit shader
## (terminator, normal detail from the height channel, specular crescent, atmosphere rim),
## plus a shared additive radial halo texture for the atmosphere glow.

const TEX_SIZE := 256
const GRID := 128
const HALO_SIZE := 128
const HALO_RATIO := 0.72
const CACHE_LIMIT := 96

const ORB_SHADER := """
shader_type canvas_item;
uniform vec2 sun_dir = vec2(0.6, -0.8);

void fragment() {
	vec4 t = texture(TEXTURE, UV);
	if (t.a <= 0.004) {
		discard;
	}
	vec2 d = UV - vec2(0.5);
	float r2 = dot(d, d) * 4.0;
	if (r2 > 1.0) {
		discard;
	}
	float nz = sqrt(max(1.0 - r2, 0.0));
	vec2 texel = TEXTURE_PIXEL_SIZE;
	float hx = texture(TEXTURE, UV + vec2(texel.x, 0.0)).a - texture(TEXTURE, UV - vec2(texel.x, 0.0)).a;
	float hy = texture(TEXTURE, UV + vec2(0.0, texel.y)).a - texture(TEXTURE, UV - vec2(0.0, texel.y)).a;
	vec3 n = normalize(vec3(d.x * 1.5 - hx * 2.4, d.y * 1.5 - hy * 2.4, nz));
	vec3 l = normalize(vec3(sun_dir.x, sun_dir.y, 0.5));
	float ndl = dot(n, l);
	float day = smoothstep(-0.16, 0.34, ndl);
	vec3 albedo = t.rgb;
	vec3 lit = albedo * (0.18 + 0.95 * day);
	vec3 night = albedo * vec3(0.06, 0.09, 0.2);
	vec3 col = mix(night, lit, smoothstep(0.0, 0.4, day));
	vec3 hvec = normalize(l + vec3(0.0, 0.0, 1.0));
	float spec = pow(max(dot(n, hvec), 0.0), 26.0);
	col += vec3(0.55, 0.68, 0.85) * spec * 0.3 * day;
	float rim = pow(1.0 - nz, 3.0);
	col += vec3(0.35, 0.5, 0.85) * rim * (0.12 + 0.5 * day);
	COLOR = vec4(col, 1.0);
}
"""

static var _cache: Dictionary = {}
static var _shader: Shader = null
static var _halo_tex: ImageTexture = null
static var _dither: PackedFloat32Array = PackedFloat32Array()

static func _ensure_dither() -> void:
	if _dither.size() == 4096:
		return
	var d := PackedFloat32Array()
	d.resize(4096)
	var st: int = 0x13579BDF
	for i in 4096:
		st = (st * 1664525 + 1013904223) & 0xFFFFFFFF
		d[i] = float((st >> 16) & 0xFF) * (1.0 / 255.0)
	_dither = d

static func get_shader() -> Shader:
	if _shader == null:
		_shader = Shader.new()
		_shader.code = ORB_SHADER
	return _shader

static func halo_texture() -> ImageTexture:
	if _halo_tex != null:
		return _halo_tex
	var img := Image.create(HALO_SIZE, HALO_SIZE, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.0, 0.0, 0.0, 0.0))
	var half := float(HALO_SIZE) * 0.5
	for py in HALO_SIZE:
		for px in HALO_SIZE:
			var dx := (float(px) + 0.5 - half) / half
			var dy := (float(py) + 0.5 - half) / half
			var rr := sqrt(dx * dx + dy * dy)
			var a := 0.0
			if rr > 0.5 and rr < 1.0:
				var k := 1.0 - absf(rr - (HALO_RATIO + 0.04)) / 0.2
				if k > 0.0:
					a = k * k * k * 0.42
			if a > 0.003:
				img.set_pixel(px, py, Color(1.0, 1.0, 1.0, a))
	_halo_tex = ImageTexture.create_from_image(img)
	return _halo_tex

static func orb_texture(seed_value: int, biome_id: String, biome: Dictionary) -> ImageTexture:
	var key := "%d:%s" % [seed_value, biome_id]
	if _cache.has(key):
		return _cache[key]
	if _cache.size() >= CACHE_LIMIT:
		_cache.clear()
	var tex := _build_texture(seed_value, biome)
	_cache[key] = tex
	return tex

static func cache_size() -> int:
	return _cache.size()

static func _build_texture(seed_value: int, biome: Dictionary) -> ImageTexture:
	_ensure_dither()
	var cn := FastNoiseLite.new()
	cn.seed = seed_value & 0x7FFFFFFF
	cn.noise_type = FastNoiseLite.TYPE_VALUE
	cn.frequency = 0.024
	cn.fractal_type = FastNoiseLite.FRACTAL_FBM
	cn.fractal_octaves = 3
	cn.fractal_gain = 0.5
	cn.fractal_lacunarity = 2.0
	cn.domain_warp_enabled = true
	cn.domain_warp_type = FastNoiseLite.DOMAIN_WARP_SIMPLEX
	cn.domain_warp_frequency = 0.011
	cn.domain_warp_amplitude = 34.0
	cn.domain_warp_fractal_type = FastNoiseLite.DOMAIN_WARP_FRACTAL_NONE
	var ca_v: Array = biome.get("color", [0.3, 0.5, 0.3])
	var cb_v: Array = biome.get("color2", [0.5, 0.6, 0.4])
	var at_v: Array = biome.get("atmo_color", [0.5, 0.7, 1.0])
	var col_a := Color(float(ca_v[0]), float(ca_v[1]), float(ca_v[2]))
	var col_b := Color(float(cb_v[0]), float(cb_v[1]), float(cb_v[2]))
	var atmo := Color(float(at_v[0]), float(at_v[1]), float(at_v[2]))
	var ocean_col := atmo * 0.42
	var ice_col := Color(0.9, 0.95, 1.0)
	var phase := TerrainGen.hash01(seed_value, 409, 3) * TAU
	var seed_off := TerrainGen.hash01(seed_value, 811, 5) * 30.0
	var ocean_mix := clampf(float(biome.get("water_level", 0.12)) * 2.2, 0.1, 0.65)
	var ocean_t := 0.40 + ocean_mix * 0.12
	var bytes := PackedByteArray()
	bytes.resize(GRID * GRID * 4)
	bytes.fill(0)
	var dith := _dither
	var c_ar := col_a.r
	var c_ag := col_a.g
	var c_ab := col_a.b
	var c_br := col_b.r
	var c_bg := col_b.g
	var c_bb := col_b.b
	var half := float(GRID) * 0.5
	for gy in GRID:
		var gv := (float(gy) + 0.5 - half) / half
		for gx in GRID:
			var gu := (float(gx) + 0.5 - half) / half
			var r2 := gu * gu + gv * gv
			if r2 > 1.0:
				continue
			var nz := sqrt(1.0 - r2)
			var lon := atan2(gu, nz)
			var lat := asin(clampf(gv, -1.0, 1.0))
			var sx := lon * 46.0 + seed_off * 5.0
			var sy := lat * 44.0 + seed_off * 2.0
			var cont := cn.get_noise_2d(sx, sy) * 0.5 + 0.5
			var band := sin(lat * 5.2 + cont * 3.0 + phase) * 0.5 + 0.5
			var tt := clampf((cont - 0.40) / 0.28, 0.0, 1.0)
			tt = tt * tt * (3.0 - 2.0 * tt)
			var cr := c_ar + (c_br - c_ar) * tt
			var cg := c_ag + (c_bg - c_ag) * tt
			var cb := c_ab + (c_bb - c_ab) * tt
			var bk := band * 0.28
			cr += (c_br - cr) * bk
			cg += (c_bg - cg) * bk
			cb += (c_bb - cb) * bk
			if cont < ocean_t:
				cr += (ocean_col.r - cr) * 0.5
				cg += (ocean_col.g - cg) * 0.5
				cb += (ocean_col.b - cb) * 0.5
			var av := absf(gv)
			if av > 0.76:
				var cap := clampf((av - 0.76) / 0.19, 0.0, 1.0)
				cap = cap * cap * (3.0 - 2.0 * cap) * 0.65
				cr += (ice_col.r - cr) * cap
				cg += (ice_col.g - cg) * cap
				cb += (ice_col.b - cb) * cap
			var h := clampf(0.4 + (cont - 0.5) * 1.1 + (band - 0.5) * 0.15, 0.2, 1.0)
			var gi := gy * GRID + gx
			var dn := (dith[gi & 4095] - 0.5) * 0.045
			var bi := gi * 4
			bytes[bi] = clampi(int((cr + dn) * 255.0), 0, 255)
			bytes[bi + 1] = clampi(int((cg + dn) * 255.0), 0, 255)
			bytes[bi + 2] = clampi(int((cb + dn) * 255.0), 0, 255)
			bytes[bi + 3] = clampi(int(h * 255.0), 1, 255)
	var img := Image.create_from_data(GRID, GRID, false, Image.FORMAT_RGBA8, bytes)
	img.resize(TEX_SIZE, TEX_SIZE, Image.INTERPOLATE_NEAREST)
	return ImageTexture.create_from_image(img)
