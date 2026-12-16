class_name AsteroidFieldNode
extends Node2D
## Bodies and set pieces of a star system that are not planets or ships. GDScript allows one
## `class_name` per file, so everything lives under `AsteroidFieldNode`:
##   - `AsteroidFieldNode.Star`: the radiant star at the system centre (disc, corona, god rays);
##   - `AsteroidFieldNode.Anomaly`: procedural anomaly visuals (lens, quiet pocket, cradle, signal);
##   - `AsteroidFieldNode` itself: a cluster of static, destructible rocks that owns a sparse tile
##     world (a real TileWorld when res://src/world/tile_world.gd is present, otherwise a small
##     internal grid with the same query surface), renders chunk sprites, builds a StaticBody2D
##     circle per rock mass on C.L_STATIC, and mines tiles via mine_tile() / damage_area().
## Rocks are generated lazily only when the camera comes within GEN_RADIUS of the field centre (or
## on the first query).

const TILE := 16
const CHUNK_TILES := 32
const CHUNK_PX := 512
const GEN_RADIUS := 8000.0
const SHAPE_REBUILD_INTERVAL := 0.5
const ORE_KEYS: Array[String] = ["asteroid_ore_iron", "asteroid_ore_copper", "asteroid_ore_crystal", "asteroid_ice"]

# =============================================================================================
# Star
# =============================================================================================

