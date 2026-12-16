class_name BenchmarkScreen
extends Control
## Built-in Benchmark UI screen (registered in ScreenManager as "benchmark").
## Lets the player configure and run the 4-stage live in-world benchmark, watch real-time
## progress over the unpaused game world, inspect per-stage frame-time distributions & sparklines,
## compare against the previous saved run, and save/copy JSON reports.

signal closed(data: Dictionary)

## Managed manually: paused during Setup/Results, unpaused during active benchmark stages.
var pause_world: bool = false

var _args: Dictionary = {}
var _opened_frame: int = -1
var _built: bool = false
var _runner: BenchmarkRunner = null
var _state: String = "setup" # setup | running | results
var _previous_report: Dictionary = {}
var _last_report: Dictionary = {}
var _last_saved_path: String = ""

# Setup controls
var _dim: ColorRect = null
var _setup_center: CenterContainer = null
var _preset_opt: OptionButton = null
var _uncap_chk: CheckBox = null
var _no_auto_perf_chk: CheckBox = null
var _start_btn: Button = null
var _back_btn: Button = null
var _prev_label: Label = null

# Running HUD banner
var _run_banner: PanelContainer = null
var _run_stage_lbl: Label = null
var _run_desc_lbl: Label = null
var _run_stats_lbl: Label = null
var _run_bar: ProgressBar = null

# Results view
var _results_center: CenterContainer = null
var _results_body: VBoxContainer = null
var _results_status: Label = null

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	theme = UiTheme.make_theme()
	_opened_frame = Engine.get_process_frames()
	_previous_report = BenchmarkRunner.load_latest_report()

	_runner = BenchmarkRunner.new()
	_runner.name = "BenchmarkRunner"
	add_child(_runner)
	_runner.stage_started.connect(_on_stage_started)
	_runner.stage_progress.connect(_on_stage_progress)
	_runner.stage_finished.connect(_on_stage_finished)
	_runner.benchmark_finished.connect(_on_benchmark_finished)
	_runner.benchmark_cancelled.connect(_on_benchmark_cancelled)

	_build()
	_set_state("setup")
	if bool(_args.get("autostart", false)):
		call_deferred("_on_start_pressed")
	else:
		focus.call_deferred()

func _exit_tree() -> void:
	if _runner != null and is_instance_valid(_runner) and _runner.running:
		_runner.cancel()
	if is_inside_tree():
		get_tree().paused = false

func setup(args: Dictionary) -> void:
	_args = args

func focus() -> void:
	if not is_inside_tree():
		return
	if _state == "setup" and _start_btn != null and is_instance_valid(_start_btn):
		_start_btn.grab_focus()

func _unhandled_input(event: InputEvent) -> void:
	if Engine.get_process_frames() <= _opened_frame:
		return
	if event.is_action_pressed("pause") or event.is_action_pressed("ui_cancel"):
		if get_viewport() != null:
			get_viewport().set_input_as_handled()
		if _state == "running":
			_runner.cancel()
		else:
			_close()

func _close() -> void:
	if _runner != null and is_instance_valid(_runner) and _runner.running:
		_runner.cancel()
	if is_inside_tree():
		get_tree().paused = false
	closed.emit({"action": "back", "return_to": str(_args.get("return_to", "")), "report": _last_report})

func _set_state(new_state: String) -> void:
	_state = new_state
	var is_setup := new_state == "setup"
	var is_run := new_state == "running"
	var is_res := new_state == "results"
	if _dim != null:
		_dim.visible = not is_run
	if _setup_center != null:
		_setup_center.visible = is_setup
	if _run_banner != null:
		_run_banner.visible = is_run
	if _results_center != null:
		_results_center.visible = is_res
	mouse_filter = Control.MOUSE_FILTER_IGNORE if is_run else Control.MOUSE_FILTER_STOP
	if is_inside_tree():
		get_tree().paused = not is_run

# --- build UI -------------------------------------------------------------------------------

func _build() -> void:
	if _built:
		return
	_built = true

	_dim = ColorRect.new()
	_dim.name = "Dim"
	_dim.color = UiTheme.DIM_OVERLAY
	_dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_dim.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_dim)

	_build_setup_panel()
	_build_running_banner()
	_build_results_panel()

