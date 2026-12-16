class_name IconPainter
extends RefCounted
## 16x16 pixel-art UI icons (resources, part categories, interface glyphs) plus the 128x128
## app icon. All icons are drawn on a transparent 16x16 PixelCanvas with a 1px dark outline.

const OUT := ArtStyle.OUTLINE
const INK := Color(0.04, 0.05, 0.075)
const W := Color(0.94, 0.96, 0.98)
const C := Color(0.45, 0.92, 1.0)
const Y := Color(1.0, 0.84, 0.32)
const O := Color(1.0, 0.6, 0.25)
const R := Color(1.0, 0.4, 0.36)
const G := Color(0.46, 0.9, 0.5)
const BL := Color(0.42, 0.66, 1.0)
const V := Color(0.76, 0.56, 1.0)
const PK := Color(1.0, 0.56, 0.9)
const GR := Color(0.64, 0.7, 0.8)
const DG := Color(0.32, 0.37, 0.47)

const UI_NAMES: Array[String] = [
	"hull", "shield", "power", "heat", "fuel", "cargo", "mass", "thrust", "turn", "cost",
	"lock", "warn", "check", "cross", "gear", "key", "scan", "target", "star", "planet",
	"moon", "station", "asteroid", "wreck", "anomaly", "ship", "drone", "crew", "bounty", "trade",
	"wrench", "book", "map", "skull", "heart", "o2", "hazard", "battery", "ammo", "clock",
	"plus", "minus", "up", "down", "left", "right", "save", "load", "undo", "redo",
	"mirror", "paint", "trash", "play", "pause",
]

const CATEGORIES: Array[String] = [
	"structure", "propulsion", "power", "defense", "control", "cargo",
	"weapons", "utility", "crew", "logic", "station",
]

## On-foot / boarding icons (16x16, same icon set as UI_NAMES). Some of these names are already
## painted as resource icons (grenades, breach charge) or UI glyphs (heart, o2); the rest are
## painted by paint_ui() below. Bakers must bake each name only once.
const ONFOOT_NAMES: Array[String] = [
	"gun_pistol", "gun_smg", "gun_shotgun", "gun_rifle",
	"grenade_frag", "grenade_emp", "grenade_smoke", "breach_charge",
	"multitool", "eye", "o2", "heart", "door", "hack", "melee", "sneak", "interact",
]

# ================================================================== helpers

static func _c() -> PixelCanvas:
	return PixelCanvas.new(16, 16)

static func _ex(c: PixelCanvas) -> PixelCanvas:
	return c.with_outline(OUT, true)

static func _rr(c: PixelCanvas, x: int, y: int, w: int, h: int, col: Color, r: int = 1) -> void:
	PartPainter.rrect(c, x, y, w, h, col, -1.0, r)

static func _lt(col: Color, t: float) -> Color:
	return ArtStyle.lighten(col, t)

static func _dk(col: Color, t: float) -> Color:
	return ArtStyle.darken(col, t)

static func _mirror(c: PixelCanvas) -> PixelCanvas:
	var o := PixelCanvas.new(c.w, c.h)
	for y in c.h:
		for x in c.w:
			var si: int = (y * c.w + x) * 4
			var di: int = (y * c.w + (c.w - 1 - x)) * 4
			for k in 4:
				o.albedo[di + k] = c.albedo[si + k]
	return o

# ================================================================== resources

static func _ore(c: PixelCanvas, base: Color, fleck: Color, hi: Color) -> void:
	c.poly(PackedVector2Array([Vector2(3, 12), Vector2(2, 8), Vector2(4, 5), Vector2(8, 3), Vector2(12, 4), Vector2(14, 8), Vector2(13, 12), Vector2(9, 14), Vector2(5, 13)]), base)
	c.poly(PackedVector2Array([Vector2(4, 5), Vector2(8, 3), Vector2(12, 4), Vector2(10, 7), Vector2(5, 8)]), _lt(base, 0.22))
	c.poly(PackedVector2Array([Vector2(10, 7), Vector2(12, 4), Vector2(14, 8), Vector2(13, 12), Vector2(9, 14), Vector2(8, 11)]), _dk(base, 0.3))
	c.fill(6, 6, 2, 2, fleck)
	c.px(6, 6, hi)
	c.fill(10, 9, 2, 2, fleck)
	c.px(10, 9, hi)
	c.px(5, 10, fleck)
	c.px(9, 12, fleck)
	c.px(8, 13, _dk(base, 0.45))

static func _crystal(c: PixelCanvas, pts: PackedVector2Array, light_pts: PackedVector2Array, dark_pts: PackedVector2Array, base: Color, hi: Color, low: Color) -> void:
	c.poly(pts, base)
	c.poly(light_pts, hi)
	c.poly(dark_pts, low)