class Star extends Node2D:
	## The star at the centre of a star system: a large radiant disc with a white-hot core and an
	## additive, slowly rotating corona / god-ray layer. Drawn procedurally (no textures, no lights).

	const CORONA_RAYS := 28

	var radius: float = 2400.0
	var color: Color = Color(1.0, 0.9, 0.66)
	var star_type: String = "G"
	var star_name: String = ""
	var system_id: int = 0
	var seed_value: int = 0

	var _corona: StarCorona = null

	func setup(p_radius: float, p_color: Color, p_type: String, p_name: String, p_system_id: int, p_seed: int) -> void:
		radius = p_radius
		color = p_color
		star_type = p_type
		star_name = p_name
		system_id = p_system_id
		seed_value = p_seed
		z_index = -30
		if _corona == null:
			_corona = StarCorona.new()
			_corona.name = "Corona"
			add_child(_corona)
		_corona.setup(radius, color, star_type, seed_value)
		queue_redraw()

	func display_name() -> String:
		return star_name

	func meta() -> Dictionary:
		return {
			"kind": "star",
			"name": star_name,
			"star_type": star_type,
			"radius": radius,
			"color": [color.r, color.g, color.b],
			"system_id": system_id,
			"scannable": true,
		}

	func _draw() -> void:
		var c := color
		# Layered disc: outer limb, body, hot inner disc, white-hot core.
		draw_circle(Vector2.ZERO, radius, Color(c.r * 0.82, c.g * 0.82, c.b * 0.82, 1.0))
		draw_circle(Vector2.ZERO, radius * 0.93, Color(c.r, c.g, c.b, 1.0))
		draw_circle(Vector2.ZERO, radius * 0.74, Color(c.r * 1.12 + 0.06, c.g * 1.08 + 0.06, c.b * 1.04 + 0.05, 1.0))
		draw_circle(Vector2.ZERO, radius * 0.48, Color(minf(c.r * 1.15 + 0.28, 1.6), minf(c.g * 1.12 + 0.28, 1.6), minf(c.b * 1.08 + 0.28, 1.6), 1.0))
		draw_circle(Vector2.ZERO, radius * 0.26, Color(1.34, 1.32, 1.28, 1.0))

	# Additive corona, drawn behind/over the disc. Rotates slowly as a node so the rays never
	# allocate or redraw per frame.
	class StarCorona extends Node2D:
		var radius: float = 2400.0
		var color: Color = Color(1.0, 0.9, 0.66)
		var _angles: PackedFloat32Array = PackedFloat32Array()
		var _lengths: PackedFloat32Array = PackedFloat32Array()
		var _widths: PackedFloat32Array = PackedFloat32Array()
		var _alphas: PackedFloat32Array = PackedFloat32Array()
		var _spin: float = 0.035
		var _beams: bool = false
		var _pulsar: bool = false
		var _t: float = 0.0

		func _init() -> void:
			var mat := CanvasItemMaterial.new()
			mat.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
			material = mat
			z_index = -1

		func setup(p_radius: float, p_color: Color, star_type: String, seed_value: int) -> void:
			radius = p_radius
			color = p_color
			_beams = star_type == "neutron" or star_type == "pulsar"
			_pulsar = star_type == "pulsar"
			_spin = 0.03
			if star_type == "pulsar":
				_spin = 0.85
			elif star_type == "neutron":
				_spin = 0.28
			elif star_type == "red_giant":
				_spin = 0.018
			var rng := RandomNumberGenerator.new()
			rng.seed = seed_value ^ 0x51A7C0DE
			_angles = PackedFloat32Array()
			_lengths = PackedFloat32Array()
			_widths = PackedFloat32Array()
			_alphas = PackedFloat32Array()
			for i in Star.CORONA_RAYS:
				_angles.append(TAU * float(i) / float(Star.CORONA_RAYS) + rng.randf_range(-0.09, 0.09))
				_lengths.append(radius * rng.randf_range(1.40, 2.35))
				_widths.append(radius * rng.randf_range(0.016, 0.052))
				_alphas.append(rng.randf_range(0.10, 0.22))
			queue_redraw()

		func _process(delta: float) -> void:
			_t += delta
			rotation += _spin * delta
			if _pulsar:
				modulate.a = 0.82 + 0.18 * sin(_t * 5.0)

		func _draw() -> void:
			var c := color
			# Soft halo layers.
			for k in 6:
				var rr := radius * (3.6 - 0.5 * float(k))
				var a := 0.018 + 0.016 * float(k)
				draw_circle(Vector2.ZERO, rr, Color(c.r, c.g, c.b, a))
			# God rays.
			for i in _angles.size():
				var dir := Vector2(cos(_angles[i]), sin(_angles[i]))
				var inner := dir * radius * 0.86
				var outer := dir * _lengths[i]
				draw_line(inner, outer, Color(c.r, c.g, c.b, _alphas[i]), _widths[i], true)
			# Tight bright rim.
			draw_arc(Vector2.ZERO, radius * 1.06, 0.0, TAU, 64, Color(c.r, c.g, c.b, 0.40), radius * 0.10, true)
			draw_arc(Vector2.ZERO, radius * 1.17, 0.0, TAU, 64, Color(c.r, c.g, c.b, 0.18), radius * 0.18, true)
			if _beams:
				var beam_col := Color(0.72, 0.9, 1.0, 0.55)
				draw_line(Vector2(-radius * 4.4, 0.0), Vector2(radius * 4.4, 0.0), beam_col, radius * 0.22, true)
				draw_line(Vector2(0.0, -radius * 3.2), Vector2(0.0, radius * 3.2), Color(0.72, 0.9, 1.0, 0.28), radius * 0.12, true)

	## Additive star-coloured aura and faint orbit rings, drawn behind the star and bodies.
	class SystemTint extends Node2D:
		var star_radius: float = 2400.0
		var color: Color = Color(1.0, 0.9, 0.66)
		var orbits: PackedFloat32Array = PackedFloat32Array()

		func _init() -> void:
			var mat := CanvasItemMaterial.new()
			mat.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
			material = mat
			z_index = -40

		func setup(p_radius: float, p_color: Color, p_orbits: PackedFloat32Array) -> void:
			star_radius = p_radius
			color = p_color
			orbits = p_orbits
			queue_redraw()

		func _draw() -> void:
			var c := color
			# Modest soft glow near the star (the star's own corona carries the bright halo).
			for k in 4:
				var rr := star_radius * (4.3 - 0.65 * float(k))
				draw_circle(Vector2.ZERO, rr, Color(c.r, c.g, c.b, 0.006 + 0.005 * float(k)))
			# Faint orbit lanes, wide enough to stay visible when the view is zoomed far out.
			for i in orbits.size():
				var orb := orbits[i]
				var w := clampf(orb * 0.006, 3.0, 260.0)
				draw_arc(Vector2.ZERO, orb, 0.0, TAU, 128, Color(c.r * 0.7 + 0.25, c.g * 0.7 + 0.25, c.b * 0.7 + 0.3, 0.055), w, true)

	## Additive nebula layer tinted by the star's colour, drifting behind the system on its own
	## parallax factor. The cloud texture is shared per seed bucket; the tint comes from the star.
	class StarNebula extends Node2D:
		static var _tex_cache: Dictionary = {}

		var _layer: ArenaParallax = null
		var _tint: Color = Color(0.6, 0.8, 1.0)
		var _alpha: float = 0.34

		func setup(p_color: Color, seed_value: int) -> void:
			z_index = -95
			_tint = p_color.lerp(Color(0.85, 0.9, 1.0), 0.22)
			_alpha = 0.30
			_layer = ArenaParallax.new()
			_layer.name = "StarNebulaLayer"
			_layer.factor = 0.36
			_layer.alpha = _alpha
			_layer.additive = true
			_layer.tex = _cloud_tex(seed_value)
			_layer.tile_scale = 2600.0 / 128.0
			_layer.phase = Vector2(float(seed_value & 127) * 3.0, float((seed_value >> 7) & 127) * 5.0)
			add_child(_layer)
			_layer.self_modulate = Color(_tint.r, _tint.g, _tint.b, _alpha)
			_sync()

		func _process(_delta: float) -> void:
			_sync()

		func _sync() -> void:
			if _layer == null:
				return
			var center := Vector2.ZERO
			var zoom := 0.75
			var cam_v: Variant = Game.camera
			if cam_v is CameraRig:
				center = (cam_v as CameraRig).view_center()
				zoom = (cam_v as CameraRig).zoom.x
			elif cam_v is Camera2D:
				center = (cam_v as Camera2D).get_screen_center_position()
				zoom = (cam_v as Camera2D).zoom.x
			var vp := Vector2(1600.0, 900.0)
			if Game.world_viewport != null and is_instance_valid(Game.world_viewport):
				var vs := Game.world_viewport.size
				if vs.x > 0 and vs.y > 0:
					vp = Vector2(vs)
			_layer.set_view(center, vp / maxf(zoom, 0.001))

		static func _cloud_tex(seed_value: int) -> ImageTexture:
			var bucket := absi(seed_value) % 4
			if _tex_cache.has(bucket):
				return _tex_cache[bucket] as ImageTexture
			var s := 128
			var img := Image.create(s, s, false, Image.FORMAT_RGBA8)
			var sd := bucket * 37 + 11
			for y in s:
				var v := float(y) / float(s)
				for x in s:
					var u := float(x) / float(s)
					var n := 0.55 * _pnoise(u, v, 3, sd + 1) + 0.30 * _pnoise(u, v, 6, sd + 2) + 0.15 * _pnoise(u, v, 12, sd + 3)
					var dens := smoothstep(0.50, 0.86, n)
					img.set_pixel(x, y, Color(1.0, 1.0, 1.0, dens))
			var tex := ImageTexture.create_from_image(img)
			_tex_cache[bucket] = tex
			return tex

		static func _hash2(ix: int, iy: int, sd: int) -> float:
			var h: int = (ix * 374761393 + iy * 668265263 + sd * 1442695041) & 0x7fffffff
			h = ((h ^ (h >> 13)) * 1274126177) & 0x7fffffff
			h = (h ^ (h >> 16)) & 0x7fffffff
			return float(h & 0xffff) / 65535.0

		static func _pnoise(u: float, v: float, period: int, sd: int) -> float:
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
			var a := _hash2(xa, ya, sd)
			var b := _hash2(xb, ya, sd)
			var c := _hash2(xa, yb, sd)
			var d := _hash2(xb, yb, sd)
			return lerpf(lerpf(a, b, fx), lerpf(c, d, fx), fy)