func _build_setup_panel() -> void:
	_setup_center = CenterContainer.new()
	_setup_center.name = "SetupCenter"
	_setup_center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_setup_center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_setup_center)

	var panel := PanelContainer.new()
	panel.name = "SetupPanel"
	panel.custom_minimum_size = Vector2(760, 0)
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.add_theme_stylebox_override("panel", UiTheme.panel_style(UiTheme.BG_PANEL_SOLID, UiTheme.BORDER, 1, 2))
	_setup_center.add_child(panel)

	var m := MarginContainer.new()
	m.add_theme_constant_override("margin_left", 32)
	m.add_theme_constant_override("margin_right", 32)
	m.add_theme_constant_override("margin_top", 26)
	m.add_theme_constant_override("margin_bottom", 26)
	panel.add_child(m)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 12)
	m.add_child(col)

	var head := HBoxContainer.new()
	col.add_child(head)
	var tag_col := VBoxContainer.new()
	tag_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tag_col.add_theme_constant_override("separation", 2)
	head.add_child(tag_col)
	tag_col.add_child(UiTheme.make_label("■  QUIETLOOM  //  DIAGNOSTICS", 12, UiTheme.AMBER_DEEP))
	var title := UiTheme.make_label("PERFORMANCE BENCHMARK", 30, UiTheme.AMBER)
	title.add_theme_font_override("font", UiTheme.font(true))
	tag_col.add_child(title)
	_back_btn = UiTheme.make_button("Back  [Esc]")
	_back_btn.name = "BackButton"
	_back_btn.custom_minimum_size = Vector2(150, 42)
	_back_btn.pressed.connect(_close)
	head.add_child(_back_btn)

	# System & graphics profile bar
	var gpu_name := "Headless" if DisplayServer.get_name() == "headless" else RenderingServer.get_video_adapter_name()
	var vp_sz := Game.world_viewport.size if (Game.world_viewport != null and is_instance_valid(Game.world_viewport)) else Vector2i(1600, 900)
	var gi_str := "ON" if bool(Settings.get_value("gi")) else "OFF"
	var prof_box := PanelContainer.new()
	prof_box.add_theme_stylebox_override("panel", UiTheme.panel_style(UiTheme.BG_DEEP, UiTheme.BORDER_SOFT, 1, 1))
	col.add_child(prof_box)
	var pm := MarginContainer.new()
	pm.add_theme_constant_override("margin_left", 14)
	pm.add_theme_constant_override("margin_right", 14)
	pm.add_theme_constant_override("margin_top", 10)
	pm.add_theme_constant_override("margin_bottom", 10)
	prof_box.add_child(pm)
	var prof_lbl := UiTheme.make_label(
		"GPU: %s   ·   Viewport: %dx%d   ·   Preset: %s   ·   GI: %s   ·   Scale: %d%%" % [
			gpu_name, vp_sz.x, vp_sz.y, str(Settings.get_value("gfx_preset")), gi_str,
			int(round(float(Settings.get_value("res_scale")) * 100.0))
		], 13, UiTheme.TEXT_DIM)
	prof_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	pm.add_child(prof_lbl)

	# Stage list
	col.add_child(UiTheme.make_section_label("BENCHMARK STAGES", 14, UiTheme.AMBER))
	for i in BenchmarkRunner.STAGES.size():
		var st: Dictionary = BenchmarkRunner.STAGES[i]
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		var num := UiTheme.make_label("%d." % (i + 1), 14, UiTheme.AMBER_DEEP)
		num.custom_minimum_size = Vector2(22, 0)
		row.add_child(num)
		var nm := UiTheme.make_label(str(st["name"]), 14, UiTheme.TEXT)
		nm.custom_minimum_size = Vector2(240, 0)
		row.add_child(nm)
		var ds := UiTheme.make_label(str(st["desc"]), 13, UiTheme.TEXT_DIM)
		ds.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		ds.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		row.add_child(ds)
		col.add_child(row)

	# Options
	col.add_child(UiTheme.make_section_label("OPTIONS", 14, UiTheme.AMBER))
	var dur_row := HBoxContainer.new()
	dur_row.add_theme_constant_override("separation", 12)
	var dur_lbl := UiTheme.make_label("Run duration", 15, UiTheme.TEXT)
	dur_lbl.custom_minimum_size = Vector2(220, 0)
	dur_row.add_child(dur_lbl)
	_preset_opt = OptionButton.new()
	_preset_opt.name = "DurationOption"
	_preset_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for pid: String in ["quick", "standard", "extended"]:
		_preset_opt.add_item(str(BenchmarkRunner.PRESETS[pid]["label"]))
	_preset_opt.selected = 1
	dur_row.add_child(_preset_opt)
	col.add_child(dur_row)

	_uncap_chk = CheckBox.new()
	_uncap_chk.name = "UncapCheck"
	_uncap_chk.text = "Uncap FPS & disable VSync during benchmark (restored afterwards)"
	_uncap_chk.button_pressed = true
	_uncap_chk.add_theme_font_size_override("font_size", 14)
	col.add_child(_uncap_chk)

	_no_auto_perf_chk = CheckBox.new()
	_no_auto_perf_chk.name = "DisableAutoPerfCheck"
	_no_auto_perf_chk.text = "Disable Adaptive Performance auto-downgrade during benchmark"
	_no_auto_perf_chk.button_pressed = true
	_no_auto_perf_chk.add_theme_font_size_override("font_size", 14)
	col.add_child(_no_auto_perf_chk)

	_prev_label = UiTheme.make_label("", 13, UiTheme.TEAL)
	_prev_label.name = "PreviousRunLabel"
	_update_previous_label()
	col.add_child(_prev_label)

	var btn_row := HBoxContainer.new()
	btn_row.add_theme_constant_override("separation", 12)
	col.add_child(btn_row)
	_start_btn = UiTheme.make_button("Start Benchmark", true)
	_start_btn.name = "StartBenchmarkButton"
	_start_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_start_btn.custom_minimum_size = Vector2(0, 46)
	_start_btn.pressed.connect(_on_start_pressed)
	btn_row.add_child(_start_btn)

	var tip := UiTheme.make_label("Tip: Press F3 at any time during gameplay to toggle the live Performance Monitor overlay.", 12, UiTheme.TEXT_FAINT)
	tip.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	col.add_child(tip)

