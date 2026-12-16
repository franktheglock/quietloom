class_name AimOverlay
extends Node2D
## World-space overlay for pause-and-aim: the aim line from the character to the cursor clipped by
## walls, the highlight of what the shot would hit (character / door / wall), dotted move paths
## and numbered markers for the queued actions. Added under Game.world by PauseAim.

const COL_LINE := Color(0.42, 0.92, 0.88, 0.85)
const COL_LINE_DIM := Color(0.42, 0.92, 0.88, 0.35)
const COL_CHAR := Color(1.0, 0.36, 0.32, 0.95)
const COL_DOOR := Color(1.0, 0.72, 0.28, 0.95)
const COL_WALL := Color(0.88, 0.95, 1.0, 0.85)
const COL_PATH := Color(0.42, 0.92, 0.88, 0.72)
const COL_MARKER_BG := Color(0.03, 0.07, 0.09, 0.88)
const COL_MARKER_SHOT := Color(1.0, 0.58, 0.42, 1.0)
const COL_MARKER_MOVE := Color(0.42, 0.92, 0.88, 1.0)

var active: bool = false
var executing: bool = false
var exec_idx: int = 0
var vessel: Vessel = null
var character: Character = null
var preview: Dictionary = {}
var queue: Array = []

var _font: Font = null

func _ready() -> void:
	z_index = 35
	visible = false
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF

func _w(local_pt: Vector2) -> Vector2:
	if vessel != null and is_instance_valid(vessel):
		return to_local(vessel.to_global(local_pt))
	return local_pt

func _draw() -> void:
	if _font == null:
		_font = ThemeDB.fallback_font
	if vessel == null or not is_instance_valid(vessel) or vessel.design == null:
		return
	var draw_aim: bool = active and not preview.is_empty()
	if draw_aim:
		_draw_aim(preview)
	# Queued actions.
	var start_i: int = exec_idx if executing else 0
	if start_i < 0:
		start_i = 0
	for i in range(start_i, queue.size()):
		var act: Dictionary = queue[i]
		var typ := str(act.get("type", ""))
		var marker_v: Variant = act.get("marker", null)
		if not (marker_v is Vector2):
			continue
		var marker_local: Vector2 = marker_v
		if typ == "move":
			_draw_path(act.get("path", PackedVector2Array()), _w(marker_local))
		var mp := _w(marker_local)
		var col := COL_MARKER_SHOT if typ == "shot" else COL_MARKER_MOVE
		if executing and i == exec_idx:
			col = Color(1.0, 1.0, 1.0, 0.95)
		_draw_marker(mp, i + 1, col)
	if character != null and is_instance_valid(character) and character.vessel == vessel:
		var cp := _w(character.interior_pos)
		draw_arc(cp, 5.2, 0.0, TAU, 20, Color(0.42, 0.92, 0.88, 0.35), 0.6, true)

func _draw_aim(p: Dictionary) -> void:
	var from_l: Vector2 = p.get("from_local", Vector2.ZERO)
	var to_l: Vector2 = p.get("to_local", from_l)
	var kind := str(p.get("hit_kind", "none"))
	var a := _w(from_l)
	var b := _w(to_l)
	var col := COL_LINE
	if kind == "character":
		col = COL_CHAR
	elif kind == "door":
		col = COL_DOOR
	elif kind == "wall":
		col = COL_WALL
	# Dashed aim line.
	var d: Vector2 = b - a
	var length: float = d.length()
	if length > 0.01:
		var dir: Vector2 = d / length
		var dashed := Color(col.r, col.g, col.b, col.a * 0.85)
		var s := 0.0
		while s < length:
			var e: float = minf(s + 2.6, length)
			draw_line(a + dir * s, a + dir * e, dashed, 0.55, true)
			s += 4.2
	# Origin tick.
	draw_arc(a, 1.8, 0.0, TAU, 12, Color(col.r, col.g, col.b, 0.8), 0.5, true)
	# Impact highlight.
	match kind:
		"character":
			var tx_v: Variant = p.get("target", null)
			var tpos: Vector2 = b
			var tr: float = 4.6
			if is_instance_valid(tx_v) and tx_v is Character and (tx_v as Character).vessel == vessel:
				tpos = _w((tx_v as Character).interior_pos)
				tr = 6.4
			draw_arc(tpos, tr, 0.0, TAU, 24, Color(col.r, col.g, col.b, 0.95), 0.7, true)
			draw_line(tpos + Vector2(-tr - 1.6, 0.0), tpos + Vector2(-tr + 1.6, 0.0), col, 0.7, true)
			draw_line(tpos + Vector2(tr - 1.6, 0.0), tpos + Vector2(tr + 1.6, 0.0), col, 0.7, true)
			draw_line(tpos + Vector2(0.0, -tr - 1.6), tpos + Vector2(0.0, -tr + 1.6), col, 0.7, true)
			draw_line(tpos + Vector2(0.0, tr - 1.6), tpos + Vector2(0.0, tr + 1.6), col, 0.7, true)
			draw_circle(tpos, 1.1, col)
		"door":
			draw_arc(b, 3.6, 0.0, TAU, 20, col, 0.8, true)
			draw_line(b + Vector2(-2.4, -2.4), b + Vector2(2.4, 2.4), col, 0.7, true)
			draw_line(b + Vector2(-2.4, 2.4), b + Vector2(2.4, -2.4), col, 0.7, true)
		"wall":
			draw_line(b + Vector2(-2.2, -2.2), b + Vector2(2.2, 2.2), col, 0.8, true)
			draw_line(b + Vector2(-2.2, 2.2), b + Vector2(2.2, -2.2), col, 0.8, true)
		_:
			draw_circle(b, 1.3, Color(col.r, col.g, col.b, 0.8))

func _draw_path(path_v: Variant, marker: Vector2) -> void:
	if not (path_v is PackedVector2Array):
		return
	var path: PackedVector2Array = path_v
	if path.is_empty():
		return
	var pts: Array[Vector2] = []
	if character != null and is_instance_valid(character) and character.vessel == vessel:
		pts.append(_w(character.interior_pos))
	else:
		pts.append(_w(path[0]))
	for i in range(1, path.size()):
		pts.append(_w(path[i]))
	# Dotted polyline.
	for i in range(pts.size() - 1):
		var a: Vector2 = pts[i]
		var b: Vector2 = pts[i + 1]
		var d: Vector2 = b - a
		var length: float = d.length()
		if length < 0.05:
			continue
		var dir: Vector2 = d / length
		var s := 0.0
		while s < length:
			var p: Vector2 = a + dir * s
			draw_circle(p, 0.62, COL_PATH)
			s += 3.1
	draw_circle(marker, 1.0, COL_PATH)

func _draw_marker(pos: Vector2, number: int, col: Color) -> void:
	draw_circle(pos, 4.4, COL_MARKER_BG)
	draw_arc(pos, 4.4, 0.0, TAU, 20, col, 0.75, true)
	if _font != null:
		var txt := str(number)
		var ts: Vector2 = _font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 7)
		draw_string(_font, pos + Vector2(-ts.x * 0.5, ts.y * 0.34), txt, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 7, col)