static func paint_resource(id: String, col: Color) -> PixelCanvas:
	var c := _c()
	match id:
		"ferrite_ore":
			_ore(c, Color(0.42, 0.34, 0.31), Color(0.82, 0.55, 0.42), Color(1.0, 0.8, 0.64))
		"silicate":
			_ore(c, Color(0.56, 0.53, 0.45), Color(0.9, 0.87, 0.7), Color(1.0, 0.98, 0.86))
			c.px(11, 6, W)
			c.px(4, 8, W)
		"carbon":
			c.poly(PackedVector2Array([Vector2(2, 10), Vector2(3, 5), Vector2(7, 2), Vector2(11, 4), Vector2(12, 9), Vector2(8, 12), Vector2(4, 12)]), Color(0.18, 0.19, 0.23))
			c.poly(PackedVector2Array([Vector2(3, 5), Vector2(7, 2), Vector2(11, 4), Vector2(8, 6), Vector2(4, 7)]), Color(0.34, 0.36, 0.43))
			c.poly(PackedVector2Array([Vector2(8, 6), Vector2(11, 4), Vector2(12, 9), Vector2(8, 11)]), Color(0.11, 0.12, 0.16))
			c.fill(5, 4, 2, 1, Color(0.6, 0.65, 0.75))
			c.px(8, 3, Color(0.72, 0.78, 0.88))
			c.poly(PackedVector2Array([Vector2(9, 11), Vector2(11, 10), Vector2(14, 12), Vector2(12, 14), Vector2(9, 14)]), Color(0.2, 0.21, 0.26))
			c.px(11, 11, Color(0.48, 0.52, 0.6))
		"copper_ore":
			_ore(c, Color(0.4, 0.37, 0.36), Color(0.95, 0.55, 0.25), Color(1.0, 0.82, 0.58))
			c.px(7, 5, Color(1.0, 0.68, 0.38))
			c.px(11, 11, Color(0.78, 0.4, 0.16))
		"titanium_ore":
			_ore(c, Color(0.36, 0.43, 0.54), Color(0.82, 0.9, 1.0), Color(1.0, 1.0, 1.0))
			c.px(9, 5, Color(0.7, 0.82, 0.95))
		"sulfur":
			_crystal(c, PackedVector2Array([Vector2(8, 2), Vector2(11, 6), Vector2(10, 13), Vector2(6, 13), Vector2(5, 7)]), PackedVector2Array([Vector2(8, 3), Vector2(7, 8), Vector2(6, 8), Vector2(6, 7)]), PackedVector2Array([Vector2(8, 8), Vector2(11, 6), Vector2(10, 12), Vector2(7, 12)]), Color(0.92, 0.83, 0.24), Color(1.0, 0.96, 0.58), Color(0.62, 0.52, 0.1))
			_crystal(c, PackedVector2Array([Vector2(4, 6), Vector2(6, 5), Vector2(7, 12), Vector2(3, 13)]), PackedVector2Array([Vector2(4, 7), Vector2(5, 6), Vector2(5, 11), Vector2(4, 12)]), PackedVector2Array([Vector2(5, 11), Vector2(6, 6), Vector2(7, 12)]), Color(0.88, 0.78, 0.2), Color(1.0, 0.92, 0.5), Color(0.6, 0.48, 0.08))
			_crystal(c, PackedVector2Array([Vector2(11, 7), Vector2(14, 6), Vector2(13, 13), Vector2(10, 13)]), PackedVector2Array([Vector2(11, 8), Vector2(12, 7), Vector2(12, 11)]), PackedVector2Array([Vector2(12, 11), Vector2(14, 7), Vector2(13, 13)]), Color(0.86, 0.76, 0.2), Color(0.98, 0.9, 0.45), Color(0.58, 0.46, 0.08))
		"water_ice":
			_crystal(c, PackedVector2Array([Vector2(7, 1), Vector2(11, 5), Vector2(10, 12), Vector2(6, 14), Vector2(3, 10), Vector2(4, 4)]), PackedVector2Array([Vector2(7, 2), Vector2(8, 8), Vector2(4, 5), Vector2(5, 6)]), PackedVector2Array([Vector2(8, 8), Vector2(11, 5), Vector2(10, 12), Vector2(6, 13)]), Color(0.55, 0.82, 0.97), Color(0.86, 0.97, 1.0), Color(0.3, 0.6, 0.88))
			c.fill(6, 4, 1, 2, W)
			c.px(7, 10, Color(0.72, 0.9, 1.0))
			c.px(9, 8, Color(0.42, 0.72, 0.94))
		"helium3":
			c.fill(6, 1, 4, 2, GR)
			c.px(6, 1, _lt(GR, 0.4))
			_rr(c, 4, 3, 8, 12, Color(0.86, 0.58, 0.88), 2)
			c.fill(5, 4, 2, 9, Color(1.0, 0.8, 1.0))
			c.fill(4, 12, 8, 2, Color(0.62, 0.38, 0.68))
			c.fill(5, 5, 1, 3, Color(1.0, 0.92, 1.0))
			# little atom symbol
			c.ring(8.0, 8.0, 3.2, 3.2, 1.1, Color(1.0, 0.95, 1.0))
			c.fill(7, 7, 2, 2, W)
			c.px(11, 8, Color(1.0, 0.95, 1.0))
		"lumen_crystal":
			_crystal(c, PackedVector2Array([Vector2(8, 1), Vector2(12, 6), Vector2(10, 13), Vector2(6, 13), Vector2(4, 7)]), PackedVector2Array([Vector2(8, 2), Vector2(7, 8), Vector2(5, 7), Vector2(6, 5)]), PackedVector2Array([Vector2(8, 8), Vector2(11, 6), Vector2(10, 12), Vector2(7, 12)]), Color(0.3, 0.88, 0.8), Color(0.74, 1.0, 0.94), Color(0.15, 0.6, 0.63))
			_crystal(c, PackedVector2Array([Vector2(3, 7), Vector2(5, 5), Vector2(6, 11), Vector2(3, 12)]), PackedVector2Array([Vector2(4, 7), Vector2(5, 6), Vector2(5, 10)]), PackedVector2Array([Vector2(5, 10), Vector2(6, 7), Vector2(6, 11)]), Color(0.26, 0.8, 0.74), Color(0.64, 0.98, 0.9), Color(0.12, 0.52, 0.56))
			_crystal(c, PackedVector2Array([Vector2(11, 8), Vector2(14, 7), Vector2(13, 12), Vector2(11, 12)]), PackedVector2Array([Vector2(12, 8), Vector2(13, 8), Vector2(12, 11)]), PackedVector2Array([Vector2(12, 11), Vector2(14, 8), Vector2(13, 12)]), Color(0.26, 0.8, 0.74), Color(0.64, 0.98, 0.9), Color(0.12, 0.52, 0.56))
			c.px(8, 4, W)
			c.px(9, 6, W)
			c.px(10, 9, Color(0.85, 1.0, 0.96))
		"biomass":
			c.line(8, 14, 8, 7, Color(0.2, 0.5, 0.22), 2)
			c.ellipse(10.5, 7.0, 4.0, 2.8, Color(0.3, 0.62, 0.3))
			c.ellipse(10.0, 6.2, 2.6, 1.4, col)
			c.line(8, 8, 13, 5, Color(0.22, 0.5, 0.24), 1)
			c.ellipse(5.0, 8.5, 3.2, 2.2, Color(0.3, 0.62, 0.3))
			c.ellipse(4.6, 8.0, 2.0, 1.1, col)
			c.ellipse(7.0, 4.2, 2.4, 2.8, Color(0.32, 0.66, 0.32))
			c.ellipse(6.8, 3.6, 1.3, 1.5, col)
			c.px(6, 3, _lt(col, 0.4))
			c.px(10, 5, _lt(col, 0.35))
		"chitin":
			c.poly(PackedVector2Array([Vector2(2, 12), Vector2(3, 6), Vector2(7, 2), Vector2(12, 2), Vector2(14, 6), Vector2(11, 8), Vector2(13, 11), Vector2(9, 14), Vector2(5, 13)]), col)
			c.poly(PackedVector2Array([Vector2(3, 6), Vector2(7, 2), Vector2(11, 2), Vector2(9, 6), Vector2(5, 9)]), _lt(col, 0.28))
			c.poly(PackedVector2Array([Vector2(9, 6), Vector2(13, 5), Vector2(11, 8), Vector2(12, 11), Vector2(9, 13)]), _dk(col, 0.28))
			c.line(4, 8, 8, 5, _dk(col, 0.4), 1)
			c.line(5, 11, 9, 8, _dk(col, 0.35), 1)
			c.line(7, 3, 10, 2, _lt(col, 0.55), 1)
			c.px(4, 6, _lt(col, 0.55))
		"venom_sac":
			c.fill(7, 1, 2, 4, Color(0.35, 0.72, 0.2))
			c.fill(6, 4, 4, 2, Color(0.35, 0.72, 0.2))
			c.disc(8.0, 10.0, 5.0, Color(0.45, 0.85, 0.25))
			PartPainter.arc(c, 8.0, 10.0, 5.0, 3.6, 190, 270, Color(0.84, 1.0, 0.58))
			c.disc(10.4, 11.2, 2.0, Color(0.3, 0.68, 0.16))
			c.px(8, 1, Color(0.76, 1.0, 0.5))
			c.fill(5, 8, 2, 2, Color(0.9, 1.0, 0.72))
			c.px(6, 8, W)
			c.px(10, 9, Color(0.62, 0.95, 0.36))
			c.px(7, 13, Color(0.28, 0.62, 0.14))
		"pearl":
			c.disc(8.0, 8.0, 5.4, Color(0.9, 0.84, 0.92))
			PartPainter.arc(c, 8.0, 8.0, 5.4, 3.6, 10, 95, Color(0.68, 0.58, 0.78))
			PartPainter.arc(c, 8.0, 8.0, 5.2, 4.2, 190, 260, Color(1.0, 0.98, 1.0))
			c.fill(5, 5, 2, 2, W)
			c.px(6, 4, W)
			c.px(11, 5, Color(0.98, 0.9, 1.0))
			c.px(9, 12, Color(0.76, 0.68, 0.86))
		"relic_shard":
			c.poly(PackedVector2Array([Vector2(6, 1), Vector2(11, 3), Vector2(10, 9), Vector2(7, 14), Vector2(3, 10), Vector2(4, 4)]), Color(0.95, 0.72, 0.28))
			c.poly(PackedVector2Array([Vector2(6, 2), Vector2(7, 7), Vector2(5, 9), Vector2(5, 4)]), Color(1.0, 0.92, 0.6))
			c.poly(PackedVector2Array([Vector2(8, 4), Vector2(10, 4), Vector2(9, 9), Vector2(7, 13)]), Color(0.72, 0.45, 0.12))
			c.fill(7, 7, 2, 3, Color(0.55, 1.0, 0.92))
			c.px(6, 5, W)
			c.px(9, 11, Color(0.6, 1.0, 0.95))
			c.px(4, 11, Color(0.82, 0.56, 0.16))
		"precursor_alloy":
			c.poly(PackedVector2Array([Vector2(3, 4), Vector2(12, 4), Vector2(15, 8), Vector2(6, 8)]), Color(0.9, 0.8, 1.0))
			c.poly(PackedVector2Array([Vector2(6, 8), Vector2(15, 8), Vector2(15, 12), Vector2(6, 12)]), Color(0.68, 0.54, 0.88))
			c.poly(PackedVector2Array([Vector2(1, 6), Vector2(6, 8), Vector2(6, 12), Vector2(1, 10)]), Color(0.48, 0.36, 0.68))
			c.fill(7, 9, 2, 2, Color(1.0, 0.9, 0.58))
			c.px(7, 9, W)
			c.px(10, 10, Color(1.0, 0.88, 0.55))
			c.line(4, 5, 11, 5, W, 1)
		"ferrite_plate":
			_rr(c, 2, 4, 12, 9, Color(0.6, 0.64, 0.72), 1)
			c.fill(3, 4, 10, 1, Color(0.84, 0.88, 0.94))
			c.fill(3, 11, 10, 2, Color(0.42, 0.46, 0.55))
			c.line(4, 8, 11, 5, Color(0.42, 0.46, 0.55), 1)
			c.line(4, 9, 11, 6, Color(0.76, 0.8, 0.87), 1)
			c.px(4, 6, W)
			c.px(11, 6, W)
			c.px(4, 10, Color(0.3, 0.34, 0.42))
			c.px(11, 10, Color(0.3, 0.34, 0.42))
		"glass":
			_rr(c, 2, 3, 12, 11, Color(0.36, 0.72, 0.86), 1)
			c.fill(3, 4, 10, 1, Color(0.8, 0.96, 1.0))
			c.fill(3, 12, 10, 1, Color(0.2, 0.5, 0.66))
			c.line(5, 11, 9, 5, W, 1)
			c.line(8, 12, 11, 7, Color(0.68, 0.92, 1.0), 1)
			c.line(11, 11, 12, 9, Color(0.25, 0.58, 0.74), 1)
			c.px(4, 6, Color(0.7, 0.94, 1.0))
		"copper_wire":
			c.ring(8.0, 8.0, 5.8, 5.8, 2.8, Color(0.92, 0.56, 0.28))
			PartPainter.arc(c, 8.0, 8.0, 6.0, 4.4, 190, 275, Color(1.0, 0.8, 0.52))
			PartPainter.arc(c, 8.0, 8.0, 6.0, 4.4, 15, 95, Color(0.66, 0.36, 0.14))
			c.line(11, 11, 13, 13, Color(0.92, 0.56, 0.28), 2)
			c.px(12, 11, Color(1.0, 0.8, 0.52))
			c.px(13, 13, Color(0.62, 0.34, 0.14))
		"titanium_alloy":
			c.poly(PackedVector2Array([Vector2(4, 3), Vector2(13, 3), Vector2(15, 6), Vector2(3, 6)]), Color(0.9, 0.94, 1.0))
			c.poly(PackedVector2Array([Vector2(3, 6), Vector2(15, 6), Vector2(15, 10), Vector2(3, 10)]), Color(0.72, 0.8, 0.92))
			c.fill(3, 11, 12, 2, Color(0.48, 0.58, 0.75))
			c.px(5, 4, W)
			c.px(6, 4, W)
			c.px(9, 7, Color(0.58, 0.68, 0.84))
			c.px(13, 8, Color(0.58, 0.68, 0.84))
		"carbon_fiber":
			_rr(c, 3, 3, 10, 10, Color(0.2, 0.22, 0.28), 1)
			for gy in 4:
				for gx in 4:
					var tile: Color = Color(0.3, 0.32, 0.4) if ((gx + gy) % 2) == 0 else Color(0.15, 0.16, 0.21)
					c.fill(4 + gx * 2, 4 + gy * 2, 2, 2, tile)
			c.line(4, 4, 11, 11, Color(0.46, 0.5, 0.6), 1)
			c.line(11, 4, 4, 11, Color(0.38, 0.42, 0.52), 1)
			c.px(4, 4, Color(0.68, 0.74, 0.86))
		"circuits":
			_rr(c, 2, 2, 12, 12, Color(0.16, 0.44, 0.3), 1)
			c.fill(2, 3, 12, 1, Color(0.3, 0.62, 0.42))
			c.line(3, 11, 6, 11, Color(0.86, 0.72, 0.32), 1)
			c.line(3, 6, 5, 6, Color(0.86, 0.72, 0.32), 1)
			c.line(10, 11, 12, 11, Color(0.86, 0.72, 0.32), 1)
			c.line(11, 6, 12, 6, Color(0.86, 0.72, 0.32), 1)
			c.fill(5, 5, 6, 6, Color(0.08, 0.1, 0.14))
			c.fill(6, 6, 2, 2, Color(0.45, 0.9, 0.55))
			c.px(9, 9, Color(0.86, 0.72, 0.32))
			for i in 2:
				c.px(6 + i * 3, 4, Color(0.86, 0.72, 0.32))
				c.px(6 + i * 3, 11, Color(0.86, 0.72, 0.32))
		"lumen_lens":
			c.disc(8.0, 8.0, 6.4, Color(0.56, 0.63, 0.73))
			PartPainter.arc(c, 8.0, 8.0, 6.4, 4.8, 190, 270, Color(0.84, 0.9, 0.97))
			c.disc(8.0, 8.0, 4.8, Color(0.3, 0.86, 0.82))
			c.disc(8.0, 8.0, 3.4, Color(0.56, 0.98, 0.92))
			PartPainter.arc(c, 8.0, 8.0, 4.8, 3.6, 15, 95, Color(0.14, 0.56, 0.6))
			c.fill(6, 6, 2, 2, W)
			c.px(10, 5, Color(0.86, 1.0, 0.97))
			c.px(5, 10, Color(0.86, 1.0, 0.97))
		"fuel_cell":
			c.fill(6, 1, 4, 2, Color(0.68, 0.74, 0.82))
			_rr(c, 4, 3, 8, 12, Color(0.98, 0.6, 0.24), 2)
			c.fill(5, 4, 2, 9, Color(1.0, 0.8, 0.52))
			c.fill(4, 12, 8, 2, Color(0.74, 0.36, 0.1))
			# flame
			c.disc(8.0, 9.0, 2.4, Color(1.0, 0.94, 0.68))
			c.fill(8, 5, 1, 3, Color(1.0, 0.94, 0.68))
			c.px(9, 6, Color(1.0, 0.94, 0.68))
			c.px(7, 9, W)
			c.px(8, 10, Color(1.0, 0.78, 0.4))
		"warp_fuel":
			c.fill(5, 1, 6, 3, Color(0.58, 0.64, 0.76))
			c.fill(6, 1, 4, 1, Color(0.84, 0.9, 0.97))
			_rr(c, 4, 3, 8, 12, Color(0.62, 0.48, 1.0), 2)
			c.fill(5, 4, 2, 9, Color(0.84, 0.74, 1.0))
			c.fill(4, 11, 8, 2, Color(0.38, 0.26, 0.74))
			c.px(8, 6, W)
			c.px(7, 8, W)
			c.px(8, 8, W)
			c.px(9, 8, W)
			c.px(8, 9, W)
			c.px(8, 10, Color(0.9, 0.96, 1.0))
		"ammo_rounds":
			for i in 3:
				var bx: int = 2 + i * 4
				var by: int = 3 if i == 1 else 5
				c.fill(bx + 1, by, 2, 2, Color(0.98, 0.9, 0.62))
				c.px(bx, by + 1, Color(0.98, 0.9, 0.62))
				c.px(bx + 3, by + 1, Color(0.98, 0.9, 0.62))
				c.fill(bx, by + 2, 4, 8, Color(0.95, 0.8, 0.42))
				c.fill(bx, by + 2, 1, 8, Color(1.0, 0.94, 0.7))
				c.fill(bx + 3, by + 2, 1, 8, Color(0.7, 0.52, 0.22))
				c.fill(bx, by + 9, 4, 2, Color(0.62, 0.46, 0.2))
		"ammo_slugs":
			for i in 2:
				var sx: int = 3 + i * 5
				var sy: int = 2 if i == 1 else 3
				c.poly(PackedVector2Array([Vector2(sx + 1, sy - 1), Vector2(sx + 4, sy + 2), Vector2(sx + 4, sy + 10), Vector2(sx, sy + 10), Vector2(sx, sy + 2)]), Color(0.72, 0.8, 0.94))
				c.fill(sx, sy + 2, 1, 8, Color(0.9, 0.95, 1.0))
				c.fill(sx + 1, sy + 9, 3, 2, Color(0.46, 0.55, 0.72))
				c.px(sx + 1, sy + 1, W)
				c.px(sx + 2, sy + 4, Color(0.56, 0.66, 0.84))
		"ammo_missiles":
			c.poly(PackedVector2Array([Vector2(6, 6), Vector2(8, 1), Vector2(10, 6)]), Color(1.0, 0.52, 0.3))
			c.px(8, 2, Color(1.0, 0.84, 0.62))
			c.fill(6, 6, 4, 6, Color(0.84, 0.88, 0.94))
			c.fill(6, 6, 1, 6, W)
			c.fill(6, 8, 4, 1, R)
			c.poly(PackedVector2Array([Vector2(6, 10), Vector2(3, 13), Vector2(6, 13)]), Color(0.56, 0.63, 0.74))
			c.poly(PackedVector2Array([Vector2(10, 10), Vector2(13, 13), Vector2(10, 13)]), Color(0.56, 0.63, 0.74))
			c.fill(7, 13, 2, 2, Y)
			c.px(8, 14, Color(1.0, 0.94, 0.7))
		"ammo_mines":
			for i in 8:
				var a: float = float(i) * PI / 4.0
				var x0: int = int(round(8.0 + cos(a) * 4.0))
				var y0: int = int(round(8.0 + sin(a) * 4.0))
				var x1: int = int(round(8.0 + cos(a) * 7.0))
				var y1: int = int(round(8.0 + sin(a) * 7.0))
				c.line(x0, y0, x1, y1, Color(0.5, 0.56, 0.67), 2)
			c.disc(8.0, 8.0, 4.8, Color(0.3, 0.34, 0.44))
			PartPainter.arc(c, 8.0, 8.0, 4.8, 3.2, 190, 270, Color(0.58, 0.64, 0.76))
			c.ring(8.0, 8.0, 3.4, 3.4, 1.0, R)
			c.fill(7, 7, 2, 2, Color(1.0, 0.45, 0.35))
			c.px(7, 7, Color(1.0, 0.86, 0.76))
			c.px(9, 9, Color(0.7, 0.2, 0.15))
		"ammo_torpedoes":
			c.poly(PackedVector2Array([Vector2(5, 6), Vector2(8, 1), Vector2(11, 6)]), Color(1.0, 0.64, 0.38))
			c.px(8, 2, Color(1.0, 0.86, 0.68))
			_rr(c, 5, 5, 6, 8, Color(0.95, 0.48, 0.25), 2)
			c.fill(6, 6, 1, 6, Color(1.0, 0.72, 0.48))
			c.fill(5, 8, 6, 1, Y)
			c.fill(5, 11, 2, 3, Color(0.56, 0.63, 0.74))
			c.fill(9, 11, 2, 3, Color(0.56, 0.63, 0.74))
			c.px(8, 13, Color(0.3, 0.34, 0.44))
			c.px(8, 14, Color(0.3, 0.34, 0.44))
		"medkit":
			c.fill(5, 1, 2, 3, Color(0.68, 0.74, 0.82))
			c.fill(9, 1, 2, 3, Color(0.68, 0.74, 0.82))
			c.fill(5, 2, 6, 1, Color(0.68, 0.74, 0.82))
			_rr(c, 2, 4, 12, 10, Color(0.93, 0.95, 0.97), 1)
			c.fill(3, 4, 10, 1, W)
			c.fill(3, 12, 10, 2, Color(0.66, 0.71, 0.78))
			c.fill(7, 6, 2, 6, Color(1.0, 0.36, 0.32))
			c.fill(5, 8, 6, 2, Color(1.0, 0.36, 0.32))
			c.px(7, 6, Color(1.0, 0.64, 0.58))
			c.px(5, 8, Color(1.0, 0.64, 0.58))
		"oxygen_can":
			c.fill(5, 1, 6, 3, Color(0.76, 0.9, 1.0))
			c.fill(6, 1, 4, 1, W)
			_rr(c, 4, 3, 8, 12, Color(0.5, 0.8, 1.0), 2)
			c.fill(5, 4, 2, 9, Color(0.8, 0.94, 1.0))
			c.fill(4, 12, 8, 2, Color(0.26, 0.5, 0.74))
			c.ring(7.0, 8.5, 2.2, 2.2, 1.0, W)
			c.px(10, 9, W)
			c.px(11, 9, W)
			c.px(10, 11, W)
			c.px(11, 11, W)
			c.px(9, 10, W)
			c.px(12, 10, W)
		"hazard_cell":
			c.fill(5, 1, 6, 3, Color(0.66, 0.72, 0.8))
			c.fill(6, 1, 4, 1, W)
			_rr(c, 4, 3, 8, 12, Color(0.95, 0.88, 0.3), 2)
			c.fill(5, 4, 2, 9, Color(1.0, 0.96, 0.62))
			c.fill(4, 12, 8, 2, Color(0.66, 0.56, 0.12))
			c.fill(7, 5, 2, 5, INK)
			c.fill(7, 11, 2, 2, INK)
		"grenade_emp":
			c.fill(6, 2, 4, 3, Color(0.62, 0.68, 0.78))
			c.fill(10, 3, 3, 1, Color(0.62, 0.68, 0.78))
			c.disc(8.0, 9.0, 5.2, Color(0.66, 0.54, 1.0))
			PartPainter.arc(c, 8.0, 9.0, 5.2, 3.8, 190, 270, Color(0.88, 0.82, 1.0))
			PartPainter.arc(c, 8.0, 9.0, 5.2, 3.8, 15, 95, Color(0.4, 0.3, 0.72))
			c.poly(PackedVector2Array([Vector2(9, 5), Vector2(6, 9), Vector2(8, 9), Vector2(7, 13), Vector2(11, 8), Vector2(9, 8)]), Y)
			c.px(8, 8, W)
		"grenade_frag":
			c.fill(6, 2, 4, 3, Color(0.62, 0.68, 0.78))
			c.fill(10, 3, 3, 1, Color(0.62, 0.68, 0.78))
			c.disc(8.0, 9.0, 5.2, Color(1.0, 0.58, 0.28))
			c.fill(4, 9, 9, 1, Color(0.68, 0.34, 0.12))
			c.fill(8, 5, 1, 8, Color(0.68, 0.34, 0.12))
			c.ring(8.0, 9.0, 3.4, 3.4, 0.9, Color(0.72, 0.36, 0.14))
			PartPainter.arc(c, 8.0, 9.0, 5.2, 3.8, 190, 260, Color(1.0, 0.82, 0.58))
		"grenade_smoke":
			_rr(c, 5, 5, 6, 9, Color(0.64, 0.68, 0.76), 2)
			c.fill(6, 6, 1, 7, Color(0.84, 0.88, 0.94))
			c.fill(6, 2, 4, 3, Color(0.42, 0.47, 0.57))
			c.fill(10, 3, 3, 1, Color(0.42, 0.47, 0.57))
			c.fill(5, 10, 6, 1, Color(0.82, 0.86, 0.92))
			c.fill(5, 12, 6, 1, Color(0.42, 0.47, 0.57))
			c.disc(3.5, 4.0, 2.2, Color(0.86, 0.9, 0.95))
			c.disc(8.0, 2.8, 2.4, Color(0.92, 0.95, 0.98))
			c.disc(12.0, 5.0, 2.0, Color(0.8, 0.85, 0.92))
		"breach_charge":
			c.fill(7, 2, 2, 4, Color(0.66, 0.72, 0.8))
			c.fill(5, 1, 6, 2, Color(0.78, 0.84, 0.92))
			_rr(c, 3, 6, 10, 7, Color(1.0, 0.62, 0.24), 1)
			c.fill(4, 6, 8, 1, Color(1.0, 0.84, 0.58))
			c.fill(6, 6, 2, 7, Color(0.3, 0.34, 0.44))
			c.fill(10, 6, 1, 7, Color(0.3, 0.34, 0.44))
			c.fill(3, 12, 10, 2, Color(0.72, 0.36, 0.1))
			c.fill(11, 4, 1, 2, R)
			c.px(12, 3, Y)
			c.fill(13, 8, 2, 2, Color(1.0, 0.94, 0.6))
			c.px(12, 7, Color(1.0, 0.94, 0.6))
			c.px(14, 10, Color(1.0, 0.94, 0.6))
			c.px(13, 9, W)
		_:
			# Unknown resource: a coloured crystal.
			_crystal(c, PackedVector2Array([Vector2(8, 2), Vector2(13, 7), Vector2(11, 13), Vector2(5, 13), Vector2(3, 7)]), PackedVector2Array([Vector2(8, 3), Vector2(7, 9), Vector2(4, 7)]), PackedVector2Array([Vector2(8, 9), Vector2(12, 7), Vector2(11, 12), Vector2(7, 12)]), col, _lt(col, 0.45), _dk(col, 0.35))
	return _ex(c)