func _build_running_banner() -> void:
	_run_banner = PanelContainer.new()
	_run_banner.name = "RunningBanner"
	_run_banner.visible = false
	_run_banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_run_banner.add_theme_stylebox_override("panel", UiTheme.panel_style(Color(UiTheme.INK.r, UiTheme.INK.g, UiTheme.INK.b, 0.90), UiTheme.AMBER, 1, 1))
	_run_banner.set_anchors_preset(Control.PRESET_TOP_WIDE)
	_run_banner.offset_left = 260.0
	_run_banner.offset_right = -260.0
	_run_banner.offset_top = 14.0
	_run_banner.offset_bottom = 114.0
	add_child(_run_banner)

	var m := MarginContainer.new()
	m.add_theme_constant_override("margin_left", 18)
	m.add_theme_constant_override("margin_right", 18)
	m.add_theme_constant_override("margin_top", 10)
	m.add_theme_constant_override("margin_bottom", 10)
	_run_banner.add_child(m)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 6)
	m.add_child(col)

	var top_row := HBoxContainer.new()
	col.add_child(top_row)
	_run_stage_lbl = UiTheme.make_label("BENCHMARK RUNNING...", 16, UiTheme.AMBER)
	_run_stage_lbl.add_theme_font_override("font", UiTheme.font(true))
	_run_stage_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top_row.add_child(_run_stage_lbl)
	_run_stats_lbl = UiTheme.make_label("-- FPS  (-- ms)", 15, UiTheme.GREEN)
	top_row.add_child(_run_stats_lbl)

	_run_desc_lbl = UiTheme.make_label("", 13, UiTheme.TEXT_DIM)
	col.add_child(_run_desc_lbl)

	var bot_row := HBoxContainer.new()
	bot_row.add_theme_constant_override("separation", 12)
	col.add_child(bot_row)
	_run_bar = ProgressBar.new()
	_run_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_run_bar.custom_minimum_size = Vector2(0, 14)
	_run_bar.min_value = 0.0
	_run_bar.max_value = 100.0
	_run_bar.show_percentage = false
	bot_row.add_child(_run_bar)
	bot_row.add_child(UiTheme.make_label("[Esc] Cancel", 12, UiTheme.TEXT_FAINT))

