class_name FxPainter
extends RefCounted
## Procedural backgrounds, FX sprites, light cookies and utility textures.
## Every function returns a freshly baked Image (RGBA8) and is deterministic (seeded RNG).

const OUTLINE := Color(0.047, 0.063, 0.098)

static func _b(v: float) -> int:
	if v <= 0.0:
		return 0
	if v >= 1.0:
		return 255
	return int(round(v * 255.0))

static func _img(w: int, h: int, data: PackedByteArray) -> Image:
	return Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, data)

static func _put(data: PackedByteArray, w: int, x: int, y: int, r: float, g: float, b: float, a: float) -> void:
	var i: int = (y * w + x) * 4
	data[i] = _b(r)
	data[i + 1] = _b(g)
	data[i + 2] = _b(b)
	data[i + 3] = _b(a)

static func _add(data: PackedByteArray, w: int, x: int, y: int, r: float, g: float, b: float) -> void:
	var i: int = (y * w + x) * 4
	data[i] = mini(255, data[i] + _b(r))
	data[i + 1] = mini(255, data[i + 1] + _b(g))
	data[i + 2] = mini(255, data[i + 2] + _b(b))

static func _smooth(t: float) -> float:
	var x: float = clampf(t, 0.0, 1.0)
	return x * x * (3.0 - 2.0 * x)

static func _sstep(e0: float, e1: float, v: float) -> float:
	if is_equal_approx(e0, e1):
		return 0.0 if v < e0 else 1.0
	return _smooth((v - e0) / (e1 - e0))

# ================================================================== backgrounds

static func stars_far() -> Image:
	var size: int = 512
	var data := PackedByteArray()
	data.resize(size * size * 4)
	for i in range(0, data.size(), 4):
		data[i + 3] = 255
	var rng := RandomNumberGenerator.new()
	rng.seed = 911117
	for i in 430:
		var x: int = rng.randi_range(0, size - 1)
		var y: int = rng.randi_range(0, size - 1)
		var b: float = rng.randf_range(0.22, 0.62)
		var tint: float = rng.randf_range(-0.08, 0.08)
		_put(data, size, x, y, b * (1.0 + tint), b, b * (1.0 - tint), 1.0)
	# a few dim 2px pairs
	for i in 26:
		var x2: int = rng.randi_range(0, size - 1)
		var y2: int = rng.randi_range(0, size - 1)
		var b2: float = rng.randf_range(0.28, 0.5)
		_put(data, size, x2, y2, b2, b2, b2 * 1.08, 1.0)
		_put(data, size, (x2 + 1) % size, y2, b2 * 0.55, b2 * 0.55, b2 * 0.62, 1.0)
	return _img(size, size, data)

