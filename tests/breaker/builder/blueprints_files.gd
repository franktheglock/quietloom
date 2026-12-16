extends RefCounted
## Breaker (builder): Blueprints file storage API (save/list/load/delete/export/import).

const U := preload("res://tests/breaker/builder/util.gd")
const PFX := "zzbrk_bp_"

func _cleanup() -> void:
	for e: Dictionary in Blueprints.list():
		var nm := str(e.get("name", ""))
		if nm.begins_with(PFX):
			Blueprints.delete(nm)

func _design(nm: String, kind: String = "ship", n_hull: int = 2) -> ShipDesign:
	var d := ShipDesign.new()
	d.name = nm
	d.kind = kind
	d.paint = 3
	d.meta = {"author": "breaker", "v": [1, 2.5, true, null]}
	d.add_part("cockpit", Vector2i(0, 0), 0)
	for i in n_hull:
		d.add_part("hull", Vector2i(1 + i, 0), 0)
	var w := d.add_part("wpn_pulse", Vector2i(0, 2), 1)
	d.parts[w]["mods"] = [{"id": "overcharge", "n": 2}, {"id": "homing", "n": 1}]
	d.parts[w]["key"] = "part_3"
	d.parts[w]["toggle"] = true
	d.parts[w]["channel"] = "enemy_near"
	d.parts[w]["paint"] = 6
	var s := d.add_part("logic_sensor", Vector2i(2, 2), 0)
	d.parts[s]["custom"] = {"type": "enemy_in_range", "op": "<", "value": 600, "channel": "enemy_near"}
	return d

func run(t: TestCtx) -> void:
	await t.step(1)
	_cleanup()
	_test_basic_roundtrip(t)
	_test_list_and_delete(t)
	_test_conflicts(t)
	_test_weird_names(t)
	_test_stem_collisions(t)
	_test_corrupt_files(t)
	_test_large_design(t)
	_test_share_strings(t)
	_test_safe_stem(t)
	_cleanup()
	var left := 0
	for e: Dictionary in Blueprints.list():
		if str(e.get("name", "")).begins_with(PFX):
			left += 1
	t.eq(left, 0, "all breaker blueprints were cleaned up")

func _test_basic_roundtrip(t: TestCtx) -> void:
	var nm := PFX + "basic"
	var d := _design(nm, "ship", 3)
	var dd := d.to_dict()
	t.ok(Blueprints.save(d), "save returns true")
	t.ok(Blueprints.exists(nm), "exists true after save")
	var before := int(Time.get_unix_time_from_system())
	var entries: Array[Dictionary] = Blueprints.list()
	var found: Dictionary = {}
	for e: Dictionary in entries:
		if str(e.get("name", "")) == nm:
			found = e
	t.ok(not found.is_empty(), "list contains saved blueprint")
	if not found.is_empty():
		t.eq(str(found.get("kind", "")), "ship", "list entry kind")
		t.eq(int(found.get("parts", -1)), d.part_count(), "list entry part count")
		var saved_t := int(found.get("saved", -1))
		t.ok(saved_t >= before - 120 and saved_t <= before + 10, "list entry saved timestamp plausible (%d vs %d)" % [saved_t, before])
		for k: String in ["name", "kind", "parts", "saved"]:
			t.ok(found.has(k), "list entry has key %s" % k)
	var loaded := Blueprints.load_blueprint(nm)
	t.ok(loaded != null, "load_blueprint returns a design")
	if loaded != null:
		var ld := loaded.to_dict()
		t.eq(ld, dd, "file round-trip is exact (mods order, custom, key, toggle, channel, meta)")
		t.eq(U.geometry_problem(loaded), "", "loaded design geometry")
		U.check_stats(t, loaded.compute_stats(), U.expected_stats(loaded), "loaded design stats")
	t.ok(loaded != null and str(loaded.name) == nm, "loaded name preserved")
	# Ensure the file really is JSON under user://blueprints/.
	var path := Blueprints.path_for(nm)
	t.ok(path.begins_with("user://blueprints/") and path.ends_with(".json"), "blueprint path in user://blueprints/ (%s)" % path)
	t.ok(FileAccess.file_exists(path), "blueprint file exists on disk")
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	t.ok(parsed is Dictionary, "blueprint file is a JSON object")
	# save(null) refuses.
	t.ok(not Blueprints.save(null), "save(null) returns false")
	# Overwriting the same name with modified content.
	var d2 := d.clone()
	d2.add_part("hull", Vector2i(9, 9), 0)
	t.ok(Blueprints.save(d2), "save over existing name returns true")
	var loaded2 := Blueprints.load_blueprint(nm)
	t.ok(loaded2 != null, "load after overwrite")
	if loaded2 != null:
		t.eq(loaded2.to_dict(), d2.to_dict(), "overwritten blueprint has the new content")
	var count_nm := 0
	for e: Dictionary in Blueprints.list():
		if str(e.get("name", "")) == nm:
			count_nm += 1
	t.eq(count_nm, 1, "overwrite does not duplicate the list entry")
	Blueprints.delete(nm)

