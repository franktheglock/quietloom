class_name ArtLitShot
extends RefCounted
## Showcase scene for tests/shot.tscn: draws baked ship parts (normal-mapped CanvasTexture) plus
## their additive emissive layer under dark ambient light with PointLight2D lights and shadows,
## an additive nebula / star parallax backdrop, engine plumes, and a row of UI icons.
##
##   tools\godot.cmd --path . --quit-after 900 res://tests/shot.tscn -- ^
##       --script=res://tools/art/lit_shot.gd --frames=30 --size=1600x900 --out=tests/out/lit_shot.png

const CELL: float = 64.0
const SHIP_ORIGIN := Vector2(120, 200)
const SHOW_ORIGIN := Vector2(940, 120)

class Backdrop extends Node2D:
	func _draw() -> void:
		# star field tiled as the base layer (bg_stars_far is opaque black + dim stars)
		texture_repeat = CanvasItem.TEXTURE_REPEAT_ENABLED
		draw_texture_rect(Art.tex("bg_stars_far"), Rect2(0, 0, 1920, 1080), true)
		draw_texture_rect(Art.tex("bg_stars_near"), Rect2(0, 0, 1920, 1080), true)

class AdditiveBackdrop extends Node2D:
	var tex: Texture2D
	var dest: Rect2
	var mod: Color = Color(1, 1, 1, 1)
	func _draw() -> void:
		if tex != null:
			draw_texture_rect(tex, dest, false, mod)

class Pillars extends Node2D:
	var rects: Array[Rect2] = []
	func _draw() -> void:
		for r: Rect2 in rects:
			draw_rect(r.grow(2.0), Color(0.02, 0.025, 0.04))
			draw_rect(r, Color(0.26, 0.3, 0.38))
			draw_rect(Rect2(r.position, Vector2(4.0, r.size.y)), Color(0.5, 0.56, 0.66))
			draw_rect(Rect2(r.position + Vector2(0, r.size.y - 4.0), Vector2(r.size.x, 4.0)), Color(0.14, 0.17, 0.23))
			draw_rect(Rect2(r.position + Vector2(r.size.x * 0.5 - 3.0, 10.0), Vector2(6.0, 6.0)), Color(0.95, 0.75, 0.3))

class IconsRow extends Node2D:
	var names: Array[String] = []
	func _draw() -> void:
		var font: Font = ThemeDB.fallback_font
		var x: float = 46.0
		for n: String in names:
			draw_texture_rect(Art.icon(n), Rect2(x, 968.0, 48.0, 48.0), false)
			draw_string(font, Vector2(x - 2.0, 1036.0), n, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(0.72, 0.8, 0.9))
			x += 92.0

class Labels extends Node2D:
	func _draw() -> void:
		var font: Font = ThemeDB.fallback_font
		draw_string(font, Vector2(36.0, 52.0), "QUIETLOOM baked art - normal-mapped parts, PointLight2D lights + shadows, additive emissive + plumes + nebula", HORIZONTAL_ALIGNMENT_LEFT, -1, 26, Color(0.82, 0.94, 1.0))
		draw_string(font, Vector2(36.0, 82.0), "albedo + normal CanvasTexture (scale 2x), ambient CanvasModulate dark blue, 3 coloured PointLight2D, 2 shadow-casting pillars", HORIZONTAL_ALIGNMENT_LEFT, -1, 17, Color(0.6, 0.7, 0.84))
		draw_string(font, Vector2(940.0, 100.0), "showcase: station / reactor / shield / bay parts", HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color(0.6, 0.7, 0.84))

var _shadows: bool = true
var _taken: Dictionary = {}
var _plumes: Array = []

func _rect_for(id: String, cx: int, cy: int, origin: Vector2) -> Rect2:
	var ps: Vector2i = DB.part_size(id, 0)
	return Rect2(origin + Vector2(float(cx) * CELL, float(cy) * CELL), Vector2(float(ps.x) * CELL, float(ps.y) * CELL))

func _fits(id: String, cx: int, cy: int, rot: int) -> bool:
	var ps: Vector2i = DB.part_size(id, rot)
	# DB.part_size returns Vector2i; iterate its cells
	for yy in ps.y:
		for xx in ps.x:
			if _taken.has(Vector2i(cx + xx, cy + yy)):
				return false
	return true