func _build_results_panel() -> void:
	_results_center = CenterContainer.new()
	_results_center.name = "ResultsCenter"
	_results_center.visible = false
	_results_center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_results_center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_results_center)

	var panel := PanelContainer.new()
	panel.name = "ResultsPanel"
	panel.custom_minimum_size = Vector2(960, 680)
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.add_theme_stylebox_override("panel", UiTheme.panel_style(UiTheme.BG_PANEL_SOLID, UiTheme.BORDER, 1, 2))
	_results_center.add_child(panel)

	var m := MarginContainer.new()
	m.add_theme_constant_override("margin_left", 30)
	m.add_theme_constant_override("margin_right", 30)
	m.add_theme_constant_override("margin_top", 22)
	m.add_theme_constant_override("margin_bottom", 22)
	panel.add_child(m)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 10)
	m.add_child(col)

	var head := HBoxContainer.new()
	col.add_child(head)
	var t_lbl := UiTheme.make_label("BENCHMARK RESULTS", 28, UiTheme.AMBER)
	t_lbl.add_theme_font_override("font", UiTheme.font(true))
	t_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(t_lbl)

	var again_btn := UiTheme.make_button("Run Again")
	again_btn.name = "RunAgainButton"
	again_btn.custom_minimum_size = Vector2(130, 40)
	again_btn.pressed.connect(func() -> void: _set_state("setup"))
	head.add_child(again_btn)

	var copy_btn := UiTheme.make_button("Copy Summary")
	copy_btn.name = "CopySummaryButton"
	copy_btn.custom_minimum_size = Vector2(150, 40)
	copy_btn.pressed.connect(_on_copy_summary)
	head.add_child(copy_btn)

	var done_btn := UiTheme.make_button("Done  [Esc]", true)
	done_btn.name = "DoneButton"
	done_btn.custom_minimum_size = Vector2(140, 40)
	done_btn.pressed.connect(_close)
	head.add_child(done_btn)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	col.add_child(scroll)

	_results_body = VBoxContainer.new()
	_results_body.name = "ResultsBody"
	_results_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_results_body.add_theme_constant_override("separation", 10)
	scroll.add_child(_results_body)

	_results_status = UiTheme.make_label("", 12, UiTheme.TEAL)
	_results_status.name = "ResultsStatus"
	col.add_child(_results_status)

func _update_previous_label() -> void:
	if _prev_label == null:
		return
	if _previous_report.is_empty():
		_prev_label.text = "No previous benchmark report found in %s." % BenchmarkRunner.report_dir()
		_prev_label.add_theme_color_override("font_color", UiTheme.TEXT_FAINT)
	else:
		var ov: Dictionary = _previous_report.get("overall", {})
		var sys: Dictionary = _previous_report.get("system", {})
		_prev_label.text = "Last run (%s, %s):  Score %d  ·  %.1f avg FPS  ·  %.1f 1%% low FPS" % [
			str(_previous_report.get("timestamp_iso", "?")),
			str(sys.get("gfx_preset", "?")),
			int(ov.get("score", 0)),
			float(ov.get("avg_fps", 0.0)),
			float(ov.get("low1_fps", 0.0)),
		]
		_prev_label.add_theme_color_override("font_color", UiTheme.TEAL)

# --- actions & callbacks --------------------------------------------------------------------

