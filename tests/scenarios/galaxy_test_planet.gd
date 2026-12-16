class_name GalaxyTestPlanet
extends Node2D
## Test / screenshot stand-in for the terrain worker's `Planet` (src/world/planet.gd). It is used
## ONLY by the galaxy/landing test suites and screenshot scenarios when the real Planet script is
## not present in the worktree: it implements the documented Planet contract (setup, view modes,
## streaming, atmosphere/altitude, landing_check, terrain_ray, contains_world, ...) with a simple
## procedural orb, tile-coloured chunk sprites and a deterministic liquid zone on the east side.

const CHUNK_PX := 512
const TILE_PX := 16

const FALLBACK_BIOMES: Dictionary = {
	"verdant": {"name": "Verdant", "color": [0.20, 0.48, 0.26], "color2": [0.42, 0.66, 0.30], "atmo_color": [0.42, 0.76, 1.0], "liquid_color": [0.12, 0.30, 0.62]},
	"jungle": {"name": "Jungle", "color": [0.14, 0.40, 0.20], "color2": [0.32, 0.58, 0.22], "atmo_color": [0.36, 0.82, 0.62], "liquid_color": [0.12, 0.34, 0.48]},
	"desert": {"name": "Desert", "color": [0.70, 0.54, 0.30], "color2": [0.86, 0.70, 0.42], "atmo_color": [1.0, 0.78, 0.52], "liquid_color": [0.24, 0.44, 0.52]},
	"tundra": {"name": "Tundra", "color": [0.42, 0.48, 0.42], "color2": [0.62, 0.66, 0.58], "atmo_color": [0.62, 0.80, 0.94], "liquid_color": [0.22, 0.40, 0.60]},
	"frozen": {"name": "Frozen", "color": [0.66, 0.80, 0.90], "color2": [0.86, 0.93, 0.98], "atmo_color": [0.62, 0.86, 1.0], "liquid_color": [0.32, 0.58, 0.82]},
	"volcanic": {"name": "Volcanic", "color": [0.20, 0.14, 0.13], "color2": [0.44, 0.20, 0.12], "atmo_color": [1.0, 0.42, 0.20], "liquid_color": [1.0, 0.42, 0.10]},
	"toxic": {"name": "Toxic", "color": [0.34, 0.42, 0.16], "color2": [0.58, 0.68, 0.20], "atmo_color": [0.66, 0.94, 0.30], "liquid_color": [0.46, 0.78, 0.18]},
	"fungal": {"name": "Fungal", "color": [0.28, 0.18, 0.36], "color2": [0.52, 0.32, 0.62], "atmo_color": [0.74, 0.48, 0.96], "liquid_color": [0.24, 0.16, 0.36]},
	"crystal": {"name": "Crystal", "color": [0.28, 0.46, 0.56], "color2": [0.50, 0.84, 0.90], "atmo_color": [0.50, 0.94, 0.98], "liquid_color": [0.30, 0.66, 0.80]},
	"barren": {"name": "Barren", "color": [0.42, 0.40, 0.38], "color2": [0.56, 0.53, 0.48], "atmo_color": [0.66, 0.68, 0.76], "liquid_color": [0.22, 0.24, 0.30]},
	"ocean": {"name": "Ocean", "color": [0.10, 0.28, 0.52], "color2": [0.20, 0.46, 0.68], "atmo_color": [0.44, 0.74, 1.0], "liquid_color": [0.08, 0.26, 0.56]},
	"stormlocked": {"name": "Storm-locked", "color": [0.36, 0.28, 0.44], "color2": [0.58, 0.44, 0.62], "atmo_color": [0.78, 0.62, 1.0], "liquid_color": [0.28, 0.22, 0.46]},
	"machine": {"name": "Machine", "color": [0.24, 0.28, 0.32], "color2": [0.46, 0.52, 0.58], "atmo_color": [0.62, 0.86, 0.96], "liquid_color": [0.18, 0.28, 0.36]},
}

