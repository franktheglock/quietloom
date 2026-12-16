extends Node
## Bootstrap. Owns the world SubViewport (resolution scale and post FX), plus the HUD and UI layers.
## The world (Game.world, Game.camera) lives inside world_viewport; HUD and screens live in the root.
## Start order: Arena -> CameraRig -> Player -> HUD -> ScreenManager, then the starter ship spawns.
## User argument: `--arena=<variant>` (default | empty | dense).

## Screens registered with the ScreenManager on start: screen name -> script path.
## Guarded by ResourceLoader.exists(), so screens not present in this build are skipped.
const SCREENS: Dictionary = {
	"pause": "res://src/ui/pause_menu.gd",
	"builder": "res://src/builder/builder_screen.gd",
}

const DEFAULT_ARENA := "default"

var world_viewport: SubViewport
var world_tex: TextureRect
var hud_layer: CanvasLayer
var ui_layer: CanvasLayer
var arena_variant: String = DEFAULT_ARENA

func _ready() -> void:
	Game.main = self
	arena_variant = _parse_arena_arg()
	_build()
	Ev.on("settings_changed", _apply_settings)
	get_window().size_changed.connect(_apply_resolution)
	_apply_settings()

func _exit_tree() -> void:
	Ev.off("settings_changed", _apply_settings)
	if is_inside_tree():
		get_tree().paused = false
	if Game.main == self:
		Game.main = null
		Game.world = null
		Game.camera = null
		Game.player = null
		Game.hud = null
		Game.ui = null
		Game.fx = null
		Game.director = null
		Game.combat = null
		Game.projectiles = null
		Game.crew = null

func _build() -> void:
	# --- world viewport and root-viewport display (structure kept from the bootstrap) ---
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
	hud_layer.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(hud_layer)
	ui_layer = CanvasLayer.new()
	ui_layer.name = "UI"
	ui_layer.layer = 2
	ui_layer.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(ui_layer)

	# --- world contents (order matters: Arena, CameraRig, Player, HUD, ScreenManager) ---
	var arena := Arena.new()
	arena.name = "Arena"
	arena.variant = arena_variant
	world_viewport.add_child(arena)
	Game.world = arena

	# Encounter director: procedural pirate waves and neutral traders around the player. Ambient
	# spawning is off for the empty sandbox and in headless runs (tests drive it explicitly).
	var director := AIDirector.new()
	director.name = "AIDirector"
	var ambient := arena_variant != "empty" and DisplayServer.get_name() != "headless"
	director.auto_waves = ambient
	director.ambient_traders = ambient
	arena.add_child(director)
	Game.director = director

	# Combat: projectiles, weapon controllers attached to every vessel, salvage pickups.
	var cm := CombatManager.new()
	cm.name = "CombatManager"
	arena.add_child(cm)
	Game.combat = cm

	# Crew: patrols, guards, stealth vision and internal turrets for every crewed vessel. Lives in
	# the world viewport (not under Arena) so Arena.clear() does not remove it.
	var crew := CrewSpawner.new()
	crew.name = "CrewSpawner"
	world_viewport.add_child(crew)
	Game.crew = crew

	var cam := CameraRig.new()
	cam.name = "CameraRig"
	world_viewport.add_child(cam)
	cam.make_current()
	Game.camera = cam

	# Effects layer: pooled particles, explosions, debris, flashes, shake and the glow environment.
	# Lives directly in the world viewport (not under Arena, whose clear() removes everything).
	var fx := Fx.new()
	fx.name = "Fx"
	world_viewport.add_child(fx)
	Game.fx = fx

	var player := Player.new()
	player.name = "Player"
	add_child(player)
	Game.player = player

	var hud := Hud.new()
	hud.name = "Hud"
	hud_layer.add_child(hud)
	hud.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	Game.hud = hud

	var ui := ScreenManager.new()
	ui.name = "ScreenManager"
	ui_layer.add_child(ui)
	Game.ui = ui
	for screen_name_v: Variant in SCREENS:
		var screen_name := str(screen_name_v)
		var screen_path := str(SCREENS[screen_name_v])
		if ResourceLoader.exists(screen_path):
			ui.register(screen_name, screen_path)

	# --- the player's starter ship at the arena spawn ---
	player.spawn_ship(ExampleDesigns.starter_ship(), arena.spawn_point)

func _parse_arena_arg() -> String:
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--arena="):
			var v := a.substr(8).strip_edges()
			if v != "":
				return v
	return DEFAULT_ARENA

func _apply_settings(_data: Dictionary = {}) -> void:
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
