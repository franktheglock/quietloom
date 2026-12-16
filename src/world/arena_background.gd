class_name ArenaBackground
extends Node2D
## Space backdrop for the arena: a dark base fill plus three parallax layers (far stars, near stars
## and an additive nebula) drawn in world space. Uses the baked art textures `bg_stars_far`,
## `bg_stars_near` and one of `bg_nebula_a/b/c` when present; otherwise it generates its own
## tileable star / nebula textures at runtime so the arena never shows checker fallbacks.

const FALLBACK_TEX_SIZE := 256
const NEBULA_TEX_SIZE := 128

const LAYER_DEFS: Array[Dictionary] = [
	{"id": "far", "tex": "bg_stars_far", "factor": 0.06, "alpha": 0.95, "tile_px": 620.0, "additive": false},
	{"id": "near", "tex": "bg_stars_near", "factor": 0.18, "alpha": 0.95, "tile_px": 820.0, "additive": false},
	{"id": "nebula", "tex": "bg_nebula", "factor": 0.42, "alpha": 0.36, "tile_px": 1500.0, "additive": true},
]
const NEBULA_NAMES: Array[String] = ["bg_nebula_a", "bg_nebula_b", "bg_nebula_c"]
const BASE_COLOR := Color(0.011, 0.015, 0.036, 1.0)

static var _fallback_cache: Dictionary = {}

var _layers: Array[ArenaParallax] = []
var _view_center: Vector2 = Vector2.ZERO
var _view_size: Vector2 = Vector2(2560.0, 1440.0)
var _last_center: Vector2 = Vector2(1e20, 1e20)
var _last_view: Vector2 = Vector2.ZERO
var _initialized: bool = false

func _ready() -> void:
	_read_camera()
	_last_center = Vector2(1e20, 1e20)
	_sync_layers()

## Builds the three parallax layers once. `seed_value` picks the nebula variant and phase offsets.
func setup_layers(seed_value: int) -> void:
	if _initialized:
		return
	_initialized = true
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var available_nebulae: Array[String] = []
	for n: String in NEBULA_NAMES:
		if Art.has(n):
			available_nebulae.append(n)
	for def: Dictionary in LAYER_DEFS:
		var layer := ArenaParallax.new()
		var id := str(def["id"])
		layer.name = "Layer_" + id
		layer.factor = float(def["factor"])
		layer.alpha = float(def["alpha"])
		layer.additive = bool(def["additive"])
		var tex: Texture2D = null
		if id == "nebula":
			if not available_nebulae.is_empty():
				var pick: String = available_nebulae[rng.randi_range(0, available_nebulae.size() - 1)]
				tex = Art.tex(pick)
			if tex == null:
				tex = _fallback_nebula(rng.randi())
		else:
			var art_name := str(def["tex"])
			if Art.has(art_name):
				tex = Art.tex(art_name)
			if tex == null:
				tex = _fallback_stars(id == "near")
		layer.tex = tex
		var tw := float(maxi(tex.get_width(), tex.get_height()))
		layer.tile_scale = float(def["tile_px"]) / maxf(tw, 1.0)
		layer.phase = Vector2(rng.randf_range(0.0, 8000.0), rng.randf_range(0.0, 8000.0))
		add_child(layer)
		_layers.append(layer)
	_read_camera()
	for l: ArenaParallax in _layers:
		l.set_view(_view_center, _view_size)
	queue_redraw()

func _process(_delta: float) -> void:
	_read_camera()
	if _view_center.distance_squared_to(_last_center) > 0.0004 or _view_size.distance_squared_to(_last_view) > 0.01:
		_sync_layers()

func _read_camera() -> void:
	var center := _view_center
	var zoom_v := Vector2(0.75, 0.75)
	var cam: Camera2D = Game.camera
	if cam != null and is_instance_valid(cam) and cam.is_inside_tree():
		if cam is CameraRig:
			center = (cam as CameraRig).view_center()
		else:
			center = cam.get_screen_center_position()
		zoom_v = cam.zoom
	zoom_v.x = maxf(zoom_v.x, 0.001)
	zoom_v.y = maxf(zoom_v.y, 0.001)
	var vp := Vector2(1920.0, 1080.0)
	if Game.world_viewport != null and is_instance_valid(Game.world_viewport):
		var vs: Vector2i = Game.world_viewport.size
		if vs.x > 0 and vs.y > 0:
			vp = Vector2(vs)
	elif is_inside_tree():
		vp = get_viewport_rect().size
	_view_center = center
	_view_size = vp / zoom_v

func _sync_layers() -> void:
	_last_center = _view_center
	_last_view = _view_size
	for l: ArenaParallax in _layers:
		if is_instance_valid(l):
			l.set_view(_view_center, _view_size)
	queue_redraw()

func _draw() -> void:
	var margin := 128.0
	var r := Rect2(_view_center - _view_size * 0.5 - Vector2(margin, margin), _view_size + Vector2(margin, margin) * 2.0)
	draw_rect(r, BASE_COLOR, true)

