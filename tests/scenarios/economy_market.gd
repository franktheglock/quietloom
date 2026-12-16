extends RefCounted
## Screenshot scenario: station market at the home station with a friendly Meridian standing,
## a populated Inventory bank/credits, a purchase already made (status line + shifted stock).
##
##   tools\godot.cmd --path . --quit-after 400 res://tests/shot.tscn -- ^
##       --script=res://tests/scenarios/economy_market.gd --frames=10 --size=1600x900 ^
##       --out=tests/reports/economy_market.png

func setup(root: Node) -> void:
	var tree: SceneTree = root.get_tree()
	for i in 8:
		await tree.process_frame
	var main := root
	var sys := Game.system as StarSystem
	if sys == null or sys.station_list.is_empty():
		return
	var station := sys.station_list[0] as Vessel
	var inv := root.get("inventory") as Inventory
	var rep := root.get("reputation") as ReputationManager
	if inv != null:
		inv.bank.clear()
		inv.add("ferrite_ore", 18)
		inv.add("ferrite_plate", 6)
		inv.add("copper_wire", 5)
		inv.add("medkit", 2)
		inv.add("fuel_cell", 3)
		inv.add("warp_fuel", 2)
		inv.add("circuits", 4)
		inv.credits = 2480
	if rep != null:
		rep.set_rep("meridian", 240)
		rep.set_rep("rust", -60)
		rep.set_rep("vael", 120)
	var screen: MarketScreen = null
	if main.has_method("open_station_screen"):
		screen = main.call("open_station_screen", station, "market") as MarketScreen
	if screen != null:
		screen.set_category("all")
		screen.buy_item("ferrite_plate", 2)
		screen.refresh()
		await tree.process_frame
	for i in 12:
		await tree.process_frame
