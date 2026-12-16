class_name ArtStyle
extends RefCounted
## Shared palette and colour helpers for all baked QUIETLOOM art.
## Chunky pixel art: dark blue-black outline, class-coloured chassis, steel accents,
## saturated emissive colours. Everything here is pure data / pure functions.

const PX := 32                 # pixels per ship-part cell
const PAD := 2                 # atlas padding in pixels around every sprite
const NORMAL_STRENGTH := 5.0   # Sobel height-gradient multiplier for normal maps

# --- neutrals ---
const OUTLINE := Color(0.047, 0.063, 0.098)
const INK := Color(0.02, 0.025, 0.04)
const METAL_LIGHT := Color(0.878, 0.906, 0.937)
const METAL := Color(0.612, 0.663, 0.722)
const METAL_DARK := Color(0.353, 0.4, 0.478)
const METAL_DEEP := Color(0.176, 0.208, 0.267)
const WHITE := Color(1.0, 1.0, 1.0)
const BLACK := Color(0.0, 0.0, 0.0)
const HAZARD_Y := Color(0.949, 0.776, 0.231)
const HAZARD_D := Color(0.137, 0.157, 0.2)
const ORANGE := Color(0.918, 0.471, 0.173)
const CYAN_GLOW := Color(0.35, 0.9, 0.95)
const GOLD := Color(0.96, 0.78, 0.34)

# --- height levels (0..1) ---
const H_OUTLINE := 0.40
const H_RECESS := 0.34
const H_BASE := 0.50
const H_BEZEL := 0.62
const H_PANEL := 0.56
const H_RAISED := 0.68
const H_BOLT := 0.80
const H_HIGH := 0.86

static var _suit_cache: Dictionary = {}

## Returns {base, light, dark, deep} for a part colour class (data/parts.json art.color).
static func suit(key: String) -> Dictionary:
	if _suit_cache.has(key):
		return _suit_cache[key]
	var s: Dictionary
	match key:
		# Nimbatus-inspired material language: every part is a chunky dark steel / gunmetal
		# casing with a restrained category-tinted bevel; only functional cores, glass and
		# emissive accents are bright. This stops large hulls reading as white bathroom tiles.
		"hull":
			s = {"base": Color(0.59, 0.64, 0.66), "light": Color(0.83, 0.87, 0.88), "dark": Color(0.33, 0.37, 0.39), "deep": Color(0.135, 0.16, 0.175)}
		"dark":
			s = {"base": Color(0.25, 0.29, 0.35), "light": Color(0.42, 0.47, 0.54), "dark": Color(0.14, 0.17, 0.21), "deep": Color(0.065, 0.08, 0.11)}
		"engine":
			s = {"base": Color(0.52, 0.35, 0.22), "light": Color(0.80, 0.58, 0.37), "dark": Color(0.28, 0.18, 0.105), "deep": Color(0.12, 0.075, 0.04)}
		"power":
			s = {"base": Color(0.60, 0.46, 0.16), "light": Color(0.90, 0.74, 0.35), "dark": Color(0.34, 0.24, 0.07), "deep": Color(0.14, 0.095, 0.03)}
		"defense":
			s = {"base": Color(0.27, 0.37, 0.54), "light": Color(0.50, 0.63, 0.83), "dark": Color(0.13, 0.19, 0.31), "deep": Color(0.055, 0.085, 0.15)}
		"control":
			s = {"base": Color(0.14, 0.40, 0.42), "light": Color(0.42, 0.74, 0.76), "dark": Color(0.065, 0.21, 0.23), "deep": Color(0.03, 0.095, 0.11)}
		"cargo":
			s = {"base": Color(0.37, 0.42, 0.21), "light": Color(0.60, 0.66, 0.37), "dark": Color(0.19, 0.23, 0.095), "deep": Color(0.085, 0.105, 0.04)}
		"weapon":
			s = {"base": Color(0.48, 0.20, 0.21), "light": Color(0.80, 0.40, 0.38), "dark": Color(0.25, 0.085, 0.095), "deep": Color(0.115, 0.038, 0.045)}
		"utility":
			s = {"base": Color(0.19, 0.40, 0.27), "light": Color(0.40, 0.66, 0.46), "dark": Color(0.085, 0.21, 0.125), "deep": Color(0.038, 0.095, 0.055)}
		"crew":
			s = {"base": Color(0.44, 0.40, 0.33), "light": Color(0.66, 0.62, 0.51), "dark": Color(0.23, 0.20, 0.155), "deep": Color(0.095, 0.085, 0.065)}
		"logic":
			s = {"base": Color(0.36, 0.21, 0.46), "light": Color(0.62, 0.43, 0.76), "dark": Color(0.17, 0.085, 0.23), "deep": Color(0.065, 0.03, 0.095)}
		"station":
			s = {"base": Color(0.56, 0.61, 0.70), "light": Color(0.78, 0.83, 0.91), "dark": Color(0.31, 0.36, 0.44), "deep": Color(0.13, 0.16, 0.215)}
		"glass":
			s = {"base": Color(0.16, 0.54, 0.66), "light": Color(0.58, 0.92, 1.0), "dark": Color(0.06, 0.27, 0.37), "deep": Color(0.02, 0.115, 0.17)}
		_:
			s = {"base": Color(0.42, 0.47, 0.54), "light": Color(0.62, 0.68, 0.76), "dark": Color(0.24, 0.28, 0.34), "deep": Color(0.11, 0.13, 0.17)}
	_suit_cache[key] = s
	return s

