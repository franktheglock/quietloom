class_name Planet
extends Node2D
## The surface logic of one planet or moon: a huge flat disc at `center` with radius `radius`.
## Owns the deterministic terrain generator, the streamed tile world / chunk sprites, the
## orbit orb, day/night tint, weather, flora, creatures and points of interest.
##
## Contract (Milestone 4):
##   p.setup(body_seed, biome_id, radius_px, center_px, opts)
##   p.set_view_mode("orbit" | "approach" | "surface")        every physics tick (cheap)
##   p.update_streaming(camera_center, view_size_world, zoom)  per frame when near the camera
##   p.tick(delta) is driven by the Planet's own _physics_process (and is safe to call directly)

const VIEW_ORBIT := "orbit"
const VIEW_APPROACH := "approach"
const VIEW_SURFACE := "surface"
const TILE_PX := 16.0
const LANDING_EDGE_MARGIN := 24.0
const CREATURE_CELL_PX := 512.0
const HAZARD_TYPES := ["thermal", "cold", "toxic", "acid", "radiation"]

const FLORA_PREFIXES := [
	"Gloam", "Rime", "Ashen", "Verdant", "Umbral", "Solar", "Thorn", "Mist", "Crystal", "Ember",
	"Hollow", "Dusk", "Lumen", "Storm", "Mire", "Void", "Amber", "Pale", "Cinder", "Tide",
	"Moss", "Dew", "Sable", "Violet", "Sun", "Frost", "Briar", "Dune", "Echo", "Flint",
]
const CREATURE_PREFIXES := [
	"Rimeback", "Duskmane", "Thornhide", "Gloamstep", "Sunscale", "Ashenclaw", "Mireborn",
	"Dustcrawl", "Lumeneye", "Stormcrest", "Hollowback", "Sablecoat", "Amberhorn", "Palecrest",
	"Voidwing", "Cinderpelt", "Tidereed", "Mossback", "Flintfoot", "Echohide", "Briarcoat",
	"Frostmane", "Duneshadow", "Gravetusk",
]

# --- public data model ----------------------------------------------------------------------
var center: Vector2 = Vector2.ZERO
var radius: float = 9000.0
var atmo_height: float = 1620.0
var biome: Dictionary = {}
var biome_id: String = ""
var seed_value: int = 1
var kind: String = "planet"
var surface_gravity: float = 1.0
var unique_resources: Array = []
var poi_list: Array = []
var has_life: bool = true
var atmosphere: Dictionary = {}
## Seconds of Game.time per full day/night cycle (default 8 minutes). Changing it keeps the
## current time of day and changes the speed from there.
var day_length: float = 480.0:
	set(value):
		var nv := maxf(value, 0.5)
		var cur := fposmod((Game.time - _time_anchor) / maxf(day_length, 0.001), 1.0)
		day_length = nv
		_time_anchor = Game.time - cur * nv
var sun_dir: Vector2 = Vector2.UP
var view_mode: String = VIEW_ORBIT
## True while the camera is close enough to the disc for surface streaming / overlays.
var camera_in_range: bool = false

# --- owned subsystems -----------------------------------------------------------------------
var world: TileWorld = null
var gen: TerrainGen = null
var store: ChunkStore = null
var weather: Weather = null
var flora: Flora = null
var creatures: Array[Creature] = []
var canvas_modulate: CanvasModulate = null
var orb_sprite: Sprite2D = null
var halo_sprite: Sprite2D = null
var chunks_root: Node2D = null

var _time_anchor: float = 0.0
var _starter_thrust: float = 8000.0
var _last_stream_center: Vector2 = Vector2.ZERO
var _last_stream_view: Vector2 = Vector2(1920.0, 1080.0)
var _has_streamed: bool = false
var _last_creature_cell: Vector2i = Vector2i(2147483, 2147483)
var _creature_cells: Dictionary = {}     # Vector2i -> Array[Creature]
var _ready_done: bool = false
var _last_sky_tint: Color = Color(-1.0, -1.0, -1.0, -1.0)
var _last_sky_sun: Vector2 = Vector2(2.0, 2.0)

## Time of day in 0..1 (0 dawn, 0.25 noon, 0.5 dusk, 0.75 midnight). Advances with Game.time
## once per `day_length` seconds; assigning it re-anchors the cycle.
var time_of_day: float:
	get:
		return fposmod((Game.time - _time_anchor) / maxf(day_length, 0.001), 1.0)
	set(value):
		_time_anchor = Game.time - fposmod(value, 1.0) * maxf(day_length, 0.001)

func _init() -> void:
	z_index = 0
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF

func _ready() -> void:
	_ready_done = true
	_apply_view_mode()
	_update_sky()

func _physics_process(delta: float) -> void:
	tick(delta)

# --- setup ----------------------------------------------------------------------------------

func _default_name() -> String:
	var bt: Variant = DB.table("biomes")
	var bname := biome_id.capitalize()
	if bt is Dictionary and (bt as Dictionary).has(biome_id):
		var bn := str((bt as Dictionary)[biome_id].get("name", biome_id))
		if bn != "":
			bname = bn
	var first := bname.split(" ")[0]
	var pre := ["Kesta", "Vorn", "Thal", "Oren", "Mira", "Luma", "Sable", "Ixi", "Quel", "Bram", "Ythra", "Corv", "Tela", "Rho"]
	var pi := TerrainGen.hash_int(seed_value, 0xAA1, 3) % pre.size()
	return "%s %s" % [pre[pi], first]

