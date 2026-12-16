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
		"hull":
			s = {"base": Color(0.776, 0.812, 0.851), "light": Color(0.925, 0.949, 0.973), "dark": Color(0.565, 0.62, 0.686), "deep": Color(0.345, 0.396, 0.471)}
		"dark":
			s = {"base": Color(0.353, 0.4, 0.471), "light": Color(0.557, 0.612, 0.686), "dark": Color(0.227, 0.267, 0.333), "deep": Color(0.129, 0.157, 0.212)}
		"engine":
			s = {"base": Color(0.886, 0.471, 0.173), "light": Color(1.0, 0.698, 0.369), "dark": Color(0.627, 0.29, 0.094), "deep": Color(0.361, 0.157, 0.047)}
		"power":
			s = {"base": Color(0.937, 0.761, 0.227), "light": Color(1.0, 0.914, 0.549), "dark": Color(0.651, 0.486, 0.11), "deep": Color(0.369, 0.267, 0.047)}
		"defense":
			s = {"base": Color(0.247, 0.494, 0.839), "light": Color(0.522, 0.725, 1.0), "dark": Color(0.141, 0.314, 0.604), "deep": Color(0.067, 0.165, 0.341)}
		"control":
			s = {"base": Color(0.18, 0.702, 0.651), "light": Color(0.494, 0.91, 0.863), "dark": Color(0.09, 0.431, 0.404), "deep": Color(0.043, 0.231, 0.22)}
		"cargo":
			s = {"base": Color(0.529, 0.596, 0.239), "light": Color(0.741, 0.816, 0.42), "dark": Color(0.333, 0.384, 0.129), "deep": Color(0.176, 0.208, 0.063)}
		"weapon":
			s = {"base": Color(0.839, 0.286, 0.294), "light": Color(1.0, 0.549, 0.498), "dark": Color(0.541, 0.149, 0.161), "deep": Color(0.29, 0.071, 0.082)}
		"utility":
			s = {"base": Color(0.298, 0.706, 0.357), "light": Color(0.608, 0.914, 0.561), "dark": Color(0.157, 0.443, 0.2), "deep": Color(0.071, 0.231, 0.106)}
		"crew":
			s = {"base": Color(0.906, 0.863, 0.761), "light": Color(1.0, 0.973, 0.902), "dark": Color(0.639, 0.58, 0.451), "deep": Color(0.365, 0.322, 0.235)}
		"logic":
			s = {"base": Color(0.812, 0.31, 0.816), "light": Color(1.0, 0.616, 0.949), "dark": Color(0.502, 0.153, 0.518), "deep": Color(0.259, 0.071, 0.271)}
		"station":
			s = {"base": Color(0.455, 0.502, 0.604), "light": Color(0.667, 0.714, 0.8), "dark": Color(0.278, 0.318, 0.416), "deep": Color(0.145, 0.173, 0.235)}
		"glass":
			s = {"base": Color(0.333, 0.788, 0.886), "light": Color(0.753, 0.957, 1.0), "dark": Color(0.145, 0.494, 0.6), "deep": Color(0.059, 0.255, 0.329)}
		_:
			s = {"base": Color(0.612, 0.663, 0.722), "light": Color(0.878, 0.906, 0.937), "dark": Color(0.353, 0.4, 0.478), "deep": Color(0.176, 0.208, 0.267)}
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
