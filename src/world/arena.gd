class_name Arena
extends Node2D
## Reusable space sandbox: parallax star/nebula background plus static asteroids with a clear zone
## around `spawn_point`. Later milestones (combat, boarding) add their own nodes as children of the
## arena; `clear()` removes everything except the background. `variant` ("default", "empty",
## "dense") can be chosen with the user argument `--arena=<variant>`.
##
## `_ready()` builds the arena for `variant`; call `build(variant)` to rebuild at runtime.

const ARENA_SEED := 0x51A7A11E
const SPAWN_CLEAR_RADIUS := 860.0     # no asteroid surface inside this distance of spawn_point
const ASTEROID_MIN_R := 60.0
const ASTEROID_MAX_R := 260.0
const ROCK_GAP := 110.0               # minimum free space between two asteroid surfaces
const JITTER_POS := 22.0
const JITTER_R := 6.0

## Hand-tuned base field (world px, spawn at the origin, ship faces +X): a few rocks frame the
## spawn view just outside the clear zone, the rest are scattered across the flight corridor.
## Positions and radii get a small deterministic jitter each build (see _populate).
const ASTEROID_LAYOUT: Array[Dictionary] = [
	{"pos": Vector2(1120.0, -180.0), "r": 170.0},
	{"pos": Vector2(960.0, 300.0), "r": 80.0},
	{"pos": Vector2(-1170.0, 170.0), "r": 190.0},
	{"pos": Vector2(-1000.0, -460.0), "r": 70.0},
	{"pos": Vector2(1950.0, -560.0), "r": 250.0},
	{"pos": Vector2(2150.0, 420.0), "r": 100.0},
	{"pos": Vector2(2700.0, -90.0), "r": 170.0},
	{"pos": Vector2(1550.0, -1380.0), "r": 210.0},
	{"pos": Vector2(900.0, 1550.0), "r": 180.0},
	{"pos": Vector2(2950.0, 1100.0), "r": 230.0},
	{"pos": Vector2(-2250.0, 700.0), "r": 90.0},
	{"pos": Vector2(-1850.0, -1000.0), "r": 220.0},
	{"pos": Vector2(-3000.0, -250.0), "r": 260.0},
	{"pos": Vector2(3500.0, -1700.0), "r": 65.0},
]

## Extra rocks for `--arena=dense`.
const DENSE_EXTRA: Array[Dictionary] = [
	{"pos": Vector2(4400.0, 300.0), "r": 200.0},
	{"pos": Vector2(-4300.0, 1500.0), "r": 240.0},
	{"pos": Vector2(600.0, -3800.0), "r": 230.0},
	{"pos": Vector2(3800.0, 2600.0), "r": 180.0},
	{"pos": Vector2(-500.0, 3900.0), "r": 210.0},
	{"pos": Vector2(4800.0, -1000.0), "r": 150.0},
	{"pos": Vector2(-4600.0, -2200.0), "r": 190.0},
	{"pos": Vector2(1200.0, 3400.0), "r": 110.0},
]

var variant: String = "default"
var spawn_point: Vector2 = Vector2.ZERO
var asteroids: Array[Asteroid] = []
var background: ArenaBackground = null

var _asteroid_root: Node2D = null
var _rng: RandomNumberGenerator = null

func _ready() -> void:
	build()

## (Re)builds the background (once) and populates the variant's asteroid field.
func build(p_variant: String = "") -> void:
	if p_variant != "":
		variant = p_variant
	clear()
	if background == null or not is_instance_valid(background):
		background = ArenaBackground.new()
		background.name = "Background"
		background.z_index = -100
		add_child(background)
		move_child(background, 0)
	background.setup_layers(ARENA_SEED)
	_populate()

## Removes everything except the background (asteroids, vessels, projectiles, ...).
func clear() -> void:
	asteroids.clear()
	_asteroid_root = null
	for c: Node in get_children():
		if c == background:
			continue
		remove_child(c)
		c.queue_free()

## Adds one static asteroid at world position `pos` with the given radius (px).
func add_asteroid(pos: Vector2, radius: float) -> Asteroid:
	if _asteroid_root == null or not is_instance_valid(_asteroid_root):
		_asteroid_root = Node2D.new()
		_asteroid_root.name = "Asteroids"
		add_child(_asteroid_root)
	if _rng == null:
		_rng = RandomNumberGenerator.new()
		_rng.seed = ARENA_SEED
	var a := Asteroid.new()
	a.name = "Asteroid"
	a.position = pos
	a.setup(clampf(radius, 8.0, 4000.0), _rng.randi())
	_asteroid_root.add_child(a)
	asteroids.append(a)
	return a

func asteroid_count_target() -> int:
	match variant:
		"empty", "none":
			return 0
		"dense":
			return ASTEROID_LAYOUT.size() + DENSE_EXTRA.size()
		_:
			return ASTEROID_LAYOUT.size()

# --- internals ------------------------------------------------------------------------------

func _populate() -> void:
	var layout: Array[Dictionary] = []
	if variant != "empty" and variant != "none":
		layout.append_array(ASTEROID_LAYOUT)
		if variant == "dense":
			layout.append_array(DENSE_EXTRA)
	if _rng == null:
		_rng = RandomNumberGenerator.new()
	_rng.seed = ARENA_SEED
	var placed: Array[Dictionary] = []
	for e: Dictionary in layout:
		var base_pos: Vector2 = spawn_point + (e["pos"] as Vector2)
		var base_r: float = float(e["r"])
		var radius := clampf(base_r + _rng.randf_range(-JITTER_R, JITTER_R), ASTEROID_MIN_R, ASTEROID_MAX_R)
		var pos := base_pos + Vector2(_rng.randf_range(-JITTER_POS, JITTER_POS), _rng.randf_range(-JITTER_POS, JITTER_POS))
		if not _spot_ok(pos, radius, placed):
			pos = base_pos
			radius = base_r
		add_asteroid(pos, radius)
		placed.append({"pos": pos, "r": radius})

func _spot_ok(pos: Vector2, radius: float, placed: Array[Dictionary]) -> bool:
	if pos.distance_to(spawn_point) - radius < SPAWN_CLEAR_RADIUS:
		return false
	for e: Dictionary in placed:
		var ep: Vector2 = e["pos"]
		var er: float = float(e["r"])
		if pos.distance_to(ep) < radius + er + ROCK_GAP:
			return false
	return true
