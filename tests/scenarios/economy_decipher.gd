extends RefCounted
## Screenshot scenario: Decipher / language panel with learned Loomtongue words, unread words,
## scanned ruin inscriptions with partial translations and the mystery progress line.
##
##   tools\godot.cmd --path . --quit-after 400 res://tests/shot.tscn -- ^
##       --script=res://tests/scenarios/economy_decipher.gd --frames=10 --size=1600x900 ^
##       --out=tests/reports/economy_decipher.png

func setup(root: Node) -> void:
	var tree: SceneTree = root.get_tree()
	for i in 8:
		await tree.process_frame
	var disc := root.get("discoveries") as Discoveries
	var lang := root.get("language") as LanguageManager
	var inv := root.get("inventory") as Inventory
	if disc == null or lang == null:
		return
	if inv != null:
		inv.credits = 1420
	disc.story_step = 3
	# Real ruin POI / glyph scans through Discoveries (emits the same discovery event the scanner does).
	var sites: Array = [
		{"id": "poi:0:41:ruins_0", "name": "Sunken Archive", "planet": "Home II", "glyph": false},
		{"id": "poi:0:41:glyph", "name": "Lantern Glyph", "planet": "Home II", "glyph": true},
		{"id": "poi:0:42:ruins_1", "name": "Moss-grown Cloister", "planet": "Home III", "glyph": false},
	]
	for s_v: Variant in sites:
		var s: Dictionary = s_v as Dictionary
		disc.register_scan({
			"id": str(s["id"]), "kind": "poi", "base_name": str(s["name"]), "system_id": 0,
			"meta": {"poi_kind": "ruins", "glyph": bool(s["glyph"]), "planet": str(s["planet"]), "biome": "verdant"},
		})
	lang.learn_word("lanternkeepers", "thread")
	lang.learn_word("lanternkeepers", "hold")
	lang.learn_word("lanternkeepers", "remember")
	lang.learn_word("vael", "aevo")
	lang.learn_word("vael", "shaen")
	lang.learn_word("korrun", "karr")
	var scr: DecipherScreen = null
	if root.has_method("open_decipher"):
		scr = root.call("open_decipher", {"species": "lanternkeepers"}) as DecipherScreen
	if scr != null:
		scr.set_species("lanternkeepers")
		await tree.process_frame
	for i in 12:
		await tree.process_frame
