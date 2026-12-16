extends RefCounted
## GI demo scene for src/gfx/gi.gd. Built entirely in code inside the real Main bootstrap
## (res://src/main.tscn) so it runs through the same world SubViewport path as the game.
##
## Run with tests/shot.tscn:
##   tools\godot.cmd --path . --quit-after 4000 res://tests/shot.tscn -- ^
##       --scene=res://src/main.tscn --script=res://tests/scenes/gi_demo.gd ^
##       --frames=45 --out=tests/out/gi_high.png --giq=2
##
## Options (after "--"):
##   --giq=1|2          GI quality level (default 2)
##   --gion=0|1         GI on/off (default 1)
##   --gibench=1        run the frame-time benchmark (vsync off, 600 frames per config) and quit
##   --gicam=x,y,zoom   place the camera (world coords, zoom; default 800,450,1)
##   --gipan=1          animate the camera every frame (checks same-frame camera tracking)
##   --gifreeze=1       keep the moving light still (makes pan / static comparisons exact)
##   --giresize=WxH     resize the window at frame 12 (exercises the resize/rebuild path)
##
## The room: dark tiled floor, steel walls (one with a doorway, one closed box room with a
## bright panel inside), a rotated box, a textured rock occluder, HDR emissive panels,
## two explicit GI emitters, three PointLight2D direct lights of which one moves.

const VIEW_CENTER := Vector2(800.0, 450.0)
const AMBIENT := Color(0.115, 0.125, 0.175)
const WALL_COLOR := Color(0.78, 0.82, 0.9)
const ROCK_POS := Vector2(480.0, 215.0)
const ROCK_RADIUS := 54.0

const PANEL_CYAN := Color(0.25, 2.1, 2.5)
const PANEL_AMBER := Color(2.7, 1.15, 0.22)
const PANEL_MAGENTA := Color(2.3, 0.45, 1.95)
const PANEL_HOT := Color(3.2, 0.95, 0.28)
const PANEL_BLUE := Color(0.3, 0.8, 2.6)
const LED_GREEN := Color(0.28, 1.9, 0.85)
const LED_VIOLET := Color(1.7, 0.4, 2.6)

var _light_tex: Texture2D = null
var _rock_tex: Texture2D = null
var _tree: SceneTree = null


