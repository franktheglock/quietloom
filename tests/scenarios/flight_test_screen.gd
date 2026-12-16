extends Control
## Non-pausing test screen for ScreenManager tests: declares pause_world = false, records the
## setup args and focus calls, and closes itself when `request_close()` is called.

signal closed(data: Dictionary)

var pause_world: bool = false
var got_args: Dictionary = {}
var setup_calls: int = 0
var focus_calls: int = 0

func setup(args: Dictionary) -> void:
	got_args = args
	setup_calls += 1

func focus() -> void:
	focus_calls += 1

func request_close(payload: Dictionary = {}) -> void:
	closed.emit(payload)
