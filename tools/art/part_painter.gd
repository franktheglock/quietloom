class_name PartPainter
extends RefCounted
## Draws every ship part from data/parts.json in its rot-0 orientation (+X = right / forward):
## thrusters have their bell nozzle on the left, weapons point right, hatches open right.
## Each part is drawn once as albedo + height field + emissive; the bake tool rotates it 3 more
## times and derives the normal map from the height field.
##
## Later art workers: add new shapes in `paint()` and a `_draw_<shape>()` function below.

const H_OUTLINE := ArtStyle.H_OUTLINE
const H_RECESS := ArtStyle.H_RECESS
const H_BASE := ArtStyle.H_BASE
const H_BEZEL := ArtStyle.H_BEZEL
const H_PANEL := ArtStyle.H_PANEL
const H_RAISED := ArtStyle.H_RAISED
const H_BOLT := ArtStyle.H_BOLT
const H_HIGH := ArtStyle.H_HIGH
const OUTLINE := ArtStyle.OUTLINE

# ================================================================== generic helpers

static func paint(shape: String, def: Dictionary) -> PixelCanvas:
	var art: Dictionary = def.get("art", {})
	var size: Array = def.get("size", [1, 1])
	var c := PixelCanvas.new(int(size[0]) * 32, int(size[1]) * 32)
	var key: String = str(art.get("color", "hull"))
	match shape:
		"plate": _hull(c, key)
		"wedge": _hull_wedge(c, key)
		"armor": _armor(c, key)
		"strut": _strut(c, key)
		"glass": _glass(c, key)
		"thruster_s": _thruster_s(c, key)
		"thruster_m": _thruster_m(c, key)
		"thruster_l": _thruster_l(c, key)
		"rcs": _rcs(c, key)
		"gyro": _gyro(c, key)
		"cruise": _cruise(c, key)
		"warp": _warp(c, key)
		"warp2": _warp2(c, key)
		"tank": _tank(c, key)
		"tank_l": _tank_l(c, key)
		"scoop": _scoop(c, key)
		"reactor_s": _reactor_s(c, key)
		"reactor_l": _reactor_l(c, key)
		"solar": _solar(c, key)
		"battery": _battery(c, key)
		"capacitor": _capacitor(c, key)
		"radiator": _radiator(c, key)
		"shield_s": _shield_s(c, key)
		"shield_l": _shield_l(c, key)
		"cockpit": _cockpit(c, key)
		"drone_core": _drone_core(c, key)
		"airlock": _airlock(c, key)
		"clamp": _clamp(c, key)
		"sensor": _sensor(c, key)
		"sensor_l": _sensor_l(c, key)
		"cargo_s": _cargo_s(c, key)
		"cargo_l": _cargo_l(c, key)
		"wpn_pulse": _wpn_pulse(c, key)
		"wpn_autocannon": _wpn_autocannon(c, key)
		"wpn_scatter": _wpn_scatter(c, key)
		"wpn_railgun": _wpn_railgun(c, key)
		"wpn_missile": _wpn_missile(c, key)
		"wpn_plasma": _wpn_plasma(c, key)
		"wpn_arc": _wpn_arc(c, key)
		"wpn_beam": _wpn_beam(c, key)
		"wpn_mine": _wpn_mine(c, key)
		"wpn_torpedo": _wpn_torpedo(c, key)
		"tractor": _tractor(c, key)
		"drill": _drill(c, key)
		"repair": _repair(c, key)
		"quarters": _quarters(c, key)
		"medbay": _medbay(c, key)
		"brig": _brig(c, key)
		"turret_int": _turret_int(c, key)
		"hangar": _hangar(c, key)
		"dronebay": _dronebay(c, key)
		"factory": _factory(c, key)
		"lab": _lab(c, key)
		"logic_sensor": _logic_sensor(c, key)
		"logic_timer": _logic_timer(c, key)
		"logic_gate": _logic_gate(c, key)
		"st_core": _st_core(c, key)
		"st_dock": _st_dock(c, key)
		"st_market": _st_market(c, key)
		"st_missions": _st_missions(c, key)
		"st_shipyard": _st_shipyard(c, key)
		"st_hangar": _st_hangar(c, key)
		"st_crew": _st_crew(c, key)
		"st_bar": _st_bar(c, key)
		"st_solar": _st_solar(c, key)
		"st_reactor": _st_reactor(c, key)
		_:
			# Unknown shape: a plain chassis plate with a question-mark-like diagonal.
			var s: Dictionary = ArtStyle.suit(key)
			frame(c, 0, 0, c.w, c.h, s)
			c.line(6, 6, c.w - 7, c.h - 7, s.deep, 2, H_RECESS)
			c.line(c.w - 7, 6, 6, c.h - 7, s.deep, 2, H_RECESS)
	return c

## Standard chassis frame: 1px outline, then `ring` px of class-coloured bevel (light top/left,
## dark bottom/right), interior filled with base colour at h_in.
static func frame(c: PixelCanvas, x: int, y: int, w: int, h: int, s: Dictionary, h_in: float = H_BASE, ring: int = 1) -> void:
	c.fill(x, y, w, h, s["base"], h_in)
	for k in ring:
		var inset: int = k + 2
		var hi: Color = s["light"] if k == 0 else ArtStyle.lighten(s["base"], 0.2)
		var lo: Color = s["dark"] if k == 0 else ArtStyle.darken(s["base"], 0.22)
		var hg: float = H_BEZEL if k == 0 else H_PANEL
		var rw: int = w - inset * 2
		var rh: int = h - inset * 2
		c.fill(x + inset, y + inset, rw, 1, hi, hg)
		c.fill(x + inset, y + inset, 1, rh, hi, hg)
		c.fill(x + inset, y + inset + rh - 1, rw, 1, lo, hg)
		c.fill(x + inset + rw - 1, y + inset, 1, rh, lo, hg)
		c.px(x + inset + rw - 1, y + inset, lo, hg)
		c.px(x + inset, y + inset + rh - 1, lo, hg)
	# Bold 2px ink outline (Nimbatus-style chunky borders). The outer ring sits at the raised
	# bezel height so the extruded atlas padding stays perfectly flat.
	c.fill(x, y, w, 2, OUTLINE, H_BEZEL)
	c.fill(x, y + h - 2, w, 2, OUTLINE, H_BEZEL)
	c.fill(x, y + 2, 2, h - 4, OUTLINE, H_BEZEL)
	c.fill(x + w - 2, y + 2, 2, h - 4, OUTLINE, H_BEZEL)

## Filled rect with 1px top/left highlight and 1px bottom/right shadow (a raised block).
static func block(c: PixelCanvas, x: int, y: int, w: int, h: int, s: Dictionary, hgt: float = H_RAISED, use_base: bool = true) -> void:
	var b: Color = s["base"] if use_base else s["dark"]
	c.fill(x, y, w, h, b, hgt)
	c.fill(x, y, w, 1, s["light"], hgt)
	c.fill(x, y, 1, h, s["light"], hgt)
	c.fill(x, y + h - 1, w, 1, s["dark"], hgt)
	c.fill(x + w - 1, y, 1, h, s["dark"], hgt)
	c.px(x + w - 1, y, s["dark"], hgt)
	c.px(x, y + h - 1, s["dark"], hgt)

static func _in_rrect(px: int, py: int, x: int, y: int, rw: int, rh: int, r: int) -> bool:
	if px < x or py < y or px >= x + rw or py >= y + rh:
		return false
	if r <= 0:
		return true
	var dx: int = 0
	if px < x + r:
		dx = x + r - px
	elif px > x + rw - 1 - r:
		dx = px - (x + rw - 1 - r)
	var dy: int = 0
	if py < y + r:
		dy = y + r - py
	elif py > y + rh - 1 - r:
		dy = py - (y + rh - 1 - r)
	if dx > 0 and dy > 0 and dx * dx + dy * dy > r * r:
		return false
	return true

## Filled rectangle with rounded (pixel circle) corners of radius r.
static func rrect(c: PixelCanvas, x: int, y: int, rw: int, rh: int, col: Color, hgt: float = -1.0, r: int = 2) -> void:
	for yy in range(y, y + rh):
		for xx in range(x, x + rw):
			if _in_rrect(xx, yy, x, y, rw, rh, r):
				c.px(xx, yy, col, hgt)

static func outline_rrect(c: PixelCanvas, x: int, y: int, rw: int, rh: int, col: Color, hgt: float = -1.0, r: int = 2) -> void:
	for yy in range(y, y + rh):
		for xx in range(x, x + rw):
			if _in_rrect(xx, yy, x, y, rw, rh, r) and not _in_rrect(xx, yy, x + 1, y + 1, rw - 2, rh - 2, maxi(r - 1, 1)):
				c.px(xx, yy, col, hgt)

## Rounded raised panel: fill, highlight top/left inside, shadow bottom/right inside.
static func raised_rrect(c: PixelCanvas, x: int, y: int, rw: int, rh: int, col: Color, hgt: float = H_RAISED, r: int = 2) -> void:
	rrect(c, x, y, rw, rh, col, hgt, r)
	var hi: Color = ArtStyle.lighten(col, 0.28)
	var lo: Color = ArtStyle.darken(col, 0.32)
	for xx in range(x + 1, x + rw - 1):
		if _in_rrect(xx, y + 1, x, y, rw, rh, r):
			c.px(xx, y + 1, hi, hgt)
	for yy in range(y + 1, y + rh - 1):
		if _in_rrect(x + 1, yy, x, y, rw, rh, r):
			c.px(x + 1, yy, hi, hgt)
	for xx in range(x + 1, x + rw - 1):
		if _in_rrect(xx, y + rh - 2, x, y, rw, rh, r):
			c.px(xx, y + rh - 2, lo, hgt)
	for yy in range(y + 1, y + rh - 1):
		if _in_rrect(x + rw - 2, yy, x, y, rw, rh, r):
			c.px(x + rw - 2, yy, lo, hgt)

static func bolt(c: PixelCanvas, x: int, y: int, hgt: float = H_BOLT) -> void:
	c.px(x, y, ArtStyle.METAL_LIGHT, hgt)
	c.px(x + 1, y, ArtStyle.METAL, hgt)
	c.px(x, y + 1, ArtStyle.METAL, hgt)
	c.px(x + 1, y + 1, ArtStyle.METAL_DARK, hgt)

static func rivet(c: PixelCanvas, x: int, y: int, col: Color = ArtStyle.METAL_LIGHT, hgt: float = H_BOLT) -> void:
	c.px(x, y, col, hgt)
	c.px(x + 1, y + 1, ArtStyle.INK, H_RECESS)

## Diagonal yellow/black hazard stripes clipped to a rect.
static func hazard_diag(c: PixelCanvas, x: int, y: int, rw: int, rh: int, stripe: int = 4, hgt: float = H_PANEL, cy: Color = ArtStyle.HAZARD_Y, cd: Color = ArtStyle.HAZARD_D) -> void:
	for yy in range(y, y + rh):
		for xx in range(x, x + rw):
			var on: bool = int(floor(float(xx + yy) / float(stripe))) % 2 == 0
			c.px(xx, yy, cy if on else cd, hgt)

static func hazard_v(c: PixelCanvas, x: int, y: int, rw: int, rh: int, stripe: int = 3, hgt: float = H_PANEL, cy: Color = ArtStyle.HAZARD_Y, cd: Color = ArtStyle.HAZARD_D) -> void:
	for yy in range(y, y + rh):
		for xx in range(x, x + rw):
			var on: bool = int(floor(float(xx - x) / float(stripe))) % 2 == 0
			c.px(xx, yy, cy if on else cd, hgt)

static func hazard_h(c: PixelCanvas, x: int, y: int, rw: int, rh: int, stripe: int = 3, hgt: float = H_PANEL, cy: Color = ArtStyle.HAZARD_Y, cd: Color = ArtStyle.HAZARD_D) -> void:
	for yy in range(y, y + rh):
		for xx in range(x, x + rw):
			var on: bool = int(floor(float(yy - y) / float(stripe))) % 2 == 0
			c.px(xx, yy, cy if on else cd, hgt)

## Circular arc / ring segment. Angles in degrees: 0 = +X (right), 90 = +Y (down).
static func arc(c: PixelCanvas, cx: float, cy: float, r_out: float, r_in: float, deg0: float, deg1: float, col: Color, hgt: float = -1.0, glow: bool = false) -> void:
	var xa: int = int(floor(cx - r_out))
	var xb: int = int(ceil(cx + r_out))
	var ya: int = int(floor(cy - r_out))
	var yb: int = int(ceil(cy + r_out))
	for yy in range(ya, yb + 1):
		for xx in range(xa, xb + 1):
			var dx: float = float(xx) - cx
			var dy: float = float(yy) - cy
			var r: float = sqrt(dx * dx + dy * dy)
			if r < r_in or r > r_out:
				continue
			var ang: float = rad_to_deg(atan2(dy, dx))
			if ang >= deg0 and ang <= deg1:
				if glow:
					c.glow_px(xx, yy, col)
				else:
					c.px(xx, yy, col, hgt)

## Thick outlined line (outline first, colour on top).
static func oline(c: PixelCanvas, x0: int, y0: int, x1: int, y1: int, col: Color, thick: int, hgt: float = H_RAISED, outline_extra: int = 2) -> void:
	c.line(x0, y0, x1, y1, OUTLINE, thick + outline_extra, H_OUTLINE)
	c.line(x0, y0, x1, y1, col, thick, hgt)

static func star(c: PixelCanvas, cx: float, cy: float, r_out: float, r_in: float, points: int, col: Color, hgt: float = H_RAISED) -> void:
	var pts := PackedVector2Array()
	for i in points * 2:
		var a: float = -PI * 0.5 + float(i) * PI / float(points)
		var r: float = r_out if i % 2 == 0 else r_in
		pts.append(Vector2(cx + cos(a) * r, cy + sin(a) * r))
	c.poly(pts, col, hgt)

## Highlight the 1px boundary between opaque and transparent pixels (adds clean outlines to
## shapes carved out of a filled canvas, such as the wedge and the strut).
static func outline_alpha_edges(c: PixelCanvas, col: Color = OUTLINE, hgt: float = H_OUTLINE) -> void:
	var w: int = c.w
	var h: int = c.h
	var marks: Array[int] = []
	for y in h:
		for x in w:
			if c.albedo[(y * w + x) * 4 + 3] == 0:
				continue
			var edge: bool = false
			if x == 0 or c.albedo[(y * w + x - 1) * 4 + 3] == 0:
				edge = true
			elif x == w - 1 or c.albedo[(y * w + x + 1) * 4 + 3] == 0:
				edge = true
			elif y == 0 or c.albedo[((y - 1) * w + x) * 4 + 3] == 0:
				edge = true
			elif y == h - 1 or c.albedo[((y + 1) * w + x) * 4 + 3] == 0:
				edge = true
			if edge:
				marks.append(y * w + x)
	for m: int in marks:
		c.px(m % w, m / w, col, hgt)

## Glowing "hot" bar: bright core with ramp, adds emissive.
static func hot_bar(c: PixelCanvas, x: int, y: int, w: int, h: int, ramp: Array, core_h: int = 2) -> void:
	c.fill(x, y, w, h, ramp[2], H_RECESS)
	c.glow_fill(x, y, w, h, ramp[2])
	if h >= 4:
		c.fill(x, y + 1, w, h - 2, ramp[1], H_RECESS)
		c.glow_fill(x, y + 1, w, h - 2, ramp[1])
	if core_h > 0 and h >= 2:
		var yy: int = y + (h - core_h) / 2
		c.fill(x, yy, w, core_h, ramp[0], H_RECESS)
		c.glow_fill(x, yy, w, core_h, ramp[0])

# ================================================================== structure

