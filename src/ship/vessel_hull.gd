class_name VesselHull
extends Node2D
## Draws every ship part in one _draw() pass (no node per part).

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
	var parts: Dictionary = d.parts
	var damage_tint := Color(0.3, 0.28, 0.28)
	var part_px := float(C.PART)
	for uid_v: Variant in parts:
		var uid: int = int(uid_v)
		var p: Dictionary = parts[uid_v]
		var def_id := str(p.get("def", ""))
		var rot := posmod(int(p.get("rot", 0)), 4)
		var cell: Vector2i = p.get("cell", Vector2i.ZERO)
		var size: Vector2i = DB.part_size(def_id, rot)
		var tex: Texture2D = Art.part_tex(def_id, rot)
		if tex == null:
			continue
		var src: Rect2 = Art.part_rect(def_id, rot)
		var dst := Rect2(float(cell.x) * part_px, float(cell.y) * part_px, float(size.x) * part_px, float(size.y) * part_px)
		var hpmax := vessel.part_hp_max(uid)
		var cur := vessel.part_hp(uid)
		var frac := clampf(cur / hpmax, 0.0, 1.0)
		# Per-part paint (edited in the builder) overrides the ship-level paint when set.
		var part_base := base
		var pp := int(p.get("paint", 0))
		if pp > 0 and Art.has_method("paint_color"):
			var pc2: Variant = Art.call("paint_color", pp)
			if pc2 is Color:
				part_base = pc2
		var tint := part_base.lerp(damage_tint, (1.0 - frac) * 0.85)
		if vessel.is_part_flashing(uid):
			tint = Color(1.0, 1.0, 1.0, 1.0)
		draw_texture_rect_region(tex, dst, src, tint)
