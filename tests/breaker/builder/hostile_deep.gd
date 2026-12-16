extends RefCounted
## Repro for hostile deep nesting / cyclic structures in ShipDesign.from_dict() _sanitize_json.
## EXPECTED TODAY: engine stack errors / script "Stack overflow" and process exit code -1 at the end.
## Run: powershell -ExecutionPolicy Bypass -File tools\test.ps1 -Suite breaker/builder/hostile_deep -TimeoutSec 60
## JSON paths (blueprints, save files) are protected by Godot's JSON parser depth limit (~1000);
## this repro calls from_dict() directly, as any GDScript caller can.

func _array_depth(v: Variant) -> int:
	var d := 0
	var cur: Variant = v
	while cur is Array and d < 100000:
		if (cur as Array).is_empty():
			break
		cur = (cur as Array)[0]
		d += 1
	return d

func run(t: TestCtx) -> void:
	# Baseline: a moderately nested custom value is fine.
	var ok_v: Variant = 1
	for i in 200:
		ok_v = [ok_v]
	var d0 := ShipDesign.from_dict({"parts": [{"uid": 1, "def": "hull", "cell": [0, 0], "custom": {"deep": ok_v}}]})
	t.eq(d0.part_count(), 1, "depth 200 custom loads one part")
	t.eq(Save.check(d0.to_dict()), "", "depth 200 custom to_dict JSON-safe")
	t.eq(_array_depth(d0.parts[1]["custom"].get("deep")), 200, "depth 200 custom preserved intact")
	print("   [hostile_deep] baseline depth 200 ok")
	# BUG 1: deeply nested custom (2000 levels) overflows the _sanitize_json call stack.
	var deep: Variant = 1
	for i in 2000:
		deep = [deep]
	print("   [hostile_deep] calling from_dict with depth-2000 custom...")
	var t0 := Time.get_ticks_msec()
	var d1 := ShipDesign.from_dict({"parts": [{"uid": 1, "def": "hull", "cell": [0, 0], "custom": {"deep": deep}}]})
	print("   [hostile_deep] depth-2000 call returned after %d ms, parts=%d" % [Time.get_ticks_msec() - t0, d1.part_count()])
	t.eq(d1.part_count(), 1, "depth-2000 custom loads one part")
	t.eq(_array_depth(d1.parts[1]["custom"].get("deep")), 2000, "BUG: depth-2000 custom sanitised intact without stack overflow")
	# BUG 2: self-referencing array in custom makes _sanitize_json recurse forever (stack overflow).
	var cyc: Array = []
	cyc.append(cyc)
	print("   [hostile_deep] calling from_dict with cyclic custom...")
	var t1 := Time.get_ticks_msec()
	var d2 := ShipDesign.from_dict({"parts": [{"uid": 1, "def": "hull", "cell": [0, 0], "custom": {"cyc": cyc}}]})
	print("   [hostile_deep] cyclic call returned after %d ms, parts=%d" % [Time.get_ticks_msec() - t1, d2.part_count()])
	t.eq(d2.part_count(), 1, "BUG: cyclic custom sanitised without stack overflow")
	t.eq(Save.check(d2.to_dict()), "", "BUG: cyclic custom to_dict JSON-safe")
	# Same via meta.
	print("   [hostile_deep] calling from_dict with cyclic meta...")
	var d3 := ShipDesign.from_dict({"meta": {"cyc": cyc}, "parts": []})
	t.eq(Save.check(d3.to_dict()), "", "BUG: cyclic meta to_dict JSON-safe")
