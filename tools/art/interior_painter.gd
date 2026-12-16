class_name InteriorPainter
extends RefCounted
## Procedural 8x8 interior tiles (floors, walls, machines, doors, hatches, docks, props) drawn
## from above on a PixelCanvas: albedo + height field + emissive. Every tile is fully opaque
## (wall_glass uses a translucent pane over an opaque frame) so it can be drawn over any
## background by the interior renderer. Vertical door / hatch / dock variants are the horizontal
## tiles rotated 90 degrees clockwise.

const S := 8

# --- shared interior palette ---
const OUTLINE := Color(0.047, 0.063, 0.098)
const D_OUT := Color(0.07, 0.09, 0.13)
const D_FRAME := Color(0.52, 0.58, 0.68)
const D_FRAME_HI := Color(0.78, 0.84, 0.92)
const D_FRAME_DK := Color(0.3, 0.35, 0.44)
const D_PANEL := Color(0.36, 0.41, 0.52)
const D_PANEL_HI := Color(0.56, 0.62, 0.74)
const D_PANEL_DK := Color(0.2, 0.24, 0.32)
const D_FLOOR := Color(0.36, 0.4, 0.47)
const D_FLOOR_HI := Color(0.52, 0.57, 0.65)
const D_FLOOR_DK := Color(0.26, 0.29, 0.35)
const AMBER := Color(1.0, 0.84, 0.26)
const AMBER_DIM := Color(0.94, 0.64, 0.14)
const AMBER_GLOW := Color(1.0, 0.78, 0.22)
const RED := Color(1.0, 0.2, 0.24)
const RED_DIM := Color(0.86, 0.12, 0.16)
const RED_GLOW := Color(1.0, 0.16, 0.2)
const GREEN := Color(0.5, 1.0, 0.55)
const GREEN_DIM := Color(0.28, 0.85, 0.4)
const GREEN_GLOW := Color(0.3, 0.95, 0.42)
const HAZARD_Y := Color(0.96, 0.79, 0.25)
const HAZARD_D := Color(0.13, 0.14, 0.17)
const HAZARD_G := Color(0.92, 0.66, 0.16)
const CYAN := Color(0.42, 0.9, 0.97)
const CYAN_HI := Color(0.84, 0.98, 1.0)
const CYAN_DIM := Color(0.2, 0.64, 0.82)
const CYAN_GLOW := Color(0.3, 0.86, 0.98)

const FLOOR_KEYS: Array[String] = [
	"floor_metal", "floor_cockpit", "floor_engine", "floor_reactor", "floor_cargo",
	"floor_quarters", "floor_medbay", "floor_hangar", "floor_airlock", "floor_lab",
	"floor_station", "floor_factory", "floor_dronebay", "floor_brig", "floor_market",
]
const WALL_KEYS: Array[String] = ["wall_metal", "wall_reinforced", "wall_glass"]
const MACHINE_KEYS: Array[String] = ["machine_0", "machine_1", "machine_2", "machine_3"]
const DOOR_BASE_KEYS: Array[String] = [
	"door_closed", "door_open", "door_locked",
	"hatch_closed", "hatch_open",
	"dock_closed", "dock_open",
]
const PROP_KEYS: Array[String] = [
	"prop_helm", "prop_terminal", "prop_core", "prop_bunk", "prop_crate", "prop_medbed",
	"prop_bench", "prop_counter", "prop_stall", "prop_turret", "prop_locker",
]
const UNKNOWN_KEY := "tile_unknown"

## Every interior key in atlas order (doors are listed _h then _v).
static func all_keys() -> Array[String]:
	var out: Array[String] = []
	out.append_array(FLOOR_KEYS)
	out.append_array(WALL_KEYS)
	out.append_array(MACHINE_KEYS)
	for dk: String in DOOR_BASE_KEYS:
		out.append(dk + "_h")
		out.append(dk + "_v")
	out.append_array(PROP_KEYS)
	out.append(UNKNOWN_KEY)
	return out

# ================================================================== helpers

static func _dk(col: Color, t: float) -> Color:
	return ArtStyle.darken(col, t)

static func _lt(col: Color, t: float) -> Color:
	return ArtStyle.lighten(col, t)

static func _b(v: float) -> int:
	if v <= 0.0:
		return 0
	if v >= 1.0:
		return 255
	return int(round(v * 255.0))

## Opaque pixel with an explicit alpha (PixelCanvas.px always writes alpha 255).
static func _pxa(c: PixelCanvas, x: int, y: int, col: Color, a: float, hgt: float) -> void:
	if x < 0 or y < 0 or x >= c.w or y >= c.h:
		return
	var i: int = (y * c.w + x) * 4
	c.albedo[i] = _b(col.r)
	c.albedo[i + 1] = _b(col.g)
	c.albedo[i + 2] = _b(col.b)
	c.albedo[i + 3] = _b(a)
	c.height[y * c.w + x] = hgt

# ================================================================== entry point

## Paints one interior tile. `base` is the tile colour from data/tiles.json (used by floors and
## walls; other keys have fixed palettes).
static func paint(key: String, base: Color = Color(0.32, 0.35, 0.42)) -> PixelCanvas:
	var c := PixelCanvas.new(S, S)
	var is_vertical: bool = key.ends_with("_v")
	var door_key: String = key.trim_suffix("_h").trim_suffix("_v")
	if (key.ends_with("_h") or is_vertical) and DOOR_BASE_KEYS.has(door_key):
		_door(c, door_key)
		if is_vertical:
			return c.rotated_cw()
		return c
	if FLOOR_KEYS.has(key):
		_floor(c, key, base)
	elif key == "wall_metal" or key == "wall_reinforced" or key == "wall_glass":
		_wall(c, key, base)
	elif MACHINE_KEYS.has(key):
		_machine(c, key)
	elif PROP_KEYS.has(key):
		_prop(c, key)
	else:
		_unknown(c)
	return c

# ================================================================== floors

