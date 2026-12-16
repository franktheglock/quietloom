extends RefCounted
## Lead integration check: real main scene, pirate wave in view, a few seconds of live combat.
##   tools\godot.cmd --path . --quit-after 2000 res://tests/shot.tscn -- --scene=res://src/main.tscn \
##       --script=res://tests/scenarios/lead_combat_demo.gd --frames=30 --shots=3 --every=70 \
##       --out=user://lead_combat.png

var _tree: SceneTree = null

func _frames(n: int) -> void:
	for i in n:
		await _tree.process_frame

func setup(root: Node) -> void:
	_tree = root.get_tree()
	await _frames(10)
	var pv: Variant = Game.player.get("vessel") if Game.player != null else null
	if not (pv is Vessel) or Game.director == null:
		print("LEAD_DEMO: no player vessel or director")
		return
	var player_vessel: Vessel = pv
	player_vessel.stats["sensor_range"] = 1800.0
	# Give the player a ready gun on slot 1 so the fight is two-sided.
	for uid_v: Variant in player_vessel.design.parts.keys():
		var p: Dictionary = player_vessel.design.parts[uid_v]
		if str(DB.part(str(p.get("def", ""))).get("weapon", "")) != "":
			p["key"] = "part_1"
			break
	player_vessel.rebuild()
	Game.director.auto_waves = false
	var wave: Array = Game.director.spawn_wave(5, C.TEAM_PIRATE)
	var pcenter: Vector2 = Targeting.center(player_vessel)
	var offsets: Array[Vector2] = [Vector2(420, -90), Vector2(560, 190), Vector2(250, 260), Vector2(510, -250), Vector2(330, 60)]
	for i in wave.size():
		var v: Vessel = wave[i]
		if is_instance_valid(v):
			v.global_position = pcenter + offsets[i % offsets.size()]
			v.linear_velocity = Vector2.ZERO
	Input.action_press("fire")
	print("LEAD_DEMO: wave spawned, %d vessels, combat=%s projectiles=%s" % [wave.size(), str(Game.combat != null), str(Game.projectiles != null)])