# =============================================================================================
# Anomalies
# =============================================================================================

class Anomaly extends Node2D:
	## Procedural, emissive anomaly visuals: gravity "lens", "quiet_pocket", Lanternkeeper
	## "cradle" ring and a pulsing "signal" beacon. All drawn with _draw; each exposes
	## display_name() / meta() and (for quiet pockets) in_pocket(pos).

	const CRADLE_RINGS: Array[float] = [0.34, 0.54, 0.76, 1.0]

	var kind: String = "signal"
	var anomaly_id: int = 0
	var display_title: String = "Anomaly"
	var seed_value: int = 0
	var radius: float = 900.0
	var base_color: Color = Color(0.55, 0.9, 1.0)
	var system_name: String = ""
	var system_id: int = 0

	var _t: float = 0.0
	var _phase: float = 0.0
	var _glyphs: Array[PackedVector2Array] = []
	var _glyph_outlines: Array[PackedVector2Array] = []
	var _glyph_centres: PackedVector2Array = PackedVector2Array()
	var _speckles: PackedVector2Array = PackedVector2Array()

	func setup(p_kind: String, p_id: int, p_title: String, p_seed: int, p_system_name: String, p_system_id: int) -> void:
		kind = p_kind
		anomaly_id = p_id
		display_title = p_title
		seed_value = p_seed
		system_name = p_system_name
		system_id = p_system_id
		var rng := RandomNumberGenerator.new()
		rng.seed = p_seed ^ 0xA10A1E5
		_phase = rng.randf_range(0.0, TAU)
		z_index = 1
		match kind:
			"lens":
				radius = 1400.0
				base_color = Color(0.55, 0.78, 1.0)
			"quiet_pocket":
				radius = 1250.0
				base_color = Color(0.62, 0.36, 0.95)
			"cradle":
				radius = 1050.0
				base_color = Color(1.0, 0.80, 0.42)
			_:
				radius = 900.0
				base_color = Color(0.52, 1.0, 0.92)
		_glyphs.clear()
		_glyph_outlines.clear()
		_glyph_centres = PackedVector2Array()
		if kind == "cradle":
			var n := 10
			for i in n:
				var a := TAU * float(i) / float(n) + rng.randf_range(-0.08, 0.08)
				var dist := radius * 1.18
				var p := Vector2(cos(a), sin(a)) * dist
				var sz := rng.randf_range(46.0, 78.0)
				var ang := a + rng.randf_range(-0.25, 0.25)
				var ax := Vector2(cos(ang), sin(ang)) * sz * 0.42
				var ay := Vector2(-sin(ang), cos(ang)) * sz
				var quad := PackedVector2Array([p - ax - ay, p + ax - ay, p + ax + ay, p - ax + ay])
				_glyphs.append(quad)
				_glyph_outlines.append(PackedVector2Array([quad[0], quad[1], quad[2], quad[3], quad[0]]))
				_glyph_centres.append(p)
		_speckles = PackedVector2Array()
		if kind == "quiet_pocket":
			for i in 26:
				var a2 := rng.randf_range(0.0, TAU)
				var r2 := sqrt(rng.randf()) * radius * 0.88
				_speckles.append(Vector2(cos(a2), sin(a2)) * r2)
		queue_redraw()

	func display_name() -> String:
		return display_title

	func meta() -> Dictionary:
		return {
			"kind": kind,
			"id": anomaly_id,
			"name": display_title,
			"radius": radius,
			"seed_value": seed_value,
			"system_id": system_id,
			"scannable": true,
		}

	func in_pocket(pos: Vector2) -> bool:
		return kind == "quiet_pocket" and pos.distance_to(global_position) <= radius * 1.08

	func _process(delta: float) -> void:
		_t += delta
		queue_redraw()

	func _draw() -> void:
		match kind:
			"lens":
				_draw_lens()
			"quiet_pocket":
				_draw_quiet_pocket()
			"cradle":
				_draw_cradle()
			_:
				_draw_signal()

	func _draw_lens() -> void:
		var c := base_color
		var r := radius
		var t := _t * 0.55 + _phase
		# Warped outer halo.
		for k in 5:
			draw_circle(Vector2.ZERO, r * (1.0 + 0.20 * float(k)), Color(c.r * 0.5, c.g * 0.55, c.b, 0.045 - 0.007 * float(k)))
		# Shimmering outer ring segments rotating at different speeds.
		for i in 5:
			var rr := r * (1.0 - 0.14 * float(i))
			var start := t * (0.5 + 0.14 * float(i)) * (1.0 if i % 2 == 0 else -1.0) + float(i) * 1.3
			var span := 1.4 + 0.5 * float(i)
			var col := Color(minf(c.r * 1.25, 1.5), minf(c.g * 1.2, 1.5), minf(c.b * 1.25, 1.5), 0.55 - 0.07 * float(i))
			draw_arc(Vector2.ZERO, rr, start, start + span, 22, col, r * (0.10 - 0.014 * float(i)), true)
			draw_arc(Vector2.ZERO, rr, start + PI, start + PI + span * 0.6, 14, Color(c.r, c.g, c.b, 0.28), r * 0.03, true)
		# Lensed dark rings and bright photon ring.
		draw_circle(Vector2.ZERO, r * 0.44, Color(0.015, 0.025, 0.06, 0.55))
		draw_circle(Vector2.ZERO, r * 0.27, Color(0.01, 0.015, 0.04, 0.78))
		draw_arc(Vector2.ZERO, r * 0.46, 0.0, TAU, 48, Color(minf(c.r * 1.4, 1.6), minf(c.g * 1.35, 1.6), minf(c.b * 1.4, 1.6), 0.85), 14.0, true)
		draw_arc(Vector2.ZERO, r * 0.60, 0.0, TAU, 48, Color(c.r, c.g, c.b, 0.25), 24.0, true)
		draw_circle(Vector2.ZERO, 34.0, Color(0.92, 0.97, 1.0, 0.95))

	func _draw_quiet_pocket() -> void:
		var c := base_color
		var r := radius
		var t := _t * 0.35 + _phase
		# Dark bubble: multiple translucent dark discs to dim whatever is behind.
		draw_circle(Vector2.ZERO, r * 1.16, Color(0.05, 0.03, 0.11, 0.18))
		draw_circle(Vector2.ZERO, r * 1.06, Color(0.035, 0.02, 0.085, 0.42))
		draw_circle(Vector2.ZERO, r * 0.94, Color(0.018, 0.012, 0.05, 0.72))
		draw_circle(Vector2.ZERO, r * 0.74, Color(0.008, 0.006, 0.025, 0.78))
		# Dim trapped specks.
		for i in _speckles.size():
			var sp := _speckles[i]
			draw_circle(sp, 3.0, Color(c.r * 0.75, c.g * 0.7, c.b, 0.35))
		# Violet rim arcs turning slowly.
		for i in 4:
			var start := t * (1.0 if i % 2 == 0 else -0.7) + float(i) * 1.57
			draw_arc(Vector2.ZERO, r * (1.0 - 0.05 * float(i)), start, start + 1.1, 24, Color(minf(c.r * 1.25, 1.5), c.g * 0.85, minf(c.b * 1.2, 1.5), 0.62 - 0.1 * float(i)), r * 0.035, true)
		draw_arc(Vector2.ZERO, r, 0.0, TAU, 64, Color(c.r * 0.8, c.g * 0.55, c.b, 0.22), 10.0, true)
		draw_circle(Vector2.ZERO, 26.0, Color(0.02, 0.01, 0.05, 0.95))

	func _draw_cradle() -> void:
		var c := base_color
		var r := radius
		var t := _t * 0.3 + _phase
		# Warm golden glow in the middle.
		for k in 5:
			draw_circle(Vector2.ZERO, r * (0.86 - 0.14 * float(k)), Color(c.r, c.g * 0.88, c.b * 0.7, 0.045 + 0.02 * float(k)))
		# Concentric glowing rings with rotating bright segments.
		for i in CRADLE_RINGS.size():
			var rr := r * CRADLE_RINGS[i]
			var w := 8.0 + 4.0 * float(i)
			draw_arc(Vector2.ZERO, rr, 0.0, TAU, 56, Color(c.r, c.g * 0.86, c.b * 0.66, 0.32), w, true)
			var dir := 1.0 if i % 2 == 0 else -1.0
			var span := 0.9 - 0.12 * float(i)
			var start2 := t * dir * (1.1 - 0.16 * float(i)) + float(i) * 0.8
			draw_arc(Vector2.ZERO, rr, start2, start2 + span, 20, Color(minf(c.r * 1.3, 1.6), minf(c.g * 1.2, 1.6), minf(c.b * 1.05, 1.5), 0.9), w + 5.0, true)
		# Radial spokes of light between the two inner rings.
		for i in 8:
			var a := TAU * float(i) / 8.0 - t * 0.6
			var dir2 := Vector2(cos(a), sin(a))
			draw_line(dir2 * r * 0.38, dir2 * r * 0.52, Color(c.r, c.g * 0.9, c.b * 0.7, 0.55), 5.0, true)
		# Glyph stones.
		for g in _glyphs.size():
			draw_colored_polygon(_glyphs[g], Color(0.10, 0.075, 0.05, 0.92))
			draw_polyline(_glyph_outlines[g], Color(minf(c.r * 1.25, 1.5), minf(c.g * 1.15, 1.5), c.b, 0.85), 4.0, true)
			var pulse := 0.55 + 0.35 * sin(t * 2.2 + float(g) * 1.1)
			draw_circle(_glyph_centres[g], 9.0, Color(1.35, 1.05, 0.6, pulse))
		# Dormant core.
		draw_circle(Vector2.ZERO, 58.0, Color(0.08, 0.055, 0.02, 0.95))
		draw_arc(Vector2.ZERO, 58.0, 0.0, TAU, 24, Color(1.3, 1.0, 0.55, 0.8), 7.0, true)
		draw_circle(Vector2.ZERO, 18.0 + 4.0 * sin(t * 2.0), Color(1.35, 1.02, 0.55, 0.9))

	func _draw_signal() -> void:
		var c := base_color
		var r := radius
		var t := _t * 0.5 + _phase
		# Expanding pulse rings.
		for k in 4:
			var ph := fposmod(t * 0.42 + float(k) * 0.25, 1.0)
			var rr := 90.0 + ph * r
			var a := (1.0 - ph) * 0.78
			draw_arc(Vector2.ZERO, rr, 0.0, TAU, 44, Color(c.r, c.g, c.b, a), 8.0 + 12.0 * (1.0 - ph), true)
		# Rotating dish spokes.
		for i in 4:
			var ang := t * 1.1 + TAU * float(i) / 4.0
			var dir := Vector2(cos(ang), sin(ang))
			draw_line(dir * 70.0, dir * r * 0.62, Color(c.r, c.g, c.b, 0.42), 6.0, true)
			draw_circle(dir * r * 0.64, 14.0, Color(c.r * 1.2, c.g * 1.2, c.b * 1.2, 0.85))
		# Beacon core (HDR bright for glow).
		draw_circle(Vector2.ZERO, r * 0.26, Color(c.r * 0.8, c.g * 0.9, c.b, 0.10))
		draw_circle(Vector2.ZERO, r * 0.12, Color(c.r, c.g, c.b, 0.28))
		draw_circle(Vector2.ZERO, 56.0 + 8.0 * sin(t * 3.0), Color(1.15, 1.5, 1.45, 0.92))
		draw_circle(Vector2.ZERO, 26.0, Color(1.4, 1.55, 1.55, 1.0))