func _test_list_and_delete(t: TestCtx) -> void:
	var names: Array[String] = [PFX + "list_a", PFX + "list_b", PFX + "list_c"]
	for nm: String in names:
		t.ok(Blueprints.save(_design(nm, "drone", 1)), "save %s" % nm)
	var listed: Array[String] = []
	for e: Dictionary in Blueprints.list():
		var nm := str(e.get("name", ""))
		if names.has(nm):
			listed.append(nm)
	t.eq(listed.size(), 3, "list shows all three saved blueprints")
	var sorted_copy := names.duplicate()
	sorted_copy.sort()
	t.eq(listed, sorted_copy, "list order is sorted by file stem")
	t.ok(Blueprints.delete(PFX + "list_b"), "delete existing returns true")
	t.ok(not Blueprints.exists(PFX + "list_b"), "deleted blueprint no longer exists")
	t.ok(not Blueprints.delete(PFX + "list_b"), "delete missing returns false")
	t.ok(Blueprints.load_blueprint(PFX + "list_b") == null, "load deleted returns null")
	t.ok(not FileAccess.file_exists(Blueprints.path_for(PFX + "list_b")), "deleted file removed from disk")
	# Missing / empty names.
	for bad: String in ["", "   ", "\t\n", PFX + "never_saved", PFX + "list_a.json"]:
		t.ok(Blueprints.load_blueprint(bad) == null, "load_blueprint('%s') null" % bad.c_escape())
	t.ok(not Blueprints.delete(""), "delete('') false")
	t.ok(not Blueprints.delete(PFX + "never_saved"), "delete missing false")
	t.ok(not Blueprints.exists(PFX + "never_saved"), "exists missing false")
	Blueprints.delete(PFX + "list_a")
	Blueprints.delete(PFX + "list_c")

func _test_conflicts(t: TestCtx) -> void:
	var nm := PFX + "conflict"
	var d := _design(nm)
	t.ok(Blueprints.save(d), "save conflict base")
	t.ok(not Blueprints.conflicts_with_saved(d, nm), "identical design does not conflict")
	var same_diff_name := d.clone()
	same_diff_name.name = "other name"
	t.ok(not Blueprints.conflicts_with_saved(same_diff_name, nm), "identical content under another name does not conflict")
	var changed := d.clone()
	changed.parts[int(changed.parts.keys()[0])]["paint"] = 7
	t.ok(Blueprints.conflicts_with_saved(changed, nm), "changed content conflicts with saved blueprint")
	t.ok(not Blueprints.conflicts_with_saved(changed, PFX + "not_saved"), "no conflict when nothing is saved")
	t.ok(not Blueprints.conflicts_with_saved(null, nm), "null design never conflicts")
	Blueprints.delete(nm)

