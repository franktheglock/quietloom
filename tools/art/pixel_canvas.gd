class_name PixelCanvas
extends RefCounted
## A tiny CPU pixel canvas: RGBA8 albedo + RGBA8 emissive + a float height field.
## All procedural art is drawn on one of these (in rot-0 orientation), rotated in 90 degree
## steps as chunky pixel art, and has its tangent-space normal map derived from the height field
## with a Sobel filter (flat areas produce exactly (0.5, 0.5, 1.0)).

var w: int = 0
var h: int = 0
var albedo: PackedByteArray
var emissive: PackedByteArray
var height: PackedFloat32Array

func _init(width: int = 0, height_px: int = 0) -> void:
	w = width
	h = height_px
	albedo.resize(w * h * 4)
	albedo.fill(0)
	emissive.resize(w * h * 4)
	emissive.fill(0)
	height.resize(w * h)
	height.fill(0.5)

static func _b(v: float) -> int:
	if v <= 0.0:
		return 0
	if v >= 1.0:
		return 255
	return int(round(v * 255.0))

static func _encode_emissive(col: Color) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(4)
	out[0] = _b(col.r)
	out[1] = _b(col.g)
	out[2] = _b(col.b)
	out[3] = 255
	return out

# ------------------------------------------------------------------ pixel ops

func px(x: int, y: int, col: Color, hgt: float = -1.0) -> void:
	if x < 0 or y < 0 or x >= w or y >= h:
		return
	var i: int = (y * w + x) * 4
	albedo[i] = _b(col.r)
	albedo[i + 1] = _b(col.g)
	albedo[i + 2] = _b(col.b)
	albedo[i + 3] = 255
	if hgt >= 0.0:
		height[y * w + x] = hgt

func erase_px(x: int, y: int) -> void:
	if x < 0 or y < 0 or x >= w or y >= h:
		return
	var i: int = (y * w + x) * 4
	albedo[i] = 0
	albedo[i + 1] = 0
	albedo[i + 2] = 0
	albedo[i + 3] = 0
	emissive[i] = 0
	emissive[i + 1] = 0
	emissive[i + 2] = 0
	emissive[i + 3] = 0
	height[y * w + x] = 0.5

func fill(x: int, y: int, rw: int, rh: int, col: Color, hgt: float = -1.0) -> void:
	var x0: int = maxi(x, 0)
	var y0: int = maxi(y, 0)
	var x1: int = mini(x + rw, w)
	var y1: int = mini(y + rh, h)
	var r: int = _b(col.r)
	var g: int = _b(col.g)
	var b: int = _b(col.b)
	for yy in range(y0, y1):
		var row: int = yy * w
		for xx in range(x0, x1):
			var i: int = (row + xx) * 4
			albedo[i] = r
			albedo[i + 1] = g
			albedo[i + 2] = b
			albedo[i + 3] = 255
			if hgt >= 0.0:
				height[row + xx] = hgt

func erase_rect(x: int, y: int, rw: int, rh: int) -> void:
	for yy in range(maxi(y, 0), mini(y + rh, h)):
		for xx in range(maxi(x, 0), mini(x + rw, w)):
			erase_px(xx, yy)

func outline(x: int, y: int, rw: int, rh: int, col: Color, hgt: float = -1.0) -> void:
	fill(x, y, rw, 1, col, hgt)
	fill(x, y + rh - 1, rw, 1, col, hgt)
	fill(x, y, 1, rh, col, hgt)
	fill(x + rw - 1, y, 1, rh, col, hgt)

## Horizontal / vertical 1px gradation between two colours inside a rect.
func hgrad(x: int, y: int, rw: int, rh: int, left: Color, right: Color, hgt: float = -1.0) -> void:
	for xx in range(maxi(x, 0), mini(x + rw, w)):
		var t: float = float(xx - x) / float(maxi(rw - 1, 1))
		var col := ArtStyle.mixc(left, right, t)
		fill(xx, y, 1, rh, col, hgt)

func line(x0: int, y0: int, x1: int, y1: int, col: Color, thick: int = 1, hgt: float = -1.0) -> void:
	var dx: int = absi(x1 - x0)
	var sx: int = 1 if x0 < x1 else -1
	var dy: int = -absi(y1 - y0)
	var sy: int = 1 if y0 < y1 else -1
	var err: int = dx + dy
	var o: int = thick / 2
	while true:
		fill(x0 - o, y0 - o, thick, thick, col, hgt)
		if x0 == x1 and y0 == y1:
			break
		var e2: int = 2 * err
		if e2 >= dy:
			err += dy
			x0 += sx
		if e2 <= dx:
			err += dx
			y0 += sy