static func stars_near() -> Image:
	var size: int = 512
	var data := PackedByteArray()
	data.resize(size * size * 4)
	for i in range(0, data.size(), 4):
		data[i + 3] = 255
	var rng := RandomNumberGenerator.new()
	rng.seed = 424242
	var colours: Array = [
		Color(0.72, 0.84, 1.0), Color(0.72, 0.84, 1.0), Color(0.72, 0.84, 1.0),
		Color(1.0, 0.9, 0.72), Color(1.0, 0.9, 0.72),
		Color(1.0, 0.66, 0.5), Color(0.58, 1.0, 0.9), Color(0.86, 0.72, 1.0),
		Color(1.0, 1.0, 1.0),
	]
	for i in 125:
		var x: int = rng.randi_range(0, size - 1)
		var y: int = rng.randi_range(0, size - 1)
		var col: Color = colours[rng.randi_range(0, colours.size() - 1)]
		var kind: int = rng.randi_range(0, 9)
		if kind < 6:
			# single bright star
			var b: float = rng.randf_range(0.65, 1.0)
			_put(data, size, x, y, col.r * b, col.g * b, col.b * b, 1.0)
		elif kind < 9:
			# 2x2 bright body with a dim halo cross
			var b2: float = rng.randf_range(0.75, 1.0)
			_put(data, size, x, y, col.r * b2, col.g * b2, col.b * b2, 1.0)
			_put(data, size, (x + 1) % size, y, col.r * b2 * 0.8, col.g * b2 * 0.8, col.b * b2 * 0.8, 1.0)
			_put(data, size, x, (y + 1) % size, col.r * b2 * 0.8, col.g * b2 * 0.8, col.b * b2 * 0.8, 1.0)
			_put(data, size, (x + 1) % size, (y + 1) % size, col.r * b2 * 0.55, col.g * b2 * 0.55, col.b * b2 * 0.55, 1.0)
			for off: Vector2i in [Vector2i(-1, 0), Vector2i(2, 0), Vector2i(0, -1), Vector2i(0, 2)]:
				_add(data, size, posmod(x + off.x, size), posmod(y + off.y, size), col.r * 0.22, col.g * 0.22, col.b * 0.22)
		else:
			# big star with cross glint
			var b3: float = 1.0
			for dx in 2:
				for dy in 2:
					_put(data, size, (x + dx) % size, (y + dy) % size, col.r * b3, col.g * b3, col.b * b3, 1.0)
			_put(data, size, posmod(x + 2, size), posmod(y, size), col.r * 0.5, col.g * 0.5, col.b * 0.5, 1.0)
			_put(data, size, posmod(x - 1, size), posmod(y, size), col.r * 0.5, col.g * 0.5, col.b * 0.5, 1.0)
			_put(data, size, posmod(x, size), posmod(y + 2, size), col.r * 0.5, col.g * 0.5, col.b * 0.5, 1.0)
			_put(data, size, posmod(x, size), posmod(y - 1, size), col.r * 0.5, col.g * 0.5, col.b * 0.5, 1.0)
			_put(data, size, posmod(x + 1, size), posmod(y + 2, size), col.r * 0.35, col.g * 0.35, col.b * 0.35, 1.0)
			_put(data, size, posmod(x + 2, size), posmod(y + 1, size), col.r * 0.35, col.g * 0.35, col.b * 0.35, 1.0)
			_put(data, size, posmod(x - 1, size), posmod(y + 1, size), col.r * 0.35, col.g * 0.35, col.b * 0.35, 1.0)
			_put(data, size, posmod(x + 1, size), posmod(y - 1, size), col.r * 0.35, col.g * 0.35, col.b * 0.35, 1.0)
	return _img(size, size, data)

## Periodic value-noise fBm on a square grid (wrap-around in both directions).
static func _fbm_grid(size: int, base_cells: int, octaves: int, seed_value: int, persistence: float = 0.5, contrast: float = 1.7) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(size * size)
	out.fill(0.0)
	var amp: float = 1.0
	var total: float = 0.0
	var cells: int = base_cells
	for o in octaves:
		var rng := RandomNumberGenerator.new()
		rng.seed = seed_value * 7919 + o * 104729 + 13
		var lattice := PackedFloat32Array()
		lattice.resize(cells * cells)
		for i in cells * cells:
			lattice[i] = rng.randf()
		var scale: float = float(cells) / float(size)
		for y in size:
			var fy: float = float(y) * scale
			var iy0: int = int(floor(fy))
			var y0: int = posmod(iy0, cells)
			var y1: int = (y0 + 1) % cells
			var ty: float = fy - float(iy0)
			ty = ty * ty * ty * (ty * (ty * 6.0 - 15.0) + 10.0)
			var row0: int = y0 * cells
			var row1: int = y1 * cells
			var orow: int = y * size
			for x in size:
				var fx: float = float(x) * scale
				var ix0: int = int(floor(fx))
				var x0: int = posmod(ix0, cells)
				var x1: int = (x0 + 1) % cells
				var tx: float = fx - float(ix0)
				tx = tx * tx * tx * (tx * (tx * 6.0 - 15.0) + 10.0)
				var a: float = lattice[row0 + x0] + (lattice[row0 + x1] - lattice[row0 + x0]) * tx
				var b: float = lattice[row1 + x0] + (lattice[row1 + x1] - lattice[row1 + x0]) * tx
				out[orow + x] += (a + (b - a) * ty) * amp
		total += amp
		amp *= persistence
		cells *= 2
	var inv: float = 1.0 / total
	var mn: float = 1e9
	var mx: float = -1e9
	for i in out.size():
		var v: float = out[i] * inv
		out[i] = v
		mn = minf(mn, v)
		mx = maxf(mx, v)
	var rng2: float = maxf(mx - mn, 0.0001)
	for i in out.size():
		var nv: float = (out[i] - mn) / rng2
		out[i] = clampf(0.5 + (nv - 0.5) * contrast, 0.0, 1.0)
	return out

