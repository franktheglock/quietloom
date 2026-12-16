class_name OnFootFx
extends Node2D
## World-space overlay for on-foot visuals that the Fx layer does not provide: bullet tracers
## (from Ev "fx_tracer" {from, to, color}), gadget burst rings and room smoke clouds, plus the
## survival layer's surface feedback: the mining beam, crack sparks, pickup float texts and loot
## drop markers. Lives under Game.world at the origin, so its local coordinates are world pixels.
## Pauses with the tree.

const TRACER_LIFE := 0.09
const MAX_TRACERS := 64
const MAX_BURSTS := 24
const FLOAT_LIFE := 1.35
const MAX_FLOATS := 24
const SPARK_LIFE := 0.34
const MAX_SPARKS := 96

var _tracers: Array[Dictionary] = []
var _bursts: Array[Dictionary] = []
var _smoke_vessels: Array = []       # vessels whose rooms may hold smoke (validated every frame)
var _floats: Array[Dictionary] = []  # {pos, text, color, age}
var _sparks: Array[Dictionary] = []  # {pos, vel, color, age}
var _markers: Dictionary = {}        # id -> {pos, color, age}
var _marker_next: int = 1
var _beam_active: bool = false
var _beam_from: Vector2 = Vector2.ZERO
var _beam_to: Vector2 = Vector2.ZERO
var _beam_color: Color = Color(1.0, 0.78, 0.42)
var _beam_progress: float = 0.0
var _time: float = 0.0
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()

func _init() -> void:
	_rng.randomize()

func _ready() -> void:
	z_index = 30
	Ev.on("fx_tracer", _on_fx_tracer)

func _exit_tree() -> void:
	Ev.off("fx_tracer", _on_fx_tracer)

func _on_fx_tracer(data: Dictionary) -> void:
	var from_v: Variant = data.get("from", null)
	var to_v: Variant = data.get("to", null)
	if not (from_v is Vector2) or not (to_v is Vector2):
		return
	var col_v: Variant = data.get("color", Color(1.0, 1.0, 1.0))
	var col: Color = col_v if col_v is Color else Color(1.0, 1.0, 1.0)
	_tracers.append({"from": from_v, "to": to_v, "color": col, "age": 0.0})
	while _tracers.size() > MAX_TRACERS:
		_tracers.remove_at(0)

## Expanding ring + glow used by gadget detonations (`kind`: "frag" | "emp" | "smoke" | "breach").
func add_burst(pos: Vector2, radius: float, color: Color, kind: String = "frag", life: float = 0.36) -> void:
	if not is_inside_tree():
		return
	_bursts.append({"pos": pos, "radius": maxf(radius, 4.0), "color": color, "kind": kind, "age": 0.0, "life": maxf(life, 0.05)})
	while _bursts.size() > MAX_BURSTS:
		_bursts.remove_at(0)
	queue_redraw()

## Registers a vessel whose smoky rooms should be drawn as grey clouds.
func track_smoke(vessel: Vessel) -> void:
	if vessel == null or not is_instance_valid(vessel):
		return
	if not _smoke_vessels.has(vessel):
		_smoke_vessels.append(vessel)

# --- survival / surface feedback ---------------------------------------------------------------

## Rising, fading "+N Name" pickup text at a world position.
func float_text(pos: Vector2, text: String, color: Color = Color(1.0, 0.94, 0.72)) -> void:
	if text == "":
		return
	_floats.append({"pos": pos, "text": text, "color": color, "age": 0.0})
	while _floats.size() > MAX_FLOATS:
		_floats.remove_at(0)
	queue_redraw()

## Small crack sparks around a mined tile.
func spark(pos: Vector2, color: Color, count: int = 4) -> void:
	for _i in count:
		var ang := _rng.randf_range(0.0, TAU)
		var spd := _rng.randf_range(16.0, 52.0)
		_sparks.append({
			"pos": pos + Vector2(_rng.randf_range(-4.0, 4.0), _rng.randf_range(-4.0, 4.0)),
			"vel": Vector2(cos(ang), sin(ang)) * spd,
			"color": color, "age": 0.0,
		})
	while _sparks.size() > MAX_SPARKS:
		_sparks.remove_at(0)
	queue_redraw()

## Mining beam state (call every tick while mining; active = false to hide).
func set_beam(active: bool, from: Vector2 = Vector2.ZERO, to: Vector2 = Vector2.ZERO, color: Color = Color(1.0, 0.78, 0.42), progress: float = 0.0) -> void:
	_beam_active = active
	if active:
		_beam_from = from
		_beam_to = to
		_beam_color = color
		_beam_progress = clampf(progress, 0.0, 1.0)
	queue_redraw()

## Loot drop marker: returns an id to pass to remove_marker().
func add_marker(pos: Vector2, color: Color) -> int:
	var id := _marker_next
	_marker_next += 1
	_markers[id] = {"pos": pos, "color": color, "age": 0.0}
	queue_redraw()
	return id

