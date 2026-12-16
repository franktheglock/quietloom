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
