extends RefCounted
## Screenshot scenario: completes a real station scan with the NamePrompt modal enabled so the
## "You discovered: <name>" naming modal is visible over the paused world.

func setup(root: Node) -> void:
	var tree := root.get_tree()
	await tree.process_frame
	await tree.process_frame
	var sys := Game.system as StarSystem
	if sys == null or sys.station_list.is_empty():
		return
	var p := Game.player as Player
	if p == null:
		return
	var st := sys.station_list[0] as Vessel
	var st_center := Targeting.center(st)
	var st_rad := Targeting.radius(st)
	var stand_off := st_rad + 640.0
	var pos := st_center + Vector2(stand_off, 60.0)
	p.enter_system(sys.sid, pos, (st_center - pos).angle())
	var scanner := root.get("scanner") as Scanner
	if scanner == null:
		return
	scanner.auto_name = false
	var t_start := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t_start < 4000:
		await tree.process_frame
		var sc := root.get("scanner") as Scanner
		if sc != null and not sc.current.is_empty() and not sc.scanning:
			break
		if tree.paused:
			break
	if scanner.current.is_empty():
		return
	scanner.request_scan()
	while Time.get_ticks_msec() - t_start < 8000:
		await tree.process_frame
		if tree.paused:
			break
	# Give the modal one more frame to lay out its text field before the capture.
	await tree.process_frame
	await tree.process_frame