func remove_marker(id: int) -> void:
	if _markers.has(id):
		_markers.erase(id)
		queue_redraw()

func clear_surface_fx() -> void:
	_beam_active = false
	_sparks.clear()
	_markers.clear()
	queue_redraw()

func _process(delta: float) -> void:
	_time += delta
	var any := false
	if not _tracers.is_empty():
		any = true
		for i in range(_tracers.size() - 1, -1, -1):
			var tr: Dictionary = _tracers[i]
			tr["age"] = float(tr["age"]) + delta
			if float(tr["age"]) >= TRACER_LIFE:
				_tracers.remove_at(i)
	if not _bursts.is_empty():
		any = true
		for i in range(_bursts.size() - 1, -1, -1):
			var b: Dictionary = _bursts[i]
			b["age"] = float(b["age"]) + delta
			if float(b["age"]) >= float(b["life"]):
				_bursts.remove_at(i)
	if not _floats.is_empty():
		any = true
		for i in range(_floats.size() - 1, -1, -1):
			var f: Dictionary = _floats[i]
			f["age"] = float(f["age"]) + delta
			if float(f["age"]) >= FLOAT_LIFE:
				_floats.remove_at(i)
	if not _sparks.is_empty():
		any = true
		for i in range(_sparks.size() - 1, -1, -1):
			var sp: Dictionary = _sparks[i]
			sp["age"] = float(sp["age"]) + delta
			if float(sp["age"]) >= SPARK_LIFE:
				_sparks.remove_at(i)
				continue
			var p: Vector2 = sp["pos"]
			var v: Vector2 = sp["vel"]
			sp["pos"] = p + v * delta
			sp["vel"] = v * (1.0 - 4.0 * delta)
	if not _markers.is_empty():
		any = true
		for k_v: Variant in _markers:
			var m: Dictionary = _markers[k_v]
			m["age"] = float(m["age"]) + delta
	if not _smoke_vessels.is_empty():
		any = true
		var i2 := _smoke_vessels.size() - 1
		while i2 >= 0:
			var vv: Variant = _smoke_vessels[i2]
			if not is_instance_valid(vv) or not (vv is Vessel) or (vv as Vessel).is_queued_for_deletion():
				_smoke_vessels.remove_at(i2)
			i2 -= 1
	if any:
		queue_redraw()

func _draw() -> void:
	_draw_markers()
	if _beam_active:
		_draw_beam()
	_draw_sparks()
	if not _smoke_vessels.is_empty():
		_draw_smoke()
	for b_v: Variant in _bursts:
		_draw_burst(b_v as Dictionary)
	for tr_v: Variant in _tracers:
		var tr: Dictionary = tr_v
		var age := float(tr["age"])
		var fade: float = clampf(1.0 - age / TRACER_LIFE, 0.0, 1.0)
		var col: Color = tr["color"]
		var a: Vector2 = tr["from"]
		var b: Vector2 = tr["to"]
		draw_line(a, b, Color(col.r, col.g, col.b, 0.35 * fade), 2.4, true)
		draw_line(a, b, Color(minf(col.r + 0.2, 1.0), minf(col.g + 0.2, 1.0), minf(col.b + 0.2, 1.0), 0.95 * fade), 0.9, true)
		draw_circle(b, 1.5 * fade + 0.3, Color(col.r, col.g, col.b, 0.8 * fade))
	_draw_floats()

func _draw_markers() -> void:
	if _markers.is_empty():
		return
	for k_v: Variant in _markers:
		var m: Dictionary = _markers[k_v]
		var p: Vector2 = m["pos"]
		var col: Color = m["color"]
		var bob := sin(float(m["age"]) * 4.0 + float(int(k_v)) * 1.7) * 1.2
		var c := p + Vector2(0.0, -5.0 + bob)
		var pulse := 0.65 + 0.35 * sin(float(m["age"]) * 5.0)
		draw_arc(Vector2(p.x, p.y), 7.0, 0.0, TAU, 20, Color(col.r, col.g, col.b, 0.35 * pulse), 1.0, true)
		var r := 3.1
		var diamond_col := Color(col.r, col.g, col.b, 0.92)
		# Rotated square (diamond) via draw_rect: avoids polygon triangulation at world coordinates.
		draw_set_transform(c, PI * 0.25, Vector2.ONE)
		draw_rect(Rect2(-r * 0.72, -r * 0.72, r * 1.44, r * 1.44), diamond_col, true)
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
		draw_circle(c, 1.1, Color(1.0, 1.0, 1.0, 0.85))

