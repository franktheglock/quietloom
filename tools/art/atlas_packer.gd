class_name AtlasPacker
extends RefCounted
## Deterministic shelf packer for keyed PixelCanvas sprites.
## Produces RGBA8 albedo, normal and emissive atlas buffers with `padding` px of edge-extruded
## padding on every side of every sprite. Sprites never overlap (including their padding).

## items: Array of {key: String, canvas: PixelCanvas}. Sorted by height/width/key, so the layout
## only depends on the input set, never on dictionary iteration order.
## Returns {ok, size: Vector2i, rects: {key: [x, y, w, h]}, albedo, normal, emissive}.
static func pack(items: Array, padding: int, max_width: int, height_cap: int = 4096, strength: float = ArtStyle.NORMAL_STRENGTH) -> Dictionary:
	var n: int = items.size()
	var pad2: int = padding * 2
	var order: Array = []
	order.resize(n)
	for i in n:
		order[i] = i
	order.sort_custom(func(a: int, b: int) -> bool:
		var ca: PixelCanvas = items[a]["canvas"]
		var cb: PixelCanvas = items[b]["canvas"]
		if ca.h != cb.h:
			return ca.h > cb.h
		if ca.w != cb.w:
			return ca.w > cb.w
		return str(items[a]["key"]) < str(items[b]["key"]))
	var place: Array = []
	place.resize(n)
	var cx: int = 0
	var cy: int = 0
	var row_h: int = 0
	var used_w: int = 0
	for idx: int in order:
		var cv: PixelCanvas = items[idx]["canvas"]
		var cw: int = cv.w + pad2
		var chh: int = cv.h + pad2
		if cx + cw > max_width and cx > 0:
			cx = 0
			cy += row_h
			row_h = 0
		place[idx] = Vector2i(cx + padding, cy + padding)
		cx += cw
		used_w = maxi(used_w, cx)
		row_h = maxi(row_h, chh)
	var total_h: int = cy + row_h
	if total_h > height_cap or used_w > max_width:
		return {"ok": false, "size": Vector2i(used_w, total_h), "rects": {}}
	var aw: int = _pow2(used_w)
	aw = mini(aw, max_width)
	var ah: int = _pow2(total_h)
	var alb := PackedByteArray()
	alb.resize(aw * ah * 4)
	alb.fill(0)
	var nrm := PackedByteArray()
	nrm.resize(aw * ah * 4)
	# Default normal for untouched pixels: flat (0.5, 0.5, 1.0).
	for i in range(0, nrm.size(), 4):
		nrm[i] = 128
		nrm[i + 1] = 128
		nrm[i + 2] = 255
		nrm[i + 3] = 255
	var emi := PackedByteArray()
	emi.resize(aw * ah * 4)
	emi.fill(0)
	var rects: Dictionary = {}
	for i in n:
		var cv: PixelCanvas = items[i]["canvas"]
		var pos: Vector2i = place[i]
		rects[str(items[i]["key"])] = [pos.x, pos.y, cv.w, cv.h]
		var nb: PackedByteArray = cv.normal_bytes(strength)
		var cw2: int = cv.w
		for yy in range(-padding, cv.h + padding):
			var sy: int = clampi(yy, 0, cv.h - 1)
			var dy: int = pos.y + yy
			for xx in range(-padding, cv.w + padding):
				var sx: int = clampi(xx, 0, cw2 - 1)
				var si: int = (sy * cw2 + sx) * 4
				var di: int = (dy * aw + pos.x + xx) * 4
				alb[di] = cv.albedo[si]
				alb[di + 1] = cv.albedo[si + 1]
				alb[di + 2] = cv.albedo[si + 2]
				alb[di + 3] = cv.albedo[si + 3]
				nrm[di] = nb[si]
				nrm[di + 1] = nb[si + 1]
				nrm[di + 2] = nb[si + 2]
				nrm[di + 3] = nb[si + 3]
				emi[di] = cv.emissive[si]
				emi[di + 1] = cv.emissive[si + 1]
				emi[di + 2] = cv.emissive[si + 2]
				emi[di + 3] = cv.emissive[si + 3]
	return {"ok": true, "size": Vector2i(aw, ah), "rects": rects, "albedo": alb, "normal": nrm, "emissive": emi}

static func _pow2(v: int) -> int:
	var p: int = 16
	while p < v:
		p *= 2
	return p
