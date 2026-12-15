extends RefCounted
## Core smoke tests: data tables are well-formed, core singletons work, save round-trips.

class DummyProvider:
	extends RefCounted
	var loaded: Dictionary = {}
	func save_data() -> Dictionary:
		return {"a": 1, "b": [1, 2, {"c": "x"}], "f": 2.5, "n": null, "t": true}
	func load_data(d: Dictionary) -> void:
		loaded = d

func run(t: TestCtx) -> void:
	# --- data tables ---
	t.gt(DB.parts.size(), 50, "parts table loaded")
	t.gt(DB.weapons.size(), 8, "weapons table loaded")
	t.gt(DB.mods.size(), 12, "mods table loaded")
	t.gt(DB.resources.size(), 30, "resources table loaded")
	t.gt(DB.tile_by_key.size(), 50, "tiles table loaded")

	var required := ["name", "cat", "size", "mass", "hp", "cost", "tier", "interior", "art"]
	for id: String in DB.parts:
		var p := DB.part(id)
		for k: String in required:
			t.ok(p.has(k), "part %s has field %s" % [id, k])
		t.ok(p["size"] is Array and p["size"].size() == 2, "part %s size is [w,h]" % id)
		for r: String in p["cost"]:
			t.ok(not DB.res(r).is_empty(), "part %s cost resource %s exists" % [id, r])
		if p.has("weapon"):
			t.ok(not DB.weapon(p["weapon"]).is_empty(), "part %s weapon %s exists" % [id, p["weapon"]])
		if p.has("mods"):
			pass
	for id: String in DB.weapons:
		var w := DB.weapon(id)
		t.ok(w.has("dmg") and w.has("rate") and w.has("speed"), "weapon %s has dmg/rate/speed" % id)
		var ammo: Variant = w.get("ammo")
		if ammo != null:
			t.ok(not DB.res(str(ammo)).is_empty(), "weapon %s ammo %s exists" % [id, str(ammo)])
	for id: String in DB.mods:
		var m := DB.mod(id)
		t.ok(str(m.get("effect", "")) != "", "mod %s has an effect" % id)
		for r: String in m.get("cost", {}):
			t.ok(not DB.res(r).is_empty(), "mod %s cost resource %s exists" % [id, r])
	for i in DB.tiles.size():
		if i > 0 and not DB.tiles[i].is_empty():
			t.ok(DB.tiles[i].has("key") and DB.tiles[i].has("flags_mask"), "tile %d has key and flags" % i)
			for r: String in DB.tiles[i].get("drop", {}):
				t.ok(not DB.res(r).is_empty(), "tile %d drop resource %s exists" % [i, r])
	t.eq(DB.tile_id("empty"), 0, "unknown tile key is 0")
	t.ok((DB.tile_flags(DB.tile_id("rock")) & C.T_SOLID) != 0, "rock is solid")
	t.ok((DB.tile_flags(DB.tile_id("grass")) & C.T_FLOOR) != 0, "grass is floor")
	t.ok(DB.part("nope").is_empty(), "unknown part is empty")

	# --- input ---
	for a: String in Keys.actions():
		t.ok(InputMap.has_action(a), "input action %s exists" % a)

	# --- events ---
	var got: Array = []
	var cb := func(d: Dictionary) -> void: got.append(d)
	Ev.on("test_event", cb)
	Ev.emit("test_event", {"x": 1})
	Ev.off("test_event", cb)
	Ev.emit("test_event", {"x": 2})
	t.eq(got.size(), 1, "event handler called once")

	# --- save round trip ---
	var slot := "test_tmp_%d" % (Time.get_ticks_usec() % 100000)
	var prov := DummyProvider.new()
	Save.register(prov, "test/dummy")
	t.ok(Save.save_game(slot, "test"), "save_game succeeds")
	t.ok(Save.has_save(slot), "save file exists")
	prov.loaded = {}
	t.ok(Save.load_game(slot), "load_game succeeds")
	t.eq(prov.loaded.get("b"), [1.0, 2.0, {"c": "x"}], "loaded data matches (JSON numbers load as floats)")
	t.eq(Save.check({"v": Vector2.ZERO}), "root.v (Vector2)", "check() reports non-JSON values")
	t.eq(Save.check({"a": [1, "x", null]}), "", "check() accepts JSON values")

	# second save creates the .bak; a corrupted main file must fall back to it
	t.ok(Save.save_game(slot, "test"), "second save_game succeeds")
	var p := Save.path(slot)
	t.ok(FileAccess.file_exists(p + ".bak"), "backup file exists")
	var text := FileAccess.get_file_as_string(p)
	var f := FileAccess.open(p, FileAccess.WRITE)
	f.store_string(text.replace("\"a\":1", "\"a\":2"))
	f.close()
	prov.loaded = {}
	t.ok(Save.load_game(slot), "corrupt save falls back to backup")
	t.eq(int(prov.loaded.get("a", -1)), 1, "backup content is intact")
	Save.unregister("test/dummy")
	Save.delete_save(slot)
	t.ok(not Save.has_save(slot), "delete_save removes the save")
	t.ok(not Save.load_game(slot), "loading a missing save fails cleanly")