func _biome_color(key: String, fallback: Color) -> Color:
	var v: Variant = biome.get(key, null)
	if v is Array and (v as Array).size() >= 3:
		return Color(float((v as Array)[0]), float((v as Array)[1]), float((v as Array)[2]))
	return fallback

func setup(body_seed: int, p_biome_id: String, radius_px: float, center_px: Vector2, opts: Dictionary = {}) -> void:
	seed_value = body_seed
	biome_id = p_biome_id
	var bt: Variant = DB.table("biomes")
	var bd: Dictionary = {}
	if bt is Dictionary:
		var bdict: Dictionary = bt
		if bdict.has(biome_id) and bdict[biome_id] is Dictionary:
			bd = bdict[biome_id]
		elif not bdict.is_empty():
			var keys: Array = bdict.keys()
			keys.sort()
			biome_id = str(keys[0])
			bd = bdict[keys[0]]
	biome = bd
	radius = maxf(radius_px, 128.0)
	center = center_px
	position = center_px
	atmo_height = float(opts.get("atmo_height", radius * 0.18))
	kind = str(opts.get("kind", "planet"))
	day_length = maxf(float(opts.get("day_length", 480.0)), 0.5)
	if opts.has("name"):
		name = str(opts["name"])
	elif String(name) == "" or String(name) == "Planet":
		name = _default_name()
	surface_gravity = float(biome.get("gravity", 1.0))
	var ore_v: Variant = biome.get("ore", [])
	unique_resources = (ore_v as Array).duplicate() if ore_v is Array else []
	atmosphere = {
		"breathable": bool(biome.get("breathable", false)),
		"hazard_type": str(biome.get("hazard_type", "none")),
		"hazard_name": str(biome.get("hazard_name", "None")),
		"hazard_risk": float(biome.get("hazard_risk", 0.0)),
		"temps": (biome.get("temps", [0, 30]) as Array).duplicate() if biome.get("temps", [0, 30]) is Array else [0, 30],
		"pressure": float(biome.get("pressure", 1.0)),
	}
	has_life = float(biome.get("flora_density", 0.0)) > 0.0 or float(biome.get("creature_density", 0.0)) > 0.0
	# points of interest + clearings
	poi_list = Poi.generate(seed_value, radius, center, biome_id)
	var clearings := Poi.build_clearings(seed_value, radius, center, poi_list)
	gen = TerrainGen.new(seed_value, biome, radius)
	gen.origin = center - Vector2(radius, radius)
	gen.clearings = clearings
	world = TileWorld.new(int(TILE_PX), C.CHUNK)
	chunks_root = Node2D.new()
	chunks_root.name = "Terrain"
	add_child(chunks_root)
	store = ChunkStore.new()
	store.setup(chunks_root, world, gen, gen.origin, radius, seed_value)
	_build_orb()
	# weather
	weather = Weather.new()
	weather.name = "Weather"
	add_child(weather)
	weather.setup(self, seed_value)
	# flora
	flora = Flora.new()
	flora.name = "Flora"
	add_child(flora)
	flora.setup(self)
	# day/night tint
	canvas_modulate = CanvasModulate.new()
	canvas_modulate.name = "DayNight"
	add_child(canvas_modulate)
	canvas_modulate.visible = false
	# clock
	var init_t := float(opts.get("time_of_day", fposmod(float(seed_value) * 0.6180339 + 0.13, 1.0)))
	_time_anchor = Game.time - fposmod(init_t, 1.0) * day_length
	view_mode = VIEW_ORBIT
	_last_stream_center = center
	_creature_cells.clear()
	_last_creature_cell = Vector2i(2147483, 2147483)
	_last_sky_tint = Color(-1.0, -1.0, -1.0, -1.0)
	_last_sky_sun = Vector2(2.0, 2.0)
	_update_sky()
	_apply_view_mode()

func _build_orb() -> void:
	var atmo := _biome_color("atmo_color", Color(0.5, 0.72, 1.0))
	halo_sprite = Sprite2D.new()
	halo_sprite.name = "Atmosphere"
	halo_sprite.texture = OrbPainter.halo_texture()
	halo_sprite.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	var hs := radius / (64.0 * OrbPainter.HALO_RATIO)
	halo_sprite.scale = Vector2(hs, hs)
	halo_sprite.modulate = Color(atmo.r, atmo.g, atmo.b, 0.9)
	var hm := CanvasItemMaterial.new()
	hm.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	halo_sprite.material = hm
	halo_sprite.z_index = -11
	add_child(halo_sprite)
	orb_sprite = Sprite2D.new()
	orb_sprite.name = "Orb"
	orb_sprite.texture = OrbPainter.orb_texture(seed_value, biome_id, biome)
	var os := radius / 128.0
	orb_sprite.scale = Vector2(os, os)
	orb_sprite.z_index = -10
	var om := ShaderMaterial.new()
	om.shader = OrbPainter.get_shader()
	om.set_shader_parameter("sun_dir", sun_dir)
	orb_sprite.material = om
	add_child(orb_sprite)

# --- view mode / streaming ------------------------------------------------------------------

