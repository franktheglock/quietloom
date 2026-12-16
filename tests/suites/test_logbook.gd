extends RefCounted
## Logbook screen tests: opens headless with 0 and 500 entries, row pooling (16 reusable rows),
## listing/selection/scrolling, category switching via API and Tab, search, detail contents,
## rename through the screen (NamePrompt modal, confirm + keep), closing via its `closed` signal
## with J / Esc, open-with-500 timing (< 300 ms), and opening/closing through the real main.

const MAIN_SCENE := "res://src/main.tscn"
const SYNTH_COUNT := 500
const KINDS: Array[String] = ["planet", "moon", "star", "station", "wreck", "ship", "anomaly", "flora", "creature", "mineral", "asteroid", "poi"]

var _closed_count: int = 0
var _main: Node = null

func _on_closed() -> void:
	_closed_count += 1

func _key(code: int, shift: bool = false) -> InputEventKey:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.physical_keycode = code
	ev.pressed = true
	ev.shift_pressed = shift
	return ev

func _make_screen(t: TestCtx, d: Discoveries) -> LogbookScreen:
	var s := LogbookScreen.new()
	s.setup({"discoveries": d})
	t.tree.root.add_child(s)
	s.position = Vector2.ZERO
	s.size = Vector2(1600.0, 900.0)
	return s

func _seed_entries(d: Discoveries) -> void:
	for i in SYNTH_COUNT:
		var kind: String = KINDS[i % KINDS.size()]
		var meta: Dictionary = {}
		var base := "%s %s %d" % [["Thal", "Oren", "Vess", "Kael", "Ixi"][i % 5], kind.capitalize(), i]
		var where := "Solace %d" % (i % 17) if i % 3 != 0 else "KX-%03d" % (100 + i % 800)
		match kind:
			"planet":
				meta = {"biome": ["verdant", "desert", "barren", "frozen"][i % 4], "planet": base}
				base = "Thal %s %d" % [["II", "III", "IV", "V"][i % 4], i]
			"flora", "creature":
				meta = {"biome": "verdant", "planet": "Thal II"}
			"anomaly":
				meta = {"anomaly_kind": ["lens", "quiet_pocket", "cradle", "signal"][i % 4]}
		d.register_scan({"id": "%s:syn:%d" % [kind, i], "kind": kind, "base_name": base, "where": where, "system_id": i % 20, "body_id": "b:%d" % i, "meta": meta})

func run(t: TestCtx) -> void:
	await t.step(1)
	await _test_empty(t)
	var d := Discoveries.new(false)
	_seed_entries(d)
	await _test_500(t, d)
	await _test_main(t)
	# Leave no paused tree or autoload listeners behind.
	t.release_all()
	if t.tree.paused:
		t.tree.paused = false
	Sfx.stop_all()
	await t.step(2)

# --- 0 entries --------------------------------------------------------------------------------

func _test_empty(t: TestCtx) -> void:
	print("   -- empty logbook --")
	var d := Discoveries.new(false)
	var s := _make_screen(t, d)
	await t.tree.process_frame
	t.eq(s.record_count(), 0, "empty logbook lists 0 entries")
	t.eq(s.visible_row_count(), 0, "no visible rows with 0 entries")
	t.eq(s.selected_id(), "", "nothing selected with 0 entries")
	t.ok(s.selected_detail().is_empty(), "empty detail with 0 entries")
	t.eq(s.row_pool_size(), 16, "row pool is 16 controls")
	t.ok(s.active_prompt() == null, "no prompt on empty logbook")
	s.set_category("planets")
	t.eq(s.record_count(), 0, "planets category empty")
	s.set_category("species")
	t.eq(s.record_count(), 4, "species category lists the 4 intelligent species with an empty logbook")
	var det := s.selected_detail()
	t.eq(str(det.get("type", "")), "species", "species row selected")
	t.eq(str(det.get("title", "")), "Meridian", "first species is Meridian")
	t.ok(str(det.get("desc", "")).length() > 20, "species detail has notes")
	s.set_category("signals")
	t.eq(s.record_count(), 7, "signals category lists the 7 story steps")
	var sdet := s.selected_detail()
	t.eq(str(sdet.get("type", "")), "signal", "signal row selected")
	t.ok(str(sdet.get("desc", "")).length() > 10, "signal detail shows the objective")
	t.eq(str(sdet.get("status", "")), "current", "first signal is current")
	s.set_category("story")
	t.eq(s.record_count(), 0, "story category empty before any clue is recovered")
	var counts := s.category_counts()
	t.eq(int(counts.get("all", -1)), 0, "count for All is 0")
	t.eq(int(counts.get("species", -1)), 4, "count for Species is 4")
	t.eq(int(counts.get("signals", -1)), 7, "count for Signals is 7")
	t.eq(int(counts.get("story", -1)), 0, "count for Story is 0")
	t.ok(not s.rename_selected("Nope"), "rename on empty/virtual rows fails cleanly")
	t.ok(s.begin_rename() == null, "begin_rename returns null on virtual rows")
	_closed_count = 0
	s.closed.connect(_on_closed)
	s._close()
	t.eq(_closed_count, 1, "closed signal emitted once")
	t.ok(not t.tree.paused, "closing empty direct logbook leaves tree unpaused")
	s.queue_free()
	await t.tree.process_frame