## Emissive colour ramps: [core, mid, edge].
static func ramp(key: String) -> Array:
	match key:
		"engine":
			return [Color(1.0, 0.93, 0.68), Color(1.0, 0.56, 0.16), Color(0.82, 0.24, 0.05)]
		"power":
			return [Color(1.0, 0.98, 0.76), Color(1.0, 0.84, 0.26), Color(0.92, 0.52, 0.07)]
		"shield":
			return [Color(0.78, 0.96, 1.0), Color(0.3, 0.72, 1.0), Color(0.11, 0.34, 0.92)]
		"logic":
			return [Color(1.0, 0.74, 1.0), Color(0.95, 0.32, 0.95), Color(0.52, 0.11, 0.6)]
		"plasma":
			return [Color(1.0, 0.86, 0.96), Color(1.0, 0.44, 0.74), Color(0.68, 0.15, 0.58)]
		"arc":
			return [Color(0.9, 0.97, 1.0), Color(0.42, 0.72, 1.0), Color(0.18, 0.34, 0.94)]
		"beam":
			return [Color(1.0, 0.95, 0.78), Color(1.0, 0.62, 0.2), Color(0.9, 0.26, 0.09)]
		"tractor":
			return [Color(0.82, 1.0, 0.82), Color(0.34, 0.95, 0.46), Color(0.13, 0.6, 0.24)]
		"warp":
			return [Color(0.92, 0.86, 1.0), Color(0.64, 0.44, 1.0), Color(0.36, 0.17, 0.82)]
		"station":
			return [Color(1.0, 0.94, 0.72), Color(1.0, 0.68, 0.26), Color(0.88, 0.38, 0.09)]
		"station_cyan":
			return [Color(0.84, 0.98, 1.0), Color(0.32, 0.82, 1.0), Color(0.11, 0.43, 0.94)]
		"eye":
			return [Color(0.8, 1.0, 0.98), Color(0.24, 0.9, 0.88), Color(0.09, 0.48, 0.58)]
		"cyan":
			return [Color(0.8, 0.98, 1.0), Color(0.3, 0.82, 0.95), Color(0.1, 0.45, 0.62)]
		"led_green":
			return [Color(0.85, 1.0, 0.8), Color(0.35, 0.95, 0.45), Color(0.14, 0.6, 0.25)]
		"led_red":
			return [Color(1.0, 0.82, 0.72), Color(1.0, 0.36, 0.26), Color(0.7, 0.14, 0.1)]
		_:
			return [Color(1.0, 0.96, 0.82), Color(1.0, 0.8, 0.4), Color(0.9, 0.45, 0.15)]

static func mixc(a: Color, b: Color, t: float) -> Color:
	return Color(a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t, a.a + (b.a - a.a) * t)

static func lighten(c: Color, t: float) -> Color:
	return mixc(c, WHITE, t)

static func darken(c: Color, t: float) -> Color:
	return mixc(c, Color(0.0, 0.0, 0.02), t)