## "orbit" | "approach" | "surface". Cheap when called repeatedly with the same mode.
func set_view_mode(mode: String) -> void:
	if mode != VIEW_ORBIT and mode != VIEW_APPROACH and mode != VIEW_SURFACE:
		return
	if mode == view_mode and _ready_done:
		return
	view_mode = mode
	_apply_view_mode()

func _apply_view_mode() -> void:
	if orb_sprite == null:
		return
	match view_mode:
		VIEW_ORBIT:
			if store != null and store.loaded_count() > 0:
				store.unload_all()
			_despawn_all_creatures()
			camera_in_range = false
			if flora != null:
				flora.set_active(false)
				flora.clear_cells()
			orb_sprite.visible = true
			halo_sprite.visible = true
			chunks_root.visible = false
			canvas_modulate.visible = false
		VIEW_APPROACH:
			camera_in_range = false
			orb_sprite.visible = true
			halo_sprite.visible = true
			chunks_root.visible = true
			canvas_modulate.visible = false
			if flora != null:
				flora.set_active(false)
			_despawn_all_creatures()
		VIEW_SURFACE:
			camera_in_range = true
			orb_sprite.visible = false
			halo_sprite.visible = false
			chunks_root.visible = true
			canvas_modulate.visible = true
			if not _ready_done or is_inside_tree():
				if flora != null:
					flora.set_active(true)
			_last_creature_cell = Vector2i(2147483, 2147483)
		_:
			pass
	_update_sky()

## Called once per frame by the system node for planets near the camera.
## `view_size` is the camera's view size in world pixels. No-op in orbit mode.
func update_streaming(camera_center: Vector2, view_size: Vector2, zoom: float = 1.0) -> void:
	if view_mode == VIEW_ORBIT or store == null:
		return
	_last_stream_center = camera_center
	_last_stream_view = view_size
	var off := camera_center - center
	var far_limit := radius + atmo_height + view_size.length() * 0.5 + 1024.0
	if off.length_squared() > far_limit * far_limit:
		# camera far from the disc: free everything and stop surface actors
		if camera_in_range or store.loaded_count() > 0 or not creatures.is_empty():
			store.unload_all()
			_despawn_all_creatures()
			if flora != null:
				flora.set_active(false)
				flora.clear_cells()
		camera_in_range = false
		return
	camera_in_range = true
	if view_mode == VIEW_SURFACE and flora != null and not flora.active:
		if not _ready_done or is_inside_tree():
			flora.set_active(true)
	store.stream(camera_center, view_size)
	store.consume_dirty()
	if view_mode == VIEW_SURFACE:
		if flora != null:
			flora.update_around(camera_center, view_size)
		_update_creatures_near(camera_center, view_size)

## Alias for update_streaming with a plain view size.
func stream(center_world: Vector2, view_size_px: Vector2) -> void:
	update_streaming(center_world, view_size_px, 1.0)

## Generates/loads chunks covering `view_rect` (world px) around `world_pos`.
func ensure_chunks_around(world_pos: Vector2, view_rect: Rect2, zoom: float = 1.0) -> void:
	var vs := view_rect.size
	var c := view_rect.get_center() if vs.x > 0.0 and vs.y > 0.0 else world_pos
	if vs.x <= 0.0 or vs.y <= 0.0:
		vs = Vector2(1600.0, 900.0) / maxf(zoom, 0.05)
	update_streaming(c, vs, zoom)

## Per-physics-tick update (time of day, tint, weather, hazards, creatures). In orbit mode
## this only refreshes the clock/sun uniforms and returns immediately.
func tick(delta: float) -> void:
	if gen == null:
		return
	_update_sky()
	if view_mode == VIEW_ORBIT:
		return
	if weather != null:
		weather.tick(delta)
	if view_mode == VIEW_SURFACE and _has_streamed:
		_update_creatures_near(_last_stream_center, _last_stream_view)
	_apply_weather_to_vessels(delta)

# --- day / night ----------------------------------------------------------------------------

func _update_sky() -> void:
	if gen == null:
		return
	var t := time_of_day
	sun_dir = Vector2(cos(t * TAU), -sin(t * TAU))
	# Assigning CanvasModulate.color / shader uniforms dirties the canvas and material, so skip
	# the write when the value is visually unchanged (very slow day cycles, static weather).
	if canvas_modulate != null:
		var tint := current_tint()
		if absf(tint.r - _last_sky_tint.r) > 0.001 or absf(tint.g - _last_sky_tint.g) > 0.001 \
				or absf(tint.b - _last_sky_tint.b) > 0.001:
			canvas_modulate.color = tint
			_last_sky_tint = tint
	if orb_sprite != null and orb_sprite.material is ShaderMaterial:
		if sun_dir.distance_squared_to(_last_sky_sun) > 1.0e-6:
			(orb_sprite.material as ShaderMaterial).set_shader_parameter("sun_dir", sun_dir)
			_last_sky_sun = sun_dir

## Combined day/night + weather visibility tint for the CanvasModulate.
func current_tint() -> Color:
	var day_c := _biome_color("day_tint", Color(1.0, 0.98, 0.93))
	var night_c := _biome_color("night_tint", Color(0.28, 0.36, 0.6))
	var dusk_c := Color(1.0, 0.6, 0.34)
	var s := -sun_dir.y
	var c: Color
	if s >= 0.0:
		c = dusk_c.lerp(day_c, smoothstep(0.0, 0.4, s))
	else:
		c = dusk_c.lerp(night_c, smoothstep(0.0, 0.45, -s))
	if weather != null:
		var w := weather.visibility_tint()
		c = Color(c.r * w.r, c.g * w.g, c.b * w.b, 1.0)
	return c

