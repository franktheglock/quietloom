extends Node
## Texture registry. Static art is baked to assets/generated/*.png by tools/bake_art.gd and loaded
## here at start; planet-specific sprites are generated at runtime and cached with register().
## Owned by the art worker. Contract (other modules may rely on it):
##   Art.tex(name) -> Texture2D                  never null (checker fallback)
##   Art.has(name) -> bool
##   Art.register(name, texture)                 runtime cache
##   Art.part_tex(def_id, rot) -> CanvasTexture  albedo + normal for a ship part (fallback plate)
##   Art.part_rect(def_id, rot) -> Rect2         region inside the part atlas (atlas pixels)
##   Art.part_emissive(def_id, rot) -> Texture2D shared additive emissive atlas, or null when the
##                                               part has no glowing features (or is unknown)
##   Art.icon(name) -> Texture2D                 16x16 UI icon (looks up "icon:" + name)
##   Art.fx(name) -> Texture2D                   shorthand for tex("fx_" + name)
##   Art.paint_color(i) -> Color                 hull paint palette (8 colours, index wraps)
## Extras: Art.paint_accent(i) -> Color (secondary faction accent), Art.paint_count() -> int,
##         Art.reload() -> void (re-read everything from disk), Art.load_ms, Art.atlas_size.
##
## Ship-part drawing: draw `Art.part_tex(id, rot)` clipped to `Art.part_rect(id, rot)`; the returned
## CanvasTexture already carries diffuse + normal maps, so 2D lights shade it. Draw the emissive
## layer on top with CanvasItemMaterial.BLEND_MODE_ADD clipped to the same rect when
## `Art.part_emissive(id, rot)` is non-null. Four rotations are baked, so rot 0..3 never needs
## runtime rotation.

const GEN_DIR := "res://assets/generated/"
const PARTS_MANIFEST := "res://assets/generated/parts_atlas.json"
const ICON_MANIFEST := "res://assets/generated/icons/icons.json"
const ICON_PREFIX := "icon:"
const FALLBACK_RECT := Rect2(0, 0, 32, 32)

## Regular textures baked into assets/generated/<name>.png.
const TEXTURE_NAMES: PackedStringArray = [
	"bg_stars_far", "bg_stars_near", "bg_nebula_a", "bg_nebula_b", "bg_nebula_c",
	"fx_glow", "fx_glow_hard", "fx_ring", "fx_smoke", "fx_spark", "fx_plume", "fx_shield",
	"fx_debris_0", "fx_debris_1", "fx_debris_2", "fx_debris_3", "fx_flare", "fx_star",
	"light_radial", "light_cone", "white", "reticle", "cursor_aim",
]

## Hull paint palette, indexed by ShipDesign.paint (0..7).
const PAINT_COLORS := [
	Color(0.86, 0.95, 0.92),   # 0 player: white-teal
	Color(0.36, 0.62, 0.92),   # 1 Meridian Compact: blue
	Color(0.86, 0.27, 0.23),   # 2 Rust Choir (pirates): red
	Color(0.62, 0.78, 0.31),   # 3 Vael: green-gold
	Color(0.62, 0.44, 0.88),   # 4 Korrun: violet
	Color(0.24, 0.22, 0.25),   # 5 machine swarm: near-black
	Color(0.72, 0.74, 0.78),   # 6 neutral grey
	Color(0.96, 0.77, 0.32),   # 7 gold
]
const PAINT_ACCENTS := [
	Color(0.25, 0.8, 0.75),    # 0 teal
	Color(0.78, 0.9, 1.0),     # 1 pale blue
	Color(1.0, 0.58, 0.28),    # 2 ember orange
	Color(0.95, 0.8, 0.35),    # 3 gold
	Color(0.86, 0.66, 1.0),    # 4 pale violet
	Color(1.0, 0.55, 0.15),    # 5 swarm orange
	Color(0.55, 0.58, 0.62),   # 6 gunmetal
	Color(1.0, 0.9, 0.56),     # 7 pale gold
]

var _tex: Dictionary = {}
var _part_rects: Dictionary = {}       # def_id -> Array[Rect2] (4 entries, rot 0..3)
var _part_glow: Dictionary = {}        # def_id -> bool (has emissive content)
var _parts_canvas: CanvasTexture = null
var _emissive_canvas: CanvasTexture = null
var atlas_size: Vector2i = Vector2i.ZERO
var load_ms: float = 0.0

var _fb: ImageTexture = null
var _fb_canvas: CanvasTexture = null

func _ready() -> void:
	_load_all()

func register(tex_name: String, tex: Texture2D) -> void:
	_tex[tex_name] = tex

func has(tex_name: String) -> bool:
	return _tex.has(tex_name)

func tex(tex_name: String) -> Texture2D:
	if _tex.has(tex_name):
		return _tex[tex_name]
	return _fallback()

func icon(icon_name: String) -> Texture2D:
	return tex(ICON_PREFIX + icon_name)

func fx(fx_name: String) -> Texture2D:
	return tex("fx_" + fx_name)

## Hull paint colour for palette index i (wraps around the 8-colour palette).
func paint_color(i: int) -> Color:
	return PAINT_COLORS[posmod(i, PAINT_COLORS.size())]

## Optional secondary accent colour paired with paint_color(i).
func paint_accent(i: int) -> Color:
	return PAINT_ACCENTS[posmod(i, PAINT_ACCENTS.size())]

