extends RefCounted
## Milestone 8 screenshot scenario: HUD binding bar with part-art icons on the bound slots.
## Binds a few extra starter parts to demo slots so several icon types are visible at once
## (the real starter only binds the pulse laser to slot 1).
##
##   tools\godot.cmd --path . --quit-after 900 res://tests/shot.tscn -- --arena=empty ^
##       --script=res://tests/scenarios/polish_binding_bar.gd --frames=30 ^
##       --size=1600x900 --out=tests/reports/polish_binding_bar.png

func setup(root: Node) -> void:
	var tree: SceneTree = root.get_tree()
	for i: int in 10:
		await tree.process_frame
	var player: Player = Game.player as Player
	var hud: Hud = Game.hud as Hud
	if player == null or player.vessel == null or hud == null:
		return
	var v: Vessel = player.vessel
	v.linear_velocity = Vector2.ZERO
	v.angular_velocity = 0.0
	# Demo bindings (runtime only): 2 shield emitter, 3 reactor, 4 rcs, 5 sensor.
	var demo := {"shield_s": "part_2", "reactor_s": "part_3", "rcs": "part_4", "sensor": "part_5"}
	var bound := 0
	if v.design != null:
		for uid_v: Variant in v.design.parts:
			var p: Dictionary = v.design.parts[uid_v]
			var def_id := str(p.get("def", ""))
			if demo.has(def_id) and str(p.get("key", "")) == "":
				p["key"] = demo[def_id]
				bound += 1
	var slots: Array = hud.binding_slots(v)
	var parts_desc: Array[String] = []
	for i: int in slots.size():
		var arr: Array = slots[i]
		if not arr.is_empty():
			parts_desc.append("%d:%s" % [i + 1, str((arr[0] as Dictionary).get("def", ""))])
	print("polish_binding_bar: demo_bound=%d slots=%s" % [bound, ", ".join(parts_desc)])
	for i: int in 20:
		await tree.process_frame
