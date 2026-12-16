class_name VesselGlow
extends Node2D
## Additive emissive pass over the hull (one _draw() pass, skips parts without emissive art).
## Iterates only the parts that actually have an emissive map (vessel._vis_emissive).

var vessel: Vessel = null

func _init() -> void:
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS

func _draw() -> void:
	if vessel == null or vessel.design == null:
		return
	var cache: Array = vessel._vis_cache
	var list: PackedInt32Array = vessel._vis_emissive
	var n: int = list.size()
	for k in n:
		var e: Array = cache[list[k]]
		var uid: int = e[0]
		var etex: Texture2D = e[4]
		if etex == null:
			continue
		var hpmax := vessel.part_hp_max(uid)
		var frac := clampf(vessel.part_hp(uid) / hpmax, 0.0, 1.0)
		var alpha := 0.35 + 0.65 * frac
		var tint := Color(1.0, 1.0, 1.0, alpha)
		if vessel.is_part_flashing(uid):
			tint = Color(1.0, 1.0, 1.0, 1.0)
		draw_texture_rect_region(etex, e[2], e[3], tint)
