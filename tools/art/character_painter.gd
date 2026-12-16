class_name CharacterPainter
extends RefCounted
## Procedural 12x12 top-down character sprites facing +X (right) with a small weapon in front.
## Three frames per kind: 0 idle, 1 and 2 walk cycle (alternating arm / leg swing).
## Each sprite is drawn opaque-only on a transparent 12x12 canvas with a 1px dark outline added
## afterwards and a domed height field so the normal map gives a rounded body.

const SIZE := 12
const FRAMES := 3
const KINDS: Array[String] = ["player", "pirate", "meridian", "vael", "korrun", "swarm", "civilian"]

const OUTLINE := Color(0.047, 0.063, 0.098)
const WEAPON_HI := Color(0.8, 0.86, 0.93)
const WEAPON := Color(0.44, 0.49, 0.59)
const WEAPON_DK := Color(0.2, 0.23, 0.3)

static func _dk(col: Color, t: float) -> Color:
	return ArtStyle.darken(col, t)

static func _lt(col: Color, t: float) -> Color:
	return ArtStyle.lighten(col, t)

## Paints one character frame (already outlined, 12x12 RGBA with transparent background).
static func paint(kind: String, frame: int) -> PixelCanvas:
	var f: int = posmod(frame, FRAMES)
	var c: PixelCanvas
	match kind:
		"player":
			c = _humanoid(_pal_player(), f)
		"pirate":
			c = _humanoid(_pal_pirate(), f)
		"meridian":
			c = _humanoid(_pal_meridian(), f)
		"civilian":
			c = _humanoid(_pal_civilian(), f)
		"vael":
			c = _vael(f)
		"korrun":
			c = _korrun(f)
		"swarm":
			c = _swarm(f)
		_:
			c = _humanoid(_pal_civilian(), f)
	return c.with_outline(OUTLINE, true)

# ================================================================== palettes

static func _pal_player() -> Dictionary:
	return {
		"suit": Color(0.9, 0.47, 0.17), "suit_hi": Color(1.0, 0.68, 0.34), "suit_dk": Color(0.62, 0.27, 0.09), "suit_dp": Color(0.34, 0.14, 0.05),
		"head": Color(0.93, 0.95, 0.97), "head_hi": Color(1.0, 1.0, 1.0), "head_dk": Color(0.62, 0.7, 0.79),
		"front": Color(0.1, 0.32, 0.42), "front_hi": Color(0.42, 0.86, 0.95),
		"gear": Color(0.27, 0.31, 0.39), "gear_hi": Color(0.52, 0.58, 0.68),
		"pack": true, "style": "helmet", "shoulder_accent": Color(1.0, 0.86, 0.5),
	}

static func _pal_pirate() -> Dictionary:
	return {
		"suit": Color(0.5, 0.12, 0.14), "suit_hi": Color(0.74, 0.23, 0.22), "suit_dk": Color(0.3, 0.07, 0.09), "suit_dp": Color(0.17, 0.04, 0.06),
		"head": Color(0.9, 0.25, 0.22), "head_hi": Color(1.0, 0.52, 0.42), "head_dk": Color(0.56, 0.11, 0.12),
		"front": Color(0.88, 0.66, 0.52), "front_hi": Color(0.98, 0.8, 0.64),
		"gear": Color(0.78, 0.62, 0.3), "gear_hi": Color(0.98, 0.84, 0.46),
		"pack": false, "style": "bandana", "shoulder_accent": Color(0.9, 0.76, 0.36),
	}

static func _pal_meridian() -> Dictionary:
	return {
		"suit": Color(0.16, 0.26, 0.54), "suit_hi": Color(0.34, 0.48, 0.82), "suit_dk": Color(0.09, 0.15, 0.36), "suit_dp": Color(0.05, 0.08, 0.2),
		"head": Color(0.78, 0.88, 0.98), "head_hi": Color(1.0, 1.0, 1.0), "head_dk": Color(0.52, 0.66, 0.86),
		"front": Color(0.22, 0.34, 0.62), "front_hi": Color(0.56, 0.72, 0.96),
		"gear": Color(0.12, 0.18, 0.38), "gear_hi": Color(0.28, 0.38, 0.66),
		"pack": true, "style": "cap", "shoulder_accent": Color(1.0, 0.84, 0.4),
	}