## 0 = night, 1 = full daylight.
func daylight() -> float:
	return clampf(-sun_dir.y * 0.5 + 0.5, 0.0, 1.0)

# --- world queries --------------------------------------------------------------------------

func contains_world(p: Vector2) -> bool:
	return p.distance_squared_to(center) <= radius * radius

func world_to_tile(world_pos: Vector2) -> Vector2i:
	var origin := gen.origin
	return Vector2i(floori((world_pos.x - origin.x) / TILE_PX), floori((world_pos.y - origin.y) / TILE_PX))

func tile_to_world(tx: int, ty: int) -> Vector2:
	var origin := gen.origin
	return Vector2(origin.x + (float(tx) + 0.5) * TILE_PX, origin.y + (float(ty) + 0.5) * TILE_PX)

func tile_at_tile(tx: int, ty: int) -> int:
	return store.tile_at(tx, ty)

func tile_at(world_pos: Vector2) -> int:
	var wt := world_to_tile(world_pos)
	return store.tile_at(wt.x, wt.y)

func tile_flags_at(world_pos: Vector2) -> int:
	return TileWorld.flags_of(tile_at(world_pos))

func is_solid_at(world_pos: Vector2) -> bool:
	return (tile_flags_at(world_pos) & C.T_SOLID) != 0

func is_liquid_at(world_pos: Vector2) -> bool:
	return (tile_flags_at(world_pos) & C.T_LIQUID) != 0

func is_hazard_tile_at(world_pos: Vector2) -> bool:
	return (tile_flags_at(world_pos) & C.T_HAZARD) != 0

## Walkable ground: inside the disc, floor, not solid, not liquid, not a hazard tile.
func is_walkable_at(world_pos: Vector2) -> bool:
	if not contains_world(world_pos):
		return false
	var f := tile_flags_at(world_pos)
	return (f & C.T_FLOOR) != 0 and (f & C.T_SOLID) == 0 and (f & C.T_LIQUID) == 0 and (f & C.T_HAZARD) == 0

func _blocks_tile(id: int, sight: bool) -> bool:
	if id <= 0:
		return false
	var f := TileWorld.flags_of(id)
	if sight:
		if (f & C.T_VISION) != 0:
			return true
		return (f & C.T_SOLID) != 0 and (f & C.T_GLASS) == 0
	return (f & C.T_SOLID) != 0

func _trace_tiles(from: Vector2, to: Vector2, sight: bool) -> Dictionary:
	var miss := {"hit": false, "pos": to, "normal": Vector2.ZERO, "tile": Vector2i(-1, -1), "id": 0}
	if gen == null:
		return miss
	var origin := gen.origin
	var d_all := to - from
	var a := d_all.length_squared()
	# clip the segment to the disc (terrain only exists inside)
	var ox := from.x - center.x
	var oy := from.y - center.y
	var rl := radius + 0.5
	var c := ox * ox + oy * oy - rl * rl
	var t0 := 0.0
	var t1 := 1.0
	if a < 1e-9:
		if c > 0.0:
			return miss
	else:
		var b := 2.0 * (ox * d_all.x + oy * d_all.y)
		var disc := b * b - 4.0 * a * c
		if disc < 0.0:
			return miss
		var sq := sqrt(disc)
		t0 = maxf(0.0, (-b - sq) / (2.0 * a))
		t1 = minf(1.0, (-b + sq) / (2.0 * a))
		if t0 > t1:
			return miss
	var start_pt := from + d_all * t0
	var end_pt := from + d_all * t1
	var d := end_pt - start_pt
	if d.length_squared() < 1e-9:
		return miss
	var tx := floori((start_pt.x - origin.x) / TILE_PX)
	var ty := floori((start_pt.y - origin.y) / TILE_PX)
	var id0 := store.tile_at(tx, ty)
	if _blocks_tile(id0, sight):
		return {"hit": true, "pos": start_pt, "normal": -d.normalized(), "tile": Vector2i(tx, ty), "id": id0}
	var step_x := 0
	var step_y := 0
	var t_delta_x := INF
	var t_delta_y := INF
	var t_max_x := INF
	var t_max_y := INF
	if d.x > 0.0:
		step_x = 1
		t_delta_x = TILE_PX / d.x
		t_max_x = (origin.x + float(tx + 1) * TILE_PX - start_pt.x) / d.x
	elif d.x < 0.0:
		step_x = -1
		t_delta_x = TILE_PX / -d.x
		t_max_x = (origin.x + float(tx) * TILE_PX - start_pt.x) / d.x
	if d.y > 0.0:
		step_y = 1
		t_delta_y = TILE_PX / d.y
		t_max_y = (origin.y + float(ty + 1) * TILE_PX - start_pt.y) / d.y
	elif d.y < 0.0:
		step_y = -1
		t_delta_y = TILE_PX / -d.y
		t_max_y = (origin.y + float(ty) * TILE_PX - start_pt.y) / d.y
	var tx_end := floori((end_pt.x - origin.x) / TILE_PX)
	var ty_end := floori((end_pt.y - origin.y) / TILE_PX)
	var max_steps := absi(tx_end - tx) + absi(ty_end - ty) + 4
	var steps := 0
	while steps < max_steps:
		steps += 1
		var normal: Vector2
		var t := 0.0
		if t_max_x < t_max_y:
			t = t_max_x
			if t > 1.0:
				break
			tx += step_x
			t_max_x += t_delta_x
			normal = Vector2(-float(step_x), 0.0)
		else:
			t = t_max_y
			if t > 1.0:
				break
			ty += step_y
			t_max_y += t_delta_y
			normal = Vector2(0.0, -float(step_y))
		var id := store.tile_at(tx, ty)
		if _blocks_tile(id, sight):
			return {"hit": true, "pos": start_pt + d * t, "normal": normal, "tile": Vector2i(tx, ty), "id": id}
	return miss