# ================================================================== categories

static func paint_category(cat: String) -> PixelCanvas:
	var c := _c()
	match cat:
		"structure":
			c.poly(PackedVector2Array([Vector2(8, 1), Vector2(14, 4), Vector2(14, 11), Vector2(8, 15), Vector2(2, 11), Vector2(2, 4)]), Color(0.78, 0.82, 0.87))
			c.poly(PackedVector2Array([Vector2(8, 3), Vector2(12, 5), Vector2(12, 10), Vector2(8, 12.5), Vector2(4, 10), Vector2(4, 5)]), Color(0.93, 0.95, 0.97))
			c.line(4, 5, 8, 3, W, 1)
			c.fill(7, 7, 2, 2, Color(0.62, 0.68, 0.76))
			c.px(5, 5, Color(0.5, 0.56, 0.65))
			c.px(10, 10, Color(0.5, 0.56, 0.65))
			c.px(10, 5, Color(0.5, 0.56, 0.65))
			c.px(5, 10, Color(0.5, 0.56, 0.65))
		"propulsion":
			_rr(c, 1, 4, 7, 8, Color(0.9, 0.47, 0.18), 1)
			c.fill(2, 5, 5, 1, Color(1.0, 0.72, 0.42))
			c.fill(3, 4, 1, 8, Color(0.62, 0.3, 0.1))
			c.fill(5, 4, 1, 8, Color(0.62, 0.3, 0.1))
			# flared steel nozzle with a bright flame
			c.poly(PackedVector2Array([Vector2(8, 3), Vector2(12, 1), Vector2(12, 15), Vector2(8, 13)]), Color(0.66, 0.72, 0.82))
			c.line(8, 4, 12, 2, Color(0.9, 0.94, 1.0), 1)
			c.line(8, 13, 12, 14, Color(0.36, 0.42, 0.54), 1)
			c.poly(PackedVector2Array([Vector2(11, 8), Vector2(15, 4), Vector2(14, 8), Vector2(15, 12)]), O)
			c.poly(PackedVector2Array([Vector2(11, 8), Vector2(14, 6), Vector2(13, 8), Vector2(14, 10)]), Y)
			c.px(12, 8, W)
		"power":
			c.poly(PackedVector2Array([Vector2(9, 1), Vector2(3, 8), Vector2(7, 8), Vector2(6, 14), Vector2(13, 6), Vector2(9, 6)]), Y)
			c.poly(PackedVector2Array([Vector2(8, 3), Vector2(6, 6), Vector2(8, 6)]), Color(1.0, 0.96, 0.7))
			c.line(9, 9, 8, 11, Color(0.76, 0.56, 0.14), 1)
		"defense":
			c.poly(PackedVector2Array([Vector2(8, 1), Vector2(13, 3), Vector2(13, 8), Vector2(8, 14), Vector2(3, 8), Vector2(3, 3)]), Color(0.36, 0.58, 0.92))
			c.poly(PackedVector2Array([Vector2(8, 2), Vector2(8, 12), Vector2(4, 8), Vector2(4, 4)]), Color(0.6, 0.78, 1.0))
			c.fill(7, 4, 2, 6, W)
			c.fill(5, 6, 6, 2, W)
			c.px(7, 4, Color(0.86, 0.94, 1.0))
			c.px(5, 6, Color(0.86, 0.94, 1.0))
		"control":
			_rr(c, 3, 11, 10, 3, Color(0.18, 0.6, 0.56), 1)
			c.fill(4, 11, 8, 1, Color(0.5, 0.9, 0.84))
			c.fill(7, 5, 2, 7, Color(0.62, 0.68, 0.78))
			c.fill(7, 5, 1, 7, Color(0.84, 0.88, 0.94))
			c.disc(8.0, 4.0, 2.8, Color(0.2, 0.72, 0.66))
			c.disc(7.6, 3.4, 1.6, Color(0.62, 0.96, 0.9))
			c.px(4, 12, Y)
			c.px(12, 12, R)
		"cargo":
			_rr(c, 2, 4, 12, 10, Color(0.53, 0.6, 0.24), 1)
			c.fill(3, 4, 10, 1, Color(0.76, 0.82, 0.44))
			c.fill(3, 12, 10, 2, Color(0.32, 0.38, 0.13))
			c.fill(5, 4, 2, 10, Color(0.34, 0.4, 0.14))
			c.fill(9, 4, 2, 10, Color(0.34, 0.4, 0.14))
			c.fill(6, 7, 4, 3, Color(0.86, 0.9, 0.93))
			c.px(7, 8, Color(0.32, 0.38, 0.13))
			c.px(8, 8, Color(0.32, 0.38, 0.13))
		"weapons":
			c.ring(8.0, 8.0, 6.4, 6.4, 2.4, Color(0.9, 0.3, 0.3))
			PartPainter.arc(c, 8.0, 8.0, 6.4, 4.9, 190, 270, Color(1.0, 0.58, 0.52))
			c.disc(8.0, 8.0, 4.0, Color(0.4, 0.11, 0.12))
			c.fill(7, 1, 2, 3, Color(0.9, 0.3, 0.3))
			c.fill(7, 12, 2, 3, Color(0.9, 0.3, 0.3))
			c.fill(1, 7, 3, 2, Color(0.9, 0.3, 0.3))
			c.fill(12, 7, 3, 2, Color(0.9, 0.3, 0.3))
			c.fill(7, 4, 2, 3, Color(1.0, 0.62, 0.56))
			c.fill(7, 9, 2, 3, Color(1.0, 0.62, 0.56))
			c.fill(4, 7, 3, 2, Color(1.0, 0.62, 0.56))
			c.fill(9, 7, 3, 2, Color(1.0, 0.62, 0.56))
			c.fill(7, 7, 2, 2, Color(1.0, 0.9, 0.82))
		"utility":
			c.line(4, 12, 10, 6, Color(0.62, 0.86, 0.62), 4)
			c.line(4, 12, 10, 6, Color(0.86, 0.98, 0.82), 1)
			c.disc(11.0, 5.0, 3.6, Color(0.55, 0.82, 0.56))
			c.erase_px(13, 2)
			c.erase_px(13, 3)
			c.erase_px(14, 2)
			c.px(3, 13, Color(0.36, 0.62, 0.38))
		"crew":
			c.fill(4, 10, 8, 5, Color(0.36, 0.7, 0.64))
			_rr(c, 3, 9, 10, 6, Color(0.92, 0.88, 0.78), 2)
			c.fill(6, 9, 4, 2, Color(0.36, 0.7, 0.64))
			c.disc(8.0, 5.4, 3.5, Color(0.88, 0.7, 0.54))
			PartPainter.arc(c, 8.0, 5.0, 3.4, 1.8, 190, 350, Color(0.24, 0.18, 0.15))
			c.px(7, 6, INK)
			c.px(9, 6, INK)
			c.fill(5, 10, 2, 1, W)
		"logic":
			for i in 3:
				c.fill(5 + i * 2, 1, 1, 3, Y)
				c.fill(5 + i * 2, 12, 1, 3, Y)
				c.fill(1, 5 + i * 2, 3, 1, Y)
				c.fill(12, 5 + i * 2, 3, 1, Y)
			_rr(c, 3, 3, 10, 10, Color(0.8, 0.3, 0.8), 1)
			c.fill(4, 4, 8, 1, Color(1.0, 0.62, 0.96))
			c.fill(5, 5, 6, 6, Color(0.28, 0.1, 0.32))
			c.disc(8.0, 8.0, 2.0, Color(1.0, 0.64, 1.0))
			c.fill(7, 7, 2, 2, W)
		"station":
			for a: Vector2 in [Vector2(1, 7), Vector2(13, 7), Vector2(7, 1), Vector2(7, 13)]:
				c.fill(int(a.x), int(a.y), 2, 2, Color(0.55, 0.62, 0.74))
			c.ring(8.0, 8.0, 6.0, 6.0, 1.6, Color(0.62, 0.69, 0.82))
			c.disc(8.0, 8.0, 3.6, Color(0.5, 0.57, 0.7))
			c.disc(8.0, 8.0, 2.4, Color(0.72, 0.78, 0.88))
			c.fill(7, 7, 2, 2, Y)
			c.px(7, 7, W)
			PartPainter.arc(c, 8.0, 8.0, 6.0, 4.6, 190, 270, Color(0.82, 0.88, 0.96))
		_:
			c.disc(8.0, 8.0, 5.0, GR)
	return _ex(c)

