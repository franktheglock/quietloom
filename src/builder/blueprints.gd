class_name Blueprints
extends RefCounted
## Local blueprint storage (JSON files in user://blueprints/) and share-string import/export.

const DIR := "user://blueprints/"
const MAX_NAME_LEN := 48
const RESERVED_STEMS: Array[String] = ["CON", "PRN", "AUX", "NUL", "COM0", "LPT0"]

## Human-readable reason the last import_string() failed ("" when it succeeded).
static var last_error: String = ""

static func _dir() -> String:
	return ProjectSettings.globalize_path(DIR)

static func _ensure_dir() -> bool:
	var abs_dir := _dir()
	if DirAccess.dir_exists_absolute(abs_dir):
		return true
	var err := DirAccess.make_dir_recursive_absolute(abs_dir)
	return err == OK or DirAccess.dir_exists_absolute(abs_dir)

## Turns a blueprint name into a safe file stem (never empty, never contains path separators).
static func safe_file_stem(blueprint_name: String) -> String:
	var raw := blueprint_name.strip_edges()
	if raw.is_empty():
		raw = "Untitled"
	var out := ""
	for i in raw.length():
		var c := raw.unicode_at(i)
		var ok := (c >= 48 and c <= 57) or (c >= 65 and c <= 90) or (c >= 97 and c <= 122) or c == 32 or c == 45 or c == 95
		if ok:
			out += raw.substr(i, 1)
		else:
			out += "_"
	out = out.strip_edges().replace(" ", "_")
	if out.is_empty() or out == "." or out == "..":
		out = "Untitled"
	if out.length() > MAX_NAME_LEN:
		out = out.substr(0, MAX_NAME_LEN)
	# Windows device names cannot be used as file stems ("CON.json", "NUL.json", ...).
	if _is_reserved_stem(out.to_upper()):
		out = "_" + out
	return out

static func _is_reserved_stem(upper: String) -> bool:
	if RESERVED_STEMS.has(upper):
		return true
	if upper.length() == 4 and (upper.begins_with("COM") or upper.begins_with("LPT")) and upper.substr(3).is_valid_int():
		return true
	return false

## Suffix that keeps distinct names on distinct files even when their safe stems collide
## (names that differ only in characters replaced by `_`, in case, or after the length cut).
static func _name_hash(blueprint_name: String) -> String:
	return blueprint_name.sha256_text().substr(0, 10)

static func path_for(blueprint_name: String) -> String:
	return DIR + safe_file_stem(blueprint_name) + "__" + _name_hash(blueprint_name) + ".json"