static func _sample_grid(grid: PackedFloat32Array, gsize: int, gx: float, gy: float) -> float:
	var x0: int = int(floor(gx))
	var y0: int = int(floor(gy))
	var tx: float = gx - float(x0)
	var ty: float = gy - float(y0)
	var ix0: int = posmod(x0, gsize)
	var ix1: int = (ix0 + 1) % gsize
	var iy0: int = posmod(y0, gsize)
	var iy1: int = (iy0 + 1) % gsize
	var a: float = grid[iy0 * gsize + ix0] + (grid[iy0 * gsize + ix1] - grid[iy0 * gsize + ix0]) * tx
	var b: float = grid[iy1 * gsize + ix0] + (grid[iy1 * gsize + ix1] - grid[iy1 * gsize + ix0]) * tx
	return a + (b - a) * ty

## Soft colourful nebula, mostly black, tileable in both directions.
## pal: 0 = teal/violet, 1 = ember, 2 = verdant/gold.
static func nebula(pal: int) -> Image:
	var size: int = 1024
	var gsize: int = 256
	var seeds := [101, 202, 303]
	var f1: PackedFloat32Array = _fbm_grid(gsize, 3, 5, seeds[pal], 0.52, 1.55)
	var f2: PackedFloat32Array = _fbm_grid(gsize, 4, 4, seeds[pal] + 31, 0.5, 1.6)
	var f3: PackedFloat32Array = _fbm_grid(gsize, 6, 4, seeds[pal] + 67, 0.5, 1.7)
	var lo := Color(0.06, 0.16, 0.55)
	var mid := Color(0.1, 0.7, 0.72)
	var hi := Color(0.85, 0.32, 0.78)
	var th_lo: float = 0.40
	var th_hi: float = 0.88
	var hot_k: float = 0.6
	var bpow: float = 1.25
	if pal == 1:
		lo = Color(0.42, 0.08, 0.36)
		mid = Color(0.95, 0.34, 0.1)
		hi = Color(1.0, 0.74, 0.4)
		th_lo = 0.50
		th_hi = 0.93
		hot_k = 0.8
		bpow = 1.35
	elif pal == 2:
		lo = Color(0.04, 0.32, 0.36)
		mid = Color(0.12, 0.72, 0.38)
		hi = Color(0.86, 0.8, 0.32)
		th_lo = 0.50
		th_hi = 0.93
		hot_k = 0.8
		bpow = 1.35
	var data := PackedByteArray()
	data.resize(size * size * 4)
	var scale: float = float(gsize) / float(size)
	for y in size:
		var gy: float = float(y) * scale
		var orow: int = y * size
		for x in size:
			var gx: float = float(x) * scale
			var n1: float = _sample_grid(f1, gsize, gx, gy)
			var n2: float = _sample_grid(f2, gsize, gx, gy)
			var n3: float = _sample_grid(f3, gsize, gx, gy)
			var v: float = n1 * 0.62 + n2 * 0.38
			var dens: float = _sstep(th_lo, th_hi, v) * (0.35 + 0.65 * _sstep(0.25, 0.8, n3))
			var i: int = (orow + x) * 4
			if dens <= 0.002:
				data[i + 3] = 255
				continue
			var t: float = _sstep(0.25, 0.78, n2 * 0.6 + n1 * 0.4)
			var r: float = lo.r + (mid.r - lo.r) * t
			var g: float = lo.g + (mid.g - lo.g) * t
			var b: float = lo.b + (mid.b - lo.b) * t
			var hot: float = dens * dens * _sstep(0.4, 0.95, n3) * hot_k
			r += (hi.r - r) * hot
			g += (hi.g - g) * hot
			b += (hi.b - b) * hot
			var bright: float = pow(dens, bpow) * 0.85
			# soft filament brightening where the third field is high
			var fil: float = _sstep(0.62, 0.9, n3) * dens * 0.35
			data[i] = _b(r * bright + hi.r * fil)
			data[i + 1] = _b(g * bright + hi.g * fil)
			data[i + 2] = _b(b * bright + hi.b * fil)
			data[i + 3] = 255
	return _img(size, size, data)

