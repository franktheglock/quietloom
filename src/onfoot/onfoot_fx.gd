class_name OnFootFx
extends Node2D
## World-space overlay for on-foot visuals that the Fx layer does not provide: bullet tracers
## (from Ev "fx_tracer" {from, to, color}), gadget burst rings and room smoke clouds. Lives under
## Game.world at the origin, so its local coordinates are world pixels. Pauses with the tree.

const TRACER_LIFE := 0.09
const MAX_TRACERS := 64
const MAX_BURSTS := 24

var _tracers: Array[Dictionary] = []
var _bursts: Array[Dictionary] = []
var _smoke_vessels: Array = []       # vessels whose rooms may hold smoke (validated every frame)
var _time: float = 0.0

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
