class_name Toast
extends RefCounted
## One HUD toast entry. Fed by Ev "toast" events ({text, kind}); kinds: info, good, warn, bad.

const LIFETIME := 3.8
const FADE_IN := 0.16
const FADE_OUT := 0.55

var text: String = ""
var kind: String = "info"
var age: float = 0.0
var lines: int = 1
var count: int = 1   # repeats of the same message fold into one line (xN)

const TYPE_CPS := 90.0   # typed-in reveal speed, characters per second

func _init(p_text: String = "", p_kind: String = "info") -> void:
	text = p_text
	kind = _clean_kind(p_kind)

static func _clean_kind(k: String) -> String:
	match k:
		"good", "warn", "bad", "info":
			return k
		_:
			return "info"

func color() -> Color:
	return UiTheme.kind_color(kind)

func is_expired() -> bool:
	return age >= LIFETIME

## 0..1 fade factor (fades in quickly, holds, fades out at the end).
func alpha() -> float:
	if age <= 0.0:
		return 0.0
	if age < FADE_IN:
		return age / FADE_IN
	var left := LIFETIME - age
	if left < FADE_OUT:
		return clampf(left / FADE_OUT, 0.0, 1.0)
	return 1.0

## 0..1 horizontal slide-in progress (0 = still offset to the right, 1 = settled).
func slide_in() -> float:
	var t := clampf(age / 0.22, 0.0, 1.0)
	return 1.0 - (1.0 - t) * (1.0 - t)

## Number of characters revealed so far (terminal type-in effect).
func revealed_chars() -> int:
	if count > 1 or UiTheme.motion() <= 0.0:
		return text.length()
	return mini(text.length(), int(age * TYPE_CPS) + 1)

## Re-arms a repeated message: keeps the line, bumps the counter and restarts its hold time.
func repeat() -> void:
	count += 1
	age = FADE_IN