# =============================================================================================
# Asteroid field (outer class)
# =============================================================================================

var field_id: int = 0
var field_radius: float = 1200.0
var seed_value: int = 0
var center: Vector2 = Vector2.ZERO   # world centre (also this node's position)
var tile_world: RefCounted = null
var blobs: Array[Dictionary] = []
var chunks: Dictionary = {}          # Vector2i chunk coord -> Sprite2D
var generated: bool = false

var _tile_rock: int = 68
var _tile_ore: Array[int] = [69, 70, 71, 72]
var _tile_core: int = 73
var _tile_hp: Dictionary = {}        # Vector2i -> remaining mining hp
var _chunk_images: Dictionary = {}   # Vector2i -> Image
var _chunk_textures: Dictionary = {} # Vector2i -> ImageTexture
var _bodies_root: Node2D = null
var _shape_dirty: bool = false
var _shape_timer: float = 0.0

func setup(p_id: int, p_seed: int, p_center: Vector2, p_radius: float) -> void:
	field_id = p_id
	seed_value = p_seed
	center = p_center
	field_radius = maxf(p_radius, 300.0)
	position = center
	_tile_rock = DB.tile_id("asteroid_rock")
	if _tile_rock == 0:
		_tile_rock = 68
	_tile_core = DB.tile_id("asteroid_core")
	if _tile_core == 0:
		_tile_core = 73
	_tile_ore.clear()
	for key: String in ORE_KEYS:
		var tid := DB.tile_id(key)
		if tid > 0:
			_tile_ore.append(tid)
	if _tile_ore.is_empty():
		_tile_ore = [69, 70, 71, 72]

