extends Node
## Texture registry. Static art is baked to assets/generated/*.png by tools/bake_art.gd and loaded
## here at start; planet-specific sprites are generated at runtime and cached with register().
## Owned by the art worker. Contract (other modules may rely on it):
##   Art.tex(name) -> Texture2D                  never null (checker fallback)
##   Art.has(name) -> bool
##   Art.register(name, texture)                 runtime cache
##   Art.part_tex(def_id, rot) -> CanvasTexture  albedo + normal for a ship part (fallback plate)
##   Art.part_rect(def_id, rot) -> Rect2         region inside the part atlas
##   Art.part_emissive(def_id, rot) -> Texture2D additive glow layer, or null
##   Art.icon(name) -> Texture2D                 16x16 UI icon

var _tex: Dictionary = {}

func _ready() -> void:
	pass

func register(tex_name: String, tex: Texture2D) -> void:
	_tex[tex_name] = tex

func has(tex_name: String) -> bool:
	return _tex.has(tex_name)

func tex(tex_name: String) -> Texture2D:
	if _tex.has(tex_name):
		return _tex[tex_name]
	return _fallback()

func icon(icon_name: String) -> Texture2D:
	return tex("icon:" + icon_name)

func part_tex(_def_id: String, _rot: int) -> CanvasTexture:
	return _fallback_canvas()

func part_rect(_def_id: String, _rot: int) -> Rect2:
	return Rect2(0, 0, 32, 32)

func part_emissive(_def_id: String, _rot: int) -> Texture2D:
	return null

var _fb: ImageTexture = null
var _fb_canvas: CanvasTexture = null

func _fallback() -> ImageTexture:
	if _fb == null:
		var img := Image.create(8, 8, false, Image.FORMAT_RGBA8)
		for y in 8:
			for x in 8:
				var c := Color(0.9, 0.1, 0.8) if ((x + y) & 1) == 0 else Color(0.1, 0.1, 0.12)
				img.set_pixel(x, y, c)
		_fb = ImageTexture.create_from_image(img)
	return _fb

func _fallback_canvas() -> CanvasTexture:
	if _fb_canvas == null:
		var img := Image.create(32, 32, false, Image.FORMAT_RGBA8)
		img.fill(Color(0.55, 0.6, 0.68))
		img.fill_rect(Rect2i(0, 0, 32, 1), Color(0.2, 0.22, 0.28))
		img.fill_rect(Rect2i(0, 31, 32, 1), Color(0.2, 0.22, 0.28))
		img.fill_rect(Rect2i(0, 0, 1, 32), Color(0.2, 0.22, 0.28))
		img.fill_rect(Rect2i(31, 0, 1, 32), Color(0.2, 0.22, 0.28))
		_fb_canvas = CanvasTexture.new()
		_fb_canvas.diffuse_texture = ImageTexture.create_from_image(img)
	return _fb_canvas