func setup(root: Node) -> void:
	_tree = root.get_tree()
	var vp: SubViewport = null
	if root != null and root.get("world_viewport") != null:
		vp = root.get("world_viewport") as SubViewport
	if vp == null:
		vp = Game.world_viewport
	if vp == null:
		push_error("gi_demo: no world viewport")
		return
	var q: int = 2
	var on: bool = true
	var bench: bool = false
	var freeze: bool = false
	var gicam: String = ""
	var pan: bool = false
	var cam_log: bool = false
	var resize_arg: String = ""
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--giq="):
			q = int(a.substr(6))
		elif a.begins_with("--gion="):
			on = int(a.substr(7)) != 0
		elif a.begins_with("--gibench="):
			bench = int(a.substr(10)) != 0
		elif a.begins_with("--gifreeze="):
			freeze = int(a.substr(11)) != 0
		elif a.begins_with("--gicam="):
			gicam = a.substr(8)
		elif a.begins_with("--gipan="):
			pan = int(a.substr(8)) != 0
		elif a.begins_with("--giresize="):
			resize_arg = a.substr(11)
		elif a.begins_with("--gicamlog="):
			cam_log = int(a.substr(11)) != 0

	_light_tex = _make_light_tex(128)
	_rock_tex = _make_rock_tex(128)

	var world := Node2D.new()
	world.name = "GIDemoWorld"
	vp.add_child(world)
	Game.world = world

	var cam := Camera2D.new()
	cam.name = "Camera"
	cam.position = VIEW_CENTER
	cam.zoom = Vector2(1.0, 1.0)
	cam.process_callback = Camera2D.CAMERA2D_PROCESS_PHYSICS
	if gicam != "":
		var parts: PackedStringArray = gicam.split(",")
		if parts.size() >= 2:
			cam.position = Vector2(float(parts[0]), float(parts[1]))
		if parts.size() >= 3:
			var z: float = float(parts[2])
			cam.zoom = Vector2(z, z)
	world.add_child(cam)
	cam.make_current()
	Game.camera = cam

	var cm := CanvasModulate.new()
	cm.name = "Ambient"
	cm.color = AMBIENT
	world.add_child(cm)

	# --- floor --------------------------------------------------------------------------
	var floor_art := FloorArt.new()
	floor_art.name = "Floor"
	world.add_child(floor_art)

	# --- occluders ----------------------------------------------------------------------
	var occluders: Array = []
	var wall_art := WallArt.new()
	wall_art.name = "Walls"
	world.add_child(wall_art)

	# outer walls
	_add_wall(world, occluders, wall_art, Transform2D.IDENTITY, Rect2(56, 44, 1488, 34))
	_add_wall(world, occluders, wall_art, Transform2D.IDENTITY, Rect2(56, 822, 1488, 34))
	_add_wall(world, occluders, wall_art, Transform2D.IDENTITY, Rect2(56, 78, 34, 744))
	_add_wall(world, occluders, wall_art, Transform2D.IDENTITY, Rect2(1510, 78, 34, 744))
	# dividing wall with a doorway (gap y 350..500)
	_add_wall(world, occluders, wall_art, Transform2D.IDENTITY, Rect2(636, 78, 34, 272))
	_add_wall(world, occluders, wall_art, Transform2D.IDENTITY, Rect2(636, 500, 34, 322))
	# closed box room on the right, door at bottom-left (gap x 1090..1180)
	_add_wall(world, occluders, wall_art, Transform2D.IDENTITY, Rect2(1010, 238, 32, 344))
	_add_wall(world, occluders, wall_art, Transform2D.IDENTITY, Rect2(1344, 238, 32, 344))
	_add_wall(world, occluders, wall_art, Transform2D.IDENTITY, Rect2(1042, 238, 302, 32))
	_add_wall(world, occluders, wall_art, Transform2D.IDENTITY, Rect2(1042, 550, 48, 32))
	_add_wall(world, occluders, wall_art, Transform2D.IDENTITY, Rect2(1180, 550, 164, 32))
	# rotated free-standing box
	_add_wall(world, occluders, wall_art, Transform2D(0.38, Vector2(506.0, 654.0)), Rect2(-40, -40, 80, 80))
	# small pillar in the middle corridor
	_add_wall(world, occluders, wall_art, Transform2D.IDENTITY, Rect2(838, 300, 56, 56))

	# textured rock occluder (red channel > 0.5 blocks light)
	var rock := Sprite2D.new()
	rock.name = "Rock"
	rock.texture = _rock_tex
	rock.position = ROCK_POS
	rock.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	world.add_child(rock)
	var rock_xf := Transform2D(0.0, ROCK_POS)
	var rock_rect := Rect2(-64.0, -64.0, 128.0, 128.0)
	occluders.append({"tex": _rock_tex, "xf": rock_xf, "rect": rock_rect})
	_add_light_occluder_circle(world, ROCK_POS, ROCK_RADIUS)

	# light occluders for the direct 2D lights (same shapes as the GI occluders)
	for i: int in occluders.size() - 1:
		var o: Dictionary = occluders[i]
		_add_light_occluder_rect(world, o["xf"] as Transform2D, o["rect"] as Rect2)

	# --- emissive panels (unshaded HDR, so they stay bright and feed the GI radiance) ---
	var panel_art := PanelArt.new()
	panel_art.name = "Panels"
	world.add_child(panel_art)
	panel_art.add(Rect2(176.0, 176.0, 26.0, 168.0), PANEL_CYAN)
	panel_art.add(Rect2(170.0, 690.0, 186.0, 26.0), PANEL_AMBER)
	panel_art.add(Rect2(760.0, 392.0, 26.0, 116.0), PANEL_MAGENTA)
	panel_art.add(Rect2(1286.0, 316.0, 28.0, 150.0), PANEL_HOT)
	panel_art.add(Rect2(792.0, 690.0, 150.0, 24.0), PANEL_BLUE)

	# --- explicit GI emitters (small bright dots drawn unshaded) ---
	var emitters: Array = [
		{"pos": Vector2(158.0, 600.0), "radius": 110.0, "color": LED_GREEN},
		{"pos": Vector2(566.0, 168.0), "radius": 115.0, "color": LED_VIOLET},
	]
	var dot_art := DotArt.new()
	dot_art.name = "EmitterDots"
	world.add_child(dot_art)
	for e: Dictionary in emitters:
		dot_art.add(e["pos"] as Vector2, e["color"] as Color)

	# --- direct lights (Godot 2D PointLight2D with shadows) ------------------------------
	var moving := _add_light(world, Vector2(320.0, 430.0), Color(1.0, 0.88, 0.72), 0.85, 330.0, true)
	var room_light := _add_light(world, Vector2(1150.0, 390.0), Color(0.55, 0.72, 1.0), 0.95, 200.0, true)
	_add_light(world, Vector2(820.0, 600.0), Color(1.0, 0.8, 0.62), 0.85, 260.0, true)

	# --- GI ----------------------------------------------------------------------------
	var gi := GI.new()
	gi.name = "GI"
	gi.follow_settings = false
	vp.add_child(gi)
	gi.quality = clampi(q, 1, 2)
	gi.setup(vp, cam)
	gi.enabled = on

	var driver := DemoDriver.new()
	driver.name = "GIDemoDriver"
	driver.gi = gi
	driver.light = moving
	driver.occluders = occluders
	driver.emitters = emitters
	driver.room_light = room_light
	driver.caminfo = cam
	driver.vp = vp
	driver.freeze = freeze
	driver.pan = pan
	driver.cam_log = cam_log
	driver.bench = bench
	driver.resize_at = 12 if resize_arg != "" else -1
	if resize_arg != "":
		var rp: PackedStringArray = resize_arg.split("x")
		if rp.size() == 2:
			driver.resize_to = Vector2i(int(rp[0]), int(rp[1]))
	vp.add_child(driver)

	if bench:
		await _run_bench(vp, gi, driver)