static func _pal_civilian() -> Dictionary:
	return {
		"suit": Color(0.6, 0.57, 0.48), "suit_hi": Color(0.78, 0.75, 0.64), "suit_dk": Color(0.4, 0.37, 0.3), "suit_dp": Color(0.25, 0.23, 0.18),
		"head": Color(0.46, 0.31, 0.21), "head_hi": Color(0.7, 0.52, 0.36), "head_dk": Color(0.28, 0.18, 0.12),
		"front": Color(0.86, 0.66, 0.5), "front_hi": Color(0.97, 0.8, 0.64),
		"gear": Color(0.35, 0.27, 0.18), "gear_hi": Color(0.56, 0.44, 0.3),
		"pack": true, "style": "hair", "shoulder_accent": Color(0.54, 0.76, 0.72),
	}

# ================================================================== humanoids

static func _humanoid(p: Dictionary, frame: int) -> PixelCanvas:
	var c := PixelCanvas.new(SIZE, SIZE)
	var suit: Color = p["suit"]
	var suit_hi: Color = p["suit_hi"]
	var suit_dk: Color = p["suit_dk"]
	var suit_dp: Color = p["suit_dp"]
	var head: Color = p["head"]
	var head_hi: Color = p["head_hi"]
	var head_dk: Color = p["head_dk"]
	var front: Color = p["front"]
	var front_hi: Color = p["front_hi"]
	var gear: Color = p["gear"]
	var gear_hi: Color = p["gear_hi"]
	var accent: Color = p["shoulder_accent"]
	var style: String = str(p.get("style", "helmet"))

	# ---- trailing foot nub behind the torso (walk cycle: frame 1 top side, frame 2 bottom side)
	if frame == 1:
		c.px(1, 2, suit_dk, 0.58)
		c.px(1, 3, suit_dp, 0.56)
	elif frame == 2:
		c.px(1, 8, suit_dp, 0.56)
		c.px(1, 9, suit_dk, 0.58)

	# ---- torso: tall oval of shoulders, lit top-left rim and shaded bottom-right rim
	for y in range(0, 12):
		for x in range(0, 10):
			var fx: float = (float(x) - 4.4) / 3.25
			var fy: float = (float(y) - 5.5) / 4.9
			var d2: float = fx * fx + fy * fy
			if d2 > 1.0:
				continue
			var lit: float = -(fx * 0.55 + fy * 0.85)
			var col: Color = suit
			if d2 > 0.7:
				if lit > 0.3:
					col = suit_hi
				elif lit < -0.4:
					col = suit_dp
				else:
					col = suit_dk
			elif lit > 0.45:
				col = suit_hi
			elif lit < -0.45:
				col = suit_dk
			var hgt: float = 0.58 + 0.24 * (1.0 - 0.55 * d2)
			c.px(x, y, col, hgt)

	# ---- pack / harness on the back of the torso
	if bool(p.get("pack", false)):
		c.px(2, 4, gear_hi, 0.86)
		c.px(2, 5, gear, 0.86)
		c.px(2, 6, gear, 0.86)
		c.px(2, 7, _dk(gear, 0.25), 0.84)
		c.px(3, 4, gear, 0.84)
		c.px(3, 7, gear, 0.82)

	# ---- faction shoulder accent
	if frame == 1:
		c.px(4, 1, accent, 0.88)
	else:
		c.px(5, 1, accent, 0.88)
	c.px(5, 10, _dk(accent, 0.3), 0.78)

	# ---- arms: two limbs reaching from the shoulders to the weapon in front
	match frame:
		0:
			c.px(6, 1, suit_hi, 0.84)
			c.px(7, 2, suit_hi, 0.82)
			c.px(8, 3, suit_hi, 0.8)
			c.px(9, 4, gear, 0.86)
			c.px(6, 10, suit_dp, 0.76)
			c.px(7, 9, suit_dk, 0.78)
			c.px(8, 8, suit_dk, 0.76)
			c.px(9, 7, gear, 0.82)
		1:
			# top arm thrust forward, bottom arm pulled back
			c.px(6, 1, suit_hi, 0.84)
			c.px(7, 1, suit_hi, 0.84)
			c.px(8, 2, suit_hi, 0.82)
			c.px(9, 3, suit_hi, 0.8)
			c.px(10, 3, gear, 0.86)
			c.px(6, 10, suit_dp, 0.76)
			c.px(7, 10, suit_dk, 0.76)
		2:
			# bottom arm thrust forward, top arm pulled back
			c.px(6, 1, suit_hi, 0.84)
			c.px(7, 1, suit_hi, 0.84)
			c.px(6, 10, suit_dp, 0.76)
			c.px(7, 10, suit_dk, 0.78)
			c.px(8, 9, suit_dk, 0.76)
			c.px(9, 8, suit_dk, 0.74)
			c.px(10, 8, gear, 0.82)

	# ---- head: compact round dome so the shoulders read clearly around it
	for y in range(3, 9):
		for x in range(3, 9):
			var dx: float = float(x) - 5.5
			var dy: float = float(y) - 5.5
			var d2: float = dx * dx + dy * dy
			if d2 > 6.76:
				continue
			var lit: float = -(dx * 0.6 + dy * 0.8) / 2.6
			var col: Color = head
			if lit > 0.28:
				col = head_hi
			elif lit < -0.34:
				col = head_dk
			var hgt: float = 0.86 + 0.14 * (1.0 - d2 / 6.76)
			c.px(x, y, col, hgt)

	# ---- kind specific head details
	match style:
		"bandana":
			# tail trailing off the back of the head
			c.px(1, 4, head_dk, 0.82)
			c.px(2, 4, head, 0.86)
			c.px(2, 5, head_dk, 0.82)
			c.px(3, 4, head_hi, 0.9)
			# cloth folds across the crown
			c.px(4, 4, head_hi, 0.9)
			c.px(5, 4, head_hi, 0.9)
			c.px(6, 4, head, 0.9)
			c.px(3, 5, head_hi, 0.88)
			c.px(4, 7, head_dk, 0.86)
			# brow + face at the front with a dark eye patch
			c.px(7, 5, Color(0.12, 0.07, 0.08), 0.9)
			c.px(8, 5, front_hi, 0.9)
			c.px(7, 6, front, 0.88)
			c.px(8, 6, front, 0.88)
		"cap":
			# peaked cap: bright crown, dark band, shaded peak/brim at the front, gold badge
			c.px(5, 3, head_hi, 0.92)
			c.px(6, 3, head_hi, 0.92)
			c.px(4, 4, head_hi, 0.92)
			c.px(5, 4, accent, 0.94)
			c.px(7, 4, head_dk, 0.9)
			c.px(3, 5, head, 0.9)
			c.px(4, 5, head_hi, 0.9)
			c.px(7, 5, front, 0.9)
			c.px(8, 5, front_hi, 0.92)
			c.px(7, 6, front, 0.9)
			c.px(8, 6, front, 0.9)
		"hair":
			# bare head: brown hair with a small skin face patch at the front
			c.px(4, 4, head_hi, 0.92)
			c.px(5, 4, head_hi, 0.92)
			c.px(5, 3, head_hi, 0.9)
			c.px(3, 5, head_hi, 0.86)
			c.px(7, 5, front, 0.88)
			c.px(8, 5, front_hi, 0.9)
			c.px(7, 6, front, 0.88)
			c.px(8, 6, front, 0.88)
		_:
			# helmet: white dome with a dark visor band at the front (+X)
			c.px(4, 4, head_hi, 0.92)
			c.px(5, 4, head_hi, 0.92)
			c.px(5, 3, head_hi, 0.92)
			c.px(3, 5, head_hi, 0.9)
			c.px(7, 5, front, 0.88)
			c.px(8, 5, front_hi, 0.9)
			c.px(7, 6, front, 0.88)
			c.px(8, 6, front, 0.88)

	# ---- small weapon held in front (+X)
	_draw_gun(c, 0.92)
	return c