# ================================================================== FX sprites

static func glow(size: int, power: float, hard_core: float = 0.0) -> Image:
	var data := PackedByteArray()
	data.resize(size * size * 4)
	var c: float = float(size) * 0.5 - 0.5
	var rad: float = float(size) * 0.5
	for y in size:
		for x in size:
			var dx: float = float(x) - c
			var dy: float = float(y) - c
			var r: float = sqrt(dx * dx + dy * dy) / rad
			var a: float = pow(clampf(1.0 - r, 0.0, 1.0), power)
			if hard_core > 0.0:
				a = clampf(a + pow(clampf(1.0 - r * 2.4, 0.0, 1.0), 2.0) * hard_core, 0.0, 1.0)
			_put(data, size, x, y, 1.0, 1.0, 1.0, a)
	return _img(size, size, data)

static func ring(size: int) -> Image:
	var data := PackedByteArray()
	data.resize(size * size * 4)
	var c: float = float(size) * 0.5 - 0.5
	var rad: float = float(size) * 0.5
	for y in size:
		for x in size:
			var dx: float = float(x) - c
			var dy: float = float(y) - c
			var d: float = sqrt(dx * dx + dy * dy) / rad
			var a: float = exp(-pow((d - 0.80) / 0.045, 2.0)) + exp(-pow((d - 0.80) / 0.13, 2.0)) * 0.22
			a = clampf(a, 0.0, 1.0)
			# slightly warmer inner edge, cooler outer
			_put(data, size, x, y, 1.0, 0.98 - maxf(0.0, d - 0.8) * 0.2, 0.95 - maxf(0.0, d - 0.8) * 0.3, a)
	return _img(size, size, data)

static func smoke() -> Image:
	var size: int = 64
	var data := PackedByteArray()
	data.resize(size * size * 4)
	var puffs: Array = [
		[Vector2(30, 33), 17.0, 0.85],
		[Vector2(20, 28), 11.0, 0.55],
		[Vector2(42, 29), 12.0, 0.6],
		[Vector2(25, 44), 12.0, 0.6],
		[Vector2(41, 43), 11.0, 0.55],
		[Vector2(32, 21), 10.0, 0.45],
	]
	for y in size:
		for x in size:
			var total: float = 0.0
			var n: float = 0.0
			for p: Array in puffs:
				var pc: Vector2 = p[0]
				var pr: float = p[1]
				var dx: float = (float(x) - pc.x) / pr
				var dy: float = (float(y) - pc.y) / pr
				var d2: float = dx * dx + dy * dy
				if d2 < 1.0:
					var w: float = 1.0 - d2
					w = w * w * float(p[2])
					total += w
					n += 1.0
			# radial fade to guarantee clean transparent edges
			var ex: float = (float(x) - 31.5) / 31.5
			var ey: float = (float(y) - 31.5) / 31.5
			var edge: float = clampf(1.0 - sqrt(ex * ex + ey * ey), 0.0, 1.0)
			var a: float = clampf(total * 0.9, 0.0, 1.0) * _smooth(edge * 3.0)
			var shade: float = 0.82 + 0.18 * clampf(0.4 + 0.6 * (1.0 - float(y) / float(size)), 0.0, 1.0)
			_put(data, size, x, y, shade, shade * 0.98, shade * 0.96, a)
	return _img(size, size, data)