var center: Vector2 = Vector2.ZERO
var radius: float = 12000.0
var atmo_height: float = 2160.0
var biome: Dictionary = {}
var biome_id: String = "verdant"
var seed_value: int = 1
var kind: String = "planet"
var surface_gravity: float = 1.0
var unique_resources: Array = []
var poi_list: Array = []
var has_life: bool = true
var atmo_color: Color = Color(0.45, 0.72, 1.0)
var view_mode: String = "orbit"
var chunks: Dictionary = {}            # Vector2i chunk coord -> Sprite2D
var body_id: int = 0
var stream_calls: int = 0
var landing_calls: int = 0
var time_of_day: float = 0.35

var _color_main: Color = Color(0.3, 0.5, 0.3)
var _color_second: Color = Color(0.45, 0.65, 0.35)
var _liquid_color: Color = Color(0.12, 0.3, 0.62)
var _bands: Array[PackedVector2Array] = []
var _band_cols: Array[Color] = []
var _chunk_root: Node2D = null

func setup(body_seed: int, p_biome_id: String, radius_px: float, centre_world: Vector2, opts: Dictionary = {}) -> void:
	seed_value = body_seed
	biome_id = p_biome_id
	radius = radius_px
	center = centre_world
	position = centre_world
	kind = str(opts.get("kind", "planet"))
	name = str(opts.get("name", "Planet"))
	body_id = int(opts.get("id", 0))
	atmo_height = radius * 0.18
	surface_gravity = 1.0
	has_life = kind == "planet"
	z_index = -5
	biome = _biome_for(p_biome_id)
	atmo_color = _col(biome.get("atmo_color", [0.45, 0.72, 1.0]), Color(0.45, 0.72, 1.0))
	_color_main = _col(biome.get("color", [0.3, 0.5, 0.3]), Color(0.3, 0.5, 0.3))
	_color_second = _col(biome.get("color2", [0.45, 0.65, 0.35]), Color(0.45, 0.65, 0.35))
	_liquid_color = _col(biome.get("liquid_color", [0.12, 0.3, 0.62]), Color(0.12, 0.3, 0.62))
	_build_bands()
	if _chunk_root == null:
		_chunk_root = Node2D.new()
		_chunk_root.name = "Chunks"
		add_child(_chunk_root)
	_chunk_root.position = -center
	_clear_chunks()
	view_mode = "orbit"
	queue_redraw()

func _biome_for(id: String) -> Dictionary:
	var tab: Variant = DB.table("biomes")
	if tab is Dictionary and (tab as Dictionary).has(id):
		var e: Variant = (tab as Dictionary)[id]
		if e is Dictionary:
			var out: Dictionary = (e as Dictionary).duplicate(true)
			if not out.has("atmo_color"):
				out["atmo_color"] = (FALLBACK_BIOMES.get(id, FALLBACK_BIOMES["barren"]) as Dictionary)["atmo_color"]
			return out
	return (FALLBACK_BIOMES.get(id, FALLBACK_BIOMES["barren"]) as Dictionary).duplicate(true)

static func _col(v: Variant, fallback: Color) -> Color:
	if v is Color:
		return v as Color
	if v is Array and (v as Array).size() >= 3:
		var a: Array = v as Array
		return Color(float(a[0]), float(a[1]), float(a[2]), 1.0)
	return fallback