func rect_line(x0: int, y0: int, x1: int, y1: int, col: Color, thick: int = 1, hgt: float = -1.0) -> void:
	line(x0, y0, x1, y0, col, thick, hgt)
	line(x1, y0, x1, y1, col, thick, hgt)
	line(x1, y1, x0, y1, col, thick, hgt)
	line(x0, y1, x0, y0, col, thick, hgt)

## Filled ellipse centred on (cx, cy) with radii rx, ry (pixel radii, inclusive).
func ellipse(cx: float, cy: float, rx: float, ry: float, col: Color, hgt: float = -1.0) -> void:
	var xa: int = int(floor(cx - rx))
	var xb: int = int(ceil(cx + rx))
	var ya: int = int(floor(cy - ry))
	var yb: int = int(ceil(cy + ry))
	for yy in range(ya, yb + 1):
		for xx in range(xa, xb + 1):
			var fx: float = (float(xx) - cx) / maxf(rx, 0.001)
			var fy: float = (float(yy) - cy) / maxf(ry, 0.001)
			if fx * fx + fy * fy <= 1.0:
				px(xx, yy, col, hgt)

func disc(cx: float, cy: float, r: float, col: Color, hgt: float = -1.0) -> void:
	ellipse(cx, cy, r, r, col, hgt)

## Elliptical ring: pixels with r_in <= normalised distance <= 1.0.
func ring(cx: float, cy: float, rx: float, ry: float, thick: float, col: Color, hgt: float = -1.0) -> void:
	var xa: int = int(floor(cx - rx))
	var xb: int = int(ceil(cx + rx))
	var ya: int = int(floor(cy - ry))
	var yb: int = int(ceil(cy + ry))
	for yy in range(ya, yb + 1):
		for xx in range(xa, xb + 1):
			var fx: float = (float(xx) - cx) / maxf(rx, 0.001)
			var fy: float = (float(yy) - cy) / maxf(ry, 0.001)
			var d: float = sqrt(fx * fx + fy * fy)
			if d <= 1.0 and d >= 1.0 - thick / maxf(rx, ry):
				px(xx, yy, col, hgt)

## Draw an arbitrary filled polygon (pixel centres inside) with an optional 1px outline colour.
func poly(points: PackedVector2Array, col: Color, hgt: float = -1.0) -> void:
	if points.size() < 3:
		return
	var minx: int = 100000
	var maxx: int = -100000
	var miny: int = 100000
	var maxy: int = -100000
	for p: Vector2 in points:
		minx = mini(minx, int(floor(p.x)))
		maxx = maxi(maxx, int(ceil(p.x)))
		miny = mini(miny, int(floor(p.y)))
		maxy = maxi(maxy, int(ceil(p.y)))
	for yy in range(maxi(miny, 0), mini(maxy, h - 1) + 1):
		for xx in range(maxi(minx, 0), mini(maxx, w - 1) + 1):
			if _point_in_poly(float(xx) + 0.5, float(yy) + 0.5, points):
				px(xx, yy, col, hgt)

func _point_in_poly(px_: float, py_: float, pts: PackedVector2Array) -> bool:
	var inside: bool = false
	var n: int = pts.size()
	var j: int = n - 1
	for i in n:
		var pi: Vector2 = pts[i]
		var pj: Vector2 = pts[j]
		if ((pi.y > py_) != (pj.y > py_)) and (px_ < (pj.x - pi.x) * (py_ - pi.y) / (pj.y - pi.y) + pi.x):
			inside = not inside
		j = i
	return inside

# ------------------------------------------------------------------ emissive ops

func glow_px(x: int, y: int, col: Color) -> void:
	if x < 0 or y < 0 or x >= w or y >= h:
		return
	var i: int = (y * w + x) * 4
	emissive[i] = _b(col.r)
	emissive[i + 1] = _b(col.g)
	emissive[i + 2] = _b(col.b)
	emissive[i + 3] = 255

func glow_fill(x: int, y: int, rw: int, rh: int, col: Color) -> void:
	for yy in range(maxi(y, 0), mini(y + rh, h)):
		for xx in range(maxi(x, 0), mini(x + rw, w)):
			glow_px(xx, yy, col)

