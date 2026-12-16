class_name BuilderBar
extends Control
## Thin horizontal bar used for the four thruster bars in the stats panel.

var value: float = 0.0
var max_value: float = 1.0
var fill_color: Color = BuilderTheme.ACCENT

func _init() -> void:
	custom_minimum_size = Vector2(60, 12)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_SHRINK_CENTER
	mouse_filter = Control.MOUSE_FILTER_IGNORE

func set_bar(v: float, m: float, col: Color = BuilderTheme.ACCENT) -> void:
	value = v
	max_value = maxf(m, 0.0001)
	fill_color = col
	queue_redraw()

func _draw() -> void:
	var w := size.x
	var h := size.y
	draw_rect(Rect2(0, 0, w, h), Color(0.03, 0.05, 0.08, 0.95))
	var frac := clampf(value / max_value, 0.0, 1.0)
	if frac > 0.0:
		var fw := maxf(2.0, (w - 2.0) * frac)
		draw_rect(Rect2(1.0, 1.0, fw, h - 2.0), fill_color)
		draw_rect(Rect2(1.0, 1.0, fw, 2.0), fill_color.lightened(0.35))
	draw_rect(Rect2(0.5, 0.5, w - 1.0, h - 1.0), Color(0.16, 0.24, 0.32, 0.9), false, 1.0)