func _build_bands() -> void:
	_bands.clear()
	_band_cols.clear()
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value ^ 0x51A7B0D1
	var rot := rng.randf_range(-0.55, 0.55)
	var n := 6
	for k in n:
		var yc := lerpf(-0.62, 0.62, (float(k) + rng.randf_range(0.1, 0.9)) / float(n)) * radius
		var hh := rng.randf_range(0.045, 0.13) * radius
		var lim := maxf(absf(yc) + hh, 1.0)
		if lim > radius * 0.92:
			continue
		var x_ext := sqrt(radius * radius * 0.94 * 0.94 - lim * lim)
		var pts := PackedVector2Array()
		var steps := 10
		for i in steps + 1:
			var x := lerpf(-x_ext, x_ext, float(i) / float(steps))
			var curve := sin(float(i) / float(steps) * PI) * hh * rng.randf_range(-0.1, 0.1)
			pts.append(Vector2(x, yc - hh * 0.55 + curve).rotated(rot))
		for i in range(steps, -1, -1):
			var x2 := lerpf(-x_ext, x_ext, float(i) / float(steps))
			pts.append(Vector2(x2, yc + hh * 0.55).rotated(rot))
		_bands.append(pts)
		var t := rng.randf()
		var bc := _color_main.lerp(_color_second, rng.randf_range(0.35, 0.95))
		if t < 0.35:
			bc = bc.darkened(0.22)
		elif t > 0.7:
			bc = bc.lightened(0.12)
		_band_cols.append(bc)

# --- contract queries ------------------------------------------------------------------------

func contains_world(p: Vector2) -> bool:
	return p.distance_to(center) <= radius

func in_atmosphere(p: Vector2) -> bool:
	return p.distance_to(center) <= radius + atmo_height

func altitude(p: Vector2) -> float:
	var d := p.distance_to(center)
	if d >= radius:
		return (d - radius) / maxf(atmo_height, 1.0)
	return (d - radius) / maxf(radius, 1.0)

func nearest_surface_point(from: Vector2) -> Vector2:
	var dir := from - center
	if dir.length_squared() < 0.001:
		dir = Vector2.RIGHT
	return center + dir.normalized() * radius

func _is_liquid_local(local: Vector2) -> bool:
	var u := local.x / radius
	var v := local.y / radius
	return u > 0.22 and u < 0.72 and absf(v) < 0.30

func landing_check(world_pos: Vector2, footprint_radius: float) -> Dictionary:
	landing_calls += 1
	var local := world_pos - center
	var d := local.length()
	if d > radius - footprint_radius - 24.0:
		return {"ok": false, "reason": "Too close to the edge — find solid ground further in"}
	if _is_liquid_local(local):
		return {"ok": false, "reason": "Liquid below — cannot land here"}
	return {"ok": true, "reason": ""}

func terrain_ray(from: Vector2, to: Vector2) -> Dictionary:
	var d := to - from
	var a := d.dot(d)
	var none := {"hit": false, "pos": to, "normal": Vector2.ZERO, "tile": Vector2i.ZERO, "id": 0}
	if a < 0.0001:
		return none
	var f := from - center
	var b := 2.0 * f.dot(d)
	var c := f.dot(f) - radius * radius
	var disc := b * b - 4.0 * a * c
	if disc < 0.0:
		return none
	var sq := sqrt(disc)
	var t1 := (-b - sq) / (2.0 * a)
	var t2 := (-b + sq) / (2.0 * a)
	var th := t1 if (t1 >= 0.0 and t1 <= 1.0) else (t2 if (t2 >= 0.0 and t2 <= 1.0) else -1.0)
	if th < 0.0:
		return none
	var pos := from + d * th
	var normal := (pos - center)
	if normal.length_squared() < 0.001:
		normal = Vector2.RIGHT
	normal = normal.normalized()
	return {"hit": true, "pos": pos, "normal": normal, "tile": Vector2i(floori(pos.x / 16.0), floori(pos.y / 16.0)), "id": 44}

func hazard_at(_world_pos: Vector2) -> Dictionary:
	return {"type": "none", "intensity": 0.0}

func pressure_at(_world_pos: Vector2) -> float:
	return 1.0

func apply_weather_to(_vessel: Object, _delta: float) -> void:
	pass

func surface_color_at(world_pos: Vector2) -> Color:
	var h := _hash01(floori(world_pos.x / 600.0), floori(world_pos.y / 600.0), seed_value & 0xffff)
	return _color_main.lerp(_color_second, h)