func _test_weird_names(t: TestCtx) -> void:
	var weird: Array[String] = [
		PFX + "with space",
		PFX + "with-dash",
		PFX + "path/sep",
		PFX + "../escape",
		PFX + "back\\slash",
		PFX + "colon:star*question?quote\"lt<gt>pipe|",
		PFX + "Ünïcødé ✦",
		PFX + "CON",
		"CON",
		"prn",
		"NUL",
		"COM1",
		"LPT9",
		"AUX",
		PFX + "  padded  ",
		PFX + "x".repeat(48),
		PFX + "tab\tname",
	]
	for nm: String in weird:
		var d := _design(nm, "station", 1)
		var ok_save := Blueprints.save(d)
		t.ok(ok_save, "save weird name '%s'" % nm.c_escape())
		var path := Blueprints.path_for(nm)
		var stem := path.get_file().get_basename()
		t.ok(stem != "." and stem != ".." and not stem.is_empty(), "weird name '%s' has a safe stem '%s'" % [nm.c_escape(), stem])
		t.ok(path.begins_with("user://blueprints/") and not path.contains(".."), "weird name '%s' stays inside blueprints dir" % nm.c_escape())
		var loaded := Blueprints.load_blueprint(nm)
		t.ok(loaded != null, "weird name '%s' loads back" % nm.c_escape())
		if loaded != null:
			t.eq(loaded.part_count(), d.part_count(), "weird name '%s' part count" % nm.c_escape())
			t.eq(loaded.to_dict().get("parts", []), d.to_dict().get("parts", []), "weird name '%s' parts intact" % nm.c_escape())
		t.ok(Blueprints.exists(nm), "weird name '%s' exists" % nm.c_escape())
	# Cleanup by our prefix plus the reserved names we touched (they live under _CON.json etc.).
	for nm: String in weird:
		Blueprints.delete(nm)
	for stem_name: String in ["_CON", "_prn", "_NUL", "_COM1", "_LPT9", "_AUX"]:
		var p := "user://blueprints/%s.json" % stem_name
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(p))
	# Empty name saves under Untitled and loads under that name.
	var blank_name := ShipDesign.new()
	blank_name.add_part("hull", Vector2i(0, 0), 0)
	t.ok(Blueprints.save(blank_name), "save design with empty name")
	t.eq(Blueprints.safe_file_stem(""), "Untitled", "empty name maps to the Untitled stem")
	t.ok(Blueprints.path_for("").begins_with(Blueprints.DIR + "Untitled__"), "empty name path sits under the blueprints dir")
	var bl := Blueprints.load_blueprint("Untitled")
	t.ok(bl != null and bl.part_count() == 1, "empty-name design loads via Untitled")
	# Do not delete a pre-existing user "Untitled" blueprint silently: only delete what we wrote.
	Blueprints.delete("Untitled")

func _test_stem_collisions(t: TestCtx) -> void:
	# BUG 1: names longer than 48 chars share a truncated file stem and silently overwrite.
	var n1 := PFX + "L" + "y".repeat(45) + "1"
	var n2 := PFX + "L" + "y".repeat(45) + "2"
	t.ok(n1.length() > Blueprints.MAX_NAME_LEN and n2.length() > Blueprints.MAX_NAME_LEN, "long names exceed MAX_NAME_LEN (caller-supplied ShipDesign.name)")
	t.eq(Blueprints.safe_file_stem(n1), Blueprints.safe_file_stem(n2), "long names share a truncated stem")
	var d1 := _design(n1, "ship", 1)
	var d2 := _design(n2, "ship", 4)
	t.ok(Blueprints.save(d1), "save long name 1")
	t.ok(Blueprints.save(d2), "save long name 2")
	var l1 := Blueprints.load_blueprint(n1)
	var l2 := Blueprints.load_blueprint(n2)
	t.ok(l1 != null and l1.to_dict() == d1.to_dict(), "BUG: long name 1 keeps its own content after saving long name 2 (loaded '%s', %d parts)" % [str(l1.name) if l1 != null else "null", l1.part_count() if l1 != null else -1])
	t.ok(l2 != null and l2.to_dict() == d2.to_dict(), "long name 2 loads its own content")
	t.ok(not Blueprints.exists(n1) or (l1 != null and l1.name == n1), "BUG: exists/load agree for long name 1 (exists=%s)" % str(Blueprints.exists(n1)))
	Blueprints.delete(n2)
	Blueprints.delete(n1)
	# BUG 2: names that sanitise to the same stem within 48 chars collide ("/", "_", etc.).
	var sa := PFX + "c/d"
	var sb := PFX + "c_d"
	t.eq(Blueprints.safe_file_stem(sa), Blueprints.safe_file_stem(sb), "sanitised names share a stem")
	var da := _design(sa, "ship", 1)
	var db := _design(sb, "ship", 5)
	t.ok(Blueprints.save(da), "save name with slash")
	t.ok(Blueprints.save(db), "save name with underscore")
	var la := Blueprints.load_blueprint(sa)
	var lb := Blueprints.load_blueprint(sb)
	t.ok(la != null and la.to_dict() == da.to_dict(), "BUG: name 'c/d' still loads its own design after saving 'c_d' (got '%s', %d parts)" % [str(la.name) if la != null else "null", la.part_count() if la != null else -1])
	t.ok(lb != null and lb.to_dict() == db.to_dict(), "name 'c_d' loads its own content")
	# And saving under the second name silently overwrote the first: list shows only one of them.
	var both := 0
	for e: Dictionary in Blueprints.list():
		var nm := str(e.get("name", ""))
		if nm == sa or nm == sb:
			both += 1
	t.eq(both, 2, "BUG: both colliding blueprints are listed (got %d)" % both)
	Blueprints.delete(sb)
	Blueprints.delete(sa)

