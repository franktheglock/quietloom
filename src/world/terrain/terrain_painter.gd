class_name TerrainPainter
extends RefCounted
## Procedural pixel-art terrain tiles. A shared static atlas holds 16x16 tile patterns for
## every tile id (4 brightness jitters x 4 edge-shadow combinations); chunk textures are
## assembled by blitting tiles from the atlas into a 512x512 RGBA8 image (C++ blit_rect), and
## liquid tiles animate through a small shared canvas_item shader.

const TILE := 16
const CHUNK := 32
const CHUNK_PX := 512
const ATLAS_COLS := 80
const VARIANTS := 16
const JITTERS := [0.925, 0.97, 1.0, 1.04]

const ORE_ROCK := Color(0.33, 0.31, 0.3)
const LIQUID_KEYS := ["water", "lava", "acid", "tar", "mercury"]

static var _atlas: Image = null
static var _atlas_ids: Dictionary = {}
static var _shader: Shader = null
static var _blank_mask: ImageTexture = null
static var _blank_mask_img: Image = null
static var _liquid_flags: PackedByteArray = PackedByteArray()

static func _pi(id: int, px: int, py: int, salt: int = 0) -> int:
	var h: int = (px * 374761393 + py * 668265263 + id * 2147483647 + salt * 3266489917) & 0x7fffffff
	h = ((h ^ (h >> 13)) * 1274126177) & 0x7fffffff
	return (h ^ (h >> 16)) & 0x7fffffff

static func _pf(id: int, px: int, py: int, salt: int = 0) -> float:
	return float(_pi(id, px, py, salt)) * (1.0 / 2147483648.0)

static func _shade(c: Color, k: float) -> Color:
	return Color(clampf(c.r * k, 0.0, 1.0), clampf(c.g * k, 0.0, 1.0), clampf(c.b * k, 0.0, 1.0), 1.0)

static func _tone(c: Color, other: Color, t: float) -> Color:
	return Color(lerpf(c.r, other.r, t), lerpf(c.g, other.g, t), lerpf(c.b, other.b, t), 1.0)

static func _ensure_atlas() -> void:
	if _atlas != null:
		return
	_atlas = Image.create(ATLAS_COLS * TILE, VARIANTS * TILE, false, Image.FORMAT_RGBA8)
	_atlas.fill(Color(0.0, 0.0, 0.0, 0.0))

static func _ensure_tile(id: int) -> void:
	if _atlas_ids.has(id):
		return
	_ensure_atlas()
	_atlas_ids[id] = true
	if id <= 0 or id >= ATLAS_COLS:
		return
	var def := DB.tile(id)
	var key := str(def.get("key", ""))
	var col_v: Variant = def.get("color", [0.5, 0.5, 0.5])
	var base := Color(0.5, 0.5, 0.5)
	if col_v is Array and (col_v as Array).size() >= 3:
		base = Color(float(col_v[0]), float(col_v[1]), float(col_v[2]))
	# compute the 16x16 base pattern once, then derive the 16 variants (4 jitter x 4 edges)
	var cols := PackedColorArray()
	cols.resize(256)
	for py in TILE:
		for x in TILE:
			cols[py * TILE + x] = _pattern(key, id, base, x, py)
	var all := PackedByteArray()
	all.resize(VARIANTS * 1024)
	for jitter in 4:
		var jm: float = JITTERS[jitter]
		for e in 4:
			var off := (jitter * 4 + e) * 1024
			for i in 256:
				var c := _shade(cols[i], jm)
				var px_i := i & 15
				var py_i := i >> 4
				if e != 0:
					if (e & 1) != 0 and py_i >= TILE - 2:
						c = _shade(c, 0.84 if py_i == TILE - 2 else 0.72)
					if (e & 2) != 0 and px_i >= TILE - 2:
						c = _shade(c, 0.86 if px_i == TILE - 2 else 0.75)
				var bi := off + i * 4
				all[bi] = int(c.r * 255.0 + 0.5)
				all[bi + 1] = int(c.g * 255.0 + 0.5)
				all[bi + 2] = int(c.b * 255.0 + 0.5)
				all[bi + 3] = 255
	var strip := Image.create_from_data(TILE, VARIANTS * TILE, false, Image.FORMAT_RGBA8, all)
	for v in VARIANTS:
		_atlas.blit_rect(strip, Rect2i(0, v * TILE, TILE, TILE), Vector2i(id * TILE, v * TILE))