static func spark() -> Image:
	var size: int = 16
	var data := PackedByteArray()
	data.resize(size * size * 4)
	for y in size:
		for x in size:
			var dx: float = float(x) - 7.5
			var dy: float = float(y) - 7.5
			var core: float = exp(-(dx * dx + dy * dy) / 3.2)
			var hspike: float = exp(-(dx * dx) / 26.0) * exp(-(dy * dy) / 1.1)
			var vspike: float = exp(-(dy * dy) / 26.0) * exp(-(dx * dx) / 1.1)
			var dspike: float = exp(-pow((dx - dy) * 0.7071, 2.0) / 10.0) * exp(-pow((dx + dy) * 0.7071, 2.0) / 0.8) * 0.5
			var a: float = clampf(core + hspike + vspike + dspike, 0.0, 1.0)
			var warm: float = clampf(core * 1.2, 0.0, 1.0)
			_put(data, size, x, y, 1.0, 0.9 + 0.1 * warm, 0.72 + 0.28 * warm, a)
	return _img(size, size, data)

static func plume() -> Image:
	var w: int = 64
	var h: int = 32
	var data := PackedByteArray()
	data.resize(w * h * 4)
	for y in h:
		for x in w:
			var nx: float = float(x) / float(w - 1)
			var cy: float = 15.5
			var half: float = 15.0 * pow(1.0 - nx, 0.62) * (1.0 - 0.18 * nx)
			# gentle turbulent flicker that widens and narrows the flame
			var wob: float = 1.0 + 0.10 * sin(nx * 21.0 + 0.5) + 0.06 * sin(nx * 37.0 + float(y) * 0.9)
			half *= wob
			var dy: float = absf(float(y) - cy)
			var radial: float = 1.0 - dy / maxf(half, 0.35)
			var i: int = (y * w + x) * 4
			if radial <= 0.0 or nx >= 0.995:
				continue
			# shock diamonds: brighter blobs along the core axis
			var dia: float = 0.5 + 0.5 * cos(nx * PI * 7.0)
			var core: float = _sstep(0.55, 0.95, radial) * (1.0 - nx * 0.85)
			var body: float = _sstep(0.0, 0.55, radial) * (1.0 - nx * 0.55)
			var a: float = clampf(body * 0.85 + core * 0.5 + dia * core * 0.25, 0.0, 1.0)
			a *= _sstep(1.0, 0.82, nx)
			var t: float = clampf(radial * (0.55 + 0.45 * (1.0 - nx)), 0.0, 1.0)
			var r: float = 1.0
			var g: float = 0.28 + 0.68 * pow(t, 0.9)
			var b: float = 0.05 + 0.75 * pow(t, 3.2) * (1.0 - nx * 0.5)
			_put(data, w, x, y, r, g, b, a)
	return _img(w, h, data)

static func shield() -> Image:
	var size: int = 128
	var data := PackedByteArray()
	data.resize(size * size * 4)
	# Honeycomb lattice generated by u=(32,0), v=(16,32): periodic every 32 px in x and 64 px in y.
	var pts: Array[Vector2] = []
	for j in range(-2, 7):
		for i in range(-2, 7):
			pts.append(Vector2(32.0 * float(i) + 16.0 * float(j), 32.0 * float(j)))
	# pre-filter lattice points that could matter (within 30 px of the tile for some displacement)
	for y in size:
		for x in size:
			var px_: float = float(x) + 0.5
			var py_: float = float(y) + 0.5
			var d1: float = 1e9
			var d2: float = 1e9
			for j in range(-1, 6):
				for i in range(-1, 5):
					var lx: float = 32.0 * float(i) + 16.0 * float(j)
					var ly: float = 32.0 * float(j)
					var dx: float = px_ - lx
					var dy: float = py_ - ly
					var d: float = dx * dx + dy * dy
					if d < d1:
						d2 = d1
						d1 = d
					elif d < d2:
						d2 = d
			var edge: float = (sqrt(d2) - sqrt(d1)) * 0.5
			var line: float = 1.0 - _sstep(0.55, 1.7, edge)
			var halo: float = exp(-edge * 0.42) * 0.34
			var a: float = clampf(line + halo * (0.35 + 0.65 * line) + 0.035, 0.0, 1.0)
			var i: int = (y * size + x) * 4
			data[i] = _b(0.5 + 0.25 * line)
			data[i + 1] = _b(0.88 + 0.12 * line)
			data[i + 2] = 255
			data[i + 3] = _b(a)
	return _img(size, size, data)