## Ray vs terrain solids (glass included). Returns {hit, pos, normal, tile, id}.
func terrain_ray(from: Vector2, to: Vector2) -> Dictionary:
	return _trace_tiles(from, to, false)

func line_of_sight(a: Vector2, b: Vector2) -> bool:
	return not bool(_trace_tiles(a, b, true).get("hit", false))

# --- atmosphere / landing -------------------------------------------------------------------

func in_atmosphere(world_pos: Vector2) -> bool:
	var lim := radius + atmo_height
	return world_pos.distance_squared_to(center) <= lim * lim

## 0 at the disc surface edge, 1 at the outer rim of the atmosphere ring, negative deeper
## inside the disc.
func altitude(world_pos: Vector2) -> float:
	return (world_pos.distance_to(center) - radius) / maxf(atmo_height, 0.001)

func nearest_surface_point(from: Vector2) -> Vector2:
	var off := from - center
	var d := off.length()
	if d <= radius:
		return from
	return center + off * (radius / d)

## Pseudo terrain height in px at a world position (0 outside the disc).
func surface_height_at(world_pos: Vector2) -> float:
	if not contains_world(world_pos):
		return 0.0
	var wt := world_to_tile(world_pos)
	return gen.surface_height_px(wt.x, wt.y)

## {ok, reason}: the footprint centre must be over the disc and at least
## footprint_radius + 24 px inside the edge, with only ground (no liquid / wall) underneath.
func landing_check(world_pos: Vector2, footprint_radius: float) -> Dictionary:
	if gen == null:
		return {"ok": false, "reason": "uninitialised"}
	var foot := maxf(footprint_radius, 0.0)
	var dist := world_pos.distance_to(center)
	if dist > radius:
		return {"ok": false, "reason": "outside"}
	if dist + foot + LANDING_EDGE_MARGIN > radius:
		return {"ok": false, "reason": "edge"}
	var steps := maxi(1, int(ceil(foot / TILE_PX)))
	var step_px := maxf(foot / float(steps), 1.0)
	var ground := 0
	var liquid := 0
	var wall := 0
	var space := 0
	for iy in range(-steps, steps + 1):
		for ix in range(-steps, steps + 1):
			var off := Vector2(float(ix) * step_px, float(iy) * step_px)
			if off.length() > foot + 0.5:
				continue
			var p := world_pos + off
			var tid := tile_at(p)
			var f := TileWorld.flags_of(tid)
			if tid <= 0:
				space += 1
			elif (f & C.T_LIQUID) != 0:
				liquid += 1
			elif (f & C.T_SOLID) != 0:
				wall += 1
			else:
				ground += 1
	if space > 0:
		return {"ok": false, "reason": "outside"}
	if liquid > 0:
		return {"ok": false, "reason": "liquid"}
	if wall > 0:
		return {"ok": false, "reason": "wall"}
	if ground <= 0:
		return {"ok": false, "reason": "outside"}
	return {"ok": true, "reason": ""}

# --- mining / destruction -------------------------------------------------------------------

func _should_flood(tx: int, ty: int) -> bool:
	if gen.liquid_id <= 0:
		return false
	if gen.is_basin(tx, ty):
		return true
	var lid := gen.liquid_id
	for off: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
		if store.tile_at(tx + off.x, ty + off.y) == lid:
			return true
	return false

func _pick_drop(def: Dictionary, tx: int, ty: int) -> String:
	var drops_v: Variant = def.get("drop", null)
	if not (drops_v is Dictionary):
		return ""
	var drops: Dictionary = drops_v
	if drops.is_empty():
		return ""
	var roll := TerrainGen.hash01(seed_value, tx * 31 + 5, ty * 17 + 3)
	var keys: Array = drops.keys()
	keys.sort()
	var acc := 0.0
	for k_v: Variant in keys:
		acc += maxf(float(drops[k_v]), 0.0)
		if roll < acc:
			return str(k_v)
	return ""

