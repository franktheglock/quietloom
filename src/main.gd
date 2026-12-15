extends Node
## Bootstrap. Owns the world SubViewport (resolution scale and post FX), plus the HUD and UI layers.
## The world (Game.world, Game.camera) lives inside world_viewport; HUD and screens live in the root.

var world_viewport: SubViewport
var world_tex: TextureRect
var hud_layer: CanvasLayer
var ui_layer: CanvasLayer

func _ready() -> void:
	Game.main = self
	_build()
	Ev.on("settings_changed", _apply_settings)
	get_window().size_changed.connect(_apply_resolution)
	_apply_settings()

func _build() -> void:
	world_viewport = SubViewport.new()
	world_viewport.name = "WorldViewport"
	world_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	world_viewport.handle_input_locally = false
	world_viewport.canvas_item_default_texture_filter = Viewport.DEFAULT_CANVAS_ITEM_TEXTURE_FILTER_NEAREST
	world_viewport.use_hdr_2d = true
	add_child(world_viewport)
	Game.world_viewport = world_viewport

	var bg := CanvasLayer.new()
	bg.name = "WorldDisplay"
	bg.layer = -10
	add_child(bg)
	world_tex = TextureRect.new()
	world_tex.name = "WorldTexture"
	world_tex.texture = world_viewport.get_texture()
	world_tex.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	world_tex.stretch_mode = TextureRect.STRETCH_SCALE
	world_tex.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	world_tex.set_anchors_preset(Control.PRESET_FULL_RECT)
	world_tex.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bg.add_child(world_tex)

	hud_layer = CanvasLayer.new()
	hud_layer.name = "HUD"
	hud_layer.layer = 1
	add_child(hud_layer)
	ui_layer = CanvasLayer.new()
	ui_layer.name = "UI"
	ui_layer.layer = 2
	add_child(ui_layer)

func _apply_settings() -> void:
	_apply_resolution()

func _apply_resolution() -> void:
	var win := get_window()
	var scale := clampf(float(Settings.get_value("res_scale")), 0.25, 1.0)
	var px := Vector2(win.size)
	if px.x < 16.0 or px.y < 16.0:
		px = Vector2(1920, 1080)
	var want := Vector2i(maxi(64, roundi(px.x * scale)), maxi(64, roundi(px.y * scale)))
	if world_viewport.size != want:
		world_viewport.size = want