# --- 500 entries ------------------------------------------------------------------------------

func _test_500(t: TestCtx, d: Discoveries) -> void:
	print("   -- logbook with 500 entries --")
	t.eq(d.count(), SYNTH_COUNT, "seeded 500 entries")
	var t0 := Time.get_ticks_usec()
	var s := LogbookScreen.new()
	s.setup({"discoveries": d})
	t.tree.root.add_child(s)
	s.position = Vector2.ZERO
	s.size = Vector2(1600.0, 900.0)
	await t.tree.process_frame
	var ms := float(Time.get_ticks_usec() - t0) / 1000.0
	print("   logbook open with 500 entries: %.2f ms" % ms)
	t.ok(ms < 300.0, "logbook opens with 500 entries in under 300 ms (%.2f ms)" % ms)
	t.eq(s.record_count(), SYNTH_COUNT, "all 500 entries listed")
	t.eq(s.row_pool_size(), 16, "row pool stays small (16 reusable controls)")
	t.eq(s._vbox.get_child_count(), 18, "scroll list holds only 16 rows + 2 spacers (not 500 nodes)")
	t.eq(s.visible_row_count(), 16, "16 rows visible in the pool")
	var counts := s.category_counts()
	t.eq(int(counts.get("all", -1)), SYNTH_COUNT, "All count == 500")
	t.eq(int(counts.get("planets", -1)), d.entries_of_kind("planet").size() + d.entries_of_kind("moon").size() + d.entries_of_kind("poi").size(), "Planets count matches planet+moon+poi entries")
	t.eq(int(counts.get("minerals", -1)), d.entries_of_kind("mineral").size() + d.entries_of_kind("asteroid").size(), "Minerals count matches mineral+asteroid")
	t.eq(int(counts.get("anomalies", -1)), d.entries_of_kind("anomaly").size(), "Anomalies count")
	t.ok(int(counts.get("species", -1)) == 4 and int(counts.get("signals", -1)) == 7, "virtual counts present alongside real entries")
	# Selection + detail of the first entry.
	t.eq(s.selected, 0, "first entry selected by default")
	var first_id := str(s.records[0].get("id", ""))
	t.eq(s.selected_id(), first_id, "selected id is the first record")
	var det := s.selected_detail()
	t.eq(str(det.get("type", "")), "entry", "detail type is entry")
	var e0 := d.entry(first_id)
	t.eq(str(det.get("title", "")), str(e0.get("name", "")), "detail title matches entry name")
	t.eq(str(det.get("desc", "")), str(e0.get("desc", "")), "detail shows the description")
	var facts: Array = det.get("facts", [])
	t.ok(facts.size() >= 2 and facts.size() <= 4, "detail lists 2-4 facts")
	t.eq(int(det.get("reward_paid", -1)), int(e0.get("reward_paid", -2)), "detail shows the reward paid")
	t.eq(str(det.get("where", "")), str(e0.get("where", "")), "detail shows the system")
	# Row pool contents follow the scroll position: jump to the last entry.
	s.select_index(SYNTH_COUNT - 1)
	await t.tree.process_frame
	t.eq(s.selected_id(), str(s.records[SYNTH_COUNT - 1].get("id", "")), "last entry selected")
	t.ok(s._scroll.scroll_vertical > 0, "list scrolled down for the last entry")
	t.ok(s.visible_row_count() >= 12 and s.visible_row_count() <= 16, "pool shows only the tail rows at the bottom (%d visible)" % s.visible_row_count())
	var first_row_idx := int(s._rows[0].get("index"))
	t.ok(first_row_idx >= SYNTH_COUNT - 16, "pool shows the tail of the list (first pool index %d)" % first_row_idx)
	var last_det := s.selected_detail()
	t.eq(str(last_det.get("title", "")), str(d.entry(str(s.records[SYNTH_COUNT - 1].get("id", ""))).get("name", "")), "last entry detail matches")
	s.select_index(250)
	await t.tree.process_frame
	t.eq(s.selected, 250, "middle entry selected")
	var mid_first := int(s._rows[0].get("index"))
	t.ok(mid_first <= 250 and mid_first + 16 > 250, "pool window contains the middle selection (%d..%d)" % [mid_first, mid_first + 15])
	# Category switching through the API.
	t.ok(s.set_category("planets"), "switch to Planets")
	t.eq(s.category, "planets", "category is planets")
	var planets_n := d.entries_of_kind("planet").size() + d.entries_of_kind("moon").size() + d.entries_of_kind("poi").size()
	t.eq(s.record_count(), planets_n, "Planets shows only planet/moon/poi entries")
	var only_planets := true
	for rec: Dictionary in s.records:
		if not ["planet", "moon", "poi"].has(str(rec.get("kind", ""))):
			only_planets = false
	t.ok(only_planets, "every record in Planets has a planet/moon/poi kind")
	t.ok(s.set_category("anomalies"), "switch to Anomalies")
	t.eq(s.record_count(), d.entries_of_kind("anomaly").size(), "Anomalies count matches")
	t.ok(str(s.selected_detail().get("desc", "")).length() > 20, "anomaly detail generated")
	t.ok(s.set_category("minerals"), "switch to Minerals")
	t.eq(s.record_count(), d.entries_of_kind("mineral").size() + d.entries_of_kind("asteroid").size(), "Minerals shows mineral + asteroid entries")
	t.ok(s.set_category("creatures"), "switch to Creatures")
	t.ok(s.record_count() > 0 and str(s.records[0].get("kind", "")) == "creature", "Creatures shows creature entries")
	t.ok(s.set_category("stars"), "switch to Stars")
	t.ok(s.record_count() > 0 and str(s.records[0].get("kind", "")) == "star", "Stars shows star entries")
	t.ok(not s.set_category("nonsense"), "unknown category rejected")
	# Search within a category and across all.
	t.ok(s.set_category("all"), "back to All")
	s.set_search("Thal")
	t.eq(s.record_count(), d.search("Thal").size(), "search 'Thal' matches Discoveries.search count")
	t.ok(s.record_count() > 0 and s.record_count() < SYNTH_COUNT, "search narrows the list")
	s.set_search("no-such-thing-zzz")
	t.eq(s.record_count(), 0, "unmatched search leaves an empty list")
	t.eq(s.visible_row_count(), 0, "no rows visible when nothing matches")
	s.set_search("")
	t.eq(s.record_count(), SYNTH_COUNT, "clearing search restores all entries")
	t.eq(s.visible_row_count(), 16, "rows restored after clearing search")
	# Keyboard: Tab cycles categories, arrows move selection, Enter opens rename.
	await t.tree.process_frame
	await t.tree.process_frame
	_closed_count = 0
	s.closed.connect(_on_closed)
	s.set_category("all")
	s.select_index(3)
	s._input(_key(KEY_TAB))
	t.eq(s.category, "planets", "Tab switches to the next category")
	s._input(_key(KEY_TAB, true))
	t.eq(s.category, "all", "Shift+Tab switches back")
	s.select_index(0)
	s._input(_key(KEY_DOWN))
	t.eq(s.selected, 1, "Down arrow selects the next entry")
	s._input(_key(KEY_UP))
	t.eq(s.selected, 0, "Up arrow selects the previous entry")
	s._input(_key(KEY_END))
	t.eq(s.selected, s.record_count() - 1, "End jumps to the last entry")
	s._input(_key(KEY_HOME))
	t.eq(s.selected, 0, "Home jumps to the first entry")
	# Enter opens the rename prompt for the selected real entry.
	var sel_id := s.selected_id()
	var orig_name := str(d.entry(sel_id).get("name", ""))
	s._input(_key(KEY_ENTER))
	await t.tree.process_frame
	var np := s.active_prompt()
	t.ok(np is NamePrompt, "Enter opens the NamePrompt modal for the selected entry")
	t.ok(t.tree.paused, "NamePrompt pauses the world")
	if np != null:
		t.ok(np.field != null and str(np.field.text) == orig_name, "prompt field is prefilled with the generated name")
		np.confirm_with("Aurora's Rest")
		await t.tree.process_frame
	t.ok(s.active_prompt() == null, "prompt closed after confirm")
	t.ok(not t.tree.paused, "closing the prompt restores the unpaused state")
	t.eq(str(d.entry(sel_id).get("name", "")), "Aurora's Rest", "rename from the screen updates the entry in Discoveries")
	t.ok(bool(d.entry(sel_id).get("named_by_player", false)), "renamed entry is flagged named_by_player")
	t.eq(s.selected_id(), sel_id, "selection stays on the renamed entry")
	var rdet := s.selected_detail()
	t.eq(str(rdet.get("title", "")), "Aurora's Rest", "detail title shows the new name")
	t.eq(str(rdet.get("desc", "")), str(d.entry(sel_id).get("desc", "")), "description intact after rename")
	# Rename through the button path / rename_selected helper, then Keep name path.
	t.ok(s.rename_selected("Second Name"), "rename_selected opens the prompt and confirms")
	await t.tree.process_frame
	t.eq(str(d.entry(sel_id).get("name", "")), "Second Name", "second rename applied")
	# Keep name: prefill is prefilled with current name, keep leaves it untouched.
	var np2 := s.begin_rename()
	t.ok(np2 is NamePrompt, "begin_rename opens the prompt")
	if np2 != null:
		np2.keep()
		await t.tree.process_frame
	t.eq(str(d.entry(sel_id).get("name", "")), "Second Name", "Keep name leaves the entry name unchanged")
	t.ok(s.active_prompt() == null, "prompt cleared after Keep")
	# Prompt blank text keeps the generated name (rejects empty rename).
	var np3 := s.begin_rename()
	if np3 != null:
		np3.confirm_with("   ")
		await t.tree.process_frame
	t.eq(str(d.entry(sel_id).get("name", "")), "Second Name", "blank confirm keeps the current name")
	# Long names clamp through the field (LineEdit max_length 28) and Discoveries.clean_name.
	var np4 := s.begin_rename()
	if np4 != null:
		t.eq(np4.field.max_length, 28, "name field enforces a 28-character limit")
		np4.confirm_with("Abcdefghijklmnopqrstuvwxyz0123456789")
		await t.tree.process_frame
	t.eq(str(d.entry(sel_id).get("name", "")), "Abcdefghijklmnopqrstuvwxyz01", "long name is clamped to 28 characters")
	t.eq(str(d.entry(sel_id).get("name", "")).length(), 28, "clamped name length is 28")
	# Story / signals virtual rows reflect progress.
	d.notify("anomaly_scanned", {"kind": "lens"})
	t.eq(d.story_step, 1, "story advanced for virtual category checks")
	s.set_category("story")
	t.eq(s.record_count(), 1, "Story lists one recovered clue after step 1")
	var st_det := s.selected_detail()
	t.eq(str(st_det.get("type", "")), "story", "story row selected")
	t.ok(str(st_det.get("desc", "")).find("lens bends more than light") >= 0, "story detail shows the recovered clue")
	s.set_category("signals")
	t.eq(s.record_count(), 7, "Signals still lists all 7 steps")
	t.eq(str(s.selected_detail().get("status", "")), "completed", "completed step marked completed")
	s.select_id("signal:1")
	t.eq(str(s.selected_detail().get("status", "")), "current", "step 2 marked current")
	s.select_id("signal:5")
	t.ok(str(s.selected_detail().get("title", "")).begins_with("Unresolved"), "locked future steps are not spoiled")
	# Close via J key emits closed once.
	_closed_count = 0
	await t.tree.process_frame
	s._input(_key(KEY_J))
	t.eq(_closed_count, 1, "J closes the logbook via the closed signal")
	s._input(_key(KEY_J))
	t.eq(_closed_count, 1, "closed emitted only once")
	# Esc also closes (fresh screen).
	s.queue_free()
	await t.tree.process_frame
	var s2 := _make_screen(t, d)
	await t.tree.process_frame
	await t.tree.process_frame
	_closed_count = 0
	s2.closed.connect(_on_closed)
	s2._input(_key(KEY_ESCAPE))
	t.eq(_closed_count, 1, "Esc closes the logbook")
	s2.queue_free()
	await t.tree.process_frame
	t.ok(not t.tree.paused, "tree not paused after logbook closed")