## 2x2 sidearm in front of the character with a bright top and a dark underside.
static func _draw_gun(c: PixelCanvas, hgt: float) -> void:
	c.px(9, 5, WEAPON_HI, hgt)
	c.px(10, 5, Color(0.92, 0.95, 0.99), hgt)
	c.px(9, 6, WEAPON_DK, hgt - 0.04)
	c.px(10, 6, WEAPON, hgt - 0.04)

# ================================================================== vael

static func _vael(frame: int) -> PixelCanvas:
	var c := PixelCanvas.new(SIZE, SIZE)
	var suit: Color = Color(0.42, 0.6, 0.25)
	var suit_hi: Color = Color(0.7, 0.84, 0.38)
	var suit_dk: Color = Color(0.24, 0.4, 0.14)
	var suit_dp: Color = Color(0.13, 0.24, 0.08)
	var gold: Color = Color(0.95, 0.8, 0.34)
	var gold_hi: Color = Color(1.0, 0.94, 0.64)
	var gold_dk: Color = Color(0.66, 0.5, 0.16)
	var head: Color = Color(0.6, 0.76, 0.36)
	var head_hi: Color = Color(0.86, 0.94, 0.56)
	var head_dk: Color = Color(0.36, 0.52, 0.2)
	# wide carapace torso (x=1..7, y=1..10)
	for y in range(0, 12):
		for x in range(0, 10):
			var fx: float = (float(x) - 4.3) / 3.7
			var fy: float = (float(y) - 5.5) / 5.1
			var d2: float = fx * fx + fy * fy
			if d2 > 1.0:
				continue
			var lit: float = -(fx * 0.55 + fy * 0.85)
			var col: Color = suit
			if d2 > 0.7:
				if lit > 0.3:
					col = suit_hi
				elif lit < -0.4:
					col = suit_dp
				else:
					col = suit_dk
			elif lit > 0.45:
				col = suit_hi
			elif lit < -0.45:
				col = suit_dk
			var hgt: float = 0.58 + 0.24 * (1.0 - 0.55 * d2)
			c.px(x, y, col, hgt)
	# gold carapace ridge along the back rim
	for y in range(4, 8):
		c.px(1, y, gold, 0.86)
	c.px(1, 4, gold_hi, 0.9)
	c.px(1, 5, gold_hi, 0.88)
	c.px(1, 7, gold_dk, 0.84)
	# four limbs (two upper, two lower) swinging alternately
	match frame:
		0:
			c.px(7, 1, suit_hi, 0.84)
			c.px(8, 1, suit_hi, 0.82)
			c.px(9, 2, gold, 0.86)
			c.px(8, 3, suit_hi, 0.82)
			c.px(9, 3, gold, 0.84)
			c.px(8, 8, suit_dk, 0.78)
			c.px(9, 8, gold_dk, 0.82)
			c.px(7, 10, suit_dk, 0.76)
			c.px(8, 10, suit_dk, 0.74)
			c.px(9, 9, gold_dk, 0.8)
		1:
			# upper limbs thrust forward, lower limbs pulled back
			c.px(7, 1, suit_hi, 0.84)
			c.px(8, 1, suit_hi, 0.82)
			c.px(9, 1, suit_hi, 0.8)
			c.px(10, 2, gold, 0.86)
			c.px(8, 2, suit_hi, 0.82)
			c.px(9, 2, gold_hi, 0.86)
			c.px(10, 3, gold, 0.84)
			c.px(8, 8, suit_dk, 0.78)
			c.px(9, 8, gold_dk, 0.8)
			c.px(7, 10, suit_dk, 0.76)
			c.px(8, 10, suit_dk, 0.74)
		2:
			# lower limbs thrust forward, upper limbs pulled back
			c.px(7, 1, suit_hi, 0.84)
			c.px(8, 1, suit_hi, 0.82)
			c.px(9, 1, gold, 0.84)
			c.px(8, 3, suit_hi, 0.82)
			c.px(9, 3, gold_dk, 0.82)
			c.px(8, 9, suit_dk, 0.78)
			c.px(9, 9, suit_dk, 0.76)
			c.px(10, 8, gold_dk, 0.84)
			c.px(8, 8, suit_dk, 0.78)
			c.px(9, 8, gold_hi, 0.84)
			c.px(10, 9, gold, 0.82)
	# elongated head with a gold crest
	for y in range(3, 9):
		for x in range(3, 9):
			var dx: float = (float(x) - 5.8) / 2.35
			var dy: float = (float(y) - 5.5) / 2.75
			var d2: float = dx * dx + dy * dy
			if d2 > 1.0:
				continue
			var lit: float = -(dx * 0.55 + dy * 0.85)
			var col: Color = head
			if lit > 0.28:
				col = head_hi
			elif lit < -0.32:
				col = head_dk
			c.px(x, y, col, 0.86 + 0.14 * (1.0 - d2))
	# crest down the centre of the head
	c.px(4, 5, gold, 0.94)
	c.px(5, 5, gold_hi, 0.96)
	c.px(6, 5, gold, 0.96)
	c.px(7, 5, gold, 0.94)
	c.px(4, 6, gold_dk, 0.92)
	c.px(5, 6, gold, 0.94)
	c.px(6, 6, gold_dk, 0.92)
	# dark violet eyes at the front with a pale glint
	c.px(8, 5, Color(0.15, 0.07, 0.28), 0.9)
	c.px(8, 6, Color(0.15, 0.07, 0.28), 0.9)
	c.px(8, 5, Color(0.76, 0.94, 1.0), 0.92)
	_draw_gun(c, 0.92)
	return c

