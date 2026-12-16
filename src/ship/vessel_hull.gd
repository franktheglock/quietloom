class_name VesselHull
extends Node2D
## Draws every ship part in one _draw() pass (no node per part).
## Static per-part data (rect, texture, source region) comes from vessel._vis_x / _vis_y / _vis_w /
## _vis_h / _vis_uid and the vessel's cached part textures, so a redraw does no database lookups.

var vessel: Vessel = null

func _init() -> void:
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS

func _draw() -> void:
	if vessel == null or vessel.design == null:
		return
	var d: ShipDesign = vessel.design
	var base := Color.WHITE
	if Art.has_method("paint_color"):
		var pc: Variant = Art.call("paint_color", d.paint)
		if pc is Color:
			base = pc
	var damage_tint := Color(0.3, 0.28, 0.28)
	var cache: Array = vessel._vis_cache
	var n: int = cache.size()
	# 2.5D depth pass (Settings "view_25d"): draw a soft cast shadow and a solid extruded
	# sidewall silhouette beneath the hull so ships and enemies read as thick objects in space
	# instead of flat tiles. Uses the part textures themselves as the silhouette mask.
	var depth_on := true
	if Settings != null:
		var d25: Variant = Settings.get_value("view_25d")
		if d25 != null:
			depth_on = bool(d25)
	if depth_on:
		var sh_off := Vector2(5.5, 7.5)
		var ex_off := Vector2(2.6, 3.6)
		var sh_col := Color(0.008, 0.012, 0.028, 0.34)
		var ex_col := Color(0.028, 0.038, 0.066, 0.94)
		for i in n:
			var e0: Array = cache[i]
			var tex0: Texture2D = e0[1]
			if tex0 == null:
				continue
			var dst0: Rect2 = e0[2]
			draw_texture_rect_region(tex0, Rect2(dst0.position + sh_off, dst0.size), e0[3], sh_col)
		for i in n:
			var e1: Array = cache[i]
			var tex1: Texture2D = e1[1]
			if tex1 == null:
				continue
			var dst1: Rect2 = e1[2]
			draw_texture_rect_region(tex1, Rect2(dst1.position + ex_off, dst1.size), e1[3], ex_col)
	for i in n:
		var e: Array = cache[i]
		var uid: int = e[0]
		var tex: Texture2D = e[1]
		if tex == null:
			continue
		var hpmax := vessel.part_hp_max(uid)
		var cur := vessel.part_hp(uid)
		var frac := clampf(cur / hpmax, 0.0, 1.0)
		# Per-part paint (edited in the builder) overrides the ship-level paint when set.
		var part_base := base
		var pp: int = e[5]
		if pp > 0 and Art.has_method("paint_color"):
			var pc2: Variant = Art.call("paint_color", pp)
			if pc2 is Color:
				part_base = pc2
		var tint := part_base.lerp(damage_tint, (1.0 - frac) * 0.85)
		if vessel.is_part_flashing(uid):
			tint = Color(1.0, 1.0, 1.0, 1.0)
		draw_texture_rect_region(tex, e[2], e[3], tint)