func _test_corrupt_files(t: TestCtx) -> void:
	var dir_abs := ProjectSettings.globalize_path(Blueprints.DIR)
	DirAccess.make_dir_recursive_absolute(dir_abs)
	var paths := {
		PFX + "corrupt_json": "not json at all {{{",
		PFX + "empty_file": "",
		PFX + "array_json": "[1, 2, 3]",
		PFX + "weird_json": "{\"name\": 5, \"kind\": 9, \"parts\": \"nope\", \"saved_at\": \"soon\"}",
		PFX + "parts_dict": "{\"name\": \"zzbrk_bp_parts_dict\", \"parts\": {\"1\": {\"def\": \"hull\", \"cell\": [0, 0]}}}",
	}
	for stem_v: Variant in paths:
		var f := FileAccess.open(Blueprints.DIR + str(stem_v) + ".json", FileAccess.WRITE)
		t.ok(f != null, "wrote corrupt test file %s" % str(stem_v))
		if f != null:
			f.store_string(str(paths[stem_v]))
			f.close()
	# list() must not crash and must skip unreadable files while keeping readable ones.
	var listed_names: Dictionary = {}
	for e: Dictionary in Blueprints.list():
		listed_names[str(e.get("name", ""))] = e
	t.ok(not listed_names.has(PFX + "corrupt_json"), "corrupt JSON file skipped by list")
	t.ok(not listed_names.has(PFX + "empty_file"), "empty file skipped by list")
	t.ok(not listed_names.has(PFX + "array_json"), "array JSON file skipped by list")
	t.ok(listed_names.has("5") or listed_names.has("5.0"), "weird JSON object still listed with sanitised name 5 (names: %s)" % str(listed_names.keys()))
	t.ok(listed_names.has(PFX + "parts_dict"), "parts-as-dict file listed under its name")
	t.ok(Blueprints.load_blueprint(PFX + "corrupt_json") == null, "load corrupt JSON returns null")
	t.ok(Blueprints.load_blueprint(PFX + "empty_file") == null, "load empty file returns null")
	t.ok(Blueprints.load_blueprint(PFX + "array_json") == null, "load array JSON returns null")
	var weird_loaded := Blueprints.load_blueprint(PFX + "weird_json")
	t.ok(weird_loaded == null or (weird_loaded.part_count() == 0 and weird_loaded.kind == "ship"), "load weird JSON returns null or a sanitised design without crashing")
	if weird_loaded != null:
		t.eq(weird_loaded.part_count(), 0, "weird JSON design has no parts")
		t.eq(weird_loaded.kind, "ship", "weird JSON kind falls back to ship")
	var pd_loaded := Blueprints.load_blueprint(PFX + "parts_dict")
	t.ok(pd_loaded != null and pd_loaded.part_count() == 1, "parts-as-dict file loads its one part")
	# Delete cleans up unreadable files too.
	for stem_v: Variant in paths:
		Blueprints.delete(str(stem_v))
	for stem_v: Variant in paths:
		var p := Blueprints.DIR + str(stem_v) + ".json"
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(p))
	# Delete by raw file stem for files whose stored name isn't the stem.
	Blueprints.delete("5")

func _test_large_design(t: TestCtx) -> void:
	var nm := PFX + "big5000"
	var d := ShipDesign.new()
	d.name = nm
	d.kind = "ship"
	d.add_part("cockpit", Vector2i(0, 0), 0)
	for y in 50:
		for x in 100:
			if x == 0 and y == 0:
				continue
			d.add_part("hull", Vector2i(x, y), 0)
	t.eq(d.part_count(), 5000, "large design built")
	var t0 := Time.get_ticks_usec()
	var ok_save := Blueprints.save(d)
	var save_ms := float(Time.get_ticks_usec() - t0) / 1000.0
	t.ok(ok_save, "save 5000-part design")
	t0 = Time.get_ticks_usec()
	var loaded := Blueprints.load_blueprint(nm)
	var load_ms := float(Time.get_ticks_usec() - t0) / 1000.0
	t.ok(loaded != null, "load 5000-part design")
	if loaded != null:
		t.eq(loaded.to_dict(), d.to_dict(), "5000-part file round-trip exact")
		t.eq(U.geometry_problem(loaded), "", "5000-part loaded geometry")
	t.ok(save_ms < 2000.0, "5000-part save under 2 s (%.1f ms)" % save_ms)
	t.ok(load_ms < 2000.0, "5000-part load under 2 s (%.1f ms)" % load_ms)
	print("   [blueprints_files] 5000-part save %.1f ms, load %.1f ms" % [save_ms, load_ms])
	Blueprints.delete(nm)