# --- view modes / streaming ------------------------------------------------------------------

func set_view_mode(mode: String) -> void:
	view_mode = mode
	if mode == "orbit":
		_clear_chunks()
	queue_redraw()

func chunk_count() -> int:
	return chunks.size()

func update_streaming(cam_center: Vector2, view_size_world: Vector2, _zoom: float) -> void:
	stream_calls += 1
	if view_mode == "orbit":
		return
	var half := view_size_world * 0.5
	var cx0 := floori((cam_center.x - half.x) / float(CHUNK_PX))
	var cx1 := floori((cam_center.x + half.x) / float(CHUNK_PX))
	var cy0 := floori((cam_center.y - half.y) / float(CHUNK_PX))
	var cy1 := floori((cam_center.y + half.y) / float(CHUNK_PX))
	# Never build more than 9x9 chunks around the chunk under the camera (protects against
	# absurdly zoomed-out views).
	var ccx := floori(cam_center.x / float(CHUNK_PX))
	var ccy := floori(cam_center.y / float(CHUNK_PX))
	cx0 = maxi(cx0, ccx - 4)
	cx1 = mini(cx1, ccx + 4)
	cy0 = maxi(cy0, ccy - 4)
	cy1 = mini(cy1, ccy + 4)
	for cy in range(cy0, cy1 + 1):
		for cx in range(cx0, cx1 + 1):
			var ck := Vector2i(cx, cy)
			if not chunks.has(ck):
				_add_chunk(ck)
	# Unload chunks farther than the view plus 3 chunks.
	var margin := 3
	for ck_v: Variant in chunks.keys():
		var c: Vector2i = ck_v
		if c.x < cx0 - margin or c.x > cx1 + margin or c.y < cy0 - margin or c.y > cy1 + margin:
			var sp_v: Variant = chunks[ck_v]
			if sp_v != null and is_instance_valid(sp_v):
				(sp_v as Node).queue_free()
			chunks.erase(ck_v)

func _clear_chunks() -> void:
	for ck_v: Variant in chunks:
		var sp_v: Variant = chunks[ck_v]
		if sp_v != null and is_instance_valid(sp_v):
			(sp_v as Node).queue_free()
	chunks.clear()

const CHUNK_TEX := 128
const TEX_SUB := 4   # texels per tile in each direction

func _add_chunk(ck: Vector2i) -> void:
	# Terrain only exists on the planet: skip chunks that lie entirely outside the disc so the
	# limb does not grow terrain sprites in open space.
	var chunk_center := Vector2((float(ck.x) + 0.5) * float(CHUNK_PX), (float(ck.y) + 0.5) * float(CHUNK_PX))
	if chunk_center.distance_to(center) > radius + float(CHUNK_PX):
		return
	var img := Image.create(CHUNK_TEX, CHUNK_TEX, false, Image.FORMAT_RGBA8)
	var sd := int(seed_value & 0x7fffffff)
	var rock := _color_main.darkened(0.30)
	for ty in 32:
		for tx in 32:
			var wx := ck.x * 32 + tx
			var wy := ck.y * 32 + ty
			var n := _hash01(wx, wy, sd)
			var n2 := _hash01(wx / 5, wy / 5, sd + 17)
			var n3 := _hash01(wx / 9 + 3, wy / 9 - 2, sd + 41)
			var col := _color_main.lerp(_color_second, clampf(n2 * 1.2 - 0.1, 0.0, 1.0))
			var liquid_tile := false
			if n3 < 0.24:
				col = _liquid_color.lerp(_color_second, 0.12 * n)
				liquid_tile = true
			elif n3 > 0.80:
				col = rock.lerp(_color_second, 0.25 * n)
			var jitter := (n - 0.5) * 0.16
			col = Color(clampf(col.r + jitter, 0.0, 1.0), clampf(col.g + jitter, 0.0, 1.0), clampf(col.b + jitter, 0.0, 1.0), 1.0)
			var bx := tx * TEX_SUB
			var by := ty * TEX_SUB
			for sy in TEX_SUB:
				for sx in TEX_SUB:
					var shade := 1.0
					if not liquid_tile:
						# Cheap relief: darker top/left tile edge, bright bottom-right pixel.
						if sy == 0 or sx == 0:
							shade = 0.88
						elif sy == TEX_SUB - 1 and sx == TEX_SUB - 1:
							shade = 1.08
					var fine := (_hash01(bx + sx + ck.x * CHUNK_TEX, by + sy + ck.y * CHUNK_TEX, sd + 91) - 0.5) * 0.07
					var cc := Color(col.r * shade + fine, col.g * shade + fine, col.b * shade + fine, 1.0)
					img.set_pixel(bx + sx, by + sy, Color(clampf(cc.r, 0.0, 1.0), clampf(cc.g, 0.0, 1.0), clampf(cc.b, 0.0, 1.0), 1.0))
	var tex := ImageTexture.create_from_image(img)
	var sp := Sprite2D.new()
	sp.name = "Chunk_%d_%d" % [ck.x, ck.y]
	sp.texture = tex
	sp.centered = false
	sp.scale = Vector2(float(CHUNK_PX) / float(CHUNK_TEX), float(CHUNK_PX) / float(CHUNK_TEX))
	sp.position = Vector2(float(ck.x * CHUNK_PX), float(ck.y * CHUNK_PX))
	sp.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	sp.z_index = 2
	_chunk_root.add_child(sp)
	chunks[ck] = sp