# --- real main integration --------------------------------------------------------------------

func _test_main(t: TestCtx) -> void:
	print("   -- logbook in real main --")
	await t.step(1)
	var prev_seed := Game.galaxy_seed
	Game.galaxy_seed = Galaxy.DEFAULT_SEED
	var scene: PackedScene = load(MAIN_SCENE)
	_main = scene.instantiate()
	_main.set("forced_mode", "galaxy")
	t.tree.root.add_child(_main)
	await t.step(4)
	var ui_v: Variant = Game.ui
	t.ok(ui_v is ScreenManager, "main has a ScreenManager")
	if not (ui_v is ScreenManager):
		_main.queue_free()
		return
	var ui := ui_v as ScreenManager
	t.ok(ui.is_registered("logbook"), "logbook registered")
	var node := ui.open("logbook")
	t.ok(node is LogbookScreen, "ScreenManager opens LogbookScreen from the registry")
	t.ok(ui.is_open("logbook"), "logbook is open")
	t.ok(t.tree.paused, "logbook open pauses the world")
	await t.tree.process_frame
	await t.tree.process_frame
	var screen := node as LogbookScreen
	if screen != null:
		t.ok(screen.discoveries == _main.get("discoveries"), "logbook uses the main Discoveries provider")
		var det := screen.selected_detail()
		t.ok(det.is_empty() or str(det.get("type", "")) == "entry", "fresh logbook opens cleanly")
		# Add an entry through main's Discoveries and refresh by reopening.
		var md: Discoveries = _main.get("discoveries") as Discoveries
		md.register_scan({"id": "star:0", "kind": "star", "base_name": "Solace", "where": "Solace", "system_id": 0, "meta": {"star_type": "G"}})
		md.rename("star:0", "Hearth Star")
		ui.close(screen)
		await t.tree.process_frame
		t.ok(not ui.is_open("logbook"), "ui.close closes the logbook")
		t.ok(not t.tree.paused, "tree unpaused after closing via ui.close")
		var node2 := ui.open("logbook")
		await t.tree.process_frame
		await t.tree.process_frame
		var screen2 := node2 as LogbookScreen
		if screen2 != null:
			t.eq(screen2.record_count(), 1, "reopened logbook lists the new entry")
			t.eq(screen2.selected_detail().get("title", ""), "Hearth Star", "reopened logbook shows the renamed entry")
			# J closes through the logbook's own key handler and ScreenManager sees the closed signal.
			screen2._input(_key(KEY_J))
			await t.tree.process_frame
			await t.tree.process_frame
			t.ok(not ui.is_open("logbook"), "J closes the logbook through the screen's closed signal")
			t.ok(not t.tree.paused, "world resumes after closing the logbook with J")
	# Cleanup.
	_main.queue_free()
	_main = null
	await t.step(4)
	Game.galaxy_seed = prev_seed