# ================================================================== UI glyphs

static func paint_ui(name: String) -> PixelCanvas:
	if name == "redo":
		return _mirror(paint_ui("undo"))
	var c := _c()
	match name:
		"hull":
			c.poly(PackedVector2Array([Vector2(8, 1), Vector2(14, 4.5), Vector2(14, 11.5), Vector2(8, 15), Vector2(2, 11.5), Vector2(2, 4.5)]), Color(0.76, 0.81, 0.86))
			c.poly(PackedVector2Array([Vector2(8, 3), Vector2(12, 5.5), Vector2(12, 10.5), Vector2(8, 13), Vector2(4, 10.5), Vector2(4, 5.5)]), Color(0.92, 0.94, 0.97))
			c.line(4, 5.5, 8, 3, W, 1)
			c.fill(7, 7, 2, 2, Color(0.56, 0.62, 0.7))
			c.px(6, 10, Color(0.56, 0.62, 0.7))
			c.px(9, 5, Color(0.56, 0.62, 0.7))
		"shield":
			return paint_category("defense")
		"power":
			return paint_category("power")
		"heat":
			c.poly(PackedVector2Array([Vector2(8, 1), Vector2(11, 5), Vector2(13, 9), Vector2(11, 13), Vector2(8, 14), Vector2(5, 13), Vector2(3, 9), Vector2(5, 6), Vector2(6, 8), Vector2(7, 4)]), Color(1.0, 0.55, 0.22))
			c.poly(PackedVector2Array([Vector2(8, 6), Vector2(10, 9), Vector2(10, 12), Vector2(8, 13), Vector2(6, 12), Vector2(6, 9)]), Y)
			c.fill(7, 10, 2, 2, W)
			c.px(7, 4, Color(1.0, 0.8, 0.5))
		"fuel":
			c.poly(PackedVector2Array([Vector2(8, 1), Vector2(11, 6), Vector2(5, 6)]), Color(1.0, 0.7, 0.22))
			c.disc(8.0, 9.6, 4.8, Color(1.0, 0.7, 0.22))
			PartPainter.arc(c, 8.0, 9.6, 4.8, 3.2, 190, 260, Color(1.0, 0.9, 0.62))
			c.px(6, 8, Color(1.0, 0.96, 0.8))
			c.px(7, 7, Color(1.0, 0.96, 0.8))
			PartPainter.arc(c, 8.0, 9.6, 4.8, 3.4, 20, 90, Color(0.74, 0.44, 0.1))
		"cargo":
			return paint_category("cargo")
		"mass":
			c.ring(8.0, 4.6, 3.6, 3.6, 2.0, GR)
			c.poly(PackedVector2Array([Vector2(5, 6), Vector2(11, 6), Vector2(14, 13), Vector2(2, 13)]), Color(0.66, 0.72, 0.81))
			c.line(6, 7, 9, 7, Color(0.9, 0.93, 0.97), 1)
			c.fill(4, 12, 8, 1, Color(0.42, 0.48, 0.58))
			c.px(7, 9, Color(0.44, 0.5, 0.6))
			c.px(8, 9, Color(0.44, 0.5, 0.6))
			c.px(7, 10, Color(0.44, 0.5, 0.6))
			c.px(8, 10, Color(0.44, 0.5, 0.6))
			c.px(9, 10, Color(0.44, 0.5, 0.6))
		"thrust":
			PartPainter.oline(c, 2, 4, 7, 8, O, 2, 0.5, 2)
			PartPainter.oline(c, 2, 12, 7, 8, O, 2, 0.5, 2)
			PartPainter.oline(c, 8, 4, 13, 8, Y, 2, 0.5, 2)
			PartPainter.oline(c, 8, 12, 13, 8, Y, 2, 0.5, 2)
			c.px(14, 8, W)
			return c
		"turn":
			PartPainter.arc(c, 8.0, 8.5, 6.2, 4.0, -40, 240, C)
			c.poly(PackedVector2Array([Vector2(9, 2), Vector2(15, 4), Vector2(11, 8)]), C)
			c.px(10, 3, W)
			c.px(6, 13, W)
		"cost":
			c.disc(8.0, 8.0, 6.0, Color(0.78, 0.56, 0.16))
			c.disc(8.0, 8.0, 5.0, Y)
			PartPainter.arc(c, 8.0, 8.0, 5.0, 3.8, 190, 270, Color(1.0, 0.96, 0.68))
			c.fill(7, 4, 2, 8, Color(0.72, 0.5, 0.12))
			c.fill(5, 6, 6, 1, Color(0.72, 0.5, 0.12))
			c.fill(5, 9, 6, 1, Color(0.72, 0.5, 0.12))
			c.px(5, 4, W)
		"lock":
			PartPainter.arc(c, 8.0, 6.5, 4.4, 2.2, 180, 360, GR)
			c.fill(4, 6, 2, 3, GR)
			c.fill(10, 6, 2, 3, GR)
			c.px(4, 6, W)
			_rr(c, 3, 7, 10, 8, Color(0.95, 0.8, 0.35), 1)
			c.fill(4, 7, 8, 1, Color(1.0, 0.93, 0.62))
			c.fill(3, 13, 10, 2, Color(0.68, 0.52, 0.16))
			c.fill(7, 9, 2, 3, INK)
			c.fill(7, 12, 2, 1, INK)
		"warn":
			c.poly(PackedVector2Array([Vector2(8, 1), Vector2(15, 14), Vector2(1, 14)]), Y)
			c.line(8, 2, 13, 13, Color(1.0, 0.96, 0.66), 1)
			c.fill(7, 5, 2, 5, INK)
			c.fill(7, 11, 2, 2, INK)
			c.fill(2, 14, 12, 1, Color(0.72, 0.52, 0.14))
		"check":
			PartPainter.oline(c, 3, 8, 7, 12, G, 3, 0.5, 2)
			PartPainter.oline(c, 7, 12, 13, 4, G, 3, 0.5, 2)
			c.line(4, 7, 7, 10, Color(0.84, 1.0, 0.84), 1)
			return c
		"cross":
			PartPainter.oline(c, 4, 4, 12, 12, R, 3, 0.5, 2)
			PartPainter.oline(c, 12, 4, 4, 12, R, 3, 0.5, 2)
			c.px(4, 4, Color(1.0, 0.76, 0.7))
			return c
		"gear":
			for i in 8:
				var a: float = float(i) * PI / 4.0
				var x0: int = int(round(8.0 + cos(a) * 4.5))
				var y0: int = int(round(8.0 + sin(a) * 4.5))
				var x1: int = int(round(8.0 + cos(a) * 7.0))
				var y1: int = int(round(8.0 + sin(a) * 7.0))
				c.line(x0, y0, x1, y1, GR, 2)
			c.disc(8.0, 8.0, 5.6, Color(0.72, 0.78, 0.87))
			PartPainter.arc(c, 8.0, 8.0, 5.6, 3.8, 190, 270, W)
			PartPainter.arc(c, 8.0, 8.0, 5.6, 4.0, 15, 95, Color(0.44, 0.5, 0.61))
			_erase_disc(c, 8.0, 8.0, 2.3)
		"key":
			c.ring(5.0, 8.0, 3.6, 3.6, 1.6, Color(1.0, 0.84, 0.4))
			PartPainter.arc(c, 5.0, 8.0, 3.6, 2.4, 190, 270, Color(1.0, 0.96, 0.7))
			c.fill(8, 7, 6, 2, Color(1.0, 0.84, 0.4))
			c.fill(11, 9, 1, 2, Color(1.0, 0.84, 0.4))
			c.fill(13, 9, 1, 3, Color(1.0, 0.84, 0.4))
			c.fill(8, 7, 5, 1, Color(1.0, 0.95, 0.66))
		"scan":
			c.fill(3, 7, 3, 3, C)
			c.px(3, 7, W)
			for r: Array in [[5.0, 6.4, 36.0, W], [8.4, 9.8, 31.0, C], [11.8, 13.2, 26.0, C]]:
				PartPainter.arc(c, 4.5, 8.0, r[1], r[0], -r[2], r[2], r[3])
			c.px(13, 8, W)
		"target":
			c.ring(8.0, 8.0, 5.8, 5.8, 2.6, R)
			PartPainter.arc(c, 8.0, 8.0, 5.8, 4.2, 190, 270, Color(1.0, 0.74, 0.68))
			c.disc(8.0, 8.0, 3.4, Color(0.4, 0.11, 0.12))
			c.fill(7, 1, 2, 3, W)
			c.fill(7, 12, 2, 3, W)
			c.fill(1, 7, 3, 2, W)
			c.fill(12, 7, 3, 2, W)
			c.fill(7, 4, 2, 3, Color(1.0, 0.62, 0.56))
			c.fill(7, 9, 2, 3, Color(1.0, 0.62, 0.56))
			c.fill(4, 7, 3, 2, Color(1.0, 0.62, 0.56))
			c.fill(9, 7, 3, 2, Color(1.0, 0.62, 0.56))
			c.fill(7, 7, 2, 2, W)
		"star":
			PartPainter.star(c, 8.0, 8.4, 6.9, 2.9, 5, OUT, 0.5)
			PartPainter.star(c, 8.0, 8.4, 5.8, 2.3, 5, Y, 0.5)
			c.px(6, 6, Color(1.0, 0.96, 0.72))
			c.px(7, 6, Color(1.0, 0.96, 0.72))
			c.line(8, 9, 9, 12, Color(0.78, 0.56, 0.14), 1)
			return c
		"planet":
			c.disc(8.0, 8.0, 5.8, BL)
			PartPainter.arc(c, 8.0, 8.0, 5.8, 4.0, 190, 270, Color(0.76, 0.9, 1.0))
			c.fill(5, 5, 3, 2, G)
			c.fill(8, 9, 3, 2, G)
			c.px(6, 5, Color(0.8, 1.0, 0.8))
			c.fill(4, 9, 2, 2, Color(0.3, 0.56, 0.88))
			PartPainter.arc(c, 8.0, 8.0, 5.8, 4.2, 20, 95, Color(0.24, 0.44, 0.8))
		"moon":
			c.disc(7.5, 8.0, 6.2, Color(0.84, 0.88, 0.94))
			_erase_disc(c, 10.6, 6.2, 4.9)
			c.px(5, 8, Color(0.64, 0.7, 0.8))
			c.px(6, 10, Color(0.64, 0.7, 0.8))
			c.px(4, 6, W)
		"station":
			return paint_category("station")
		"asteroid":
			c.poly(PackedVector2Array([Vector2(3, 9), Vector2(4, 4), Vector2(8, 2), Vector2(12, 4), Vector2(14, 8), Vector2(12, 12), Vector2(8, 14), Vector2(4, 13)]), Color(0.52, 0.49, 0.48))
			c.poly(PackedVector2Array([Vector2(4, 4), Vector2(8, 2), Vector2(12, 4), Vector2(9, 7), Vector2(5, 7)]), Color(0.7, 0.66, 0.62))
			c.poly(PackedVector2Array([Vector2(9, 7), Vector2(12, 4), Vector2(14, 8), Vector2(12, 12), Vector2(8, 14), Vector2(7, 10)]), Color(0.38, 0.35, 0.36))
			c.disc(6.0, 6.0, 1.5, Color(0.42, 0.4, 0.4))
			c.disc(10.0, 9.5, 1.6, Color(0.3, 0.28, 0.3))
			c.px(5, 11, Color(0.42, 0.4, 0.4))
			c.px(9, 4, Color(0.82, 0.78, 0.72))
		"wreck":
			c.poly(PackedVector2Array([Vector2(1, 6), Vector2(6, 3), Vector2(8, 6), Vector2(7, 10), Vector2(4, 12), Vector2(2, 9)]), Color(0.78, 0.83, 0.88))
			c.line(2, 7, 6, 5, W, 1)
			c.fill(4, 8, 2, 2, Color(0.34, 0.39, 0.48))
			c.poly(PackedVector2Array([Vector2(11, 4), Vector2(14, 7), Vector2(12, 13), Vector2(9, 12), Vector2(11, 8)]), Color(0.48, 0.54, 0.64))
			c.line(11, 6, 13, 8, Color(0.72, 0.78, 0.88), 1)
			c.fill(8, 8, 2, 2, O)
			c.px(9, 8, Y)
			c.px(8, 9, Y)
			c.px(13, 4, Color(0.3, 0.35, 0.44))
			c.px(5, 3, Color(0.5, 0.56, 0.66))
		"anomaly":
			PartPainter.arc(c, 8.0, 8.0, 6.8, 5.0, -30, 178, V)
			PartPainter.arc(c, 8.0, 8.0, 3.9, 2.3, 150, 178, PK)
			PartPainter.arc(c, 8.0, 8.0, 3.9, 2.3, -179, -60, PK)
			c.disc(8.0, 8.0, 1.5, W)
			c.px(13, 4, Color(0.92, 0.82, 1.0))
			c.px(4, 12, Color(0.62, 0.44, 0.9))
			c.px(3, 9, Color(0.44, 0.3, 0.72))
			c.px(11, 12, PK)
		"ship":
			c.poly(PackedVector2Array([Vector2(1, 6), Vector2(4, 7), Vector2(4, 9)]), O)
			c.poly(PackedVector2Array([Vector2(3, 5), Vector2(6, 6), Vector2(6, 10), Vector2(3, 11)]), Color(0.42, 0.47, 0.57))
			c.poly(PackedVector2Array([Vector2(5, 6), Vector2(9, 4), Vector2(13, 5), Vector2(15, 8), Vector2(13, 11), Vector2(9, 12), Vector2(5, 10)]), Color(0.86, 0.89, 0.93))
			c.line(6, 6, 12, 6, W, 1)
			c.fill(10, 7, 3, 2, C)
			c.px(11, 7, W)
			c.line(6, 10, 12, 10, Color(0.6, 0.66, 0.76), 1)
			c.px(2, 8, Y)
			c.px(4, 4, Color(0.42, 0.72, 0.72))
		"drone":
			c.line(4, 4, 11, 11, GR, 1)
			c.line(11, 4, 4, 11, GR, 1)
			for p: Vector2i in [Vector2i(2, 2), Vector2i(11, 2), Vector2i(2, 11), Vector2i(11, 11)]:
				c.disc(p.x + 1.5, p.y + 1.5, 2.2, GR)
				c.px(p.x + 1, p.y + 1, W)
			_rr(c, 5, 6, 6, 5, Color(0.22, 0.62, 0.58), 1)
			c.fill(6, 6, 4, 1, Color(0.6, 0.94, 0.88))
			c.fill(7, 8, 2, 2, C)
			c.px(7, 8, W)
		"crew":
			return paint_category("crew")
		"bounty":
			_rr(c, 3, 1, 10, 14, Color(0.93, 0.9, 0.8), 1)
			c.fill(4, 2, 8, 1, W)
			c.fill(3, 13, 10, 2, Color(0.74, 0.7, 0.6))
			PartPainter.star(c, 8.0, 5.6, 3.2, 1.4, 5, Color(0.95, 0.72, 0.24), 0.5)
			c.fill(5, 9, 6, 1, Color(0.34, 0.32, 0.28))
			c.fill(5, 11, 4, 1, Color(0.34, 0.32, 0.28))
			c.px(4, 2, Color(0.7, 0.1, 0.1))
			c.px(11, 2, Color(0.7, 0.1, 0.1))
		"trade":
			c.fill(3, 4, 7, 2, G)
			c.poly(PackedVector2Array([Vector2(9, 2), Vector2(14, 5), Vector2(9, 8)]), G)
			c.px(4, 4, Color(0.86, 1.0, 0.86))
			c.fill(6, 10, 7, 2, Y)
			c.poly(PackedVector2Array([Vector2(7, 8), Vector2(2, 11), Vector2(7, 14)]), Y)
			c.px(11, 10, Color(1.0, 0.96, 0.7))
		"wrench":
			return paint_category("utility")
		"book":
			_rr(c, 3, 2, 10, 12, Color(0.36, 0.54, 0.9), 1)
			c.fill(4, 2, 8, 1, Color(0.66, 0.8, 1.0))
			c.fill(3, 3, 2, 10, Color(0.24, 0.38, 0.7))
			c.fill(12, 3, 1, 10, Color(0.9, 0.93, 0.97))
			c.fill(9, 2, 1, 4, R)
			c.px(9, 6, Color(0.75, 0.22, 0.2))
			c.fill(7, 7, 4, 3, Y)
			c.px(8, 8, Color(0.72, 0.52, 0.14))
			c.fill(3, 13, 10, 1, Color(0.24, 0.38, 0.7))
		"map":
			c.poly(PackedVector2Array([Vector2(2, 4), Vector2(6, 3), Vector2(10, 5), Vector2(14, 4), Vector2(14, 12), Vector2(10, 13), Vector2(6, 11), Vector2(2, 12)]), Color(0.9, 0.88, 0.78))
			c.line(6, 3, 6, 11, Color(0.62, 0.58, 0.48), 1)
			c.line(10, 5, 10, 13, Color(0.62, 0.58, 0.48), 1)
			c.px(4, 9, R)
			c.px(5, 8, R)
			c.px(7, 8, Color(0.42, 0.68, 0.44))
			c.px(8, 9, Color(0.42, 0.68, 0.44))
			c.px(11, 7, R)
			c.px(12, 8, R)
			c.px(12, 6, R)
			c.px(13, 7, R)
			c.px(12, 7, R)
			c.px(3, 5, W)
		"skull":
			c.disc(8.0, 7.0, 5.4, Color(0.92, 0.94, 0.97))
			_rr(c, 5, 10, 6, 4, Color(0.92, 0.94, 0.97), 1)
			c.disc(6.0, 7.2, 1.5, INK)
			c.disc(10.0, 7.2, 1.5, INK)
			c.fill(8, 8, 1, 2, INK)
			c.px(7, 8, Color(0.52, 0.56, 0.64))
			c.px(6, 12, INK)
			c.px(8, 12, INK)
			c.px(10, 12, INK)
			c.px(5, 4, W)
			c.px(6, 3, W)
		"heart":
			c.disc(5.4, 5.8, 3.4, R)
			c.disc(10.6, 5.8, 3.4, R)
			c.poly(PackedVector2Array([Vector2(2, 7.4), Vector2(14, 7.4), Vector2(8, 14.6)]), R)
			c.disc(4.8, 5.2, 1.8, Color(1.0, 0.62, 0.62))
			c.px(4, 4, Color(1.0, 0.86, 0.86))
			c.line(10, 9, 8, 12, Color(0.78, 0.22, 0.24), 1)
		"o2":
			c.disc(6.0, 8.5, 4.8, Color(0.34, 0.72, 0.92))
			PartPainter.arc(c, 6.0, 8.5, 4.8, 3.2, 190, 270, Color(0.76, 0.94, 1.0))
			c.ring(6.0, 8.5, 2.4, 2.4, 1.0, W)
			c.px(4, 6, W)
			c.disc(11.6, 4.2, 2.4, Color(0.5, 0.84, 1.0))
			c.px(11, 3, W)
			c.px(12, 10, Color(0.56, 0.88, 1.0))
			c.px(13, 9, Color(0.56, 0.88, 1.0))
		"hazard":
			c.disc(8.0, 8.0, 6.6, Color(0.95, 0.85, 0.3))
			for ang: float in [-90.0, 30.0, 150.0]:
				var a: float = deg_to_rad(ang)
				c.disc(8.0 + cos(a) * 3.0, 8.0 + sin(a) * 3.0, 2.4, INK)
			c.disc(8.0, 8.0, 2.2, Color(0.95, 0.85, 0.3))
			c.px(8, 8, INK)
			c.px(5, 4, Color(1.0, 0.96, 0.68))
		"battery":
			c.fill(6, 1, 4, 2, GR)
			c.fill(6, 1, 4, 1, W)
			_rr(c, 4, 3, 8, 12, G, 1)
			c.fill(5, 4, 2, 9, Color(0.82, 1.0, 0.82))
			c.fill(5, 4, 6, 2, Color(0.84, 1.0, 0.84))
			c.fill(5, 7, 6, 2, Color(0.84, 1.0, 0.84))
			c.fill(5, 10, 6, 2, Color(0.32, 0.62, 0.34))
			c.fill(4, 13, 8, 2, Color(0.2, 0.48, 0.24))
		"ammo":
			c.poly(PackedVector2Array([Vector2(5, 6), Vector2(8, 1), Vector2(11, 6)]), Color(0.96, 0.62, 0.32))
			c.px(8, 2, Color(1.0, 0.86, 0.66))
			_rr(c, 5, 5, 6, 8, Color(0.95, 0.8, 0.42), 1)
			c.fill(6, 6, 1, 6, Color(1.0, 0.95, 0.72))
			c.fill(10, 6, 1, 6, Color(0.68, 0.5, 0.2))
			c.fill(5, 11, 6, 2, Color(0.62, 0.46, 0.2))
		"clock":
			c.disc(8.0, 8.0, 6.4, Color(0.86, 0.9, 0.95))
			c.disc(8.0, 8.0, 5.2, Color(0.97, 0.98, 1.0))
			c.px(8, 3, INK)
			c.px(8, 12, INK)
			c.px(3, 8, INK)
			c.px(12, 8, INK)
			c.line(8, 8, 8, 4, INK, 2)
			c.line(8, 8, 11, 9, R, 1)
			c.fill(7, 7, 2, 2, INK)
			c.px(5, 4, W)
		"plus":
			c.fill(6, 2, 4, 12, G)
			c.fill(2, 6, 12, 4, G)
			c.fill(6, 3, 2, 2, Color(0.84, 1.0, 0.84))
			c.fill(3, 6, 2, 2, Color(0.84, 1.0, 0.84))
			c.fill(6, 12, 4, 2, Color(0.24, 0.56, 0.28))
			c.fill(12, 6, 2, 4, Color(0.24, 0.56, 0.28))
		"minus":
			c.fill(2, 6, 12, 4, R)
			c.fill(3, 6, 10, 2, Color(1.0, 0.68, 0.62))
			c.fill(2, 9, 12, 1, Color(0.72, 0.22, 0.22))
		"up":
			c.poly(PackedVector2Array([Vector2(8, 1), Vector2(14, 8), Vector2(10, 8), Vector2(10, 14), Vector2(6, 14), Vector2(6, 8), Vector2(2, 8)]), W)
			c.line(8, 3, 4, 7, Color(1.0, 1.0, 1.0), 1)
			c.poly(PackedVector2Array([Vector2(6, 13), Vector2(10, 13), Vector2(10, 14), Vector2(6, 14)]), GR)
		"down":
			c.poly(PackedVector2Array([Vector2(8, 14), Vector2(2, 7), Vector2(6, 7), Vector2(6, 1), Vector2(10, 1), Vector2(10, 7), Vector2(14, 7)]), W)
			c.line(6, 2, 10, 2, Color(1.0, 1.0, 1.0), 1)
			c.poly(PackedVector2Array([Vector2(6, 1), Vector2(10, 1), Vector2(10, 2), Vector2(6, 2)]), GR)
		"left":
			c.poly(PackedVector2Array([Vector2(1, 8), Vector2(8, 2), Vector2(8, 6), Vector2(14, 6), Vector2(14, 10), Vector2(8, 10), Vector2(8, 14)]), W)
			c.line(3, 8, 7, 4, Color(1.0, 1.0, 1.0), 1)
			c.poly(PackedVector2Array([Vector2(13, 6), Vector2(14, 6), Vector2(14, 10), Vector2(13, 10)]), GR)
		"right":
			c.poly(PackedVector2Array([Vector2(14, 8), Vector2(7, 14), Vector2(7, 10), Vector2(1, 10), Vector2(1, 6), Vector2(7, 6), Vector2(7, 2)]), W)
			c.line(13, 8, 9, 4, Color(1.0, 1.0, 1.0), 1)
			c.poly(PackedVector2Array([Vector2(2, 6), Vector2(1, 6), Vector2(1, 10), Vector2(2, 10)]), GR)
		"save":
			_rr(c, 2, 2, 12, 12, Color(0.42, 0.62, 0.95), 2)
			c.fill(3, 3, 10, 1, Color(0.74, 0.86, 1.0))
			c.fill(5, 2, 6, 4, Color(0.86, 0.9, 0.95))
			c.fill(8, 3, 2, 3, Color(0.3, 0.36, 0.48))
			c.fill(4, 8, 8, 5, Color(0.93, 0.95, 0.98))
			c.fill(5, 9, 6, 1, Color(0.56, 0.62, 0.72))
			c.fill(5, 11, 6, 1, Color(0.56, 0.62, 0.72))
			c.fill(4, 12, 8, 1, Color(0.3, 0.36, 0.48))
		"load":
			c.poly(PackedVector2Array([Vector2(2, 4), Vector2(2, 2), Vector2(6, 2), Vector2(7, 4), Vector2(14, 4), Vector2(14, 12), Vector2(2, 12)]), Color(0.86, 0.68, 0.24))
			c.poly(PackedVector2Array([Vector2(1, 6), Vector2(14, 6), Vector2(13, 14), Vector2(1, 14)]), Color(1.0, 0.84, 0.36))
			c.line(2, 7, 13, 7, Color(1.0, 0.96, 0.68), 1)
			c.fill(2, 13, 11, 1, Color(0.72, 0.52, 0.14))
			c.fill(4, 9, 5, 1, Color(0.86, 0.68, 0.24))
		"undo":
			PartPainter.arc(c, 9.0, 9.0, 6.0, 3.8, 180, 350, C)
			c.fill(12, 8, 2, 4, C)
			c.poly(PackedVector2Array([Vector2(1, 9), Vector2(6, 5), Vector2(6, 13)]), C)
			c.px(4, 8, Color(0.82, 0.98, 1.0))
			c.px(9, 4, Color(0.82, 0.98, 1.0))
		"mirror":
			c.poly(PackedVector2Array([Vector2(1, 3), Vector2(6, 8), Vector2(1, 13)]), C)
			c.poly(PackedVector2Array([Vector2(14, 3), Vector2(9, 8), Vector2(14, 13)]), C)
			c.line(2, 4, 2, 11, Color(0.82, 0.98, 1.0), 1)
			c.line(13, 4, 13, 11, Color(0.82, 0.98, 1.0), 1)
			for py in [2, 5, 8, 11, 14]:
				c.px(7, py, W)
				c.px(8, py, W)
		"paint":
			c.disc(8.0, 8.0, 6.2, Color(0.94, 0.9, 0.82))
			_erase_disc(c, 11.4, 9.8, 2.1)
			PartPainter.arc(c, 8.0, 8.0, 6.2, 4.6, 190, 260, W)
			c.disc(5.2, 6.2, 1.6, R)
			c.disc(8.2, 4.4, 1.6, G)
			c.disc(4.2, 9.6, 1.6, BL)
			c.disc(7.4, 11.2, 1.6, Y)
			c.px(5, 5, Color(1.0, 0.8, 0.76))
			c.px(8, 3, Color(0.84, 1.0, 0.84))
		"trash":
			c.fill(2, 4, 12, 2, GR)
			c.fill(3, 4, 10, 1, Color(0.86, 0.9, 0.95))
			c.fill(6, 2, 4, 2, GR)
			c.fill(6, 2, 4, 1, W)
			c.poly(PackedVector2Array([Vector2(4, 6), Vector2(12, 6), Vector2(11, 14), Vector2(5, 14)]), Color(0.68, 0.74, 0.84))
			c.line(4, 7, 5, 13, Color(0.9, 0.93, 0.97), 1)
			c.fill(7, 8, 1, 5, Color(0.36, 0.42, 0.52))
			c.fill(9, 8, 1, 5, Color(0.36, 0.42, 0.52))
			c.fill(11, 7, 1, 6, Color(0.4, 0.46, 0.57))
		"play":
			c.poly(PackedVector2Array([Vector2(4, 2), Vector2(13, 8), Vector2(4, 14)]), G)
			c.line(5, 4, 11, 8, Color(0.84, 1.0, 0.84), 1)
			c.poly(PackedVector2Array([Vector2(4, 12), Vector2(10, 8), Vector2(4, 14)]), Color(0.26, 0.6, 0.3))
		"pause":
			c.fill(3, 2, 4, 12, W)
			c.fill(9, 2, 4, 12, W)
			c.fill(3, 2, 1, 12, Color(1.0, 1.0, 1.0))
			c.fill(4, 12, 3, 2, GR)
			c.fill(9, 2, 1, 12, Color(1.0, 1.0, 1.0))
			c.fill(10, 12, 3, 2, GR)
		# ---------------------------------------------------------- on-foot / boarding icons
		"gun_pistol":
			# compact sidearm pointing right
			_rr(c, 4, 4, 10, 5, Color(0.56, 0.62, 0.72), 1)
			c.fill(5, 4, 8, 1, Color(0.86, 0.9, 0.97))
			c.fill(5, 8, 8, 1, Color(0.34, 0.38, 0.47))
			c.fill(12, 5, 2, 3, Color(0.32, 0.36, 0.45))
			c.px(13, 6, INK)
			c.px(13, 7, INK)
			c.poly(PackedVector2Array([Vector2(5, 9), Vector2(9, 9), Vector2(7, 14), Vector2(3, 14)]), Color(0.38, 0.31, 0.26))
			c.line(5, 10, 4, 13, Color(0.58, 0.48, 0.38), 1)
			c.fill(9, 9, 2, 2, INK)
			c.px(6, 3, C)
			c.px(12, 3, C)
		"gun_smg":
			# stubby SMG with a long magazine
			_rr(c, 1, 5, 4, 3, Color(0.34, 0.38, 0.47), 1)
			_rr(c, 4, 4, 9, 5, Color(0.5, 0.56, 0.66), 1)
			c.fill(5, 4, 7, 1, Color(0.82, 0.88, 0.95))
			c.fill(5, 8, 7, 1, Color(0.32, 0.36, 0.45))
			c.fill(13, 5, 2, 2, Color(0.36, 0.4, 0.49))
			c.px(14, 5, Color(0.86, 0.9, 0.96))
			c.fill(8, 9, 3, 5, Color(0.28, 0.32, 0.4))
			c.fill(8, 9, 1, 5, Color(0.48, 0.53, 0.62))
			c.px(10, 13, O)
			c.fill(11, 9, 2, 2, Color(0.36, 0.3, 0.26))
			c.px(5, 6, O)
			c.px(11, 5, C)
		"gun_shotgun":
			# pump shotgun: long barrel, wooden stock and fore-end
			c.fill(4, 6, 11, 2, Color(0.46, 0.51, 0.6))
			c.fill(4, 6, 11, 1, Color(0.8, 0.85, 0.93))
			c.px(14, 6, Color(0.22, 0.25, 0.31))
			c.px(14, 7, Color(0.22, 0.25, 0.31))
			c.poly(PackedVector2Array([Vector2(2, 8), Vector2(6, 7), Vector2(6, 10), Vector2(3, 13), Vector2(1, 12)]), Color(0.62, 0.42, 0.24))
			c.line(3, 9, 5, 8, Color(0.86, 0.64, 0.4), 1)
			_rr(c, 7, 8, 5, 3, Color(0.72, 0.5, 0.3), 1)
			c.fill(8, 8, 3, 1, Color(0.9, 0.68, 0.44))
			c.px(8, 10, O)
		"gun_rifle":
			# long rifle with a cyan scope
			c.fill(1, 7, 4, 3, Color(0.24, 0.27, 0.33))
			c.fill(2, 7, 2, 1, Color(0.46, 0.51, 0.6))
			_rr(c, 5, 6, 8, 3, Color(0.4, 0.46, 0.44), 1)
			c.fill(6, 6, 6, 1, Color(0.64, 0.72, 0.64))
			c.fill(12, 7, 3, 1, Color(0.5, 0.56, 0.64))
			c.px(14, 7, Color(0.84, 0.9, 0.97))
			_rr(c, 5, 3, 7, 3, Color(0.26, 0.3, 0.38), 1)
			c.fill(6, 3, 4, 1, Color(0.46, 0.52, 0.62))
			c.px(10, 4, C)
			c.px(9, 4, Color(0.72, 0.96, 1.0))
			c.fill(8, 9, 2, 3, Color(0.26, 0.3, 0.38))
			c.px(8, 11, O)
			c.fill(5, 9, 2, 2, Color(0.3, 0.33, 0.4))
		"multitool":
			# crossed screwdriver (orange handle) and wrench
			c.line(4, 4, 11, 11, Color(0.7, 0.77, 0.86), 2)
			c.line(4, 4, 11, 11, Color(0.94, 0.97, 1.0), 1)
			_rr(c, 2, 2, 4, 4, O, 1)
			c.px(3, 3, Y)
			c.px(12, 12, Color(0.92, 0.96, 1.0))
			c.line(2, 13, 9, 6, Color(0.56, 0.63, 0.74), 2)
			c.line(2, 13, 9, 6, Color(0.84, 0.89, 0.96), 1)
			c.disc(11.2, 4.4, 2.9, Color(0.6, 0.67, 0.77))
			_erase_disc(c, 11.2, 4.4, 1.3)
			for p: Vector2i in [Vector2i(13, 2), Vector2i(14, 2), Vector2i(13, 3), Vector2i(14, 3), Vector2i(14, 4)]:
				c.erase_px(p.x, p.y)
			c.px(10, 3, W)
			c.px(1, 14, Color(0.4, 0.3, 0.24))
			c.px(2, 14, Color(0.4, 0.3, 0.24))
		"eye":
			# watchful eye: pale sclera, cyan iris, dark pupil
			c.poly(PackedVector2Array([Vector2(2, 8), Vector2(4.5, 4.8), Vector2(8, 3.2), Vector2(11.5, 4.8), Vector2(14, 8), Vector2(11.5, 11.2), Vector2(8, 12.8), Vector2(4.5, 11.2)]), Color(0.84, 0.93, 1.0))
			c.poly(PackedVector2Array([Vector2(3, 8), Vector2(5, 5.6), Vector2(8, 4.4), Vector2(8, 11.6), Vector2(5, 10.4)]), Color(0.96, 0.99, 1.0))
			PartPainter.arc(c, 8.0, 10.6, 6.4, 5.2, 205, 335, Color(0.42, 0.58, 0.8))
			c.disc(8.2, 8.0, 4.0, Color(0.14, 0.56, 0.74))
			c.disc(8.2, 8.0, 3.1, Color(0.3, 0.84, 0.96))
			c.disc(8.2, 8.0, 1.6, INK)
			c.px(6, 6, W)
			c.px(7, 5, Color(0.94, 1.0, 1.0))
			c.px(10, 10, Color(0.16, 0.62, 0.78))
		"door":
			# amber bulkhead door with steel frame and handle
			_rr(c, 3, 1, 10, 14, Color(0.28, 0.33, 0.42), 1)
			c.fill(4, 1, 8, 1, Color(0.58, 0.64, 0.74))
			c.fill(4, 2, 8, 12, Color(0.76, 0.6, 0.28))
			c.fill(4, 2, 8, 1, Color(0.96, 0.82, 0.48))
			c.fill(4, 2, 1, 12, Color(0.88, 0.74, 0.4))
			c.fill(4, 13, 8, 1, Color(0.5, 0.38, 0.16))
			c.fill(11, 3, 1, 11, Color(0.54, 0.42, 0.18))
			c.fill(6, 4, 4, 3, Color(0.6, 0.46, 0.2))
			c.fill(6, 4, 4, 1, Color(0.7, 0.56, 0.28))
			c.px(9, 9, Y)
			c.px(9, 10, Color(1.0, 0.94, 0.66))
			c.fill(6, 11, 4, 1, Color(0.56, 0.44, 0.2))
		"hack":
			# terminal screen with a lightning bolt
			_rr(c, 2, 2, 12, 9, Color(0.3, 0.36, 0.46), 1)
			c.fill(3, 2, 10, 1, Color(0.62, 0.7, 0.82))
			c.fill(4, 4, 8, 5, Color(0.07, 0.2, 0.24))
			c.fill(4, 4, 8, 1, Color(0.12, 0.34, 0.38))
			c.fill(7, 11, 2, 3, Color(0.36, 0.42, 0.52))
			c.fill(5, 14, 6, 1, Color(0.3, 0.36, 0.46))
			c.px(5, 5, G)
			c.px(6, 5, G)
			c.px(5, 6, Color(0.3, 0.7, 0.4))
			c.px(9, 7, G)
			c.px(10, 7, G)
			c.px(10, 8, G)
			c.poly(PackedVector2Array([Vector2(8.6, 3.6), Vector2(5.6, 8.2), Vector2(7.6, 8.2), Vector2(6.8, 12.4), Vector2(10.6, 6.8), Vector2(8.6, 6.8)]), Y)
			c.px(7, 6, Color(1.0, 0.96, 0.7))
		"melee":
			# combat knife: steel blade, gold guard, dark handle
			c.poly(PackedVector2Array([Vector2(13.4, 1.6), Vector2(13.8, 3.1), Vector2(9, 9), Vector2(6.6, 9.2), Vector2(6, 7.5), Vector2(8, 4.6)]), Color(0.7, 0.77, 0.88))
			c.poly(PackedVector2Array([Vector2(13.1, 2.4), Vector2(13.3, 3.1), Vector2(8.6, 8.3), Vector2(7.4, 6.6)]), Color(0.95, 0.97, 1.0))
			c.line(11, 4, 8, 8, Color(0.48, 0.55, 0.67), 1)
			c.line(4, 8, 8, 12, Y, 2)
			c.px(4, 8, Color(1.0, 0.95, 0.66))
			c.line(5, 11, 2, 14, Color(0.62, 0.38, 0.22), 2)
			c.px(3, 13, Color(0.92, 0.64, 0.38))
			c.px(4, 12, Color(0.86, 0.56, 0.32))
		"sneak":
			# crouched hooded figure with glinting eyes and quiet motion arcs
			PartPainter.arc(c, 1.0, 9.0, 3.2, 1.6, -52, 52, Color(0.48, 0.76, 0.9))
			PartPainter.arc(c, 1.0, 6.0, 2.4, 0.8, -52, 52, Color(0.48, 0.76, 0.9))
			c.poly(PackedVector2Array([Vector2(4, 14), Vector2(5, 10), Vector2(7, 8), Vector2(11, 8), Vector2(13, 10), Vector2(13, 14)]), Color(0.22, 0.3, 0.44))
			c.fill(6, 9, 5, 1, Color(0.38, 0.5, 0.68))
			c.line(5, 13, 12, 13, Color(0.13, 0.19, 0.3), 1)
			c.px(11, 11, Color(0.44, 0.56, 0.74))
			c.disc(9.0, 5.8, 3.8, Color(0.26, 0.36, 0.52))
			PartPainter.arc(c, 9.0, 5.8, 3.8, 2.3, 190, 280, Color(0.52, 0.66, 0.86))
			c.disc(9.8, 6.2, 2.1, Color(0.07, 0.09, 0.15))
			c.px(9, 6, W)
			c.px(11, 6, W)
			c.px(9, 7, Color(0.5, 0.82, 0.94))
		"interact":
			# press / use: a downward pointer pressing a bright amber button
			_rr(c, 2, 10, 12, 4, Color(0.32, 0.38, 0.48), 1)
			c.fill(3, 10, 10, 1, Color(0.62, 0.7, 0.82))
			c.disc(8.0, 11.2, 2.9, Color(0.86, 0.6, 0.16))
			c.disc(8.0, 10.8, 2.0, Y)
			c.px(7, 10, Color(1.0, 0.96, 0.72))
			c.fill(7, 1, 2, 6, Color(0.9, 0.94, 0.98))
			c.fill(5, 6, 6, 2, Color(0.9, 0.94, 0.98))
			c.fill(6, 8, 4, 1, Color(0.9, 0.94, 0.98))
			c.fill(7, 2, 1, 4, W)
			c.px(5, 7, Color(0.64, 0.7, 0.8))
			c.px(10, 7, Color(0.64, 0.7, 0.8))
		_:
			c.disc(8.0, 8.0, 5.0, GR)
	return _ex(c)

