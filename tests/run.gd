extends Node
## Headless test runner.
##
##   tools\godot.cmd --headless --path . --fixed-fps 60 res://tests/run.tscn -- --suite=NAME [--verbose]
##
## Without --suite every res://tests/suites/test_*.gd runs in name order.
## A suite is a script (usually `extends RefCounted`) with `func run(t: TestCtx) -> void`; it may await.
## Exit code is 0 when every check passed, 1 otherwise.

const SUITE_DIR := "res://tests/suites/"
const WATCHDOG_SECONDS := 300.0   # a hung suite must never leave a process behind

var _verbose := false
var _started := 0

func _ready() -> void:
	_started = Time.get_ticks_msec()
	var wanted := ""
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--suite="):
			wanted = a.substr(8)
		elif a == "--verbose":
			_verbose = true
	var files := _suites(wanted)
	var total := 0
	var failed := 0
	var bad_suites := 0
	for f: String in files:
		var suite_name := f.get_file().get_basename()
		print("== ", suite_name)
		var script: GDScript = load(f)
		if script == null or not script.can_instantiate():
			print("   FAIL: suite does not compile")
			bad_suites += 1
			continue
		var inst: Object = script.new()
		if not inst.has_method("run"):
			print("   FAIL: suite has no run(t) function")
			bad_suites += 1
			continue
		var t := TestCtx.new(get_tree(), suite_name, _verbose)
		await inst.run(t)
		if inst is Node:
			(inst as Node).free()
		total += t.checks
		failed += t.failures
		if t.failures > 0:
			bad_suites += 1
		print("   %d checks, %d failed" % [t.checks, t.failures])
	print("RESULT: %d suites, %d checks, %d failed checks, %d failed suites" % [
		files.size(), total, failed, bad_suites])
	get_tree().quit(1 if (failed > 0 or bad_suites > 0) else 0)

func _process(_delta: float) -> void:
	if _started > 0 and (Time.get_ticks_msec() - _started) / 1000.0 > WATCHDOG_SECONDS:
		print("RESULT: WATCHDOG TIMEOUT after %d s" % int(WATCHDOG_SECONDS))
		get_tree().quit(2)

func _suites(wanted: String) -> Array[String]:
	var out: Array[String] = []
	if wanted != "":
		# "--suite=ship" runs tests/suites/test_ship.gd; "--suite=breaker/builder/fuzz" runs
		# res://tests/breaker/builder/fuzz.gd (the breaker passes keep their scripts there).
		var p := SUITE_DIR + "test_" + wanted + ".gd"
		if wanted.contains("/"):
			p = "res://tests/" + wanted + ".gd"
		if ResourceLoader.exists(p):
			out.append(p)
		else:
			print("!! no such suite: ", p)
		return out
	var dir := DirAccess.open(SUITE_DIR)
	if dir == null:
		return out
	var names: Array[String] = []
	for f: String in dir.get_files():
		if f.begins_with("test_") and f.ends_with(".gd"):
			names.append(f)
	names.sort()
	for f: String in names:
		out.append(SUITE_DIR + f)
	return out
