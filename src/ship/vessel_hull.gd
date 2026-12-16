class_name VesselHull
extends Node2D
## Draws every ship part in one _draw() pass (no node per part).
## Static per-part data (rect, texture, source region) comes from vessel._vis_x / _vis_y / _vis_w /
## _vis_h / _vis_uid and the vessel's cached part textures, so a redraw does no database lookups.
##
## Presentation follows Nimbatus: the whole vessel is backed by one merged ink silhouette
## (ShipSilhouette) so modules read as a single chunky machine with a bold dark contour.
## With Settings.view_25d enabled the silhouette also casts a soft world-space shadow and a solid
## extruded sidewall (3 depth slices), making ships/stations read as thick 2.5D objects.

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
	var depth_on := true
	if Settings != null:
		var d25: Variant = Settings.get_value("view_25d")
		if d25 != null:
			depth_on = bool(d25)
	# --- Nimbatus-style merged-hull backing pass -------------------------------------------
	var sil_tex: Texture2D = vessel._sil_tex
	var sil_rect: Rect2 = vessel._sil_rect
	if sil_tex != null:
		# Offsets are counter-rotated so the light/shadow direction stays fixed in world space
		# even as the ship spins (proper 2.5D presentation, not a shadow glued to the hull).
		var rot_back := 0.0
		if vessel.is_inside_tree():
			rot_back = -vessel.global_rotation
		if depth_on:
			var sh := Vector2(10.0, 13.0).rotated(rot_back)
			draw_texture_rect(sil_tex, Rect2(sil_rect.position + sh, sil_rect.size), false, Color(0.006, 0.010, 0.024, 0.34))
			draw_texture_rect(sil_tex, Rect2(sil_rect.position + sh * 0.45, sil_rect.size), false, Color(0.006, 0.010, 0.024, 0.22))
			var ex := Vector2(3.6, 4.8).rotated(rot_back)
			draw_texture_rect(sil_tex, Rect2(sil_rect.position + ex, sil_rect.size), false, Color(0.022, 0.030, 0.050, 0.97))
			draw_texture_rect(sil_tex, Rect2(sil_rect.position + ex * 0.64, sil_rect.size), false, Color(0.052, 0.068, 0.100, 0.97))
			draw_texture_rect(sil_tex, Rect2(sil_rect.position + ex * 0.30, sil_rect.size), false, Color(0.085, 0.105, 0.150, 0.97))
		# Bold ink contour around the whole merged hull (always on; it is part of the art style).
		draw_texture_rect(sil_tex, sil_rect, false, Color(0.018, 0.022, 0.040, 0.98))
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