func _run_bench(vp: SubViewport, gi: GI, driver: DemoDriver) -> void:
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	driver.pan = false
	for i: int in 10:
		await _tree.process_frame
	print("GI_BENCH viewport=", vp.size, " window=", DisplayServer.window_get_size(),
		" adapter=", RenderingServer.get_video_adapter_name(),
		" api=", RenderingServer.get_video_adapter_api_version())
	var order: Array[String] = ["off", "low", "high"]
	var results: Dictionary = {}
	for pass_i: int in 2:
		for cfg: String in order:
			_set_bench_cfg(gi, cfg)
			for i: int in 20:
				await _tree.process_frame
			var ms: float = await _time_frames(600)
			print("GI_BENCH pass=%d cfg=%s avg_ms=%.3f fps=%.1f" % [pass_i, cfg, ms, 1000.0 / maxf(ms, 0.0001)])
			if pass_i == 1:
				results[cfg] = ms
	var off_ms: float = float(results["off"])
	var low_ms: float = float(results["low"])
	var high_ms: float = float(results["high"])
	print("GI_BENCH_SUMMARY off=%.3f ms  low=%.3f ms (+%.3f ms)  high=%.3f ms (+%.3f ms)" % [
		off_ms, low_ms, low_ms - off_ms, high_ms, high_ms - off_ms])
	_tree.quit(0)


func _set_bench_cfg(gi: GI, cfg: String) -> void:
	match cfg:
		"off":
			gi.enabled = false
		"low":
			gi.enabled = true
			gi.quality = 1
		"high":
			gi.enabled = true
			gi.quality = 2


func _time_frames(n: int) -> float:
	var t0: int = Time.get_ticks_usec()
	for i: int in n:
		await RenderingServer.frame_post_draw
	var t1: int = Time.get_ticks_usec()
	return float(t1 - t0) / float(n) / 1000.0


func _add_wall(world: Node2D, occluders: Array, art: WallArt, xf: Transform2D, rect: Rect2) -> void:
	occluders.append({"tex": null, "xf": xf, "rect": rect})
	art.add(xf, rect, WALL_COLOR)


func _add_light_occluder_rect(world: Node2D, xf: Transform2D, rect: Rect2) -> void:
	var lo := LightOccluder2D.new()
	var poly := OccluderPolygon2D.new()
	# Inset the direct-light occluder so the wall's own lit face is not self-shadowed.
	var q: Rect2 = rect.grow(-minf(8.0, minf(rect.size.x, rect.size.y) * 0.25))
	poly.polygon = PackedVector2Array([
		q.position,
		Vector2(q.end.x, q.position.y),
		q.end,
		Vector2(q.position.x, q.end.y),
	])
	lo.occluder = poly
	lo.transform = xf
	world.add_child(lo)