# --- tile world creation ---------------------------------------------------------------------

static func make_tile_world() -> RefCounted:
	if ResourceLoader.exists("res://src/world/tile_world.gd"):
		var scr_v: Variant = load("res://src/world/tile_world.gd")
		if scr_v is GDScript and (scr_v as GDScript).can_instantiate():
			var tw_v: Variant = (scr_v as GDScript).new()
			if tw_v is RefCounted:
				var obj: Object = tw_v as Object
				if "tile_size" in obj:
					obj.set("tile_size", TILE)
				if "chunk_tiles" in obj:
					obj.set("chunk_tiles", CHUNK_TILES)
				return tw_v as RefCounted
	return _FallbackGrid.new()

# --- generation ------------------------------------------------------------------------------

func ensure_generated() -> void:
	if generated:
		return
	generated = true
	tile_world = make_tile_world()
	_bodies_root = Node2D.new()
	_bodies_root.name = "Bodies"
	add_child(_bodies_root)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value ^ 0x5A57E201
	var target := clampi(int(field_radius / 190.0), 4, 13)
	var placed: Array[Dictionary] = []
	var attempts := 0
	while placed.size() < target and attempts < target * 14:
		attempts += 1
		var a := rng.randf_range(0.0, TAU)
		var dist := sqrt(rng.randf()) * field_radius * 0.66
		var bc := Vector2(cos(a), sin(a)) * dist
		var br := rng.randf_range(52.0, 176.0)
		if dist < field_radius * 0.35:
			br = rng.randf_range(90.0, 190.0)
		var ok := true
		for other: Dictionary in placed:
			var oc: Vector2 = other["center"]
			var orad: float = float(other["radius"])
			if bc.distance_to(oc) < br + orad + 70.0:
				ok = false
				break
		if ok:
			placed.append({"center": bc, "radius": br})
	for i in placed.size():
		var blob := placed[i]
		var ore_idx := (seed_value + i * 7) % maxi(_tile_ore.size(), 1)
		var ore_tile: int = _tile_ore[ore_idx % _tile_ore.size()]
		_carve_blob(center + (blob["center"] as Vector2), float(blob["radius"]), ore_tile, i)
	# Build chunk sprites and collision bodies.
	var dirty: Dictionary = {}
	for blob2: Dictionary in blobs:
		var tiles: Array = blob2["tiles"]
		for tc_v: Variant in tiles:
			var tc: Vector2i = tc_v
			dirty[Vector2i(floori(float(tc.x) / float(CHUNK_TILES)), floori(float(tc.y) / float(CHUNK_TILES)))] = true
	for ck_v: Variant in dirty:
		_build_chunk(ck_v as Vector2i)
	for blob3: Dictionary in blobs:
		_build_body(blob3)
	_seed_chunks_from_tiles()
	_shape_dirty = false

