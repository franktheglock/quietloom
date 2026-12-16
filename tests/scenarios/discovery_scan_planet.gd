extends RefCounted
## Screenshot scenario: ship nose-on to a planet within sensor range; the scanner marker, the
## "R  Scan <planet>" pill and the signal trail HUD are visible. No scan is started.

func setup(root: Node) -> void:
	var tree := root.get_tree()
	await tree.process_frame
	await tree.process_frame
	var sys := Game.system as StarSystem
	if sys == null:
		return
	var p := Game.player as Player
	if p == null:
		return
	var entry: Dictionary = {}
	for e: Dictionary in sys.body_entries:
		if str(e.get("kind", "")) == "planet" and str(e.get("biome", "")) == "verdant":
			entry = e
			break
	if entry.is_empty():
		for e2: Dictionary in sys.body_entries:
			if str(e2.get("kind", "")) == "planet":
				entry = e2
				break
	if entry.is_empty():
		return
	var center: Vector2 = entry.get("center", Vector2.ZERO)
	var rad := float(entry.get("radius", 9000.0))
	var pos := center + Vector2(rad * 0.9, rad * 0.08)
	p.enter_system(sys.sid, pos, PI)
	var scanner := root.get("scanner") as Scanner
	if scanner != null:
		scanner.auto_name = true
	var cam := Game.camera as CameraRig
	for i in 260:
		await tree.process_frame
		if cam == null or cam.zoom.x >= 1.05:
			break
	for i in 30:
		await tree.process_frame
	var want_scan := false
	for a: String in OS.get_cmdline_user_args():
		if a == "--scan":
			want_scan = true
	if want_scan and scanner != null:
		var t_start := Time.get_ticks_msec()
		while Time.get_ticks_msec() - t_start < 4000:
			await tree.process_frame
			if not scanner.current.is_empty():
				break
		if not scanner.current.is_empty():
			scanner.request_scan()
			while Time.get_ticks_msec() - t_start < 8000:
				await tree.process_frame
				if scanner.scan_progress >= 0.5:
					break
			tree.paused = true