func _add_light_occluder_circle(world: Node2D, pos: Vector2, radius: float) -> void:
	var lo := LightOccluder2D.new()
	var poly := OccluderPolygon2D.new()
	var pts := PackedVector2Array()
	for i: int in 14:
		var a: float = TAU * float(i) / 14.0
		pts.append(pos + Vector2(cos(a), sin(a)) * (radius - 8.0))
	poly.polygon = pts
	lo.occluder = poly
	world.add_child(lo)


func _add_light(world: Node2D, pos: Vector2, color: Color, energy: float, radius: float, shadows: bool) -> PointLight2D:
	var l := PointLight2D.new()
	l.texture = _light_tex
	l.texture_scale = radius * 2.0 / float(_light_tex.get_width())
	l.color = color
	l.energy = energy
	l.position = pos
	l.shadow_enabled = shadows
	l.shadow_filter = Light2D.SHADOW_FILTER_PCF5
	l.shadow_filter_smooth = 2.0
	l.shadow_color = Color(0.0, 0.0, 0.0, 0.0)
	world.add_child(l)
	return l


func _make_light_tex(n: int) -> Texture2D:
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	var c: float = float(n - 1) * 0.5
	for y: int in n:
		for x: int in n:
			var d: float = Vector2(float(x) - c, float(y) - c).length() / c
			var a: float = clampf(1.0 - d, 0.0, 1.0)
			a = a * a * (3.0 - 2.0 * a)
			img.set_pixel(x, y, Color(a, a, a, a))
	return ImageTexture.create_from_image(img)


func _make_rock_tex(n: int) -> Texture2D:
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	var c: float = float(n) * 0.5 - 0.5
	for y: int in n:
		for x: int in n:
			var d := Vector2(float(x) - c, float(y) - c)
			var ang: float = atan2(d.y, d.x)
			var rim: float = ROCK_RADIUS - 6.0 + 5.0 * sin(ang * 5.0 + 0.7) + 3.0 * sin(ang * 9.0)
			if d.length() <= rim:
				img.set_pixel(x, y, Color(1.0, 1.0, 1.0, 1.0))
			else:
				img.set_pixel(x, y, Color(0.0, 0.0, 0.0, 0.0))
	return ImageTexture.create_from_image(img)


# =========================================================================================
# Demo nodes
# =========================================================================================

class DemoDriver:
	extends Node
	var gi: GI = null
	var light: PointLight2D = null
	var room_light: PointLight2D = null
	var caminfo: Camera2D = null
	var vp: SubViewport = null
	var occluders: Array = []
	var emitters: Array = []
	var t: float = 0.0
	var bench: bool = false
	var freeze: bool = false
	var pan: bool = false
	var resize_at: int = -1
	var resize_to: Vector2i = Vector2i.ZERO
	var cam_log: bool = false
	var _count: int = 0
	var _log_cb: Callable

	func _ready() -> void:
		if cam_log:
			_log_cb = Callable(self, "_log_cam")
			RenderingServer.frame_pre_draw.connect(_log_cb)

	func _exit_tree() -> void:
		if cam_log and _log_cb.is_valid():
			RenderingServer.frame_pre_draw.disconnect(_log_cb)

	func _log_cam() -> void:
		if vp == null or _count < 25:
			return
		var ct: Transform2D = vp.canvas_transform
		var s: Vector2 = ct.get_scale()
		var c := Vector2((float(vp.size.x) * 0.5 - ct.origin.x) / s.x, (float(vp.size.y) * 0.5 - ct.origin.y) / s.y)
		print("GI_CAM count=%d center=%.4f,%.4f zoom=%.4f,%.4f" % [_count, c.x, c.y, s.x, s.y])

	func _process(delta: float) -> void:
		t += delta
		_count += 1
		if pan and caminfo != null:
			caminfo.position = Vector2(800.0, 450.0) + Vector2(sin(float(_count) * 0.2) * 40.0, cos(float(_count) * 0.17) * 24.0)
		if resize_at > 0 and _count == resize_at and resize_to.x > 0:
			DisplayServer.window_set_size(resize_to)
		if light != null and not bench and not freeze:
			light.position = Vector2(320.0 + 95.0 * sin(t * 0.85), 430.0 + 175.0 * sin(t * 0.57 + 0.4))
		if room_light != null and not freeze:
			room_light.position = Vector2(1150.0 + 70.0 * sin(t * 0.7), 390.0 + 60.0 * cos(t * 0.9))
		if gi == null:
			return
		gi.clear_frame()
		var n: int = occluders.size()
		for i: int in n:
			var o: Dictionary = occluders[i]
			var tex: Texture2D = o["tex"] as Texture2D
			if tex == null:
				gi.add_occluder_rect(o["xf"] as Transform2D, o["rect"] as Rect2)
			else:
				gi.add_occluder_tex(o["xf"] as Transform2D, o["rect"] as Rect2, tex)
		for e: Dictionary in emitters:
			gi.add_emitter(e["pos"] as Vector2, float(e["radius"]), e["color"] as Color)