func _carve_blob(world_center: Vector2, br: float, ore_tile: int, blob_index: int) -> void:
	var rt := br / float(TILE)
	var cx := floori(world_center.x / float(TILE))
	var cy := floori(world_center.y / float(TILE))
	var span := int(ceil(rt)) + 2
	var tiles: Array = []
	var total := 0
	var core_size := rt * 0.17
	for dy in range(-span, span + 1):
		for dx in range(-span, span + 1):
			var tx := cx + dx
			var ty := cy + dy
			# Tile centre relative to the blob centre, in world pixels.
			var lx := (float(tx) + 0.5) * float(TILE) - world_center.x
			var ly := (float(ty) + 0.5) * float(TILE) - world_center.y
			var d := sqrt(lx * lx + ly * ly) / float(TILE)  # tile-space distance from blob centre
			var ang := atan2(ly, lx)
			var wobble := 0.86 + 0.14 * sin(ang * 3.0 + float(seed_value & 255) + float(blob_index)) * cos(ang * 2.0 + float(blob_index) * 1.7)
			var lim := rt * wobble
			if d > lim:
				continue
			if int(tile_world.get_tile(tx, ty)) != 0:
				continue
			var tid := _tile_rock
			if d < core_size and rt > 6.0 and ((seed_value + blob_index) & 3) == 0:
				tid = _tile_core
			elif d < lim * 0.58:
				tid = ore_tile
			# A few rocky patches inside the ore zone keep the core from being a flat disc.
			elif d < lim * 0.72 and _tile_hash(tx, ty, seed_value) % 5 == 0:
				tid = ore_tile
			tile_world.set_tile(tx, ty, tid)
			tiles.append(Vector2i(tx, ty))
			total += 1
	if total <= 0:
		return
	blobs.append({
		"index": blob_index,
		"center_local": world_center - center,
		"center": world_center,
		"radius": br,
		"tiles": tiles,
		"total_tiles": total,
		"alive_tiles": total,
		"ore_tile": ore_tile,
		"body": null,
		"shape": null,
		"cs": null,
	})

func _build_chunk(ck: Vector2i) -> void:
	if chunks.has(ck):
		return
	var img := Image.create(CHUNK_TILES, CHUNK_TILES, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.0, 0.0, 0.0, 0.0))
	_chunk_images[ck] = img
	var tex := ImageTexture.create_from_image(img)
	_chunk_textures[ck] = tex
	var sp := Sprite2D.new()
	sp.name = "Chunk_%d_%d" % [ck.x, ck.y]
	sp.texture = tex
	sp.centered = false
	sp.scale = Vector2(float(TILE), float(TILE))
	sp.position = Vector2(float(ck.x * CHUNK_PX), float(ck.y * CHUNK_PX)) - center
	sp.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	add_child(sp)
	chunks[ck] = sp

func _seed_chunks_from_tiles() -> void:
	# Paint every tile of every blob into its chunk image, then upload once per chunk.
	for blob: Dictionary in blobs:
		for tc_v: Variant in (blob["tiles"] as Array):
			_paint_tile(tc_v as Vector2i)
	for ck_v: Variant in _chunk_images:
		var ck: Vector2i = ck_v
		var tex: ImageTexture = _chunk_textures[ck]
		tex.update(_chunk_images[ck] as Image)

func _paint_tile(tc: Vector2i) -> void:
	var ck := Vector2i(floori(float(tc.x) / float(CHUNK_TILES)), floori(float(tc.y) / float(CHUNK_TILES)))
	if not _chunk_images.has(ck):
		return
	var img: Image = _chunk_images[ck]
	var lx := tc.x - ck.x * CHUNK_TILES
	var ly := tc.y - ck.y * CHUNK_TILES
	var id := int(tile_world.get_tile(tc.x, tc.y))
	if id <= 0:
		img.set_pixel(lx, ly, Color(0.0, 0.0, 0.0, 0.0))
		return
	var def: Dictionary = DB.tile(id)
	var col_v: Variant = def.get("color", [0.42, 0.4, 0.38])
	var col := Color(0.42, 0.4, 0.38, 1.0)
	if col_v is Array and (col_v as Array).size() >= 3:
		col = Color(float(col_v[0]), float(col_v[1]), float(col_v[2]), 1.0)
	var h := _tile_hash(tc.x, tc.y, seed_value ^ 0x1234)
	var jitter := (float(h & 0xff) / 255.0 - 0.5) * 0.16
	col = Color(clampf(col.r + jitter, 0.0, 1.0), clampf(col.g + jitter, 0.0, 1.0), clampf(col.b + jitter, 0.0, 1.0), 1.0)
	# Soft top-left highlight for a little relief.
	if ((h >> 8) & 3) == 0:
		col = col.lightened(0.18)
	elif ((h >> 10) & 3) == 0:
		col = col.darkened(0.14)
	img.set_pixel(lx, ly, col)

