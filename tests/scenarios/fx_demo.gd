extends RefCounted
## Screenshot scenario for the FX layer: a scripted timeline of explosions (big ship + medium +
## small part pop), sparks, a shield ripple, a muzzle flash, lightning arcs, debris bursts, a
## shockwave ring and a warp flash in the arena around the player's ship. It builds up several
## overlapping effects of different ages and returns right after the final lightning/warp wave, so
## the capture delay (`--frames=`) selects how far the finale has evolved.
## Works with or without Fx already added to the world by main.gd (it reuses an existing Fx child of
## the world viewport, otherwise creates one).
##
##   tools\godot.cmd --path . --quit-after 400 res://tests/shot.tscn -- \
##       --script=res://tests/scenarios/fx_demo.gd --frames=2 --out=user://fx_demo.png

var _fx: Fx = null
var _tree: SceneTree = null

func setup(root: Node) -> void:
	_tree = root.get_tree()
	for i in 8:
		await _tree.process_frame
	# Deterministic High quality for the capture (in memory only, never saved to disk).
	Settings.set_value("gfx_preset", "High", false)
	Settings.set_value("particles", 1.0, false)
	Settings.set_value("debris", true, false)
	Settings.set_value("glow", true, false)
	Settings.set_value("shadows", true, false)
	_fx = _find_or_create_fx(root)
	_fx.sync_settings()
	await _timeline()

func _find_or_create_fx(root: Node) -> Fx:
	var wv: Node = root.get_node_or_null("WorldViewport")
	if wv == null:
		wv = root
	for c: Node in wv.get_children():
		if c is Fx:
			return c as Fx
	var fx := Fx.new()
	fx.name = "Fx"
	wv.add_child(fx)
	return fx

func _frames(n: int) -> void:
	for i in n:
		await _tree.process_frame

func _timeline() -> void:
	# Oldest layer: big ship explosion on the left + a debris burst with drift.
	_fx.explosion(Vector2(-470.0, -110.0), 2.5, Vector2(35.0, 4.0))
	_fx.debris(Vector2(560.0, -150.0), Vector2(-40.0, 10.0), 12, Color(0.92, 0.96, 1.0))
	await _frames(12)
	# Medium blast on the right, plus a shield ripple and a muzzle flash from the player ship.
	_fx.explosion(Vector2(440.0, 150.0), 1.0, Vector2(-18.0, -6.0))
	_fx.shield_hit(Vector2(70.0, 350.0), Vector2.DOWN)
	_fx.muzzle(Vector2(-100.0, 55.0), Vector2.RIGHT.rotated(-0.22), Color(1.0, 0.62, 0.25), 1.3)
	await _frames(14)
	# Upper-right blast, a cyan shockwave ring on the left, sparks and a warm debris burst.
	_fx.explosion(Vector2(540.0, 250.0), 1.5, Vector2(-25.0, -8.0))
	_fx.ring(Vector2(-610.0, 250.0), 160.0, Color(0.45, 1.35, 2.2, 0.9), 0.5)
	_fx.sparks(Vector2(-340.0, 210.0), Vector2.RIGHT, Color(0.4, 0.85, 1.0), 10)
	_fx.debris(Vector2(280.0, 90.0), Vector2(60.0, -20.0), 14, Color(1.0, 0.82, 0.55))
	await _frames(12)
	# Warp flash off to the right and the first lightning bolt.
	_fx.warp_flash(Vector2(660.0, -30.0))
	_fx.lightning(Vector2(240.0, -290.0), Vector2(-430.0, 70.0))
	_fx.explosion(Vector2(-120.0, 330.0), 0.7)
	await _frames(3)
	# Finale: a fresh lightning arc, orange sparks and a small pop near the ship.
	_fx.lightning(Vector2(-280.0, -250.0), Vector2(390.0, 30.0))
	_fx.sparks(Vector2(250.0, -270.0), Vector2(0.9, 0.25), Color(1.0, 0.6, 0.2), 14)
	_fx.sparks(Vector2(-620.0, -260.0), Vector2.DOWN, Color(1.0, 0.9, 0.6), 12)