static func _floor(c: PixelCanvas, key: String, base: Color) -> void:
	var b: Color = _dk(base, 0.16)
	match key:
		"floor_medbay":
			b = _dk(base, 0.12)
		"floor_brig":
			b = _dk(base, 0.2)
		"floor_airlock":
			b = _dk(base, 0.26)
		"floor_market":
			b = _dk(base, 0.14)
	var seam: Color = _dk(b, 0.24)
	var hi: Color = _lt(b, 0.1)
	var mid: Color = _lt(b, 0.05)
	var lo: Color = _dk(b, 0.1)
	c.fill(0, 0, S, S, b, 0.5)
	match key:
		"floor_metal":
			# 8px deck plate: lit top/left lip, dark bottom/right seam, 4 corner rivets.
			c.fill(7, 0, 1, S, seam, 0.5)
			c.fill(0, 7, S, 1, seam, 0.5)
			c.fill(1, 0, 6, 1, hi, 0.5)
			c.fill(0, 1, 1, 6, hi, 0.5)
			for p: Vector2i in [Vector2i(2, 2), Vector2i(5, 2), Vector2i(2, 5), Vector2i(5, 5)]:
				c.px(p.x, p.y, mid, 0.5)
		"floor_cockpit":
			# Forward chevrons on a dark blue deck.
			c.fill(7, 0, 1, S, seam, 0.5)
			c.fill(0, 7, S, 1, seam, 0.5)
			for p: Vector2i in [Vector2i(4, 2), Vector2i(5, 3), Vector2i(5, 4), Vector2i(4, 5)]:
				c.px(p.x, p.y, _lt(b, 0.16), 0.5)
			for p: Vector2i in [Vector2i(2, 2), Vector2i(3, 3), Vector2i(3, 4), Vector2i(2, 5)]:
				c.px(p.x, p.y, mid, 0.5)
		"floor_engine":
			# Two recessed vent slats.
			for x in range(1, 7):
				c.px(x, 1, mid, 0.5)
				c.px(x, 2, seam, 0.5)
				c.px(x, 4, mid, 0.5)
				c.px(x, 5, seam, 0.5)
			c.px(0, 1, mid, 0.5)
			c.px(0, 4, mid, 0.5)
		"floor_reactor":
			# Round access port: warm ring with a slightly brighter core.
			for y in S:
				for x in S:
					var dx: float = float(x) - 3.5
					var dy: float = float(y) - 3.5
					var d: float = sqrt(dx * dx + dy * dy)
					if d <= 1.5:
						c.px(x, y, _lt(b, 0.16), 0.5)
					elif d <= 2.35:
						c.px(x, y, lo, 0.5)
					elif d <= 3.3:
						c.px(x, y, _lt(b, 0.09), 0.5)
		"floor_cargo":
			# 4px bolted sub-plates.
			c.fill(3, 0, 1, S, seam, 0.5)
			c.fill(7, 0, 1, S, seam, 0.5)
			c.fill(0, 3, S, 1, seam, 0.5)
			c.fill(0, 7, S, 1, seam, 0.5)
			for p: Vector2i in [Vector2i(0, 0), Vector2i(4, 0), Vector2i(0, 4), Vector2i(4, 4)]:
				c.px(p.x, p.y, hi, 0.5)
			for p: Vector2i in [Vector2i(1, 1), Vector2i(5, 1), Vector2i(1, 5), Vector2i(5, 5)]:
				c.px(p.x, p.y, mid, 0.5)
		"floor_quarters":
			# Soft woven carpet: 2x2 blocks alternate two close tones.
			for y in S:
				for x in S:
					if (((x >> 1) + (y >> 1)) & 1) == 0:
						c.px(x, y, _lt(b, 0.06), 0.5)
					else:
						c.px(x, y, lo, 0.5)
		"floor_medbay":
			# Bright 4px clinical tiles with soft grout.
			c.fill(3, 0, 1, S, seam, 0.5)
			c.fill(7, 0, 1, S, seam, 0.5)
			c.fill(0, 3, S, 1, seam, 0.5)
			c.fill(0, 7, S, 1, seam, 0.5)
			for p: Vector2i in [Vector2i(0, 0), Vector2i(4, 0), Vector2i(0, 4), Vector2i(4, 4)]:
				c.px(p.x, p.y, _lt(b, 0.1), 0.5)
			c.px(1, 1, _lt(ArtStyle.mixc(b, Color(0.35, 0.85, 0.82), 0.5), 0.2), 0.5)
			c.px(5, 5, _lt(ArtStyle.mixc(b, Color(0.35, 0.85, 0.82), 0.5), 0.2), 0.5)
		"floor_hangar":
			# Continuous diagonal anti-slip grooves.
			for y in S:
				for x in S:
					var m: int = (x + y) & 3
					if m == 0:
						c.px(x, y, _dk(b, 0.18), 0.5)
					elif m == 2:
						c.px(x, y, _lt(b, 0.05), 0.5)
		"floor_airlock":
			# Muted hazard diagonals.
			for y in S:
				for x in S:
					if ((x + y) & 3) < 2:
						c.px(x, y, _lt(b, 0.13), 0.5)
					else:
						c.px(x, y, lo, 0.5)
		"floor_lab":
			# 4px lab tiles with mint corner markers.
			c.fill(3, 0, 1, S, seam, 0.5)
			c.fill(7, 0, 1, S, seam, 0.5)
			c.fill(0, 3, S, 1, seam, 0.5)
			c.fill(0, 7, S, 1, seam, 0.5)
			for p: Vector2i in [Vector2i(0, 0), Vector2i(4, 4)]:
				c.px(p.x, p.y, hi, 0.5)
			for p: Vector2i in [Vector2i(1, 1), Vector2i(5, 5), Vector2i(4, 0), Vector2i(0, 4)]:
				c.px(p.x, p.y, _lt(ArtStyle.mixc(b, Color(0.4, 0.9, 0.78), 0.6), 0.25), 0.5)
		"floor_station":
			# Polished large plates with a soft inlay diamond.
			c.fill(0, 0, S, 1, hi, 0.5)
			c.fill(0, 0, 1, S, hi, 0.5)
			c.fill(0, 7, S, 1, seam, 0.5)
			c.fill(7, 0, 1, S, seam, 0.5)
			c.fill(3, 3, 2, 2, mid, 0.5)
			c.px(3, 3, hi, 0.5)
		"floor_factory":
			# Continuous diamond tread plate.
			for y in S:
				for x in S:
					if (y & 1) == 0:
						if x == 1 or x == 5:
							c.px(x, y, _lt(b, 0.13), 0.5)
					else:
						if x == 3 or x == 7:
							c.px(x, y, _lt(b, 0.13), 0.5)
		"floor_dronebay":
			# Circular drone landing ring.
			for y in S:
				for x in S:
					var dx: float = float(x) - 3.5
					var dy: float = float(y) - 3.5
					var d: float = sqrt(dx * dx + dy * dy)
					if d >= 2.6 and d <= 3.35:
						c.px(x, y, _lt(b, 0.13), 0.5)
					elif d <= 1.5:
						c.px(x, y, mid, 0.5)
		"floor_brig":
			# Heavy dark cell plate with a recessed centre.
			c.fill(1, 1, 6, 6, _lt(b, 0.06), 0.5)
			c.fill(3, 3, 2, 2, _dk(b, 0.2), 0.5)
			for p: Vector2i in [Vector2i(2, 2), Vector2i(5, 2), Vector2i(2, 5), Vector2i(5, 5)]:
				c.px(p.x, p.y, _dk(b, 0.14), 0.5)
		"floor_market":
			# Warm 4px checkerboard tiles.
			for y in S:
				for x in S:
					var blk: bool = (((x >> 2) + (y >> 2)) & 1) == 0
					if (x & 3) == 3 or (y & 3) == 3:
						c.px(x, y, _dk(b, 0.2), 0.5)
					elif blk:
						c.px(x, y, _lt(b, 0.07), 0.5)
					else:
						c.px(x, y, _dk(b, 0.06), 0.5)
			c.px(0, 0, hi, 0.5)

static func _unknown(c: PixelCanvas) -> void:
	c.fill(0, 0, S, S, Color(0.2, 0.2, 0.23), 0.5)
	for y in S:
		for x in S:
			if ((x + y) & 3) == 0:
				c.px(x, y, Color(0.27, 0.27, 0.31), 0.5)
	c.fill(0, 7, S, 1, Color(0.14, 0.14, 0.17), 0.5)
	c.fill(7, 0, 1, S, Color(0.14, 0.14, 0.17), 0.5)

# ================================================================== walls

static func _wall(c: PixelCanvas, key: String, base: Color) -> void:
	match key:
		"wall_metal":
			_wall_metal(c, base)
		"wall_reinforced":
			_wall_reinforced(c, base)
		"wall_glass":
			_wall_glass(c, base)