static func _pattern(key: String, id: int, base: Color, x: int, y: int) -> Color:
	var n := _pf(id, x, y, 1)
	var n2 := _pf(id, x, y, 2)
	var c := base
	match key:
		"grass":
			c = _shade(base, 0.84 + 0.3 * n)
			if _pf(id, x, y, 3) > 0.87:
				c = _tone(c, Color(0.66, 0.88, 0.42), 0.34)
			if y == 0 and _pf(id, x, y, 4) > 0.6:
				c = _tone(c, Color(0.78, 0.94, 0.52), 0.22)
		"moss":
			c = _shade(base, 0.8 + 0.34 * _pf(id, x >> 1, y >> 1, 5))
			if n > 0.88:
				c = _tone(c, Color(0.48, 0.78, 0.55), 0.3)
		"dirt":
			c = _shade(base, 0.86 + 0.24 * n)
			if n2 > 0.9:
				c = _tone(c, Color(0.72, 0.6, 0.46), 0.35)
			elif n2 < 0.08:
				c = _shade(c, 0.8)
		"sand":
			var rip := sin(float(y) * 1.15 + n * 1.8 + float(x) * 0.28)
			c = _shade(base, 0.93 + 0.075 * rip + 0.05 * (n - 0.5))
			if n2 > 0.93:
				c = _tone(c, Color(1.0, 0.96, 0.82), 0.4)
		"snow":
			c = _shade(base.lerp(Color(0.78, 0.87, 0.98), 0.4), 0.96 + 0.08 * n)
			if n2 > 0.93:
				c = _tone(c, Color(0.98, 0.99, 1.0), 0.5)
			elif n2 < 0.12:
				c = _tone(c, Color(0.62, 0.75, 0.92), 0.45)
		"ice":
			c = _shade(base, 0.93 + 0.1 * n)
			if (x + y * 2 + id) % 11 == 0:
				c = _tone(c, Color(1.0, 1.0, 1.0), 0.45)
			elif (x * 2 - y + id) % 17 == 0:
				c = _shade(c, 0.82)
		"ash":
			c = _shade(base, 0.82 + 0.34 * n)
			if n2 > 0.92:
				c = _tone(c, Color(0.62, 0.6, 0.62), 0.4)
			elif n2 < 0.05:
				c = _tone(c, Color(0.72, 0.35, 0.16), 0.45)
		"fungus":
			c = _shade(base, 0.86 + 0.24 * n)
			var sx := (id * 5 + 3) % 13
			var sy := (id * 7 + 5) % 13
			var ddx := float(x - sx)
			var ddy := float(y - sy)
			if ddx * ddx + ddy * ddy < 2.4:
				c = _tone(c, Color(0.85, 0.72, 0.98), 0.5)
			elif n2 < 0.08:
				c = _shade(c, 0.78)
		"crystal_floor":
			c = _shade(base, 0.88 + 0.2 * n)
			if (x * 2 + y * 3 + id) % 9 < 2:
				c = _tone(c, Color(0.86, 1.0, 1.0), 0.42)
			elif n2 > 0.94:
				c = _tone(c, Color(1.0, 1.0, 1.0), 0.6)
		"regolith":
			c = _shade(base, 0.9 + 0.18 * n)
			var cx2 := (x + ((id % 3) * 4)) >> 1
			var cy2 := (y + ((id % 5) * 3)) >> 1
			var cn := _pf(id >> 1, cx2, cy2, 6)
			if cn > 0.7:
				c = _shade(c, 0.9)
			elif cn < 0.16:
				c = _shade(c, 1.09)
			if n2 > 0.93:
				c = _tone(c, Color(0.76, 0.76, 0.8), 0.3)
			elif n2 < 0.06:
				c = _shade(c, 0.82)
		"basalt_floor":
			c = _shade(base, 0.84 + 0.24 * n)
			if (x + y * 2 + id) % 8 == 0 or (y * 3 - x + id) % 9 == 0:
				c = _shade(c, 0.68)
			elif n2 > 0.92:
				c = _tone(c, Color(0.5, 0.46, 0.56), 0.35)
		"scorch":
			c = _shade(base, 0.82 + 0.3 * n)
			if n2 > 0.95:
				c = _tone(c, Color(0.98, 0.52, 0.18), 0.6)
			elif n2 < 0.07:
				c = _shade(c, 0.7)
		"ruin_floor":
			var row := y >> 3
			var bx := (x + row * 4) % 8
			var by := y & 7
			if by == 0 or bx == 0:
				c = _shade(base, 0.66)
			else:
				c = _shade(base, 0.9 + 0.14 * _pf(id, x >> 3, row, 5) + 0.06 * n)
				if by == 1 and bx < 6:
					c = _tone(c, Color(0.82, 0.78, 0.92), 0.22)
		"ruin_glyph":
			c = _shade(base, 0.86 + 0.2 * n)
			if y % 8 == 0 or x % 8 == 0:
				c = _shade(c, 0.72)
			var dx := x - 8
			var dy := y - 8
			var adx := absi(dx)
			var ady := absi(dy)
			if (adx + ady == 4) or (adx == 0 and ady <= 3) or (ady == 0 and adx <= 2):
				c = _tone(c, Color(1.0, 0.78, 0.32), 0.82)
		"metal_floor":
			if x % 8 == 0 or y % 8 == 0:
				c = _shade(base, 0.62)
			else:
				c = _shade(base, 0.9 + 0.14 * n)
				if (x % 8 == 2 and y % 8 == 2) or (x % 8 == 5 and y % 8 == 5):
					c = _tone(c, Color(0.82, 0.88, 0.94), 0.5)
			if y % 8 == 1 and x % 8 != 0:
				c = _shade(c, 1.1)
		"nest_floor":
			c = _shade(base, 0.82 + 0.28 * n)
			var vein := sin(float(x) * 1.1 + float(y) * 0.7 + float(id)) * 0.5 + sin(float(y) * 1.3 - float(x) * 0.4) * 0.5
			if vein > 0.62:
				c = _tone(c, Color(0.62, 0.4, 0.78), 0.4)
		"rock", "rock_dark":
			var cxs := x >> 3
			var cys := y >> 3
			var chunk_n := _pf(id, cxs, cys, 6)
			var rock_base := base.lerp(Color(0.4, 0.43, 0.52), 0.4) if key == "rock" else base.lerp(Color(0.32, 0.34, 0.46), 0.35)
			c = _shade(rock_base, 0.78 + 0.34 * chunk_n + 0.1 * (n - 0.5))
			var lx := x & 7
			var ly := y & 7
			if lx == 0 or ly == 0:
				c = _shade(c, 0.62)
			elif lx == 1 or ly == 1:
				c = _shade(c, 1.16)
			if (lx == 6 and ly == 3) or (lx == 3 and ly == 6):
				c = _shade(c, 0.76)
		"sand_wall":
			var band := (y + int(sin(float(x) * 0.55 + float(id)) * 1.3) + 32) % 8
			c = _shade(base, 0.8 + 0.22 * _pf(id, 0, band, 6) + 0.1 * (n - 0.5))
			if band == 0:
				c = _shade(c, 0.66)
			elif band == 1 and x % 3 != 0:
				c = _shade(c, 1.12)
		"ice_wall":
			c = _shade(base, 0.88 + 0.2 * n)
			if (x + y + id) % 7 == 0:
				c = _tone(c, Color(1.0, 1.0, 1.0), 0.55)
			elif (x * 2 - y + id) % 11 == 0:
				c = _tone(c, Color(0.6, 0.82, 1.0), 0.45)
			elif x % 8 == 0 or y % 8 == 0:
				c = _shade(c, 0.78)
		"basalt_wall":
			var col := x >> 2
			var cn2 := _pf(id, col, y >> 3, 6)
			c = _shade(base.lerp(Color(0.28, 0.27, 0.34), 0.4), 0.86 + 0.34 * cn2 + 0.1 * (n - 0.5))
			if x & 3 == 0:
				c = _shade(c, 0.72)
			elif x & 3 == 1 and y % 4 != 0:
				c = _shade(c, 1.22)
			if (y + col * 5 + id) % 9 == 0 and (x & 3) != 0:
				c = _shade(c, 0.82)
		"crystal_wall":
			c = _shade(base, 0.84 + 0.3 * n)
			if (x + y * 2 + id) % 6 == 0:
				c = _tone(c, Color(1.0, 1.0, 1.0), 0.65)
			elif (x * 3 - y + id) % 7 == 0:
				c = _shade(c, 0.74)
			elif n2 > 0.9:
				c = _tone(c, Color(0.9, 1.0, 1.0), 0.5)
		"wood_wall":
			var ridge := _pf(id, x, y >> 1, 5)
			c = _shade(base, 0.78 + 0.32 * ridge + 0.1 * (n - 0.5))
			if x % 5 == 0:
				c = _shade(c, 0.62)
			elif x % 5 == 1:
				c = _shade(c, 1.14)
			if (y + x * 2) % 11 == 0:
				c = _shade(c, 0.84)
		"ruin_wall":
			var row2 := y >> 3
			var bx2 := (x + row2 * 4) % 8
			var by2 := y & 7
			if by2 == 0 or bx2 == 0:
				c = _shade(base, 0.6)
			else:
				c = _shade(base, 0.88 + 0.2 * _pf(id, (x + row2 * 4) >> 3, row2, 5) + 0.06 * n)
				if (x == 3 and y == 4) or (x == 10 and y == 11) or (x == 5 and y == 12):
					c = _tone(c, Color(1.0, 0.8, 0.4), 0.75)
		"metal_wall":
			if x % 8 == 0 or y % 8 == 0:
				c = _shade(base, 0.56)
			else:
				c = _shade(base, 0.88 + 0.18 * n)
				if (x % 8 == 2 and y % 8 == 2) or (x % 8 == 6 and y % 8 == 6):
					c = _tone(c, Color(0.88, 0.92, 1.0), 0.55)
			if y % 8 == 1 and x % 8 != 0:
				c = _shade(c, 1.14)
		"nest_wall":
			var rib := sin(float(x) * 0.9 + float(y) * 0.35 + float(id)) * 0.5 + sin(float(y) * 1.1) * 0.5
			c = _shade(base, 0.78 + 0.3 * n + 0.16 * rib)
			if rib > 0.58:
				c = _tone(c, Color(0.66, 0.5, 0.78), 0.35)
		"lava":
			var celln := _pf(id, (x + ((id % 4) * 3)) >> 1, (y + ((id % 3) * 5)) >> 1, 7)
			if celln > 0.6:
				c = _tone(Color(1.0, 0.72, 0.22), Color(1.0, 0.95, 0.55), n)
			elif celln > 0.42:
				c = _tone(base, Color(1.0, 0.42, 0.1), 0.7)
			else:
				c = _tone(Color(0.2, 0.09, 0.07), Color(0.52, 0.2, 0.1), n)
		"water":
			c = _shade(base, 0.88 + 0.18 * n)
			var wv := sin(float(x) * 0.62 + float(y) * 0.95 + float(id) * 0.7)
			if wv > 0.78:
				c = _tone(c, Color(0.62, 0.82, 1.0), 0.38)
			elif n2 < 0.1:
				c = _shade(c, 0.82)
		"acid":
			c = _shade(base, 0.86 + 0.26 * n)
			var b1x := (id * 3 + 4) % 12
			var b1y := (id * 5 + 7) % 12
			var bdx := float(x - b1x)
			var bdy := float(y - b1y)
			var bd := bdx * bdx + bdy * bdy
			if bd < 2.2:
				c = _tone(c, Color(0.92, 1.0, 0.62), 0.6)
			elif bd < 5.0:
				c = _shade(c, 0.82)
			if n2 > 0.94:
				c = _tone(c, Color(0.96, 1.0, 0.7), 0.5)
		"tar":
			c = _shade(base, 0.8 + 0.45 * n)
			if (x + y) % 9 == 0 and n > 0.45:
				c = _tone(c, Color(0.4, 0.36, 0.48), 0.45)
			elif n2 > 0.93:
				c = _tone(c, Color(0.34, 0.3, 0.4), 0.4)
		"mercury":
			c = _shade(base, 0.86 + 0.24 * n)
			var band := sin(float(y) * 0.85 + n * 2.2 + float(id) * 0.4)
			if band > 0.55:
				c = _tone(c, Color(1.0, 1.0, 1.0), 0.5 * (band - 0.55) / 0.45)
			elif band < -0.7:
				c = _shade(c, 0.72)
		_:
			if key.begins_with("ore_"):
				var cluster := _pf(id, (x + ((id % 3) * 5)) >> 1, (y + ((id % 4) * 3)) >> 1, 3)
				c = _tone(ORE_ROCK, base, 0.32)
				c = _shade(c, 0.8 + 0.3 * n)
				if (x + y * 2 + id) % 7 == 0:
					c = _shade(c, 0.72)
				if cluster > 0.56:
					if n > 0.86:
						c = _tone(base, Color(1.0, 1.0, 1.0), 0.72)
					elif n > 0.42:
						c = _tone(base, Color(1.0, 1.0, 1.0), 0.2)
					else:
						c = _shade(base, 0.94)
				elif cluster > 0.46 and n > 0.55:
					c = _tone(c, base, 0.45)
			else:
				c = _shade(base, 0.88 + 0.24 * n)
				if n2 > 0.9:
					c = _tone(c, Color(1.0, 1.0, 1.0), 0.2)
				elif n2 < 0.08:
					c = _shade(c, 0.8)
	return c