func glow_ellipse(cx: float, cy: float, rx: float, ry: float, col: Color) -> void:
	var xa: int = int(floor(cx - rx))
	var xb: int = int(ceil(cx + rx))
	var ya: int = int(floor(cy - ry))
	var yb: int = int(ceil(cy + ry))
	for yy in range(ya, yb + 1):
		for xx in range(xa, xb + 1):
			var fx: float = (float(xx) - cx) / maxf(rx, 0.001)
			var fy: float = (float(yy) - cy) / maxf(ry, 0.001)
			if fx * fx + fy * fy <= 1.0:
				glow_px(xx, yy, col)

func glow_disc(cx: float, cy: float, r: float, col: Color) -> void:
	glow_ellipse(cx, cy, r, r, col)

func glow_ring(cx: float, cy: float, rx: float, ry: float, thick: float, col: Color) -> void:
	var xa: int = int(floor(cx - rx))
	var xb: int = int(ceil(cx + rx))
	var ya: int = int(floor(cy - ry))
	var yb: int = int(ceil(cy + ry))
	for yy in range(ya, yb + 1):
		for xx in range(xa, xb + 1):
			var fx: float = (float(xx) - cx) / maxf(rx, 0.001)
			var fy: float = (float(yy) - cy) / maxf(ry, 0.001)
			var d: float = sqrt(fx * fx + fy * fy)
			if d <= 1.0 and d >= 1.0 - thick / maxf(rx, ry):
				glow_px(xx, yy, col)

func no_glow_px(x: int, y: int) -> void:
	if x < 0 or y < 0 or x >= w or y >= h:
		return
	var i: int = (y * w + x) * 4
	emissive[i] = 0
	emissive[i + 1] = 0
	emissive[i + 2] = 0
	emissive[i + 3] = 0

func no_glow_fill(x: int, y: int, rw: int, rh: int) -> void:
	for yy in range(maxi(y, 0), mini(y + rh, h)):
		for xx in range(maxi(x, 0), mini(x + rw, w)):
			no_glow_px(xx, yy)

func no_glow_disc(cx: float, cy: float, r: float) -> void:
	var xa: int = int(floor(cx - r))
	var xb: int = int(ceil(cx + r))
	var ya: int = int(floor(cy - r))
	var yb: int = int(ceil(cy + r))
	for yy in range(ya, yb + 1):
		for xx in range(xa, xb + 1):
			var fx: float = float(xx) - cx
			var fy: float = float(yy) - cy
			if fx * fx + fy * fy <= r * r:
				no_glow_px(xx, yy)

func glow_line(x0: int, y0: int, x1: int, y1: int, col: Color, thick: int = 1) -> void:
	var dx: int = absi(x1 - x0)
	var sx: int = 1 if x0 < x1 else -1
	var dy: int = -absi(y1 - y0)
	var sy: int = 1 if y0 < y1 else -1
	var err: int = dx + dy
	var o: int = thick / 2
	while true:
		glow_fill(x0 - o, y0 - o, thick, thick, col)
		if x0 == x1 and y0 == y1:
			break
		var e2: int = 2 * err
		if e2 >= dy:
			err += dy
			x0 += sx
		if e2 <= dx:
			err += dx
			y0 += sy

## Bright concentric blob: fills core/mid/edge ramps of an emissive glow. Also brightens albedo
## so the unlit sprite still reads well. Heights are left untouched unless hgt >= 0.
func hot_disc(cx: float, cy: float, r: float, ramp: Array, hgt: float = -1.0) -> void:
	disc(cx, cy, r, ramp[2], hgt)
	disc(cx, cy, r * 0.68, ramp[1], hgt)
	disc(cx, cy, r * 0.38, ramp[0], hgt)
	glow_disc(cx, cy, r, ramp[2])
	glow_disc(cx, cy, r * 0.7, ramp[1])
	glow_disc(cx, cy, r * 0.42, ramp[0])

func hot_ellipse(cx: float, cy: float, rx: float, ry: float, ramp: Array, hgt: float = -1.0) -> void:
	ellipse(cx, cy, rx, ry, ramp[2], hgt)
	ellipse(cx, cy, rx * 0.68, ry * 0.68, ramp[1], hgt)
	ellipse(cx, cy, rx * 0.4, ry * 0.4, ramp[0], hgt)
	glow_ellipse(cx, cy, rx, ry, ramp[2])
	glow_ellipse(cx, cy, rx * 0.7, ry * 0.7, ramp[1])
	glow_ellipse(cx, cy, rx * 0.42, ry * 0.42, ramp[0])

## A tiny glowing lens / indicator light (2x2 or 3x3) with rim.
func hot_px(x: int, y: int, col: Color, hgt: float = -1.0) -> void:
	px(x, y, col, hgt)
	glow_px(x, y, col)

# ------------------------------------------------------------------ transforms & outputs