func _on_start_pressed() -> void:
	var presets: Array[String] = ["quick", "standard", "extended"]
	var pid: String = presets[clampi(_preset_opt.selected if _preset_opt != null else 1, 0, presets.size() - 1)]
	if _args.has("preset"):
		pid = str(_args["preset"])
	var opts := {
		"preset": pid,
		"uncap_fps": _uncap_chk.button_pressed if _uncap_chk != null else true,
		"disable_auto_perf": _no_auto_perf_chk.button_pressed if _no_auto_perf_chk != null else true,
	}
	if _args.has("frames"):
		opts["frames"] = int(_args["frames"])
	if _args.has("settle"):
		opts["settle"] = int(_args["settle"])
	_set_state("running")
	_runner.start(opts)

func _on_stage_started(index: int, total: int, stage: Dictionary) -> void:
	if _run_stage_lbl != null:
		_run_stage_lbl.text = "STAGE %d / %d  —  %s" % [index + 1, total, str(stage.get("name", "")).to_upper()]
	if _run_desc_lbl != null:
		_run_desc_lbl.text = str(stage.get("desc", ""))
	if _run_bar != null:
		_run_bar.value = 0.0

func _on_stage_progress(index: int, total: int, phase: String, progress: float, live_fps: float, live_ms: float) -> void:
	if _run_stats_lbl != null:
		var ptxt := "WARMUP" if phase == "settling" else "LIVE"
		_run_stats_lbl.text = "[%s]  %5.1f FPS   (%.2f ms)" % [ptxt, live_fps, live_ms]
		var col := UiTheme.GREEN if live_fps >= 55.0 else (UiTheme.AMBER if live_fps >= 30.0 else UiTheme.RED)
		_run_stats_lbl.add_theme_color_override("font_color", col)
	if _run_bar != null:
		var overall_pct := ((float(index) + progress) / float(maxi(1, total))) * 100.0
		_run_bar.value = overall_pct

func _on_stage_finished(_index: int, _result: Dictionary) -> void:
	pass

func _on_benchmark_cancelled() -> void:
	_set_state("setup")
	Ev.toast("Benchmark cancelled.", "warn")

func _on_benchmark_finished(report: Dictionary) -> void:
	_last_report = report
	_last_saved_path = BenchmarkRunner.save_report(report)
	_populate_results(report)
	_set_state("results")
	if _last_saved_path != "":
		var abs_path := ProjectSettings.globalize_path(_last_saved_path)
		if _results_status != null:
			_results_status.text = "Saved report to %s" % abs_path
	_previous_report = report
	_update_previous_label()

