class_name VesselGlow
extends Node2D
## Additive emissive pass over the hull (one _draw() pass, skips parts without emissive art).

var vessel: Vessel = null

func _init() -> void:
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS

func _draw() -> void:
	if vessel == null or vessel.design == null:
		return
	var d: ShipDesign = vessel.design
	var parts: Dictionary = d.parts
	var part_px := float(C.PART)
	for uid_v: Variant in parts:
		var uid: int = int(uid_v)
		var p: Dictionary = parts[uid_v]
		var def_id := str(p.get("def", ""))
		var rot := posmod(int(p.get("rot", 0)), 4)
		var etex: Texture2D = Art.part_emissive(def_id, rot)
		if etex == null:
			continue
		var cell: Vector2i = p.get("cell", Vector2i.ZERO)
		var size: Vector2i = DB.part_size(def_id, rot)
		var src: Rect2 = Art.part_rect(def_id, rot)
		var dst := Rect2(float(cell.x) * part_px, float(cell.y) * part_px, float(size.x) * part_px, float(size.y) * part_px)
		var hpmax := vessel.part_hp_max(uid)
		var frac := clampf(vessel.part_hp(uid) / hpmax, 0.0, 1.0)
		var alpha := 0.35 + 0.65 * frac
		var tint := Color(1.0, 1.0, 1.0, alpha)
		if vessel.is_part_flashing(uid):
			tint = Color(1.0, 1.0, 1.0, 1.0)
		draw_texture_rect_region(etex, dst, src, tint)