# --- procedural fallback textures -----------------------------------------------------------

static func _stamp(img: Image, x: int, y: int, s: int, col: Color) -> void:
	var w := img.get_width()
	var h := img.get_height()
	for dy in s:
		for dx in s:
			var ix := posmod(x + dx, w)
			var iy := posmod(y + dy, h)
			var cur := img.get_pixel(ix, iy)
			if col.a >= cur.a:
				img.set_pixel(ix, iy, col)

static func _fallback_stars(near: bool) -> ImageTexture:
	var key := "stars_near" if near else "stars_far"
	if _fallback_cache.has(key):
		return _fallback_cache[key] as ImageTexture
	var s := FALLBACK_TEX_SIZE
	var img := Image.create(s, s, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.0, 0.0, 0.0, 0.0))
	var rng := RandomNumberGenerator.new()
	rng.seed = 0x57A26 if near else 0x57A25
	var count := 13 if near else 36
	for i in count:
		var px := rng.randi_range(0, s - 1)
		var py := rng.randi_range(0, s - 1)
		var bright := rng.randf_range(0.65, 1.0) if near else rng.randf_range(0.38, 0.82)
		var tint := rng.randf()
		var col := Color(0.78, 0.86, 1.0).lerp(Color(1.0, 0.88, 0.74), tint)
		var roll := rng.randf()
		if roll < 0.15:
			col = Color(0.60, 0.92, 1.0)
		elif roll < 0.22:
			col = Color(1.0, 0.78, 0.62)
		col.a = bright
		if not near:
			_stamp(img, px, py, 1, col)
		else:
			var big := rng.randf() < 0.4
			var core := 2 if big else 1
			_stamp(img, px, py, core, col)
			if big:
				var halo := Color(col.r, col.g, col.b, col.a * 0.4)
				_stamp(img, px - 1, py, 1, halo)
				_stamp(img, px + 2, py, 1, halo)
				_stamp(img, px, py - 1, 1, halo)
				_stamp(img, px, py + 2, 1, halo)
	var tex := ImageTexture.create_from_image(img)
	_fallback_cache[key] = tex
	return tex

static func _hash2(ix: int, iy: int, seed_v: int) -> float:
	var h: int = (ix * 374761393 + iy * 668265263 + seed_v * 1442695041) & 0x7fffffff
	h = ((h ^ (h >> 13)) * 1274126177) & 0x7fffffff
	h = (h ^ (h >> 16)) & 0x7fffffff
	return float(h & 0xffff) / 65535.0

## Value noise on a torus of `period` lattice cells, so the texture tiles seamlessly.
static func _pnoise(u: float, v: float, period: int, seed_v: int) -> float:
	var x := u * float(period)
	var y := v * float(period)
	var x0 := floori(x)
	var y0 := floori(y)
	var fx := x - float(x0)
	var fy := y - float(y0)
	fx = fx * fx * (3.0 - 2.0 * fx)
	fy = fy * fy * (3.0 - 2.0 * fy)
	var xa := posmod(x0, period)
	var xb := posmod(x0 + 1, period)
	var ya := posmod(y0, period)
	var yb := posmod(y0 + 1, period)
	var a := _hash2(xa, ya, seed_v)
	var b := _hash2(xb, ya, seed_v)
	var c := _hash2(xa, yb, seed_v)
	var d := _hash2(xb, yb, seed_v)
	return lerpf(lerpf(a, b, fx), lerpf(c, d, fx), fy)

static func _fallback_nebula(seed_value: int) -> ImageTexture:
	var key := "nebula_%d" % (seed_value & 0xffff)
	if _fallback_cache.has(key):
		return _fallback_cache[key] as ImageTexture
	var s := NEBULA_TEX_SIZE
	var img := Image.create(s, s, false, Image.FORMAT_RGBA8)
	var sd := seed_value & 0xffff
	var c_teal := Color(0.09, 0.46, 0.52)
	var c_violet := Color(0.38, 0.22, 0.64)
	var c_blue := Color(0.18, 0.32, 0.76)
	for y in s:
		var v := float(y) / float(s)
		for x in s:
			var u := float(x) / float(s)
			var n := 0.55 * _pnoise(u, v, 3, sd + 1) + 0.30 * _pnoise(u, v, 6, sd + 2) + 0.15 * _pnoise(u, v, 12, sd + 3)
			var m := _pnoise(u, v, 4, sd + 7)
			var k := _pnoise(u, v, 5, sd + 11)
			var dens := smoothstep(0.50, 0.86, n)
			var col := c_teal.lerp(c_violet, smoothstep(0.36, 0.72, m))
			col = col.lerp(c_blue, smoothstep(0.58, 0.92, k) * 0.45)
			img.set_pixel(x, y, Color(col.r, col.g, col.b, dens * 0.95))
	var tex := ImageTexture.create_from_image(img)
	_fallback_cache[key] = tex
	return tex
