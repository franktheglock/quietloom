extends RefCounted
## Screenshot scenario: shared Inventory screen with a populated bank, gear levels, blueprint
## locks and ship cargo to transfer. Args after `--`: --tab=resources|craft|upgrades|blueprints.
##
##   tools\godot.cmd --path . --quit-after 300 res://tests/shot.tscn -- ^
##       --script=res://tests/scenarios/surface_inventory.gd --tab=resources --frames=8 --size=1600x900 ^
##       --out=tests/reports/surface_inventory_resources.png

func _arg(prefix: String, fallback: String) -> String:
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with(prefix):
			return a.substr(prefix.length())
	return fallback

func setup(root: Node) -> void:
	var tree := root.get_tree()
	for i in 6:
		await tree.process_frame
	var inv := Inventory.current()
	if inv == null:
		return
	var tab := _arg("--tab=", "resources")
	# Populate a realistic mid-game bank.
	inv.bank.clear()
	var stacks := {
		"ferrite_ore": 38, "silicate": 24, "carbon": 17, "copper_ore": 14, "titanium_ore": 9,
		"sulfur": 11, "water_ice": 6, "helium3": 4, "lumen_crystal": 3, "biomass": 22,
		"chitin": 5, "venom_sac": 2, "pearl": 1, "relic_shard": 1,
		"ferrite_plate": 12, "glass": 7, "copper_wire": 9, "titanium_alloy": 6,
		"carbon_fiber": 4, "circuits": 5, "lumen_lens": 2, "fuel_cell": 3, "warp_fuel": 2,
		"ammo_rounds": 40, "ammo_slugs": 12, "ammo_missiles": 3,
		"medkit": 3, "oxygen_can": 2, "hazard_cell": 2, "grenade_frag": 2, "grenade_smoke": 1,
	}
	for k_v: Variant in stacks:
		inv.add(str(k_v), int(stacks[k_v]))
	inv.add_credits(4860)
	inv.set_gear_level("mining_laser", 2)
	inv.set_gear_level("harvest_gauntlet", 1)
	inv.set_gear_level("o2_tank", 1)
	inv.set_gear_level("cargo_rack", 2)
	inv.set_gear_level("suit_plating", 1)
	# Unlock one tier-2 part so the Blueprints tab shows both states; leave the rest locked.
	inv.unlock_blueprint("warp_drive")
	inv.unlock_blueprint("cargo_l")
	# Ship cargo so the Transfer button is enabled in the header.
	if Game.player != null and is_instance_valid(Game.player):
		var pv: Vessel = (Game.player as Player).vessel
		if pv != null and is_instance_valid(pv):
			pv.cargo.clear()
			if int(pv.stats.get("cargo_cap", 0.0)) < 40.0:
				pv.stats["cargo_cap"] = 40.0
			pv.add_cargo("ferrite_ore", 8)
			pv.add_cargo("biomass", 6)
			pv.add_cargo("circuits", 2)
	var screen: InventoryScreen = null
	if Game.ui is ScreenManager:
		screen = (Game.ui as ScreenManager).open("inventory", {"inventory": inv, "tab": tab}) as InventoryScreen
	if screen != null:
		screen.open_tab(tab)
		screen.set_scroll(0.0)
		if tab == "blueprints":
			# Scroll so both unlocked tier-1 parts and the first locked tier-2 parts are visible.
			var y := 0.0
			var target_scroll := 0.0
			for row_v: Variant in screen._rows:
				var row: Dictionary = row_v
				if str(row.get("type", "")) == "part_row" and not bool(row.get("unlocked", false)):
					target_scroll = maxf(0.0, y - 190.0)
					break
				y += float(row.get("h", 0.0))
			screen.set_scroll(target_scroll)
		for i in 6:
			await tree.process_frame
