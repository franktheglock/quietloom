extends Node
## String-keyed event bus. Use Ev.on(name, callable) / Ev.emit(name, data) / Ev.toast(text, kind).
## Handlers receive one Dictionary. Nobody edits this file; add event names freely.

var _handlers: Dictionary = {}

func on(event: String, cb: Callable) -> void:
	if not _handlers.has(event):
		_handlers[event] = []
	var list: Array = _handlers[event]
	if not list.has(cb):
		list.append(cb)

func off(event: String, cb: Callable) -> void:
	if _handlers.has(event):
		_handlers[event].erase(cb)

func emit(event: String, data: Dictionary = {}) -> void:
	if not _handlers.has(event):
		return
	# Copy so a handler may add or remove handlers while we iterate.
	for cb: Callable in (_handlers[event] as Array).duplicate():
		if cb.is_valid():
			cb.call(data)

func toast(text: String, kind: String = "info") -> void:
	emit("toast", {"text": text, "kind": kind})

func clear() -> void:
	_handlers.clear()