class FloorArt:
	extends Node2D

	func _draw() -> void:
		draw_rect(Rect2(-400.0, -400.0, 2400.0, 1700.0), Color(0.44, 0.47, 0.55), true)
		var minor := Color(0.52, 0.55, 0.64, 0.55)
		var major := Color(0.6, 0.64, 0.74, 0.7)
		var x: float = -384.0
		while x <= 2000.0:
			var is_major: bool = int(round(x / 64.0)) % 4 == 0
			draw_line(Vector2(x, -400.0), Vector2(x, 1300.0), major if is_major else minor, 2.0 if is_major else 1.0)
			x += 64.0
		var y: float = -384.0
		while y <= 1300.0:
			var is_major_y: bool = int(round(y / 64.0)) % 4 == 0
			draw_line(Vector2(-400.0, y), Vector2(2000.0, y), major if is_major_y else minor, 2.0 if is_major_y else 1.0)
			y += 64.0


class WallArt:
	extends Node2D
	var items: Array = []

	func add(xf: Transform2D, rect: Rect2, color: Color) -> void:
		items.append({"xf": xf, "rect": rect, "color": color})

	func _draw() -> void:
		for it: Dictionary in items:
			var xf: Transform2D = it["xf"] as Transform2D
			var r: Rect2 = it["rect"] as Rect2
			var col: Color = it["color"] as Color
			draw_set_transform_matrix(xf)
			draw_rect(r, col, true)
			draw_rect(r, col.darkened(0.35), false, 3.0)
			draw_line(r.position + Vector2(4.0, 4.0), Vector2(r.end.x - 4.0, r.position.y + 4.0), col.lightened(0.25), 2.0)
		draw_set_transform_matrix(Transform2D.IDENTITY)


class PanelArt:
	extends Node2D
	var items: Array = []

	func _init() -> void:
		var m := CanvasItemMaterial.new()
		m.light_mode = CanvasItemMaterial.LIGHT_MODE_UNSHADED
		material = m

	func add(rect: Rect2, color: Color) -> void:
		items.append({"rect": rect, "color": color})

	func _draw() -> void:
		for it: Dictionary in items:
			var r: Rect2 = it["rect"] as Rect2
			var c: Color = it["color"] as Color
			# soft halo frame (still unshaded, dimmer) + bright core
			var halo := Color(c.r * 0.22, c.g * 0.22, c.b * 0.22, 0.85)
			draw_rect(r.grow(10.0), halo, true)
			draw_rect(r, Color(c.r, c.g, c.b, 1.0), true)
			var core := Color(minf(c.r * 0.6 + 0.6, 2.5), minf(c.g * 0.6 + 0.6, 2.5), minf(c.b * 0.6 + 0.6, 2.5), 1.0)
			if r.size.x >= r.size.y:
				draw_rect(Rect2(r.position + Vector2(4.0, r.size.y * 0.5 - 3.0), Vector2(r.size.x - 8.0, 6.0)), core, true)
			else:
				draw_rect(Rect2(r.position + Vector2(r.size.x * 0.5 - 3.0, 4.0), Vector2(6.0, r.size.y - 8.0)), core, true)


class DotArt:
	extends Node2D
	var items: Array = []

	func _init() -> void:
		var m := CanvasItemMaterial.new()
		m.light_mode = CanvasItemMaterial.LIGHT_MODE_UNSHADED
		material = m

	func add(pos: Vector2, color: Color) -> void:
		items.append({"pos": pos, "color": color})

	func _draw() -> void:
		for it: Dictionary in items:
			var p: Vector2 = it["pos"] as Vector2
			var c: Color = it["color"] as Color
			draw_circle(p, 16.0, Color(c.r * 0.3, c.g * 0.3, c.b * 0.3, 0.8))
			draw_circle(p, 8.0, Color(c.r, c.g, c.b, 1.0))
			draw_circle(p, 3.5, Color(c.r + 0.6, c.g + 0.6, c.b + 0.6, 1.0))