func paint_count() -> int:
	return PAINT_COLORS.size()

## Shared atlas CanvasTexture (diffuse + normal) for a known ship part; fallback plate otherwise.
func part_tex(def_id: String, _rot: int) -> CanvasTexture:
	if _parts_canvas != null and _part_rects.has(def_id):
		return _parts_canvas
	return _fallback_canvas()

## Region of `def_id` at rotation `rot` inside the part atlas, in atlas pixels.
## Unknown parts (or a missing atlas) return a 32x32 rect matching the fallback plate.
func part_rect(def_id: String, rot: int) -> Rect2:
	if _part_rects.has(def_id):
		var arr: Array = _part_rects[def_id]
		return arr[posmod(rot, 4)]
	return FALLBACK_RECT

## Shared emissive atlas texture (draw additively, clipped to part_rect) or null.
func part_emissive(def_id: String, _rot: int) -> Texture2D:
	if _emissive_canvas != null and bool(_part_glow.get(def_id, false)):
		return _emissive_canvas
	return null

## Re-reads every baked texture and manifest from disk (e.g. after re-running the bake tool).
func reload() -> void:
	_tex.clear()
	_part_rects.clear()
	_part_glow.clear()
	_parts_canvas = null
	_emissive_canvas = null
	atlas_size = Vector2i.ZERO
	_load_all()

# ------------------------------------------------------------------ loading

func _load_all() -> void:
	var t0: int = Time.get_ticks_usec()
	for tex_name: String in TEXTURE_NAMES:
		var t: Texture2D = _load_tex(GEN_DIR + tex_name + ".png")
		if t != null:
			_tex[tex_name] = t
	# Icons: names come from the baked list so exported builds need no directory scanning.
	var icon_names: Array = _read_json(ICON_MANIFEST).get("names", [])
	for icon_name: Variant in icon_names:
		var n: String = str(icon_name)
		var it: Texture2D = _load_tex(GEN_DIR + "icons/icon_" + n + ".png")
		if it != null:
			_tex[ICON_PREFIX + n] = it
	_load_parts()
	load_ms = float(Time.get_ticks_usec() - t0) / 1000.0

func _load_parts() -> void:
	var manifest: Dictionary = _read_json(PARTS_MANIFEST)
	if manifest.is_empty():
		return
	var albedo: Texture2D = _load_tex(GEN_DIR + "parts.png")
	if albedo == null:
		return
	var normal: Texture2D = _load_tex(GEN_DIR + "parts_n.png")
	var emissive: Texture2D = _load_tex(GEN_DIR + "parts_e.png")
	_parts_canvas = CanvasTexture.new()
	_parts_canvas.diffuse_texture = albedo
	if normal != null:
		_parts_canvas.normal_texture = normal
	if emissive != null:
		_emissive_canvas = CanvasTexture.new()
		_emissive_canvas.diffuse_texture = emissive
	var meta: Dictionary = manifest.get("_meta", {})
	if meta.has("size"):
		var sz: Array = meta["size"]
		if sz.size() == 2:
			atlas_size = Vector2i(int(sz[0]), int(sz[1]))
	var glow: Dictionary = meta.get("emissive", {})
	for key: Variant in manifest:
		var id: String = str(key)
		if id.begins_with("_"):
			continue
		var arr: Variant = manifest[key]
		if not (arr is Array) or (arr as Array).size() != 4:
			continue
		var rects: Array = []
		for r: Variant in arr:
			if r is Array and (r as Array).size() == 4:
				var ra: Array = r
				rects.append(Rect2(float(ra[0]), float(ra[1]), float(ra[2]), float(ra[3])))
			else:
				rects.append(FALLBACK_RECT)
		if rects.size() == 4:
			_part_rects[id] = rects
			_part_glow[id] = bool(glow.get(id, false))

func _load_tex(path: String) -> Texture2D:
	if not ResourceLoader.exists(path):
		return null
	var res: Resource = ResourceLoader.load(path)
	if res is Texture2D:
		return res as Texture2D
	return null

func _read_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if parsed is Dictionary:
		return parsed as Dictionary
	return {}

# ------------------------------------------------------------------ fallbacks

func _fallback() -> ImageTexture:
	if _fb == null:
		var img := Image.create_empty(8, 8, false, Image.FORMAT_RGBA8)
		for y in 8:
			for x in 8:
				var c := Color(0.9, 0.1, 0.8) if ((x + y) & 1) == 0 else Color(0.1, 0.1, 0.12)
				img.set_pixel(x, y, c)
		_fb = ImageTexture.create_from_image(img)
	return _fb

func _fallback_canvas() -> CanvasTexture:
	if _fb_canvas == null:
		var img := Image.create_empty(32, 32, false, Image.FORMAT_RGBA8)
		img.fill(Color(0.55, 0.6, 0.68))
		img.fill_rect(Rect2i(0, 0, 32, 1), Color(0.2, 0.22, 0.28))
		img.fill_rect(Rect2i(0, 31, 32, 1), Color(0.2, 0.22, 0.28))
		img.fill_rect(Rect2i(0, 0, 1, 32), Color(0.2, 0.22, 0.28))
		img.fill_rect(Rect2i(31, 0, 1, 32), Color(0.2, 0.22, 0.28))
		_fb_canvas = CanvasTexture.new()
		_fb_canvas.diffuse_texture = ImageTexture.create_from_image(img)
	return _fb_canvas
