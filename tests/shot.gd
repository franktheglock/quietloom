extends Node
## Windowed screenshot tool (needs a display; never works with --headless).
##
##   tools\godot.cmd --path . --quit-after 5000 res://tests/shot.tscn -- \
##       --scene=res://src/main.tscn --frames=60 --out=user://shot.png
##
## Options (after the "--"):
##   --scene=PATH    .tscn instanced as a child (default res://src/main.tscn)
##   --script=PATH   GDScript with `func setup(root: Node) -> void` run after the scene is ready
##                   (it may await; use it to spawn ships, open screens, move the camera)
##   --frames=N      frames to wait before the first capture (default 60)
##   --shots=N       number of captures (default 1); --every=M frames between them (default 30)
##   --out=PATH      output file; with several shots, "_0", "_1"... are appended before ".png"
##   --size=WxH      window size (default 1600x900)
##   --quit=0        keep the window open after the last capture (default quits)
##
## Captures the root viewport, so HUD and screens are included. Prints the absolute path of each PNG.

var _frames := 60
var _shots := 1
var _every := 30
var _out := "user://shot.png"
var _quit := true

func _ready() -> void:
	var scene_path := "res://src/main.tscn"
	var script_path := ""
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--scene="):
			scene_path = a.substr(8)
		elif a.begins_with("--script="):
			script_path = a.substr(9)
		elif a.begins_with("--frames="):
			_frames = int(a.substr(9))
		elif a.begins_with("--shots="):
			_shots = maxi(1, int(a.substr(8)))
		elif a.begins_with("--every="):
			_every = maxi(1, int(a.substr(8)))
		elif a.begins_with("--out="):
			_out = a.substr(6)
		elif a.begins_with("--size="):
			var parts := a.substr(7).split("x")
			if parts.size() == 2:
				DisplayServer.window_set_size(Vector2i(int(parts[0]), int(parts[1])))
		elif a.begins_with("--quit="):
			_quit = int(a.substr(7)) != 0

	if not ResourceLoader.exists(scene_path):
		push_error("shot: no such scene " + scene_path)
		get_tree().quit(1)
		return
	var scene: Node = (load(scene_path) as PackedScene).instantiate()
	add_child(scene)
	await get_tree().process_frame

	if script_path != "":
		var s: GDScript = load(script_path)
		if s == null or not s.can_instantiate():
			push_error("shot: script does not compile: " + script_path)
			get_tree().quit(1)
			return
		var helper: Object = s.new()
		if helper.has_method("setup"):
			await helper.setup(scene)
		else:
			push_error("shot: script has no setup(root) function: " + script_path)

	for i in _frames:
		await get_tree().process_frame

	for i in _shots:
		await RenderingServer.frame_post_draw
		var img := get_viewport().get_texture().get_image()
		var p := _out
		if _shots > 1:
			p = p.trim_suffix(".png") + "_%d.png" % i
		var err := img.save_png(p)
		if err != OK:
			push_error("shot: cannot write %s (error %d)" % [p, err])
		else:
			print("SHOT ", ProjectSettings.globalize_path(p))
		if i < _shots - 1:
			for j in _every:
				await get_tree().process_frame
	if _quit:
		get_tree().quit(0)