static func get_shader() -> Shader:
	if _shader != null:
		return _shader
	var code := """
shader_type canvas_item;
uniform sampler2D liquid_mask : filter_nearest;
uniform float has_liquid = 0.0;

void fragment() {
	vec4 c = texture(TEXTURE, UV);
	if (has_liquid > 0.5) {
		float m = texture(liquid_mask, UV).r;
		if (m > 0.5) {
			vec2 p = UV * 32.0;
			float t = TIME;
			float w = sin(p.y * 2.6 + t * 1.6 + sin(p.x * 0.8 + t * 0.5) * 1.4);
			float w2 = sin((p.x * 0.7 + p.y) * 1.9 - t * 1.15);
			float hl = smoothstep(0.62, 0.98, w * 0.62 + w2 * 0.38);
			c.rgb = mix(c.rgb, min(c.rgb * 1.28 + vec3(0.10, 0.13, 0.16), vec3(1.0)), hl * 0.5);
			c.rgb *= 0.94 + 0.06 * sin(p.x * 1.4 + p.y * 2.1 + t * 1.1);
		}
	}
	COLOR = c;
}
"""
	_shader = Shader.new()
	_shader.code = code
	return _shader

static func get_blank_mask() -> ImageTexture:
	if _blank_mask != null:
		return _blank_mask
	_blank_mask_img = Image.create(32, 32, false, Image.FORMAT_R8)
	_blank_mask_img.fill(Color(0.0, 0.0, 0.0, 0.0))
	_blank_mask = ImageTexture.create_from_image(_blank_mask_img)
	return _blank_mask

