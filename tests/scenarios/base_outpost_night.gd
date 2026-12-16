extends RefCounted
## Screenshot scenario: the same outpost at midnight — lamp glow + PointLight2D lighting, emissive
## core/reactor-style LEDs, emissive progress bars and the ship parked on the pad.
##
##   tools\godot.cmd --path . --quit-after 500 res://tests/shot.tscn -- ^
##       --script=res://tests/scenarios/base_outpost_night.gd --frames=2 --size=1600x900 ^
##       --out=tests/reports/base_outpost_night.png

const Common := preload("res://tests/scenarios/base_scene_common.gd")

func setup(root: Node) -> void:
	var common: RefCounted = Common.new()
	await common.build(root, {"night": true})
