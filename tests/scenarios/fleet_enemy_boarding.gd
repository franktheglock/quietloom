extends RefCounted
## Screenshot scenario: hostile pirates from a FleetDirector fleet board the player's vessel while
## the player is on foot inside its cut-away interior (boarding party + player character visible).
##
##   tools\godot.cmd --path . --quit-after 900 res://tests/shot.tscn -- ^
##       --script=res://tests/scenarios/fleet_enemy_boarding.gd --frames=10 --size=1600x900 ^
##       --out=tests/reports/fleet_enemy_boarding.png

var _tree: SceneTree = null

func _frames(n: int) -> void:
	for i in n:
		await _tree.process_frame

func setup(root: Node) -> void:
	_tree = root.get_tree()
	await _frames(10)
	if Game.world == null or Game.player == null:
		return
	var main := Game.main
	if main != null:
		var aid: Variant = main.get("director")
		if aid is AIDirector:
			(aid as AIDirector).auto_waves = false
			(aid as AIDirector).ambient_traders = false
		var fdv: Variant = main.get("fleet_director")
		if fdv is FleetDirector:
			(fdv as FleetDirector).auto_waves = false
	var player := Game.player as Player
	var pv: Vessel = player.vessel
	if pv == null:
		return
	var director: FleetDirector = null
	if main != null:
		var fv: Variant = main.get("fleet_director")
		if fv is FleetDirector:
			director = fv as FleetDirector
	if director == null:
		return
	var pc: Vector2 = Targeting.center(pv)
	var ef := director.spawn_fleet(1, C.TEAM_PIRATE)
	if ef.is_empty():
		return
	await _frames(1)
	var cv: Variant = ef.get("carrier", null)
	if cv is Vessel:
		_place(cv as Vessel, pc + Vector2(520.0, -80.0), PI)
	var offs: Array[Vector2] = [Vector2(220.0, -220.0), Vector2(260.0, 200.0), Vector2(120.0, -300.0)]
	var idx := 0
	for key: String in ["escorts", "drones"]:
		var lv: Variant = ef.get(key, [])
		if lv is Array:
			for vv: Variant in (lv as Array):
				if vv is Vessel and is_instance_valid(vv):
					_place(vv as Vessel, pc + offs[idx % offs.size()], PI)
					idx += 1
	# Breach the player's hull and spawn a hostile boarding party inside.
	var boarders := director.force_board(ef, pv, 2)
	await _frames(2)
	# Step out of the cockpit: real on-foot state inside the ship, cut-away interior visible.
	var entered := player.enter_on_foot()
	await _frames(4)
	if entered and player.character != null and is_instance_valid(player.character):
		var inter: ShipInterior = pv.get_interior()
		if inter != null:
			pv.interior_visible = true
			inter.hatches_enabled = true
			inter.visible_rooms.clear()
			for rid_v: Variant in inter.rooms:
				inter.visible_rooms[int(rid_v)] = true
			inter.mark_dirty()
		var cam := Game.camera as CameraRig
		if cam != null:
			cam.set_target(player.character, Player.ON_FOOT_CAMERA_RADIUS)
			cam.reset_zoom_nudge()
			cam._zoom_current = CameraRig.ON_FOOT_ZOOM
			cam.zoom = Vector2(CameraRig.ON_FOOT_ZOOM, CameraRig.ON_FOOT_ZOOM)
	# Freeze with the full cut-away interior visible for the screenshot.
	_tree.paused = true
	var standing := 0
	for b in boarders:
		if b != null and is_instance_valid(b) and b.alive:
			standing += 1
	print("fleet_enemy_boarding: boarders=%d alive=%d state=%s paused=%s player_state=%d" % [boarders.size(), standing, str(ef.get("state", "")), str(_tree.paused), player.state])

func _place(v: Vessel, center: Vector2, rot: float) -> void:
	if v == null or not is_instance_valid(v):
		return
	var com_v: Variant = v.stats.get("com", Vector2.ZERO)
	var com: Vector2 = com_v if com_v is Vector2 else Vector2.ZERO
	v.global_transform = Transform2D(rot, center - com.rotated(rot))
	v.linear_velocity = Vector2.ZERO
	v.angular_velocity = 0.0
	v.reset_physics_interpolation()
