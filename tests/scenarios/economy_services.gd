extends RefCounted
## Screenshot scenario: station services hub. Optional arg after `--`: --tab=shipyard|hangar|crew|bar
## (default shipyard shows repair + shipyard blueprints with friendly standing discount).
##
##   tools\godot.cmd --path . --quit-after 400 res://tests/shot.tscn -- ^
##       --script=res://tests/scenarios/economy_services.gd --tab=shipyard --frames=10 --size=1600x900 ^
##       --out=tests/reports/economy_services.png

func _arg(prefix: String, fallback: String) -> String:
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with(prefix):
			return a.substr(prefix.length())
	return fallback

func setup(root: Node) -> void:
	var tree: SceneTree = root.get_tree()
	for i in 8:
		await tree.process_frame
	var sys := Game.system as StarSystem
	var player := Game.player as Player
	if sys == null or sys.station_list.is_empty() or player == null:
		return
	var station := sys.station_list[0] as Vessel
	var inv := root.get("inventory") as Inventory
	var rep := root.get("reputation") as ReputationManager
	var services := root.get("services") as StationServices
	if inv != null:
		inv.credits = 3620
		inv.add("ferrite_plate", 8)
		inv.add("circuits", 3)
	if rep != null:
		rep.set_rep("meridian", 320)
		rep.set_rep("rust", -20)
	if services != null:
		services.crew_roster_data.clear()
		services.crew_roster_data.append({"name": "Mira Sol", "role": "Engineer", "station_key": Factions.station_key(sys.sid, 0), "hired_at": 0.0})
	# Lightly damage the ship / drain fuel so the shipyard repair quote has content.
	if player.vessel != null and is_instance_valid(player.vessel):
		var v: Vessel = player.vessel
		for uid_v: Variant in v.design.parts:
			var uid := int(uid_v)
			if v.part_hp_max(uid) >= 40.0:
				v.hp[uid] = maxf(1.0, v.part_hp_max(uid) - 22.0)
				break
		var cap := float(v.stats.get("fuel_cap", 0.0))
		if cap > 10.0:
			v.fuel = cap * 0.45
	var tab := _arg("--tab=", "shipyard")
	var scr: ServicesScreen = null
	if root.has_method("open_station_screen"):
		scr = root.call("open_station_screen", station, tab) as ServicesScreen
	if scr != null:
		scr.open_tab(tab)
		await tree.process_frame
	for i in 12:
		await tree.process_frame