func _build_body(blob: Dictionary) -> void:
	var body := StaticBody2D.new()
	body.name = "Rock_%d" % int(blob["index"])
	body.collision_layer = C.L_STATIC
	body.collision_mask = 0
	body.position = blob["center_local"] as Vector2
	var shape := CircleShape2D.new()
	shape.radius = maxf(24.0, float(blob["radius"]) * 0.86)
	var cs := CollisionShape2D.new()
	cs.name = "Shape"
	cs.shape = shape
	body.add_child(cs)
	body.set_meta("field", self)
	_bodies_root.add_child(body)
	blob["body"] = body
	blob["shape"] = shape
	blob["cs"] = cs

func _physics_process(delta: float) -> void:
	if not generated:
		if _camera_within(GEN_RADIUS):
			ensure_generated()
		return
	if not _shape_dirty:
		return
	_shape_timer += delta
	if _shape_timer >= SHAPE_REBUILD_INTERVAL:
		_shape_timer = 0.0
		_shape_dirty = false
		_rebuild_shapes()

func _camera_within(dist: float) -> bool:
	var cam_v: Variant = Game.camera
	if cam_v == null or not is_instance_valid(cam_v):
		return false
	var cp := Vector2.ZERO
	if cam_v is CameraRig:
		cp = (cam_v as CameraRig).view_center()
	elif cam_v is Camera2D:
		cp = (cam_v as Camera2D).get_screen_center_position()
	elif cam_v is Node2D:
		cp = (cam_v as Node2D).global_position
	else:
		return false
	return cp.distance_to(center) <= dist

func _rebuild_shapes() -> void:
	for blob_v: Variant in blobs:
		var blob: Dictionary = blob_v
		var cs_v: Variant = blob.get("cs", null)
		var shape_v: Variant = blob.get("shape", null)
		if cs_v == null or shape_v == null or not is_instance_valid(cs_v):
			continue
		var cs: CollisionShape2D = cs_v as CollisionShape2D
		var shape: CircleShape2D = shape_v as CircleShape2D
		var total := maxf(1.0, float(blob.get("total_tiles", 1)))
		var frac := float(blob.get("alive_tiles", 0)) / total
		if frac <= 0.03:
			cs.disabled = true
		else:
			cs.disabled = false
			shape.radius = maxf(18.0, float(blob.get("radius", 60.0)) * 0.86 * sqrt(frac))

# --- mining ----------------------------------------------------------------------------------

func tile_center_world(tc: Vector2i) -> Vector2:
	return Vector2((float(tc.x) + 0.5) * float(TILE), (float(tc.y) + 0.5) * float(TILE))

func tile_at(world_pos: Vector2) -> int:
	if not generated:
		ensure_generated()
	if tile_world == null:
		return 0
	var tc := Vector2i(floori(world_pos.x / float(TILE)), floori(world_pos.y / float(TILE)))
	return int(tile_world.get_tile(tc.x, tc.y))

func mine_tile(world_pos: Vector2, power: float = 1.0) -> Dictionary:
	if not generated:
		ensure_generated()
	var tc := Vector2i(floori(world_pos.x / float(TILE)), floori(world_pos.y / float(TILE)))
	var tpos := tile_center_world(tc)
	var id := int(tile_world.get_tile(tc.x, tc.y)) if tile_world != null else 0
	if id <= 0 or (DB.tile_flags(id) & C.T_SOLID) == 0:
		return {"tile": id, "broken": false, "drop": "", "drops": {}, "pos": tpos}
	var hard := float(DB.tile(id).get("hard", 3))
	if hard <= 0.0:
		hard = 3.0
	var hp := float(_tile_hp.get(tc, hard)) - maxf(power, 0.0)
	if hp > 0.0:
		_tile_hp[tc] = hp
		return {"tile": id, "broken": false, "drop": "", "drops": {}, "pos": tpos}
	_tile_hp.erase(tc)
	tile_world.set_tile(tc.x, tc.y, 0)
	_rerender_tile(tc)
	_mark_blob_damaged(tpos)
	var drops: Dictionary = {}
	var drop_tab: Dictionary = DB.tile(id).get("drop", {})
	var h := _tile_hash(tc.x, tc.y, seed_value ^ 0x77AA)
	for res_v: Variant in drop_tab:
		var res_id := str(res_v)
		var chance := float(drop_tab[res_v])
		h = (h * 1103515245 + 12345) & 0x7fffffff
		var roll := float(h & 0xffff) / 65536.0
		if roll <= chance:
			drops[res_id] = int(drops.get(res_id, 0)) + 1
	var drop_main := ""
	if drops.is_empty() and not drop_tab.is_empty():
		for res_v2: Variant in drop_tab:
			drop_main = str(res_v2)
			drops[drop_main] = 1
			break
	elif not drops.is_empty():
		for res_v3: Variant in drops:
			drop_main = str(res_v3)
			break
	return {"tile": id, "broken": true, "drop": drop_main, "drops": drops, "pos": tpos}