func rotated_cw() -> PixelCanvas:
	var out := PixelCanvas.new(h, w)
	for y in h:
		for x in w:
			var nx: int = h - 1 - y
			var ny: int = x
			var si: int = (y * w + x) * 4
			var di: int = (ny * out.w + nx) * 4
			out.albedo[di] = albedo[si]
			out.albedo[di + 1] = albedo[si + 1]
			out.albedo[di + 2] = albedo[si + 2]
			out.albedo[di + 3] = albedo[si + 3]
			out.emissive[di] = emissive[si]
			out.emissive[di + 1] = emissive[si + 1]
			out.emissive[di + 2] = emissive[si + 2]
			out.emissive[di + 3] = emissive[si + 3]
			out.height[ny * out.w + nx] = height[y * w + x]
	return out

func has_emissive() -> bool:
	for i in range(3, emissive.size(), 4):
		if emissive[i] > 0:
			return true
	return false

## Tangent-space normal map bytes (RGBA8): x right, y down, z out, encoded n * 0.5 + 0.5.
func normal_bytes(strength: float = ArtStyle.NORMAL_STRENGTH) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(w * h * 4)
	var flat_r: int = 128
	var flat_g: int = 128
	for y in h:
		var ym: int = maxi(y - 1, 0)
		var yp: int = mini(y + 1, h - 1)
		for x in w:
			var xm: int = maxi(x - 1, 0)
			var xp: int = mini(x + 1, w - 1)
			var h00: float = height[ym * w + xm]
			var h10: float = height[ym * w + x]
			var h20: float = height[ym * w + xp]
			var h01: float = height[y * w + xm]
			var h21: float = height[y * w + xp]
			var h02: float = height[yp * w + xm]
			var h12: float = height[yp * w + x]
			var h22: float = height[yp * w + xp]
			var gx: float = ((h20 + 2.0 * h21 + h22) - (h00 + 2.0 * h01 + h02)) * 0.125
			var gy: float = ((h02 + 2.0 * h12 + h22) - (h00 + 2.0 * h10 + h20)) * 0.125
			var o: int = (y * w + x) * 4
			if absf(gx) < 0.00001 and absf(gy) < 0.00001:
				out[o] = flat_r
				out[o + 1] = flat_g
				out[o + 2] = 255
				out[o + 3] = 255
			else:
				var nx: float = -gx * strength
				var ny: float = -gy * strength
				var inv_len: float = 1.0 / sqrt(nx * nx + ny * ny + 1.0)
				nx *= inv_len
				ny *= inv_len
				var nz: float = inv_len
				out[o] = _b(nx * 0.5 + 0.5)
				out[o + 1] = _b(ny * 0.5 + 0.5)
				out[o + 2] = _b(nz * 0.5 + 0.5)
				out[o + 3] = 255
	return out

## Returns a copy with a solid `col` outline placed on transparent pixels touching opaque ones.
## Unlike PartPainter.outline_alpha_edges (which recolours edge pixels), this never eats thin strokes.
func with_outline(col: Color = ArtStyle.OUTLINE, diagonal: bool = true) -> PixelCanvas:
	var out := PixelCanvas.new(w, h)
	out.albedo = albedo.duplicate()
	out.emissive = emissive.duplicate()
	out.height = height.duplicate()
	var r: int = _b(col.r)
	var g: int = _b(col.g)
	var b: int = _b(col.b)
	for y in h:
		for x in w:
			if albedo[(y * w + x) * 4 + 3] > 128:
				continue
			var touch: bool = false
			for dy in range(-1, 2):
				for dx in range(-1, 2):
					if dx == 0 and dy == 0:
						continue
					if not diagonal and dx != 0 and dy != 0:
						continue
					var nx: int = x + dx
					var ny: int = y + dy
					if nx < 0 or ny < 0 or nx >= w or ny >= h:
						continue
					if albedo[(ny * w + nx) * 4 + 3] > 128:
						touch = true
						break
				if touch:
					break
			if touch:
				var di: int = (y * w + x) * 4
				out.albedo[di] = r
				out.albedo[di + 1] = g
				out.albedo[di + 2] = b
				out.albedo[di + 3] = 255
	return out

func to_image() -> Image:
	return Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, albedo)

func emissive_image() -> Image:
	return Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, emissive)

func emit_all_white() -> PixelCanvas:
	# Mark the whole sprite opaque in a copy of the emissive layer (not used by parts; helper for FX).
	var out := PixelCanvas.new(w, h)
	out.emissive = emissive.duplicate()
	out.albedo = albedo.duplicate()
	out.height = height.duplicate()
	return out
