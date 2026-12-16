extends Node
## One save system for everything.
##
## A persistent system registers a provider object:
##     Save.register(self)                      # key defaults to the provider's script path
##     func save_data() -> Dictionary           # JSON-safe values only (see check())
##     func load_data(d: Dictionary) -> void    # must tolerate missing keys (use d.get(k, default))
## Optional: func save_key() -> String          # stable key when the script path is not good enough
##
## File format: line 1 = header JSON {quietloom_save, checksum, meta}; line 2 = payload JSON (hashed).
## Writes go to a temp file first, the previous save becomes .bak, then the temp file is renamed.
##
## JSON round-trips every number as a float: wrap loaded numbers in int() / float() in load_data().
## JSON has no vectors, colours or transforms: use Save.v2 / to_v2 / v2i / to_v2i, or plain arrays.

const DIR := "user://saves/"
## Automated/headless runs write here instead so tests and soaks can never touch the player's
## real campaign saves (which polluted Continue with multi-million-credit test states before).
const TEST_DIR := "user://saves_test/"
const VERSION := 1
const AUTOSAVE_SLOT := "autosave"

var providers: Dictionary = {}      # key -> provider Object
var current_slot: String = "slot1"
var last_error: String = ""
## Directory actually used for saves: DIR in normal play, TEST_DIR under headless/test runs.
var dir: String = DIR

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_configure_dir()
	DirAccess.make_dir_recursive_absolute(dir)

func _configure_dir() -> void:
	var isolate := OS.get_cmdline_user_args().has("--test-saves") or DisplayServer.get_name() == "headless"
	# Also isolate any run booted straight into the test runner scene.
	for arg: String in OS.get_cmdline_args():
		if arg.find("tests/run.tscn") >= 0:
			isolate = true
	dir = TEST_DIR if isolate else DIR

func is_test_dir() -> bool:
	return dir == TEST_DIR

func register(p: Object, key: String = "") -> void:
	if key == "":
		key = p.get_script().resource_path if p.get_script() != null else str(p)
	providers[key] = p

func unregister(key: String) -> void:
	providers.erase(key)

func path(slot: String) -> String:
	return dir + slot + ".qlsave"

func has_save(slot: String) -> bool:
	return FileAccess.file_exists(path(slot))

func save_game(slot: String = current_slot, reason: String = "manual") -> bool:
	last_error = ""
	var payload: Dictionary = {}
	for key: String in providers:
		var p: Variant = providers[key]
		if not is_instance_valid(p) or not p.has_method("save_data"):
			continue
		var d: Variant = p.save_data()
		if not (d is Dictionary):
			last_error = "provider %s did not return a Dictionary" % key
			push_error("Save: " + last_error)
			return false
		var bad := check(d)
		if bad != "":
			last_error = "provider %s returned a non-JSON value at %s" % [key, bad]
			push_error("Save: " + last_error)
			return false
		payload[key] = d
	var meta := {
		"slot": slot,
		"reason": reason,
		"saved_unix": Time.get_unix_time_from_system(),
		"game_time": Game.time,
		"mode": Game.mode,
		"seed": str(Game.galaxy_seed),
	}
	return _write(path(slot), meta, payload)

func autosave(reason: String) -> bool:
	return save_game(AUTOSAVE_SLOT, reason)

func load_game(slot: String = current_slot) -> bool:
	last_error = ""
	var p := path(slot)
	if not _read(p):
		var bak := p + ".bak"
		if FileAccess.file_exists(bak) and _read(bak):
			push_warning("Save: %s was unreadable (%s); restored the backup" % [slot, last_error])
			return true
		return false
	return true