static func _wall_metal(c: PixelCanvas, base: Color) -> void:
	var top: Color = _lt(base, 0.3)
	var top_hi: Color = _lt(base, 0.46)
	var top_lo: Color = _dk(top, 0.2)
	var bevel_lt: Color = _dk(base, 0.38)
	var bevel_dk: Color = _dk(base, 0.56)
	# darkened outer bevel ring
	c.fill(0, 0, S, S, bevel_dk, 0.38)
	c.fill(1, 0, 6, 1, bevel_lt, 0.44)
	c.fill(0, 1, 1, 6, bevel_lt, 0.44)
	c.fill(1, 7, 6, 1, bevel_dk, 0.34)
	c.fill(7, 1, 1, 6, bevel_dk, 0.34)
	c.px(0, 0, _dk(base, 0.42), 0.42)
	c.px(7, 0, _dk(base, 0.48), 0.4)
	c.px(0, 7, _dk(base, 0.48), 0.4)
	# bright raised top face
	c.fill(1, 1, 6, 6, top, 0.8)
	c.fill(2, 1, 4, 1, top_hi, 0.84)
	c.fill(1, 2, 1, 4, _lt(top, 0.07), 0.82)
	c.fill(2, 6, 5, 1, top_lo, 0.72)
	c.fill(6, 2, 1, 5, top_lo, 0.72)
	# rivets
	c.px(1, 1, top_hi, 0.9)
	c.px(6, 1, top_hi, 0.9)
	c.px(1, 6, _lt(top, 0.2), 0.86)
	c.px(6, 6, _dk(top, 0.1), 0.8)
	# inner panel seam
	c.fill(3, 3, 2, 2, _lt(top, 0.06), 0.84)

static func _wall_reinforced(c: PixelCanvas, base: Color) -> void:
	var face: Color = _dk(base, 0.04)
	var rib: Color = _lt(base, 0.34)
	var rib_hi: Color = _lt(base, 0.52)
	var rib_lo: Color = _dk(base, 0.2)
	var bevel_lt: Color = _dk(base, 0.3)
	var bevel_dk: Color = _dk(base, 0.56)
	c.fill(0, 0, S, S, bevel_dk, 0.38)
	c.fill(1, 0, 6, 1, bevel_lt, 0.44)
	c.fill(0, 1, 1, 6, bevel_lt, 0.44)
	c.fill(1, 7, 6, 1, bevel_dk, 0.34)
	c.fill(7, 1, 1, 6, bevel_dk, 0.34)
	c.fill(1, 1, 6, 6, face, 0.72)
	# cross rib dividing the face into four plates
	c.fill(3, 1, 2, 6, rib, 0.86)
	c.fill(1, 3, 6, 2, rib, 0.86)
	# top-left highlight of the rib, bottom-right shadow of the rib
	c.fill(3, 1, 1, 2, rib_hi, 0.9)
	c.fill(1, 3, 2, 1, rib_hi, 0.9)
	c.fill(4, 5, 1, 2, rib_lo, 0.8)
	c.fill(5, 4, 2, 1, rib_lo, 0.8)
	# central boss + corner bolts
	c.fill(3, 3, 2, 2, rib_hi, 0.94)
	c.px(4, 4, rib_lo, 0.9)
	for p: Vector2i in [Vector2i(1, 1), Vector2i(6, 1), Vector2i(1, 6), Vector2i(6, 6)]:
		c.px(p.x, p.y, rib_hi, 0.9)

static func _wall_glass(c: PixelCanvas, base: Color) -> void:
	var frame_hi: Color = Color(0.42, 0.58, 0.68)
	var frame: Color = Color(0.3, 0.44, 0.55)
	var frame_dk: Color = Color(0.15, 0.25, 0.33)
	var frame_dp: Color = Color(0.09, 0.16, 0.22)
	var pane: Color = ArtStyle.mixc(base, Color(0.3, 0.78, 0.95), 0.45)
	c.fill(0, 0, S, S, frame_dp, 0.84)
	# frame: bright top/left, shaded bottom/right
	c.fill(1, 0, 6, 1, frame_hi, 0.86)
	c.fill(0, 1, 1, 6, _lt(frame, 0.12), 0.84)
	c.fill(1, 7, 6, 1, frame_dk, 0.82)
	c.fill(7, 1, 1, 6, _lt(frame_dk, 0.1), 0.82)
	c.px(0, 0, _lt(frame_hi, 0.1), 0.88)
	c.px(7, 0, frame, 0.84)
	c.px(0, 7, frame, 0.84)
	c.px(7, 7, frame_dp, 0.8)
	# translucent cyan pane with a glint and a darker lower-right corner
	for y in range(1, 7):
		for x in range(1, 7):
			var col: Color = pane
			var a: float = 0.8
			if (x + y) >= 10:
				col = ArtStyle.mixc(pane, Color(0.12, 0.42, 0.62), 0.5)
			if (x == 4 and y == 3) or (x == 5 and y == 2):
				col = Color(0.86, 0.98, 1.0)
				a = 0.9
			elif (x == 3 and y == 4) or (x == 2 and y == 5):
				col = _lt(pane, 0.22)
				a = 0.86
			_pxa(c, x, y, col, a, 0.5)

# ================================================================== machines

static func _machine(c: PixelCanvas, key: String) -> void:
	match key:
		"machine_0":
			_machine_pipes(c)
		"machine_1":
			_machine_vent(c)
		"machine_2":
			_machine_coils(c)
		_:
			_machine_block(c)

static func _machine_pipes(c: PixelCanvas) -> void:
	c.fill(0, 0, S, S, Color(0.095, 0.115, 0.155), 0.38)
	# upper pipe (cool steel) and lower pipe (darker steel)
	for x in S:
		c.px(x, 1, Color(0.64, 0.7, 0.79), 0.84)
		c.px(x, 2, Color(0.34, 0.39, 0.47), 0.78)
		c.px(x, 5, Color(0.5, 0.56, 0.65), 0.8)
		c.px(x, 6, Color(0.27, 0.31, 0.39), 0.74)
	# thin copper conduit in the gap
	for x in S:
		c.px(x, 4, Color(0.44, 0.28, 0.16), 0.56)
	c.px(3, 4, Color(0.7, 0.46, 0.24), 0.6)
	c.px(4, 4, Color(0.7, 0.46, 0.24), 0.6)
	# clamp bands
	for x: int in [2, 5]:
		c.px(x, 1, Color(0.2, 0.24, 0.3), 0.92)
		c.px(x, 2, Color(0.14, 0.17, 0.22), 0.9)
		c.px(x, 4, Color(0.14, 0.17, 0.22), 0.78)
		c.px(x, 5, Color(0.2, 0.24, 0.3), 0.92)
		c.px(x, 6, Color(0.13, 0.16, 0.21), 0.88)
	# rivets along the top and bottom rails
	for x: int in [0, 3, 6, 7]:
		c.px(x, 0, Color(0.3, 0.34, 0.42), 0.66)
		if x != 7:
			c.px(x, 7, Color(0.22, 0.25, 0.32), 0.6)