# ================================================================== korrun

static func _korrun(frame: int) -> PixelCanvas:
	var c := PixelCanvas.new(SIZE, SIZE)
	var base: Color = Color(0.56, 0.34, 0.84)
	var hi: Color = Color(0.82, 0.64, 1.0)
	var mid: Color = Color(0.66, 0.44, 0.94)
	var dk: Color = Color(0.36, 0.18, 0.6)
	var dp: Color = Color(0.2, 0.09, 0.38)
	var glint: Color = Color(0.95, 0.86, 1.0)
	var h1: float = 0.76
	var h2: float = 0.86
	var h3: float = 0.94
	# trailing crystal shard (leg)
	if frame == 1:
		c.px(1, 3, dk, 0.6)
		c.px(0, 3, dp, 0.56)
	elif frame == 2:
		c.px(1, 8, dk, 0.6)
		c.px(0, 8, dp, 0.56)
	# body crystal: tall angular gem with distinct facets
	c.poly(PackedVector2Array([Vector2(5, 1), Vector2(2, 3), Vector2(2, 8), Vector2(5, 10)]), base, h1)
	c.poly(PackedVector2Array([Vector2(2, 5), Vector2(5, 6), Vector2(5, 10), Vector2(2, 8)]), dk, h1)
	c.poly(PackedVector2Array([Vector2(5, 1), Vector2(8, 3), Vector2(8, 8), Vector2(5, 10)]), mid, h2)
	c.poly(PackedVector2Array([Vector2(5, 5), Vector2(8, 3), Vector2(8, 8), Vector2(5, 10)]), base, h1)
	# centre spine ridge
	c.line(5, 1, 5, 10, hi, 1, h3)
	# jagged shoulder shards (+ extra limb swing in the walk frames)
	c.px(2, 2, hi, 0.88)
	c.px(1, 1, mid, 0.8)
	c.px(8, 2, glint, 0.9)
	c.px(9, 1, hi, 0.82)
	c.px(2, 9, dk, 0.82)
	c.px(8, 9, dk, 0.82)
	c.px(9, 10, dk, 0.78)
	if frame == 1:
		c.px(9, 3, hi, 0.86)
		c.px(10, 3, glint, 0.86)
		c.px(7, 10, dp, 0.76)
		c.px(8, 10, dk, 0.76)
	elif frame == 2:
		c.px(9, 8, dk, 0.84)
		c.px(10, 8, base, 0.84)
		c.px(7, 1, hi, 0.86)
		c.px(8, 1, mid, 0.84)
	# forward crystal head: a pointed shard jutting toward +X
	c.poly(PackedVector2Array([Vector2(6, 3), Vector2(9, 5), Vector2(9, 6), Vector2(6, 8), Vector2(5, 6), Vector2(5, 5)]), hi, 0.9)
	c.poly(PackedVector2Array([Vector2(6, 6), Vector2(9, 6), Vector2(6, 8), Vector2(5, 6)]), base, 0.86)
	c.poly(PackedVector2Array([Vector2(7, 4), Vector2(9, 5), Vector2(7, 5)]), glint, 0.92)
	c.px(8, 5, glint, 0.94)
	# dark eye pit with a bright violet spark
	c.px(7, 6, dp, 0.86)
	c.px(8, 6, dk, 0.86)
	c.px(7, 7, dp, 0.84)
	# dark crystal sidearm with a violet edge
	c.px(9, 5, Color(0.9, 0.78, 1.0), 0.92)
	c.px(10, 5, Color(0.7, 0.5, 0.96), 0.92)
	c.px(10, 5, Color(0.95, 0.86, 1.0), 0.92)
	c.px(9, 6, dp, 0.88)
	c.px(10, 6, dk, 0.88)
	return c

