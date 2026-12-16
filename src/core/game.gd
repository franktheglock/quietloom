extends Node
## Global game state and references. Other modules read these instead of reaching through the tree.

var mode: int = C.GAME_NORMAL            # C.GAME_NORMAL / C.GAME_CREATIVE
var player_mode: int = C.PM_PILOT        # C.PM_*
var galaxy_seed: int = 0
var time: float = 0.0                    # simulated seconds since the save was loaded

var main: Node = null                    # src/main.gd
var world_viewport: SubViewport = null   # the world renders in here (resolution scale, post FX)
var world: Node2D = null                 # contents of the current system / arena
var camera: Camera2D = null              # world camera (inside world_viewport)
var player: Node = null                  # Player state machine
var system: Node = null                  # current star system (null in the arena)
var hud: Node = null
var ui: Node = null                      # screen manager (menus, builder, inventory, maps)
var fx: Node = null                      # effects layer (src/fx/fx.gd), created by main inside the world viewport
var projectiles: Node = null             # Projectiles node owned by the combat manager
var combat: Node = null                  # CombatManager (weapons, projectiles, salvage)
var crew: Node = null                    # CrewSpawner (crew, turrets, interior crew brains)
var director: Node = null                # AIDirector (encounter waves, traders)

var action_paused: bool = false          # tactical map / pause-and-aim: world frozen, UI live

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS

func _physics_process(delta: float) -> void:
	if not get_tree().paused and not action_paused:
		time += delta

func is_creative() -> bool:
	return mode == C.GAME_CREATIVE

func set_player_mode(m: int) -> void:
	if m == player_mode:
		return
	var old := player_mode
	player_mode = m
	Ev.emit("player_mode", {"mode": m, "old": old})

## Mouse position in world coordinates (the world lives in a SubViewport, so never use
## get_global_mouse_position() on world nodes directly).
func world_mouse() -> Vector2:
	if camera == null or world_viewport == null:
		return Vector2.ZERO
	var root := get_tree().root
	var win_pos: Vector2 = root.get_mouse_position()                 # canvas units of the root viewport
	var vis: Vector2 = root.get_visible_rect().size
	var px: Vector2 = world_viewport.get_visible_rect().size
	var uv := Vector2(win_pos.x / maxf(vis.x, 1.0), win_pos.y / maxf(vis.y, 1.0))
	return camera.get_screen_center_position() + (uv - Vector2(0.5, 0.5)) * px / camera.zoom

## World position to root-viewport canvas coordinates (for HUD overlays such as target brackets).
func world_to_screen(p: Vector2) -> Vector2:
	if camera == null or world_viewport == null:
		return Vector2.ZERO
	var root := get_tree().root
	var vis: Vector2 = root.get_visible_rect().size
	var px: Vector2 = world_viewport.get_visible_rect().size
	var d := (p - camera.get_screen_center_position()) * camera.zoom
	return vis * 0.5 + Vector2(d.x * vis.x / maxf(px.x, 1.0), d.y * vis.y / maxf(px.y, 1.0))