static func _machine_vent(c: PixelCanvas) -> void:
	# dark recessed grille with alternating slats and slots
	c.fill(0, 0, S, S, Color(0.06, 0.075, 0.1), 0.3)
	c.fill(1, 0, 6, 1, Color(0.5, 0.56, 0.65), 0.86)
	c.fill(1, 7, 6, 1, Color(0.22, 0.26, 0.32), 0.78)
	c.fill(0, 1, 1, 6, Color(0.4, 0.45, 0.54), 0.82)
	c.fill(7, 1, 1, 6, Color(0.28, 0.32, 0.4), 0.8)
	c.px(0, 0, Color(0.56, 0.62, 0.72), 0.88)
	c.px(7, 0, Color(0.36, 0.4, 0.48), 0.84)
	c.px(0, 7, Color(0.3, 0.34, 0.42), 0.8)
	c.px(7, 7, Color(0.16, 0.19, 0.24), 0.76)
	var slat_rows: Array = [[1, 0.76, Color(0.56, 0.62, 0.72)], [3, 0.7, Color(0.46, 0.52, 0.6)], [5, 0.66, Color(0.38, 0.43, 0.51)]]
	for sr: Array in slat_rows:
		var sy: int = int(sr[0])
		c.fill(1, sy, 6, 1, sr[2], float(sr[1]))
		c.fill(1, sy + 1, 6, 1, Color(0.05, 0.06, 0.085), float(sr[1]) - 0.42)

static func _machine_coils(c: PixelCanvas) -> void:
	c.fill(0, 0, S, S, Color(0.1, 0.11, 0.15), 0.36)
	for y in S:
		for x in S:
			var dx: float = float(x) - 3.5
			var dy: float = float(y) - 3.5
			var d: float = sqrt(dx * dx + dy * dy)
			if d <= 0.85:
				c.px(x, y, Color(1.0, 0.74, 0.34), 0.72)
				c.glow_px(x, y, Color(0.86, 0.46, 0.14))
			elif d <= 1.65:
				c.px(x, y, Color(0.46, 0.26, 0.13), 0.78)
			elif d <= 2.45:
				var lit: bool = dy < 0.0
				c.px(x, y, Color(0.98, 0.72, 0.42) if lit else Color(0.86, 0.52, 0.25), 0.84 if lit else 0.8)
			elif d <= 3.2:
				c.px(x, y, Color(0.4, 0.22, 0.11), 0.78)
			elif d <= 3.95:
				c.px(x, y, Color(0.4, 0.45, 0.54) if dy < 0.0 else Color(0.26, 0.3, 0.38), 0.8)
	# corner mounting bolts
	for p: Vector2i in [Vector2i(0, 0), Vector2i(7, 0), Vector2i(0, 7), Vector2i(7, 7)]:
		c.px(p.x, p.y, Color(0.44, 0.49, 0.57), 0.66)

static func _machine_block(c: PixelCanvas) -> void:
	c.fill(0, 0, S, S, Color(0.085, 0.1, 0.135), 0.38)
	# cylinder block across the middle
	for x in S:
		c.px(x, 2, Color(0.6, 0.66, 0.75), 0.84)
		c.px(x, 3, Color(0.43, 0.48, 0.57), 0.82)
		c.px(x, 4, Color(0.34, 0.39, 0.47), 0.8)
		c.px(x, 5, Color(0.2, 0.24, 0.31), 0.74)
	# cooling fin grooves
	for x: int in [2, 5]:
		c.px(x, 2, Color(0.3, 0.34, 0.42), 0.86)
		c.px(x, 3, Color(0.2, 0.24, 0.31), 0.84)
		c.px(x, 4, Color(0.16, 0.19, 0.25), 0.82)
		c.px(x, 5, Color(0.11, 0.13, 0.17), 0.78)
	# end caps
	c.px(0, 2, Color(0.44, 0.49, 0.57), 0.82)
	c.px(0, 5, Color(0.24, 0.28, 0.34), 0.76)
	c.px(7, 2, Color(0.5, 0.56, 0.65), 0.82)
	c.px(7, 5, Color(0.28, 0.32, 0.39), 0.76)
	# top/bottom rail bolts and a status LED
	for p: Vector2i in [Vector2i(0, 0), Vector2i(7, 0), Vector2i(0, 7), Vector2i(7, 7)]:
		c.px(p.x, p.y, Color(0.4, 0.44, 0.52), 0.64)
	c.px(3, 1, Color(0.34, 0.38, 0.46), 0.62)
	c.px(4, 6, Color(0.3, 0.34, 0.41), 0.62)
	c.hot_px(7, 1, Color(0.45, 0.95, 0.5), 0.7)
	c.glow_px(7, 1, Color(0.25, 0.85, 0.35))

# ================================================================== doors, hatches, docks

static func _door(c: PixelCanvas, key: String) -> void:
	match key:
		"door_closed":
			_door_slab(c, false)
		"door_locked":
			_door_slab(c, true)
		"door_open":
			_door_open(c)
		"hatch_closed":
			_hatch(c, false)
		"hatch_open":
			_hatch(c, true)
		"dock_closed":
			_dock(c, false)
		"dock_open":
			_dock(c, true)

## Horizontal sliding door: frame posts at cols 0 and 7, two panels meeting at the centre.
static func _door_slab(c: PixelCanvas, locked: bool) -> void:
	var panel: Color = D_PANEL
	var panel_hi: Color = D_PANEL_HI
	var panel_dk: Color = D_PANEL_DK
	var strip: Color = AMBER
	var strip_dim: Color = AMBER_DIM
	var glow: Color = AMBER_GLOW
	if locked:
		panel = Color(0.25, 0.28, 0.37)
		panel_hi = Color(0.38, 0.42, 0.54)
		panel_dk = Color(0.14, 0.16, 0.23)
		strip = RED
		strip_dim = RED_DIM
		glow = RED_GLOW
	# frame posts
	for y in S:
		var fc: Color = D_FRAME
		if y == 0:
			fc = D_FRAME_HI
		elif y == 7:
			fc = D_FRAME_DK
		c.px(0, y, fc, 0.88)
		c.px(7, y, _lt(fc, 0.08), 0.86)
	# panel top and bottom edges
	for x in range(1, 7):
		c.px(x, 0, D_OUT, 0.5)
		c.px(x, 7, D_OUT, 0.5)
	# columns: 1/6 outer lit edge, 2/5 body, 3/4 dark seam edge
	c.fill(1, 1, 1, 6, panel_hi, 0.76)
	c.fill(6, 1, 1, 6, panel_hi, 0.74)
	c.fill(2, 1, 1, 6, panel, 0.72)
	c.fill(5, 1, 1, 6, panel, 0.72)
	c.fill(3, 1, 2, 6, panel_dk, 0.68)
	# top bevel highlight and bottom bevel shade across each panel
	for x: int in [1, 2, 5, 6]:
		c.px(x, 1, _lt(panel_hi, 0.14), 0.78)
		c.px(x, 6, _dk(panel, 0.3), 0.62)
	for x: int in [3, 4]:
		c.px(x, 1, _dk(panel_dk, 0.05), 0.7)
		c.px(x, 6, _dk(panel_dk, 0.25), 0.6)
	# light strip across both panels, split at the centre seam
	for x: int in [1, 2, 5, 6]:
		c.px(x, 3, strip, 0.78)
		c.px(x, 4, strip_dim, 0.76)
		c.glow_px(x, 3, glow)
		c.glow_px(x, 4, _dk(glow, 0.22))