# --- drawing ---------------------------------------------------------------------------------

func _draw() -> void:
	var r := radius
	# Atmosphere halo outside the disc.
	var ac := atmo_color
	draw_arc(Vector2.ZERO, r + atmo_height * 0.42, 0.0, TAU, 96, Color(ac.r, ac.g, ac.b, 0.15), atmo_height * 0.80, true)
	draw_arc(Vector2.ZERO, r + atmo_height * 0.78, 0.0, TAU, 96, Color(ac.r, ac.g, ac.b, 0.10), atmo_height * 0.36, true)
	# Disc: base, bands, sunlit crescent highlight, dark limb.
	draw_circle(Vector2.ZERO, r, _color_main)
	for i in _bands.size():
		draw_colored_polygon(_bands[i], _band_cols[i])
	draw_circle(Vector2(-r * 0.18, -r * 0.20), r * 0.62, Color(1.0, 1.0, 1.0, 0.045))
	draw_arc(Vector2.ZERO, r * 0.975, -2.35, -0.35, 48, Color(1.0, 1.0, 1.0, 0.10), r * 0.05, true)
	draw_arc(Vector2.ZERO, r * 0.985, 0.55, 2.55, 48, Color(0.0, 0.0, 0.02, 0.30), r * 0.035, true)
	draw_arc(Vector2.ZERO, r, 0.0, TAU, 96, Color(ac.r, ac.g, ac.b, 0.42), r * 0.012 + 4.0, true)
	# Cloud wisps.
	var sd := int(seed_value & 0x7fffffff)
	for k in 7:
		var a := _hash01(k, 3, sd) * TAU
		var d := r * (0.25 + 0.5 * _hash01(k, 7, sd))
		var cr := r * (0.10 + 0.10 * _hash01(k, 11, sd))
		draw_circle(Vector2(cos(a), sin(a)) * d, cr, Color(_color_second.r + 0.18, _color_second.g + 0.18, _color_second.b + 0.18, 0.07))

static func _hash01(ix: int, iy: int, sd: int) -> float:
	var h: int = (ix * 374761393 + iy * 668265263 + (sd & 0x7fffffff) * 1442695041) & 0x7fffffff
	h = ((h ^ (h >> 13)) * 1274126177) & 0x7fffffff
	h = (h ^ (h >> 16)) & 0x7fffffff
	return float(h & 0xffff) / 65535.0
