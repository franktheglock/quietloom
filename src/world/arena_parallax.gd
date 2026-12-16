class_name ArenaParallax
extends Node2D
## One tileable parallax layer of the arena background, drawn in world space behind everything.
## The layer plane is shifted relative to the camera by `factor` (0 = fixed at infinity, 1 = world
## plane). Tiles are aligned to a fixed grid in layer space, so the pattern is continuous at any
## zoom and never pops; the visible rect is always covered with a one-tile margin.

var tex: Texture2D = null
var factor: float = 0.1
var alpha: float = 1.0
var tile_scale: float = 1.0
var additive: bool = false
var phase: Vector2 = Vector2.ZERO

var _center: Vector2 = Vector2.ZERO
var _view_size: Vector2 = Vector2(2560.0, 1440.0)
var _ready_done: bool = false

func _ready() -> void:
	_ensure_ready()

func _ensure_ready() -> void:
	if _ready_done:
		return
	_ready_done = true
	self_modulate = Color(1.0, 1.0, 1.0, alpha)
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	texture_repeat = CanvasItem.TEXTURE_REPEAT_ENABLED
	if additive:
		var mat := CanvasItemMaterial.new()
		mat.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
		material = mat

func set_view(center: Vector2, view_size: Vector2) -> void:
	_center = center
	_view_size = view_size
	queue_redraw()

func _draw() -> void:
	if tex == null:
		return
	var tsz := Vector2(float(tex.get_width()), float(tex.get_height())) * tile_scale
	if tsz.x < 1.0 or tsz.y < 1.0:
		return
	if _view_size.x <= 0.0 or _view_size.y <= 0.0:
		return
	# Cover the visible world rect plus a generous margin so camera motion or rounding can never
	# expose an uncovered edge.
	var margin := maxf(tsz.x, tsz.y) + 96.0
	var vis_pos := _center - _view_size * 0.5 - Vector2(margin, margin)
	var vis_end := _center + _view_size * 0.5 + Vector2(margin, margin)
	# World position of layer-space point L is L + offset.
	var offset := _center * (1.0 - factor) + phase
	var lmin := vis_pos - offset
	var lmax := vis_end - offset
	var ix0 := floori(lmin.x / tsz.x)
	var ix1 := floori(lmax.x / tsz.x)
	var iy0 := floori(lmin.y / tsz.y)
	var iy1 := floori(lmax.y / tsz.y)
	# Guard against absurd view sizes (won't happen in normal play, but keeps a bad zoom harmless).
	if (ix1 - ix0 + 1) > 64 or (iy1 - iy0 + 1) > 64:
		return
	for iy in range(iy0, iy1 + 1):
		for ix in range(ix0, ix1 + 1):
			var p := Vector2(float(ix) * tsz.x, float(iy) * tsz.y) + offset
			draw_texture_rect(tex, Rect2(p, tsz), false)