static func _door_open(c: PixelCanvas) -> void:
	# frame posts with the panel stacks retracted into them; deck visible through the gap
	for y in S:
		var fc: Color = D_FRAME
		if y == 0:
			fc = D_FRAME_HI
		elif y == 7:
			fc = D_FRAME_DK
		c.px(0, y, fc, 0.88)
		c.px(7, y, _lt(fc, 0.08), 0.86)
	# retracted panel stacks (cols 1 and 6)
	for y in range(1, 7):
		var pc: Color = D_PANEL_HI
		if y >= 5:
			pc = D_PANEL
		elif y == 3 or y == 4:
			pc = _dk(D_PANEL_HI, 0.2)
		c.px(1, y, pc, 0.82)
		c.px(6, y, _lt(pc, 0.06), 0.8)
	c.px(1, 0, D_OUT, 0.5)
	c.px(1, 7, D_OUT, 0.5)
	c.px(6, 0, D_OUT, 0.5)
	c.px(6, 7, D_OUT, 0.5)
	# visible deck
	for x in range(2, 6):
		c.px(x, 0, D_OUT, 0.48)
		c.px(x, 1, D_FLOOR_HI, 0.52)
		c.px(x, 2, D_FLOOR, 0.5)
		c.px(x, 3, D_FLOOR, 0.5)
		c.px(x, 4, D_FLOOR, 0.5)
		c.px(x, 5, D_FLOOR, 0.5)
		c.px(x, 6, D_FLOOR_DK, 0.5)
		c.px(x, 7, D_OUT, 0.48)
	c.px(3, 3, _dk(D_FLOOR, 0.12), 0.5)
	c.px(4, 4, _dk(D_FLOOR, 0.12), 0.5)
	# small amber indicators on the retracted stack
	c.hot_px(1, 3, AMBER, 0.8)
	c.glow_px(1, 3, AMBER_GLOW)
	c.hot_px(6, 4, AMBER_DIM, 0.8)
	c.glow_px(6, 4, AMBER_GLOW)

static func _hatch_frame_ring(c: PixelCanvas) -> void:
	# rounded corners (dark) + steel border ring
	c.fill(0, 0, S, S, Color(0.06, 0.08, 0.11), 0.42)
	c.fill(1, 0, 6, 1, Color(0.6, 0.65, 0.73), 0.86)
	c.fill(1, 7, 6, 1, Color(0.25, 0.28, 0.35), 0.76)
	c.fill(0, 1, 1, 6, Color(0.44, 0.48, 0.56), 0.82)
	c.fill(7, 1, 1, 6, Color(0.36, 0.4, 0.47), 0.8)
	c.px(1, 0, Color(0.72, 0.77, 0.84), 0.88)
	c.px(7, 1, Color(0.5, 0.55, 0.63), 0.84)
	c.px(6, 7, Color(0.34, 0.38, 0.45), 0.78)

static func _hatch(c: PixelCanvas, is_open: bool) -> void:
	_hatch_frame_ring(c)
	if not is_open:
		# hazard-striped outer hatch plate
		for y in range(1, 7):
			for x in range(1, 7):
				var yellow: bool = ((x + y) & 3) < 2
				c.px(x, y, HAZARD_Y if yellow else HAZARD_D, 0.7)
				if yellow:
					c.px(x, y, HAZARD_Y, 0.7)
		# lit top edge / shaded bottom edge of the plate
		for x in range(1, 7):
			c.px(x, 1, HAZARD_Y if ((x + 1) & 3) < 2 else Color(0.24, 0.25, 0.28), 0.76)
			var bot_y: bool = ((x + 6) & 3) < 2
			c.px(x, 6, HAZARD_G if bot_y else Color(0.09, 0.1, 0.12), 0.66)
		# centre locking bar
		for y in range(2, 6):
			c.px(3, y, Color(0.1, 0.11, 0.13), 0.74)
			c.px(4, y, Color(0.22, 0.23, 0.26), 0.74)
		c.px(3, 3, Color(0.76, 0.8, 0.86), 0.84)
		c.px(4, 3, Color(0.56, 0.6, 0.68), 0.82)
	else:
		# open hatch: hazard-striped rails at cols 1 and 6, deck visible in the middle
		for y in range(1, 7):
			var yellow: bool = (y & 1) == 0
			c.px(1, y, HAZARD_Y if yellow else HAZARD_D, 0.76)
			c.px(6, y, HAZARD_Y if yellow else HAZARD_D, 0.74)
			if yellow:
				c.px(1, y, HAZARD_Y, 0.76)
				c.px(6, y, _dk(HAZARD_Y, 0.12), 0.74)
		for x in range(2, 6):
			c.px(x, 1, D_FLOOR_HI, 0.52)
			c.px(x, 2, D_FLOOR, 0.5)
			c.px(x, 3, D_FLOOR, 0.5)
			c.px(x, 4, D_FLOOR, 0.5)
			c.px(x, 5, D_FLOOR, 0.5)
			c.px(x, 6, D_FLOOR_DK, 0.5)
		c.px(3, 3, _dk(D_FLOOR, 0.12), 0.5)
		c.px(4, 4, _dk(D_FLOOR, 0.12), 0.5)

static func _dock_frame_ring(c: PixelCanvas) -> void:
	c.fill(0, 0, S, S, Color(0.06, 0.08, 0.11), 0.42)
	c.fill(1, 0, 6, 1, Color(0.62, 0.67, 0.74), 0.86)
	c.fill(1, 7, 6, 1, Color(0.26, 0.29, 0.35), 0.76)
	c.fill(0, 1, 1, 6, Color(0.46, 0.5, 0.58), 0.82)
	c.fill(7, 1, 1, 6, Color(0.36, 0.4, 0.47), 0.8)
	c.px(1, 0, Color(0.74, 0.79, 0.85), 0.88)
	c.px(7, 1, Color(0.52, 0.57, 0.64), 0.84)

static func _dock_clamp_rows(c: PixelCanvas) -> void:
	# toothed clamp collar at rows 1 and 6
	for x in range(1, 7):
		var tooth: bool = (x & 1) == 1
		var col: Color = Color(0.66, 0.71, 0.78) if tooth else Color(0.22, 0.25, 0.31)
		c.px(x, 1, col, 0.84 if tooth else 0.64)
		c.px(x, 6, _dk(col, 0.08), 0.82 if tooth else 0.62)

static func _dock(c: PixelCanvas, is_open: bool) -> void:
	_dock_frame_ring(c)
	_dock_clamp_rows(c)
	if not is_open:
		# shut dock collar: two slab halves meeting on a dark centre seam
		for y in range(2, 6):
			c.px(1, y, Color(0.4, 0.44, 0.52), 0.74)
			c.px(2, y, Color(0.3, 0.34, 0.42), 0.72)
			c.px(3, y, Color(0.17, 0.2, 0.26), 0.66)
			c.px(4, y, Color(0.17, 0.2, 0.26), 0.66)
			c.px(5, y, Color(0.3, 0.34, 0.42), 0.72)
			c.px(6, y, Color(0.4, 0.44, 0.52), 0.74)
		c.px(1, 2, Color(0.56, 0.61, 0.69), 0.78)
		c.px(2, 2, Color(0.42, 0.47, 0.55), 0.76)
		c.px(5, 2, Color(0.42, 0.47, 0.55), 0.76)
		c.px(6, 2, Color(0.56, 0.61, 0.69), 0.76)
		# latch pins
		c.px(2, 3, Color(0.62, 0.67, 0.74), 0.8)
		c.px(5, 3, Color(0.62, 0.67, 0.74), 0.8)
		c.px(2, 4, Color(0.5, 0.55, 0.62), 0.78)
		c.px(5, 4, Color(0.5, 0.55, 0.62), 0.78)
	else:
		# open dock: clamp collar columns at cols 1 and 6, green strips, deck in the middle
		for y in range(2, 6):
			c.px(1, y, Color(0.46, 0.5, 0.58), 0.82)
			c.px(6, y, Color(0.4, 0.44, 0.51), 0.8)
		c.px(1, 2, Color(0.64, 0.69, 0.76), 0.86)
		c.px(6, 2, Color(0.56, 0.61, 0.68), 0.84)
		for x in range(2, 6):
			c.px(x, 2, GREEN, 0.72)
			c.glow_px(x, 2, GREEN_GLOW)
			c.px(x, 3, D_FLOOR_HI, 0.5)
			c.px(x, 4, D_FLOOR, 0.5)
			c.px(x, 5, GREEN_DIM, 0.72)
			c.glow_px(x, 5, _dk(GREEN_GLOW, 0.2))

