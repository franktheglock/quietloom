extends RefCounted
## Screenshot scenario: a powered outpost on a verdant planet surface at noon — core, solar
## panels, auto-miner on glowing ore veins, refiner, storage vault, lamp, turret, battery, wall
## and the player's ship parked on the landing pad.
##
##   tools\godot.cmd --path . --quit-after 500 res://tests/shot.tscn -- ^
##       --script=res://tests/scenarios/base_outpost_day.gd --frames=2 --size=1600x900 ^
##       --out=tests/reports/base_outpost_day.png

const Common := preload("res://tests/scenarios/base_scene_common.gd")

func setup(root: Node) -> void:
	var common: RefCounted = Common.new()
	await common.build(root, {"night": false})