static func debris(variant: int) -> Image:
	var c := PixelCanvas.new(16, 16)
	match variant:
		0:
			# torn grey hull plate
			c.poly(PackedVector2Array([Vector2(2, 5), Vector2(9, 2), Vector2(14, 6), Vector2(12, 12), Vector2(6, 14), Vector2(3, 10)]), Color(0.62, 0.68, 0.76))
			c.poly(PackedVector2Array([Vector2(3, 5), Vector2(9, 3), Vector2(12, 6), Vector2(7, 8)]), Color(0.85, 0.89, 0.93))
			c.poly(PackedVector2Array([Vector2(7, 8), Vector2(12, 6), Vector2(12, 11), Vector2(7, 13)]), Color(0.42, 0.47, 0.56))
			c.fill(4, 6, 2, 2, Color(0.3, 0.22, 0.15))
			c.px(4, 6, Color(0.95, 0.4, 0.25))
			c.px(11, 9, Color(0.25, 0.28, 0.35))
		1:
			# dark rock chunk
			c.poly(PackedVector2Array([Vector2(2, 8), Vector2(5, 3), Vector2(11, 2), Vector2(14, 7), Vector2(12, 13), Vector2(5, 13)]), Color(0.3, 0.28, 0.3))
			c.poly(PackedVector2Array([Vector2(5, 3), Vector2(11, 2), Vector2(13, 6), Vector2(8, 6), Vector2(4, 7)]), Color(0.46, 0.43, 0.44))
			c.poly(PackedVector2Array([Vector2(8, 6), Vector2(13, 6), Vector2(12, 12), Vector2(7, 12)]), Color(0.2, 0.19, 0.22))
			c.px(6, 4, Color(0.62, 0.58, 0.56))
			c.px(5, 10, Color(0.5, 0.42, 0.28))
			c.px(6, 11, Color(0.5, 0.42, 0.28))
		2:
			# bent girder piece (orange + steel)
			c.line(3, 4, 10, 9, Color(0.92, 0.5, 0.2), 3, 0.6)
			c.line(10, 9, 13, 12, Color(0.92, 0.5, 0.2), 3, 0.6)
			c.line(3, 3, 10, 8, Color(1.0, 0.72, 0.4), 1, 0.6)
			c.fill(3, 3, 2, 2, Color(0.55, 0.6, 0.68))
			c.fill(12, 11, 2, 2, Color(0.4, 0.45, 0.53))
			c.px(6, 5, Color(0.25, 0.25, 0.3))
			c.px(9, 8, Color(0.25, 0.25, 0.3))
		3:
			# blue circuit board fragment with gold traces
			c.poly(PackedVector2Array([Vector2(3, 3), Vector2(13, 2), Vector2(13, 11), Vector2(8, 14), Vector2(2, 11)]), Color(0.18, 0.42, 0.62))
			c.fill(5, 5, 5, 4, Color(0.08, 0.1, 0.14))
			c.px(6, 6, Color(0.95, 0.82, 0.4))
			c.fill(10, 4, 2, 1, Color(0.95, 0.82, 0.4))
			c.fill(11, 5, 1, 4, Color(0.95, 0.82, 0.4))
			c.fill(4, 11, 1, 2, Color(0.95, 0.82, 0.4))
			c.px(4, 4, Color(0.5, 0.8, 0.95))
			c.px(11, 11, Color(0.3, 0.58, 0.8))
	return c.with_outline(OUTLINE, true).to_image()