# ================================================================== props

static func _prop(c: PixelCanvas, key: String) -> void:
	match key:
		"prop_helm":
			_prop_helm(c)
		"prop_terminal":
			_prop_terminal(c)
		"prop_core":
			_prop_core(c)
		"prop_bunk":
			_prop_bunk(c)
		"prop_crate":
			_prop_crate(c)
		"prop_medbed":
			_prop_medbed(c)
		"prop_bench":
			_prop_bench(c)
		"prop_counter":
			_prop_counter(c)
		"prop_stall":
			_prop_stall(c)
		"prop_turret":
			_prop_turret(c)
		_:
			_prop_locker(c)

static func _prop_helm(c: PixelCanvas) -> void:
	# pilot seat (left) facing a console with glowing screens (right)
	c.fill(0, 0, S, S, Color(0.12, 0.15, 0.2), 0.46)
	for x in range(4, S):
		c.px(x, 0, D_OUT, 0.5)
		c.px(x, 7, D_OUT, 0.5)
	for y in S:
		c.px(4, y, D_OUT, 0.5)
	# seat: backrest col 0, lit back top col 1, cushion cols 2..3
	c.px(0, 0, D_OUT, 0.5)
	c.px(0, 7, D_OUT, 0.5)
	c.px(3, 0, D_OUT, 0.5)
	c.px(3, 7, D_OUT, 0.5)
	for x in range(0, 4):
		c.px(x, 1, Color(0.52, 0.58, 0.67), 0.84)
		c.px(x, 6, Color(0.3, 0.34, 0.42), 0.8)
	for y in range(2, 6):
		c.px(0, y, Color(0.3, 0.34, 0.42), 0.84)
		c.px(1, y, Color(0.44, 0.49, 0.58), 0.86)
		c.px(2, y, Color(0.74, 0.4, 0.16), 0.74)
		c.px(3, y, Color(0.9, 0.52, 0.22), 0.76)
	c.px(3, 2, Color(1.0, 0.64, 0.34), 0.76)
	c.px(2, 3, Color(0.86, 0.48, 0.2), 0.74)
	# console body cols 5..7
	for y in range(1, 7):
		c.px(5, y, Color(0.36, 0.42, 0.52), 0.84)
		c.px(7, y, Color(0.17, 0.2, 0.27), 0.82)
	c.px(5, 1, Color(0.56, 0.63, 0.74), 0.86)
	c.px(5, 5, Color(1.0, 0.78, 0.3), 0.84)
	# glowing screen column
	for y in range(1, 7):
		var col: Color = CYAN
		if y == 1:
			col = CYAN_HI
		elif y == 6:
			col = CYAN_DIM
		c.px(6, y, col, 0.78)
		c.glow_px(6, y, CYAN_GLOW if y != 1 else CYAN_HI)
	c.glow_px(5, 5, AMBER_GLOW)

static func _prop_terminal(c: PixelCanvas) -> void:
	# wall terminal housing with a glowing screen and a keypad row
	c.fill(0, 0, S, S, Color(0.2, 0.24, 0.31), 0.82)
	c.fill(1, 0, 6, 1, Color(0.46, 0.52, 0.61), 0.86)
	c.fill(0, 1, 1, 6, Color(0.38, 0.44, 0.53), 0.84)
	c.fill(7, 1, 1, 6, Color(0.24, 0.28, 0.35), 0.8)
	c.fill(1, 7, 6, 1, Color(0.13, 0.16, 0.2), 0.78)
	c.px(0, 0, Color(0.52, 0.58, 0.67), 0.88)
	c.px(7, 7, Color(0.1, 0.12, 0.16), 0.76)
	# screen
	var screen_rows: Array = [
		[Color(0.58, 0.95, 0.93), Color(0.36, 0.86, 0.88)],
		[Color(0.3, 0.8, 0.8), Color(0.24, 0.72, 0.76)],
		[Color(0.16, 0.56, 0.62), Color(0.13, 0.48, 0.56)],
		[Color(0.3, 0.8, 0.8), Color(0.24, 0.72, 0.76)],
		[Color(0.15, 0.5, 0.58), Color(0.12, 0.42, 0.52)],
	]
	for ry in 5:
		var pair: Array = screen_rows[ry]
		for i in 6:
			var col: Color = pair[i % 2]
			c.px(1 + i, 1 + ry, col, 0.62)
			c.glow_px(1 + i, 1 + ry, _dk(col, 0.08))
	# cursor
	c.px(5, 4, Color(1.0, 0.84, 0.42), 0.66)
	c.glow_px(5, 4, AMBER_GLOW)
	# keypad row
	for x in range(1, 7):
		c.px(x, 6, Color(0.14, 0.17, 0.22), 0.76)
	for x: int in [1, 3, 5]:
		c.px(x, 6, Color(0.56, 0.62, 0.72), 0.82)
	c.px(6, 6, Color(1.0, 0.52, 0.3), 0.8)
	c.glow_px(6, 6, RED_GLOW)

static func _prop_core(c: PixelCanvas) -> void:
	# glowing reactor core in a circular steel housing
	c.fill(0, 0, S, S, Color(0.095, 0.115, 0.16), 0.46)
	for y in S:
		for x in S:
			var dx: float = float(x) - 3.5
			var dy: float = float(y) - 3.5
			var d: float = sqrt(dx * dx + dy * dy)
			if d > 3.95:
				continue
			if d > 3.05:
				var steel: Color = Color(0.38, 0.44, 0.54)
				if dx + dy < -1.5:
					steel = Color(0.6, 0.68, 0.79)
				elif dx + dy > 1.5:
					steel = Color(0.24, 0.28, 0.36)
				c.px(x, y, steel, 0.84)
			elif d > 2.3:
				c.px(x, y, Color(0.18, 0.74, 0.86), 0.72)
				c.glow_px(x, y, Color(0.16, 0.66, 0.82))
			elif d > 1.35:
				c.px(x, y, Color(0.5, 0.94, 1.0), 0.74)
				c.glow_px(x, y, CYAN_GLOW)
			else:
				c.px(x, y, Color(0.95, 1.0, 1.0), 0.76)
				c.glow_px(x, y, CYAN_HI)
	# clamp tabs at the cardinals
	for p: Vector2i in [Vector2i(3, 0), Vector2i(4, 0), Vector2i(3, 7), Vector2i(4, 7), Vector2i(0, 3), Vector2i(0, 4), Vector2i(7, 3), Vector2i(7, 4)]:
		c.px(p.x, p.y, Color(0.62, 0.7, 0.8), 0.9)