func _damage_tile(tx: int, ty: int, amount: float) -> Dictionary:
	var id := world.get_tile(tx, ty)
	var out := {"tile": id, "broken": false, "drop": "", "became_liquid": false, "progress": 0.0}
	if id <= 0:
		return out
	var flags := TileWorld.flags_of(id)
	if (flags & C.T_LIQUID) != 0:
		return out
	var def := DB.tile(id)
	var hard := int(def.get("hard", 1))
	if hard <= 0:
		return out
	var new_id := world.damage(tx, ty, amount)
	if new_id != 0:
		out["progress"] = clampf(world.mine_progress(tx, ty) / float(hard), 0.0, 1.0)
		return out
	var was_solid := (flags & C.T_SOLID) != 0
	var replace := gen.dug_id if was_solid else gen.dirt_id
	if replace == id:
		# Breaking soft ground must visibly change the tile: pick another non-liquid ground
		# tile of the biome (dug -> dirt -> ground list) distinct from the original.
		var cands: Array[int] = [gen.dug_id, gen.dirt_id]
		for gid: int in gen.ground_ids:
			cands.append(gid)
		for cid: int in cands:
			if cid > 0 and cid != id and (TileWorld.flags_of(cid) & C.T_LIQUID) == 0:
				replace = cid
				break
	var became_liquid := false
	if _should_flood(tx, ty):
		replace = gen.liquid_id
		became_liquid = true
	world.set_tile(tx, ty, replace)
	store.record_edit(tx, ty, replace)
	out["broken"] = true
	out["drop"] = _pick_drop(def, tx, ty)
	out["became_liquid"] = became_liquid
	out["progress"] = 1.0
	return out

func _ensure_tile_loaded(tx: int, ty: int) -> void:
	if gen == null:
		return
	var cc := world.chunk_of(tx, ty)
	if not store.has_chunk(cc):
		store.load_chunk(cc)

## Mines the tile under `world_pos` by `power` hits. Returns
## {tile, broken, drop, became_liquid, progress}.
func mine_tile(world_pos: Vector2, power: float = 1.0) -> Dictionary:
	if gen == null or not contains_world(world_pos):
		return {"tile": 0, "broken": false, "drop": "", "became_liquid": false, "progress": 0.0}
	var wt := world_to_tile(world_pos)
	_ensure_tile_loaded(wt.x, wt.y)
	var res := _damage_tile(wt.x, wt.y, power)
	if bool(res["broken"]) or float(res["progress"]) > 0.0:
		store.consume_dirty()
	return res

## Applies `amount` damage to every mineable tile whose centre is within `radius` px of
## `world_pos`. Returns {broken: int, drops: {resource: count}, tiles: [...]}.
func damage_area(world_pos: Vector2, p_radius: float, amount: float) -> Dictionary:
	var res := {"broken": 0, "drops": {}, "tiles": []}
	if gen == null or p_radius <= 0.0 or amount <= 0.0:
		return res
	var wt0 := world_to_tile(world_pos - Vector2(p_radius, p_radius))
	var wt1 := world_to_tile(world_pos + Vector2(p_radius, p_radius))
	var r2 := p_radius * p_radius
	var any := false
	for ty in range(wt0.y, wt1.y + 1):
		for tx in range(wt0.x, wt1.x + 1):
			var tc := tile_to_world(tx, ty)
			if tc.distance_squared_to(world_pos) > r2:
				continue
			var cc := world.chunk_of(tx, ty)
			if not store.has_chunk(cc):
				store.load_chunk(cc)
			var tid := world.get_tile(tx, ty)
			if tid <= 0 or (TileWorld.flags_of(tid) & C.T_LIQUID) != 0:
				continue
			if int(DB.tile(tid).get("hard", 1)) <= 0:
				continue
			var one := _damage_tile(tx, ty, amount)
			if float(one["progress"]) > 0.0:
				any = true
			if bool(one["broken"]):
				res["broken"] = int(res["broken"]) + 1
				var drop := str(one["drop"])
				if drop != "":
					var drops: Dictionary = res["drops"]
					drops[drop] = int(drops.get(drop, 0)) + 1
				(res["tiles"] as Array).append({"tile": tid, "drop": drop, "tx": tx, "ty": ty, "became_liquid": bool(one["became_liquid"])})
	if any:
		store.consume_dirty()
	return res

# --- hazards / pressure / weather on vessels ------------------------------------------------

func _hazard_phase(type: String) -> float:
	var dayf := daylight()
	match type:
		"thermal":
			return 0.7 + 0.5 * dayf
		"cold":
			return 0.7 + 0.5 * (1.0 - dayf)
		"radiation":
			return 0.75 + 0.45 * dayf
		"acid", "toxic":
			return 1.0
	return 1.0

## {type, intensity} of the environmental hazard at a world position (on the surface).
func hazard_at(world_pos: Vector2) -> Dictionary:
	var out := {"type": "none", "intensity": 0.0}
	if gen == null:
		return out
	if not contains_world(world_pos):
		return {"type": "vacuum", "intensity": 0.0}
	var base_type := str(biome.get("hazard_type", "none"))
	var base_risk := float(biome.get("hazard_risk", 0.0))
	var res_type := "none"
	var val := 0.0
	if base_type != "none" and base_risk > 0.0:
		res_type = base_type
		val = base_risk * _hazard_phase(base_type)
	if weather != null:
		var hz := weather.hazard_info()
		var boost_v: Variant = hz.get("boost", {})
		if boost_v is Dictionary:
			var bv: Dictionary = boost_v
			if bv.has(base_type):
				val += float(bv[base_type])
		var w_type := str(hz.get("type", "none"))
		var w_int := float(hz.get("intensity", 0.0))
		if w_type != "none" and w_int > 0.0:
			if res_type == "none" or w_type == res_type:
				res_type = w_type
				val = maxf(val, w_int)
			elif w_int > val:
				res_type = w_type
				val = w_int
	val = clampf(val, 0.0, 1.0)
	if val < 0.02 or res_type == "none":
		return out
	out["type"] = res_type
	out["intensity"] = val
	return out