func _mark(id: String, cx: int, cy: int, rot: int) -> void:
	var ps: Vector2i = DB.part_size(id, rot)
	for yy in ps.y:
		for xx in ps.x:
			_taken[Vector2i(cx + xx, cy + yy)] = true

func _add_part(stage: Node2D, em_stage: Node2D, id: String, cx: int, cy: int, rot: int, origin: Vector2, additive: CanvasItemMaterial) -> void:
	if not DB.parts.has(id):
		push_warning("lit_shot: no such part " + id)
		return
	if not _fits(id, cx, cy, rot):
		push_warning("lit_shot: overlapping part %s at (%d,%d)" % [id, cx, cy])
		return
	_mark(id, cx, cy, rot)
	var pos: Vector2 = origin + Vector2(float(cx) * CELL, float(cy) * CELL)
	var rect: Rect2 = Art.part_rect(id, rot)
	var spr := Sprite2D.new()
	spr.texture = Art.part_tex(id, rot)
	spr.region_enabled = true
	spr.region_rect = rect
	spr.centered = false
	spr.position = pos
	spr.scale = Vector2(2, 2)
	stage.add_child(spr)
	var em: Texture2D = Art.part_emissive(id, rot)
	if em != null:
		var es := Sprite2D.new()
		es.texture = em
		es.region_enabled = true
		es.region_rect = rect
		es.centered = false
		es.position = pos
		es.scale = Vector2(2, 2)
		es.material = additive
		em_stage.add_child(es)

func _part_center(id: String, cx: int, cy: int, origin: Vector2) -> Vector2:
	var ps: Vector2i = DB.part_size(id, 0)
	return origin + Vector2((float(cx) + float(ps.x) * 0.5) * CELL, (float(cy) + float(ps.y) * 0.5) * CELL)

func _add_light(layer: Node, pos: Vector2, col: Color, energy: float, tex_scale: float, height: float, shadows: bool) -> PointLight2D:
	var l := PointLight2D.new()
	l.texture = Art.tex("light_radial")
	l.color = col
	l.energy = energy
	l.texture_scale = tex_scale
	l.height = height
	l.position = pos
	l.shadow_enabled = shadows
	l.shadow_filter = Light2D.SHADOW_FILTER_PCF5
	l.shadow_filter_smooth = 2.0
	l.shadow_color = Color(0.0, 0.0, 0.02, 0.9)
	l.blend_mode = Light2D.BLEND_MODE_ADD
	l.range_item_cull_mask = 1
	l.shadow_item_cull_mask = 1
	layer.add_child(l)
	return l

func _add_occluder(stage: Node2D, rect: Rect2) -> void:
	var occ := LightOccluder2D.new()
	var poly := OccluderPolygon2D.new()
	poly.polygon = PackedVector2Array([
		rect.position, Vector2(rect.end.x, rect.position.y), rect.end, Vector2(rect.position.x, rect.end.y),
	])
	occ.occluder = poly
	occ.occluder_light_mask = 1
	stage.add_child(occ)

func _add_plume(layer: Node, nozzle_left_center: Vector2, additive: CanvasItemMaterial) -> void:
	# fx_plume: root at left-edge centre, extends +X; flipped horizontally so it exhausts to -X.
	var spr := Sprite2D.new()
	spr.texture = Art.fx("plume")
	spr.centered = false
	spr.flip_h = true
	spr.position = nozzle_left_center - Vector2(128.0, 32.0)
	spr.scale = Vector2(2, 2)
	spr.modulate = Color(1.0, 0.92, 0.82, 0.95)
	spr.material = additive
	layer.add_child(spr)