static func _read_file(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var text := FileAccess.get_file_as_string(path)
	if text.is_empty():
		return {}
	# JSON.new().parse() returns an error code instead of logging engine errors for corrupt files.
	var json := JSON.new()
	if json.parse(text) != OK:
		return {}
	var parsed: Variant = json.data
	if parsed is Dictionary:
		return parsed as Dictionary
	return {}

## Saves a design under its own name. Returns false when the file cannot be written.
static func save(design: ShipDesign) -> bool:
	if design == null:
		return false
	if not _ensure_dir():
		return false
	var d := design.to_dict()
	d["saved_at"] = int(Time.get_unix_time_from_system())
	var text := JSON.stringify(d)
	var path := path_for(design.name)
	var tmp := path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		# Fall back to writing directly (some filesystems dislike temp files in user://).
		f = FileAccess.open(path, FileAccess.WRITE)
		if f == null:
			return false
		f.store_string(text)
		f.close()
		return true
	f.store_string(text)
	f.close()
	var da := DirAccess.open(DIR)
	if da != null:
		if da.file_exists(path + ".tmp"):
			da.remove(path.get_file())
		var rename_err := da.rename(tmp.get_file(), path.get_file())
		if rename_err != OK:
			da.remove(path.get_file())
			da.rename(tmp.get_file(), path.get_file())
	return FileAccess.file_exists(path)

## Lists saved blueprints: [{name, kind, parts, saved}], sorted by name.
static func list() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not DirAccess.dir_exists_absolute(_dir()):
		return out
	var da := DirAccess.open(DIR)
	if da == null:
		return out
	var files: Array[String] = []
	for f: String in da.get_files():
		if f.ends_with(".json"):
			files.append(f)
	files.sort()
	for f: String in files:
		var path := DIR + f
		var d := _read_file(path)
		if d.is_empty():
			continue
		var nm := str(d.get("name", ""))
		if nm.is_empty():
			nm = f.get_basename()
		var kind := str(d.get("kind", "ship"))
		if not ShipDesign.KINDS.has(kind):
			kind = "ship"
		var parts_v: Variant = d.get("parts", [])
		var count := 0
		if parts_v is Array:
			count = (parts_v as Array).size()
		elif parts_v is Dictionary:
			count = (parts_v as Dictionary).size()
		var saved := 0
		var sv: Variant = d.get("saved_at", null)
		if sv is int or sv is float:
			saved = int(sv)
		else:
			saved = int(FileAccess.get_modified_time(path))
		out.append({"name": nm, "kind": kind, "parts": count, "saved": saved})
	return out

static func _find_path(blueprint_name: String) -> String:
	var direct := path_for(blueprint_name)
	if FileAccess.file_exists(direct):
		var d := _read_file(direct)
		if not d.is_empty() and str(d.get("name", "")) == blueprint_name:
			return direct
	# Fall back to scanning: covers names whose sanitised stem differs from another file's stem.
	if not DirAccess.dir_exists_absolute(_dir()):
		return ""
	var da := DirAccess.open(DIR)
	if da == null:
		return ""
	for f: String in da.get_files():
		if not f.ends_with(".json"):
			continue
		var path := DIR + f
		var d := _read_file(path)
		if str(d.get("name", "")) == blueprint_name:
			return path
	# Never alias a file whose stored name differs from the requested one.
	return ""

static func exists(blueprint_name: String) -> bool:
	return _find_path(blueprint_name) != ""

## Loads the saved blueprint called blueprint_name, or null when it is missing/corrupt.
static func load_blueprint(blueprint_name: String) -> ShipDesign:
	if blueprint_name.strip_edges().is_empty():
		return null
	var path := _find_path(blueprint_name)
	if path == "" or not FileAccess.file_exists(path):
		return null
	var d := _read_file(path)
	if d.is_empty():
		return null
	var ds := ShipDesign.from_dict(d)
	if str(ds.name).is_empty():
		ds.name = blueprint_name
	return ds

static func delete(blueprint_name: String) -> bool:
	var path := _find_path(blueprint_name)
	if path == "" or not FileAccess.file_exists(path):
		return false
	var da := DirAccess.open(DIR)
	if da == null:
		return false
	return da.remove(path.get_file()) == OK

## True when a saved blueprint with the same name exists and its contents differ from design.
static func conflicts_with_saved(design: ShipDesign, blueprint_name: String) -> bool:
	if design == null:
		return false
	var path := _find_path(blueprint_name)
	if path == "" or not FileAccess.file_exists(path):
		return false
	var d := _read_file(path)
	if d.is_empty():
		return false
	var existing := ShipDesign.from_dict(d)
	var a := existing.to_dict()
	var b := design.to_dict()
	# The name is the lookup key, not part of the design contents.
	a.erase("name")
	b.erase("name")
	return a != b

# --- share strings ---------------------------------------------------------------------------

static func export_string(design: ShipDesign) -> String:
	if design == null:
		return ""
	return design.to_blueprint()

## Accepts a pasted share string (whitespace/line breaks are ignored). Returns null on failure
## and sets last_error to a human-readable reason. Never throws or crashes on garbage.
static func import_string(text: String) -> ShipDesign:
	last_error = ""
	# Reject oversized pastes before doing any work on them (linear-time, never hangs).
	if text.length() > (ShipDesign.MAX_PAYLOAD_BYTES * 2) + 4096:
		last_error = "Blueprint string is too large (%d characters)." % text.length()
		return null
	# Strip ASCII whitespace in linear time (C++ replace calls, not a per-character += loop).
	var cleaned := text.replace("\r", "").replace("\n", "").replace("\t", "").replace(" ", "")
	if cleaned.is_empty():
		last_error = "Nothing to import: paste a blueprint string starting with QL1:"
		return null
	if not cleaned.begins_with(ShipDesign.BLUEPRINT_PREFIX):
		last_error = "Not a Quietloom blueprint: the string must start with %s" % ShipDesign.BLUEPRINT_PREFIX
		return null
	if cleaned.length() > (ShipDesign.MAX_PAYLOAD_BYTES * 2) + 64:
		last_error = "Blueprint string is too large (%d characters)." % cleaned.length()
		return null
	var ds: ShipDesign = ShipDesign.from_blueprint(cleaned)
	if ds == null:
		last_error = "Blueprint is corrupt, truncated or has a bad checksum."
		return null
	if str(ds.name).strip_edges().is_empty():
		ds.name = "Imported"
	return ds