static func flare() -> Image:
	var w: int = 64
	var h: int = 16
	var data := PackedByteArray()
	data.resize(w * h * 4)
	for y in h:
		for x in w:
			var dx: float = (float(x) - 31.5) / 32.0
			var dy: float = (float(y) - 7.5) / 8.0
			var core: float = exp(-(dx * dx) / 0.015) * exp(-(dy * dy) / 0.28)
			var streak: float = exp(-(dx * dx) * 7.0) * exp(-(dy * dy) * 46.0)
			var wide: float = exp(-(dx * dx) * 2.6) * exp(-(dy * dy) * 16.0) * 0.35
			var a: float = clampf(core + streak + wide, 0.0, 1.0)
			_put(data, w, x, y, 1.0, 0.95 - 0.15 * dy * dy, 0.85 - 0.3 * dy * dy, a)
	return _img(w, h, data)

static func star(size: int = 256) -> Image:
	var data := PackedByteArray()
	data.resize(size * size * 4)
	var cx: float = float(size) * 0.5 - 0.5
	var cy: float = cx
	var rad: float = float(size) * 0.5
	# deterministic uneven corona rays: [angle radians, length (normalized), width radians, strength]
	var rays: Array = []
	var rng := RandomNumberGenerator.new()
	rng.seed = 7007
	for i in 14:
		var ang: float = float(i) * TAU / 14.0 + rng.randf_range(-0.11, 0.11)
		var length: float = rng.randf_range(0.55, 0.96) if i % 2 == 0 else rng.randf_range(0.34, 0.62)
		var width: float = rng.randf_range(0.045, 0.085)
		var strength: float = rng.randf_range(0.55, 0.95)
		rays.append([ang, length, width, strength])
	for y in size:
		for x in size:
			var dx: float = (float(x) - cx) / rad
			var dy: float = (float(y) - cy) / rad
			var r: float = sqrt(dx * dx + dy * dy)
			if r >= 0.999:
				continue
			var ang2: float = atan2(dy, dx)
			var core: float = _sstep(0.19, 0.05, r)
			var halo: float = exp(-pow(r / 0.26, 2.0)) * 0.9 + exp(-pow(r / 0.55, 2.0)) * 0.35
			var ray_sum: float = 0.0
			for ray: Array in rays:
				var da: float = ang2 - float(ray[0])
				while da > PI:
					da -= TAU
				while da < -PI:
					da += TAU
				if absf(da) > 0.6:
					continue
				var lr: float = float(ray[1])
				if r > lr:
					continue
				var dem: float = pow(da / float(ray[2]), 2.0)
				if dem > 9.0:
					continue
				ray_sum += exp(-dem) * (1.0 - r / lr) * (1.0 - r / lr) * float(ray[3])
			var ray_a: float = clampf(ray_sum, 0.0, 1.0) * _sstep(0.03, 0.1, r)
			var a: float = clampf(core + halo + ray_a * 0.9, 0.0, 1.0)
			a *= _sstep(0.99, 0.82, r)
			var heat: float = clampf(core * 1.4 + halo * 0.55 + ray_a * 0.35, 0.0, 1.0)
			var rr: float = 1.0
			var gg: float = 0.55 + 0.43 * heat
			var bb: float = 0.22 + 0.72 * heat * heat
			_put(data, size, x, y, rr, gg, bb, a)
	return _img(size, size, data)

# ================================================================== lights

static func light_radial() -> Image:
	var size: int = 256
	var data := PackedByteArray()
	data.resize(size * size * 4)
	var c: float = 127.5
	var rad: float = 127.5
	for y in size:
		for x in size:
			var dx: float = float(x) - c
			var dy: float = float(y) - c
			var r: float = sqrt(dx * dx + dy * dy) / rad
			var t: float = clampf(1.0 - r, 0.0, 1.0)
			# smooth cosine-like falloff: full at the centre, zero at the rim
			var a: float = t * t * (3.0 - 2.0 * t)
			a = a * 0.85 + pow(t, 1.6) * 0.15
			_put(data, size, x, y, 1.0, 1.0, 1.0, a)
	return _img(size, size, data)