func _populate_results(report: Dictionary) -> void:
	for ch: Node in _results_body.get_children():
		ch.queue_free()

	var ov: Dictionary = report.get("overall", {})
	var sys: Dictionary = report.get("system", {})
	var stages: Array = report.get("stages", [])

	# Overall hero card
	var hero := PanelContainer.new()
	hero.add_theme_stylebox_override("panel", UiTheme.panel_style(UiTheme.BG_DEEP, UiTheme.AMBER_DEEP, 1, 1))
	_results_body.add_child(hero)
	var hm := MarginContainer.new()
	hm.add_theme_constant_override("margin_left", 18)
	hm.add_theme_constant_override("margin_right", 18)
	hm.add_theme_constant_override("margin_top", 14)
	hm.add_theme_constant_override("margin_bottom", 14)
	hero.add_child(hm)

	var hrow := HBoxContainer.new()
	hrow.add_theme_constant_override("separation", 24)
	hm.add_child(hrow)

	var score_col := VBoxContainer.new()
	score_col.custom_minimum_size = Vector2(210, 0)
	hrow.add_child(score_col)
	score_col.add_child(UiTheme.make_label("QUIETLOOM SCORE", 12, UiTheme.TEXT_FAINT))
	var score_lbl := UiTheme.make_label("%d" % int(ov.get("score", 0)), 42, UiTheme.AMBER)
	score_lbl.add_theme_font_override("font", UiTheme.font(true))
	score_col.add_child(score_lbl)
	var grade_lbl := UiTheme.make_label(str(ov.get("grade", "OK")), 15, UiTheme.kind_color(str(ov.get("grade_kind", "info"))))
	grade_lbl.add_theme_font_override("font", UiTheme.font(true))
	score_col.add_child(grade_lbl)

	var metrics_col := VBoxContainer.new()
	metrics_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	metrics_col.add_theme_constant_override("separation", 4)
	hrow.add_child(metrics_col)
	var avg_fps := float(ov.get("avg_fps", 0.0))
	var low1_fps := float(ov.get("low1_fps", 0.0))
	var delta_txt := ""
	if not _previous_report.is_empty():
		var prev_ov: Dictionary = _previous_report.get("overall", {})
		var prev_fps := float(prev_ov.get("avg_fps", 0.0))
		if prev_fps > 0.1:
			var dfps := avg_fps - prev_fps
			var pct := (dfps / prev_fps) * 100.0
			delta_txt = "   (%+.1f FPS / %+.1f%% vs last run)" % [dfps, pct]
	var fps_line := UiTheme.make_label("AVG: %.1f FPS   ·   1%% LOW: %.1f FPS%s" % [avg_fps, low1_fps, delta_txt], 17, UiTheme.TEXT)
	fps_line.add_theme_font_override("font", UiTheme.font(true))
	metrics_col.add_child(fps_line)
	metrics_col.add_child(UiTheme.make_label(
		"Frame time: avg %.2f ms   ·   p95 %.2f ms   ·   p99 %.2f ms   ·   max spike %.2f ms" % [
			float(ov.get("avg_ms", 0.0)), float(ov.get("p95_ms", 0.0)),
			float(ov.get("p99_ms", 0.0)), float(ov.get("max_ms", 0.0))
		], 13, UiTheme.TEXT_DIM))
	metrics_col.add_child(UiTheme.make_label(
		"Engine: proc %.2f ms   ·   phys %.2f ms   ·   draws %.0f   ·   peak mem %.0f MB" % [
			float(ov.get("process_ms", 0.0)), float(ov.get("physics_ms", 0.0)),
			float(ov.get("draw_calls", 0.0)), float(ov.get("peak_mem_mb", 0.0))
		], 13, UiTheme.TEXT_DIM))
	metrics_col.add_child(UiTheme.make_label(
		"Config: %s  |  %s  |  Preset %s  |  GI %s  |  Godot %s" % [
			str(sys.get("gpu", "?")), str(sys.get("viewport", "?")),
			str(sys.get("gfx_preset", "?")), "ON" if bool(sys.get("gi", false)) else "OFF",
			str(sys.get("godot", "?"))
		], 12, UiTheme.TEXT_FAINT))

	# Per-stage breakdown cards with sparklines
	_results_body.add_child(UiTheme.make_section_label("PER-STAGE BREAKDOWN", 14, UiTheme.AMBER))
	for s_v: Variant in stages:
		if not (s_v is Dictionary):
			continue
		var s: Dictionary = s_v
		_results_body.add_child(_make_stage_card(s))

func _make_stage_card(s: Dictionary) -> Control:
	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel", UiTheme.panel_style(Color(0.080, 0.065, 0.050, 0.94), UiTheme.BORDER_SOFT, 1, 1))
	var m := MarginContainer.new()
	m.add_theme_constant_override("margin_left", 14)
	m.add_theme_constant_override("margin_right", 14)
	m.add_theme_constant_override("margin_top", 10)
	m.add_theme_constant_override("margin_bottom", 10)
	card.add_child(m)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 16)
	m.add_child(row)

	var left := VBoxContainer.new()
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.add_theme_constant_override("separation", 3)
	row.add_child(left)

	var sfps := float(s.get("avg_fps", 0.0))
	var slow1 := float(s.get("low1_fps", 0.0))
	var fcol := UiTheme.GREEN if sfps >= 55.0 else (UiTheme.AMBER if sfps >= 30.0 else UiTheme.RED)
	var h := HBoxContainer.new()
	left.add_child(h)
	var nm := UiTheme.make_label(str(s.get("name", s.get("id", "Stage"))), 15, UiTheme.TEXT)
	nm.add_theme_font_override("font", UiTheme.font(true))
	nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(nm)
	var flbl := UiTheme.make_label("%.1f FPS  (1%% low %.1f)" % [sfps, slow1], 14, fcol)
	flbl.add_theme_font_override("font", UiTheme.font(true))
	h.add_child(flbl)

	left.add_child(UiTheme.make_label(
		"avg %.2fms  |  p50 %.2fms  |  p95 %.2fms  |  max %.2fms  |  proc %.2fms  |  phys %.2fms  |  draws %.0f" % [
			float(s.get("avg_ms", 0.0)), float(s.get("p50_ms", 0.0)), float(s.get("p95_ms", 0.0)),
			float(s.get("max_ms", 0.0)), float(s.get("process_ms", 0.0)), float(s.get("physics_ms", 0.0)),
			float(s.get("draw_calls", 0.0))
		], 12, UiTheme.TEXT_DIM))

	var spark := _Sparkline.new()
	spark.custom_minimum_size = Vector2(210, 44)
	spark.samples = s.get("sparkline", [])
	row.add_child(spark)
	return card

