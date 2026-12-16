extends RefCounted
## Screenshot scenario: in-flight HUD with the mission tracker panel (active contracts, progress,
## credits, system faction standing and pirate aggression) bottom-left.
##
##   tools\godot.cmd --path . --quit-after 400 res://tests/shot.tscn -- ^
##       --script=res://tests/scenarios/economy_hud_tracker.gd --frames=20 --size=1600x900 ^
##       --out=tests/reports/economy_hud_tracker.png

func setup(root: Node) -> void:
	var tree: SceneTree = root.get_tree()
	for i in 10:
		await tree.process_frame
	var sys := Game.system as StarSystem
	var player := Game.player as Player
	if sys == null or player == null or sys.station_list.is_empty():
		return
	var station := sys.station_list[0] as Vessel
	var inv := root.get("inventory") as Inventory
	var rep := root.get("reputation") as ReputationManager
	var missions := root.get("missions") as MissionManager
	if inv != null:
		inv.credits = 1840
		inv.add("ferrite_ore", 14)
		inv.add("ferrite_plate", 8)
	if rep != null:
		rep.set_rep("meridian", 160)
		rep.set_rep("rust", 35)
	# Move the player a little away from the station for a clean flight view.
	if player.vessel != null and is_instance_valid(player.vessel):
		player.place_ship(sys.main_station_pos + Vector2(1100.0, 420.0), -0.4)
		await tree.physics_frame
	if missions != null:
		var offers := missions.offers_for_station(station)
		for i in mini(3, offers.size()):
			var o: Dictionary = offers[i] as Dictionary
			missions.accept_offer(o, station)
			await tree.process_frame
		if missions.active.size() >= 1:
			var m0: Dictionary = missions.active[0]
			m0["progress"] = maxi(1, int(m0.get("goal", 1)) - 1)
		if missions.active.size() >= 2:
			var m1: Dictionary = missions.active[1]
			m1["progress"] = int(m1.get("goal", 1))
			m1["state"] = "ready"
		if missions.active.size() >= 3:
			var m2: Dictionary = missions.active[2]
			m2["progress"] = maxi(1, int(m2.get("goal", 1)) / 3)
		Ev.emit("mission_updated", {"mission_id": "", "mission": {}})
	# Hide toasts for a clean tracker screenshot.
	var hud := Game.hud as Hud
	if hud != null:
		hud.toasts.clear()
	for i in 20:
		await tree.process_frame