func setup(root: Node) -> void:
	root.set_meta("art_lit_shot", true)
	# Optional diagnostic: `-- --flat` disables the normal map to compare lit output.
	var args: PackedStringArray = OS.get_cmdline_user_args()
	if args.has("--noshadow"):
		_shadows = false
	if args.has("--flat"):
		if Art._parts_canvas != null:
			Art._parts_canvas.normal_texture = null
	# --- HDR 2D glow via WorldEnvironment ---
	var we := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_CANVAS
	env.glow_enabled = true
	env.glow_intensity = 1.0
	env.glow_strength = 1.0
	env.glow_bloom = 0.12
	env.glow_hdr_threshold = 0.85
	env.glow_hdr_scale = 2.0
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_ADDITIVE
	we.environment = env
	root.add_child(we)

	var layer := CanvasLayer.new()
	layer.name = "ArtLitLayer"
	layer.layer = 0
	root.add_child(layer)

	var additive := CanvasItemMaterial.new()
	additive.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD

	# dark ambient so the lights and emissive layer read clearly
	var cm := CanvasModulate.new()
	cm.name = "Ambient"
	cm.color = Color(0.17, 0.2, 0.3)
	layer.add_child(cm)

	var backdrop := Backdrop.new()
	backdrop.name = "StarsBackdrop"
	layer.add_child(backdrop)
	var neb := AdditiveBackdrop.new()
	neb.name = "NebulaAdditive"
	neb.tex = Art.tex("bg_nebula_a")
	neb.dest = Rect2(0, 0, 1920, 1080)
	neb.mod = Color(1, 1, 1, 0.55)
	neb.material = additive
	layer.add_child(neb)
	var neb2 := AdditiveBackdrop.new()
	neb2.name = "NebulaAdditive2"
	neb2.tex = Art.tex("bg_nebula_b")
	neb2.dest = Rect2(0, 0, 1920, 1080)
	neb2.mod = Color(1, 1, 1, 0.3)
	neb2.material = additive
	layer.add_child(neb2)

	var pillars := Pillars.new()
	pillars.name = "Pillars"
	layer.add_child(pillars)
	var occ_stage := Node2D.new()
	occ_stage.name = "Occluders"
	layer.add_child(occ_stage)

	# light pillars (also cast 2D shadows across the parts)
	var pillar_a := Rect2(240, 560, 26, 70)
	var pillar_b := Rect2(1150, 620, 90, 26)
	pillars.rects = [pillar_a, pillar_b]
	_add_occluder(occ_stage, pillar_a)
	_add_occluder(occ_stage, pillar_b)

	# additive emissive layer sits above the albedo sprites, below the lights' glow and icons
	var stage := Node2D.new()
	stage.name = "Parts"
	layer.add_child(stage)
	var em_stage := Node2D.new()
	em_stage.name = "EmissiveAdditive"
	em_stage.material = additive
	layer.add_child(em_stage)

	# ---------------- assembled ship (left) ----------------
	var ship: Array = [
		["thruster_l", 0, 2, 0], ["thruster_m", 2, 2, 0], ["thruster_m", 2, 3, 0], ["thruster_s", 2, 4, 0],
		["fuel_tank_l", 2, 0, 0], ["hull", 2, 1, 0], ["hull", 3, 1, 0],
		["reactor_l", 3, 2, 0],
		["hull", 5, 0, 0], ["hull", 5, 1, 0], ["hull", 5, 2, 0], ["hull", 5, 3, 0], ["hull", 5, 4, 0], ["gyro", 5, 5, 0],
		["shield_s", 6, 0, 0], ["cockpit", 6, 1, 0], ["armor", 6, 2, 0], ["hull", 6, 3, 0], ["hull", 6, 4, 0], ["quarters", 6, 5, 0],
		["sensor_l", 7, 0, 0], ["wpn_torpedo", 7, 1, 0], ["hull", 7, 3, 0], ["hull", 7, 4, 0],
		["wpn_plasma", 8, 3, 0], ["wpn_beam", 8, 4, 0],
		["wpn_arc", 9, 1, 0], ["hull", 9, 2, 0], ["wpn_pulse", 9, 3, 0], ["hull", 9, 4, 0],
		["hull_wedge", 10, 2, 0], ["hull", 10, 3, 0], ["hull", 10, 4, 0], ["glass", 10, 5, 0],
	]
	# the ship and station use separate occupancy grids
	_taken.clear()
	for it: Array in ship:
		_add_part(stage, em_stage, str(it[0]), int(it[1]), int(it[2]), int(it[3]), SHIP_ORIGIN, additive)
	# engine plumes (exhaust to -X from the left edge of each engine cell)
	_add_plume(layer, SHIP_ORIGIN + Vector2(0.0, 3.0 * CELL), additive)
	_add_plume(layer, SHIP_ORIGIN + Vector2(2.0 * CELL, 2.5 * CELL), additive)
	_add_plume(layer, SHIP_ORIGIN + Vector2(2.0 * CELL, 3.5 * CELL), additive)
	_add_plume(layer, SHIP_ORIGIN + Vector2(2.0 * CELL, 4.5 * CELL), additive)

	# ---------------- showcase (right) ----------------
	var show: Array = [
		["st_core", 0, 0, 0], ["warp_drive_2", 2, 0, 0], ["shield_l", 4, 0, 0], ["drone_bay", 6, 0, 0],
		["medbay", 8, 0, 0], ["logic_sensor", 9, 0, 0], ["logic_gate", 10, 0, 0], ["tractor", 11, 0, 0],
		["st_reactor", 0, 2, 0], ["cargo_l", 2, 2, 0], ["cockpit", 4, 2, 0], ["armor", 5, 2, 0],
		["hangar", 6, 2, 0], ["wpn_torpedo", 9, 2, 0], ["st_dock", 11, 2, 0], ["st_solar", 9, 4, 0],
		["lab", 9, 5, 0], ["st_missions", 0, 4, 0], ["st_bar", 2, 4, 0], ["drone_factory", 4, 4, 0],
		["hull_wedge", 5, 3, 2],
	]
	_taken.clear()
	for it2: Array in show:
		_add_part(stage, em_stage, str(it2[0]), int(it2[1]), int(it2[2]), int(it2[3]), SHOW_ORIGIN, additive)

	# ---------------- fx showcase strip ----------------
	# additive hex shield over the lower-left of the ship
	var shield := Sprite2D.new()
	shield.name = "ShieldOverlay"
	shield.texture = Art.fx("shield")
	shield.centered = false
	shield.position = Vector2(300, 430)
	shield.scale = Vector2(2.0, 2.0)
	shield.modulate = Color(0.45, 0.85, 1.0, 0.38)
	shield.material = additive
	layer.add_child(shield)
	# bright star + ring + flare example at bottom centre
	var star := Sprite2D.new()
	star.texture = Art.fx("star")
	star.position = Vector2(1000, 880)
	star.scale = Vector2(0.7, 0.7)
	star.material = additive
	layer.add_child(star)
	var ring := Sprite2D.new()
	ring.texture = Art.fx("ring")
	ring.position = Vector2(1000, 880)
	ring.scale = Vector2(1.1, 1.1)
	ring.modulate = Color(0.5, 0.8, 1.0, 0.8)
	ring.material = additive
	layer.add_child(ring)
	var flare := Sprite2D.new()
	flare.texture = Art.fx("flare")
	flare.position = Vector2(1420, 900)
	flare.scale = Vector2(3.0, 3.0)
	flare.material = additive
	layer.add_child(flare)
	# glowing reticle + aim cursor samples
	var ret := Sprite2D.new()
	ret.texture = Art.tex("reticle")
	ret.position = Vector2(1230, 880)
	ret.scale = Vector2(2.0, 2.0)
	layer.add_child(ret)
	var cur := Sprite2D.new()
	cur.texture = Art.tex("cursor_aim")
	cur.position = Vector2(1300, 880)
	cur.scale = Vector2(2.0, 2.0)
	layer.add_child(cur)

	# ---------------- icons strip ----------------
	var icons := IconsRow.new()
	icons.names = ["cat_propulsion", "cat_power", "cat_defense", "cat_weapons", "cat_crew", "cat_logic", "cat_station", "warn", "lock", "scan", "target", "anomaly", "wreck", "ferrite_ore", "lumen_crystal", "warp_fuel", "medkit", "ammo_missiles", "fuel_cell"]
	layer.add_child(icons)

	# ---------------- lights ----------------
	_add_light(layer, Vector2(60, 640), Color(1.0, 0.68, 0.38), 2.4, 9.5, 420.0, _shadows)      # warm light left of the ship + shadows
	_add_light(layer, Vector2(1200, 860), Color(0.42, 0.7, 1.0), 2.4, 9.5, 420.0, _shadows)     # cool floodlight below the showcase + shadows
	_add_light(layer, Vector2(900, 430), Color(0.92, 0.48, 0.92), 1.0, 4.0, 200.0, false)   # magenta rim light

	# ---------------- labels ----------------
	var labels := Labels.new()
	layer.add_child(labels)
	# let a few frames render so lights/shadows settle
	await root.get_tree().process_frame