## Light cone opening toward +X. The apex sits at the texture centre (128, 128) so it can be
## used as a PointLight2D cookie with the default centred texture mapping, half-angle 34 deg.
static func light_cone() -> Image:
	var size: int = 256
	var data := PackedByteArray()
	data.resize(size * size * 4)
	var c: float = 127.5
	var rad: float = 127.5
	var half_angle: float = 34.0
	for y in size:
		for x in size:
			var dx: float = float(x) - c
			var dy: float = float(y) - c
			var r: float = sqrt(dx * dx + dy * dy) / rad
			if dx <= 0.0 or r >= 0.999:
				continue
			var ang: float = absf(rad_to_deg(atan2(dy, dx)))
			var ang_a: float = 1.0 - _sstep(half_angle * 0.45, half_angle, ang)
			var t: float = clampf(1.0 - r, 0.0, 1.0)
			var rad_a: float = t * t * (3.0 - 2.0 * t)
			rad_a = rad_a * 0.8 + pow(t, 1.6) * 0.2
			var a: float = rad_a * ang_a
			a *= _sstep(0.0, 0.025, r)
			_put(data, size, x, y, 1.0, 1.0, 1.0, a)
	return _img(size, size, data)

# ================================================================== utility

static func white() -> Image:
	var data := PackedByteArray()
	data.resize(4 * 4 * 4)
	data.fill(255)
	return _img(4, 4, data)

static func reticle() -> Image:
	var c := PixelCanvas.new(32, 32)
	var col := Color(1.0, 1.0, 1.0)
	var dark := OUTLINE
	# [x, y, w, h] dark under-blocks, then white on top
	var arms: Array = [
		Rect2i(3, 4, 10, 3), Rect2i(4, 3, 3, 10),
		Rect2i(19, 4, 10, 3), Rect2i(25, 3, 3, 10),
		Rect2i(3, 25, 10, 3), Rect2i(4, 19, 3, 10),
		Rect2i(19, 25, 10, 3), Rect2i(25, 19, 3, 10),
	]
	for r: Rect2i in arms:
		c.fill(r.position.x - 1, r.position.y - 1, r.size.x + 2, r.size.y + 2, dark)
	for r2: Rect2i in arms:
		c.fill(r2.position.x, r2.position.y, r2.size.x, r2.size.y, col)
	c.fill(13, 14, 6, 5, dark)
	c.fill(14, 15, 4, 3, Color(0.5, 0.95, 1.0))
	c.fill(15, 16, 2, 1, col)
	# mid ticks on the four sides
	for t: Vector2i in [Vector2i(15, 8), Vector2i(15, 22)]:
		c.fill(t.x - 1, t.y - 1, 4, 4, dark)
		c.fill(t.x, t.y, 2, 2, col)
	for t2: Vector2i in [Vector2i(8, 15), Vector2i(22, 15)]:
		c.fill(t2.x - 1, t2.y - 1, 4, 4, dark)
		c.fill(t2.x, t2.y, 2, 2, col)
	return c.to_image()

static func cursor_aim() -> Image:
	var c := PixelCanvas.new(32, 32)
	var white := Color(1.0, 1.0, 1.0)
	# dark backing crosshair, then white
	c.ring(15.5, 15.5, 10.6, 10.6, 3.4, OUTLINE)
	c.ring(15.5, 15.5, 9.8, 9.8, 1.7, white)
	for d: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
		var x0: int = 15 + (5 if d.x > 0 else (1 if d.x == 0 else -6))
		var y0: int = 15 + (5 if d.y > 0 else (1 if d.y == 0 else -6))
		# ticks from r=11 to r=15
		for k in 5:
			var tx: int = 15 + d.x * (11 + k)
			var ty: int = 15 + d.y * (11 + k)
			c.fill(tx - (1 if d.x == 0 else 0), ty - (1 if d.y == 0 else 0), 3 if d.x == 0 else 1, 3 if d.y == 0 else 1, OUTLINE)
		for k in 4:
			var tx2: int = 15 + d.x * (11 + k)
			var ty2: int = 15 + d.y * (11 + k)
			c.fill(tx2, ty2, 1, 1, white)
	c.fill(14, 14, 4, 4, OUTLINE)
	c.fill(15, 15, 2, 2, Color(0.55, 0.96, 1.0))
	c.px(15, 15, white)
	return c.to_image()
