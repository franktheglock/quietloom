extends RefCounted
## Screenshot scenario: scanner channel in progress over the main station. The scenario pauses
## the tree once the channel reaches ~55% so the progress ring/pill stay frozen for the capture.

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
	var pos := st_center + Vector2(stand_off, 90.0)
	p.enter_system(sys.sid, pos, (st_center - pos).angle())
	var scanner := root.get("scanner") as Scanner
	if scanner == null:
		return
	scanner.auto_name = true
	var t_start := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t_start < 4000:
		await tree.process_frame
		if not scanner.current.is_empty():
			break
	if scanner.current.is_empty():
		return
	scanner.request_scan()
	while Time.get_ticks_msec() - t_start < 8000:
		await tree.process_frame
		if scanner.scan_progress >= 0.5:
			break
	tree.paused = true
