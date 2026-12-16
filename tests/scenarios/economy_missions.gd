extends RefCounted
## Screenshot scenario: station mission board at the home station with two accepted contracts
## (one advanced) and remaining deterministic offers including a bounty hunt.
##
##   tools\godot.cmd --path . --quit-after 400 res://tests/shot.tscn -- ^
##       --script=res://tests/scenarios/economy_missions.gd --frames=10 --size=1600x900 ^
##       --out=tests/reports/economy_missions.png

func setup(root: Node) -> void:
	var tree: SceneTree = root.get_tree()
	for i in 8:
		await tree.process_frame
	var sys := Game.system as StarSystem
	if sys == null or sys.station_list.is_empty():
		return
	var station := sys.station_list[0] as Vessel
	var inv := root.get("inventory") as Inventory
	var rep := root.get("reputation") as ReputationManager
	var missions := root.get("missions") as MissionManager
	if inv != null:
		inv.credits = 3150
		inv.add("ferrite_plate", 12)
		inv.add("medkit", 4)
	if rep != null:
		rep.set_rep("meridian", 180)
		rep.set_rep("rust", -40)
	var screen: MissionsScreen = null
	if root.has_method("open_station_screen"):
		screen = root.call("open_station_screen", station, "missions") as MissionsScreen
	if screen != null and missions != null:
		# Accept two offers so both columns are populated.
		var offers := missions.offers_for_station(station)
		if offers.size() >= 1:
			missions.accept_offer(offers[0] as Dictionary, station)
		if offers.size() >= 2:
			missions.accept_offer(offers[1] as Dictionary, station)
		# Advance an active contract slightly so the progress bar/text is meaningful.
		if missions.active.size() > 0:
			var m: Dictionary = missions.active[0]
			m["progress"] = maxi(1, int(m.get("goal", 1)) / 2)
		screen.status_text = "Accepted 2 contracts — see active contracts on the right."
		screen.status_kind = "good"
		screen.refresh()
		await tree.process_frame
	for i in 12:
		await tree.process_frame
