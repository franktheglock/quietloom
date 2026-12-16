extends RefCounted
## Screenshot scenario: builder opened through Player.open_builder() with the shared-inventory
## EconomyAdapter attached; tier-2/3 blueprints are still locked in the palette, tier-1 parts are
## available. A small bank/credit balance is seeded so the cost/afford states are realistic.
##
##   tools\godot.cmd --path . --quit-after 300 res://tests/shot.tscn -- ^
##       --script=res://tests/scenarios/surface_builder_locked.gd --frames=10 --size=1600x900 ^
##       --out=tests/reports/surface_builder_locked.png

func setup(root: Node) -> void:
	var tree := root.get_tree()
	for i in 6:
		await tree.process_frame
	var inv := Inventory.current()
	if inv == null:
		return
	inv.bank.clear()
	inv.add("ferrite_plate", 10)
	inv.add("copper_wire", 6)
	inv.add("titanium_alloy", 2)
	inv.add("glass", 4)
	inv.add_credits(640)
	var player := Game.player as Player
	if player == null:
		return
	var scr := player.open_builder()
	if scr == null:
		return
	for i in 8:
		await tree.process_frame
	# Focus the forged palette's search/scroll at the top to show structure + locked entries.
	if scr is BuilderScreen:
		var pal: BuilderPalette = (scr as BuilderScreen).palette
		if pal != null:
			pal._on_tab_pressed("")