# ================================================================== swarm

static func _swarm(frame: int) -> PixelCanvas:
	var c := PixelCanvas.new(SIZE, SIZE)
	var body: Color = Color(0.16, 0.18, 0.23)
	var hi: Color = Color(0.36, 0.4, 0.48)
	var mid: Color = Color(0.25, 0.28, 0.35)
	var dk: Color = Color(0.09, 0.1, 0.13)
	var steel: Color = Color(0.5, 0.55, 0.64)
	var orange: Color = Color(1.0, 0.55, 0.15)
	var orange_hi: Color = Color(1.0, 0.86, 0.5)
	var orange_dk: Color = Color(0.78, 0.3, 0.06)
	# spider-like struts (alternate in the walk cycle)
	if frame == 1:
		c.px(2, 1, hi, 0.72)
		c.px(1, 1, steel, 0.7)
		c.px(1, 2, mid, 0.68)
		c.px(2, 10, dk, 0.68)
		c.px(1, 10, mid, 0.66)
	else:
		c.px(2, 1, mid, 0.7)
		c.px(1, 1, hi, 0.68)
		c.px(2, 10, hi, 0.72)
		c.px(1, 10, steel, 0.7)
		c.px(1, 9, mid, 0.68)
	if frame == 2:
		c.px(1, 2, steel, 0.72)
		c.px(2, 2, hi, 0.72)
		c.px(1, 9, hi, 0.7)
	# angular chassis
	var rows: Array = [
		[1, 4, 6], [2, 2, 8], [3, 1, 8], [4, 1, 8], [5, 1, 8], [6, 1, 8], [7, 1, 8], [8, 1, 8], [9, 2, 8], [10, 4, 6],
	]
	for r: Array in rows:
		var y: int = int(r[0])
		var x0: int = int(r[1])
		var x1: int = int(r[2])
		for x in range(x0, x1 + 1):
			var col: Color = body
			if y <= 2:
				col = hi
			elif y == 3:
				col = mid if x < 6 else hi
			elif y >= 9:
				col = dk
			elif y == 8:
				col = mid
			if x == x0 and y > 2 and y < 9:
				col = hi
			if x == x1 and y > 3 and y < 8:
				col = dk
			var hgt: float = 0.72 + 0.08 * cos((float(y) - 5.5) / 4.5 * 1.4)
			c.px(x, y, col, hgt)
	# armour plating seams
	for x in range(2, 8):
		c.px(x, 4, dk if x % 2 == 0 else mid, 0.78)
		c.px(x, 7, mid if x % 2 == 0 else dk, 0.74)
	# shoulder blocks
	c.px(2, 2, steel, 0.86)
	c.px(2, 9, mid, 0.8)
	# sensor housing ring in front of the core
	for y in range(4, 8):
		for x in range(5, 9):
			var dx: float = float(x) - 6.4
			var dy: float = float(y) - 5.5
			var d2: float = dx * dx + dy * dy
			if d2 <= 1.1:
				c.px(x, y, mid, 0.86)
			elif d2 <= 2.8:
				c.px(x, y, dk, 0.8)
	# big glowing orange eye at the front
	c.px(7, 4, orange_dk, 0.9)
	c.px(8, 4, orange_dk, 0.9)
	c.px(6, 5, orange_dk, 0.9)
	c.px(7, 5, orange, 0.94)
	c.px(8, 5, orange_hi, 0.96)
	c.px(9, 5, orange, 0.94)
	c.px(6, 6, orange_dk, 0.9)
	c.px(7, 6, orange, 0.94)
	c.px(8, 6, orange_hi, 0.96)
	c.px(9, 6, orange, 0.94)
	c.px(7, 7, orange_dk, 0.9)
	c.px(8, 7, orange_dk, 0.9)
	# pupil slits
	c.px(9, 5, orange_hi, 0.96)
	c.px(9, 6, orange, 0.94)
	# antenna whiskers
	c.px(8, 2, steel, 0.84)
	c.px(9, 2, mid, 0.8)
	c.px(8, 9, mid, 0.76)
	return c
