class_name TestCtx
extends RefCounted
## Per-suite test context handed to `run(t)`. Use the checks, await t.step(n) to advance physics
## frames, and the input helpers to drive the real input path.

var tree: SceneTree
var suite: String
var verbose: bool
var checks := 0
var failures := 0

func _init(tree: SceneTree, suite: String, verbose: bool = false) -> void:
	self.tree = tree
	self.suite = suite
	self.verbose = verbose

func ok(cond: bool, msg: String = "") -> bool:
	checks += 1
	if not cond:
		failures += 1
		print("   FAIL: ", msg)
	elif verbose:
		print("   ok: ", msg)
	return cond

func eq(a: Variant, b: Variant, msg: String = "") -> bool:
	return ok(a == b, "%s (got %s, want %s)" % [msg, str(a), str(b)])

func ne(a: Variant, b: Variant, msg: String = "") -> bool:
	return ok(a != b, "%s (both %s)" % [msg, str(a)])

func approx(a: float, b: float, eps: float = 0.001, msg: String = "") -> bool:
	return ok(absf(a - b) <= eps, "%s (got %f, want %f +- %f)" % [msg, a, b, eps])

func gt(a: float, b: float, msg: String = "") -> bool:
	return ok(a > b, "%s (got %f, want > %f)" % [msg, a, b])

func lt(a: float, b: float, msg: String = "") -> bool:
	return ok(a < b, "%s (got %f, want < %f)" % [msg, a, b])

## Advance the simulation by n physics frames.
func step(n: int = 1) -> void:
	for i in n:
		await tree.physics_frame

func press(action: String) -> void:
	Input.action_press(action)

func release(action: String) -> void:
	Input.action_release(action)

func release_all() -> void:
	for a: String in InputMap.get_actions():
		if not a.begins_with("ui_"):
			Input.action_release(a)

## Press an action for `frames` physics frames, then release it.
func tap(action: String, frames: int = 2) -> void:
	Input.action_press(action)
	await step(frames)
	Input.action_release(action)

## The node a module script was loaded from, or null when the module does not exist yet.
func make(script_path: String) -> Object:
	if not ResourceLoader.exists(script_path):
		ok(false, "missing script " + script_path)
		return null
	var s: GDScript = load(script_path)
	if s == null or not s.can_instantiate():
		ok(false, "script does not compile: " + script_path)
		return null
	return s.new()