static func make_material(mask: ImageTexture, has_liquid: bool) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = get_shader()
	mat.set_shader_parameter("liquid_mask", mask if mask != null else get_blank_mask())
	mat.set_shader_parameter("has_liquid", 1.0 if has_liquid else 0.0)
	return mat

## Paints one chunk into a 512x512 RGBA8 texture (and a 32x32 liquid mask when needed).
## `right_col` / `bottom_row` are the tile ids just beyond the chunk's right / bottom edge
## (optional; used for edge shading continuity across chunk borders).
static func _ensure_liquid_flags() -> void:
	if _liquid_flags.size() >= ATLAS_COLS:
		return
	_liquid_flags.resize(ATLAS_COLS)
	_liquid_flags.fill(0)
	for i in ATLAS_COLS:
		if (TileWorld.flags_of(i) & C.T_LIQUID) != 0:
			_liquid_flags[i] = 1

static func build_chunk_textures(data: PackedByteArray, cc: Vector2i, seed_value: int, right_col: PackedByteArray = PackedByteArray(), bottom_row: PackedByteArray = PackedByteArray()) -> Dictionary:
	_ensure_atlas()
	_ensure_liquid_flags()
	var img := Image.create(CHUNK_PX, CHUNK_PX, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.0, 0.0, 0.0, 0.0))
	var ct := CHUNK
	var atlas := _atlas
	var ids := _atlas_ids
	var seen := {}
	for i in ct * ct:
		var tid: int = data[i]
		if tid > 0 and tid < ATLAS_COLS and not ids.has(tid) and not seen.has(tid):
			seen[tid] = true
			_ensure_tile(tid)
	var ox := cc.x * ct
	var oy := cc.y * ct
	var mask_bytes := PackedByteArray()
	mask_bytes.resize(ct * ct)
	mask_bytes.fill(0)
	var has_liquid := false
	var has_right := right_col.size() >= ct
	var has_bottom := bottom_row.size() >= ct
	var lflags := _liquid_flags
	for ty in ct:
		var base_i := ty * ct
		var gy := oy + ty
		for tx in ct:
			var tid2: int = data[base_i + tx]
			if tid2 <= 0 or tid2 >= ATLAS_COLS:
				continue
			var below: int = data[base_i + ct + tx] if ty < ct - 1 else (bottom_row[tx] if has_bottom else tid2)
			var right: int = data[base_i + tx + 1] if tx < ct - 1 else (right_col[ty] if has_right else tid2)
			var edge := 0
			if below != tid2:
				edge |= 1
			if right != tid2:
				edge |= 2
			var jitter := (((ox + tx) * 73856093) ^ (gy * 19349663) ^ (seed_value * 83492791)) & 3
			var variant := jitter * 4 + edge
			img.blit_rect(atlas, Rect2i(tid2 * TILE, variant * TILE, TILE, TILE), Vector2i(tx * TILE, ty * TILE))
			if lflags[tid2] == 1:
				mask_bytes[base_i + tx] = 255
				has_liquid = true
	var tex := ImageTexture.create_from_image(img)
	var mask_tex: ImageTexture = null
	if has_liquid:
		var mimg := Image.create_from_data(ct, ct, false, Image.FORMAT_R8, mask_bytes)
		mask_tex = ImageTexture.create_from_image(mimg)
	return {"texture": tex, "mask": mask_tex, "has_liquid": has_liquid}
