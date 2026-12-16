extends RefCounted
## Built-in benchmark & live performance monitor overlay headless tests:
## stats math, grading, PerfOverlay toggle/snapshot, ScreenManager registration,
## end-to-end 4-stage benchmark execution, cleanup, and JSON report save/load.

const MAIN_SCENE := "res://src/main.tscn"

func run(t: TestCtx) -> void:
	await t.step(1)

	# 1. Pure stats math
	var samples := PackedFloat32Array([10.0, 12.0, 14.0, 16.0, 20.0, 25.0, 30.0, 40.0, 50.0, 100.0])
	var st := BenchmarkRunner.compute_stats(samples)
	t.approx(float(st["avg_ms"]), 31.7, 0.01, "compute_stats avg_ms")
	t.approx(float(st["min_ms"]), 10.0, 0.01, "compute_stats min_ms")
	t.approx(float(st["max_ms"]), 100.0, 0.01, "compute_stats max_ms")
	t.ok(float(st["avg_fps"]) > 30.0 and float(st["avg_fps"]) < 33.0, "compute_stats avg_fps")
	t.ok(float(st["low1_fps"]) <= float(st["avg_fps"]), "1% low FPS <= avg FPS")

	# 2. Grading tiers
	t.eq(str(BenchmarkRunner.grade_for(120.0, 75.0)["label"]), "EXCELLENT", "grade EXCELLENT")
	t.eq(str(BenchmarkRunner.grade_for(65.0, 50.0)["label"]), "SMOOTH", "grade SMOOTH")
	t.eq(str(BenchmarkRunner.grade_for(40.0, 28.0)["label"]), "PLAYABLE", "grade PLAYABLE")
	t.eq(str(BenchmarkRunner.grade_for(20.0, 12.0)["label"]), "HEAVY", "grade HEAVY")

	# 3. Boot real galaxy main and verify PerfOverlay + BenchmarkScreen wiring
	var prev_overlay := bool(Settings.get_value("show_perf_overlay"))
	Settings.set_value("show_perf_overlay", false, false)

	var main: Node = (load(MAIN_SCENE) as PackedScene).instantiate()
	main.set("forced_mode", "galaxy")
	t.tree.root.add_child(main)
	await t.step(4)

	var ui := Game.ui as ScreenManager
	t.ok(ui != null and ui.is_registered("benchmark"), "benchmark screen registered in ScreenManager")

	var ov_v: Variant = main.get("perf_overlay")
	t.ok(ov_v is PerfOverlay, "main creates PerfOverlay")
	var ov := ov_v as PerfOverlay
	if ov != null:
		t.ok(not ov.visible, "PerfOverlay starts hidden when setting is false")
		ov.set_overlay_visible(true)
		await t.step(6)
		t.ok(ov.visible, "PerfOverlay becomes visible")
		var snap := ov.snapshot()
		t.ok(int(snap["samples"]) > 0, "PerfOverlay records frame samples")
		t.ok(float(snap["fps"]) > 0.0, "PerfOverlay computes positive FPS")
		ov.set_overlay_visible(false)

	# 4. Run full 4-stage benchmark with short frame counts
	var vessels_before := t.tree.get_nodes_in_group("vessels").size()
	var scr: Node = ui.open("benchmark", {"autostart": true, "settle": 2, "frames": 12})
	t.ok(scr is BenchmarkScreen, "benchmark screen opens as BenchmarkScreen")
	var bscr := scr as BenchmarkScreen

	var waited := 0
	while bscr != null and is_instance_valid(bscr) and bscr._state != "results" and waited < 300:
		await t.step(1)
		waited += 1

	t.ok(bscr != null and bscr._state == "results", "benchmark completes all 4 stages and enters results state")
	if bscr != null:
		var rep: Dictionary = bscr._last_report
		t.ok(not rep.is_empty(), "benchmark produces a report dictionary")
		var stages: Array = rep.get("stages", [])
		t.eq(stages.size(), 4, "benchmark report contains all 4 stages")
		var overall: Dictionary = rep.get("overall", {})
		t.ok(int(overall.get("score", 0)) > 0, "overall score is positive")
		t.ok(float(overall.get("avg_fps", 0.0)) > 0.0, "overall avg_fps is positive")
		t.ok(bscr._last_saved_path != "" and FileAccess.file_exists(bscr._last_saved_path), "report JSON saved to disk")
		var loaded := BenchmarkRunner.load_latest_report()
		t.ok(not loaded.is_empty() and int(loaded.get("overall", {}).get("score", 0)) > 0, "load_latest_report reads back saved report")

	# Cleanup check: no lingering benchmark vessels
	await t.step(3)
	var vessels_after := t.tree.get_nodes_in_group("vessels").size()
	t.eq(vessels_after, vessels_before, "temporary benchmark vessels are cleaned up")

	if bscr != null and is_instance_valid(bscr):
		ui.close(bscr)
	await t.step(2)
	main.queue_free()
	await t.step(3)
	Settings.set_value("show_perf_overlay", prev_overlay, false)