static func _hull(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	frame(c, 0, 0, 32, 32, s)
	# Nimbatus-style structural slab: a recessed bed, one chunky beveled top plate and a few
	# panel cuts. Keeps contiguous hull cells readable as armour plates instead of blank tiles.
	c.fill(4, 4, 24, 24, s["deep"], H_RECESS)
	block(c, 5, 5, 22, 22, s, H_PANEL)
	# Subtle panel shading: bright top-left bevel, soft shadow bottom-right.
	c.fill(8, 8, 16, 1, s["light"], H_PANEL)
	c.fill(8, 8, 1, 16, s["light"], H_PANEL)
	c.fill(8, 23, 16, 1, s["dark"], H_PANEL)
	c.fill(23, 8, 1, 16, s["dark"], H_PANEL)
	# A quiet diagonal accent notch in the lower-left corner for visual direction.
	for k in 4:
		c.px(8 + k, 22 - k, ArtStyle.lighten(s["base"], 0.22), H_PANEL)
		c.px(9 + k, 22 - k, s["dark"], H_PANEL)
	# Tiny rivets in the plate corners.
	c.px(7, 7, s["dark"], H_PANEL)
	c.px(24, 7, s["dark"], H_PANEL)
	c.px(7, 24, s["dark"], H_PANEL)
	c.px(24, 24, s["dark"], H_PANEL)

static func _hull_wedge(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	frame(c, 0, 0, 32, 32, s)
	block(c, 5, 5, 22, 22, s, H_PANEL)
	# carve the top-right corner along a 45 degree slope: (31-x)+y < 14 is empty space
	for y in 32:
		for x in 32:
			var d: int = (31 - x) + y
			if d < 14:
				c.erase_px(x, y)
	outline_alpha_edges(c, OUTLINE, H_OUTLINE)
	# sloped bevel highlight just inside the cut edge
	for y in 32:
		for x in 32:
			var d: int = (31 - x) + y
			if d == 15 or d == 16:
				if c.albedo[(y * 32 + x) * 4 + 3] > 0:
					c.px(x, y, s["light"], H_HIGH)
			elif d == 17:
				if c.albedo[(y * 32 + x) * 4 + 3] > 0:
					c.px(x, y, ArtStyle.lighten(s["base"], 0.1), H_BEZEL)
	# inner facet seam parallel to the slope
	for y in range(2, 30):
		for x in range(2, 30):
			if (31 - x) + y == 23 and x < 29 and y > 2:
				c.px(x, y, s["dark"], H_RECESS)
	bolt(c, 6, 20, H_BOLT)
	bolt(c, 6, 6, H_BOLT)
	c.fill(8, 24, 4, 2, s["dark"], H_PANEL)
	c.fill(8, 24, 4, 1, s["light"], H_PANEL)

static func _armor(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	frame(c, 0, 0, 32, 32, s)
	# dark recessed bed
	c.outline(4, 4, 24, 24, OUTLINE, H_RECESS)
	c.fill(5, 5, 22, 22, Color(0.08, 0.14, 0.27), H_RECESS)
	# heavy octagonal plate
	var oct := PackedVector2Array([Vector2(10, 5), Vector2(21, 5), Vector2(26, 10), Vector2(26, 21), Vector2(21, 26), Vector2(10, 26), Vector2(5, 21), Vector2(5, 10)])
	c.poly(oct, s["dark"], H_RAISED)
	var oct_in := PackedVector2Array([Vector2(11, 7), Vector2(20, 7), Vector2(24, 11), Vector2(24, 20), Vector2(20, 24), Vector2(11, 24), Vector2(7, 20), Vector2(7, 11)])
	c.poly(oct_in, s["base"], H_RAISED)
	c.line(11, 7, 20, 7, s["light"], 1, H_HIGH)
	c.line(7, 11, 11, 7, s["light"], 1, H_HIGH)
	c.line(11, 24, 20, 24, s["deep"], 1, H_RAISED)
	c.line(24, 12, 24, 20, s["deep"], 1, H_RAISED)
	# raised central diamond boss
	var dia := PackedVector2Array([Vector2(15.5, 9.5), Vector2(22.5, 15.5), Vector2(15.5, 22.5), Vector2(8.5, 15.5)])
	c.poly(dia, s["light"], H_HIGH)
	var dia2 := PackedVector2Array([Vector2(15.5, 11.5), Vector2(20.5, 15.5), Vector2(15.5, 20.5), Vector2(10.5, 15.5)])
	c.poly(dia2, s["base"], H_HIGH)
	c.disc(15.5, 15.5, 2.2, s["light"], H_BOLT)
	bolt(c, 6, 6, H_BOLT)
	bolt(c, 23, 6, H_BOLT)
	bolt(c, 6, 23, H_BOLT)
	bolt(c, 23, 23, H_BOLT)
	# corner rivets on the frame
	rivet(c, 2, 2)
	rivet(c, 28, 2)
	rivet(c, 2, 28)
	rivet(c, 28, 28)

static func _strut(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	frame(c, 0, 0, 32, 32, s)
	# hollow out the interior, keep an X of beams and the outer frame
	for y in range(3, 29):
		for x in range(3, 29):
			c.erase_px(x, y)
	c.line(4, 4, 27, 27, s["base"], 5, H_PANEL)
	c.line(27, 4, 4, 27, s["base"], 5, H_PANEL)
	c.line(4, 4, 27, 27, s["light"], 1, H_RAISED)
	c.line(27, 4, 4, 27, s["light"], 1, H_RAISED)
	outline_alpha_edges(c, OUTLINE, H_OUTLINE)
	# centre hub
	c.disc(15.5, 15.5, 6.5, OUTLINE, H_OUTLINE)
	c.disc(15.5, 15.5, 5.5, ArtStyle.METAL_DARK, H_RAISED)
	c.disc(15.5, 15.5, 4.2, ArtStyle.METAL, H_RAISED)
	c.disc(15.5, 15.5, 2.2, ArtStyle.METAL_LIGHT, H_HIGH)
	c.px(15, 15, ArtStyle.WHITE, H_HIGH)

static func _glass(c: PixelCanvas, key: String) -> void:
	var gs: Dictionary = ArtStyle.suit(key)
	var fr: Dictionary = ArtStyle.suit("dark")
	frame(c, 0, 0, 32, 32, fr)
	# recessed glass pane
	c.outline(4, 4, 24, 24, OUTLINE, H_RECESS)
	c.fill(5, 5, 22, 22, gs["base"], H_RECESS)
	# darker lower-right and lighter upper-left gradient bands (flat heights keep it glassy)
	for y in range(5, 27):
		for x in range(5, 27):
			var t: float = float((x - 5) + (y - 5)) / 42.0
			if t > 0.62:
				c.px(x, y, ArtStyle.mixc(gs["base"], gs["dark"], clampf((t - 0.62) * 2.4, 0.0, 0.85)), H_RECESS)
			elif t < 0.22:
				c.px(x, y, ArtStyle.mixc(gs["base"], gs["light"], (0.22 - t) * 2.2), H_RECESS)
	# diagonal glints clipped to the pane
	for y in range(5, 27):
		for x in range(5, 27):
			var d: int = x - y
			if d == 4 or d == 5:
				c.px(x, y, gs["light"], H_RECESS)
			elif d == 9 or d == 10:
				c.px(x, y, ArtStyle.lighten(gs["base"], 0.45), H_RECESS)
	# pane inner top highlight
	c.fill(5, 5, 22, 1, ArtStyle.lighten(gs["base"], 0.3), H_RECESS)
	# frame bolts
	rivet(c, 2, 2)
	rivet(c, 28, 2)
	rivet(c, 2, 28)
	rivet(c, 28, 28)

# ================================================================== propulsion

static func _thruster_s(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	var ramp: Array = ArtStyle.ramp("engine")
	frame(c, 0, 0, 32, 32, s)
	# dark recessed engine bay
	c.outline(4, 4, 24, 24, s["deep"], H_RECESS)
	# nozzle bell on the left: opening y=6..25 at x=2, throat y=11..20 at x=11
	c.poly(PackedVector2Array([Vector2(2, 6), Vector2(12, 11), Vector2(12, 21), Vector2(2, 26)]), OUTLINE, H_RECESS)
	c.hot_ellipse(4.2, 16.0, 2.4, 8.0, ramp, H_RECESS)
	c.ellipse(3.4, 16.0, 1.2, 5.6, ramp[0], H_RECESS)
	c.glow_ellipse(3.4, 16.0, 1.2, 5.6, ArtStyle.WHITE)
	# bell rims (top lit, bottom shaded)
	c.poly(PackedVector2Array([Vector2(2, 4), Vector2(4, 4), Vector2(13, 10), Vector2(13, 12), Vector2(2, 8)]), s["light"], H_RAISED)
	c.poly(PackedVector2Array([Vector2(2, 27), Vector2(4, 27), Vector2(13, 21), Vector2(13, 19), Vector2(2, 23)]), s["dark"], H_RAISED)
	c.fill(2, 8, 2, 1, s["base"], H_RAISED)
	c.fill(2, 22, 2, 1, s["deep"], H_RAISED)
	# throat collar
	c.fill(12, 10, 3, 12, OUTLINE, H_RAISED)
	c.fill(13, 11, 1, 10, ArtStyle.METAL_DARK, H_RAISED)
	rivet(c, 13, 12)
	rivet(c, 13, 19)
	# engine casing
	block(c, 15, 8, 12, 16, s, H_RAISED)
	c.fill(15, 8, 12, 1, s["light"], H_HIGH)
	# cooling bands
	c.fill(18, 8, 2, 16, s["dark"], H_HIGH)
	c.fill(23, 8, 2, 16, s["dark"], H_HIGH)
	c.px(18, 8, s["light"], H_HIGH)
	c.px(23, 8, s["light"], H_HIGH)
	# fuel pipe top & bottom
	c.fill(15, 5, 12, 2, ArtStyle.METAL_DARK, H_RAISED)
	c.fill(15, 5, 12, 1, ArtStyle.METAL, H_RAISED)
	c.fill(15, 25, 12, 2, ArtStyle.METAL_DARK, H_RAISED)
	c.fill(15, 26, 12, 1, ArtStyle.METAL_DEEP, H_RAISED)
	# glowing small core window (non-emissive indicator stays dark orange)
	c.fill(20, 13, 2, 6, OUTLINE, H_PANEL)
	c.fill(20, 14, 2, 4, s["light"], H_PANEL)
	# right mounting plate
	block(c, 27, 6, 3, 20, ArtStyle.suit("dark"), H_RAISED)
	rivet(c, 28, 8)
	rivet(c, 28, 22)
	rivet(c, 28, 15)

static func _thruster_m(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	var ramp: Array = ArtStyle.ramp("engine")
	frame(c, 0, 0, 32, 32, s)
	c.outline(4, 4, 24, 24, s["deep"], H_RECESS)
	# big bell: opening y=3..28 at x=2, throat y=8..23 at x=11
	c.poly(PackedVector2Array([Vector2(2, 4), Vector2(11, 8), Vector2(11, 24), Vector2(2, 28)]), OUTLINE, H_RECESS)
	c.hot_ellipse(4.6, 16.0, 2.8, 10.5, ramp, H_RECESS)
	c.ellipse(3.6, 16.0, 1.4, 7.6, ramp[0], H_RECESS)
	c.glow_ellipse(3.6, 16.0, 1.4, 7.6, ArtStyle.WHITE)
	# bell walls
	c.poly(PackedVector2Array([Vector2(2, 2), Vector2(5, 2), Vector2(13, 7), Vector2(13, 10), Vector2(2, 6)]), s["light"], H_RAISED)
	c.poly(PackedVector2Array([Vector2(2, 29), Vector2(5, 29), Vector2(13, 24), Vector2(13, 21), Vector2(2, 25)]), s["dark"], H_RAISED)
	c.fill(2, 6, 3, 2, s["base"], H_RAISED)
	c.fill(2, 24, 3, 2, s["deep"], H_RAISED)
	c.line(3, 3, 12, 8, s["light"], 1, H_HIGH)
	# throat collar
	c.fill(11, 7, 4, 18, OUTLINE, H_RAISED)
	c.fill(12, 8, 2, 16, ArtStyle.METAL_DARK, H_RAISED)
	rivet(c, 12, 10)
	rivet(c, 12, 16)
	rivet(c, 12, 21)
	# casing
	block(c, 15, 6, 11, 20, s, H_RAISED)
	# three heavy cooling ribs
	for rx in [18, 22]:
		c.fill(rx, 6, 2, 20, s["dark"], H_HIGH)
		c.fill(rx, 6, 1, 20, s["light"], H_HIGH)
	# heat fins top & bottom
	for i in 4:
		c.fill(16 + i * 3, 9, 2, 3, OUTLINE, H_RECESS)
		c.fill(16 + i * 3, 20, 2, 3, OUTLINE, H_RECESS)
	# central turbine hub
	c.disc(22.5, 15.5, 4.0, OUTLINE, H_HIGH)
	c.disc(22.5, 15.5, 3.0, ArtStyle.METAL, H_HIGH)
	c.disc(22.5, 15.5, 1.4, s["light"], H_HIGH)
	# pipes
	c.fill(15, 3, 11, 3, ArtStyle.METAL_DARK, H_RAISED)
	c.fill(15, 3, 11, 1, ArtStyle.METAL, H_RAISED)
	c.fill(15, 26, 11, 3, ArtStyle.METAL_DARK, H_RAISED)
	c.fill(15, 28, 11, 1, ArtStyle.METAL_DEEP, H_RAISED)
	# mounting plate
	block(c, 27, 5, 3, 22, ArtStyle.suit("dark"), H_RAISED)
	rivet(c, 28, 7)
	rivet(c, 28, 15)
	rivet(c, 28, 24)

static func _thruster_l(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	var ramp: Array = ArtStyle.ramp("engine")
	frame(c, 0, 0, 64, 64, s, H_BASE, 2)
	c.outline(5, 5, 54, 54, s["deep"], H_RECESS)
	# huge nozzle bell: opening y=8..55 at x=3, throat y=20..43 at x=24
	c.poly(PackedVector2Array([Vector2(3, 9), Vector2(24, 20), Vector2(24, 44), Vector2(3, 55)]), OUTLINE, H_RECESS)
	c.hot_ellipse(7.5, 32.0, 5.0, 19.5, ramp, H_RECESS)
	c.ellipse(6.0, 32.0, 2.6, 14.0, ramp[0], H_RECESS)
	c.glow_ellipse(6.0, 32.0, 2.6, 14.0, ArtStyle.WHITE)
	# bell walls
	c.poly(PackedVector2Array([Vector2(3, 5), Vector2(8, 6), Vector2(27, 18), Vector2(27, 24), Vector2(3, 11)]), s["light"], H_RAISED)
	c.poly(PackedVector2Array([Vector2(3, 58), Vector2(8, 57), Vector2(27, 45), Vector2(27, 39), Vector2(3, 52)]), s["dark"], H_RAISED)
	c.line(4, 6, 26, 19, s["light"], 1, H_HIGH)
	c.line(4, 57, 26, 44, s["deep"], 1, H_RAISED)
	c.poly(PackedVector2Array([Vector2(3, 11), Vector2(6, 12), Vector2(6, 15), Vector2(3, 14)]), s["base"], H_RAISED)
	c.poly(PackedVector2Array([Vector2(3, 52), Vector2(6, 51), Vector2(6, 48), Vector2(3, 49)]), s["base"], H_RAISED)
	# throat collar
	c.fill(24, 18, 5, 28, OUTLINE, H_RAISED)
	c.fill(25, 19, 3, 26, ArtStyle.METAL_DARK, H_RAISED)
	c.fill(25, 19, 1, 26, ArtStyle.METAL, H_RAISED)
	for by in [22, 31, 40]:
		rivet(c, 26, by)
	# main engine block
	block(c, 30, 12, 28, 40, s, H_RAISED)
	c.fill(30, 12, 28, 2, s["light"], H_HIGH)
	# cooling ribs
	for rx in [34, 42, 50]:
		c.fill(rx, 13, 3, 38, s["dark"], H_HIGH)
		c.fill(rx, 13, 1, 38, s["light"], H_HIGH)
		c.fill(rx + 2, 13, 1, 38, s["deep"], H_HIGH)
	# top and bottom pipe runs
	c.fill(30, 6, 28, 4, ArtStyle.METAL_DARK, H_RAISED)
	c.fill(30, 6, 28, 1, ArtStyle.METAL, H_RAISED)
	c.fill(30, 54, 28, 4, ArtStyle.METAL_DARK, H_RAISED)
	c.fill(30, 57, 28, 1, ArtStyle.METAL_DEEP, H_RAISED)
	for cx in [33, 41, 49, 56]:
		c.fill(cx, 5, 2, 6, ArtStyle.METAL, H_HIGH)
		c.fill(cx, 53, 2, 6, ArtStyle.METAL, H_HIGH)
	# central turbine housing
	c.disc(43.5, 32.0, 11.5, OUTLINE, H_HIGH)
	c.disc(43.5, 32.0, 10.5, ArtStyle.METAL_DARK, H_RAISED)
	c.disc(43.5, 32.0, 8.5, ArtStyle.METAL, H_RAISED)
	c.ring(43.5, 32.0, 6.0, 6.0, 1.5, ArtStyle.METAL_DEEP, H_RECESS)
	c.disc(43.5, 32.0, 4.0, s["deep"], H_RECESS)
	c.disc(43.5, 32.0, 2.2, s["light"], H_HIGH)
	arc(c, 43.5, 32.0, 10.5, 9.2, 180, 270, ArtStyle.METAL_LIGHT, H_HIGH)
	for ang: float in [0.0, 90.0, 180.0, 270.0]:
		var a: float = deg_to_rad(ang + 45.0)
		rivet(c, int(round(43.5 + cos(a) * 9.6)) - 1, int(round(32.0 + sin(a) * 9.6)) - 1)
	# mounting flange on the right
	c.fill(58, 10, 4, 44, OUTLINE, H_RAISED)
	c.fill(59, 11, 2, 42, ArtStyle.METAL_DARK, H_RAISED)
	c.fill(59, 11, 1, 42, ArtStyle.METAL, H_RAISED)
	for by2 in [14, 24, 32, 40, 50]:
		c.px(60, by2, ArtStyle.METAL_LIGHT, H_BOLT)
	# hazard flashes on the casing top
	hazard_diag(c, 31, 12, 4, 3, 2, H_PANEL)

static func _rcs(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	var st: Dictionary = ArtStyle.suit("dark")
	frame(c, 0, 0, 32, 32, s)
	c.outline(4, 4, 24, 24, s["deep"], H_RECESS)
	c.fill(5, 5, 22, 22, ArtStyle.METAL_DEEP, H_RECESS)
	# four outward nozzles
	c.poly(PackedVector2Array([Vector2(4, 9), Vector2(12, 13), Vector2(12, 19), Vector2(4, 23)]), OUTLINE, H_RAISED)
	c.poly(PackedVector2Array([Vector2(4, 10), Vector2(11, 14), Vector2(11, 15), Vector2(4, 12)]), s["light"], H_RAISED)
	c.poly(PackedVector2Array([Vector2(4, 22), Vector2(11, 18), Vector2(11, 17), Vector2(4, 20)]), s["dark"], H_RAISED)
	c.fill(5, 14, 3, 4, s["base"], H_RECESS)
	c.poly(PackedVector2Array([Vector2(28, 9), Vector2(20, 13), Vector2(20, 19), Vector2(28, 23)]), OUTLINE, H_RAISED)
	c.poly(PackedVector2Array([Vector2(28, 10), Vector2(21, 14), Vector2(21, 15), Vector2(28, 12)]), s["light"], H_RAISED)
	c.poly(PackedVector2Array([Vector2(28, 22), Vector2(21, 18), Vector2(21, 17), Vector2(28, 20)]), s["dark"], H_RAISED)
	c.fill(24, 14, 3, 4, s["base"], H_RECESS)
	c.poly(PackedVector2Array([Vector2(9, 4), Vector2(13, 12), Vector2(19, 12), Vector2(23, 4)]), OUTLINE, H_RAISED)
	c.poly(PackedVector2Array([Vector2(10, 4), Vector2(14, 11), Vector2(15, 11), Vector2(12, 4)]), s["light"], H_RAISED)
	c.poly(PackedVector2Array([Vector2(22, 4), Vector2(18, 11), Vector2(17, 11), Vector2(20, 4)]), s["dark"], H_RAISED)
	c.fill(14, 5, 4, 3, s["base"], H_RECESS)
	c.poly(PackedVector2Array([Vector2(9, 28), Vector2(13, 20), Vector2(19, 20), Vector2(23, 28)]), OUTLINE, H_RAISED)
	c.poly(PackedVector2Array([Vector2(10, 28), Vector2(14, 21), Vector2(15, 21), Vector2(12, 28)]), s["light"], H_RAISED)
	c.poly(PackedVector2Array([Vector2(22, 28), Vector2(18, 21), Vector2(17, 21), Vector2(20, 28)]), s["dark"], H_RAISED)
	c.fill(14, 24, 4, 3, s["base"], H_RECESS)
	# central hub
	c.disc(15.5, 15.5, 8.0, OUTLINE, H_HIGH)
	c.disc(15.5, 15.5, 7.0, ArtStyle.METAL_DARK, H_RAISED)
	c.disc(15.5, 15.5, 5.5, ArtStyle.METAL, H_RAISED)
	c.disc(15.5, 15.5, 3.2, s["base"], H_HIGH)
	c.disc(15.5, 15.5, 1.5, s["light"], H_HIGH)
	arc(c, 15.5, 15.5, 7.0, 5.8, 180, 270, ArtStyle.METAL_LIGHT, H_HIGH)

static func _gyro(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	frame(c, 0, 0, 32, 32, s)
	c.outline(4, 4, 24, 24, OUTLINE, H_RECESS)
	c.fill(5, 5, 22, 22, s["deep"], H_RECESS)
	# outer housing ring
	c.disc(15.5, 15.5, 11.5, OUTLINE, H_HIGH)
	c.disc(15.5, 15.5, 10.5, s["dark"], H_RAISED)
	c.disc(15.5, 15.5, 9.5, s["base"], H_RAISED)
	arc(c, 15.5, 15.5, 10.5, 8.6, 180, 280, s["light"], H_HIGH)
	# ticks on the housing
	for ang: float in [0.0, 90.0, 180.0, 270.0]:
		var a: float = deg_to_rad(ang)
		var tx: int = int(round(15.5 + cos(a) * 9.6))
		var ty: int = int(round(15.5 + sin(a) * 9.6))
		c.fill(tx - 1, ty - 1, 2, 2, s["light"], H_HIGH)
	# inner well
	c.disc(15.5, 15.5, 7.6, OUTLINE, H_RECESS)
	c.disc(15.5, 15.5, 6.6, s["deep"], H_RECESS)
	# spinning flywheel
	c.disc(15.5, 15.5, 5.6, ArtStyle.METAL_DARK, H_RAISED)
	c.disc(15.5, 15.5, 4.6, ArtStyle.METAL, H_RAISED)
	c.disc(15.5, 15.5, 3.2, s["base"], H_RAISED)
	for ang2: float in [30.0, 150.0, 270.0]:
		var a2: float = deg_to_rad(ang2)
		c.line(15, 15, int(round(15.5 + cos(a2) * 5.0)), int(round(15.5 + sin(a2) * 5.0)), ArtStyle.METAL_LIGHT, 1, H_HIGH)
	c.disc(15.5, 15.5, 2.2, ArtStyle.METAL_LIGHT, H_HIGH)
	c.px(15, 15, ArtStyle.WHITE, H_HIGH)

static func _cruise(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	var ramp: Array = ArtStyle.ramp("engine")
	frame(c, 0, 0, 64, 64, s, H_BASE, 2)
	c.outline(5, 5, 54, 54, s["deep"], H_RECESS)
	c.fill(6, 6, 52, 52, Color(0.16, 0.11, 0.12), H_RECESS)
	# nozzle bell (left)
	c.poly(PackedVector2Array([Vector2(3, 19), Vector2(15, 24), Vector2(15, 40), Vector2(3, 45)]), OUTLINE, H_RECESS)
	c.hot_ellipse(6.0, 32.0, 3.0, 11.5, ramp, H_RECESS)
	c.ellipse(4.8, 32.0, 1.4, 8.0, ramp[0], H_RECESS)
	c.glow_ellipse(4.8, 32.0, 1.4, 8.0, ArtStyle.WHITE)
	c.poly(PackedVector2Array([Vector2(3, 16), Vector2(7, 18), Vector2(16, 23), Vector2(16, 25), Vector2(3, 20)]), s["light"], H_RAISED)
	c.poly(PackedVector2Array([Vector2(3, 47), Vector2(7, 46), Vector2(16, 41), Vector2(16, 39), Vector2(3, 43)]), s["dark"], H_RAISED)
	c.fill(15, 22, 4, 20, OUTLINE, H_RAISED)
	c.fill(16, 23, 2, 18, ArtStyle.METAL_DARK, H_RAISED)
	rivet(c, 16, 25)
	rivet(c, 16, 32)
	rivet(c, 16, 38)
	# stabiliser fins
	c.poly(PackedVector2Array([Vector2(21, 9), Vector2(24, 9), Vector2(48, 17), Vector2(48, 20), Vector2(21, 13)]), OUTLINE, H_RAISED)
	c.poly(PackedVector2Array([Vector2(22, 10), Vector2(24, 10), Vector2(47, 17.5), Vector2(47, 19), Vector2(22, 12.5)]), ArtStyle.METAL_DARK, H_RAISED)
	c.line(23, 10, 46, 18, ArtStyle.METAL, 1, H_HIGH)
	c.poly(PackedVector2Array([Vector2(21, 54), Vector2(24, 54), Vector2(48, 46), Vector2(48, 43), Vector2(21, 50)]), OUTLINE, H_RAISED)
	c.poly(PackedVector2Array([Vector2(22, 53), Vector2(24, 53), Vector2(47, 45.5), Vector2(47, 44), Vector2(22, 51.5)]), ArtStyle.METAL_DARK, H_RAISED)
	c.line(23, 53, 46, 45, ArtStyle.METAL_DEEP, 1, H_RAISED)
	# sleek main body
	c.poly(PackedVector2Array([Vector2(17, 17), Vector2(23, 15), Vector2(49, 20), Vector2(59, 29), Vector2(61, 32), Vector2(59, 35), Vector2(49, 44), Vector2(23, 49), Vector2(17, 47)]), OUTLINE, H_RAISED)
	c.poly(PackedVector2Array([Vector2(18, 19), Vector2(23, 17), Vector2(48, 21.5), Vector2(57, 29), Vector2(59, 32), Vector2(57, 35), Vector2(48, 42.5), Vector2(23, 47), Vector2(18, 45)]), s["base"], H_RAISED)
	c.line(19, 19, 47, 22, s["light"], 1, H_HIGH)
	c.line(19, 45, 47, 41, s["dark"], 1, H_RAISED)
	# glowing speed chevrons on the hull
	for k in 2:
		var ox: int = 25 + k * 9
		var col: Color = ramp[0] if k == 0 else ramp[1]
		c.line(ox, 22, ox + 7, 32, col, 2, H_HIGH)
		c.line(ox, 41, ox + 7, 32, col, 2, H_HIGH)
		c.glow_line(ox, 22, ox + 7, 32, col, 2)
		c.glow_line(ox, 41, ox + 7, 32, col, 2)
	# nose emitter slot (glowing)
	c.poly(PackedVector2Array([Vector2(51, 25), Vector2(58, 29), Vector2(60, 32), Vector2(58, 35), Vector2(51, 39)]), OUTLINE, H_RAISED)
	c.poly(PackedVector2Array([Vector2(53, 27), Vector2(57, 30), Vector2(58, 32), Vector2(57, 34), Vector2(53, 37)]), ramp[1], H_HIGH)
	c.glow_fill(53, 29, 4, 6, ramp[1])
	c.glow_fill(55, 31, 2, 2, ramp[0])
	c.fill(55, 31, 2, 2, ramp[0], H_HIGH)
	# intake slits on the body flank
	for sy in [26, 29, 34, 37]:
		c.fill(19, sy, 4, 1, s["dark"], H_PANEL)
	# hull bolts
	rivet(c, 21, 22)
	rivet(c, 21, 42)
	rivet(c, 46, 24)
	rivet(c, 46, 39)
	# hazard corner flashes on the frame
	hazard_diag(c, 5, 5, 5, 3, 2, H_PANEL)
	hazard_diag(c, 54, 56, 5, 3, 2, H_PANEL)

static func _warp(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	var ramp: Array = ArtStyle.ramp("warp")
	frame(c, 0, 0, 64, 64, s, H_BASE, 2)
	c.outline(5, 5, 54, 54, s["deep"], H_RECESS)
	c.fill(6, 6, 52, 52, Color(0.1, 0.08, 0.18), H_RECESS)
	# diagonal support struts
	for p: Vector2 in [Vector2(8, 8), Vector2(55, 8), Vector2(8, 55), Vector2(55, 55)]:
		var q: Vector2 = Vector2(32, 32) + (p - Vector2(32, 32)).normalized() * 20.0
		c.line(int(p.x), int(p.y), int(q.x), int(q.y), OUTLINE, 7, H_OUTLINE)
		c.line(int(p.x), int(p.y), int(q.x), int(q.y), ArtStyle.METAL_DARK, 5, H_RAISED)
		c.line(int(p.x), int(p.y), int(q.x), int(q.y), ArtStyle.METAL, 1, H_HIGH)
	# containment ring
	c.disc(31.5, 31.5, 25.0, OUTLINE, H_HIGH)
	c.disc(31.5, 31.5, 24.0, s["dark"], H_RAISED)
	c.disc(31.5, 31.5, 22.8, s["base"], H_RAISED)
	arc(c, 31.5, 31.5, 24.0, 22.0, 185, 275, s["light"], H_HIGH)
	arc(c, 31.5, 31.5, 23.5, 21.0, 5, 85, s["deep"], H_RAISED)
	# inner well
	c.disc(31.5, 31.5, 18.0, OUTLINE, H_RECESS)
	c.disc(31.5, 31.5, 17.0, s["deep"], H_RECESS)
	# glowing field rings
	c.ring(31.5, 31.5, 15.0, 15.0, 3.0, ramp[1], H_RECESS)
	c.glow_ring(31.5, 31.5, 15.0, 15.0, 3.0, ramp[1])
	c.ring(31.5, 31.5, 15.0, 15.0, 1.0, ramp[0], H_RECESS)
	c.glow_ring(31.5, 31.5, 15.0, 15.0, 1.0, ramp[0])
	c.disc(31.5, 31.5, 11.5, OUTLINE, H_RECESS)
	c.disc(31.5, 31.5, 10.5, s["deep"], H_RECESS)
	c.hot_disc(31.5, 31.5, 8.2, ramp, H_HIGH)
	# 4 coil clamps at N/E/S/W
	for ang: float in [0.0, 90.0, 180.0, 270.0]:
		var a: float = deg_to_rad(ang)
		var cx: float = 31.5 + cos(a) * 20.8
		var cy: float = 31.5 + sin(a) * 20.8
		var bx: int = int(round(cx - 5.5))
		var by: int = int(round(cy - 5.5))
		rrect(c, bx, by, 11, 11, OUTLINE, H_HIGH, 2)
		raised_rrect(c, bx + 1, by + 1, 9, 9, ArtStyle.METAL_DARK, H_RAISED, 1)
		raised_rrect(c, bx + 2, by + 2, 7, 7, ArtStyle.METAL, H_RAISED, 1)
		bolt(c, bx + 3, by + 3, H_HIGH)
	# small glowing vents in the corners
	for p2: Vector2 in [Vector2(9, 9), Vector2(54, 9), Vector2(9, 54), Vector2(54, 54)]:
		c.hot_px(int(p2.x), int(p2.y), ramp[2], H_HIGH)
		c.hot_px(int(p2.x) + 1, int(p2.y) + 1, ramp[1], H_HIGH)

static func _warp2(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	var ramp: Array = ArtStyle.ramp("warp")
	frame(c, 0, 0, 64, 64, s, H_BASE, 2)
	c.outline(5, 5, 54, 54, s["deep"], H_RECESS)
	c.fill(6, 6, 52, 52, Color(0.08, 0.07, 0.16), H_RECESS)
	# gold-rimmed X struts
	for p: Vector2 in [Vector2(8, 8), Vector2(55, 8), Vector2(8, 55), Vector2(55, 55)]:
		var q: Vector2 = Vector2(32, 32) + (p - Vector2(32, 32)).normalized() * 18.0
		c.line(int(p.x), int(p.y), int(q.x), int(q.y), OUTLINE, 8, H_OUTLINE)
		c.line(int(p.x), int(p.y), int(q.x), int(q.y), ArtStyle.darken(ArtStyle.GOLD, 0.35), 6, H_RAISED)
		c.line(int(p.x), int(p.y), int(q.x), int(q.y), ArtStyle.GOLD, 2, H_HIGH)
	# big outer ring in lantern alloy (gold)
	c.disc(31.5, 31.5, 26.0, OUTLINE, H_HIGH)
	c.disc(31.5, 31.5, 25.0, ArtStyle.darken(ArtStyle.GOLD, 0.45), H_RAISED)
	c.disc(31.5, 31.5, 24.0, ArtStyle.darken(ArtStyle.GOLD, 0.2), H_RAISED)
	c.disc(31.5, 31.5, 23.0, ArtStyle.GOLD, H_RAISED)
	arc(c, 31.5, 31.5, 25.0, 22.5, 185, 275, ArtStyle.lighten(ArtStyle.GOLD, 0.35), H_HIGH)
	arc(c, 31.5, 31.5, 23.0, 22.0, 5, 85, ArtStyle.darken(ArtStyle.GOLD, 0.4), H_RAISED)
	# inner well
	c.disc(31.5, 31.5, 17.0, OUTLINE, H_RECESS)
	c.disc(31.5, 31.5, 16.0, s["deep"], H_RECESS)
	# double glowing rings + big core
	c.ring(31.5, 31.5, 15.0, 15.0, 2.6, ramp[1], H_RECESS)
	c.glow_ring(31.5, 31.5, 15.0, 15.0, 2.6, ramp[1])
	c.ring(31.5, 31.5, 15.0, 15.0, 0.9, ramp[0], H_RECESS)
	c.glow_ring(31.5, 31.5, 15.0, 15.0, 0.9, ramp[0])
	c.ring(31.5, 31.5, 11.0, 11.0, 1.8, Color(0.55, 0.9, 1.0), H_RECESS)
	c.glow_ring(31.5, 31.5, 11.0, 11.0, 1.8, ArtStyle.ramp("arc")[1])
	c.disc(31.5, 31.5, 8.6, OUTLINE, H_RECESS)
	c.hot_disc(31.5, 31.5, 7.6, ramp, H_HIGH)
	# 4 diagonal gold clamps + 4 cardinal emitter dots
	for ang: float in [45.0, 135.0, 225.0, 315.0]:
		var a: float = deg_to_rad(ang)
		var cx: float = 31.5 + cos(a) * 21.5
		var cy: float = 31.5 + sin(a) * 21.5
		var bx: int = int(round(cx - 5.0))
		var by: int = int(round(cy - 5.0))
		rrect(c, bx, by, 10, 10, OUTLINE, H_HIGH, 2)
		raised_rrect(c, bx + 1, by + 1, 8, 8, ArtStyle.darken(ArtStyle.GOLD, 0.3), H_RAISED, 1)
		raised_rrect(c, bx + 2, by + 2, 6, 6, ArtStyle.METAL, H_RAISED, 1)
		bolt(c, bx + 3, by + 3, H_HIGH)
	for ang2: float in [0.0, 90.0, 180.0, 270.0]:
		var a2: float = deg_to_rad(ang2)
		var nx: float = 31.5 + cos(a2) * 21.0
		var ny: float = 31.5 + sin(a2) * 21.0
		c.hot_disc(nx, ny, 2.6, ArtStyle.ramp("arc"), H_HIGH)

static func _tank(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	frame(c, 0, 0, 32, 32, s)
	c.outline(4, 4, 24, 24, s["deep"], H_RECESS)
	c.fill(5, 5, 22, 22, Color(0.11, 0.13, 0.08), H_RECESS)
	# cylindrical tank body
	raised_rrect(c, 5, 5, 20, 22, s["base"], H_RAISED, 4)
	# cylinder shading
	c.fill(7, 7, 3, 18, ArtStyle.lighten(s["base"], 0.38), H_RAISED)
	c.fill(10, 7, 1, 18, ArtStyle.lighten(s["base"], 0.2), H_RAISED)
	c.fill(20, 7, 3, 18, ArtStyle.darken(s["base"], 0.32), H_RAISED)
	c.fill(23, 9, 1, 14, s["dark"], H_RAISED)
	# straps
	for sx in [8, 19]:
		c.fill(sx, 4, 3, 23, OUTLINE, H_HIGH)
		c.fill(sx + 1, 5, 1, 21, ArtStyle.METAL, H_HIGH)
	c.fill(8, 4, 3, 1, ArtStyle.INK, H_RECESS)
	# gauge window between straps
	rrect(c, 12, 12, 6, 9, OUTLINE, H_PANEL, 1)
	c.fill(13, 13, 4, 7, Color(0.1, 0.09, 0.07), H_PANEL)
	c.fill(13, 16, 4, 4, Color(1.0, 0.72, 0.25), H_PANEL)
	c.fill(13, 16, 4, 1, Color(1.0, 0.9, 0.55), H_PANEL)
	c.px(14, 18, ArtStyle.WHITE, H_PANEL)
	# buckles
	for bx in [7, 18]:
		c.fill(bx, 15, 5, 4, ArtStyle.METAL_LIGHT, H_HIGH)
		c.fill(bx + 1, 16, 3, 2, ArtStyle.METAL_DARK, H_HIGH)
	# filler cap on the right
	rrect(c, 25, 11, 4, 10, OUTLINE, H_HIGH, 1)
	c.fill(26, 12, 2, 8, ArtStyle.METAL, H_HIGH)
	c.fill(26, 12, 2, 1, ArtStyle.METAL_LIGHT, H_HIGH)
	c.px(26, 15, ArtStyle.HAZARD_Y, H_HIGH)
	c.px(27, 15, ArtStyle.HAZARD_Y, H_HIGH)
	rivet(c, 6, 6)
	rivet(c, 24, 6)
	rivet(c, 6, 24)
	rivet(c, 24, 24)

static func _tank_l(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	frame(c, 0, 0, 64, 32, s)
	c.outline(4, 4, 56, 24, s["deep"], H_RECESS)
	c.fill(5, 5, 54, 22, Color(0.11, 0.13, 0.08), H_RECESS)
	# long horizontal tank
	raised_rrect(c, 5, 5, 45, 22, s["base"], H_RAISED, 7)
	c.fill(8, 6, 38, 3, ArtStyle.lighten(s["base"], 0.38), H_RAISED)
	c.fill(8, 9, 38, 1, ArtStyle.lighten(s["base"], 0.16), H_RAISED)
	c.fill(8, 22, 38, 3, ArtStyle.darken(s["base"], 0.3), H_RAISED)
	c.fill(8, 25, 38, 1, s["dark"], H_RAISED)
	# end domes shading
	c.fill(6, 10, 2, 12, ArtStyle.lighten(s["base"], 0.12), H_RAISED)
	c.fill(47, 10, 2, 12, ArtStyle.darken(s["base"], 0.2), H_RAISED)
	# straps
	for sx in [16, 37]:
		c.fill(sx, 4, 4, 24, OUTLINE, H_HIGH)
		c.fill(sx + 1, 5, 2, 22, ArtStyle.METAL_DARK, H_HIGH)
		c.fill(sx + 1, 5, 1, 22, ArtStyle.METAL_LIGHT, H_HIGH)
		# buckle
		c.fill(sx - 1, 14, 6, 5, ArtStyle.METAL_LIGHT, H_HIGH)
		c.fill(sx, 15, 4, 3, ArtStyle.METAL_DARK, H_HIGH)
		c.px(sx + 1, 16, ArtStyle.INK, H_HIGH)
	# gauge between straps
	rrect(c, 23, 10, 11, 12, OUTLINE, H_HIGH, 2)
	c.fill(24, 11, 9, 10, Color(0.09, 0.09, 0.07), H_RAISED)
	for i in 4:
		var bh: int = 3 + i * 2
		c.fill(25 + i * 2, 20 - bh, 1, bh, Color(1.0, 0.72, 0.25), H_RAISED)
		c.px(25 + i * 2, 20 - bh, Color(1.0, 0.93, 0.62), H_RAISED)
	c.fill(25, 20, 7, 1, s["dark"], H_RAISED)
	# filler valve on top
	rrect(c, 42, 3, 6, 5, OUTLINE, H_HIGH, 1)
	c.fill(43, 4, 4, 3, ArtStyle.METAL, H_HIGH)
	c.fill(43, 4, 4, 1, ArtStyle.METAL_LIGHT, H_HIGH)
	# rear pipe and cap at right
	c.fill(50, 14, 3, 4, ArtStyle.METAL_DARK, H_RAISED)
	c.fill(50, 14, 3, 1, ArtStyle.METAL, H_RAISED)
	rrect(c, 53, 9, 7, 14, OUTLINE, H_HIGH, 2)
	raised_rrect(c, 54, 10, 5, 12, ArtStyle.METAL_DARK, H_RAISED, 2)
	hazard_v(c, 55, 12, 3, 8, 2, H_RAISED)
	# label plate
	c.fill(8, 14, 5, 4, ArtStyle.lighten(s["base"], 0.55), H_HIGH)
	c.fill(9, 15, 3, 2, s["deep"], H_HIGH)
	rivet(c, 7, 7)

static func _scoop(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	frame(c, 0, 0, 32, 32, s)
	c.outline(4, 4, 24, 24, s["deep"], H_RECESS)
	c.fill(5, 5, 22, 22, Color(0.07, 0.13, 0.1), H_RECESS)
	# accumulator tank on the left
	raised_rrect(c, 5, 7, 10, 18, s["base"], H_RAISED, 3)
	c.fill(7, 9, 2, 14, ArtStyle.lighten(s["base"], 0.35), H_RAISED)
	for sy in [11, 19]:
		c.fill(5, sy, 10, 2, s["dark"], H_HIGH)
		c.fill(5, sy, 10, 1, OUTLINE, H_HIGH)
	# gauge
	c.fill(10, 14, 3, 4, OUTLINE, H_PANEL)
	c.fill(11, 15, 1, 2, ArtStyle.HAZARD_Y, H_PANEL)
	# feed pipe
	c.fill(15, 14, 4, 4, OUTLINE, H_RAISED)
	c.fill(15, 15, 3, 2, ArtStyle.METAL, H_RAISED)
	# flared scoop funnel opening toward +X
	c.poly(PackedVector2Array([Vector2(15, 10), Vector2(29, 4), Vector2(29, 27), Vector2(15, 21)]), OUTLINE, H_RAISED)
	c.poly(PackedVector2Array([Vector2(16, 11), Vector2(28, 6), Vector2(28, 25), Vector2(16, 20)]), s["base"], H_RAISED)
	c.poly(PackedVector2Array([Vector2(16, 10), Vector2(28, 5), Vector2(28, 7), Vector2(17, 11)]), s["light"], H_HIGH)
	c.poly(PackedVector2Array([Vector2(17, 20), Vector2(28, 25), Vector2(28, 27), Vector2(16, 21)]), s["dark"], H_RAISED)
	# dark mouth + mesh screen
	c.poly(PackedVector2Array([Vector2(18, 12), Vector2(27, 8), Vector2(27, 23), Vector2(18, 19)]), Color(0.05, 0.08, 0.09), H_RECESS)
	for mx in [20, 23, 25]:
		var yt: float = 12.0 - float(mx - 18) * 4.0 / 9.0
		var yb: float = 19.0 + float(mx - 18) * 4.0 / 9.0
		c.line(mx, int(round(yt)) + 1, mx, int(round(yb)) - 1, s["dark"], 1, H_RECESS)
	c.line(19, 15, 26, 12, s["dark"], 1, H_RECESS)
	c.line(19, 17, 26, 20, s["dark"], 1, H_RECESS)
	# lip highlight
	c.line(26, 7, 26, 24, s["light"], 1, H_HIGH)

# ================================================================== power

static func _reactor_s(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	var ramp: Array = ArtStyle.ramp("power")
	frame(c, 0, 0, 32, 32, s)
	c.outline(4, 4, 24, 24, s["deep"], H_RECESS)
	c.fill(5, 5, 22, 22, Color(0.13, 0.1, 0.05), H_RECESS)
	# vent slits top & bottom
	for vx in [9, 13, 17, 21]:
		c.fill(vx, 5, 2, 2, OUTLINE, H_RECESS)
		c.fill(vx, 25, 2, 2, OUTLINE, H_RECESS)
	# reactor vessel
	c.disc(15.5, 15.5, 10.5, OUTLINE, H_HIGH)
	c.disc(15.5, 15.5, 9.5, ArtStyle.METAL_DARK, H_RAISED)
	c.disc(15.5, 15.5, 8.4, s["base"], H_RAISED)
	arc(c, 15.5, 15.5, 9.5, 7.8, 180, 275, s["light"], H_HIGH)
	arc(c, 15.5, 15.5, 9.0, 7.8, 10, 80, s["dark"], H_RAISED)
	c.disc(15.5, 15.5, 6.4, OUTLINE, H_RECESS)
	c.hot_disc(15.5, 15.5, 5.2, ramp, H_HIGH)
	# core cross-sparkle
	c.glow_fill(15, 14, 2, 2, ArtStyle.WHITE)
	c.fill(15, 14, 2, 2, ArtStyle.lighten(ramp[0], 0.4), H_HIGH)
	# clamp lugs
	for ang: float in [45.0, 135.0, 225.0, 315.0]:
		var a: float = deg_to_rad(ang)
		var lx: int = int(round(15.5 + cos(a) * 8.6)) - 1
		var ly: int = int(round(15.5 + sin(a) * 8.6)) - 1
		c.fill(lx, ly, 3, 3, OUTLINE, H_HIGH)
		c.fill(lx, ly, 2, 2, ArtStyle.METAL_LIGHT, H_HIGH)
	# hazard strip on the frame bottom
	hazard_v(c, 11, 28, 10, 1, 2, H_PANEL)

static func _reactor_l(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	var ramp: Array = ArtStyle.ramp("power")
	frame(c, 0, 0, 64, 64, s, H_BASE, 2)
	c.outline(5, 5, 54, 54, s["deep"], H_RECESS)
	c.fill(6, 6, 52, 52, Color(0.12, 0.09, 0.05), H_RECESS)
	# corner machinery and hazard flashes
	hazard_diag(c, 6, 6, 9, 4, 3, H_PANEL)
	hazard_diag(c, 49, 54, 9, 4, 3, H_PANEL)
	c.fill(8, 51, 14, 4, ArtStyle.METAL_DARK, H_RAISED)
	c.fill(8, 51, 14, 1, ArtStyle.METAL, H_RAISED)
	c.fill(42, 8, 14, 4, ArtStyle.METAL_DARK, H_RAISED)
	c.fill(42, 8, 14, 1, ArtStyle.METAL, H_RAISED)
	for bx in [9, 15, 20, 43, 48, 54]:
		c.px(bx, 52, ArtStyle.INK, H_RECESS)
		c.px(bx, 9, ArtStyle.INK, H_RECESS)
	# outer containment vessel
	c.disc(31.5, 31.5, 24.0, OUTLINE, H_HIGH)
	c.disc(31.5, 31.5, 23.0, ArtStyle.METAL_DARK, H_RAISED)
	c.disc(31.5, 31.5, 22.0, s["base"], H_RAISED)
	arc(c, 31.5, 31.5, 23.0, 20.2, 185, 275, s["light"], H_HIGH)
	arc(c, 31.5, 31.5, 22.0, 20.0, 5, 85, s["dark"], H_RAISED)
	c.ring(31.5, 31.5, 20.5, 20.5, 1.0, s["deep"], H_RECESS)
	# inner chamber
	c.disc(31.5, 31.5, 19.0, OUTLINE, H_RECESS)
	c.disc(31.5, 31.5, 18.0, Color(0.13, 0.1, 0.05), H_RECESS)
	# glowing plasma torus
	c.ring(31.5, 31.5, 15.0, 15.0, 3.2, ramp[1], H_RECESS)
	c.glow_ring(31.5, 31.5, 15.0, 15.0, 3.2, ramp[1])
	c.ring(31.5, 31.5, 15.0, 15.0, 1.0, ramp[0], H_RECESS)
	c.glow_ring(31.5, 31.5, 15.0, 15.0, 1.0, ramp[0])
	c.ring(31.5, 31.5, 12.0, 12.0, 0.8, ramp[2], H_RECESS)
	c.glow_ring(31.5, 31.5, 12.0, 12.0, 0.8, ramp[2])
	# centre core
	c.disc(31.5, 31.5, 10.2, OUTLINE, H_RECESS)
	c.hot_disc(31.5, 31.5, 9.0, ramp, H_HIGH)
	c.glow_fill(30, 30, 3, 3, ArtStyle.WHITE)
	c.fill(30, 30, 3, 3, ArtStyle.lighten(ramp[0], 0.4), H_HIGH)
	# six clamp arms
	for i in 6:
		var a2: float = deg_to_rad(float(i) * 60.0)
		var x0: int = int(round(31.5 + cos(a2) * 17.0))
		var y0: int = int(round(31.5 + sin(a2) * 17.0))
		var x1: int = int(round(31.5 + cos(a2) * 22.5))
		var y1: int = int(round(31.5 + sin(a2) * 22.5))
		c.line(x0, y0, x1, y1, OUTLINE, 7, H_HIGH)
		c.line(x0, y0, x1, y1, ArtStyle.METAL_DARK, 5, H_HIGH)
		c.line(x0, y0, x1, y1, ArtStyle.METAL, 3, H_HIGH)
		c.line(x0 - 1, y0 - 1, x1 - 1, y1 - 1, ArtStyle.METAL_LIGHT, 1, H_HIGH)
	# glowing corner status nodes
	for p: Vector2 in [Vector2(9, 10), Vector2(54, 53)]:
		c.hot_px(int(p.x), int(p.y), ramp[2], H_HIGH)
		c.hot_px(int(p.x) + 1, int(p.y), ramp[1], H_HIGH)

static func _solar(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	frame(c, 0, 0, 32, 32, s)
	# silver inner bezel
	c.outline(4, 4, 24, 24, OUTLINE, H_RECESS)
	c.fill(5, 5, 22, 22, ArtStyle.METAL_DARK, H_RAISED)
	c.fill(5, 5, 22, 1, ArtStyle.METAL, H_RAISED)
	c.fill(5, 26, 22, 1, ArtStyle.METAL_DEEP, H_RAISED)
	c.fill(5, 5, 1, 22, ArtStyle.METAL, H_RAISED)
	c.fill(26, 5, 1, 22, ArtStyle.METAL_DEEP, H_RAISED)
	# photovoltaic cells 2 columns x 3 rows
	var cell_dark := Color(0.045, 0.14, 0.36)
	var cell_mid := Color(0.08, 0.32, 0.68)
	var cell_hi := Color(0.24, 0.62, 0.95)
	for cx in 2:
		for cy in 3:
			var x0: int = 7 + cx * 9
			var y0: int = 7 + cy * 6
			c.fill(x0, y0, 8, 5, cell_mid, H_RAISED)
			c.fill(x0, y0, 8, 1, cell_hi, H_RAISED)
			c.fill(x0 + 6, y0 + 1, 2, 4, cell_dark, H_RAISED)
			# corner glint
			c.px(x0 + 1, y0 + 1, ArtStyle.CYAN_GLOW, H_RAISED)
			c.px(x0 + 2, y0 + 1, ArtStyle.lighten(cell_hi, 0.3), H_RAISED)
	# grid lines (recessed)
	for gx in [15, 16]:
		c.fill(gx, 6, 1, 20, ArtStyle.METAL_DARK, H_RECESS)
	for gy in [12, 18]:
		c.fill(6, gy, 20, 1, ArtStyle.METAL_DARK, H_RECESS)
	# yellow corner clips + cable
	c.fill(5, 5, 3, 3, s["base"], H_HIGH)
	c.fill(5, 5, 1, 1, s["light"], H_HIGH)
	c.fill(24, 24, 3, 3, s["base"], H_HIGH)
	c.fill(26, 5, 2, 2, s["base"], H_HIGH)
	c.fill(5, 25, 2, 2, s["base"], H_HIGH)

static func _battery(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	frame(c, 0, 0, 32, 32, s)
	c.outline(4, 4, 24, 24, s["deep"], H_RECESS)
	c.fill(5, 5, 22, 22, Color(0.13, 0.1, 0.05), H_RECESS)
	# left terminal (negative)
	c.fill(4, 13, 3, 6, OUTLINE, H_HIGH)
	c.fill(5, 14, 2, 4, ArtStyle.METAL_DARK, H_HIGH)
	c.px(5, 15, ArtStyle.METAL_LIGHT, H_HIGH)
	# battery cell body
	rrect(c, 7, 6, 18, 20, OUTLINE, H_HIGH, 3)
	raised_rrect(c, 8, 7, 16, 18, s["base"], H_RAISED, 2)
	c.fill(10, 8, 3, 16, ArtStyle.lighten(s["base"], 0.4), H_RAISED)
	c.fill(20, 8, 2, 16, s["dark"], H_RAISED)
	# positive cap on the right
	c.fill(25, 12, 3, 8, OUTLINE, H_HIGH)
	c.fill(26, 13, 2, 6, ArtStyle.METAL, H_HIGH)
	c.fill(26, 13, 2, 1, ArtStyle.METAL_LIGHT, H_HIGH)
	# dark bolt emblem
	c.fill(15, 9, 3, 5, s["deep"], H_HIGH)
	c.fill(13, 13, 5, 3, s["deep"], H_HIGH)
	c.fill(14, 15, 4, 3, s["deep"], H_HIGH)
	c.fill(13, 18, 4, 4, s["deep"], H_HIGH)
	c.px(14, 10, s["light"], H_HIGH)
	# charge level pips
	for i in 3:
		c.fill(10, 23, 2, 1, ArtStyle.lighten(s["base"], 0.55), H_HIGH)
		c.fill(13 + i * 3, 23, 2, 1, ArtStyle.lighten(s["base"], 0.55 if i < 2 else 0.2), H_HIGH)

static func _capacitor(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	frame(c, 0, 0, 64, 32, s)
	c.outline(4, 4, 56, 24, s["deep"], H_RECESS)
	c.fill(5, 5, 54, 22, Color(0.13, 0.1, 0.05), H_RECESS)
	# three cylindrical capacitor cells
	for i in 3:
		var cx: int = 6 + i * 15
		rrect(c, cx, 6, 13, 20, OUTLINE, H_HIGH, 3)
		raised_rrect(c, cx + 1, 7, 11, 18, s["base"], H_RAISED, 2)
		c.fill(cx + 3, 8, 2, 16, ArtStyle.lighten(s["base"], 0.42), H_RAISED)
		c.fill(cx + 9, 8, 2, 16, s["dark"], H_RAISED)
		# polarity band
		c.fill(cx + 1, 20, 11, 2, ArtStyle.METAL_DARK, H_HIGH)
		c.fill(cx + 1, 20, 11, 1, ArtStyle.METAL, H_HIGH)
		c.fill(cx + 5, 11, 3, 1, s["deep"], H_HIGH)
		c.fill(cx + 6, 9, 1, 5, s["deep"], H_HIGH)
	# bus bar across the tops
	c.fill(5, 4, 44, 3, OUTLINE, H_HIGH)
	c.fill(6, 5, 42, 1, ArtStyle.METAL_LIGHT, H_HIGH)
	for bx in [8, 23, 38]:
		c.px(bx, 5, ArtStyle.METAL_DARK, H_HIGH)
	# terminal post on the right
	c.fill(47, 13, 5, 6, OUTLINE, H_HIGH)
	c.fill(48, 14, 3, 4, ArtStyle.METAL, H_HIGH)
	c.fill(48, 14, 3, 1, ArtStyle.METAL_LIGHT, H_HIGH)
	rrect(c, 52, 9, 7, 14, OUTLINE, H_HIGH, 2)
	raised_rrect(c, 53, 10, 5, 12, s["base"], H_RAISED, 2)
	hazard_v(c, 54, 12, 3, 8, 2, H_RAISED)

static func _radiator(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	frame(c, 0, 0, 32, 32, s)
	c.outline(4, 4, 24, 24, OUTLINE, H_RECESS)
	c.fill(5, 5, 22, 22, s["deep"], H_RECESS)
	# six vertical radiator fins with dark gaps
	for i in 6:
		var fx: int = 6 + i * 3
		c.fill(fx, 6, 2, 20, OUTLINE, H_RAISED)
		c.fill(fx, 6, 2, 20, ArtStyle.METAL if (i % 2) == 0 else ArtStyle.METAL_LIGHT, H_RAISED)
		c.fill(fx, 6, 2, 2, ArtStyle.lighten(ArtStyle.METAL_LIGHT, 0.2), H_HIGH)
		c.fill(fx + 1, 8, 1, 16, ArtStyle.METAL_DARK, H_RAISED)
	# warm hot end near the top
	c.fill(7, 9, 16, 2, Color(1.0, 0.62, 0.32), H_RAISED)
	# cross pipe
	c.fill(5, 16, 22, 3, OUTLINE, H_HIGH)
	c.fill(5, 17, 22, 1, s["base"], H_HIGH)
	c.fill(5, 16, 22, 1, s["base"], H_HIGH)
	bolt(c, 6, 16, H_HIGH)
	bolt(c, 24, 16, H_HIGH)
	# end brackets
	c.fill(5, 27, 22, 2, ArtStyle.METAL_DARK, H_RAISED)
	c.fill(5, 27, 22, 1, ArtStyle.METAL, H_RAISED)
	c.fill(5, 4, 22, 2, ArtStyle.METAL_DARK, H_RAISED)
	c.fill(5, 4, 22, 1, ArtStyle.METAL, H_RAISED)

# ================================================================== defense

static func _shield_s(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	var ramp: Array = ArtStyle.ramp("shield")
	frame(c, 0, 0, 32, 32, s)
	c.outline(4, 4, 24, 24, s["deep"], H_RECESS)
	c.fill(5, 5, 22, 22, Color(0.05, 0.09, 0.19), H_RECESS)
	# four diagonal projector struts
	for p: Vector2 in [Vector2(6, 6), Vector2(25, 6), Vector2(6, 25), Vector2(25, 25)]:
		var q: Vector2 = Vector2(11, 11) if p.x < 16.0 else Vector2(20, 11)
		if p.y > 16.0:
			q = Vector2(11, 20) if p.x < 16.0 else Vector2(20, 20)
		c.line(int(p.x), int(p.y), int(q.x), int(q.y), OUTLINE, 5, H_OUTLINE)
		c.line(int(p.x), int(p.y), int(q.x), int(q.y), ArtStyle.METAL_DARK, 3, H_RAISED)
		c.line(int(p.x), int(p.y), int(q.x), int(q.y), s["light"], 1, H_HIGH)
	# emitter lens
	c.disc(15.5, 15.5, 9.5, OUTLINE, H_HIGH)
	c.disc(15.5, 15.5, 8.5, s["dark"], H_RAISED)
	c.disc(15.5, 15.5, 7.5, s["base"], H_RAISED)
	arc(c, 15.5, 15.5, 8.5, 6.5, 185, 275, s["light"], H_HIGH)
	c.disc(15.5, 15.5, 5.8, OUTLINE, H_RECESS)
	c.hot_disc(15.5, 15.5, 4.6, ramp, H_HIGH)
	c.glow_fill(15, 14, 2, 2, ArtStyle.WHITE)
	c.fill(15, 14, 2, 2, ArtStyle.lighten(ramp[0], 0.4), H_HIGH)
	# cardinal emitters
	for ang: float in [0.0, 90.0, 180.0, 270.0]:
		var a: float = deg_to_rad(ang)
		var ex: int = int(round(15.5 + cos(a) * 9.0)) - 1
		var ey: int = int(round(15.5 + sin(a) * 9.0)) - 1
		c.fill(ex, ey, 2, 2, s["light"], H_HIGH)

static func _shield_l(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	var ramp: Array = ArtStyle.ramp("shield")
	frame(c, 0, 0, 64, 64, s, H_BASE, 2)
	c.outline(5, 5, 54, 54, s["deep"], H_RECESS)
	c.fill(6, 6, 52, 52, Color(0.04, 0.08, 0.17), H_RECESS)
	# diagonal struts to the corners
	for p: Vector2 in [Vector2(8, 8), Vector2(55, 8), Vector2(8, 55), Vector2(55, 55)]:
		var q: Vector2 = Vector2(32, 32) + (p - Vector2(32, 32)).normalized() * 20.0
		c.line(int(p.x), int(p.y), int(q.x), int(q.y), OUTLINE, 8, H_OUTLINE)
		c.line(int(p.x), int(p.y), int(q.x), int(q.y), ArtStyle.METAL_DARK, 6, H_RAISED)
		c.line(int(p.x), int(p.y), int(q.x), int(q.y), ArtStyle.METAL, 2, H_HIGH)
	# big dish
	c.disc(31.5, 31.5, 24.0, OUTLINE, H_HIGH)
	c.disc(31.5, 31.5, 23.0, s["dark"], H_RAISED)
	c.disc(31.5, 31.5, 22.0, s["base"], H_RAISED)
	arc(c, 31.5, 31.5, 23.0, 20.4, 185, 275, s["light"], H_HIGH)
	arc(c, 31.5, 31.5, 22.0, 20.0, 5, 85, s["deep"], H_RAISED)
	c.ring(31.5, 31.5, 20.0, 20.0, 1.0, s["deep"], H_RECESS)
	# inner chamber
	c.disc(31.5, 31.5, 18.5, OUTLINE, H_RECESS)
	c.disc(31.5, 31.5, 17.5, Color(0.05, 0.09, 0.19), H_RECESS)
	# glowing field ring
	c.ring(31.5, 31.5, 14.5, 14.5, 2.8, ramp[1], H_RECESS)
	c.glow_ring(31.5, 31.5, 14.5, 14.5, 2.8, ramp[1])
	c.ring(31.5, 31.5, 14.5, 14.5, 1.0, ramp[0], H_RECESS)
	c.glow_ring(31.5, 31.5, 14.5, 14.5, 1.0, ramp[0])
	# core
	c.disc(31.5, 31.5, 10.5, OUTLINE, H_RECESS)
	c.hot_disc(31.5, 31.5, 9.0, ramp, H_HIGH)
	c.glow_fill(30, 29, 4, 4, ArtStyle.WHITE)
	c.fill(30, 29, 4, 4, ArtStyle.lighten(ramp[0], 0.4), H_HIGH)
	# four heavy clamp blocks
	for ang: float in [0.0, 90.0, 180.0, 270.0]:
		var a: float = deg_to_rad(ang)
		var cx: float = 31.5 + cos(a) * 20.8
		var cy: float = 31.5 + sin(a) * 20.8
		var bx: int = int(round(cx - 5.5))
		var by: int = int(round(cy - 5.5))
		rrect(c, bx, by, 11, 11, OUTLINE, H_HIGH, 2)
		raised_rrect(c, bx + 1, by + 1, 9, 9, ArtStyle.METAL_DARK, H_RAISED, 1)
		raised_rrect(c, bx + 2, by + 2, 7, 7, ArtStyle.METAL, H_RAISED, 1)
		c.fill(bx + 4, by + 4, 3, 3, ramp[2], H_HIGH)
		c.glow_fill(bx + 4, by + 4, 3, 3, ramp[2])
		c.px(bx + 5, by + 5, ramp[0], H_HIGH)
		c.glow_px(bx + 5, by + 5, ramp[0])
	# corner emitter nodes
	for p2: Vector2 in [Vector2(9, 9), Vector2(53, 9), Vector2(9, 53), Vector2(53, 53)]:
		c.hot_disc(p2.x + 0.5, p2.y + 0.5, 2.4, ramp, H_HIGH)

# ================================================================== control

static func _cockpit(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	var gs: Dictionary = ArtStyle.suit("glass")
	frame(c, 0, 0, 32, 32, s)
	c.outline(4, 4, 24, 24, s["deep"], H_RECESS)
	c.fill(5, 5, 22, 22, Color(0.04, 0.12, 0.12), H_RECESS)
	# instrument console on the left
	raised_rrect(c, 5, 6, 5, 20, s["base"], H_PANEL, 1)
	for i in 4:
		c.fill(6, 8 + i * 4, 2, 2, s["light"] if i != 2 else ArtStyle.HAZARD_Y, H_PANEL)
		c.fill(8, 8 + i * 4, 1, 2, s["dark"], H_PANEL)
	# frame bar between console and canopy
	c.fill(10, 5, 2, 22, OUTLINE, H_RAISED)
	c.fill(11, 6, 1, 20, ArtStyle.METAL_DARK, H_RAISED)
	rivet(c, 11, 7)
	rivet(c, 11, 16)
	rivet(c, 11, 24)
	# bubble canopy on the right (+X)
	rrect(c, 12, 4, 17, 24, OUTLINE, H_HIGH, 5)
	raised_rrect(c, 13, 5, 15, 22, gs["base"], H_RAISED, 4)
	# shade lower right
	for y in range(15, 27):
		for x in range(18, 28):
			if (x - 18) + (y - 15) > 10:
				c.px(x, y, ArtStyle.mixc(gs["base"], gs["dark"], 0.55), H_RAISED)
	# pilot silhouette (head + shoulders) seen from above
	c.disc(17.0, 15.5, 2.8, s["deep"], H_HIGH)
	c.fill(14, 18, 7, 4, s["deep"], H_HIGH)
	c.px(16, 14, s["light"], H_HIGH)
	c.px(18, 14, s["light"], H_HIGH)
	c.fill(15, 19, 5, 2, s["dark"], H_HIGH)
	# glass glints
	c.line(14, 23, 20, 8, gs["light"], 2, H_HIGH)
	c.line(19, 24, 24, 12, ArtStyle.lighten(gs["base"], 0.45), 1, H_HIGH)
	c.line(23, 23, 26, 15, gs["light"], 1, H_HIGH)
	# canopy front rim highlight
	c.fill(26, 12, 1, 8, gs["light"], H_HIGH)

static func _drone_core(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	var ramp: Array = ArtStyle.ramp("eye")
	frame(c, 0, 0, 32, 32, s)
	c.outline(4, 4, 24, 24, s["deep"], H_RECESS)
	c.fill(5, 5, 22, 22, s["deep"], H_RECESS)
	# circuit traces
	for p: Vector2 in [Vector2(8, 8), Vector2(23, 8), Vector2(8, 23), Vector2(23, 23)]:
		var q: Vector2 = Vector2(11.5, 11.5) if (p.x < 16.0 and p.y < 16.0) else Vector2(20, 11.5)
		if p.x < 16.0 and p.y > 16.0:
			q = Vector2(11.5, 20)
		elif p.x > 16.0 and p.y > 16.0:
			q = Vector2(20, 20)
		c.line(int(p.x), int(p.y), int(q.x), int(q.y), s["dark"], 2, H_PANEL)
		c.line(int(p.x), int(p.y), int(q.x), int(q.y), s["light"], 1, H_PANEL)
		c.fill(int(p.x) - 1, int(p.y) - 1, 2, 2, s["base"], H_RAISED)
	# LED indicators
	c.fill(5, 5, 2, 2, ArtStyle.ramp("led_green")[1], H_RAISED)
	c.glow_fill(5, 5, 2, 2, ArtStyle.ramp("led_green")[1])
	c.px(5, 5, ArtStyle.ramp("led_green")[0], H_RAISED)
	c.fill(25, 25, 2, 2, ArtStyle.ramp("led_red")[1], H_RAISED)
	c.glow_fill(25, 25, 2, 2, ArtStyle.ramp("led_red")[1])
	c.px(25, 25, ArtStyle.ramp("led_red")[0], H_RAISED)
	c.px(25, 5, ramp[1], H_RAISED)
	c.glow_px(25, 5, ramp[1])
	c.px(5, 25, ramp[1], H_RAISED)
	c.glow_px(5, 25, ramp[1])
	# central eye
	c.disc(15.5, 15.5, 9.5, OUTLINE, H_HIGH)
	c.disc(15.5, 15.5, 8.5, ArtStyle.METAL_DARK, H_RAISED)
	c.disc(15.5, 15.5, 7.0, s["dark"], H_RAISED)
	arc(c, 15.5, 15.5, 8.5, 7.0, 185, 275, s["light"], H_HIGH)
	c.disc(15.5, 15.5, 6.0, OUTLINE, H_RECESS)
	c.hot_disc(15.5, 15.5, 5.2, ramp, H_HIGH)
	# dark pupil + glint
	c.disc(15.5, 15.5, 2.2, ArtStyle.INK, H_HIGH)
	c.no_glow_disc(15.5, 15.5, 2.2)
	c.fill(14, 13, 2, 2, ArtStyle.lighten(ramp[0], 0.4), H_HIGH)
	c.glow_fill(14, 13, 2, 2, ramp[0])
	# side ports
	c.fill(28, 13, 2, 6, ArtStyle.METAL_DARK, H_RAISED)
	c.fill(2, 13, 2, 6, ArtStyle.METAL_DARK, H_RAISED)

static func _airlock(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	frame(c, 0, 0, 32, 32, s)
	c.outline(4, 4, 24, 24, s["deep"], H_RECESS)
	c.fill(5, 5, 22, 22, Color(0.04, 0.12, 0.12), H_RECESS)
	# hinges on the left
	for hy in [8, 20]:
		c.fill(5, hy, 4, 4, OUTLINE, H_RAISED)
		c.fill(6, hy + 1, 2, 2, ArtStyle.METAL, H_RAISED)
		c.px(6, hy + 1, ArtStyle.METAL_LIGHT, H_RAISED)
	# hazard strips top & bottom
	hazard_v(c, 11, 4, 16, 2, 3, H_PANEL)
	hazard_v(c, 11, 26, 16, 2, 3, H_PANEL)
	# hatch door (opens toward +X)
	rrect(c, 9, 7, 20, 18, OUTLINE, H_HIGH, 3)
	raised_rrect(c, 10, 8, 18, 16, s["base"], H_RAISED, 3)
	c.fill(10, 8, 18, 1, s["light"], H_HIGH)
	# porthole
	c.disc(19.5, 16.0, 4.6, OUTLINE, H_HIGH)
	c.disc(19.5, 16.0, 3.6, ArtStyle.suit("glass")["base"], H_HIGH)
	c.px(18, 14, ArtStyle.suit("glass")["light"], H_HIGH)
	c.px(19, 14, ArtStyle.suit("glass")["light"], H_HIGH)
	c.px(18, 15, ArtStyle.suit("glass")["light"], H_HIGH)
	# wheel handle
	c.disc(13.5, 16.0, 4.2, OUTLINE, H_HIGH)
	c.ring(13.5, 16.0, 3.6, 3.6, 1.4, ArtStyle.METAL_LIGHT, H_HIGH)
	c.line(13, 12, 13, 20, ArtStyle.METAL_LIGHT, 1, H_HIGH)
	c.line(9, 16, 17, 16, ArtStyle.METAL_LIGHT, 1, H_HIGH)
	c.disc(13.5, 16.0, 1.4, ArtStyle.METAL, H_HIGH)
	# right-edge latch
	c.fill(25, 14, 3, 5, ArtStyle.METAL_DARK, H_HIGH)
	c.fill(26, 15, 1, 3, ArtStyle.METAL_LIGHT, H_HIGH)
	rivet(c, 11, 9)
	rivet(c, 26, 22)

static func _clamp(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	frame(c, 0, 0, 32, 32, s)
	c.outline(4, 4, 24, 24, s["deep"], H_RECESS)
	c.fill(5, 5, 22, 22, Color(0.03, 0.11, 0.11), H_RECESS)
	# hydraulic base block
	raised_rrect(c, 5, 8, 8, 16, s["base"], H_RAISED, 2)
	c.fill(6, 10, 2, 12, ArtStyle.lighten(s["base"], 0.35), H_RAISED)
	bolt(c, 6, 21, H_BOLT)
	c.fill(11, 14, 5, 4, OUTLINE, H_RAISED)
	c.fill(11, 15, 5, 2, ArtStyle.METAL, H_RAISED)
	c.fill(11, 15, 5, 1, ArtStyle.METAL_LIGHT, H_RAISED)
	# guide rail
	c.fill(13, 15, 9, 2, ArtStyle.METAL_DARK, H_PANEL)
	# upper claw
	c.line(12, 10, 23, 8, ArtStyle.METAL, 4, H_RAISED)
	c.line(23, 8, 27, 12, ArtStyle.METAL, 4, H_RAISED)
	c.line(12, 9, 23, 7, ArtStyle.METAL_LIGHT, 1, H_HIGH)
	c.line(23, 7, 27, 11, ArtStyle.METAL_LIGHT, 1, H_HIGH)
	c.fill(26, 11, 3, 3, ArtStyle.HAZARD_Y, H_HIGH)
	c.fill(28, 13, 2, 2, OUTLINE, H_HIGH)
	# claw outlines: carve dark border around the thick claw lines by drawing outline under first
	# (redraw the upper claw with an explicit outline pass)
	oline(c, 12, 11, 23, 9, ArtStyle.METAL, 4, H_RAISED)
	oline(c, 23, 9, 27, 13, ArtStyle.METAL, 4, H_RAISED)
	c.line(12, 10, 23, 8, ArtStyle.METAL_LIGHT, 1, H_HIGH)
	c.line(23, 8, 27, 12, ArtStyle.METAL_LIGHT, 1, H_HIGH)
	c.fill(27, 13, 2, 2, ArtStyle.HAZARD_Y, H_HIGH)
	# lower claw (mirrored around y=16)
	oline(c, 12, 21, 23, 23, ArtStyle.METAL, 4, H_RAISED)
	oline(c, 23, 23, 27, 19, ArtStyle.METAL, 4, H_RAISED)
	c.line(12, 22, 23, 24, ArtStyle.METAL_DARK, 1, H_RAISED)
	c.line(23, 24, 27, 20, ArtStyle.METAL_DARK, 1, H_RAISED)
	c.fill(27, 17, 2, 2, ArtStyle.HAZARD_Y, H_HIGH)
	# pivots
	c.disc(12.5, 11.0, 2.6, OUTLINE, H_HIGH)
	c.disc(12.5, 11.0, 1.6, ArtStyle.METAL_LIGHT, H_HIGH)
	c.disc(12.5, 21.0, 2.6, OUTLINE, H_HIGH)
	c.disc(12.5, 21.0, 1.6, ArtStyle.METAL_LIGHT, H_HIGH)
	# warning light
	c.px(8, 11, ArtStyle.ramp("led_red")[1], H_HIGH)
	c.px(9, 11, ArtStyle.ramp("led_green")[1], H_HIGH)

static func _sensor(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	frame(c, 0, 0, 32, 32, s)
	c.outline(4, 4, 24, 24, s["deep"], H_RECESS)
	c.fill(5, 5, 22, 22, Color(0.03, 0.11, 0.11), H_RECESS)
	# mount block
	raised_rrect(c, 5, 11, 5, 10, s["base"], H_RAISED, 2)
	c.fill(6, 13, 1, 6, ArtStyle.lighten(s["base"], 0.35), H_RAISED)
	# dish crescent opening toward +X
	c.disc(11.0, 15.5, 11.8, OUTLINE, H_HIGH)
	c.disc(11.0, 15.5, 10.6, s["dark"], H_RAISED)
	c.disc(11.0, 15.5, 9.6, s["base"], H_RAISED)
	arc(c, 11.0, 15.5, 10.6, 8.8, 110, 250, s["light"], H_HIGH)
	# concave cut (dark bay)
	c.disc(19.0, 15.5, 10.2, OUTLINE, H_RECESS)
	c.disc(19.0, 15.5, 9.4, Color(0.04, 0.1, 0.11), H_RECESS)
	# subtle signal arcs in the bowl
	arc(c, 19.0, 15.5, 8.0, 7.0, 150, 210, s["base"], H_RECESS)
	arc(c, 19.0, 15.5, 5.5, 4.5, 150, 210, s["base"], H_RECESS)
	# feed arm and receiver
	c.fill(18, 15, 8, 2, OUTLINE, H_RAISED)
	c.fill(19, 15, 7, 1, ArtStyle.METAL, H_RAISED)
	c.fill(25, 13, 3, 6, OUTLINE, H_HIGH)
	c.fill(26, 14, 2, 4, s["light"], H_HIGH)
	c.px(27, 15, ArtStyle.WHITE, H_HIGH)
	c.px(27, 16, ArtStyle.CYAN_GLOW, H_HIGH)
	# support struts
	c.line(15, 8, 25, 14, ArtStyle.METAL_DARK, 1, H_PANEL)
	c.line(15, 23, 25, 17, ArtStyle.METAL_DARK, 1, H_PANEL)
	# status light on the mount
	c.fill(6, 13, 3, 3, ArtStyle.ramp("led_green")[1], H_HIGH)
	c.px(6, 13, ArtStyle.ramp("led_green")[0], H_HIGH)

static func _sensor_l(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	frame(c, 0, 0, 64, 32, s)
	c.outline(4, 4, 56, 24, s["deep"], H_RECESS)
	c.fill(5, 5, 54, 22, Color(0.03, 0.11, 0.11), H_RECESS)
	# electronics base on the left
	raised_rrect(c, 6, 7, 17, 18, s["base"], H_RAISED, 2)
	block(c, 8, 9, 7, 7, s, H_PANEL)
	c.fill(9, 12, 5, 1, s["deep"], H_PANEL)
	c.fill(9, 14, 3, 1, s["deep"], H_PANEL)
	for i in 3:
		c.fill(17, 10 + i * 4, 3, 2, s["dark"], H_PANEL)
		c.px(17, 10 + i * 4, s["light"], H_PANEL)
	c.fill(8, 19, 3, 2, ArtStyle.ramp("led_green")[1], H_PANEL)
	c.fill(12, 19, 3, 2, ArtStyle.HAZARD_Y, H_PANEL)
	c.fill(16, 19, 3, 2, ArtStyle.CYAN_GLOW, H_PANEL)
	c.fill(8, 22, 10, 1, s["dark"], H_PANEL)
	# cable to the dish
	c.fill(23, 15, 4, 2, OUTLINE, H_RAISED)
	c.fill(23, 15, 4, 1, ArtStyle.METAL_DARK, H_RAISED)
	# big dish crescent
	c.disc(33.0, 15.5, 14.8, OUTLINE, H_HIGH)
	c.disc(33.0, 15.5, 13.6, s["dark"], H_RAISED)
	c.disc(33.0, 15.5, 12.4, s["base"], H_RAISED)
	arc(c, 33.0, 15.5, 13.6, 11.2, 105, 255, s["light"], H_HIGH)
	# concave cut
	c.disc(45.0, 15.5, 13.4, OUTLINE, H_RECESS)
	c.disc(45.0, 15.5, 12.4, Color(0.04, 0.1, 0.11), H_RECESS)
	arc(c, 45.0, 15.5, 10.5, 9.2, 150, 210, s["base"], H_RECESS)
	arc(c, 45.0, 15.5, 7.0, 5.8, 148, 212, s["base"], H_RECESS)
	# long feed mast
	c.fill(43, 15, 14, 2, OUTLINE, H_RAISED)
	c.fill(44, 15, 12, 1, ArtStyle.METAL, H_RAISED)
	c.px(47, 15, ArtStyle.METAL_LIGHT, H_RAISED)
	c.px(53, 15, ArtStyle.METAL_LIGHT, H_RAISED)
	# receiver head
	c.fill(56, 12, 4, 8, OUTLINE, H_HIGH)
	c.fill(57, 13, 2, 6, s["light"], H_HIGH)
	c.px(57, 15, ArtStyle.WHITE, H_HIGH)
	c.px(57, 16, ArtStyle.CYAN_GLOW, H_HIGH)
	# secondary antenna
	c.line(30, 8, 30, 3, ArtStyle.METAL, 1, H_HIGH)
	c.fill(29, 3, 3, 2, ArtStyle.METAL_LIGHT, H_HIGH)
	c.fill(29, 3, 3, 1, ArtStyle.WHITE, H_HIGH)
	# struts
	c.line(38, 6, 55, 14, ArtStyle.METAL_DARK, 1, H_PANEL)
	c.line(38, 25, 55, 17, ArtStyle.METAL_DARK, 1, H_PANEL)
	# dish rim ticks
	c.fill(24, 14, 2, 3, s["light"], H_HIGH)

# ================================================================== cargo

static func _cargo_s(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	frame(c, 0, 0, 32, 32, s)
	c.outline(4, 4, 24, 24, s["deep"], H_RECESS)
	block(c, 5, 5, 22, 22, s, H_PANEL)
	# hatch seam across the middle
	c.fill(5, 15, 22, 2, s["deep"], H_RECESS)
	c.fill(5, 15, 22, 1, s["dark"], H_RECESS)
	# two heavy straps with buckles
	for sx in [8, 19]:
		c.fill(sx, 3, 4, 26, OUTLINE, H_HIGH)
		c.fill(sx + 1, 4, 2, 24, ArtStyle.METAL_DARK, H_HIGH)
		c.fill(sx + 1, 4, 1, 24, ArtStyle.METAL, H_HIGH)
		c.fill(sx + 1, 4, 2, 1, ArtStyle.METAL_LIGHT, H_HIGH)
	for bx in [7, 18]:
		c.fill(bx, 13, 6, 6, OUTLINE, H_HIGH)
		c.fill(bx + 1, 14, 4, 4, ArtStyle.METAL_LIGHT, H_HIGH)
		c.fill(bx + 2, 15, 2, 2, ArtStyle.METAL_DARK, H_HIGH)
		c.px(bx + 2, 15, ArtStyle.INK, H_HIGH)
	# centre latch between the straps
	c.fill(12, 14, 7, 5, OUTLINE, H_HIGH)
	c.fill(13, 15, 5, 3, s["light"], H_HIGH)
	c.fill(14, 16, 3, 1, s["deep"], H_HIGH)
	# corner catches
	for p: Vector2 in [Vector2(5, 5), Vector2(24, 5), Vector2(5, 24), Vector2(24, 24)]:
		c.fill(int(p.x), int(p.y), 3, 3, OUTLINE, H_HIGH)
		c.fill(int(p.x), int(p.y), 2, 2, ArtStyle.METAL, H_HIGH)
		c.px(int(p.x), int(p.y), ArtStyle.METAL_LIGHT, H_HIGH)

static func _cargo_l(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	frame(c, 0, 0, 64, 64, s, H_BASE, 2)
	c.outline(5, 5, 54, 54, s["deep"], H_RECESS)
	c.fill(6, 6, 52, 52, Color(0.1, 0.11, 0.07), H_RECESS)
	# hazard edge strips
	hazard_v(c, 7, 4, 50, 1, 3, H_PANEL)
	hazard_v(c, 7, 59, 50, 1, 3, H_PANEL)
	# two big doors
	for dx in [4, 33]:
		rrect(c, dx, 5, 27, 54, OUTLINE, H_HIGH, 3)
		raised_rrect(c, dx + 1, 6, 25, 52, s["base"], H_PANEL, 2)
		# diagonal steel straps
		var x0: int = dx + 3
		var x1: int = dx + 23
		c.line(x0, 9, x1, 54, ArtStyle.METAL_DARK, 3, H_RAISED)
		c.line(x1, 9, x0, 54, ArtStyle.METAL_DARK, 3, H_RAISED)
		c.line(x0 - 1, 9, x1 - 1, 54, ArtStyle.METAL, 1, H_HIGH)
		c.line(x1 - 1, 9, x0 - 1, 54, ArtStyle.METAL, 1, H_HIGH)
		c.line(x0, 10, x1, 55, ArtStyle.METAL_DEEP, 1, H_RECESS)
		c.line(x1, 10, x0, 55, ArtStyle.METAL_DEEP, 1, H_RECESS)
		# corner rivets
		bolt(c, dx + 3, 8, H_BOLT)
		bolt(c, dx + 21, 8, H_BOLT)
		bolt(c, dx + 3, 52, H_BOLT)
		bolt(c, dx + 21, 52, H_BOLT)
	# stencil mark on the left door (an upward arrow)
	c.fill(15, 26, 4, 8, s["light"], H_HIGH)
	c.poly(PackedVector2Array([Vector2(10, 23), Vector2(18, 16), Vector2(24, 23)]), OUTLINE, H_HIGH)
	c.poly(PackedVector2Array([Vector2(12, 23), Vector2(17, 18), Vector2(21, 23)]), s["light"], H_HIGH)
	# central locking bar
	c.fill(30, 5, 4, 54, OUTLINE, H_HIGH)
	c.fill(31, 6, 2, 52, ArtStyle.METAL_DARK, H_HIGH)
	for by in range(8, 57, 5):
		c.px(31, by, ArtStyle.METAL, H_HIGH)
	# locking wheel
	c.disc(31.5, 31.5, 8.0, OUTLINE, H_HIGH)
	c.disc(31.5, 31.5, 7.0, ArtStyle.METAL_DARK, H_RAISED)
	c.disc(31.5, 31.5, 5.8, ArtStyle.METAL, H_RAISED)
	c.ring(31.5, 31.5, 4.6, 4.6, 1.5, ArtStyle.METAL_LIGHT, H_HIGH)
	c.line(28, 31, 35, 31, ArtStyle.METAL_LIGHT, 1, H_HIGH)
	c.line(31, 28, 31, 35, ArtStyle.METAL_LIGHT, 1, H_HIGH)
	c.disc(31.5, 31.5, 2.0, s["light"], H_HIGH)
	# hinges on the outer edges
	for hy in [12, 30, 46]:
		for hx in [3, 58]:
			c.fill(hx, hy, 3, 6, OUTLINE, H_HIGH)
			c.fill(hx + (0 if hx == 3 else 1), hy + 1, 2, 4, ArtStyle.METAL_DARK, H_RAISED)
			c.px(hx + (0 if hx == 3 else 1), hy + 1, ArtStyle.METAL_LIGHT, H_HIGH)

# ================================================================== weapons

static func _wpn_pulse(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	frame(c, 0, 0, 32, 32, s)
	c.outline(4, 4, 24, 24, s["deep"], H_RECESS)
	c.fill(5, 5, 22, 22, Color(0.13, 0.07, 0.08), H_RECESS)
	# barrel with muzzle lens (drawn first so the receiver sits over its base)
	c.fill(14, 13, 16, 6, OUTLINE, H_RAISED)
	c.fill(15, 14, 13, 4, ArtStyle.METAL, H_RAISED)
	c.fill(15, 14, 13, 1, ArtStyle.METAL_LIGHT, H_HIGH)
	c.fill(15, 17, 13, 1, ArtStyle.METAL_DARK, H_RAISED)
	# cooling shroud ring
	c.fill(21, 11, 6, 10, OUTLINE, H_HIGH)
	c.fill(22, 12, 4, 8, s["base"], H_HIGH)
	c.fill(22, 12, 4, 1, s["light"], H_HIGH)
	c.fill(22, 19, 4, 1, s["dark"], H_HIGH)
	c.px(23, 15, s["light"], H_HIGH)
	# muzzle lens
	c.fill(26, 13, 4, 6, OUTLINE, H_HIGH)
	c.fill(27, 14, 2, 4, ArtStyle.CYAN_GLOW, H_HIGH)
	c.px(27, 15, ArtStyle.lighten(ArtStyle.CYAN_GLOW, 0.5), H_HIGH)
	c.px(28, 16, ArtStyle.INK, H_HIGH)
	# under-barrel rail
	c.fill(17, 19, 9, 2, OUTLINE, H_RAISED)
	c.fill(17, 19, 9, 1, ArtStyle.METAL_DARK, H_RAISED)
	# receiver block
	rrect(c, 4, 9, 12, 15, OUTLINE, H_HIGH, 2)
	raised_rrect(c, 5, 10, 10, 13, s["base"], H_RAISED, 1)
	c.fill(7, 12, 1, 8, s["dark"], H_PANEL)
	c.fill(9, 12, 1, 8, s["dark"], H_PANEL)
	c.fill(7, 12, 1, 2, s["light"], H_HIGH)
	bolt(c, 6, 20, H_BOLT)
	# top capacitor window
	c.fill(6, 6, 8, 4, OUTLINE, H_HIGH)
	c.fill(7, 7, 6, 2, ArtStyle.CYAN_GLOW, H_HIGH)
	c.px(7, 7, ArtStyle.WHITE, H_HIGH)

static func _wpn_autocannon(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	frame(c, 0, 0, 32, 32, s)
	c.outline(4, 4, 24, 24, s["deep"], H_RECESS)
	c.fill(5, 5, 22, 22, Color(0.13, 0.07, 0.08), H_RECESS)
	# ammo box on the left
	rrect(c, 4, 8, 10, 16, OUTLINE, H_HIGH, 2)
	raised_rrect(c, 5, 9, 8, 14, s["base"], H_RAISED, 1)
	c.fill(6, 11, 4, 1, s["dark"], H_PANEL)
	c.fill(6, 20, 4, 1, s["dark"], H_PANEL)
	bolt(c, 6, 19, H_BOLT)
	# brass rounds peeking out of the belt
	for i in 4:
		c.fill(12, 10 + i * 3, 2, 2, ArtStyle.HAZARD_Y, H_HIGH)
		c.px(12, 10 + i * 3, ArtStyle.lighten(ArtStyle.HAZARD_Y, 0.45), H_HIGH)
	# three stacked barrels
	for cy: int in [10, 16, 22]:
		c.fill(13, cy - 2, 17, 4, OUTLINE, H_RAISED)
		c.fill(14, cy - 2, 15, 1, ArtStyle.METAL_LIGHT, H_HIGH)
		c.fill(14, cy - 1, 15, 1, ArtStyle.METAL, H_RAISED)
		c.fill(14, cy, 15, 1, ArtStyle.METAL_DARK, H_RAISED)
		c.fill(28, cy - 1, 1, 2, ArtStyle.INK, H_RECESS)
		c.px(26, cy - 1, ArtStyle.METAL_LIGHT, H_HIGH)
	# two cooling shrouds
	for sx in [17, 22]:
		c.fill(sx, 6, 3, 20, OUTLINE, H_HIGH)
		c.fill(sx + 1, 7, 1, 18, s["base"], H_HIGH)
		c.px(sx + 1, 7, s["light"], H_HIGH)
		c.px(sx + 1, 24, s["dark"], H_HIGH)
	# sight rail on top of the ammo box
	c.fill(5, 5, 7, 3, OUTLINE, H_HIGH)
	c.fill(6, 6, 5, 1, ArtStyle.METAL_DARK, H_HIGH)

static func _wpn_scatter(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	frame(c, 0, 0, 32, 32, s)
	c.outline(4, 4, 24, 24, s["deep"], H_RECESS)
	c.fill(5, 5, 22, 22, Color(0.13, 0.07, 0.08), H_RECESS)
	# short barrel
	c.fill(12, 13, 8, 6, OUTLINE, H_RAISED)
	c.fill(13, 14, 7, 4, ArtStyle.METAL, H_RAISED)
	c.fill(13, 14, 7, 1, ArtStyle.METAL_LIGHT, H_HIGH)
	c.fill(13, 17, 7, 1, ArtStyle.METAL_DARK, H_RAISED)
	# flared muzzle
	c.poly(PackedVector2Array([Vector2(19, 10), Vector2(29, 4), Vector2(29, 28), Vector2(19, 22)]), OUTLINE, H_HIGH)
	c.poly(PackedVector2Array([Vector2(20, 11), Vector2(28, 6), Vector2(28, 26), Vector2(20, 21)]), s["base"], H_RAISED)
	c.poly(PackedVector2Array([Vector2(20, 10), Vector2(28, 5), Vector2(28, 7.5), Vector2(21, 11.5)]), s["light"], H_HIGH)
	c.poly(PackedVector2Array([Vector2(20, 21), Vector2(28, 25.5), Vector2(28, 27), Vector2(20, 22)]), s["dark"], H_RAISED)
	# bores
	c.disc(25.5, 11.5, 2.4, OUTLINE, H_RECESS)
	c.disc(26.5, 16.0, 2.8, OUTLINE, H_RECESS)
	c.disc(25.5, 20.5, 2.4, OUTLINE, H_RECESS)
	c.px(24, 10, ArtStyle.METAL_DARK, H_RECESS)
	c.px(25, 15, ArtStyle.METAL_DARK, H_RECESS)
	c.px(24, 19, ArtStyle.METAL_DARK, H_RECESS)
	# receiver
	rrect(c, 4, 10, 10, 13, OUTLINE, H_HIGH, 2)
	raised_rrect(c, 5, 11, 8, 11, s["base"], H_RAISED, 1)
	bolt(c, 6, 19, H_BOLT)
	# spare shells on top
	for i in 2:
		c.fill(6 + i * 4, 5, 3, 4, OUTLINE, H_HIGH)
		c.fill(7 + i * 4, 6, 1, 2, ArtStyle.HAZARD_Y, H_HIGH)
		c.fill(6 + i * 4, 8, 3, 1, ArtStyle.METAL, H_HIGH)

static func _wpn_railgun(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	frame(c, 0, 0, 32, 64, s)
	c.outline(4, 4, 24, 56, s["deep"], H_RECESS)
	c.fill(5, 5, 22, 54, Color(0.12, 0.07, 0.08), H_RECESS)
	# capacitor power block on the left
	rrect(c, 4, 8, 11, 48, OUTLINE, H_HIGH, 2)
	raised_rrect(c, 5, 9, 9, 46, s["base"], H_RAISED, 1)
	for by in [18, 32, 46]:
		c.fill(5, by, 9, 2, s["dark"], H_HIGH)
		c.fill(5, by, 9, 1, s["light"], H_HIGH)
	for cy in [13, 27, 41]:
		c.fill(7, cy, 4, 4, OUTLINE, H_HIGH)
		c.fill(8, cy + 1, 2, 2, ArtStyle.CYAN_GLOW, H_HIGH)
		c.px(8, cy + 1, ArtStyle.WHITE, H_HIGH)
	# top and bottom fins
	rrect(c, 21, 5, 7, 12, OUTLINE, H_HIGH, 1)
	raised_rrect(c, 22, 6, 5, 10, s["base"], H_RAISED, 1)
	rrect(c, 21, 47, 7, 12, OUTLINE, H_HIGH, 1)
	raised_rrect(c, 22, 48, 5, 10, s["base"], H_RAISED, 1)
	# twin rails
	for ry in [19, 38]:
		c.fill(13, ry, 17, 7, OUTLINE, H_HIGH)
		c.fill(14, ry + 1, 15, 5, ArtStyle.METAL, H_RAISED)
		c.fill(14, ry + 1, 15, 1, ArtStyle.METAL_LIGHT, H_HIGH)
		c.fill(14, ry + 5, 15, 1, ArtStyle.METAL_DARK, H_RAISED)
		# muzzle coil
		c.fill(26, ry - 1, 4, 9, OUTLINE, H_HIGH)
		c.fill(27, ry, 2, 7, s["base"], H_HIGH)
		c.fill(27, ry, 1, 7, s["light"], H_HIGH)
		c.px(28, ry + 3, s["deep"], H_HIGH)
	# rail clamps
	for cy2 in [18, 38]:
		c.fill(19, cy2, 4, 8, OUTLINE, H_HIGH)
		c.fill(20, cy2 + 1, 2, 6, s["light"], H_RAISED)
		c.fill(20, cy2 + 1, 2, 1, ArtStyle.WHITE, H_HIGH)
		c.px(21, cy2 + 4, s["deep"], H_HIGH)
	# energy slit between the rails
	c.fill(21, 30, 8, 4, OUTLINE, H_RECESS)
	c.fill(22, 31, 6, 2, ArtStyle.CYAN_GLOW, H_RECESS)
	c.px(27, 31, ArtStyle.WHITE, H_RECESS)
	# charge cables
	c.fill(14, 27, 2, 3, ArtStyle.METAL_DARK, H_RAISED)
	c.fill(14, 35, 2, 3, ArtStyle.METAL_DARK, H_RAISED)

static func _wpn_missile(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	frame(c, 0, 0, 32, 64, s)
	c.outline(4, 4, 24, 56, s["deep"], H_RECESS)
	c.fill(5, 5, 22, 54, Color(0.12, 0.07, 0.08), H_RECESS)
	# top/bottom housing strips
	raised_rrect(c, 5, 4, 22, 4, s["base"], H_RAISED, 1)
	raised_rrect(c, 5, 56, 22, 4, s["base"], H_RAISED, 1)
	hazard_v(c, 7, 5, 16, 1, 3, H_PANEL)
	hazard_v(c, 7, 58, 16, 1, 3, H_PANEL)
	# two launch tubes
	for cy: int in [17, 48]:
		c.disc(15.0, float(cy), 10.5, OUTLINE, H_HIGH)
		c.disc(15.0, float(cy), 9.5, ArtStyle.METAL_DARK, H_RAISED)
		arc(c, 15.0, float(cy), 9.5, 7.8, 185, 275, ArtStyle.METAL, H_HIGH)
		c.disc(15.0, float(cy), 8.0, Color(0.04, 0.045, 0.075), H_RECESS)
		# fins at the tail
		c.poly(PackedVector2Array([Vector2(7, cy - 1), Vector2(12, cy - 1), Vector2(9, cy - 6)]), OUTLINE, H_RAISED)
		c.poly(PackedVector2Array([Vector2(8, cy - 2), Vector2(11, cy - 2), Vector2(9, cy - 5)]), s["dark"], H_RAISED)
		c.poly(PackedVector2Array([Vector2(7, cy + 2), Vector2(12, cy + 2), Vector2(9, cy + 7)]), OUTLINE, H_RAISED)
		c.poly(PackedVector2Array([Vector2(8, cy + 3), Vector2(11, cy + 3), Vector2(9, cy + 6)]), s["dark"], H_RAISED)
		# missile body
		c.fill(8, cy - 3, 14, 7, OUTLINE, H_HIGH)
		c.fill(9, cy - 3, 12, 5, ArtStyle.METAL, H_RAISED)
		c.fill(9, cy - 3, 12, 1, ArtStyle.METAL_LIGHT, H_HIGH)
		c.fill(9, cy + 1, 12, 1, ArtStyle.METAL_DARK, H_RAISED)
		c.fill(14, cy - 3, 3, 5, s["base"], H_HIGH)
		c.px(14, cy - 3, s["light"], H_HIGH)
		# nose cone
		c.poly(PackedVector2Array([Vector2(19, cy - 5), Vector2(28, cy), Vector2(19, cy + 5)]), OUTLINE, H_HIGH)
		c.poly(PackedVector2Array([Vector2(20, cy - 3.5), Vector2(26, cy), Vector2(20, cy + 3.5)]), Color(1.0, 0.62, 0.25), H_HIGH)
		c.px(21, cy - 2, Color(1.0, 0.85, 0.55), H_HIGH)
		c.px(22, cy - 2, Color(1.0, 0.85, 0.55), H_HIGH)
		# tube rim bolts
		c.px(15, cy - 9, ArtStyle.METAL_LIGHT, H_HIGH)
		c.px(6, cy, ArtStyle.METAL, H_HIGH)
	# separator bar
	c.fill(5, 31, 22, 2, ArtStyle.METAL_DARK, H_RAISED)
	c.fill(5, 31, 22, 1, ArtStyle.METAL, H_HIGH)

static func _wpn_plasma(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	var ramp: Array = ArtStyle.ramp("plasma")
	frame(c, 0, 0, 32, 32, s)
	c.outline(4, 4, 24, 24, s["deep"], H_RECESS)
	c.fill(5, 5, 22, 22, Color(0.13, 0.07, 0.08), H_RECESS)
	# nozzle cone on the right
	c.poly(PackedVector2Array([Vector2(19, 9), Vector2(29, 6), Vector2(29, 25), Vector2(19, 22)]), OUTLINE, H_HIGH)
	c.poly(PackedVector2Array([Vector2(20, 10.5), Vector2(28, 8), Vector2(28, 23), Vector2(20, 20.5)]), s["base"], H_RAISED)
	c.poly(PackedVector2Array([Vector2(20, 10), Vector2(29, 7), Vector2(29, 9), Vector2(21, 12)]), s["light"], H_HIGH)
	c.poly(PackedVector2Array([Vector2(20, 21), Vector2(29, 24), Vector2(29, 26), Vector2(20, 23)]), s["dark"], H_RAISED)
	c.ellipse(26.5, 15.5, 2.6, 6.6, OUTLINE, H_RECESS)
	c.hot_ellipse(26.5, 15.5, 1.7, 5.4, ramp, H_RECESS)
	c.ellipse(26.5, 15.5, 0.9, 3.2, ArtStyle.lighten(ramp[0], 0.4), H_RECESS)
	c.glow_ellipse(26.5, 15.5, 0.9, 3.2, ArtStyle.WHITE)
	# rear coil pack
	rrect(c, 4, 9, 9, 14, OUTLINE, H_HIGH, 2)
	raised_rrect(c, 5, 10, 7, 12, s["base"], H_RAISED, 1)
	c.fill(5, 12, 7, 2, s["dark"], H_HIGH)
	c.fill(5, 18, 7, 2, s["dark"], H_HIGH)
	c.fill(5, 12, 7, 1, s["light"], H_HIGH)
	c.fill(5, 18, 7, 1, s["light"], H_HIGH)
	# containment prongs
	c.fill(18, 11, 4, 2, OUTLINE, H_HIGH)
	c.fill(19, 11, 3, 1, ArtStyle.METAL, H_HIGH)
	c.fill(18, 19, 4, 2, OUTLINE, H_HIGH)
	c.fill(19, 20, 3, 1, ArtStyle.METAL_DARK, H_HIGH)
	# plasma orb
	c.disc(14.5, 15.5, 7.2, OUTLINE, H_HIGH)
	c.disc(14.5, 15.5, 6.2, s["dark"], H_RAISED)
	c.hot_disc(14.5, 15.5, 5.6, ramp, H_HIGH)
	c.fill(13, 13, 2, 2, ArtStyle.WHITE, H_HIGH)
	c.glow_fill(13, 13, 2, 2, ArtStyle.WHITE)

static func _wpn_arc(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	var ramp: Array = ArtStyle.ramp("arc")
	frame(c, 0, 0, 32, 32, s)
	c.outline(4, 4, 24, 24, s["deep"], H_RECESS)
	c.fill(5, 5, 22, 22, Color(0.11, 0.07, 0.1), H_RECESS)
	# induction coils
	raised_rrect(c, 4, 11, 8, 10, s["base"], H_RAISED, 2)
	for bx in [5, 8]:
		c.fill(bx, 7, 3, 18, OUTLINE, H_HIGH)
		c.fill(bx, 8, 2, 16, ArtStyle.METAL, H_RAISED)
		c.fill(bx, 8, 1, 16, ArtStyle.METAL_LIGHT, H_HIGH)
		c.fill(bx, 12, 2, 1, ArtStyle.METAL_DARK, H_HIGH)
		c.fill(bx, 19, 2, 1, ArtStyle.METAL_DARK, H_HIGH)
	# upper electrode prong
	c.poly(PackedVector2Array([Vector2(11, 9), Vector2(24, 6), Vector2(29, 8), Vector2(29, 11), Vector2(24, 10), Vector2(12, 13)]), OUTLINE, H_HIGH)
	c.poly(PackedVector2Array([Vector2(12, 10), Vector2(24, 7.5), Vector2(28, 9), Vector2(28, 10), Vector2(24, 9.5), Vector2(12, 12)]), ArtStyle.METAL, H_RAISED)
	c.line(12, 10, 24, 7, ArtStyle.METAL_LIGHT, 1, H_HIGH)
	# lower electrode prong
	c.poly(PackedVector2Array([Vector2(11, 23), Vector2(24, 26), Vector2(29, 24), Vector2(29, 21), Vector2(24, 22), Vector2(12, 19)]), OUTLINE, H_HIGH)
	c.poly(PackedVector2Array([Vector2(12, 22), Vector2(24, 24.5), Vector2(28, 23), Vector2(28, 22), Vector2(24, 22.5), Vector2(12, 20)]), ArtStyle.METAL, H_RAISED)
	c.line(12, 22, 24, 25, ArtStyle.METAL_DARK, 1, H_RAISED)
	# centre insulator
	c.fill(12, 14, 4, 4, OUTLINE, H_HIGH)
	c.fill(13, 15, 2, 2, ArtStyle.METAL_DARK, H_HIGH)
	# electrode tips (glowing)
	c.fill(27, 8, 2, 3, ramp[0], H_HIGH)
	c.glow_fill(27, 8, 2, 3, ramp[1])
	c.fill(27, 21, 2, 3, ramp[0], H_HIGH)
	c.glow_fill(27, 21, 2, 3, ramp[1])
	# crackling arc
	var pts := [Vector2(27, 11), Vector2(24, 14), Vector2(27, 16), Vector2(23, 18), Vector2(26, 19), Vector2(27, 21)]
	for i in pts.size() - 1:
		var a: Vector2 = pts[i]
		var b: Vector2 = pts[i + 1]
		c.line(int(a.x), int(a.y), int(b.x), int(b.y), ramp[1], 2, H_HIGH)
		c.glow_line(int(a.x), int(a.y), int(b.x), int(b.y), ramp[1], 2)
	for i in pts.size() - 1:
		var a2: Vector2 = pts[i]
		var b2: Vector2 = pts[i + 1]
		c.line(int(a2.x), int(a2.y), int(b2.x), int(b2.y), ramp[0], 1, H_HIGH)
		c.glow_line(int(a2.x), int(a2.y), int(b2.x), int(b2.y), ramp[0], 1)
	c.fill(24, 13, 2, 2, ArtStyle.WHITE, H_HIGH)
	c.glow_fill(24, 13, 2, 2, ArtStyle.WHITE)

static func _wpn_beam(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	var ramp: Array = ArtStyle.ramp("beam")
	frame(c, 0, 0, 32, 64, s)
	c.outline(4, 4, 24, 56, s["deep"], H_RECESS)
	c.fill(5, 5, 22, 54, Color(0.12, 0.07, 0.08), H_RECESS)
	# heat sink on the left
	rrect(c, 4, 6, 9, 52, OUTLINE, H_HIGH, 1)
	for i in 12:
		var fy: int = 8 + i * 4
		c.fill(5, fy, 7, 2, ArtStyle.METAL, H_RAISED)
		c.fill(5, fy, 7, 1, ArtStyle.METAL_LIGHT, H_HIGH)
		c.fill(5, fy + 3, 7, 1, ArtStyle.METAL_DEEP, H_RECESS)
	# coolant pipes above and below the lens
	for py in [9, 50]:
		c.fill(13, py, 13, 4, OUTLINE, H_HIGH)
		c.fill(14, py + 1, 11, 2, ArtStyle.METAL_DARK, H_RAISED)
		c.fill(14, py + 1, 11, 1, ArtStyle.METAL, H_HIGH)
	c.fill(13, 13, 2, 4, ArtStyle.METAL_DARK, H_HIGH)
	c.fill(13, 47, 2, 4, ArtStyle.METAL_DARK, H_HIGH)
	c.fill(24, 13, 2, 3, ArtStyle.METAL_DARK, H_HIGH)
	c.fill(24, 48, 2, 3, ArtStyle.METAL_DARK, H_HIGH)
	# emitter housing and lens
	c.disc(19.0, 31.5, 10.6, OUTLINE, H_HIGH)
	c.disc(19.0, 31.5, 9.6, s["dark"], H_RAISED)
	c.disc(19.0, 31.5, 8.6, s["base"], H_RAISED)
	arc(c, 19.0, 31.5, 9.6, 7.6, 185, 275, s["light"], H_HIGH)
	arc(c, 19.0, 31.5, 9.0, 7.8, 10, 80, s["deep"], H_RAISED)
	c.disc(19.0, 31.5, 6.8, OUTLINE, H_RECESS)
	c.hot_disc(19.0, 31.5, 5.8, ramp, H_HIGH)
	c.ellipse(19.0, 31.5, 2.2, 3.8, ArtStyle.lighten(ramp[0], 0.4), H_HIGH)
	c.glow_ellipse(19.0, 31.5, 2.2, 3.8, ArtStyle.WHITE)
	# focusing claws at the muzzle
	oline(c, 21, 24, 28, 20, ArtStyle.METAL, 3, H_RAISED)
	c.line(22, 23, 28, 19, ArtStyle.METAL_LIGHT, 1, H_HIGH)
	c.line(22, 24, 28, 21, ArtStyle.METAL_DARK, 1, H_RAISED)
	oline(c, 21, 39, 28, 43, ArtStyle.METAL, 3, H_RAISED)
	c.line(22, 40, 28, 44, ArtStyle.METAL_DARK, 1, H_RAISED)
	c.line(22, 39, 28, 42, ArtStyle.METAL_LIGHT, 1, H_HIGH)
	c.fill(27, 19, 2, 2, ramp[1], H_HIGH)
	c.glow_fill(27, 19, 2, 2, ramp[1])
	c.fill(27, 42, 2, 2, ramp[1], H_HIGH)
	c.glow_fill(27, 42, 2, 2, ramp[1])
	# hazard flashes on the frame
	hazard_diag(c, 5, 5, 5, 3, 2, H_PANEL)
	hazard_diag(c, 54, 56, 5, 3, 2, H_PANEL)

static func _wpn_mine(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	frame(c, 0, 0, 32, 32, s)
	c.outline(4, 4, 24, 24, s["deep"], H_RECESS)
	c.fill(5, 5, 22, 22, Color(0.12, 0.07, 0.08), H_RECESS)
	# launcher cradle rails
	c.fill(13, 5, 15, 3, OUTLINE, H_HIGH)
	c.fill(14, 6, 13, 1, ArtStyle.METAL, H_HIGH)
	c.fill(13, 24, 15, 3, OUTLINE, H_HIGH)
	c.fill(14, 25, 13, 1, ArtStyle.METAL_DARK, H_HIGH)
	# dispenser housing
	rrect(c, 4, 8, 10, 16, OUTLINE, H_HIGH, 2)
	raised_rrect(c, 5, 9, 8, 14, s["base"], H_RAISED, 1)
	hazard_h(c, 6, 11, 6, 2, 2, H_PANEL)
	hazard_h(c, 6, 20, 6, 2, 2, H_PANEL)
	c.fill(6, 15, 6, 1, s["dark"], H_PANEL)
	bolt(c, 7, 17, H_BOLT)
	# mine spikes
	for i in 8:
		var a: float = float(i) * PI / 4.0 + PI / 8.0
		var x0: int = int(round(19.5 + cos(a) * 5.0))
		var y0: int = int(round(15.5 + sin(a) * 5.0))
		var x1: int = int(round(19.5 + cos(a) * 10.0))
		var y1: int = int(round(15.5 + sin(a) * 10.0))
		c.line(x0, y0, x1, y1, OUTLINE, 4, H_HIGH)
		c.line(x0, y0, x1, y1, ArtStyle.METAL_DARK, 2, H_RAISED)
	# mine body
	c.disc(19.5, 15.5, 7.2, OUTLINE, H_HIGH)
	c.disc(19.5, 15.5, 6.2, ArtStyle.METAL_DEEP, H_RAISED)
	arc(c, 19.5, 15.5, 6.2, 4.6, 190, 280, ArtStyle.METAL, H_HIGH)
	c.ring(19.5, 15.5, 5.0, 5.0, 1.2, s["base"], H_RAISED)
	c.disc(19.5, 15.5, 2.8, ArtStyle.METAL, H_RAISED)
	c.fill(18, 14, 3, 3, Color(1.0, 0.45, 0.35), H_HIGH)
	c.px(19, 14, Color(1.0, 0.85, 0.75), H_HIGH)
	c.px(20, 16, Color(0.75, 0.2, 0.16), H_HIGH)

static func _wpn_torpedo(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	frame(c, 0, 0, 64, 64, s, H_BASE, 2)
	c.outline(5, 5, 54, 54, s["deep"], H_RECESS)
	c.fill(6, 6, 52, 52, Color(0.11, 0.065, 0.075), H_RECESS)
	hazard_v(c, 9, 4, 46, 2, 4, H_PANEL)
	hazard_v(c, 9, 58, 46, 2, 4, H_PANEL)
	# left status column
	raised_rrect(c, 5, 10, 8, 44, s["base"], H_RAISED, 2)
	c.fill(7, 13, 4, 3, Color(1.0, 0.45, 0.35), H_HIGH)
	c.px(7, 13, Color(1.0, 0.85, 0.75), H_HIGH)
	c.fill(7, 20, 4, 1, s["dark"], H_PANEL)
	c.fill(7, 24, 4, 1, s["dark"], H_PANEL)
	bolt(c, 8, 30, H_BOLT)
	c.fill(7, 44, 4, 1, s["dark"], H_PANEL)
	c.fill(7, 48, 4, 1, s["dark"], H_PANEL)
	# guide rails
	for cy: int in [20, 44]:
		c.fill(42, cy - 10, 13, 2, ArtStyle.METAL_DARK, H_RAISED)
		c.fill(42, cy + 9, 13, 2, ArtStyle.METAL_DARK, H_RAISED)
	# two big tubes with torpedoes
	for cy2: int in [20, 44]:
		c.disc(24.0, float(cy2), 12.2, OUTLINE, H_HIGH)
		c.disc(24.0, float(cy2), 11.2, ArtStyle.METAL_DARK, H_RAISED)
		arc(c, 24.0, float(cy2), 11.2, 9.2, 185, 275, ArtStyle.METAL, H_HIGH)
		c.disc(24.0, float(cy2), 9.2, Color(0.04, 0.045, 0.07), H_RECESS)
		# tail fins
		c.poly(PackedVector2Array([Vector2(15, cy2 - 1), Vector2(23, cy2 - 1), Vector2(18, cy2 - 8)]), OUTLINE, H_RAISED)
		c.poly(PackedVector2Array([Vector2(16, cy2 - 2), Vector2(21, cy2 - 2), Vector2(18, cy2 - 7)]), s["dark"], H_RAISED)
		c.poly(PackedVector2Array([Vector2(15, cy2 + 2), Vector2(23, cy2 + 2), Vector2(18, cy2 + 9)]), OUTLINE, H_RAISED)
		c.poly(PackedVector2Array([Vector2(16, cy2 + 3), Vector2(21, cy2 + 3), Vector2(18, cy2 + 8)]), s["dark"], H_RAISED)
		# body
		c.fill(15, cy2 - 5, 22, 10, OUTLINE, H_HIGH)
		c.fill(16, cy2 - 4, 20, 8, ArtStyle.METAL, H_RAISED)
		c.fill(16, cy2 - 4, 20, 1, ArtStyle.METAL_LIGHT, H_HIGH)
		c.fill(16, cy2 + 3, 20, 1, ArtStyle.METAL_DARK, H_RAISED)
		c.fill(25, cy2 - 4, 3, 8, s["base"], H_HIGH)
		c.fill(25, cy2 - 4, 3, 1, s["light"], H_HIGH)
		c.px(23, cy2 - 3, ArtStyle.HAZARD_Y, H_HIGH)
		# warhead nose
		c.poly(PackedVector2Array([Vector2(35, cy2 - 6), Vector2(48, cy2), Vector2(35, cy2 + 6)]), OUTLINE, H_HIGH)
		c.poly(PackedVector2Array([Vector2(36, cy2 - 4.5), Vector2(46, cy2), Vector2(36, cy2 + 4.5)]), Color(1.0, 0.62, 0.25), H_HIGH)
		c.line(37, cy2 - 3, 44, cy2, Color(1.0, 0.86, 0.6), 1, H_HIGH)
		c.px(39, cy2 - 1, s["base"], H_HIGH)
		c.px(40, cy2 - 1, s["base"], H_HIGH)
		# tube rim
		c.px(24, cy2 - 11, ArtStyle.METAL_LIGHT, H_HIGH)
		c.px(13, cy2 - 2, ArtStyle.METAL, H_HIGH)
		c.px(13, cy2 + 2, ArtStyle.METAL, H_HIGH)
	# centre divider
	c.fill(16, 31, 44, 2, ArtStyle.METAL_DARK, H_PANEL)
	c.fill(16, 31, 44, 1, ArtStyle.METAL, H_PANEL)

# ================================================================== utility

static func _tractor(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	var ramp: Array = ArtStyle.ramp("tractor")
	frame(c, 0, 0, 32, 32, s)
	c.outline(4, 4, 24, 24, s["deep"], H_RECESS)
	c.fill(5, 5, 22, 22, Color(0.05, 0.12, 0.07), H_RECESS)
	# generator pack
	raised_rrect(c, 4, 8, 9, 16, s["base"], H_RAISED, 2)
	c.fill(6, 10, 2, 12, ArtStyle.lighten(s["base"], 0.38), H_RAISED)
	for gy in [13, 16, 19]:
		c.fill(8, gy, 4, 1, s["dark"], H_PANEL)
	c.fill(5, 21, 2, 2, ArtStyle.ramp("led_green")[1], H_HIGH)
	# emitter support frame
	c.fill(12, 6, 9, 2, OUTLINE, H_RAISED)
	c.fill(13, 6, 7, 1, ArtStyle.METAL_DARK, H_RAISED)
	c.fill(12, 23, 9, 2, OUTLINE, H_RAISED)
	c.fill(13, 24, 7, 1, ArtStyle.METAL_DARK, H_RAISED)
	# emitter dish
	c.disc(16.5, 15.5, 8.0, OUTLINE, H_HIGH)
	c.disc(16.5, 15.5, 7.0, s["dark"], H_RAISED)
	c.disc(16.5, 15.5, 6.0, s["base"], H_RAISED)
	arc(c, 16.5, 15.5, 7.0, 5.4, 185, 275, s["light"], H_HIGH)
	c.disc(16.5, 15.5, 4.6, OUTLINE, H_RECESS)
	c.hot_disc(16.5, 15.5, 3.8, ramp, H_HIGH)
	c.fill(16, 14, 2, 2, ArtStyle.WHITE, H_HIGH)
	c.glow_fill(16, 14, 2, 2, ArtStyle.WHITE)
	# projected beam rings opening toward +X
	arc(c, 16.5, 15.5, 9.2, 8.2, -33.0, 33.0, ramp[1], H_RECESS)
	arc(c, 16.5, 15.5, 9.2, 8.2, -33.0, 33.0, ramp[1], -1.0, true)
	arc(c, 16.5, 15.5, 12.4, 11.3, -26.0, 26.0, ramp[2], H_RECESS)
	arc(c, 16.5, 15.5, 12.4, 11.3, -26.0, 26.0, ramp[2], -1.0, true)
	c.px(28, 15, ramp[0], H_HIGH)
	c.glow_px(28, 15, ramp[0])
	c.px(28, 16, ramp[0], H_HIGH)
	c.glow_px(28, 16, ramp[0])

static func _drill(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	frame(c, 0, 0, 32, 32, s)
	c.outline(4, 4, 24, 24, s["deep"], H_RECESS)
	c.fill(5, 5, 22, 22, Color(0.05, 0.12, 0.07), H_RECESS)
	# motor housing
	raised_rrect(c, 4, 8, 10, 16, s["base"], H_RAISED, 2)
	c.fill(6, 10, 2, 12, ArtStyle.lighten(s["base"], 0.38), H_RAISED)
	c.fill(8, 11, 4, 1, s["dark"], H_PANEL)
	c.fill(8, 15, 4, 1, s["dark"], H_PANEL)
	c.fill(8, 19, 4, 1, s["dark"], H_PANEL)
	bolt(c, 6, 21, H_BOLT)
	# cone drill bit
	c.poly(PackedVector2Array([Vector2(12, 4), Vector2(29, 15.5), Vector2(12, 27)]), OUTLINE, H_HIGH)
	c.poly(PackedVector2Array([Vector2(14, 7), Vector2(27, 15.5), Vector2(14, 24)]), ArtStyle.METAL, H_RAISED)
	c.line(14, 7, 26, 15, ArtStyle.METAL_LIGHT, 1, H_HIGH)
	c.line(14, 24, 26, 16, ArtStyle.METAL_DARK, 1, H_RAISED)
	# spiral flutes
	for k in 3:
		var tx: int = 15 + k * 4
		var ty: float = 7.0 + float(tx - 14) * 8.5 / 13.0
		var bx: int = tx + 3
		var by: float = 24.0 - float(bx - 14) * 8.5 / 13.0
		c.line(tx, int(round(ty)) + 1, bx, int(round(by)) - 1, ArtStyle.METAL_DARK, 1, H_RECESS)
		c.line(tx - 1, int(round(ty)) + 2, bx - 1, int(round(by)) - 1, ArtStyle.METAL_LIGHT, 1, H_RAISED)
	# collar
	c.fill(12, 5, 3, 22, OUTLINE, H_HIGH)
	c.fill(13, 6, 1, 20, s["base"], H_HIGH)
	c.px(13, 8, s["light"], H_HIGH)
	c.px(13, 15, s["light"], H_HIGH)
	c.px(13, 22, s["light"], H_HIGH)
	# hard tip
	c.fill(28, 15, 1, 2, ArtStyle.HAZARD_Y, H_HIGH)
	c.px(27, 15, ArtStyle.lighten(ArtStyle.HAZARD_Y, 0.4), H_HIGH)

static func _repair(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	frame(c, 0, 0, 32, 32, s)
	c.outline(4, 4, 24, 24, s["deep"], H_RECESS)
	c.fill(5, 5, 22, 22, Color(0.05, 0.12, 0.07), H_RECESS)
	# base mount with cross emblem
	raised_rrect(c, 4, 10, 9, 13, s["base"], H_RAISED, 2)
	c.fill(6, 14, 5, 5, s["deep"], H_PANEL)
	c.fill(8, 11, 1, 11, s["deep"], H_PANEL)
	c.fill(6, 16, 5, 1, ArtStyle.lighten(s["base"], 0.5), H_HIGH)
	c.fill(8, 12, 1, 9, ArtStyle.lighten(s["base"], 0.5), H_HIGH)
	bolt(c, 5, 20, H_BOLT)
	# lower arm
	oline(c, 10, 17, 16, 9, s["base"], 4, H_RAISED)
	c.line(10, 16, 16, 8, s["light"], 1, H_HIGH)
	c.line(10, 18, 16, 10, s["dark"], 1, H_RAISED)
	# upper arm
	oline(c, 16, 9, 23, 14, ArtStyle.METAL, 3, H_RAISED)
	c.line(16, 8, 23, 13, ArtStyle.METAL_LIGHT, 1, H_HIGH)
	c.line(16, 10, 23, 15, ArtStyle.METAL_DARK, 1, H_RAISED)
	# claws
	oline(c, 24, 13, 28, 10, ArtStyle.METAL, 2, H_RAISED)
	oline(c, 24, 15, 28, 18, ArtStyle.METAL, 2, H_RAISED)
	c.px(28, 10, ArtStyle.METAL_LIGHT, H_HIGH)
	c.px(28, 18, ArtStyle.METAL_LIGHT, H_HIGH)
	# welding tip
	c.fill(27, 14, 2, 2, Color(1.0, 0.95, 0.6), H_HIGH)
	c.px(27, 14, ArtStyle.WHITE, H_HIGH)
	# joints
	for j: Vector2 in [Vector2(10, 17), Vector2(16, 9), Vector2(23, 14)]:
		c.disc(j.x, j.y, 3.2, OUTLINE, H_HIGH)
		c.disc(j.x, j.y, 2.2, ArtStyle.METAL_LIGHT, H_HIGH)
		c.px(int(j.x) - 1, int(j.y) - 1, ArtStyle.WHITE, H_HIGH)
		c.px(int(j.x), int(j.y), s["deep"], H_HIGH)

# ================================================================== crew

static func _bunk(c: PixelCanvas, x0: int, y0: int, w: int, h: int, s: Dictionary) -> void:
	var br: Dictionary = ArtStyle.suit("control")
	rrect(c, x0 - 1, y0 - 1, w + 2, h + 2, OUTLINE, H_RECESS, 2)
	rrect(c, x0, y0, w, h, Color(0.07, 0.085, 0.12), H_RECESS, 2)
	# pillow
	raised_rrect(c, x0 + 2, y0 + 3, 6, h - 6, s["light"], H_RAISED, 2)
	# mattress
	raised_rrect(c, x0 + 8, y0 + 2, w - 10, h - 4, s["base"], H_RAISED, 2)
	# blanket
	c.fill(x0 + 11, y0 + 2, w - 13, h - 4, br["base"], H_RAISED)
	c.fill(x0 + 13, y0 + 2, 1, h - 4, br["light"], H_RAISED)
	c.fill(x0 + 17, y0 + 2, 1, h - 4, br["dark"], H_RAISED)
	c.fill(x0 + 11, y0 + 2, w - 13, 1, br["light"], H_HIGH)
	c.fill(x0 + 11, y0 + h - 3, w - 13, 1, br["deep"], H_RAISED)

static func _quarters(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	frame(c, 0, 0, 64, 32, s)
	c.outline(4, 4, 56, 24, s["deep"], H_RECESS)
	c.fill(5, 5, 54, 22, s["base"], H_PANEL)
	_bunk(c, 6, 6, 23, 20, s)
	_bunk(c, 35, 6, 23, 20, s)
	# centre locker column
	c.fill(30, 5, 4, 22, OUTLINE, H_HIGH)
	c.fill(31, 6, 2, 20, s["base"], H_RAISED)
	c.fill(31, 6, 1, 20, s["light"], H_HIGH)
	bolt(c, 31, 9, H_HIGH)
	bolt(c, 31, 21, H_HIGH)
	c.fill(31, 15, 2, 2, ArtStyle.METAL_DARK, H_HIGH)
	# vents along the top and bottom frame interior
	for vx in [10, 14, 40, 44]:
		c.fill(vx, 3, 2, 1, s["dark"], H_PANEL)
		c.fill(vx, 28, 2, 1, s["dark"], H_PANEL)

static func _medbay(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	var rs: Dictionary = ArtStyle.suit("weapon")
	frame(c, 0, 0, 32, 32, s)
	c.outline(4, 4, 24, 24, s["deep"], H_RECESS)
	block(c, 5, 5, 22, 22, s, H_PANEL)
	# red cross with dark border
	c.fill(12, 5, 8, 22, rs["deep"], H_RAISED)
	c.fill(5, 12, 22, 8, rs["deep"], H_RAISED)
	c.fill(13, 6, 6, 20, rs["base"], H_RAISED)
	c.fill(6, 13, 20, 6, rs["base"], H_RAISED)
	c.fill(13, 6, 2, 20, rs["light"], H_HIGH)
	c.fill(6, 13, 20, 2, rs["light"], H_HIGH)
	c.fill(18, 14, 1, 12, rs["dark"], H_RAISED)
	c.fill(19, 6, 1, 14, rs["dark"], H_RAISED)
	c.fill(14, 18, 5, 1, rs["dark"], H_RAISED)
	# small monitor lights
	c.fill(6, 6, 2, 2, ArtStyle.CYAN_GLOW, H_HIGH)
	c.px(6, 6, ArtStyle.WHITE, H_HIGH)
	c.fill(24, 24, 2, 2, ArtStyle.ramp("led_green")[1], H_HIGH)
	c.fill(7, 25, 5, 1, s["dark"], H_PANEL)
	c.fill(20, 6, 5, 1, s["dark"], H_PANEL)

static func _brig(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	frame(c, 0, 0, 32, 32, s)
	c.outline(4, 4, 24, 24, s["deep"], H_RECESS)
	rrect(c, 5, 5, 22, 22, OUTLINE, H_RECESS, 2)
	rrect(c, 6, 6, 20, 20, Color(0.05, 0.06, 0.095), H_RECESS, 2)
	c.fill(7, 6, 18, 5, Color(0.085, 0.1, 0.15), H_RECESS)
	# hazard strip at the top of the frame
	hazard_v(c, 7, 3, 18, 1, 3, H_PANEL)
	# bars
	for bx in [8, 13, 18, 23]:
		c.fill(bx, 6, 2, 20, OUTLINE, H_HIGH)
		c.fill(bx, 7, 1, 18, ArtStyle.METAL, H_HIGH)
		c.px(bx, 7, ArtStyle.METAL_LIGHT, H_HIGH)
		c.px(bx, 24, ArtStyle.METAL_DARK, H_HIGH)
	# crossbar
	c.fill(6, 14, 20, 2, OUTLINE, H_HIGH)
	c.fill(6, 14, 20, 1, ArtStyle.METAL_DARK, H_HIGH)
	# lock box
	rrect(c, 22, 13, 6, 8, OUTLINE, H_HIGH, 1)
	c.fill(23, 14, 4, 6, ArtStyle.HAZARD_Y, H_HIGH)
	c.fill(24, 15, 2, 1, ArtStyle.INK, H_HIGH)
	c.fill(24, 16, 1, 2, ArtStyle.INK, H_HIGH)
	c.px(23, 14, ArtStyle.lighten(ArtStyle.HAZARD_Y, 0.4), H_HIGH)
	# heavy bottom sill
	c.fill(6, 25, 20, 1, Color(0.03, 0.035, 0.055), H_RECESS)

static func _turret_int(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	frame(c, 0, 0, 32, 32, s)
	c.outline(4, 4, 24, 24, s["deep"], H_RECESS)
	c.fill(5, 5, 22, 22, Color(0.045, 0.07, 0.14), H_RECESS)
	# ceiling mount plate
	c.disc(11.5, 15.5, 9.5, OUTLINE, H_HIGH)
	c.disc(11.5, 15.5, 8.5, s["dark"], H_RAISED)
	c.disc(11.5, 15.5, 7.2, s["base"], H_RAISED)
	arc(c, 11.5, 15.5, 8.5, 6.4, 185, 275, s["light"], H_HIGH)
	arc(c, 11.5, 15.5, 7.6, 6.2, 10, 80, s["deep"], H_RAISED)
	# twin barrels
	for cy: int in [12, 19]:
		c.fill(14, cy - 2, 16, 5, OUTLINE, H_HIGH)
		c.fill(15, cy - 1, 14, 3, ArtStyle.METAL, H_RAISED)
		c.fill(15, cy - 1, 14, 1, ArtStyle.METAL_LIGHT, H_HIGH)
		c.fill(15, cy + 1, 14, 1, ArtStyle.METAL_DARK, H_RAISED)
		c.fill(28, cy - 1, 1, 3, ArtStyle.INK, H_RECESS)
		c.fill(21, cy - 2, 2, 5, OUTLINE, H_HIGH)
		c.fill(21, cy - 1, 2, 3, s["base"], H_HIGH)
	# glowing red sensor eye (bright albedo, non-emissive part)
	c.fill(8, 14, 4, 4, OUTLINE, H_HIGH)
	c.fill(9, 15, 3, 2, Color(1.0, 0.35, 0.3), H_HIGH)
	c.px(9, 15, Color(1.0, 0.88, 0.75), H_HIGH)
	# corner bolts
	bolt(c, 4, 4, H_BOLT)
	bolt(c, 26, 4, H_BOLT)
	bolt(c, 4, 26, H_BOLT)
	bolt(c, 26, 26, H_BOLT)
	# ammo feed
	c.fill(4, 25, 6, 3, OUTLINE, H_HIGH)
	c.fill(5, 26, 4, 1, ArtStyle.HAZARD_D, H_HIGH)
	c.px(5, 26, ArtStyle.HAZARD_Y, H_HIGH)
	c.px(7, 26, ArtStyle.HAZARD_Y, H_HIGH)

static func _hangar(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	frame(c, 0, 0, 96, 96, s, H_BASE, 2)
	c.outline(5, 5, 86, 86, s["deep"], H_RECESS)
	c.fill(6, 6, 84, 84, Color(0.1, 0.1, 0.12), H_RECESS)
	# header beam with warning lamps
	c.fill(6, 5, 84, 8, OUTLINE, H_HIGH)
	c.fill(7, 6, 82, 6, ArtStyle.METAL_DARK, H_RAISED)
	c.fill(7, 6, 82, 1, ArtStyle.METAL, H_HIGH)
	for lx in [14, 44, 74]:
		c.fill(lx, 7, 6, 4, s["light"], H_HIGH)
		c.fill(lx + 2, 8, 2, 2, ArtStyle.ORANGE, H_HIGH)
		c.px(lx + 2, 8, ArtStyle.lighten(ArtStyle.ORANGE, 0.5), H_HIGH)
	for bx2 in [24, 34, 56, 66]:
		c.px(bx2, 9, ArtStyle.INK, H_RECESS)
	# footer rail
	c.fill(6, 84, 84, 8, OUTLINE, H_HIGH)
	c.fill(7, 85, 82, 6, ArtStyle.METAL_DARK, H_RAISED)
	c.fill(7, 85, 82, 1, ArtStyle.METAL, H_HIGH)
	for rx in range(12, 84, 10):
		c.fill(rx, 88, 5, 2, ArtStyle.INK, H_RECESS)
	# side rails
	for sx in [5, 86]:
		c.fill(sx, 13, 5, 71, OUTLINE, H_HIGH)
		c.fill(sx + 1, 14, 3, 69, ArtStyle.METAL_DARK, H_RAISED)
		c.fill(sx + 1, 14, 1, 69, ArtStyle.METAL, H_HIGH)
	# door surround
	c.fill(10, 13, 76, 71, OUTLINE, H_HIGH)
	c.fill(11, 14, 74, 69, ArtStyle.METAL_DARK, H_PANEL)
	# big striped door (diagonal hazard stripes, slightly raised)
	for yy in range(16, 81):
		for xx in range(12, 84):
			var on: bool = int(floor(float((xx - 12) + (yy - 16)) / 10.0)) % 2 == 0
			if on:
				c.px(xx, yy, ArtStyle.HAZARD_Y, H_RAISED)
			else:
				c.px(xx, yy, ArtStyle.HAZARD_D, H_PANEL)
	# door horizontal seams
	for sy in [38, 59]:
		c.fill(12, sy, 72, 1, OUTLINE, H_RECESS)
	# centre seam
	c.fill(47, 16, 2, 65, OUTLINE, H_RECESS)
	# locking lugs across the seam
	for ly in [23, 43, 63]:
		rrect(c, 40, ly, 16, 9, OUTLINE, H_HIGH, 2)
		raised_rrect(c, 41, ly + 1, 14, 7, ArtStyle.METAL_DARK, H_RAISED, 1)
		c.fill(44, ly + 3, 8, 3, ArtStyle.METAL, H_HIGH)
		c.px(47, ly + 4, ArtStyle.INK, H_HIGH)
		c.px(48, ly + 4, ArtStyle.INK, H_HIGH)
		bolt(c, 42, ly + 2, H_HIGH)
		bolt(c, 51, ly + 2, H_HIGH)
	# door number bars on the left leaf
	c.fill(17, 69, 12, 2, s["light"], H_HIGH)
	c.fill(17, 73, 8, 2, s["light"], H_HIGH)

static func _drone_marker(c: PixelCanvas, cx: int, cy: int, eye: Color) -> void:
	# A tiny drone silhouette pointing +X, used inside drone-bay pads.
	c.fill(cx - 8, cy - 1, 3, 3, Color(1.0, 0.62, 0.25), H_RECESS)
	c.px(cx - 8, cy, Color(1.0, 0.92, 0.65), H_RECESS)
	rrect(c, cx - 6, cy - 3, 13, 7, OUTLINE, H_RECESS, 2)
	rrect(c, cx - 5, cy - 2, 11, 5, ArtStyle.METAL, H_RAISED, 2)
	c.fill(cx - 4, cy - 2, 7, 1, ArtStyle.METAL_LIGHT, H_HIGH)
	c.fill(cx + 1, cy - 1, 2, 2, eye, H_HIGH)
	c.px(cx + 1, cy - 1, ArtStyle.WHITE, H_HIGH)
	c.fill(cx - 1, cy - 5, 3, 2, OUTLINE, H_HIGH)
	c.fill(cx - 1, cy + 4, 3, 2, OUTLINE, H_HIGH)
	c.px(cx, cy - 4, ArtStyle.METAL_LIGHT, H_HIGH)
	c.px(cx, cy + 4, ArtStyle.METAL_DARK, H_HIGH)

static func _dronebay(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	frame(c, 0, 0, 64, 64, s, H_BASE, 2)
	c.outline(5, 5, 54, 54, s["deep"], H_RECESS)
	c.fill(6, 6, 52, 52, Color(0.07, 0.075, 0.1), H_RECESS)
	# connector channels between the pads
	c.fill(30, 18, 4, 4, ArtStyle.METAL_DARK, H_RAISED)
	c.fill(30, 42, 4, 4, ArtStyle.METAL_DARK, H_RAISED)
	c.fill(18, 30, 4, 4, ArtStyle.METAL_DARK, H_RAISED)
	c.fill(42, 30, 4, 4, ArtStyle.METAL_DARK, H_RAISED)
	# four circular launch pads with docked drones
	var pads := [Vector2i(20, 20), Vector2i(44, 20), Vector2i(20, 44), Vector2i(44, 44)]
	for i in pads.size():
		var cx: int = pads[i].x
		var cy: int = pads[i].y
		c.disc(cx, cy, 11.2, OUTLINE, H_HIGH)
		c.disc(cx, cy, 10.2, ArtStyle.METAL_DARK, H_RAISED)
		arc(c, cx, cy, 10.2, 8.4, 185, 275, ArtStyle.METAL, H_HIGH)
		arc(c, cx, cy, 10.0, 8.6, 10, 80, ArtStyle.METAL_DEEP, H_RAISED)
		c.disc(cx, cy, 8.2, Color(0.045, 0.055, 0.085), H_RECESS)
		_drone_marker(c, cx, cy, ArtStyle.ramp("eye")[1] if i % 2 == 0 else ArtStyle.CYAN_GLOW)
		# status LED on the rim
		var led: Color = ArtStyle.ramp("led_green")[1] if i != 3 else ArtStyle.HAZARD_Y
		c.fill(cx + 6, cy - 9, 3, 2, led, H_HIGH)
		c.px(cx + 6, cy - 9, ArtStyle.lighten(led, 0.5), H_HIGH)
	# corner bolts
	bolt(c, 6, 6, H_BOLT)
	bolt(c, 56, 6, H_BOLT)
	bolt(c, 6, 56, H_BOLT)
	bolt(c, 56, 56, H_BOLT)

static func _factory(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	frame(c, 0, 0, 64, 64, s, H_BASE, 2)
	c.outline(5, 5, 54, 54, s["deep"], H_RECESS)
	c.fill(6, 6, 52, 52, Color(0.09, 0.085, 0.1), H_RECESS)
	# top control cluster
	rrect(c, 22, 5, 20, 5, OUTLINE, H_HIGH, 1)
	c.fill(23, 6, 18, 3, s["base"], H_RAISED)
	c.fill(25, 7, 2, 2, ArtStyle.ramp("led_green")[1], H_HIGH)
	c.fill(30, 7, 2, 2, ArtStyle.HAZARD_Y, H_HIGH)
	c.fill(35, 7, 2, 2, ArtStyle.ramp("led_red")[1], H_HIGH)
	# conveyor belt
	c.fill(5, 34, 54, 11, OUTLINE, H_HIGH)
	c.fill(6, 35, 52, 9, Color(0.15, 0.16, 0.21), H_RAISED)
	for bx in range(10, 56, 6):
		c.fill(bx, 36, 1, 7, Color(0.09, 0.1, 0.14), H_RECESS)
	c.disc(8, 39.5, 3.6, OUTLINE, H_HIGH)
	c.disc(8, 39.5, 2.6, ArtStyle.METAL, H_RAISED)
	c.disc(55, 39.5, 3.6, OUTLINE, H_HIGH)
	c.disc(55, 39.5, 2.6, ArtStyle.METAL, H_RAISED)
	# half-built drone on the belt
	c.fill(28, 32, 9, 2, OUTLINE, H_HIGH)
	c.fill(29, 32, 7, 1, s["base"], H_RAISED)
	rrect(c, 23, 34, 17, 11, OUTLINE, H_HIGH, 2)
	raised_rrect(c, 24, 35, 15, 9, ArtStyle.METAL, H_RAISED, 2)
	c.fill(27, 37, 5, 4, ArtStyle.suit("control")["base"], H_HIGH)
	c.px(34, 38, ArtStyle.CYAN_GLOW, H_HIGH)
	c.px(35, 38, ArtStyle.CYAN_GLOW, H_HIGH)
	c.fill(25, 38, 2, 3, Color(1.0, 0.62, 0.25), H_HIGH)
	# gantry posts and beam
	for px in [12, 46]:
		c.fill(px, 13, 6, 21, OUTLINE, H_HIGH)
		c.fill(px + 1, 14, 4, 19, s["base"], H_RAISED)
		c.fill(px + 1, 14, 1, 19, s["light"], H_HIGH)
		c.fill(px + 3, 14, 1, 19, s["dark"], H_RAISED)
	c.fill(10, 8, 44, 7, OUTLINE, H_HIGH)
	c.fill(11, 9, 42, 5, ArtStyle.METAL_DARK, H_RAISED)
	c.fill(11, 9, 42, 1, ArtStyle.METAL, H_HIGH)
	c.fill(12, 10, 5, 3, ArtStyle.HAZARD_Y, H_HIGH)
	c.fill(47, 10, 5, 3, ArtStyle.HAZARD_Y, H_HIGH)
	# left robot arm with welding head
	oline(c, 29, 15, 29, 24, ArtStyle.METAL, 3, H_RAISED)
	c.line(28, 15, 28, 24, ArtStyle.METAL_LIGHT, 1, H_HIGH)
	c.fill(26, 24, 7, 5, OUTLINE, H_HIGH)
	c.fill(27, 25, 5, 3, ArtStyle.METAL_DARK, H_RAISED)
	c.px(28, 25, ArtStyle.HAZARD_Y, H_HIGH)
	c.px(29, 30, Color(1.0, 0.95, 0.6), H_HIGH)
	c.px(28, 31, Color(1.0, 0.78, 0.35), H_HIGH)
	c.px(30, 31, Color(1.0, 0.78, 0.35), H_HIGH)
	# right robot arm with gripper
	oline(c, 38, 15, 38, 22, ArtStyle.METAL, 3, H_RAISED)
	c.line(37, 15, 37, 22, ArtStyle.METAL_LIGHT, 1, H_HIGH)
	c.fill(34, 22, 9, 4, OUTLINE, H_HIGH)
	c.fill(35, 23, 3, 2, ArtStyle.METAL, H_RAISED)
	c.fill(39, 23, 3, 2, ArtStyle.METAL, H_RAISED)
	# spare part crates on the left
	rrect(c, 6, 20, 5, 10, OUTLINE, H_HIGH, 1)
	c.fill(7, 21, 3, 8, s["base"], H_RAISED)
	c.fill(7, 23, 3, 1, s["dark"], H_RAISED)
	# bottom control panel
	c.fill(8, 49, 48, 8, OUTLINE, H_HIGH)
	c.fill(9, 50, 46, 6, s["base"], H_RAISED)
	c.fill(9, 50, 46, 1, s["light"], H_HIGH)
	for i in 4:
		c.fill(12 + i * 4, 52, 2, 2, ArtStyle.ramp("led_green")[1] if i < 2 else ArtStyle.HAZARD_Y, H_HIGH)
	c.fill(32, 52, 12, 1, s["dark"], H_PANEL)
	c.fill(32, 54, 12, 1, s["dark"], H_PANEL)
	c.fill(48, 52, 4, 3, s["dark"], H_HIGH)
	bolt(c, 6, 6, H_BOLT)
	bolt(c, 56, 6, H_BOLT)
	bolt(c, 6, 56, H_BOLT)
	bolt(c, 56, 56, H_BOLT)

static func _lab(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	var gs: Dictionary = ArtStyle.suit("glass")
	frame(c, 0, 0, 64, 32, s)
	c.outline(4, 4, 56, 24, s["deep"], H_RECESS)
	c.fill(5, 5, 54, 22, s["deep"], H_RECESS)
	# glass observation window
	rrect(c, 4, 4, 29, 24, OUTLINE, H_RECESS, 2)
	rrect(c, 5, 5, 27, 22, Color(0.045, 0.125, 0.165), H_RECESS, 2)
	c.line(7, 10, 13, 6, Color(0.2, 0.36, 0.42), 1, H_RECESS)
	c.line(8, 12, 11, 10, Color(0.2, 0.36, 0.42), 1, H_RECESS)
	# erlenmeyer flask
	c.poly(PackedVector2Array([Vector2(15, 7), Vector2(21, 7), Vector2(28, 24), Vector2(9, 24)]), OUTLINE, H_HIGH)
	c.poly(PackedVector2Array([Vector2(16, 8), Vector2(20, 8), Vector2(26.5, 23), Vector2(10.5, 23)]), gs["dark"], H_RAISED)
	c.poly(PackedVector2Array([Vector2(13.5, 16), Vector2(22.5, 16), Vector2(26, 23), Vector2(11, 23)]), gs["light"], H_RAISED)
	c.fill(13, 16, 10, 1, ArtStyle.lighten(gs["light"], 0.35), H_HIGH)
	c.px(15, 14, gs["light"], H_RAISED)
	c.px(19, 12, gs["light"], H_RAISED)
	c.px(21, 15, gs["light"], H_RAISED)
	c.fill(15, 19, 2, 2, gs["base"], H_RAISED)
	c.fill(18, 18, 2, 1, gs["base"], H_RAISED)
	c.fill(14, 6, 8, 2, OUTLINE, H_HIGH)
	c.fill(15, 6, 6, 1, gs["light"], H_HIGH)
	# research console
	raised_rrect(c, 35, 6, 24, 21, s["base"], H_RAISED, 2)
	c.fill(37, 8, 20, 11, OUTLINE, H_HIGH)
	c.fill(38, 9, 18, 9, Color(0.04, 0.11, 0.14), H_HIGH)
	var graph := [Vector2(39, 16), Vector2(42, 12), Vector2(45, 14), Vector2(48, 10), Vector2(51, 12), Vector2(54, 10)]
	for i in graph.size() - 1:
		var a: Vector2 = graph[i]
		var b: Vector2 = graph[i + 1]
		c.line(int(a.x), int(a.y), int(b.x), int(b.y), ArtStyle.ramp("led_green")[1], 1, H_HIGH)
	c.px(42, 12, ArtStyle.WHITE, H_HIGH)
	c.px(48, 10, ArtStyle.WHITE, H_HIGH)
	c.px(54, 10, ArtStyle.WHITE, H_HIGH)
	for i in 4:
		c.fill(38 + i * 4, 21, 3, 2, s["dark"], H_HIGH)
		c.px(38 + i * 4, 21, s["light"], H_HIGH)
	c.fill(51, 21, 4, 2, ArtStyle.ORANGE, H_HIGH)
	# antenna
	c.line(58, 7, 60, 3, OUTLINE, 3, H_HIGH)
	c.line(58, 7, 60, 3, ArtStyle.METAL, 1, H_HIGH)
	c.px(60, 3, Color(1.0, 0.45, 0.35), H_HIGH)
	# divider strip
	c.fill(33, 5, 2, 22, OUTLINE, H_RAISED)
	c.fill(33, 6, 1, 20, s["base"], H_RAISED)

# ================================================================== logic

static func _logic_sensor(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	var ramp: Array = ArtStyle.ramp("logic")
	var grn: Array = ArtStyle.ramp("led_green")
	frame(c, 0, 0, 32, 32, s)
	c.outline(4, 4, 24, 24, s["deep"], H_RECESS)
	c.fill(5, 5, 22, 22, s["deep"], H_RECESS)
	# circuit traces
	c.line(12, 21, 20, 25, s["dark"], 2, H_PANEL)
	c.line(12, 21, 20, 25, s["light"], 1, H_PANEL)
	c.line(20, 25, 25, 25, s["dark"], 2, H_PANEL)
	c.line(20, 25, 25, 25, s["light"], 1, H_PANEL)
	c.fill(25, 24, 2, 2, ramp[1], H_HIGH)
	c.glow_fill(25, 24, 2, 2, ramp[1])
	# radar arcs opening toward +X
	var arcs := [[6.8, 5.6, 36.0, ramp[1], true], [10.2, 9.0, 32.0, ramp[1], true], [13.4, 12.2, 28.0, ramp[2], false]]
	for a: Array in arcs:
		var col: Color = a[3]
		arc(c, 8.5, 15.5, a[0], a[1], -a[2], a[2], col, H_HIGH)
		if a[4]:
			arc(c, 8.5, 15.5, a[0], a[1], -a[2], a[2], col, -1.0, true)
		else:
			arc(c, 8.5, 15.5, a[0], a[1], -a[2], a[2], ramp[1], -1.0, true)
	# emitter node
	c.disc(8.5, 15.5, 4.0, OUTLINE, H_HIGH)
	c.hot_disc(8.5, 15.5, 3.2, ramp, H_HIGH)
	c.fill(8, 14, 2, 2, ArtStyle.WHITE, H_HIGH)
	c.glow_fill(8, 14, 2, 2, ArtStyle.WHITE)
	# chip on the bottom-left
	rrect(c, 5, 22, 7, 5, OUTLINE, H_HIGH, 1)
	c.fill(6, 23, 5, 3, s["base"], H_HIGH)
	c.px(6, 21, s["light"], H_HIGH)
	c.px(8, 21, s["light"], H_HIGH)
	c.px(10, 21, s["light"], H_HIGH)
	# LEDs
	c.fill(25, 5, 2, 2, grn[1], H_HIGH)
	c.glow_fill(25, 5, 2, 2, grn[1])
	c.px(25, 5, grn[0], H_HIGH)
	c.line(23, 7, 19, 10, s["dark"], 1, H_PANEL)

static func _logic_timer(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	var ramp: Array = ArtStyle.ramp("logic")
	var grn: Array = ArtStyle.ramp("led_green")
	frame(c, 0, 0, 32, 32, s)
	c.outline(4, 4, 24, 24, s["deep"], H_RECESS)
	c.fill(5, 5, 22, 22, s["deep"], H_RECESS)
	# circuit traces
	c.line(5, 8, 9, 8, s["dark"], 2, H_PANEL)
	c.line(5, 8, 9, 8, s["light"], 1, H_PANEL)
	c.line(22, 23, 26, 23, s["dark"], 2, H_PANEL)
	c.line(22, 23, 26, 23, s["light"], 1, H_PANEL)
	# clock dial
	c.disc(15.5, 15.5, 10.4, OUTLINE, H_HIGH)
	c.disc(15.5, 15.5, 9.4, s["dark"], H_RAISED)
	c.disc(15.5, 15.5, 8.2, Color(0.09, 0.06, 0.12), H_RAISED)
	arc(c, 15.5, 15.5, 9.4, 7.8, 185, 275, s["light"], H_HIGH)
	# hour ticks
	for ang: float in [0.0, 90.0, 180.0, 270.0]:
		var a: float = deg_to_rad(ang)
		var tx: int = int(round(15.5 + cos(a) * 7.0))
		var ty: int = int(round(15.5 + sin(a) * 7.0))
		c.fill(tx, ty, 2, 2, s["light"], H_HIGH)
	# glowing hands
	c.line(15, 15, 15, 10, ramp[1], 2, H_HIGH)
	c.glow_line(15, 15, 15, 10, ramp[1], 2)
	c.line(15, 15, 20, 18, ramp[0], 2, H_HIGH)
	c.glow_line(15, 15, 20, 18, ramp[0], 2)
	c.fill(15, 15, 2, 2, ArtStyle.WHITE, H_HIGH)
	c.glow_fill(15, 15, 2, 2, ArtStyle.WHITE)
	# LEDs
	c.fill(5, 5, 2, 2, grn[1], H_HIGH)
	c.glow_fill(5, 5, 2, 2, grn[1])
	c.fill(25, 25, 2, 2, ramp[1], H_HIGH)
	c.glow_fill(25, 25, 2, 2, ramp[1])
	c.fill(25, 5, 2, 2, ArtStyle.HAZARD_Y, H_HIGH)
	c.px(25, 5, ArtStyle.lighten(ArtStyle.HAZARD_Y, 0.5), H_HIGH)

static func _logic_gate(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	var ramp: Array = ArtStyle.ramp("logic")
	var grn: Array = ArtStyle.ramp("led_green")
	frame(c, 0, 0, 32, 32, s)
	c.outline(4, 4, 24, 24, s["deep"], H_RECESS)
	c.fill(5, 5, 22, 22, s["deep"], H_RECESS)
	# gate body: D-shaped AND gate
	c.fill(9, 9, 9, 14, OUTLINE, H_HIGH)
	c.disc(17.5, 15.5, 7.4, OUTLINE, H_HIGH)
	c.fill(10, 10, 8, 12, s["base"], H_RAISED)
	c.disc(17.5, 15.5, 6.4, s["base"], H_RAISED)
	c.fill(10, 10, 8, 1, s["light"], H_HIGH)
	c.fill(10, 10, 1, 12, s["light"], H_HIGH)
	c.fill(10, 21, 8, 1, s["dark"], H_RAISED)
	arc(c, 17.5, 15.5, 6.4, 5.0, 5, 85, s["dark"], H_RAISED)
	arc(c, 17.5, 15.5, 6.4, 5.0, 185, 275, s["light"], H_HIGH)
	# gate inner marking dots
	c.fill(12, 13, 2, 2, s["light"], H_HIGH)
	c.fill(15, 13, 2, 2, s["light"], H_HIGH)
	c.fill(13, 17, 3, 2, s["light"], H_HIGH)
	# input traces and pads
	c.fill(4, 12, 6, 2, OUTLINE, H_HIGH)
	c.fill(4, 12, 5, 1, s["light"], H_HIGH)
	c.fill(4, 19, 6, 2, OUTLINE, H_HIGH)
	c.fill(4, 19, 5, 1, s["light"], H_HIGH)
	c.fill(4, 12, 2, 2, ramp[1], H_HIGH)
	c.glow_fill(4, 12, 2, 2, ramp[1])
	c.px(4, 12, ramp[0], H_HIGH)
	c.fill(4, 19, 2, 2, ramp[1], H_HIGH)
	c.glow_fill(4, 19, 2, 2, ramp[1])
	c.px(4, 19, ramp[0], H_HIGH)
	# output trace and pad
	c.fill(23, 15, 5, 2, OUTLINE, H_HIGH)
	c.fill(23, 15, 5, 1, ramp[2], H_HIGH)
	c.glow_fill(23, 15, 5, 1, ramp[2])
	c.fill(27, 14, 2, 3, ramp[1], H_HIGH)
	c.glow_fill(27, 14, 2, 3, ramp[1])
	c.px(27, 14, ramp[0], H_HIGH)
	# LEDs and chip
	c.fill(5, 5, 2, 2, grn[1], H_HIGH)
	c.glow_fill(5, 5, 2, 2, grn[1])
	c.fill(25, 5, 2, 2, ramp[1], H_HIGH)
	c.glow_fill(25, 5, 2, 2, ramp[1])
	rrect(c, 8, 24, 14, 4, OUTLINE, H_HIGH, 1)
	c.fill(9, 25, 12, 2, s["dark"], H_HIGH)
	c.px(11, 25, s["light"], H_HIGH)
	c.px(15, 25, s["light"], H_HIGH)
	c.px(19, 25, s["light"], H_HIGH)

# ================================================================== station

static func _module_pod(c: PixelCanvas, cx: int, cy: int, w: int, h: int) -> void:
	rrect(c, cx - w / 2 - 1, cy - h / 2 - 1, w + 2, h + 2, OUTLINE, H_HIGH, 2)
	raised_rrect(c, cx - w / 2, cy - h / 2, w, h, ArtStyle.METAL_DARK, H_RAISED, 1)
	raised_rrect(c, cx - w / 2 + 2, cy - h / 2 + 2, w - 4, h - 4, ArtStyle.METAL, H_RAISED, 1)
	c.px(cx - w / 2 + 3, cy - h / 2 + 3, ArtStyle.METAL_LIGHT, H_HIGH)
	c.px(cx + w / 2 - 4, cy + h / 2 - 4, ArtStyle.METAL_DEEP, H_HIGH)

static func _st_core(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	var ramp: Array = ArtStyle.ramp("station")
	frame(c, 0, 0, 64, 64, s, H_BASE, 2)
	c.outline(5, 5, 54, 54, s["deep"], H_RECESS)
	c.fill(6, 6, 52, 52, Color(0.07, 0.08, 0.12), H_RECESS)
	# X struts
	for p: Vector2 in [Vector2(8, 8), Vector2(55, 8), Vector2(8, 55), Vector2(55, 55)]:
		var q: Vector2 = Vector2(31.5, 31.5) + (p - Vector2(31.5, 31.5)).normalized() * 20.0
		c.line(int(p.x), int(p.y), int(q.x), int(q.y), OUTLINE, 8, H_OUTLINE)
		c.line(int(p.x), int(p.y), int(q.x), int(q.y), ArtStyle.METAL_DARK, 6, H_RAISED)
		c.line(int(p.x), int(p.y), int(q.x), int(q.y), ArtStyle.METAL, 2, H_HIGH)
	# hub ring
	c.disc(31.5, 31.5, 22.6, OUTLINE, H_HIGH)
	c.disc(31.5, 31.5, 21.6, s["dark"], H_RAISED)
	c.disc(31.5, 31.5, 20.6, s["base"], H_RAISED)
	arc(c, 31.5, 31.5, 21.6, 18.6, 185, 275, s["light"], H_HIGH)
	arc(c, 31.5, 31.5, 20.6, 18.2, 5, 85, s["deep"], H_RAISED)
	c.ring(31.5, 31.5, 18.0, 18.0, 1.0, s["deep"], H_RECESS)
	# inner chamber
	c.disc(31.5, 31.5, 16.0, OUTLINE, H_RECESS)
	c.disc(31.5, 31.5, 15.0, s["deep"], H_RECESS)
	# glowing lantern core
	c.ring(31.5, 31.5, 13.6, 13.6, 2.0, ramp[2], H_RECESS)
	c.glow_ring(31.5, 31.5, 13.6, 13.6, 2.0, ramp[2])
	for i in 8:
		var a: float = float(i) * PI / 4.0
		var rx0: int = int(round(31.5 + cos(a) * 10.2))
		var ry0: int = int(round(31.5 + sin(a) * 10.2))
		var rx1: int = int(round(31.5 + cos(a) * 13.2))
		var ry1: int = int(round(31.5 + sin(a) * 13.2))
		c.line(rx0, ry0, rx1, ry1, ramp[1], 1, H_RECESS)
		c.glow_line(rx0, ry0, rx1, ry1, ramp[1], 1)
	c.hot_disc(31.5, 31.5, 9.2, ramp, H_HIGH)
	c.fill(30, 30, 4, 4, ArtStyle.lighten(ramp[0], 0.35), H_HIGH)
	c.glow_fill(30, 30, 4, 4, ArtStyle.WHITE)
	# station module pods at N/E/S/W
	_module_pod(c, 31, 11, 12, 10)
	_module_pod(c, 52, 31, 10, 12)
	_module_pod(c, 31, 52, 12, 10)
	_module_pod(c, 11, 31, 10, 12)
	# corner beacon emitters
	for p2: Vector2 in [Vector2(9, 9), Vector2(54, 9), Vector2(9, 54), Vector2(54, 54)]:
		c.hot_disc(p2.x + 0.5, p2.y + 0.5, 2.4, ramp, H_HIGH)

static func _st_dock(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	frame(c, 0, 0, 32, 32, s)
	c.outline(4, 4, 24, 24, s["deep"], H_RECESS)
	c.fill(5, 5, 22, 22, Color(0.055, 0.065, 0.1), H_RECESS)
	# left service body
	raised_rrect(c, 4, 7, 9, 18, s["base"], H_RAISED, 2)
	hazard_v(c, 5, 8, 7, 2, 2, H_PANEL)
	hazard_v(c, 5, 22, 7, 2, 2, H_PANEL)
	c.fill(5, 13, 7, 1, s["dark"], H_PANEL)
	c.fill(5, 16, 7, 1, s["dark"], H_PANEL)
	bolt(c, 5, 18, H_BOLT)
	# pipes
	c.fill(12, 11, 3, 2, ArtStyle.METAL_DARK, H_RAISED)
	c.fill(12, 19, 3, 2, ArtStyle.METAL_DARK, H_RAISED)
	# docking collar
	c.disc(19.5, 15.5, 10.2, OUTLINE, H_HIGH)
	c.disc(19.5, 15.5, 9.2, ArtStyle.METAL_DARK, H_RAISED)
	c.disc(19.5, 15.5, 8.2, ArtStyle.METAL, H_RAISED)
	arc(c, 19.5, 15.5, 9.2, 7.0, 185, 275, ArtStyle.METAL_LIGHT, H_HIGH)
	arc(c, 19.5, 15.5, 8.2, 6.8, 10, 80, ArtStyle.METAL_DEEP, H_RAISED)
	c.disc(19.5, 15.5, 5.8, OUTLINE, H_RECESS)
	c.disc(19.5, 15.5, 4.8, Color(0.04, 0.05, 0.08), H_RECESS)
	c.ring(19.5, 15.5, 4.8, 4.8, 1.2, ArtStyle.HAZARD_Y, H_RECESS)
	c.disc(19.5, 15.5, 3.2, ArtStyle.INK, H_RECESS)
	# centre guide lights (bright albedo, non-emissive)
	c.fill(18, 14, 3, 3, Color(1.0, 0.88, 0.4), H_HIGH)
	c.px(19, 15, ArtStyle.WHITE, H_HIGH)
	# latches
	for p: Vector2 in [Vector2(18, 6), Vector2(18, 23), Vector2(27, 14)]:
		c.fill(int(p.x), int(p.y), 4, 3, OUTLINE, H_HIGH)
		c.fill(int(p.x) + 1, int(p.y), 2, 2, ArtStyle.HAZARD_Y, H_HIGH)
	c.fill(10, 14, 3, 4, OUTLINE, H_HIGH)
	c.fill(11, 15, 1, 2, ArtStyle.HAZARD_Y, H_HIGH)

static func _st_market(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	var rs: Dictionary = ArtStyle.suit("weapon")
	var cs: Dictionary = ArtStyle.suit("cargo")
	frame(c, 0, 0, 96, 96, s, H_BASE, 2)
	c.outline(5, 5, 86, 86, s["deep"], H_RECESS)
	c.fill(6, 6, 84, 84, Color(0.085, 0.085, 0.11), H_RECESS)
	# header sign with a gold coin
	rrect(c, 27, 5, 42, 12, OUTLINE, H_HIGH, 3)
	raised_rrect(c, 28, 6, 40, 10, s["base"], H_RAISED, 2)
	c.disc(39.5, 11.0, 4.2, OUTLINE, H_HIGH)
	c.disc(39.5, 11.0, 3.3, ArtStyle.GOLD, H_HIGH)
	c.px(38, 9, ArtStyle.lighten(ArtStyle.GOLD, 0.45), H_HIGH)
	c.px(39, 9, ArtStyle.lighten(ArtStyle.GOLD, 0.45), H_HIGH)
	c.fill(38, 11, 3, 1, ArtStyle.darken(ArtStyle.GOLD, 0.35), H_HIGH)
	c.fill(47, 9, 16, 2, s["light"], H_HIGH)
	c.fill(47, 12, 11, 1, s["dark"], H_HIGH)
	# side hanging signs
	for hx in [9, 75]:
		rrect(c, hx, 7, 12, 8, OUTLINE, H_HIGH, 2)
		raised_rrect(c, hx + 1, 8, 10, 6, cs["base"], H_RAISED, 1)
		c.fill(hx + 3, 10, 6, 1, cs["light"], H_HIGH)
		c.fill(hx + 3, 12, 4, 1, cs["dark"], H_HIGH)
	# striped awning with scalloped edge (x 8..87, stripes 8 px)
	for yy in range(18, 29):
		for xx in range(7, 88):
			c.px(xx, yy, OUTLINE, H_HIGH)
	for i in 10:
		var sx0: int = 8 + i * 8
		var on: bool = (i % 2) == 0
		var col: Color = s["light"] if on else rs["base"]
		var hi: Color = ArtStyle.WHITE if on else rs["light"]
		for yy in range(19, 28):
			for xx in range(sx0, sx0 + 8):
				c.px(xx, yy, col, H_RAISED)
		c.fill(sx0, 19, 8, 1, hi, H_HIGH)
		# scallop
		var scx: float = float(sx0) + 3.5
		for yy in range(28, 33):
			for xx in range(sx0, sx0 + 8):
				var dx: float = float(xx) - scx
				var dy: float = float(yy) - 27.5
				if dx * dx + dy * dy <= 16.0:
					c.px(xx, yy, col, H_RAISED)
		# fold line
		if i > 0:
			c.fill(sx0 - 1, 19, 1, 9, OUTLINE, H_RECESS)
		# scallop outline
		arc(c, scx, 27.5, 4.7, 4.0, 2, 178, OUTLINE, H_HIGH)
	# display windows (two bays)
	for wx in [9, 53]:
		c.fill(wx - 1, 33, 36, 28, OUTLINE, H_HIGH)
		c.fill(wx, 34, 34, 26, Color(0.23, 0.16, 0.1), H_RECESS)
		c.fill(wx + 2, 35, 30, 5, Color(0.46, 0.33, 0.17), H_RECESS)
		# shelf
		c.fill(wx + 1, 50, 32, 2, ArtStyle.METAL_DARK, H_RAISED)
		c.fill(wx + 1, 50, 32, 1, ArtStyle.METAL, H_HIGH)
		# goods on the upper shelf
		if wx == 9:
			rrect(c, wx + 3, 42, 9, 8, OUTLINE, H_HIGH, 1)
			c.fill(wx + 4, 43, 7, 6, cs["base"], H_RAISED)
			c.fill(wx + 6, 43, 2, 6, cs["dark"], H_RAISED)
			rrect(c, wx + 15, 43, 7, 7, OUTLINE, H_HIGH, 1)
			c.fill(wx + 16, 44, 5, 5, ArtStyle.suit("control")["base"], H_RAISED)
			for bx in [25, 28, 31]:
				c.fill(wx + bx, 43, 2, 7, ArtStyle.suit("glass")["base"], H_RAISED)
				c.px(wx + bx, 42, ArtStyle.METAL_LIGHT, H_HIGH)
		else:
			for bx2 in [3, 6, 9]:
				c.fill(wx + bx2, 43, 2, 7, ArtStyle.suit("power")["base"], H_RAISED)
				c.px(wx + bx2, 42, ArtStyle.METAL_LIGHT, H_HIGH)
			rrect(c, wx + 15, 42, 9, 8, OUTLINE, H_HIGH, 1)
			c.fill(wx + 16, 43, 7, 6, ArtStyle.suit("weapon")["base"], H_RAISED)
			c.fill(wx + 18, 45, 3, 2, ArtStyle.lighten(ArtStyle.suit("weapon")["light"], 0.3), H_RAISED)
			rrect(c, wx + 26, 44, 6, 6, OUTLINE, H_HIGH, 1)
			c.fill(wx + 27, 45, 4, 4, cs["light"], H_RAISED)
		# goods on the lower shelf
		for k in 3:
			var gx: int = wx + 4 + k * 9
			rrect(c, gx, 53, 7, 6, OUTLINE, H_HIGH, 1)
			c.fill(gx + 1, 54, 5, 4, cs["base"] if k != 1 else s["base"], H_RAISED)
			c.px(gx + 1, 54, cs["light"] if k != 1 else s["light"], H_HIGH)
		# glass glint
		c.line(wx + 5, 57, wx + 13, 36, Color(0.5, 0.45, 0.32), 1, H_RECESS)
		c.line(wx + 9, 58, wx + 16, 38, Color(0.42, 0.38, 0.27), 1, H_RECESS)
		# sill
		c.fill(wx - 1, 60, 36, 3, OUTLINE, H_HIGH)
		c.fill(wx, 61, 34, 1, ArtStyle.METAL_DARK, H_RAISED)
	# central door
	c.fill(44, 33, 8, 31, OUTLINE, H_HIGH)
	c.fill(45, 34, 6, 29, s["dark"], H_RAISED)
	c.fill(47, 36, 2, 12, Color(0.3, 0.42, 0.45), H_HIGH)
	c.px(49, 50, ArtStyle.HAZARD_Y, H_HIGH)
	c.px(49, 51, ArtStyle.HAZARD_Y, H_HIGH)
	c.fill(43, 62, 10, 3, ArtStyle.METAL_DARK, H_RAISED)
	c.fill(43, 62, 10, 1, ArtStyle.METAL, H_HIGH)
	# lower promenade floor
	c.fill(7, 67, 82, 22, Color(0.075, 0.085, 0.12), H_RECESS)
	for ty in [74, 81]:
		c.fill(8, ty, 80, 1, Color(0.14, 0.17, 0.23), H_RECESS)
	for tx in range(14, 86, 12):
		c.fill(tx, 68, 1, 6, Color(0.14, 0.17, 0.23), H_RECESS)
		c.fill(tx + 6, 75, 1, 6, Color(0.14, 0.17, 0.23), H_RECESS)
	# crates and barrels on the promenade
	rrect(c, 9, 71, 13, 13, OUTLINE, H_HIGH, 1)
	raised_rrect(c, 10, 72, 11, 11, cs["base"], H_RAISED, 1)
	c.fill(12, 72, 2, 11, cs["dark"], H_RAISED)
	c.fill(17, 72, 2, 11, cs["dark"], H_RAISED)
	rrect(c, 24, 75, 10, 10, OUTLINE, H_HIGH, 1)
	raised_rrect(c, 25, 76, 8, 8, s["base"], H_RAISED, 1)
	c.px(27, 78, s["light"], H_HIGH)
	c.px(27, 79, s["light"], H_HIGH)
	c.disc(74, 80.0, 6.0, OUTLINE, H_HIGH)
	c.disc(74, 80.0, 5.0, rs["base"], H_RAISED)
	c.disc(74, 80.0, 2.6, rs["dark"], H_RAISED)
	c.disc(74, 80.0, 1.2, ArtStyle.METAL, H_HIGH)
	rrect(c, 70, 68, 12, 11, OUTLINE, H_HIGH, 1)
	raised_rrect(c, 71, 69, 10, 9, cs["base"], H_RAISED, 1)
	c.fill(73, 69, 2, 9, cs["dark"], H_RAISED)
	c.fill(78, 69, 2, 9, cs["dark"], H_RAISED)
	# bottom hazard strip
	hazard_diag(c, 8, 88, 80, 3, 4, H_PANEL)
	# frame bolts
	bolt(c, 6, 6, H_BOLT)
	bolt(c, 88, 6, H_BOLT)
	bolt(c, 6, 88, H_BOLT)
	bolt(c, 88, 88, H_BOLT)

static func _st_missions(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	frame(c, 0, 0, 64, 64, s, H_BASE, 2)
	c.outline(5, 5, 54, 54, s["deep"], H_RECESS)
	c.fill(6, 6, 52, 52, Color(0.08, 0.085, 0.11), H_RECESS)
	# cork board
	rrect(c, 5, 13, 54, 42, OUTLINE, H_HIGH, 2)
	rrect(c, 6, 14, 52, 40, Color(0.34, 0.25, 0.16), H_PANEL, 2)
	c.fill(8, 15, 48, 2, Color(0.27, 0.19, 0.12), H_PANEL)
	for gy in range(18, 52, 5):
		c.fill(9, gy, 2, 1, Color(0.28, 0.2, 0.125), H_PANEL)
		c.fill(52, gy + 2, 3, 1, Color(0.4, 0.3, 0.19), H_PANEL)
	# header sign
	rrect(c, 12, 4, 40, 12, OUTLINE, H_HIGH, 2)
	raised_rrect(c, 13, 5, 38, 10, s["base"], H_RAISED, 2)
	# gold star on the sign
	var star_pts := PackedVector2Array()
	for i in 10:
		var a: float = -PI * 0.5 + float(i) * PI / 5.0
		var rr: float = 5.0 if i % 2 == 0 else 2.3
		star_pts.append(Vector2(21.5 + cos(a) * rr, 10.0 + sin(a) * rr))
	c.poly(star_pts, OUTLINE, H_HIGH)
	var star_pts2 := PackedVector2Array()
	for i in 10:
		var a2: float = -PI * 0.5 + float(i) * PI / 5.0
		var rr2: float = 3.8 if i % 2 == 0 else 1.7
		star_pts2.append(Vector2(21.5 + cos(a2) * rr2, 10.0 + sin(a2) * rr2))
	c.poly(star_pts2, ArtStyle.GOLD, H_HIGH)
	c.fill(29, 8, 17, 2, s["light"], H_HIGH)
	c.fill(29, 11, 12, 1, s["dark"], H_RAISED)
	# pinned notes: [x, y, w, h, paper, ink, pin]
	var cream := Color(0.93, 0.9, 0.78)
	var yellow := Color(0.95, 0.86, 0.55)
	var blue := Color(0.72, 0.85, 0.93)
	var pink := Color(0.93, 0.75, 0.75)
	var green := Color(0.78, 0.88, 0.68)
	var notes := [
		[10, 17, 11, 13, cream, Color(0.55, 0.5, 0.4), Color(0.95, 0.3, 0.25)],
		[23, 17, 12, 15, yellow, Color(0.58, 0.5, 0.28), Color(0.3, 0.55, 0.95)],
		[37, 18, 9, 11, blue, Color(0.4, 0.5, 0.58), Color(0.95, 0.78, 0.25)],
		[48, 17, 8, 13, cream, Color(0.55, 0.5, 0.4), Color(0.25, 0.78, 0.72)],
		[11, 33, 13, 12, pink, Color(0.6, 0.42, 0.42), Color(0.95, 0.3, 0.25)],
		[27, 35, 11, 13, cream, Color(0.55, 0.5, 0.4), Color(0.3, 0.8, 0.4)],
		[40, 33, 15, 12, green, Color(0.42, 0.52, 0.36), Color(0.3, 0.55, 0.95)],
	]
	for n: Array in notes:
		var nx: int = n[0]
		var ny: int = n[1]
		var nw: int = n[2]
		var nh: int = n[3]
		var paper: Color = n[4]
		var ink: Color = n[5]
		var pin: Color = n[6]
		c.fill(nx + 1, ny + 1, nw, nh, Color(0.13, 0.09, 0.06), H_PANEL)
		c.fill(nx, ny, nw, nh, paper, H_RAISED)
		c.fill(nx, ny, nw, 1, ArtStyle.lighten(paper, 0.35), H_HIGH)
		c.fill(nx, ny + nh - 1, nw, 1, ArtStyle.darken(paper, 0.25), H_RAISED)
		for k in 3:
			c.fill(nx + 2, ny + 4 + k * 3, nw - 4 - (k % 2), 1, ink, H_RAISED)
		c.fill(nx + nw / 2 - 1, ny - 1, 2, 2, pin, H_HIGH)
		c.px(nx + nw / 2 - 1, ny - 1, ArtStyle.lighten(pin, 0.5), H_HIGH)
	# bottom tray
	c.fill(9, 56, 46, 4, OUTLINE, H_HIGH)
	c.fill(10, 57, 44, 2, ArtStyle.METAL_DARK, H_RAISED)
	c.fill(10, 57, 44, 1, ArtStyle.METAL, H_HIGH)
	# antenna top-right
	c.line(57, 12, 57, 4, OUTLINE, 3, H_HIGH)
	c.line(57, 12, 57, 4, ArtStyle.METAL_DARK, 1, H_HIGH)
	c.px(57, 4, Color(1.0, 0.45, 0.35), H_HIGH)
	bolt(c, 6, 6, H_BOLT)
	bolt(c, 56, 6, H_BOLT)
	bolt(c, 6, 56, H_BOLT)

static func _st_shipyard(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	var hs: Dictionary = ArtStyle.suit("hull")
	var es: Dictionary = ArtStyle.suit("engine")
	var gs: Dictionary = ArtStyle.suit("glass")
	frame(c, 0, 0, 96, 96, s, H_BASE, 2)
	c.outline(5, 5, 86, 86, s["deep"], H_RECESS)
	c.fill(6, 6, 84, 84, Color(0.07, 0.08, 0.11), H_RECESS)
	# bay interior
	c.fill(9, 16, 78, 68, OUTLINE, H_HIGH)
	c.fill(10, 17, 76, 66, Color(0.055, 0.07, 0.11), H_RECESS)
	for gx in range(18, 86, 10):
		c.fill(gx, 18, 1, 64, Color(0.1, 0.13, 0.19), H_RECESS)
	for gy in range(25, 82, 10):
		c.fill(11, gy, 74, 1, Color(0.1, 0.13, 0.19), H_RECESS)
	# ship under construction
	c.poly(PackedVector2Array([Vector2(19, 46), Vector2(28, 33), Vector2(52, 29), Vector2(67, 35), Vector2(82, 48), Vector2(67, 59), Vector2(52, 65), Vector2(28, 61)]), OUTLINE, H_HIGH)
	c.poly(PackedVector2Array([Vector2(21, 46), Vector2(29, 35.5), Vector2(51, 32), Vector2(65, 37.5), Vector2(77, 48), Vector2(65, 57), Vector2(51, 62), Vector2(29, 58.5)]), hs["base"], H_RAISED)
	# lit top facet and shaded bottom facet
	c.poly(PackedVector2Array([Vector2(29, 35.5), Vector2(51, 32), Vector2(65, 37.5), Vector2(50, 42), Vector2(25, 44)]), hs["light"], H_HIGH)
	c.poly(PackedVector2Array([Vector2(29, 58.5), Vector2(51, 62), Vector2(65, 57), Vector2(50, 54), Vector2(25, 50)]), hs["dark"], H_RAISED)
	# panel ribs
	for rx in [36, 44, 52]:
		c.fill(rx, 31 + absi(rx - 44) / 4, 1, 26, hs["dark"], H_RECESS)
	c.fill(50, 42, 27, 1, hs["deep"], H_RECESS)
	# exposed frame section (under construction)
	c.fill(45, 53, 16, 8, OUTLINE, H_RECESS)
	c.fill(46, 54, 14, 6, Color(0.075, 0.085, 0.12), H_RECESS)
	for bx in [48, 52, 56]:
		c.fill(bx, 54, 1, 6, ArtStyle.METAL_DARK, H_RAISED)
	c.fill(46, 56, 14, 1, ArtStyle.METAL_DARK, H_RAISED)
	# cockpit canopy
	c.disc(63.0, 43.0, 4.6, OUTLINE, H_HIGH)
	c.disc(63.0, 43.0, 3.6, gs["base"], H_HIGH)
	c.px(62, 41, gs["light"], H_HIGH)
	c.px(63, 41, gs["light"], H_HIGH)
	# engines at the rear
	for ny in [41, 50]:
		c.fill(16, ny, 7, 6, OUTLINE, H_HIGH)
		c.fill(17, ny + 1, 5, 4, es["base"], H_RAISED)
		c.fill(18, ny + 2, 2, 2, es["deep"], H_HIGH)
	# gantry beam on top
	c.fill(7, 6, 82, 9, OUTLINE, H_HIGH)
	c.fill(8, 7, 80, 7, ArtStyle.METAL_DARK, H_RAISED)
	c.fill(8, 7, 80, 1, ArtStyle.METAL, H_HIGH)
	hazard_v(c, 10, 9, 12, 4, 3, H_RAISED)
	hazard_v(c, 74, 9, 12, 4, 3, H_RAISED)
	c.fill(25, 10, 46, 2, ArtStyle.INK, H_RECESS)
	# cranes
	for cx in [35, 61]:
		c.fill(cx, 15, 6, 12, OUTLINE, H_HIGH)
		c.fill(cx + 1, 16, 4, 10, ArtStyle.HAZARD_Y, H_RAISED)
		c.fill(cx + 1, 16, 1, 10, ArtStyle.lighten(ArtStyle.HAZARD_Y, 0.35), H_HIGH)
		c.fill(cx - 2, 27, 10, 5, OUTLINE, H_HIGH)
		c.fill(cx - 1, 28, 8, 3, ArtStyle.METAL_DARK, H_RAISED)
		c.fill(cx, 29, 2, 3, ArtStyle.METAL, H_RAISED)
		c.fill(cx + 4, 29, 2, 3, ArtStyle.METAL, H_RAISED)
	# welding sparks
	for sp: Vector2 in [Vector2(36, 33), Vector2(35, 34), Vector2(37, 34), Vector2(36, 35), Vector2(62, 33), Vector2(61, 34), Vector2(63, 34)]:
		c.px(int(sp.x), int(sp.y), Color(1.0, 0.95, 0.65), H_HIGH)
	# side tool rails
	for sx in [5, 87]:
		c.fill(sx, 18, 4, 64, OUTLINE, H_HIGH)
		c.fill(sx + 1, 19, 2, 62, ArtStyle.METAL_DARK, H_RAISED)
		c.fill(sx + 1, 19, 1, 62, ArtStyle.METAL, H_HIGH)
	# bottom hazard strip
	hazard_v(c, 10, 86, 76, 4, 5, H_PANEL)
	# stacked plates on the bay floor
	raised_rrect(c, 14, 74, 14, 5, hs["base"], H_RAISED, 1)
	raised_rrect(c, 16, 69, 10, 4, hs["light"], H_RAISED, 1)
	# corner bolts
	bolt(c, 6, 6, H_BOLT)
	bolt(c, 88, 6, H_BOLT)
	bolt(c, 6, 88, H_BOLT)
	bolt(c, 88, 88, H_BOLT)

static func _st_hangar(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	frame(c, 0, 0, 96, 96, s, H_BASE, 2)
	c.outline(5, 5, 86, 86, s["deep"], H_RECESS)
	c.fill(6, 6, 84, 84, Color(0.07, 0.08, 0.11), H_RECESS)
	# sliding doors on the left and right
	for dx in [4, 85]:
		c.fill(dx, 14, 7, 68, OUTLINE, H_HIGH)
		c.fill(dx + 1, 15, 5, 66, ArtStyle.METAL_DARK, H_RAISED)
		c.fill(dx + 1, 15, 1, 66, ArtStyle.METAL, H_HIGH)
		for sy in range(21, 80, 8):
			c.fill(dx + 1, sy, 5, 1, ArtStyle.METAL_DEEP, H_RECESS)
	# top and bottom rails
	for ry in [5, 85]:
		c.fill(10, ry, 76, 6, OUTLINE, H_HIGH)
		c.fill(11, ry + 1, 74, 4, ArtStyle.METAL_DARK, H_RAISED)
		c.fill(11, ry + 1, 74, 1, ArtStyle.METAL, H_HIGH)
	hazard_v(c, 13, 7, 8, 2, 2, H_PANEL)
	hazard_v(c, 75, 7, 8, 2, 2, H_PANEL)
	c.fill(22, 7, 3, 2, ArtStyle.ramp("led_green")[1], H_HIGH)
	c.fill(71, 7, 3, 2, ArtStyle.HAZARD_Y, H_HIGH)
	for rx in range(30, 70, 8):
		c.fill(rx, 88, 4, 1, ArtStyle.INK, H_RECESS)
	# landing pad
	rrect(c, 11, 13, 74, 71, OUTLINE, H_HIGH, 5)
	rrect(c, 12, 14, 72, 69, Color(0.1, 0.12, 0.17), H_PANEL, 4)
	# yellow guide ring
	c.ring(48.0, 48.5, 31.0, 31.0, 2.4, ArtStyle.HAZARD_Y, H_PANEL)
	c.ring(48.0, 48.5, 27.0, 27.0, 0.9, ArtStyle.darken(ArtStyle.HAZARD_Y, 0.25), H_PANEL)
	# corner brackets
	for p: Vector2 in [Vector2(17, 21), Vector2(79, 21), Vector2(17, 76), Vector2(79, 76)]:
		var sx: int = 1 if p.x < 48.0 else -1
		var sy: int = 1 if p.y < 48.0 else -1
		c.line(int(p.x), int(p.y), int(p.x) + sx * 10, int(p.y), OUTLINE, 5, H_HIGH)
		c.line(int(p.x), int(p.y), int(p.x), int(p.y) + sy * 10, OUTLINE, 5, H_HIGH)
		c.line(int(p.x), int(p.y), int(p.x) + sx * 9, int(p.y), ArtStyle.HAZARD_Y, 3, H_HIGH)
		c.line(int(p.x), int(p.y), int(p.x), int(p.y) + sy * 9, ArtStyle.HAZARD_Y, 3, H_HIGH)
	# big "H" pad marking
	var hy: Color = ArtStyle.HAZARD_Y
	var hd: Color = ArtStyle.darken(ArtStyle.HAZARD_Y, 0.3)
	c.fill(33, 31, 8, 35, hd, H_PANEL)
	c.fill(33, 31, 7, 34, hy, H_PANEL)
	c.fill(55, 31, 8, 35, hd, H_PANEL)
	c.fill(55, 31, 7, 34, hy, H_PANEL)
	c.fill(40, 44, 16, 9, hd, H_PANEL)
	c.fill(40, 44, 15, 8, hy, H_PANEL)
	# tiny top-left highlight strokes on the H
	c.fill(33, 31, 7, 1, ArtStyle.lighten(hy, 0.4), H_PANEL)
	c.fill(55, 31, 7, 1, ArtStyle.lighten(hy, 0.4), H_PANEL)
	c.fill(40, 44, 15, 1, ArtStyle.lighten(hy, 0.4), H_PANEL)
	# small centre markers in the ring gaps
	for p2: Vector2 in [Vector2(48, 19), Vector2(48, 77), Vector2(18, 48), Vector2(77, 48)]:
		c.fill(int(p2.x) - 1, int(p2.y) - 1, 3, 3, ArtStyle.lighten(ArtStyle.HAZARD_Y, 0.45), H_PANEL)
	bolt(c, 6, 6, H_BOLT)
	bolt(c, 88, 6, H_BOLT)
	bolt(c, 6, 88, H_BOLT)
	bolt(c, 88, 88, H_BOLT)

static func _crew_bust(c: PixelCanvas, cx: int, suit_col: Color, head_col: Color, hair_col: Color, visor: bool, s: Dictionary) -> void:
	# shoulders
	rrect(c, cx - 7, 27, 14, 14, OUTLINE, H_HIGH, 4)
	raised_rrect(c, cx - 6, 28, 12, 12, suit_col, H_RAISED, 3)
	c.fill(cx - 4, 29, 8, 1, ArtStyle.lighten(suit_col, 0.35), H_HIGH)
	c.fill(cx - 2, 33, 4, 3, ArtStyle.darken(suit_col, 0.3), H_RAISED)
	# neck
	c.fill(cx - 2, 25, 4, 3, ArtStyle.darken(head_col, 0.35), H_RAISED)
	# head
	c.disc(float(cx), 23.0, 5.6, OUTLINE, H_HIGH)
	c.disc(float(cx), 23.0, 4.6, head_col, H_RAISED)
	if visor:
		c.fill(cx - 3, 22, 6, 2, ArtStyle.darken(hair_col, 0.2), H_HIGH)
		c.fill(cx - 3, 22, 2, 1, ArtStyle.lighten(hair_col, 0.45), H_HIGH)
		c.fill(cx - 4, 17, 8, 2, hair_col, H_HIGH)
	else:
		c.disc(float(cx), 21.0, 4.8, hair_col, H_RAISED)
		c.fill(cx - 4, 22, 8, 1, hair_col, H_RAISED)
		c.px(cx - 2, 24, ArtStyle.INK, H_HIGH)
		c.px(cx + 1, 24, ArtStyle.INK, H_HIGH)
		c.px(cx - 2, 26, ArtStyle.darken(head_col, 0.35), H_RAISED)

static func _st_crew(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	var cs: Dictionary = ArtStyle.suit("crew")
	var ts: Dictionary = ArtStyle.suit("control")
	var ds: Dictionary = ArtStyle.suit("defense")
	frame(c, 0, 0, 64, 64, s, H_BASE, 2)
	c.outline(5, 5, 54, 54, s["deep"], H_RECESS)
	c.fill(6, 6, 52, 52, Color(0.075, 0.085, 0.11), H_RECESS)
	# window
	rrect(c, 5, 6, 54, 36, OUTLINE, H_HIGH, 3)
	rrect(c, 6, 7, 52, 34, Color(0.11, 0.14, 0.19), H_PANEL, 2)
	c.fill(8, 8, 48, 4, Color(0.17, 0.21, 0.27), H_PANEL)
	# trio behind the glass
	_crew_bust(c, 17, cs["base"], Color(0.93, 0.9, 0.84), ts["base"], true, s)
	_crew_bust(c, 32, ts["base"], Color(0.85, 0.66, 0.5), Color(0.2, 0.15, 0.12), false, s)
	_crew_bust(c, 47, ds["base"], Color(0.62, 0.44, 0.32), Color(0.22, 0.14, 0.1), false, s)
	# glass glints
	c.line(9, 14, 15, 9, Color(0.25, 0.35, 0.42), 1, H_RECESS)
	c.line(10, 16, 13, 12, Color(0.25, 0.35, 0.42), 1, H_RECESS)
	c.line(55, 36, 57, 31, Color(0.25, 0.35, 0.42), 1, H_RECESS)
	# window sill
	c.fill(5, 42, 54, 4, OUTLINE, H_HIGH)
	c.fill(6, 43, 52, 2, ArtStyle.METAL_DARK, H_RAISED)
	c.fill(6, 43, 52, 1, ArtStyle.METAL, H_HIGH)
	# service counter
	c.fill(8, 46, 48, 9, OUTLINE, H_HIGH)
	c.fill(9, 47, 46, 7, s["base"], H_RAISED)
	c.fill(9, 47, 46, 1, s["light"], H_HIGH)
	c.fill(14, 49, 3, 2, ts["light"], H_HIGH)
	c.fill(19, 49, 3, 2, ArtStyle.HAZARD_Y, H_HIGH)
	c.fill(24, 49, 3, 2, ArtStyle.ramp("led_green")[1], H_HIGH)
	c.fill(36, 49, 14, 1, s["dark"], H_PANEL)
	c.fill(36, 51, 14, 1, s["dark"], H_PANEL)
	# door on the bottom
	c.fill(26, 54, 12, 6, OUTLINE, H_HIGH)
	c.fill(27, 55, 10, 5, s["dark"], H_RAISED)
	c.fill(29, 56, 5, 3, Color(0.3, 0.42, 0.45), H_HIGH)
	c.px(35, 57, ArtStyle.HAZARD_Y, H_HIGH)
	# floor strips
	c.fill(9, 55, 14, 4, Color(0.085, 0.1, 0.14), H_RECESS)
	c.fill(41, 55, 14, 4, Color(0.085, 0.1, 0.14), H_RECESS)
	bolt(c, 6, 6, H_BOLT)
	bolt(c, 56, 6, H_BOLT)

static func _st_bar(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	var es: Dictionary = ArtStyle.suit("engine")
	frame(c, 0, 0, 64, 64, s, H_BASE, 2)
	c.outline(5, 5, 54, 54, s["deep"], H_RECESS)
	c.fill(6, 6, 52, 52, Color(0.07, 0.075, 0.1), H_RECESS)
	# warm window
	rrect(c, 5, 5, 54, 33, OUTLINE, H_HIGH, 3)
	rrect(c, 6, 6, 52, 31, Color(0.13, 0.085, 0.07), H_PANEL, 2)
	c.fill(8, 8, 48, 5, Color(0.3, 0.19, 0.11), H_PANEL)
	# ---- the lantern (the bar's emblem) ----
	c.fill(30, 6, 3, 6, OUTLINE, H_HIGH)
	c.fill(31, 7, 1, 5, ArtStyle.METAL_DARK, H_RAISED)
	c.disc(31.5, 21.0, 10.2, OUTLINE, H_HIGH)
	c.disc(31.5, 21.0, 9.2, Color(0.96, 0.62, 0.2), H_RAISED)
	c.disc(31.5, 21.0, 7.8, Color(1.0, 0.74, 0.3), H_RAISED)
	c.disc(31.5, 21.0, 5.8, Color(1.0, 0.87, 0.48), H_HIGH)
	c.disc(31.5, 21.0, 3.4, Color(1.0, 0.95, 0.72), H_HIGH)
	c.fill(30, 17, 3, 8, Color(1.0, 0.99, 0.88), H_HIGH)
	c.px(31, 16, ArtStyle.WHITE, H_HIGH)
	# lantern ribs
	c.line(24, 16, 39, 16, Color(0.74, 0.42, 0.1), 1, H_RAISED)
	c.line(23, 26, 40, 26, Color(0.74, 0.42, 0.1), 1, H_RAISED)
	c.px(24, 16, Color(0.6, 0.32, 0.08), H_RAISED)
	c.px(39, 16, Color(0.6, 0.32, 0.08), H_RAISED)
	c.px(23, 26, Color(0.6, 0.32, 0.08), H_RAISED)
	c.px(40, 26, Color(0.6, 0.32, 0.08), H_RAISED)
	# lantern caps
	rrect(c, 27, 9, 9, 4, OUTLINE, H_HIGH, 1)
	c.fill(28, 10, 7, 2, ArtStyle.METAL_DARK, H_RAISED)
	c.fill(28, 10, 7, 1, ArtStyle.METAL, H_HIGH)
	rrect(c, 27, 29, 9, 4, OUTLINE, H_HIGH, 1)
	c.fill(28, 30, 7, 2, ArtStyle.METAL_DARK, H_RAISED)
	c.fill(28, 30, 7, 1, ArtStyle.METAL_LIGHT, H_HIGH)
	# tassel
	c.fill(31, 33, 2, 3, ArtStyle.HAZARD_Y, H_HIGH)
	# bottles in the window corners
	for b: Array in [[10, 29, Color(0.3, 0.72, 0.68)], [14, 27, Color(0.62, 0.82, 0.38)], [18, 30, Color(0.95, 0.68, 0.28)], [44, 30, Color(0.95, 0.68, 0.28)], [48, 28, Color(0.45, 0.6, 0.9)], [52, 29, Color(0.3, 0.72, 0.68)]]:
		var bx: int = b[0]
		var by: int = b[1]
		var bc: Color = b[2]
		c.fill(bx, by, 3, 6, OUTLINE, H_RAISED)
		c.fill(bx, by, 2, 5, bc, H_RAISED)
		c.px(bx, by - 1, bc, H_RAISED)
		c.px(bx, by, ArtStyle.lighten(bc, 0.4), H_HIGH)
	# shelf line
	c.fill(8, 34, 48, 1, Color(0.3, 0.18, 0.1), H_RECESS)
	# bar counter
	c.fill(5, 38, 54, 9, OUTLINE, H_HIGH)
	c.fill(6, 39, 52, 7, s["base"], H_RAISED)
	c.fill(6, 39, 52, 1, s["light"], H_HIGH)
	c.fill(6, 44, 52, 2, s["dark"], H_RAISED)
	c.px(8, 41, s["light"], H_HIGH)
	c.px(55, 41, s["light"], H_HIGH)
	c.fill(16, 46, 8, 1, ArtStyle.INK, H_RECESS)
	c.fill(40, 46, 8, 1, ArtStyle.INK, H_RECESS)
	# floor
	c.fill(5, 47, 54, 13, Color(0.15, 0.115, 0.095), H_RECESS)
	c.fill(6, 52, 52, 1, Color(0.1, 0.08, 0.07), H_RECESS)
	c.fill(6, 56, 52, 1, Color(0.1, 0.08, 0.07), H_RECESS)
	# bar stools
	for sx2 in [17, 32, 47]:
		c.disc(sx2, 52.5, 4.6, OUTLINE, H_HIGH)
		c.disc(sx2, 52.5, 3.6, es["base"], H_RAISED)
		c.disc(sx2, 52.5, 2.2, es["light"], H_HIGH)
		c.px(sx2 - 1, 51, ArtStyle.lighten(es["light"], 0.35), H_HIGH)
		c.fill(sx2 - 1, 56, 3, 2, ArtStyle.METAL_DARK, H_RAISED)
	# warm floor light patch under the window
	c.fill(20, 47, 24, 2, Color(0.25, 0.17, 0.11), H_RECESS)
	bolt(c, 6, 6, H_BOLT)
	bolt(c, 56, 6, H_BOLT)
	bolt(c, 6, 56, H_BOLT)
	bolt(c, 56, 56, H_BOLT)

static func _st_solar(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	frame(c, 0, 0, 64, 32, s)
	c.outline(4, 4, 56, 24, s["deep"], H_RECESS)
	c.fill(5, 5, 54, 22, Color(0.06, 0.075, 0.11), H_RECESS)
	# blue solar wings (left & right)
	for x0 in [3, 45]:
		rrect(c, x0, 4, 16, 24, OUTLINE, H_HIGH, 1)
		rrect(c, x0, 4, 16, 24, ArtStyle.METAL, H_RAISED, 1)
		c.fill(x0 + 1, 5, 14, 22, Color(0.08, 0.17, 0.42), H_RAISED)
		c.fill(x0 + 1, 5, 14, 1, Color(0.2, 0.36, 0.68), H_RAISED)
		# cell grid
		c.fill(x0 + 8, 6, 1, 20, Color(0.34, 0.5, 0.78), H_RECESS)
		c.fill(x0 + 2, 12, 12, 1, Color(0.34, 0.5, 0.78), H_RECESS)
		c.fill(x0 + 2, 19, 12, 1, Color(0.34, 0.5, 0.78), H_RECESS)
		# glints
		c.px(x0 + 3, 7, ArtStyle.CYAN_GLOW, H_RAISED)
		c.px(x0 + 4, 7, ArtStyle.lighten(Color(0.2, 0.36, 0.68), 0.4), H_RAISED)
		c.px(x0 + 10, 14, ArtStyle.CYAN_GLOW, H_RAISED)
		c.px(x0 + 11, 14, ArtStyle.lighten(Color(0.2, 0.36, 0.68), 0.4), H_RAISED)
		c.px(x0 + 4, 21, ArtStyle.CYAN_GLOW, H_RAISED)
		c.px(x0 + 10, 21, ArtStyle.CYAN_GLOW, H_RAISED)
		# yellow corner clips
		c.fill(x0, 4, 3, 3, ArtStyle.HAZARD_Y, H_HIGH)
		c.fill(x0 + 13, 25, 3, 3, ArtStyle.HAZARD_Y, H_HIGH)
		c.px(x0, 4, ArtStyle.lighten(ArtStyle.HAZARD_Y, 0.4), H_HIGH)
	# truss arms
	for ax in [17, 40]:
		c.fill(ax, 15, 7, 3, OUTLINE, H_HIGH)
		c.fill(ax, 15, 7, 1, ArtStyle.METAL, H_HIGH)
		c.fill(ax, 17, 7, 1, ArtStyle.METAL_DEEP, H_HIGH)
	# hub
	rrect(c, 24, 8, 16, 16, OUTLINE, H_HIGH, 3)
	raised_rrect(c, 25, 9, 14, 14, s["base"], H_RAISED, 2)
	c.fill(25, 9, 14, 1, s["light"], H_HIGH)
	c.fill(29, 13, 6, 6, OUTLINE, H_HIGH)
	c.fill(30, 14, 4, 4, ArtStyle.GOLD, H_HIGH)
	c.px(31, 15, ArtStyle.lighten(ArtStyle.GOLD, 0.5), H_HIGH)
	c.px(27, 11, ArtStyle.INK, H_RECESS)
	c.px(35, 20, ArtStyle.INK, H_RECESS)
	c.px(31, 21, ArtStyle.METAL_LIGHT, H_HIGH)
	c.px(32, 21, ArtStyle.METAL_DARK, H_HIGH)

static func _st_reactor(c: PixelCanvas, key: String) -> void:
	var s: Dictionary = ArtStyle.suit(key)
	var ramp: Array = ArtStyle.ramp("station_cyan")
	frame(c, 0, 0, 64, 64, s, H_BASE, 2)
	c.outline(5, 5, 54, 54, s["deep"], H_RECESS)
	c.fill(6, 6, 52, 52, Color(0.05, 0.065, 0.1), H_RECESS)
	# hazard corner flashes
	hazard_diag(c, 6, 6, 14, 4, 4, H_PANEL)
	hazard_diag(c, 45, 54, 14, 4, 4, H_PANEL)
	hazard_diag(c, 45, 6, 14, 4, 4, H_PANEL)
	hazard_diag(c, 6, 54, 14, 4, 4, H_PANEL)
	# pipes in the corners
	for p: Vector2 in [Vector2(7, 13), Vector2(49, 13), Vector2(7, 48), Vector2(49, 48)]:
		c.fill(int(p.x), int(p.y), 8, 3, OUTLINE, H_HIGH)
		c.fill(int(p.x) + 1, int(p.y) + 1, 6, 1, ArtStyle.METAL_DARK, H_RAISED)
		c.px(int(p.x) + 2, int(p.y) + 1, ArtStyle.METAL, H_HIGH)
	# pressure vessel
	c.disc(31.5, 31.5, 22.4, OUTLINE, H_HIGH)
	c.disc(31.5, 31.5, 21.4, ArtStyle.METAL_DARK, H_RAISED)
	c.disc(31.5, 31.5, 20.4, s["base"], H_RAISED)
	arc(c, 31.5, 31.5, 21.4, 18.6, 185, 275, s["light"], H_HIGH)
	arc(c, 31.5, 31.5, 20.4, 18.0, 5, 85, s["deep"], H_RAISED)
	c.ring(31.5, 31.5, 17.6, 17.6, 1.0, s["deep"], H_RECESS)
	# inner chamber
	c.disc(31.5, 31.5, 16.0, OUTLINE, H_RECESS)
	c.disc(31.5, 31.5, 15.0, s["deep"], H_RECESS)
	# glowing coolant ring
	c.ring(31.5, 31.5, 13.6, 13.6, 2.6, ramp[1], H_RECESS)
	c.glow_ring(31.5, 31.5, 13.6, 13.6, 2.6, ramp[1])
	c.ring(31.5, 31.5, 13.6, 13.6, 1.0, ramp[0], H_RECESS)
	c.glow_ring(31.5, 31.5, 13.6, 13.6, 1.0, ramp[0])
	c.disc(31.5, 31.5, 10.6, OUTLINE, H_RECESS)
	c.disc(31.5, 31.5, 9.6, s["deep"], H_RECESS)
	c.hot_disc(31.5, 31.5, 8.8, ramp, H_HIGH)
	c.fill(30, 30, 4, 4, ArtStyle.lighten(ramp[0], 0.35), H_HIGH)
	c.glow_fill(30, 30, 4, 4, ArtStyle.WHITE)
	# heavy clamp blocks at N/E/S/W
	for ang: float in [0.0, 90.0, 180.0, 270.0]:
		var a: float = deg_to_rad(ang)
		var cx: float = 31.5 + cos(a) * 20.6
		var cy: float = 31.5 + sin(a) * 20.6
		var bx: int = int(round(cx - 5.5))
		var by: int = int(round(cy - 5.5))
		rrect(c, bx, by, 11, 11, OUTLINE, H_HIGH, 2)
		raised_rrect(c, bx + 1, by + 1, 9, 9, ArtStyle.METAL_DARK, H_RAISED, 1)
		raised_rrect(c, bx + 2, by + 2, 7, 7, ArtStyle.METAL, H_RAISED, 1)
		c.fill(bx + 3, by + 4, 5, 3, ArtStyle.HAZARD_Y, H_HIGH)
		c.px(bx + 3, by + 4, ArtStyle.lighten(ArtStyle.HAZARD_Y, 0.4), H_HIGH)
