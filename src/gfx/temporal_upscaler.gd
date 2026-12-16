class_name TemporalUpscaler
extends Node
## Motion-vector temporal 2D upscaler (TAA-style resolve + FSR 1 EASU/RCAS reconstruction).
##
## Renders the low-resolution world viewport through a ping-pong temporal resolve at window
## resolution. Each frame the previous resolved frame is reprojected using:
##   * analytic camera reprojection (pan + zoom) for the static world/terrain/background;
##   * per-object world-space motion vectors drawn into a low-res MotionMap for moving vessels,
##     orbiting planets/moons and the player character on a planet surface.
## History is neighbourhood-clamped and reactive (no ghosting on cuts/teleports/disocclusion),
## then blended with a history weight; the current frame is reconstructed with AMD FidelityFX
## FSR 1 EASU + RCAS in the temporal shader. This is a custom 2D temporal resolve (not AMD FSR 2/3/4
## or NVIDIA DLSS, which require engine-integrated motion-vector/depth pipelines or the NGX SDK).

const SHADER_PATH := "res://src/gfx/shaders/temporal_2d.gdshader"
const MOTION_SCALE := 32.0
const MOTION_ZERO := 128.0 / 255.0
const HISTORY_WEIGHT := 0.80

class MotionPainter extends Node2D:
	var view_size: Vector2 = Vector2.ZERO
	var items: Array = []
	func _draw() -> void:
		draw_rect(Rect2(Vector2.ZERO, view_size), Color(0.5, 0.5, 0.5, 1.0), true)
		for it_v: Variant in items:
			var it: Array = it_v
			var c: Vector2 = it[0]
			var h: Vector2 = it[1]
			var col: Color = it[2]
			draw_rect(Rect2(c - h, h * 2.0), col, true)

var _world_vp: SubViewport = null
var _display: TextureRect = null
var _shader_ok: bool = false
var _active: bool = false
var _motion_vp: SubViewport = null
var _painter: MotionPainter = null
var _hist_vp: Array[SubViewport] = []
var _hist_mat: Array[ShaderMaterial] = []
var _hist_tr: Array[TextureRect] = []
var _white: ImageTexture = null
var _src_size: Vector2i = Vector2i.ZERO
var _dst_size: Vector2i = Vector2i.ZERO
var _front: int = 0
var _reset_next: bool = true
var _prev_valid: bool = false
var _prev_center: Vector2 = Vector2.ZERO
var _prev_view: Vector2 = Vector2.ZERO
var _prev_zoom: float = 1.0
var _prev_world_id: int = 0
var _prev_mode: int = -1
var _prev_src_size: Vector2i = Vector2i.ZERO
var _prev_dst_size: Vector2i = Vector2i.ZERO
var _mover_prev: Dictionary = {}
var _last_item_count: int = 0
var _last_reset: bool = true
var _tick_count: int = 0

# --- pure motion-vector math (shared with shader, tested headless) -------------------------

## Encodes a UV-space motion delta into RG (8-bit friendly, zero at 0.5 / stored 128).
static func encode_motion_color(delta_uv: Vector2) -> Color:
	return Color(
		0.5 + clampf(delta_uv.x * MOTION_SCALE, -0.5, 0.5),
		0.5 + clampf(delta_uv.y * MOTION_SCALE, -0.5, 0.5),
		0.5, 1.0)

static func decode_motion_uv(c: Color) -> Vector2:
	return Vector2(c.r - MOTION_ZERO, c.g - MOTION_ZERO) / MOTION_SCALE

## Signed UV delta added to the camera-reprojected UV for an object moving from prev->cur world.
static func motion_uv_for(prev_world: Vector2, cur_world: Vector2, prev_view_world: Vector2) -> Vector2:
	return -(cur_world - prev_world) / Vector2(maxf(prev_view_world.x, 1.0), maxf(prev_view_world.y, 1.0))

## Reprojects a current output UV into previous frame UV through camera pan/zoom + object motion.
static func reproject_uv(uv: Vector2, cur_center: Vector2, cur_view_world: Vector2, prev_center: Vector2, prev_view_world: Vector2, motion_uv: Vector2 = Vector2.ZERO) -> Vector2:
	var world_pos := cur_center + (uv - Vector2(0.5, 0.5)) * cur_view_world
	return (world_pos - prev_center) / Vector2(maxf(prev_view_world.x, 1.0), maxf(prev_view_world.y, 1.0)) + Vector2(0.5, 0.5) + motion_uv

# --- setup / lifecycle ---------------------------------------------------------------------

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS

func setup(world_vp: SubViewport) -> void:
	_world_vp = world_vp
	_shader_ok = false
	if not ResourceLoader.exists(SHADER_PATH):
		return
	var shader: Shader = load(SHADER_PATH) as Shader
	if shader == null:
		return
	var img := Image.create_empty(1, 1, false, Image.FORMAT_RGBA8)
	img.fill(Color.WHITE)
	_white = ImageTexture.create_from_image(img)
	_motion_vp = SubViewport.new()
	_motion_vp.name = "MotionMap"
	_motion_vp.transparent_bg = false
	_motion_vp.disable_3d = true
	_motion_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(_motion_vp)
	_painter = MotionPainter.new()
	_painter.name = "MotionPainter"
	_motion_vp.add_child(_painter)
	for i in 2:
		var vp := SubViewport.new()
		vp.name = "TemporalHistory%d" % i
		vp.transparent_bg = false
		vp.disable_3d = true
		vp.use_hdr_2d = true
		vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
		add_child(vp)
		var tr := TextureRect.new()
		tr.name = "Resolve"
		tr.texture = _white
		tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tr.stretch_mode = TextureRect.STRETCH_SCALE
		tr.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var mat := ShaderMaterial.new()
		mat.shader = shader
		tr.material = mat
		vp.add_child(tr)
		_hist_vp.append(vp)
		_hist_tr.append(tr)
		_hist_mat.append(mat)
	_shader_ok = true

func shader_ok() -> bool:
	return _shader_ok

func is_active() -> bool:
	return _active

func motion_map_size() -> Vector2i:
	return _motion_vp.size if _motion_vp != null else Vector2i.ZERO

func last_motion_items() -> int:
	return _last_item_count

func last_reset_frame() -> bool:
	return _last_reset

func output_texture() -> Texture2D:
	if not _active or _hist_vp.size() != 2:
		return null
	return _hist_vp[_front].get_texture()

func _apply_sizes(src_size: Vector2i, dst_size: Vector2i) -> void:
	_src_size = Vector2i(maxi(src_size.x, 8), maxi(src_size.y, 8))
	_dst_size = Vector2i(maxi(dst_size.x, 8), maxi(dst_size.y, 8))
	if _motion_vp != null:
		_motion_vp.size = _src_size
	if _painter != null:
		_painter.view_size = Vector2(_src_size)
	for i in _hist_vp.size():
		_hist_vp[i].size = _dst_size
		_hist_tr[i].position = Vector2.ZERO
		_hist_tr[i].size = Vector2(_dst_size)

## Enables/disables the temporal resolve and binds it to the world display TextureRect.
func set_active(on: bool, src_size: Vector2i, dst_size: Vector2i, display: TextureRect = null) -> void:
	if not _shader_ok:
		_active = false
		return
	var size_changed: bool = (src_size.x != _src_size.x or src_size.y != _src_size.y or dst_size.x != _dst_size.x or dst_size.y != _dst_size.y)
	if not on:
		if _active:
			_active = false
			if _motion_vp != null:
				_motion_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
			for vp: SubViewport in _hist_vp:
				vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
		_display = null
		_prev_valid = false
		_mover_prev.clear()
		return
	if size_changed:
		_apply_sizes(src_size, dst_size)
		_reset_next = true
		_prev_valid = false
		_mover_prev.clear()
	if not _active:
		_active = true
		_reset_next = true
		_prev_valid = false
		_front = 0
		_mover_prev.clear()
		if _motion_vp != null:
			_motion_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_display = display
	if _display != null and _hist_vp.size() == 2:
		_display.texture = _hist_vp[_front].get_texture()

# --- per-frame resolve ---------------------------------------------------------------------