static func _prop_bunk(c: PixelCanvas) -> void:
	# bunk bed: pillow on the left, teal blanket to the right
	c.fill(0, 0, S, S, Color(0.11, 0.13, 0.17), 0.48)
	for x in S:
		c.px(x, 0, Color(0.2, 0.18, 0.16), 0.6)
		c.px(x, 7, Color(0.14, 0.12, 0.11), 0.56)
	for y in range(1, 7):
		c.px(0, y, Color(0.22, 0.19, 0.17), 0.62)
		c.px(7, y, Color(0.15, 0.13, 0.12), 0.6)
	# pillow
	for y in range(1, 7):
		var pc: Color = Color(0.84, 0.87, 0.86)
		if y == 1:
			pc = Color(0.97, 0.98, 0.97)
		elif y == 6:
			pc = Color(0.64, 0.69, 0.72)
		c.px(1, y, pc, 0.84)
		c.px(2, y, _dk(pc, 0.08), 0.82)
	# blanket
	for y in range(1, 7):
		for x in range(3, 7):
			var col: Color = Color(0.28, 0.5, 0.64)
			if x == 3:
				col = Color(0.46, 0.68, 0.8)
			elif x == 5:
				col = Color(0.38, 0.6, 0.74)
			if y == 1:
				col = _lt(col, 0.16)
			elif y == 6:
				col = _dk(col, 0.26)
			c.px(x, y, col, 0.74 if x == 3 else 0.7)
	c.px(4, 3, Color(0.24, 0.44, 0.58), 0.7)
	c.px(4, 4, Color(0.24, 0.44, 0.58), 0.7)

static func _prop_crate(c: PixelCanvas) -> void:
	# strapped cargo crate
	c.fill(0, 0, S, S, Color(0.11, 0.12, 0.15), 0.5)
	for x in S:
		c.px(x, 0, Color(0.07, 0.08, 0.11), 0.5)
		c.px(x, 7, Color(0.07, 0.08, 0.11), 0.5)
	for y in range(1, 7):
		c.px(0, y, Color(0.07, 0.08, 0.11), 0.5)
		c.px(7, y, Color(0.07, 0.08, 0.11), 0.5)
	c.fill(1, 1, 6, 6, Color(0.58, 0.48, 0.3), 0.76)
	c.fill(1, 1, 6, 1, Color(0.78, 0.66, 0.42), 0.82)
	c.fill(1, 1, 1, 6, Color(0.72, 0.61, 0.39), 0.8)
	c.fill(2, 6, 5, 1, Color(0.38, 0.3, 0.17), 0.66)
	c.fill(6, 2, 1, 5, Color(0.42, 0.33, 0.19), 0.68)
	# diagonal straps
	var strap: Color = Color(0.32, 0.26, 0.15)
	for i in range(2, 6):
		c.px(i, i, strap, 0.82)
		c.px(7 - i, i, strap, 0.82)
	c.px(1, 1, Color(0.46, 0.38, 0.23), 0.82)
	c.px(6, 1, Color(0.46, 0.38, 0.23), 0.82)
	# central latch
	c.fill(3, 3, 2, 2, Color(0.76, 0.8, 0.86), 0.92)
	c.px(4, 4, Color(0.42, 0.46, 0.55), 0.9)

static func _prop_medbed(c: PixelCanvas) -> void:
	# medical bed: white pillow, mint mattress, teal blanket with a red cross
	c.fill(0, 0, S, S, Color(0.11, 0.14, 0.17), 0.48)
	c.fill(0, 0, S, 1, Color(0.16, 0.26, 0.3), 0.6)
	c.fill(0, 7, S, 1, Color(0.12, 0.2, 0.24), 0.58)
	c.fill(0, 1, 1, 6, Color(0.2, 0.32, 0.36), 0.62)
	c.fill(7, 1, 1, 6, Color(0.14, 0.24, 0.28), 0.6)
	c.fill(1, 1, 6, 6, Color(0.72, 0.85, 0.86), 0.72)
	c.fill(1, 1, 6, 1, Color(0.86, 0.94, 0.95), 0.74)
	# pillow
	c.fill(1, 2, 2, 4, Color(0.97, 0.99, 0.99), 0.86)
	c.px(1, 5, Color(0.78, 0.87, 0.9), 0.84)
	c.px(2, 5, Color(0.82, 0.9, 0.92), 0.84)
	# blanket
	for y in range(1, 7):
		for x in range(4, 7):
			var col: Color = Color(0.4, 0.72, 0.79)
			if x == 4:
				col = Color(0.58, 0.86, 0.9)
			if y == 1:
				col = _lt(col, 0.16)
			elif y == 6:
				col = _dk(col, 0.26)
			c.px(x, y, col, 0.76 if x == 4 else 0.74)
	# red cross
	var cross: Color = Color(0.95, 0.38, 0.36)
	for p: Vector2i in [Vector2i(5, 3), Vector2i(4, 4), Vector2i(5, 4), Vector2i(6, 4), Vector2i(5, 5)]:
		c.px(p.x, p.y, cross, 0.78)
	c.px(5, 4, Color(1.0, 0.56, 0.5), 0.8)

static func _prop_bench(c: PixelCanvas) -> void:
	# workbench with tools, a vise and a glowing sample vial
	c.fill(0, 0, S, S, Color(0.11, 0.12, 0.15), 0.5)
	for x in S:
		c.px(x, 0, Color(0.07, 0.08, 0.11), 0.5)
		c.px(x, 7, Color(0.07, 0.08, 0.11), 0.5)
	for y in range(1, 7):
		c.px(0, y, Color(0.07, 0.08, 0.11), 0.5)
		c.px(7, y, Color(0.07, 0.08, 0.11), 0.5)
	c.fill(1, 1, 6, 6, Color(0.52, 0.42, 0.31), 0.78)
	c.fill(1, 1, 6, 1, Color(0.72, 0.59, 0.44), 0.82)
	c.fill(1, 2, 1, 5, Color(0.66, 0.54, 0.4), 0.8)
	c.fill(2, 6, 5, 1, Color(0.34, 0.27, 0.19), 0.66)
	c.fill(6, 2, 1, 4, Color(0.38, 0.3, 0.21), 0.68)
	# hand tool (wrench / pliers) top-left
	c.px(2, 2, Color(0.84, 0.88, 0.94), 0.88)
	c.px(3, 2, Color(0.62, 0.67, 0.75), 0.86)
	c.px(2, 3, Color(0.44, 0.48, 0.56), 0.84)
	c.px(3, 3, Color(0.3, 0.33, 0.4), 0.82)
	# glowing sample vial
	c.px(5, 2, Color(0.5, 0.94, 0.98), 0.86)
	c.px(5, 3, Color(0.34, 0.82, 0.9), 0.84)
	c.glow_px(5, 2, CYAN_GLOW)
	c.glow_px(5, 3, _dk(CYAN_GLOW, 0.25))
	# vise / metal block bottom-right
	c.fill(4, 4, 2, 2, Color(0.4, 0.44, 0.52), 0.86)
	c.px(4, 4, Color(0.62, 0.67, 0.75), 0.9)
	c.px(5, 5, Color(0.24, 0.27, 0.34), 0.84)
	# small amber nut
	c.px(2, 4, Color(0.96, 0.78, 0.34), 0.84)

