class_name ShipSilhouette
extends RefCounted
## Nimbatus-style merged hull silhouette helper.
## Builds a cached white-on-transparent mask texture for a ShipDesign by combining the alpha
## shapes of every placed part sprite and dilating the union a few pixels. VesselHull uses it for
## the bold ink contour, soft cast shadow and extruded 2.5D sidewall; the builder uses the same
## mask to show the design as one chunky object on the blueprint grid.

const PAD := 6
const DILATE := 3

## Returns {"tex": ImageTexture, "rect": Rect2} in the vessel/builder's local pixel coordinates
## (parts are drawn at cell * C.PART). Empty dictionary when the design or atlas is unavailable.
static func build(design: ShipDesign) -> Dictionary:
	if design == null or design.parts.is_empty():
		return {}
	var data: PackedByteArray = Art.parts_data()
	var aw: int = Art.parts_data_width()
	if data.is_empty() or aw <= 0:
		return {}
	var bounds: Rect2i = design.bounds()
	if bounds.size.x <= 0 or bounds.size.y <= 0:
		return {}
	# Huge stress-test / megabuild designs skip the per-pixel mask pass to keep editor opening
	# and live rebuilds snappy; they still draw normally with their individual part outlines.
	if design.parts.size() > 600 or (bounds.size.x * bounds.size.y) > 1200:
		return {}
	var part_px: int = C.PART
	var w: int = bounds.size.x * part_px + PAD * 2
	var h: int = bounds.size.y * part_px + PAD * 2
	var ah: int = data.size() / 4 / aw
	# --- 1) union of the opaque pixels of every part sprite ---
	var mask := PackedByteArray()
	mask.resize(w * h)
	for uid_v: Variant in design.parts:
		var p: Dictionary = design.parts[uid_v]
		var def_id := str(p.get("def", ""))
		if not DB.parts.has(def_id):
			continue
		var rot := posmod(int(p.get("rot", 0)), 4)
		var cell: Vector2i = p.get("cell", Vector2i.ZERO)
		var sz: Vector2i = DB.part_size(def_id, rot)
		var rect: Rect2 = Art.part_rect(def_id, rot)
		var rx := int(floor(rect.position.x))
		var ry := int(floor(rect.position.y))
		var dw := sz.x * part_px
		var dh := sz.y * part_px
		var dx0 := (cell.x - bounds.position.x) * part_px + PAD
		var dy0 := (cell.y - bounds.position.y) * part_px + PAD
		for yy in dh:
			var sy := ry + yy
			if sy < 0 or sy >= ah:
				continue
			var dst_row := (dy0 + yy) * w + dx0
			var src_row := sy * aw + rx
			for xx in dw:
				var sx := src_row + xx
				if data[sx * 4 + 3] > 96:
					mask[dst_row + xx] = 1
	# --- 2) separable dilation by DILATE pixels (reads as a thick ink contour) ---
	var radius := DILATE
	var tmp := PackedByteArray()
	tmp.resize(w * h)
	for y in h:
		var row := y * w
		var cnt := 0
		for k in range(radius + 1):
			if mask[row + k] != 0:
				cnt += 1
		for x in w:
			if cnt > 0:
				tmp[row + x] = 1
			var rem := x - radius
			if rem >= 0 and mask[row + rem] != 0:
				cnt -= 1
			var add := x + radius + 1
			if add < w and mask[row + add] != 0:
				cnt += 1
	var out := PackedByteArray()
	out.resize(w * h)
	for x in w:
		var cnt2 := 0
		for k2 in range(radius + 1):
			if tmp[k2 * w + x] != 0:
				cnt2 += 1
		for y2 in h:
			if cnt2 > 0:
				out[y2 * w + x] = 1
			var rem2 := y2 - radius
			if rem2 >= 0 and tmp[rem2 * w + x] != 0:
				cnt2 -= 1
			var add2 := y2 + radius + 1
			if add2 < h and tmp[add2 * w + x] != 0:
				cnt2 += 1
	# --- 3) pack into an RGBA8 image / texture ---
	var bytes := PackedByteArray()
	bytes.resize(w * h * 4)
	for i in w * h:
		if out[i] != 0:
			var j := i * 4
			bytes[j] = 255
			bytes[j + 1] = 255
			bytes[j + 2] = 255
			bytes[j + 3] = 255
	var img := Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, bytes)
	var tex := ImageTexture.create_from_image(img)
	return {
		"tex": tex,
		"rect": Rect2(Vector2(bounds.position * part_px) - Vector2(PAD, PAD), Vector2(w, h)),
	}