## Atmospheric pressure at a world position (0 in space / outside the disc).
func pressure_at(world_pos: Vector2) -> float:
	if gen == null or not contains_world(world_pos):
		return 0.0
	var base := float(biome.get("pressure", 1.0))
	if weather != null and weather.intensity > 0.02:
		base *= clampf(1.0 - 0.1 * weather.intensity * (weather.wind_fraction() / 0.08), 0.6, 1.05)
	return base

func _vessel_pos(vessel: Object) -> Vector2:
	if vessel is Node2D:
		return (vessel as Node2D).global_position
	if vessel.has_method("get_world_pos"):
		var v: Variant = vessel.call("get_world_pos")
		if v is Vector2:
			return v
	return center

## Applies weather to a vessel inside the atmosphere: storm wind push and (when the weather
## intensity is above 0.6) thermal / cold / acid / kinetic hull damage to the parts nearest
## the planet's outer surface, 1 to 3 dps per part.
func apply_weather_to(vessel: Object, delta: float) -> void:
	if vessel == null or not is_instance_valid(vessel) or weather == null or delta <= 0.0:
		return
	# A parked/landed (frozen) ship is sheltered from storms: weather never chews up a ship
	# sitting on a pad or the ground while the pilot is out exploring.
	if vessel is RigidBody2D and (vessel as RigidBody2D).freeze:
		return
	var wp := _vessel_pos(vessel)
	if not in_atmosphere(wp):
		return
	var wf := weather.wind_fraction()
	if wf > 0.0 and vessel is RigidBody2D:
		var thrust_ref := maxf(_starter_thrust, 500.0)
		var force := weather.wind_dir() * (thrust_ref * wf)
		(vessel as RigidBody2D).apply_central_force(force)
	if Game.is_creative():
		return
	var hd := weather.hull_damage()
	if hd.is_empty():
		return
	if not vessel.has_method("living_parts") or not vessel.has_method("damage_part"):
		return
	var parts_v: Variant = vessel.call("living_parts")
	if not (parts_v is Array):
		return
	var parts: Array = parts_v
	if parts.is_empty():
		return
	var dps := float(hd.get("dps", 0.0))
	var dtype := str(hd.get("type", "thermal"))
	if dps <= 0.0:
		return
	var has_pwp: bool = vessel.has_method("part_world_pos")
	var scored: Array = []
	for uid_v: Variant in parts:
		var uid := int(uid_v)
		var pw: Vector2 = wp
		if has_pwp:
			var pw_v: Variant = vessel.call("part_world_pos", uid)
			if pw_v is Vector2:
				pw = pw_v
		scored.append([pw.distance_squared_to(center), uid, pw])
	scored.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) > float(b[0]))
	var n := clampi(int(ceil(dps)), 1, 3)
	if scored.size() < n:
		n = scored.size()
	for i in n:
		var item: Array = scored[i]
		vessel.call("damage_part", int(item[1]), dps * delta, dtype, item[2], Vector2.ZERO, null)

func _apply_weather_to_vessels(delta: float) -> void:
	if weather == null or weather.intensity <= 0.02 or not is_inside_tree():
		return
	var vessels := get_tree().get_nodes_in_group("vessels")
	for v_v: Variant in vessels:
		if not (v_v is Object) or not is_instance_valid(v_v):
			continue
		var v: Object = v_v
		if in_atmosphere(_vessel_pos(v)):
			apply_weather_to(v, delta)

# --- names / palette ------------------------------------------------------------------------

## Species name for a kind on this planet: a generated prefix from the planet seed combined
## with the kind's base look ("Gloam-fern", "Rimeback grazer").
func species_name(kind_id: String, def: Dictionary, family: String) -> String:
	var base_name := str(def.get("name", kind_id))
	if family == "flora":
		var idx := TerrainGen.hash_int(seed_value, kind_id.hash(), 0xF1A) % FLORA_PREFIXES.size()
		return "%s-%s" % [FLORA_PREFIXES[idx], base_name]
	var idx2 := TerrainGen.hash_int(seed_value, kind_id.hash(), 0xC1E) % CREATURE_PREFIXES.size()
	return "%s %s" % [CREATURE_PREFIXES[idx2], base_name]

## Biome palette colour at a world position (for the galaxy/system map preview).
func surface_color_at(world_pos: Vector2) -> Color:
	if gen == null:
		return Color(0.02, 0.025, 0.05)
	return gen.palette_color_at(world_pos.x, world_pos.y)

# --- creatures ------------------------------------------------------------------------------

func _despawn_all_creatures() -> void:
	for c_v: Variant in creatures:
		if is_instance_valid(c_v) and c_v is Node:
			var c: Creature = c_v
			c.active = false
			c.queue_free()
	creatures.clear()
	_creature_cells.clear()
	_last_creature_cell = Vector2i(2147483, 2147483)

func on_creature_died(c: Creature) -> void:
	creatures.erase(c)
	for cell_v: Variant in _creature_cells:
		var arr: Array = _creature_cells[cell_v]
		arr.erase(c)