static func _prop_counter(c: PixelCanvas) -> void:
	# shop counter: wooden top with a small glowing register screen, panelled front
	c.fill(0, 0, S, S, Color(0.11, 0.12, 0.15), 0.5)
	for x in S:
		c.px(x, 0, Color(0.07, 0.08, 0.11), 0.5)
		c.px(x, 7, Color(0.07, 0.08, 0.11), 0.5)
	for y in range(1, 7):
		c.px(0, y, Color(0.09, 0.1, 0.13), 0.5)
		c.px(7, y, Color(0.09, 0.1, 0.13), 0.5)
	# top surface
	c.fill(1, 1, 6, 3, Color(0.68, 0.54, 0.36), 0.8)
	c.fill(1, 1, 6, 1, Color(0.86, 0.72, 0.5), 0.84)
	c.fill(1, 3, 6, 1, Color(0.6, 0.47, 0.31), 0.8)
	# trim + front face
	c.fill(1, 4, 6, 1, Color(0.48, 0.37, 0.25), 0.74)
	c.fill(1, 5, 6, 1, Color(0.38, 0.29, 0.2), 0.7)
	c.fill(1, 6, 6, 1, Color(0.27, 0.21, 0.14), 0.64)
	# register
	c.fill(4, 1, 3, 3, Color(0.2, 0.24, 0.3), 0.88)
	c.px(5, 2, Color(0.44, 0.92, 0.96), 0.9)
	c.px(6, 2, Color(0.34, 0.82, 0.9), 0.88)
	c.px(5, 3, Color(0.3, 0.74, 0.84), 0.86)
	c.px(6, 3, Color(0.26, 0.66, 0.78), 0.84)
	c.glow_px(5, 2, CYAN_GLOW)
	c.glow_px(6, 2, CYAN_GLOW)
	c.glow_px(5, 3, _dk(CYAN_GLOW, 0.3))
	c.glow_px(6, 3, _dk(CYAN_GLOW, 0.4))
	# front panel handles
	c.px(2, 5, Color(0.86, 0.72, 0.38), 0.74)
	c.px(2, 6, Color(0.7, 0.56, 0.26), 0.68)

static func _prop_stall(c: PixelCanvas) -> void:
	# market stall: red/cream striped awning over a counter with goods
	c.fill(0, 0, S, S, Color(0.11, 0.12, 0.15), 0.5)
	for x in S:
		c.px(x, 0, Color(0.07, 0.08, 0.11), 0.5)
		c.px(x, 7, Color(0.07, 0.08, 0.11), 0.5)
	for y in range(1, 7):
		c.px(0, y, Color(0.09, 0.1, 0.13), 0.5)
		c.px(7, y, Color(0.09, 0.1, 0.13), 0.5)
	var red: Color = Color(0.82, 0.3, 0.26)
	var red_hi: Color = Color(0.98, 0.46, 0.38)
	var red_dk: Color = Color(0.56, 0.18, 0.16)
	var cream: Color = Color(0.92, 0.85, 0.68)
	var cream_hi: Color = Color(1.0, 0.95, 0.8)
	var cream_dk: Color = Color(0.7, 0.62, 0.46)
	# striped awning rows 1..4
	for x in range(1, 7):
		var is_red: bool = (x & 1) == 1
		var base: Color = red if is_red else cream
		var hi: Color = red_hi if is_red else cream_hi
		var dk: Color = red_dk if is_red else cream_dk
		c.px(x, 1, _lt(base, 0.1), 0.84)
		c.px(x, 2, base, 0.82)
		c.px(x, 3, hi if is_red else base, 0.82)
		c.px(x, 4, dk, 0.8)
	# counter + goods
	c.fill(1, 5, 6, 1, Color(0.72, 0.57, 0.37), 0.74)
	c.px(2, 5, Color(0.98, 0.8, 0.3), 0.8)
	c.px(3, 5, Color(0.98, 0.8, 0.3), 0.8)
	c.px(5, 5, Color(0.4, 0.88, 0.92), 0.8)
	c.fill(1, 6, 6, 1, Color(0.4, 0.31, 0.2), 0.66)
	c.px(4, 6, Color(0.3, 0.23, 0.15), 0.64)

static func _prop_turret(c: PixelCanvas) -> void:
	# ceiling turret seen from above: round mount, gunmetal body, barrel to +X, red sensor eye
	c.fill(0, 0, S, S, Color(0.1, 0.12, 0.15), 0.46)
	for y in S:
		for x in S:
			var dx: float = float(x) - 3.5
			var dy: float = float(y) - 3.5
			var d: float = sqrt(dx * dx + dy * dy)
			if d > 3.9:
				continue
			if d > 2.9:
				var ring: Color = Color(0.32, 0.36, 0.44)
				if dx + dy < -1.5:
					ring = Color(0.46, 0.52, 0.61)
				elif dx + dy > 1.5:
					ring = Color(0.2, 0.23, 0.3)
				c.px(x, y, ring, 0.76)
			else:
				var body: Color = Color(0.48, 0.53, 0.62)
				if dx + dy < -1.0:
					body = Color(0.66, 0.72, 0.81)
				elif dx + dy > 1.2:
					body = Color(0.34, 0.38, 0.47)
				c.px(x, y, body, 0.88)
	# barrel (rows 3..4, cols 4..7)
	for x in range(4, 8):
		c.px(x, 3, Color(0.62, 0.68, 0.77), 0.92)
		c.px(x, 4, Color(0.26, 0.3, 0.38), 0.9)
	c.px(7, 3, Color(0.4, 0.44, 0.52), 0.9)
	c.px(7, 4, Color(0.12, 0.14, 0.18), 0.86)
	c.px(4, 3, Color(0.78, 0.83, 0.9), 0.94)
	# sensor eye
	c.px(2, 3, Color(1.0, 0.34, 0.26), 0.92)
	c.glow_px(2, 3, RED_GLOW)
	c.px(2, 4, Color(0.72, 0.2, 0.16), 0.9)
	c.glow_px(2, 4, _dk(RED_GLOW, 0.3))

static func _prop_locker(c: PixelCanvas) -> void:
	# double steel locker with vents and gold handles
	c.fill(0, 0, S, S, Color(0.1, 0.12, 0.15), 0.5)
	for x in S:
		c.px(x, 0, Color(0.07, 0.08, 0.11), 0.5)
		c.px(x, 7, Color(0.07, 0.08, 0.11), 0.5)
	for y in range(1, 7):
		c.px(0, y, Color(0.09, 0.1, 0.13), 0.5)
		c.px(7, y, Color(0.09, 0.1, 0.13), 0.5)
	var base: Color = Color(0.36, 0.46, 0.58)
	var light: Color = Color(0.48, 0.59, 0.72)
	var dark: Color = Color(0.25, 0.33, 0.44)
	# top bevel
	for x in range(1, 7):
		c.px(x, 1, Color(0.64, 0.74, 0.84), 0.86)
	# doors rows 2..5
	for y in range(2, 6):
		c.px(1, y, light, 0.8)
		c.px(2, y, base, 0.78)
		c.px(3, y, dark, 0.74)
		c.px(4, y, dark, 0.74)
		c.px(5, y, base, 0.78)
		c.px(6, y, dark, 0.76)
	c.px(6, 2, light, 0.8)
	c.px(6, 3, light, 0.8)
	c.px(6, 4, base, 0.78)
	c.px(6, 5, base, 0.78)
	# vent slits
	for y: int in [2, 3]:
		c.px(2, y, Color(0.2, 0.26, 0.34), 0.76)
		c.px(5, y, Color(0.2, 0.26, 0.34), 0.76)
	# handles
	c.px(3, 4, Color(0.96, 0.8, 0.36), 0.82)
	c.px(4, 4, Color(0.96, 0.8, 0.36), 0.82)
	# bottom bevel
	for x in range(1, 7):
		c.px(x, 6, dark, 0.72)