func _process(delta: float) -> void:
	if not _active or not _shader_ok or _world_vp == null or not is_instance_valid(_world_vp):
		return
	if _display == null or not is_instance_valid(_display) or _hist_vp.size() != 2:
		return
	var cur_src := _world_vp.size
	if cur_src.x < 8 or cur_src.y < 8:
		return
	if cur_src != _src_size:
		_apply_sizes(cur_src, _dst_size)
		_reset_next = true
		_prev_valid = false
		_mover_prev.clear()
	_tick_count += 1

	var cam_center := Vector2.ZERO
	var zoom := 1.0
	var cam_ok := false
	var cam_v: Variant = Game.camera
	if cam_v is CameraRig and is_instance_valid(cam_v):
		cam_center = (cam_v as CameraRig).view_center()
		zoom = maxf(absf((cam_v as CameraRig).zoom.x), 0.01)
		cam_ok = true
	elif cam_v is Camera2D and is_instance_valid(cam_v):
		cam_center = (cam_v as Camera2D).get_screen_center_position()
		zoom = maxf(absf((cam_v as Camera2D).zoom.x), 0.01)
		cam_ok = true
	var cur_view := Vector2(_src_size) / zoom
	var world_id := 0
	var world_obj: Variant = Game.world
	if world_obj != null and is_instance_valid(world_obj) and world_obj is Object:
		world_id = (world_obj as Object).get_instance_id()
	var mode: int = Game.player_mode

	var reset := _reset_next
	if not _prev_valid or not cam_ok:
		reset = true
	elif _prev_world_id != world_id or _prev_mode != mode or _prev_src_size != _src_size or _prev_dst_size != _dst_size:
		reset = true
	elif _prev_center.distance_to(cam_center) > maxf(cur_view.length(), _prev_view.length()) * 1.25:
		reset = true
	else:
		var zr := zoom / maxf(_prev_zoom, 0.0001)
		if zr < 0.5 or zr > 2.0:
			reset = true

	var items: Array = []
	var next_prev: Dictionary = {}
	if cam_ok:
		_gather_movers(items, next_prev, cam_center, zoom, cur_view, not reset and _prev_valid)
	_mover_prev = next_prev
	_last_item_count = items.size()
	_last_reset = reset
	if _painter != null:
		_painter.items = items
		_painter.queue_redraw()

	var read_idx := _front
	var write_idx := 1 - _front
	var rvp := _hist_vp[read_idx]
	var wvp := _hist_vp[write_idx]
	rvp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	wvp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	var mat := _hist_mat[write_idx]
	mat.set_shader_parameter("current_tex", _world_vp.get_texture())
	mat.set_shader_parameter("history_tex", rvp.get_texture())
	mat.set_shader_parameter("motion_tex", _motion_vp.get_texture())
	mat.set_shader_parameter("src_size", Vector2(_src_size))
	mat.set_shader_parameter("dst_size", Vector2(_dst_size))
	mat.set_shader_parameter("cam_cur", Vector4(cam_center.x, cam_center.y, cur_view.x, cur_view.y))
	mat.set_shader_parameter("cam_prev", Vector4(_prev_center.x, _prev_center.y, maxf(_prev_view.x, 1.0), maxf(_prev_view.y, 1.0)))
	mat.set_shader_parameter("reset_history", 1.0 if reset else 0.0)
	mat.set_shader_parameter("history_weight", HISTORY_WEIGHT)
	mat.set_shader_parameter("motion_scale", MOTION_SCALE)
	mat.set_shader_parameter("sharpness", 0.2)
	var wtex := wvp.get_texture()
	if _display != null and _display.texture != wtex:
		_display.texture = wtex
	_front = write_idx

	_prev_center = cam_center
	_prev_view = cur_view
	_prev_zoom = zoom
	_prev_valid = cam_ok
	_prev_world_id = world_id
	_prev_mode = mode
	_prev_src_size = _src_size
	_prev_dst_size = _dst_size
	_reset_next = false

func _gather_movers(items: Array, next_prev: Dictionary, cam_center: Vector2, zoom: float, cur_view: Vector2, have_prev: bool) -> void:
	var prev_view := _prev_view if (_prev_view.x > 1.0 and _prev_view.y > 1.0) else cur_view
	var src_center := Vector2(_src_size) * 0.5
	if is_inside_tree():
		for n_v: Variant in get_tree().get_nodes_in_group("vessels"):
			var v := n_v as Vessel
			if v == null or not is_instance_valid(v) or not v.is_inside_tree() or v.design == null:
				continue
			if v.freeze:
				continue
			var c: Vector2 = Targeting.center(v)
			var r: float = Targeting.radius(v)
			_add_mover(items, next_prev, v.get_instance_id(), c, maxf(r, 18.0), cam_center, zoom, cur_view, prev_view, src_center, have_prev)
	var world_obj: Variant = Game.world
	if world_obj is StarSystem:
		for entry_v: Variant in (world_obj as StarSystem).body_entries:
			if not (entry_v is Dictionary):
				continue
			var node_v: Variant = (entry_v as Dictionary).get("node", null)
			if node_v is Planet:
				var pl := node_v as Planet
				_add_mover(items, next_prev, pl.get_instance_id(), pl.center, maxf(pl.radius, 20.0), cam_center, zoom, cur_view, prev_view, src_center, have_prev)
	var player_v: Variant = Game.player
	if player_v is Player and is_instance_valid(player_v):
		var ch: Character = (player_v as Player).character
		if ch != null and is_instance_valid(ch) and ch.vessel == null:
			_add_mover(items, next_prev, ch.get_instance_id(), ch.world_pos(), maxf(ch.radius, 8.0), cam_center, zoom, cur_view, prev_view, src_center, have_prev)

func _add_mover(items: Array, next_prev: Dictionary, key: int, world_pos: Vector2, world_radius: float, cam_center: Vector2, zoom: float, cur_view: Vector2, prev_view: Vector2, src_center: Vector2, have_prev: bool) -> void:
	var had_prev := _mover_prev.has(key)
	var prev_world: Vector2 = _mover_prev.get(key, world_pos)
	next_prev[key] = world_pos
	if not have_prev or not had_prev:
		return
	var delta_world := world_pos - prev_world
	if delta_world.length_squared() < 0.0004:
		return
	if delta_world.length() > cur_view.length() * 0.45:
		return
	var motion_uv := motion_uv_for(prev_world, world_pos, prev_view)
	var screen_c := (world_pos - cam_center) * zoom + src_center
	var half := Vector2(world_radius * zoom * 1.08, world_radius * zoom * 1.08)
	if screen_c.x + half.x < 0.0 or screen_c.y + half.y < 0.0 or screen_c.x - half.x > float(_src_size.x) or screen_c.y - half.y > float(_src_size.y):
		return
	items.append([screen_c, half, encode_motion_color(motion_uv)])
