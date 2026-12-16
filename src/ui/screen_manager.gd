class_name ScreenManager
extends Node
## Owns full-rect UI screens (pause menu, builder, inventory, maps...). Lives in the UI layer.
##
## API:
##   register(screen_name, script_path)   make a screen name available
##   open(screen_name, args := {}) -> Node   instantiate, setup(args), add to the UI layer
##   close(node)                          close one screen
##   is_open(screen_name) -> bool
##   close_all()
##   top() -> Node                        most recently opened screen still open
##
## A screen that declares `var pause_world := true` pauses the scene tree while it is open;
## the world resumes when the last pausing screen closes. The UI layer processes always.
## Screens with a `closed` signal (0 or 1 argument) are closed automatically when it fires;
## if the payload is a Dictionary it is forwarded in the "screen_closed" event.

const EV_OPENED := "screen_opened"
const EV_CLOSED := "screen_closed"

var _registry: Dictionary = {}          # screen_name -> script path
var _entries: Array[Dictionary] = []    # {name:String, node:Node} in open order

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS

func _exit_tree() -> void:
	# Never leave the tree paused after the manager goes away (scene reloads, tests).
	if is_inside_tree():
		get_tree().paused = false

# --- registry -------------------------------------------------------------------------------

func register(screen_name: String, script_path: String) -> void:
	if screen_name == "" or script_path == "":
		return
	_registry[screen_name] = script_path

func is_registered(screen_name: String) -> bool:
	return _registry.has(screen_name) and ResourceLoader.exists(str(_registry[screen_name]))

func has_screen(screen_name: String) -> bool:
	return is_registered(screen_name)

func screen_names() -> Array:
	return _registry.keys()

# --- open / close ---------------------------------------------------------------------------

func open(screen_name: String, args: Dictionary = {}) -> Node:
	var existing := _find(screen_name)
	if existing != null:
		_focus(existing)
		return existing
	if not is_registered(screen_name):
		push_warning("ScreenManager: screen '%s' is not available" % screen_name)
		return null
	var script: GDScript = load(str(_registry[screen_name])) as GDScript
	if script == null or not script.can_instantiate():
		push_warning("ScreenManager: cannot instantiate screen '%s'" % screen_name)
		return null
	var inst: Variant = script.new()
	if not (inst is Node):
		push_warning("ScreenManager: screen '%s' is not a Node" % screen_name)
		return null
	var node: Node = inst
	node.name = "Screen_" + screen_name
	if node.has_method("setup"):
		node.call("setup", args)
	_connect_closed(node)
	var parent: Node = _host_parent()
	parent.add_child(node)
	if node is Control:
		var ctl := node as Control
		ctl.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_entries.append({"name": screen_name, "node": node})
	_apply_pause()
	_focus(node)
	Ev.emit(EV_OPENED, {"name": screen_name, "node": node, "args": args})
	return node

func close(node: Node) -> void:
	_close_entry(node, {}, false)

func close_all() -> void:
	var list: Array[Dictionary] = []
	for e: Dictionary in _entries:
		var n: Node = e["node"]
		if is_instance_valid(n):
			list.append({"name": e["name"], "node": n})
	_entries.clear()
	for i in range(list.size() - 1, -1, -1):
		var n: Node = list[i]["node"]
		if is_instance_valid(n):
			if n.get_parent() != null:
				n.get_parent().remove_child(n)
			n.queue_free()
	if is_inside_tree():
		get_tree().paused = false
	for i in range(list.size() - 1, -1, -1):
		Ev.emit(EV_CLOSED, {"name": str(list[i]["name"]), "data": {}})

func is_open(screen_name: String) -> bool:
	return _find(screen_name) != null

func top() -> Node:
	_prune()
	if _entries.is_empty():
		return null
	return _entries[_entries.size() - 1]["node"] as Node

func open_count() -> int:
	_prune()
	return _entries.size()

# --- internals ------------------------------------------------------------------------------

func _host_parent() -> Node:
	var p := get_parent()
	return p if p != null else self

func _connect_closed(node: Node) -> void:
	if not node.has_signal("closed"):
		return
	var argc := 0
	for s: Dictionary in node.get_signal_list():
		if str(s.get("name", "")) == "closed":
			var sig_args: Variant = s.get("args", [])
			if sig_args is Array:
				argc = (sig_args as Array).size()
			break
	if argc >= 1:
		node.connect("closed", func(data: Variant) -> void: _close_entry(node, data if data is Dictionary else {}, true))
	else:
		node.connect("closed", func() -> void: _close_entry(node, {}, true))

func _close_entry(node: Node, data: Dictionary, _from_signal: bool) -> void:
	var idx := -1
	var screen_name := ""
	for i in _entries.size():
		var e: Dictionary = _entries[i]
		if e["node"] == node:
			idx = i
			screen_name = str(e["name"])
			break
	if idx < 0:
		# Unknown / already closed node: make sure it does not linger.
		if is_instance_valid(node) and not node.is_queued_for_deletion():
			if node.get_parent() != null:
				node.get_parent().remove_child(node)
			node.queue_free()
		_apply_pause()
		return
	_entries.remove_at(idx)
	if is_instance_valid(node):
		if node.get_parent() != null:
			node.get_parent().remove_child(node)
		node.queue_free()
	_apply_pause()
	# Focus the next screen down the stack, if it accepts focus.
	for i in range(_entries.size() - 1, -1, -1):
		var next_n: Node = _entries[i]["node"]
		if is_instance_valid(next_n):
			_focus(next_n)
			break
	Ev.emit(EV_CLOSED, {"name": screen_name, "data": data})

func _find(screen_name: String) -> Node:
	_prune()
	for e: Dictionary in _entries:
		if str(e["name"]) == screen_name:
			var n: Node = e["node"]
			if is_instance_valid(n) and not n.is_queued_for_deletion():
				return n
	return null

func _prune() -> void:
	var changed := false
	for i in range(_entries.size() - 1, -1, -1):
		var n: Node = _entries[i]["node"]
		if not is_instance_valid(n) or n.is_queued_for_deletion():
			_entries.remove_at(i)
			changed = true
	if changed:
		_apply_pause()

func _screen_pauses(node: Node) -> bool:
	if not is_instance_valid(node):
		return false
	if not _has_property(node, "pause_world"):
		return false
	var v: Variant = node.get("pause_world")
	return v is bool and bool(v)

func _has_property(obj: Object, prop: String) -> bool:
	for p: Dictionary in obj.get_property_list():
		if str(p.get("name", "")) == prop:
			return true
	return false

func _apply_pause() -> void:
	if not is_inside_tree():
		return
	var want := false
	for e: Dictionary in _entries:
		var n: Variant = e["node"]
		if n is Node and is_instance_valid(n) and _screen_pauses(n):
			want = true
			break
	if get_tree().paused != want:
		get_tree().paused = want

func _focus(node: Node) -> void:
	if not is_instance_valid(node) or not node.is_inside_tree():
		return
	if node.has_method("focus"):
		node.call("focus")
