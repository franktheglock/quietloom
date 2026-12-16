class_name VesselPlumes
extends Node2D
## Engine plumes drawn behind the hull for firing thrusters, scaled by thrust level.

var vessel: Vessel = null

func _init() -> void:
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS

func _draw() -> void:
	if vessel == null or vessel.design == null:
		return
	var has_tex: bool = Art.has("fx_plume")
	var plume_tex: Texture2D = null
	if has_tex:
		plume_tex = Art.tex("fx_plume")
		if plume_tex == null:
			has_tex = false
	var thrusters: Array[Dictionary] = vessel._thrusters
	for i in thrusters.size():
		var e: Dictionary = thrusters[i]
		var uid: int = int(e["uid"])
		var lvl := float(vessel._thrust_levels.get(uid, 0.0))
		if lvl <= 0.01:
			continue
		var pos: Vector2 = e["pos"]
		var dir: Vector2 = e["dir"]
		var back := -dir
		var s := minf(lvl, 1.6)
		if has_tex:
			var length := 14.0 + 34.0 * s
			var height := 12.0 + 14.0 * s
			draw_set_transform(pos, back.angle(), Vector2.ONE)
			draw_texture_rect(plume_tex, Rect2(0.0, -height * 0.5, length, height), false, Color(1.0, 1.0, 1.0, 0.85))
			draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
		else:
			var perp := Vector2(-back.y, back.x)
			var length2 := 8.0 + 26.0 * s
			var wid := 3.5 + 4.5 * s
			var base := pos + back * 10.0
			var tri := PackedVector2Array([base + perp * wid, base - perp * wid, base + back * length2])
			draw_colored_polygon(tri, Color(1.0, 0.55, 0.22, 0.78))
			var tri2 := PackedVector2Array([base + perp * (wid * 0.5), base - perp * (wid * 0.5), base + back * (length2 * 0.6)])
			draw_colored_polygon(tri2, Color(1.0, 0.9, 0.65, 0.85))