func _creature_spawn_ok(pos: Vector2) -> bool:
	if not is_walkable_at(pos):
		return false
	for i in 4:
		var ang := float(i) * PI * 0.5 + 0.4
		if not is_walkable_at(pos + Vector2(cos(ang), sin(ang)) * 4.0):
			return false
	return true

func _spawn_herd_cell(cell: Vector2i) -> Array:
	var out: Array = []
	var density := clampf(float(biome.get("creature_density", 0.5)), 0.0, 1.5)
	if density <= 0.0:
		return out
	var ctable_v: Variant = DB.table("creatures")
	if not (ctable_v is Dictionary):
		return out
	var ctable: Dictionary = ctable_v
	var ids: Array = []
	var b_ids: Variant = biome.get("creatures", [])
	if b_ids is Array:
		for id_v: Variant in b_ids:
			var sid := str(id_v)
			if ctable.has(sid):
				ids.append(sid)
	if ids.is_empty():
		return out
	var quality := clampf(float(Settings.get_value("particles")), 0.35, 1.0)
	var roll := TerrainGen.hash01(seed_value, cell.x * 131 + 7, cell.y * 71 + 0xC0)
	if roll > density * 0.34 * quality:
		return out
	var h := TerrainGen.hash_int(seed_value, cell.x * 131 + 11, cell.y * 71 + 29)
	var kid := str(ids[h % ids.size()])
	var def_v: Variant = ctable.get(kid, {})
	if not (def_v is Dictionary):
		return out
	var def: Dictionary = def_v
	var herd_v: Variant = def.get("herd", [1, 2])
	var hmin := 1
	var hmax := 2
	if herd_v is Array and (herd_v as Array).size() >= 2:
		hmin = maxi(1, int((herd_v as Array)[0]))
		hmax = maxi(hmin, int((herd_v as Array)[1]))
	var count := hmin + (h % (hmax - hmin + 1))
	# cells are aligned to the planet tile-grid origin so the same seed spawns the same herds
	# regardless of the planet's world position
	var origin := gen.origin + Vector2(float(cell.x) * CREATURE_CELL_PX, float(cell.y) * CREATURE_CELL_PX)
	var herd_c := origin + Vector2(72.0 + TerrainGen.hash01(h, 1, 3) * 368.0, 72.0 + TerrainGen.hash01(h, 2, 5) * 368.0)
	var species := species_name(kid, def, "creature")
	var herd_id := TerrainGen.hash_int(seed_value, cell.x * 7 + 3, cell.y * 13 + 5)
	for i in count:
		var ang := TerrainGen.hash01(h, i, 11) * TAU
		var rad := 16.0 + TerrainGen.hash01(h, i, 13) * 54.0
		var pos := herd_c + Vector2(cos(ang), sin(ang)) * rad
		if not _creature_spawn_ok(pos):
			pos = herd_c
			if not _creature_spawn_ok(pos):
				var found := false
				for k in 8:
					var a2 := float(k) * TAU / 8.0
					var p2 := herd_c + Vector2(cos(a2), sin(a2)) * 24.0
					if _creature_spawn_ok(p2):
						pos = p2
						found = true
						break
				if not found:
					continue
		var c := Creature.new()
		c.setup(self, def, kid, species, pos, herd_c, TerrainGen.hash_int(h, i, 17), herd_id)
		c.herd_size = count
		add_child(c)
		out.append(c)
		creatures.append(c)
	return out

func _update_creatures_near(center_pos: Vector2, view_size: Vector2) -> void:
	if view_mode != VIEW_SURFACE:
		return
	var q := Vector2i(floori(center_pos.x / 256.0), floori(center_pos.y / 256.0))
	if q == _last_creature_cell:
		return
	_last_creature_cell = q
	var half := view_size * 0.5
	var need := half + Vector2(320.0, 320.0)
	var keep := half + Vector2(900.0, 900.0)
	var rel := center_pos - gen.origin
	var min_cx := floori((rel.x - need.x) / CREATURE_CELL_PX)
	var max_cx := floori((rel.x + need.x) / CREATURE_CELL_PX)
	var min_cy := floori((rel.y - need.y) / CREATURE_CELL_PX)
	var max_cy := floori((rel.y + need.y) / CREATURE_CELL_PX)
	var kmin_cx := floori((rel.x - keep.x) / CREATURE_CELL_PX)
	var kmax_cx := floori((rel.x + keep.x) / CREATURE_CELL_PX)
	var kmin_cy := floori((rel.y - keep.y) / CREATURE_CELL_PX)
	var kmax_cy := floori((rel.y + keep.y) / CREATURE_CELL_PX)
	for cell_v: Variant in _creature_cells.keys():
		var cell: Vector2i = cell_v
		if cell.x < kmin_cx or cell.x > kmax_cx or cell.y < kmin_cy or cell.y > kmax_cy:
			var arr: Array = _creature_cells[cell]
			for c_v: Variant in arr:
				if is_instance_valid(c_v):
					var c: Creature = c_v
					c.active = false
					creatures.erase(c)
					c.queue_free()
			_creature_cells.erase(cell)
	for cy in range(min_cy, max_cy + 1):
		for cx in range(min_cx, max_cx + 1):
			var cc := Vector2i(cx, cy)
			if _creature_cells.has(cc):
				continue
			_creature_cells[cc] = _spawn_herd_cell(cc)

## Active creatures around the camera.
func get_creatures() -> Array:
	return creatures.duplicate()