static func _erase_disc(c: PixelCanvas, cx: float, cy: float, r: float) -> void:
	for yy in range(int(floor(cy - r)), int(ceil(cy + r)) + 1):
		for xx in range(int(floor(cx - r)), int(ceil(cx + r)) + 1):
			var dx: float = float(xx) - cx
			var dy: float = float(yy) - cy
			if dx * dx + dy * dy <= r * r:
				c.erase_px(xx, yy)

# ================================================================== app icon

## Original 128x128 app icon: a golden loom-ring gate over deep space, with the wright's ship
## and its engine plume weaving through glowing threads.
static func app_icon() -> Image:
	var c := PixelCanvas.new(64, 64)
	var gold := Color(0.96, 0.78, 0.34)
	# deep space gradient with a soft diagonal teal/violet nebula
	for y in 64:
		for x in 64:
			var ty: float = float(y) / 63.0
			var r: float = 0.055 + 0.045 * (1.0 - ty)
			var g: float = 0.07 + 0.05 * (1.0 - ty)
			var b: float = 0.17 + 0.09 * (1.0 - ty)
			var du: float = (float(x) * 0.8 + float(y) * 0.6) / 64.0
			var dv: float = (-float(x) * 0.6 + float(y) * 0.8) / 64.0
			var teal: float = exp(-pow((dv - 0.28) / 0.16, 2.0)) * exp(-pow((du - 0.45) / 0.42, 2.0))
			var violet: float = exp(-pow((dv - 0.72) / 0.2, 2.0)) * exp(-pow((du - 0.55) / 0.4, 2.0))
			r += teal * 0.04 + violet * 0.2
			g += teal * 0.3 + violet * 0.05
			b += teal * 0.34 + violet * 0.3
			c.px(x, y, Color(clampf(r, 0.0, 1.0), clampf(g, 0.0, 1.0), clampf(b, 0.0, 1.0)), 0.5)
	# stars
	var rng := RandomNumberGenerator.new()
	rng.seed = 60606
	for i in 44:
		var sx: int = rng.randi_range(2, 61)
		var sy: int = rng.randi_range(2, 61)
		var br: float = rng.randf_range(0.4, 0.95)
		var tint: float = rng.randf_range(-0.1, 0.1)
		c.px(sx, sy, Color(br * (1.0 + tint), br, br * (1.0 - tint)), 0.5)
	for sp: Vector2i in [Vector2i(11, 12), Vector2i(52, 9), Vector2i(50, 52), Vector2i(9, 47)]:
		c.px(sp.x, sp.y, Color(1.0, 1.0, 1.0), 0.5)
		for d: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			c.px(sp.x + d.x, sp.y + d.y, Color(0.65, 0.82, 0.95), 0.5)
	# loom threads woven through the ring (behind the ship)
	for tx in range(10, 55):
		var wave: float = sin(float(tx) * 0.42) * 1.2
		for k in 3:
			var ly: int = int(round(27.0 + float(k) * 5.0 + wave * (1.0 - float(k) * 0.5)))
			if (tx + k * 2) % 6 < 4:
				c.px(tx, ly, Color(0.35, 0.86, 0.8) if k == 1 else Color(0.95, 0.76, 0.36), 0.5)
	# golden loom ring
	c.ring(31.5, 31.5, 26.5, 26.5, 1.6, OUT, 0.4)
	c.ring(31.5, 31.5, 25.2, 25.2, 4.6, Color(0.5, 0.36, 0.12), 0.5)
	c.ring(31.5, 31.5, 24.2, 24.2, 3.4, gold, 0.5)
	c.ring(31.5, 31.5, 24.8, 24.8, 1.0, Color(1.0, 0.92, 0.62), 0.5)
	PartPainter.arc(c, 31.5, 31.5, 23.4, 21.8, 190, 270, Color(1.0, 0.94, 0.7), 0.5)
	PartPainter.arc(c, 31.5, 31.5, 23.4, 21.4, 10, 86, Color(0.7, 0.5, 0.16), 0.5)
	# ring clasps at the cardinals (teal jewels)
	for p: Vector2 in [Vector2(31.5, 7.0), Vector2(31.5, 56.0), Vector2(7.0, 31.5), Vector2(56.0, 31.5)]:
		c.disc(p.x, p.y, 2.6, OUT, 0.4)
		c.disc(p.x, p.y, 1.8, Color(0.3, 0.82, 0.76), 0.5)
		c.px(int(p.x) - 1, int(p.y) - 1, Color(0.78, 1.0, 0.95), 0.5)
	# engine plume
	for i in 10:
		var px_: int = 22 - i
		var half: int = maxi(1, 4 - i / 3)
		c.fill(px_, 31 - half + 1, 1, half * 2 - 1, Color(1.0, 0.5, 0.16), 0.5)
		c.fill(px_, 31 - half + 2 + i / 4, 1, maxi(1, half * 2 - 3 - i / 3), Color(1.0, 0.86, 0.42), 0.5)
		if i < 3:
			c.px(px_, 31, Color(1.0, 0.98, 0.84), 0.5)
	# ship (dark outline, light hull, teal paint stripe, glass canopy)
	c.poly(PackedVector2Array([Vector2(19, 24), Vector2(25, 24), Vector2(20, 29)]), OUT, 0.4)
	c.poly(PackedVector2Array([Vector2(19, 39), Vector2(25, 39), Vector2(20, 34)]), OUT, 0.4)
	c.poly(PackedVector2Array([Vector2(20, 25), Vector2(25, 25), Vector2(21, 29)]), Color(0.42, 0.62, 0.92), 0.5)
	c.poly(PackedVector2Array([Vector2(20, 38), Vector2(25, 38), Vector2(21, 34)]), Color(0.42, 0.62, 0.92), 0.5)
	c.poly(PackedVector2Array([Vector2(17, 26), Vector2(49, 26), Vector2(55, 31.5), Vector2(49, 37), Vector2(17, 37)]), OUT, 0.4)
	c.poly(PackedVector2Array([Vector2(18, 28), Vector2(47, 28), Vector2(52, 31.5), Vector2(47, 35), Vector2(18, 35)]), Color(0.9, 0.93, 0.96), 0.5)
	c.fill(19, 28, 27, 1, Color(1.0, 1.0, 1.0), 0.5)
	c.fill(19, 34, 27, 1, Color(0.56, 0.62, 0.72), 0.5)
	c.fill(22, 30, 12, 3, Color(0.22, 0.72, 0.66), 0.5)
	c.fill(40, 30, 2, 3, Color(0.96, 0.78, 0.34), 0.5)
	# canopy
	c.disc(44.0, 31.5, 3.4, OUT, 0.4)
	c.disc(44.0, 31.5, 2.5, Color(0.42, 0.84, 0.94), 0.5)
	c.px(43, 30, Color(0.86, 0.98, 1.0), 0.5)
	c.px(44, 30, Color(0.86, 0.98, 1.0), 0.5)
	c.px(43, 31, Color(0.86, 0.98, 1.0), 0.5)
	# engine nozzle
	c.fill(15, 28, 3, 7, OUT, 0.4)
	c.fill(16, 29, 1, 5, Color(0.92, 0.47, 0.17), 0.5)
	c.fill(17, 30, 1, 3, Color(1.0, 0.8, 0.42), 0.5)
	# scale 64x64 -> 128x128 (nearest, chunky pixels)
	var out := PackedByteArray()
	out.resize(128 * 128 * 4)
	for y in 128:
		var sy: int = y / 2
		for x in 128:
			var sx: int = x / 2
			var si: int = (sy * 64 + sx) * 4
			var di: int = (y * 128 + x) * 4
			out[di] = c.albedo[si]
			out[di + 1] = c.albedo[si + 1]
			out[di + 2] = c.albedo[si + 2]
			out[di + 3] = 255
	return Image.create_from_data(128, 128, false, Image.FORMAT_RGBA8, out)
