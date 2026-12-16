extends RefCounted
## Screenshot scenario: the death screen shown after the player's Character is killed on foot.
##
##   tools\godot.cmd --path . --quit-after 900 res://tests/shot.tscn -- --arena=empty \
##       --script=res://tests/scenarios/onfoot_death.gd --frames=10 --size=1600x900 \
##       --out=C:/Users/Jayden/AppData/Local/Temp/opencode/shots/onfoot_death.png

func setup(root: Node) -> void:
	var tree: SceneTree = root.get_tree()
	for i in 6:
		await tree.physics_frame
	var pl: Player = Game.player as Player
	if pl == null:
		return
	var ok: bool = pl.enter_on_foot()
	await tree.physics_frame
	if not ok or pl.character == null:
		return
	pl.character.take_damage(500.0, "explosive")
	await tree.physics_frame
	await tree.process_frame
