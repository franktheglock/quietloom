extends RefCounted
## Screenshot scenario: the BasePanel open over the outpost in build mode — power bar, module
## list with toggles/recipes, storage grid with bank <-> base transfer buttons and the build
## palette from data/base_parts.json.
##
##   tools\godot.cmd --path . --quit-after 500 res://tests/shot.tscn -- ^
##       --script=res://tests/scenarios/base_panel.gd --frames=2 --size=1600x900 ^
##       --out=tests/reports/base_panel.png

const Common := preload("res://tests/scenarios/base_scene_common.gd")

func setup(root: Node) -> void:
	var tree := root.get_tree()
	var common: RefCounted = Common.new()
	var ctx: Dictionary = await common.build(root, {"night": false})
	if ctx.is_empty():
		return
	var bases := ctx["bases"] as BaseManager
	var base := ctx["base"] as PlayerBase
	var inv := ctx["inv"] as Inventory
	var ofp := ctx["ofp"] as OnFootPlayer
	if bases == null or base == null or inv == null or ofp == null:
		return
	# Populate bank + base storage so the storage grid shows both sides and transfer buttons.
	inv.bank.clear()
	inv.add("ferrite_plate", 12)
	inv.add("ferrite_ore", 8)
	inv.add("copper_ore", 6)
	inv.add("silicate", 5)
	inv.add("biomass", 4)
	inv.add("sulfur", 3)
	inv.bank["titanium_ore"] = 4
	bases.transfer(inv, base, "ferrite_ore", 6)
	bases.transfer(inv, base, "ferrite_plate", 3)
	bases.transfer(inv, base, "silicate", 2)
	bases.transfer(inv, base, "biomass", 2)
	bases.transfer(inv, base, "sulfur", 1)
	# Open the panel from build mode so the palette column is visible.
	ofp.enter_build_mode("solar_panel")
	var panel_v: Variant = ofp.open_base_panel()
	if panel_v == null:
		# Fallback: open directly through the ScreenManager so the screenshot still renders.
		if Game.ui is ScreenManager:
			(Game.ui as ScreenManager).open("base", {"base_id": base.id, "build_mode": true, "selected_part": "solar_panel", "onfoot": ofp, "planet": ctx["planet"], "inventory": inv, "manager": bases})
	for i in 6:
		await tree.process_frame
