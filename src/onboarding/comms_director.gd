class_name CommsDirector
extends Node
## Named-NPC comms queue and dialogue state. Calls are queued and shown one line at a time by
## GuideUI (F / Space / click advances). Data: data/onboarding_npcs.json.

const DATA_PATH := "res://data/onboarding_npcs.json"

var cast: Dictionary = {}
var met: Dictionary = {}
var flags: Dictionary = {}
var _queue: Array[Dictionary] = []
var _call: Dictionary = {}
var _current_lines: Array = []
var _current_index: int = 0
var _current_color: Color = Color(1.0, 0.70, 0.28, 1.0)

func _ready() -> void:
	_load_cast()

func _load_cast() -> void:
	if not FileAccess.file_exists(DATA_PATH):
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(DATA_PATH))
	if parsed is Dictionary:
		var c_v: Variant = (parsed as Dictionary).get("cast", {})
		if c_v is Dictionary:
			cast = c_v as Dictionary

func reset() -> void:
	_queue.clear()
	_call = {}
	_current_lines = []
	_current_index = 0
	met.clear()
	flags.clear()

func npc_info(npc_id: String) -> Dictionary:
	if not cast.has(npc_id):
		_load_cast()
	var v: Variant = cast.get(npc_id, {})
	if v is Dictionary:
		return v as Dictionary
	return {"id": npc_id, "name": npc_id.capitalize(), "role": "Contact", "color": "#ffb347", "seed": 1}

static func parse_color(hex: String, fallback: Color = Color(1.0, 0.70, 0.28, 1.0)) -> Color:
	var s := hex.strip_edges()
	if s == "":
		return fallback
	return Color.from_string(s, fallback)

## Queues a comms call. `lines` entries are Strings or {speaker, text} dictionaries. `on_done` runs
## once when the last line is dismissed (or close_call is called on it).
func start_call(npc_id: String, lines: Array, on_done: Callable = Callable(), context: String = "") -> void:
	var clean: Array[String] = []
	for l_v: Variant in lines:
		if l_v is Dictionary:
			var t := str((l_v as Dictionary).get("text", ""))
			if t != "":
				clean.append(t)
		elif l_v is String:
			if str(l_v) != "":
				clean.append(str(l_v))
	if clean.is_empty():
		if on_done.is_valid():
			on_done.call()
		return
	_queue.append({"npc_id": npc_id, "lines": clean, "on_done": on_done, "context": context})
	_pump()

func _pump() -> void:
	if not _call.is_empty() or _queue.is_empty():
		return
	var item: Dictionary = _queue.pop_front()
	var info := npc_info(str(item.get("npc_id", "")))
	_call = item
	_current_lines = item.get("lines", []) as Array[String] if item.get("lines", []) is Array else []
	_current_index = 0
	_current_color = parse_color(str(info.get("color", "#ffb347")))
	met[str(item.get("npc_id", ""))] = true
	Ev.emit("comms_opened", {"npc_id": str(item.get("npc_id", "")), "context": str(item.get("context", ""))})

func has_call() -> bool:
	return not _call.is_empty()

func current_call() -> Dictionary:
	if _call.is_empty():
		return {}
	var npc_id := str(_call.get("npc_id", ""))
	var info := npc_info(npc_id)
	var line := ""
	if _current_index >= 0 and _current_index < _current_lines.size():
		line = _current_lines[_current_index]
	return {
		"npc_id": npc_id,
		"name": str(info.get("name", npc_id.capitalize())),
		"role": str(info.get("role", "Contact")),
		"color": _current_color,
		"seed": int(info.get("seed", 1)),
		"line": line,
		"line_index": _current_index,
		"line_count": _current_lines.size(),
		"context": str(_call.get("context", "")),
		"lines": _current_lines,
	}

## Advances to the next line. Returns true while a call is still open.
func advance() -> bool:
	if _call.is_empty():
		return false
	_current_index += 1
	if _current_index < _current_lines.size():
		return true
	_finish_current()
	return has_call()

func _finish_current() -> void:
	if _call.is_empty():
		return
	var done_call := _call
	_call = {}
	_current_lines = []
	_current_index = 0
	var cb_v: Variant = done_call.get("on_done", Callable())
	if cb_v is Callable and (cb_v as Callable).is_valid():
		(cb_v as Callable).call()
	Ev.emit("comms_closed", {"npc_id": str(done_call.get("npc_id", "")), "context": str(done_call.get("context", ""))})
	_pump()

## Dismisses the current call and everything queued behind it.
func clear_all() -> void:
	_call = {}
	_queue.clear()
	_current_lines = []
	_current_index = 0

func say(npc_id: String, key: String) -> Array:
	var info := npc_info(npc_id)
	var lines_v: Variant = info.get("lines", {})
	if lines_v is Dictionary:
		var lv: Variant = (lines_v as Dictionary).get(key, [])
		if lv is Array:
			return lv as Array
	return []