func _draw_beam() -> void:
	var col := _beam_color
	var pulse := 0.75 + 0.25 * sin(_time * 34.0)
	var a := _beam_from
	var b := _beam_to
	draw_line(a, b, Color(col.r, col.g, col.b, 0.25 * pulse), 4.2, true)
	draw_line(a, b, Color(col.r, col.g, col.b, 0.75), 1.9, true)
	draw_line(a, b, Color(1.0, 0.97, 0.88, 0.95), 0.75, true)
	draw_circle(b, 2.6, Color(col.r, col.g, col.b, 0.55 * pulse))
	draw_circle(b, 1.2, Color(1.0, 0.98, 0.9, 0.95))
	if _beam_progress > 0.001:
		draw_arc(b, 6.4, -PI * 0.5, -PI * 0.5 + TAU * _beam_progress, 24, Color(col.r, col.g + 0.1, col.b, 0.9), 1.5, true)
	else:
		draw_arc(b, 6.4, 0.0, TAU, 20, Color(col.r, col.g, col.b, 0.18), 0.8, true)

func _draw_sparks() -> void:
	for sp_v: Variant in _sparks:
		var sp: Dictionary = sp_v
		var p: Vector2 = sp["pos"]
		var col: Color = sp["color"]
		var t := clampf(float(sp["age"]) / SPARK_LIFE, 0.0, 1.0)
		var fade := 1.0 - t
		var v: Vector2 = sp["vel"]
		draw_line(p, p - v * 0.03, Color(col.r, col.g, col.b, 0.85 * fade), 1.2, true)
		draw_circle(p, 1.0 * fade + 0.3, Color(1.0, 0.96, 0.85, 0.9 * fade))

func _draw_floats() -> void:
	var font: Font = ThemeDB.fallback_font
	if font == null:
		return
	for f_v: Variant in _floats:
		var f: Dictionary = f_v
		var t := clampf(float(f["age"]) / FLOAT_LIFE, 0.0, 1.0)
		var fade := 1.0 - t * t
		var pos: Vector2 = f["pos"]
		var text := str(f["text"])
		var col: Color = f["color"]
		var sz := 6
		var tw := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, sz).x
		var p := Vector2(pos.x - tw * 0.5, pos.y - 12.0 - 12.0 * t)
		var out_col := Color(0.02, 0.04, 0.05, 0.85 * fade)
		for off: Vector2 in [Vector2(-0.5, 0), Vector2(0.5, 0), Vector2(0, -0.5), Vector2(0, 0.5)]:
			draw_string(font, p + off, text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, sz, out_col)
		draw_string(font, p, text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, sz, Color(col.r, col.g, col.b, fade))

func _draw_burst(b: Dictionary) -> void:
	var pos: Vector2 = b["pos"]
	var radius: float = float(b["radius"])
	var col: Color = b["color"]
	var age: float = float(b["age"])
	var life: float = float(b["life"])
	var t: float = clampf(age / life, 0.0, 1.0)
	var fade: float = 1.0 - t
	var kind := str(b["kind"])
	var ring_r: float = radius * (1.0 - pow(1.0 - t, 2.0))
	if kind == "frag" or kind == "breach":
		draw_circle(pos, radius * 0.42 * fade, Color(1.0, 0.78, 0.42, 0.5 * fade))
		draw_circle(pos, radius * 0.22 * fade, Color(1.0, 0.95, 0.82, 0.7 * fade))
	draw_arc(pos, maxf(ring_r, 0.5), 0.0, TAU, 36, Color(col.r, col.g, col.b, 0.9 * fade), 1.6, true)
	if kind == "emp":
		draw_arc(pos, maxf(ring_r * 0.62, 0.5), 0.0, TAU, 28, Color(0.7, 0.86, 1.0, 0.75 * fade), 1.1, true)
		draw_circle(pos, radius * 0.16 * fade, Color(0.75, 0.9, 1.0, 0.55 * fade))
	elif kind == "smoke":
		draw_circle(pos, maxf(ring_r * 0.7, 1.0), Color(col.r, col.g, col.b, 0.16 * fade))

func _draw_smoke() -> void:
	for vv: Variant in _smoke_vessels:
		if not is_instance_valid(vv) or not (vv is Vessel):
			continue
		var vessel: Vessel = vv as Vessel
		if not is_instance_valid(vessel) or vessel.is_queued_for_deletion():
			continue
		var inter: ShipInterior = vessel.get_interior()
		if inter == null:
			continue
		for rid_v: Variant in inter.rooms:
			var room: Dictionary = inter.rooms[rid_v]
			var smoke := float(room.get("smoke", 0.0))
			if smoke <= 0.0:
				continue
			var center_l: Vector2 = room.get("center", Vector2.ZERO)
			var bounds: Rect2i = room.get("bounds", Rect2i())
			var radius: float = maxf(float(maxi(bounds.size.x, bounds.size.y)) * float(C.ITILE) * 0.62, 10.0)
			var world_c: Vector2 = vessel.to_global(center_l)
			var a: float = clampf(smoke / 1.6, 0.0, 1.0) * 0.30
			draw_circle(world_c, radius, Color(0.56, 0.58, 0.62, a))
			draw_circle(world_c + Vector2(radius * 0.28, -radius * 0.18), radius * 0.62, Color(0.66, 0.68, 0.72, a * 0.85))
			draw_circle(world_c + Vector2(-radius * 0.3, radius * 0.22), radius * 0.55, Color(0.5, 0.52, 0.56, a * 0.8))