func _read(p: String) -> bool:
	var text := FileAccess.get_file_as_string(p)
	if text == "":
		last_error = "no such save"
		return false
	var nl := text.find("\n")
	if nl < 0:
		last_error = "truncated file"
		return false
	var header: Variant = JSON.parse_string(text.substr(0, nl))
	var body := text.substr(nl + 1)
	if not (header is Dictionary) or not header.has("checksum"):
		last_error = "bad header"
		return false
	if str(header["checksum"]) != body.sha256_text():
		last_error = "checksum mismatch"
		return false
	var payload: Variant = JSON.parse_string(body)
	if not (payload is Dictionary):
		last_error = "bad payload"
		return false
	var meta: Dictionary = header.get("meta", {})
	Game.mode = int(meta.get("mode", C.GAME_NORMAL))
	Game.galaxy_seed = int(str(meta.get("seed", "0")))
	Game.time = float(meta.get("game_time", 0.0))
	for key: String in providers:
		var prov: Variant = providers[key]
		if not is_instance_valid(prov) or not prov.has_method("load_data"):
			continue
		var d: Variant = payload.get(key, {})
		prov.load_data(d if d is Dictionary else {})
	return true

func _write(p: String, meta: Dictionary, payload: Dictionary) -> bool:
	var body := JSON.stringify(payload)
	var header := JSON.stringify({"quietloom_save": VERSION, "checksum": body.sha256_text(), "meta": meta})
	var tmp := p + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		last_error = "cannot write " + tmp
		push_error("Save: " + last_error)
		return false
	f.store_string(header + "\n" + body)
	f.close()
	var bak := p + ".bak"
	if FileAccess.file_exists(p):
		if FileAccess.file_exists(bak):
			DirAccess.remove_absolute(bak)
		DirAccess.rename_absolute(p, bak)
	var err := DirAccess.rename_absolute(tmp, p)
	if err != OK:
		last_error = "cannot rename %s to %s (error %d)" % [tmp, p, err]
		push_error("Save: " + last_error)
		return false
	return true

func delete_save(slot: String) -> void:
	for suffix: String in ["", ".bak", ".tmp"]:
		var p := path(slot) + suffix
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(p)

## Metadata of every save slot that can be read (for the load menu).
func list_slots() -> Array:
	var out: Array = []
	var dir := DirAccess.open(DIR)
	if dir == null:
		return out
	for f: String in dir.get_files():
		if not f.ends_with(".qlsave"):
			continue
		var text := FileAccess.get_file_as_string(DIR + f)
		var nl := text.find("\n")
		if nl < 0:
			continue
		var header: Variant = JSON.parse_string(text.substr(0, nl))
		if header is Dictionary and header.has("meta"):
			var m: Dictionary = header["meta"]
			m["slot"] = f.get_basename()
			out.append(m)
	return out

## Returns "" when d holds only JSON-safe values, otherwise the path of the first bad value.
func check(d: Variant, at: String = "root") -> String:
	match typeof(d):
		TYPE_NIL, TYPE_BOOL, TYPE_INT, TYPE_STRING:
			return ""
		TYPE_FLOAT:
			# JSON cannot represent NaN or infinity: reject them so a bad value never reaches a save file.
			return "" if is_finite(float(d)) else "%s (non-finite float)" % at
		TYPE_ARRAY:
			var i := 0
			for v: Variant in d:
				var bad := check(v, "%s[%d]" % [at, i])
				if bad != "":
					return bad
				i += 1
			return ""
		TYPE_DICTIONARY:
			for k: Variant in d:
				if typeof(k) != TYPE_STRING:
					return "%s.<non-string key %s>" % [at, str(k)]
				var bad := check(d[k], "%s.%s" % [at, str(k)])
				if bad != "":
					return bad
			return ""
	return "%s (%s)" % [at, type_string(typeof(d))]

# --- small conversion helpers (JSON has no vectors) ---
func v2(v: Vector2) -> Array:
	return [v.x, v.y]

func to_v2(a: Variant, default: Vector2 = Vector2.ZERO) -> Vector2:
	if a is Array and a.size() >= 2:
		return Vector2(float(a[0]), float(a[1]))
	return default

func v2i(v: Vector2i) -> Array:
	return [v.x, v.y]

func to_v2i(a: Variant, default: Vector2i = Vector2i.ZERO) -> Vector2i:
	if a is Array and a.size() >= 2:
		return Vector2i(int(a[0]), int(a[1]))
	return default