func _on_copy_summary() -> void:
	if _last_report.is_empty():
		return
	var ov: Dictionary = _last_report.get("overall", {})
	var sys: Dictionary = _last_report.get("system", {})
	var lines: Array[String] = [
		"QUIETLOOM Benchmark (%s)" % str(_last_report.get("timestamp_iso", "")),
		"System: %s | %s | Preset %s | GI %s | Godot %s" % [
			str(sys.get("gpu", "?")), str(sys.get("viewport", "?")),
			str(sys.get("gfx_preset", "?")), "ON" if bool(sys.get("gi", false)) else "OFF",
			str(sys.get("godot", "?"))
		],
		"Overall: Score %d (%s) | %.1f avg FPS | %.1f 1%% low FPS | %.2f ms avg | %.2f ms p95" % [
			int(ov.get("score", 0)), str(ov.get("grade", "")),
			float(ov.get("avg_fps", 0.0)), float(ov.get("low1_fps", 0.0)),
			float(ov.get("avg_ms", 0.0)), float(ov.get("p95_ms", 0.0))
		],
	]
	for s_v: Variant in _last_report.get("stages", []):
		if s_v is Dictionary:
			var s: Dictionary = s_v
			lines.append("  - %s: %.1f FPS (1%% low %.1f), avg %.2fms, p95 %.2fms, max %.2fms, draws %.0f" % [
				str(s.get("name", "")), float(s.get("avg_fps", 0.0)), float(s.get("low1_fps", 0.0)),
				float(s.get("avg_ms", 0.0)), float(s.get("p95_ms", 0.0)), float(s.get("max_ms", 0.0)),
				float(s.get("draw_calls", 0.0))
			])
	DisplayServer.clipboard_set("\n".join(lines))
	if _results_status != null:
		_results_status.text = "Copied benchmark summary to clipboard."

class _Sparkline extends Control:
	var samples: Array = []
	func _draw() -> void:
		var sz := size
		if sz.x < 4.0 or sz.y < 4.0:
			return
		draw_rect(Rect2(Vector2.ZERO, sz), Color(0.035, 0.028, 0.020, 0.95))
		draw_rect(Rect2(Vector2.ZERO, sz), UiTheme.BORDER_SOFT, false, 1.0)
		var max_ms := 40.0
		for v_v: Variant in samples:
			max_ms = maxf(max_ms, float(v_v))
		var y60 := sz.y - (16.67 / max_ms) * sz.y
		draw_line(Vector2(0.0, y60), Vector2(sz.x, y60), Color(UiTheme.GREEN.r, UiTheme.GREEN.g, UiTheme.GREEN.b, 0.25), 1.0)
		var n := samples.size()
		if n == 0:
			return
		var w := sz.x / float(n)
		for i in n:
			var ms := float(samples[i])
			var h := clampf(ms / max_ms, 0.03, 1.0) * (sz.y - 2.0)
			var col := UiTheme.GREEN if ms <= 18.0 else (UiTheme.AMBER if ms <= 33.4 else UiTheme.RED)
			draw_line(Vector2(float(i) * w + w * 0.5, sz.y - 1.0), Vector2(float(i) * w + w * 0.5, sz.y - 1.0 - h), col, maxf(1.0, w))