func _test_share_strings(t: TestCtx) -> void:
	var d := _design(PFX + "share", "mothership", 2)
	t.eq(Blueprints.export_string(null), "", "export_string(null) returns empty string")
	var s := Blueprints.export_string(d)
	t.ok(s.begins_with("QL1:"), "export string has QL1: prefix")
	var imp := Blueprints.import_string(s)
	t.ok(imp != null, "import of own export succeeds")
	if imp != null:
		t.eq(imp.to_dict(), d.to_dict(), "export/import round-trip exact")
		t.eq(Blueprints.last_error, "", "last_error empty after success")
	# Whitespace anywhere is ignored.
	var spaced := "  " + s.substr(0, 10) + "\n\t" + s.substr(10) + "  \r\n"
	var imp2 := Blueprints.import_string(spaced)
	t.ok(imp2 != null and imp2.to_dict() == d.to_dict(), "import tolerates leading/trailing/internal whitespace")
	# Empty shared name becomes "Imported".
	var unnamed := ShipDesign.new()
	unnamed.name = ""
	unnamed.add_part("hull", Vector2i(0, 0), 0)
	var imp3 := Blueprints.import_string(Blueprints.export_string(unnamed))
	t.ok(imp3 != null, "import empty-name design")
	if imp3 != null:
		t.eq(imp3.name, "Imported", "empty imported name becomes 'Imported'")
	# Garbage strings all return null with a message.
	for bad: String in ["", " ", "\n\t", "hello", "ql1:" + s.substr(4), "QL1:", "QL1:AAAA", "QL1:AAAA-0000", s + "x", s.substr(0, s.length() - 1), "QL1:" + "A".repeat(5000) + "-0000"]:
		var r := Blueprints.import_string(bad)
		t.ok(r == null, "import_string rejects garbage len=%d" % bad.length())
		t.ok(Blueprints.last_error != "", "import_string sets last_error for garbage len=%d" % bad.length())
	t.eq(Blueprints.last_error != "", true, "last_error remains set after failures")

func _test_safe_stem(t: TestCtx) -> void:
	t.eq(Blueprints.safe_file_stem(""), "Untitled", "empty stem -> Untitled")
	t.eq(Blueprints.safe_file_stem("   "), "Untitled", "spaces stem -> Untitled")
	t.ok(Blueprints.safe_file_stem(".") != "." and Blueprints.safe_file_stem(".") != ".." and not Blueprints.safe_file_stem(".").is_empty(), "'.' stem is a safe file name (got '%s')" % Blueprints.safe_file_stem("."))
	t.ok(Blueprints.safe_file_stem("..") != "." and Blueprints.safe_file_stem("..") != ".." and not Blueprints.safe_file_stem("..").is_empty(), "'..' stem is a safe file name (got '%s')" % Blueprints.safe_file_stem(".."))
	t.eq(Blueprints.safe_file_stem("CON"), "_CON", "CON reserved")
	t.eq(Blueprints.safe_file_stem("con"), "_con", "con reserved (case kept, underscore added)")
	t.eq(Blueprints.safe_file_stem("COM0"), "_COM0", "COM0 reserved")
	t.eq(Blueprints.safe_file_stem("COM10"), "COM10", "COM10 not reserved")
	t.eq(Blueprints.safe_file_stem("LPT1"), "_LPT1", "LPT1 reserved")
	t.eq(Blueprints.safe_file_stem("LPT10"), "LPT10", "LPT10 not reserved")
	t.eq(Blueprints.safe_file_stem("a/b\\c:d*e?f\"g<h>i|j"), "a_b_c_d_e_f_g_h_i_j", "path separators and wildcards replaced with _")
	t.eq(Blueprints.safe_file_stem("  a  b  "), "a__b", "inner spaces kept, outer stripped, spaces become _")
	t.eq(Blueprints.safe_file_stem("x".repeat(100)).length(), 48, "over-long stem truncated to 48")
	t.eq(Blueprints.safe_file_stem("a/b"), "a_b", "safe stem uses underscores for separators")
	t.ok(Blueprints.path_for("a/b").begins_with(Blueprints.DIR + "a_b__"), "path_for uses the safe stem plus a disambiguating hash")