func damage_area(world_pos: Vector2, radius: float, amount: float) -> Dictionary:
	if not generated:
		ensure_generated()
	var merged: Dictionary = {}
	var broken := 0
	if tile_world == null:
		return {"drops": merged, "broken": 0}
	var cx0 := floori((world_pos.x - radius) / float(TILE))
	var cx1 := floori((world_pos.x + radius) / float(TILE))
	var cy0 := floori((world_pos.y - radius) / float(TILE))
	var cy1 := floori((world_pos.y + radius) / float(TILE))
	for ty in range(cy0, cy1 + 1):
		for tx in range(cx0, cx1 + 1):
			var tc := Vector2i(tx, ty)
			var p := tile_center_world(tc)
			if p.distance_to(world_pos) > radius:
				continue
			var id := int(tile_world.get_tile(tx, ty))
			if id <= 0 or (DB.tile_flags(id) & C.T_SOLID) == 0:
				continue
			var res := mine_tile(p, amount)
			if bool(res.get("broken", false)):
				broken += 1
				var dr: Dictionary = res.get("drops", {})
				for k: Variant in dr:
					merged[k] = int(merged.get(k, 0)) + int(dr[k])
	return {"drops": merged, "broken": broken}

func _rerender_tile(tc: Vector2i) -> void:
	var ck := Vector2i(floori(float(tc.x) / float(CHUNK_TILES)), floori(float(tc.y) / float(CHUNK_TILES)))
	if not _chunk_images.has(ck):
		return
	_paint_tile(tc)
	var tex: ImageTexture = _chunk_textures[ck]
	tex.update(_chunk_images[ck] as Image)

func _mark_blob_damaged(tile_pos: Vector2) -> void:
	for blob_v: Variant in blobs:
		var blob: Dictionary = blob_v
		var bc: Vector2 = blob["center"]
		if tile_pos.distance_to(bc) <= float(blob["radius"]) + 24.0:
			blob["alive_tiles"] = maxi(0, int(blob["alive_tiles"]) - 1)
			_shape_dirty = true
			return

func alive_blob_count() -> int:
	var n := 0
	for blob: Dictionary in blobs:
		if int(blob.get("alive_tiles", 0)) > 0:
			n += 1
	return n

# --- queries ---------------------------------------------------------------------------------

func terrain_ray(from: Vector2, to: Vector2) -> Dictionary:
	if not generated:
		ensure_generated()
	var out := {"hit": false, "pos": to, "normal": Vector2.ZERO, "tile": Vector2i.ZERO, "id": 0}
	if tile_world == null:
		return out
	var r_v: Variant = tile_world.raycast(from, to)
	if r_v is Dictionary:
		var r: Dictionary = r_v
		if bool(r.get("hit", false)):
			out["hit"] = true
			out["pos"] = r.get("pos", to)
			out["normal"] = r.get("normal", Vector2.ZERO)
			out["tile"] = r.get("tile", Vector2i.ZERO)
			out["id"] = int(r.get("id", 0))
	return out

func clear() -> void:
	for c: Node in get_children():
		remove_child(c)
		c.queue_free()
	blobs.clear()
	chunks.clear()
	_chunk_images.clear()
	_chunk_textures.clear()
	_tile_hp.clear()
	tile_world = null
	_bodies_root = null
	generated = false
	_shape_dirty = false

static func _tile_hash(x: int, y: int, sd: int) -> int:
	var h: int = (x * 374761393 + y * 668265263 + (sd & 0x7fffffff) * 1442695041) & 0x7fffffff
	h = ((h ^ (h >> 13)) * 1274126177) & 0x7fffffff
	h = (h ^ (h >> 16)) & 0x7fffffff
	return h

## Minimal sparse grid with the same query surface as TileWorld's documented contract, used only
## when res://src/world/tile_world.gd is not present (it is supplied by the terrain worker).
class _FallbackGrid extends RefCounted:
	var tile_size: int = 16
	var chunk_tiles: int = 32
	var _tiles: Dictionary = {}

	func get_tile(x: int, y: int) -> int:
		return int(_tiles.get(Vector2i(x, y), 0))

	func set_tile(x: int, y: int, id: int) -> void:
		var k := Vector2i(x, y)
		if id == 0:
			_tiles.erase(k)
		else:
			_tiles[k] = id

	func is_solid(x: int, y: int) -> bool:
		var id := get_tile(x, y)
		return id > 0 and (DB.tile_flags(id) & C.T_SOLID) != 0

	func raycast(from: Vector2, to: Vector2) -> Dictionary:
		var d := to - from
		var dist := d.length()
		if dist < 0.001:
			return {"hit": false, "pos": to, "normal": Vector2.ZERO, "tile": Vector2i.ZERO, "id": 0}
		var dir := d / dist
		var steps := int(ceil(dist / 4.0))
		for i in range(1, steps + 1):
			var p := from + dir * minf(float(i) * 4.0, dist)
			var tx := floori(p.x / float(tile_size))
			var ty := floori(p.y / float(tile_size))
			var id := get_tile(tx, ty)
			if id > 0 and (DB.tile_flags(id) & C.T_SOLID) != 0:
				var n := Vector2.ZERO
				if absf(dir.x) >= absf(dir.y):
					n = Vector2(-1.0 if dir.x > 0.0 else 1.0, 0.0)
				else:
					n = Vector2(0.0, -1.0 if dir.y > 0.0 else 1.0)
				return {"hit": true, "pos": p, "normal": n, "tile": Vector2i(tx, ty), "id": id}
		return {"hit": false, "pos": to, "normal": Vector2.ZERO, "tile": Vector2i.ZERO, "id": 0}
