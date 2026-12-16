extends RefCounted
## Language / ruins / mystery tests: learned words per species (native + english lookup, dupes,
## unknown words, word_learned event), inscriptions recorded from scanned ruins/glyphs and
## translated word-by-word as words are learned, bar phrase learning, relic_shard reward from
## Lanternkeeper cradles (into Inventory, once per discovery), mystery completion event + choice
## + epilogue screen + free play, DecipherScreen UI, save/load provider "language", and real-main
## integration (scan -> learned words/relic -> epilogue screen).

const MAIN_SCENE := "res://src/main.tscn"

var _word_events: Array = []
var _mystery_ready: Array = []
var _mystery_completed: Array = []
var _relic_events: Array = []
var _main: Node = null

func _on_word(d: Dictionary) -> void:
	_word_events.append(d.duplicate())

func _on_ready(d: Dictionary) -> void:
	_mystery_ready.append(d.duplicate())

func _on_completed(d: Dictionary) -> void:
	_mystery_completed.append(d.duplicate())

func _on_relic(d: Dictionary) -> void:
	_relic_events.append(d.duplicate())

func run(t: TestCtx) -> void:
	await t.step(1)
	Ev.on("word_learned", _on_word)
	Ev.on("mystery_ready", _on_ready)
	Ev.on("mystery_completed", _on_completed)
	Ev.on("relic_recovered", _on_relic)
	var prev_seed := Game.galaxy_seed
	Game.galaxy_seed = Galaxy.DEFAULT_SEED

	_test_words(t)
	_test_inscriptions_and_translation(t)
	_test_scan_hooks_and_relic(t)
	_test_mystery_and_epilogue(t)
	await _test_decipher_screen(t)
	_test_save_load(t)
	await _test_main_integration(t)

	Ev.off("word_learned", _on_word)
	Ev.off("mystery_ready", _on_ready)
	Ev.off("mystery_completed", _on_completed)
	Ev.off("relic_recovered", _on_relic)
	Game.galaxy_seed = prev_seed
	t.release_all()
	if t.tree.paused:
		t.tree.paused = false
	await t.step(2)

func _test_words(t: TestCtx) -> void:
	var lang := LanguageManager.new(false)
	var ids := lang.species_ids()
	t.eq(ids.size(), 4, "four language species in data/species.json")
	t.ok(ids.has("meridian") and ids.has("vael") and ids.has("korrun") and ids.has("lanternkeepers"), "Meridian, Vael, Korrun and Lanternkeepers have word tables")
	t.ok(lang.language_name("lanternkeepers") == "Loomtongue", "Lanternkeepers language is Loomtongue")
	t.gt(float(lang.total_count("lanternkeepers")), 20.0, "Loomtongue has a rich vocabulary")
	t.eq(lang.learned_count("lanternkeepers"), 0, "no words learned initially")
	var words := lang.words_for("lanternkeepers")
	t.eq(words.size(), lang.total_count("lanternkeepers"), "words_for returns every vocabulary row")
	var all_unread := true
	for w_v: Variant in words:
		if bool((w_v as Dictionary).get("learned", true)):
			all_unread = false
	t.ok(all_unread, "every word starts unlearned")
	_word_events.clear()
	var lr := lang.learn_word("lanternkeepers", "loama")
	t.eq(bool(lr.get("ok", false)), true, "learn_word accepts the native word form")
	t.eq(str(lr.get("english", "")), "loom", "native loama resolves to english loom")
	t.eq(str(lr.get("word", "")), "loama", "word record keeps native spelling")
	t.ok(lang.is_learned("lanternkeepers", "loom"), "is_learned works by english concept")
	t.ok(lang.is_learned("lanternkeepers", "loama"), "is_learned works by native word")
	t.eq(lang.learned_count("lanternkeepers"), 1, "learned count increments")
	t.eq(_word_events.size(), 1, "learn_word emits Ev word_learned")
	if _word_events.size() == 1:
		var ev: Dictionary = _word_events[0]
		t.eq(str(ev.get("species", "")), "lanternkeepers", "word_learned species")
		t.eq(str(ev.get("english", "")), "loom", "word_learned english")
		t.eq(str(ev.get("word", "")), "loama", "word_learned native word")
	var dup := lang.learn_word("lanternkeepers", "loom")
	t.eq(bool(dup.get("ok", true)), false, "learning an already-known word returns ok false")
	t.eq(bool(dup.get("already", false)), true, "duplicate learn reports already true")
	t.eq(lang.learned_count("lanternkeepers"), 1, "duplicate leaves learned count unchanged")
	t.eq(_word_events.size(), 1, "duplicate does not emit word_learned again")
	var bad := lang.learn_word("lanternkeepers", "not_a_word")
	t.eq(bool(bad.get("ok", true)), false, "unknown words are rejected")
	t.eq(bool(lang.learn_word("nope", "loom").get("ok", true)), false, "unknown species rejected")
	# Other species are independent.
	t.eq(lang.learned_count("vael"), 0, "learning Loomtongue does not teach Vael-song")
	var lv := lang.learn_word("vael", "aevo")
	t.eq(bool(lv.get("ok", false)), true, "Vael word learning works")
	t.eq(str(lv.get("english", "")), "hello", "Vael aevo = hello")
	t.eq(lang.learned_count("vael"), 1, "Vael learned count is 1")
	lang.dispose()

func _test_inscriptions_and_translation(t: TestCtx) -> void:
	var lang := LanguageManager.new(false)
	# Translation progression on a fixed known inscription.
	var ins := {"id": "test_ins", "species": "lanternkeepers", "english": "MANY LIGHTS, ONE LOOM, NO STAR ALONE", "planet": "Test II"}
	var before := lang.translation_for(ins)
	t.gt(float(before.get("total_count", 0)), 1.0, "inscription has multiple lexicon concepts")
	t.eq(int(before.get("known_count", -1)), 0, "no concepts known initially")
	t.lt(float(before.get("percent", 100)), 100.0, "untranslated inscription is below 100%")
	t.ok(str(before.get("translation_text", "")).find("[.....]") >= 0, "unknown concepts are redacted in the translation")
	t.ok(str(before.get("source_text", "")).find("[?]") >= 0, "unknown glyphs are masked in the Loomtongue source")
	var concepts: Array = before.get("concepts", [])
	var concept_names: Array[String] = []
	for c_v: Variant in concepts:
		concept_names.append(str((c_v as Dictionary).get("concept", "")))
	t.ok(concept_names.has("loom"), "inscription concepts include loom")
	# Learn one concept: translation reveals it step by step.
	lang.learn_word("lanternkeepers", "loom")
	var mid := lang.translation_for(ins)
	t.eq(int(mid.get("known_count", -1)), 1, "learning loom reveals one concept")
	t.gt(float(mid.get("percent", 0)), float(before.get("percent", 0)), "translation percentage grows with vocabulary")
	t.ok(str(mid.get("translation_text", "")).find("LOOM") >= 0, "learned concept appears in the reading")
	var after := mid
	for cname: String in concept_names:
		lang.learn_word("lanternkeepers", cname)
	after = lang.translation_for(ins)
	t.eq(int(after.get("known_count", -1)), int(after.get("total_count", 0)), "learning every concept reveals the whole inscription")
	t.eq(int(after.get("percent", 0)), 100, "fully learned inscription reads 100%")
	t.ok(str(after.get("translation_text", "")).find("[.....]") < 0, "no redactions remain in the reading")
	t.ok(str(after.get("source_text", "")).find("[?]") < 0, "no masked glyphs remain in the source")
	# study_ruin records an inscription, teaches LOAMA first and up to 2 words per study.
	var r1 := lang.study_ruin("ruin:alpha", "Verdant II", 3)
	var rec: Dictionary = r1.get("inscription", {}) as Dictionary
	t.eq(str(rec.get("planet", "")), "Verdant II", "inscription remembers the planet")
	t.eq(int(rec.get("system_id", -1)), 3, "inscription remembers the system")
	t.ok(str(rec.get("english", "")) != "", "inscription has an English text")
	var learned_v: Variant = r1.get("learned", [])
	t.gt(float((learned_v as Array).size()), 0.0, "studying a ruin teaches words")
	var got_loom := false
	for l_v: Variant in (learned_v as Array):
		if str((l_v as Dictionary).get("english", "")) == "loom" and not bool((l_v as Dictionary).get("already", true)):
			got_loom = true
	t.ok(lang.is_learned("lanternkeepers", "loom"), "first ruin study teaches loom (LOAMA)")
	var learned_before := lang.learned_count("lanternkeepers")
	var r2 := lang.study_ruin("ruin:alpha", "Verdant II", 3)
	t.eq(lang.all_inscriptions().size(), 2, "re-studying the same ruin records another edition")
	t.eq(lang.inscriptions_for_species("lanternkeepers").size(), 2, "inscriptions_for_species lists Loomtongue records")
	t.gt(float(lang.learned_count("lanternkeepers")), float(learned_before), "re-studying teaches at least one more word")
	# Keep studying until all words are learned; then no more words but study still works.
	for i in 80:
		if lang.learned_count("lanternkeepers") >= lang.total_count("lanternkeepers"):
			break
		lang.study_ruin("ruin:alpha", "Verdant II", 3)
	t.eq(lang.learned_count("lanternkeepers"), lang.total_count("lanternkeepers"), "repeated ruin study can complete the Loomtongue vocabulary")
	var all_known := true
	for w_v: Variant in lang.words_for("lanternkeepers"):
		if not bool((w_v as Dictionary).get("learned", false)):
			all_known = false
	t.ok(all_known, "every word marked learned once full vocabulary reached")
	lang.dispose()

func _test_scan_hooks_and_relic(t: TestCtx) -> void:
	var disc := Discoveries.new(false)
	var inv := Inventory.new(false)
	var lang := LanguageManager.new(false)
	lang.discoveries = disc
	lang.inventory = inv
	disc.set_credits_provider(Callable(inv, "on_credit_reward"))
	# Scanning a ruin POI (the real Scanner path) records an inscription + learns Loomtongue words.
	var scan_res := disc.register_scan({
		"id": "poi:0:2:ruins_0", "kind": "poi", "base_name": "Sunken Archive",
		"system_id": 0, "body_id": "planet:0:1",
		"meta": {"poi_kind": "ruins", "glyph": true, "planet": "Home II", "biome": "verdant"},
	})
	t.eq(bool(scan_res.get("new", false)), true, "ruin discovery registered")
	t.eq(lang.all_inscriptions().size(), 1, "ruin discovery records an inscription")
	t.gt(float(lang.learned_count("lanternkeepers")), 0.0, "ruin discovery teaches Loomtongue")
	# Duplicate registration (new=false) does nothing; a re-scan event (new=false) teaches more.
	disc.register_scan({"id": "poi:0:2:ruins_0", "kind": "poi", "base_name": "Sunken Archive"})
	t.eq(lang.all_inscriptions().size(), 1, "known ruin does not record a duplicate inscription")
	var before_rescan := lang.learned_count("lanternkeepers")
	Ev.emit("scan_completed", {"id": "poi:0:2:ruins_0", "new": false})
	t.eq(lang.all_inscriptions().size(), 2, "rescanning a known ruin records a new edition")
	t.gt(float(lang.learned_count("lanternkeepers")), float(before_rescan), "rescanning a ruin teaches another word")
	# Glyph stone POI discovery without poi_kind but glyph flag.
	disc.register_scan({"id": "poi:0:2:glyph", "kind": "poi", "base_name": "Lantern Glyph", "meta": {"glyph": true, "planet": "Home II", "system_id": 0}})
	t.eq(lang.all_inscriptions().size(), 3, "glyph stone discovery records an inscription")
	# A non-ruin POI does not teach.
	var learned_now := lang.learned_count("lanternkeepers")
	disc.register_scan({"id": "poi:0:2:monolith_1", "kind": "poi", "base_name": "Humming Monolith", "meta": {"poi_kind": "monolith", "planet": "Home II"}})
	t.eq(lang.all_inscriptions().size(), 3, "non-ruin POI records no Loomtongue inscription")
	# Scan a cradle anomaly -> relic_shard into Inventory exactly once.
	_relic_events.clear()
	disc.register_scan({
		"id": "anomaly:0:999", "kind": "anomaly", "base_name": "The Sleeping Cradle",
		"system_id": 0, "meta": {"anomaly_kind": "cradle", "body": "anomaly"},
	})
	t.eq(inv.count("relic_shard"), 1, "scanning a Lanternkeeper cradle adds relic_shard to Inventory")
	t.eq(_relic_events.size(), 1, "relic_recovered event emitted")
	disc.register_scan({"id": "anomaly:0:999", "kind": "anomaly", "base_name": "The Sleeping Cradle"})
	t.eq(inv.count("relic_shard"), 1, "known cradle does not pay relic twice")
	Ev.emit("scan_completed", {"id": "anomaly:0:999", "new": false})
	t.eq(inv.count("relic_shard"), 1, "rescanning cradle does not duplicate the relic reward")
	# A non-cradle anomaly does not reward a relic.
	disc.register_scan({"id": "anomaly:0:998", "kind": "anomaly", "base_name": "The Weeping Lens", "meta": {"anomaly_kind": "lens"}})
	t.eq(inv.count("relic_shard"), 1, "lens anomaly gives no relic shard")
	# Surface study notifies the story trail when requested (one step per notify as designed).
	var lang2 := LanguageManager.new(false)
	var disc2 := Discoveries.new(false)
	lang2.discoveries = disc2
	disc2.story_step = 2   # step 3 is "ruin" (poi_scanned)
	var st_res := lang2.study_ruin("surface:ruin:0", "Home III", 0, "surface", true)
	t.gt(float((st_res.get("learned", []) as Array).size()), 0.0, "surface ruin study teaches words")
	t.eq(disc2.story_step, 3, "surface ruin study advances the active poi_scanned ruin story step")
	disc2.story_step = 4   # step 5 is "word" (word_learned)
	var st_res2 := lang2.study_ruin("surface:ruin:1", "Home III", 0, "surface", true)
	t.gt(float((st_res2.get("learned", []) as Array).size()), 0.0, "second surface ruin study teaches more words")
	t.eq(disc2.story_step, 5, "surface ruin study advances the active word_learned story step")
	lang2.dispose()
	disc2.signals.reload()
	lang.dispose()
	disc.signals.reload()

func _test_mystery_and_epilogue(t: TestCtx) -> void:
	var disc := Discoveries.new(false)
	var lang := LanguageManager.new(false)
	lang.discoveries = disc
	_mystery_ready.clear()
	_mystery_completed.clear()
	# Choice before completion is refused.
	t.eq(lang.choose_mystery("rekindle"), false, "cannot choose ending before the mystery is complete")
	t.eq(lang.mystery_complete, false, "mystery starts incomplete")
	# Advance story to the final step then complete it via the real finale trigger.
	disc.story_step = disc.signals.total() - 1
	var completed := disc.notify("finale", {})
	t.eq(completed, true, "finale step completes through Discoveries.notify")
	t.eq(lang.mystery_complete, true, "LanguageManager marks the mystery complete on the final story event")
	t.eq(_mystery_ready.size(), 1, "mystery_ready event emitted")
	if _mystery_ready.size() == 1:
		var rd: Dictionary = _mystery_ready[0]
		t.gt(float(rd.get("total", 0)), 6.0, "mystery_ready carries total steps")
		t.eq(str(rd.get("choice", "x")), "", "mystery choice starts undecided")
	var prog := lang.mystery_progress()
	t.eq(bool(prog.get("is_complete", false)), true, "mystery_progress reports complete")
	t.eq(int(prog.get("completed", 0)), int(prog.get("total", 0)), "mystery progress completed == total")
	# Epilogue screen with choices.
	var ep := EpilogueScreen.new()
	ep.setup({"language": lang})
	t.tree.root.add_child(ep)
	await t.tree.process_frame
	t.ok(ep._choice_row.visible, "epilogue shows the two ending choices")
	t.eq(ep._rekindle_btn.text.find("Rekindle") >= 0, true, "Rekindle choice button present")
	t.eq(ep._quiet_btn.text.find("Quiet") >= 0, true, "Quiet choice button present")
	t.ok(not lang.choose_mystery("dance"), "invalid ending choice refused")
	_mystery_completed.clear()
	var chose := ep.choose("quiet")
	t.eq(chose, true, "epilogue choice accepted")
	t.eq(lang.mystery_choice, "quiet", "choice stored on the language manager")
	t.eq(_mystery_completed.size(), 1, "mystery_completed event emitted")
	if _mystery_completed.size() == 1:
		var cd: Dictionary = _mystery_completed[0]
		t.eq(str(cd.get("choice", "")), "quiet", "mystery_completed carries the choice")
		t.eq(bool(cd.get("free_play", false)), true, "mystery_completed confirms free play continues")
	t.eq(lang.choose_mystery("rekindle"), false, "ending choice cannot be changed once made")
	ep.refresh()
	t.ok(not ep._choice_row.visible, "choice buttons hide after choosing")
	t.ok(ep._continue_btn.visible, "Continue in Free Play button appears after choosing")
	t.ok(ep._body_lbl.text.find("sleep") >= 0, "epilogue text reflects the quiet ending")
	var closed_n := [0]
	ep.closed.connect(func(_d: Dictionary) -> void: closed_n[0] = int(closed_n[0]) + 1)
	ep._on_continue()
	await t.tree.process_frame
	t.eq(closed_n[0], 1, "continue closes the epilogue")
	if is_instance_valid(ep):
		ep.queue_free()
	await t.tree.process_frame
	# Epilogue text helper for both endings; free play is never blocked.
	t.ok(lang.epilogue_text("rekindle").find("Loom") >= 0, "rekindle epilogue text exists")
	t.ok(lang.epilogue_text("quiet").find("Quiet") >= 0 or lang.epilogue_text("quiet").find("quiet") >= 0, "quiet epilogue text exists")
	lang.dispose()
	disc.signals.reload()

func _test_decipher_screen(t: TestCtx) -> void:
	var disc := Discoveries.new(false)
	var lang := LanguageManager.new(false)
	lang.discoveries = disc
	lang.inventory = Inventory.new(false)
	disc.register_scan({"id": "poi:0:5:ruins_0", "kind": "poi", "base_name": "Faded Hall", "system_id": 0, "meta": {"poi_kind": "ruins", "glyph": true, "planet": "Home III"}})
	lang.learn_word("vael", "aevo")
	var s := DecipherScreen.new()
	s.setup({"language": lang, "discoveries": disc})
	t.tree.root.add_child(s)
	await t.tree.process_frame
	t.eq(s.pause_world, true, "decipher screen pauses the world")
	var rows := s.visible_words()
	t.eq(rows.size(), lang.total_count("lanternkeepers"), "decipher lists all Loomtongue words")
	var learned_rows := 0
	for r_v: Variant in rows:
		if bool((r_v as Dictionary).get("learned", false)):
			learned_rows += 1
	t.eq(learned_rows, lang.learned_count("lanternkeepers"), "decipher shows learned flags for Loomtongue")
	s.set_species("vael")
	var vrows := s.visible_words()
	var vaevo := false
	for r2_v: Variant in vrows:
		var r2: Dictionary = r2_v as Dictionary
		if str(r2.get("english", "")) == "hello" and bool(r2.get("learned", false)) and str(r2.get("word", "")) == "aevo":
			vaevo = true
	t.ok(vaevo, "Vael tab shows learned aēvo = hello")
	s.set_tab("inscriptions")
	var ir := s.visible_inscriptions()
	t.eq(ir.size(), 1, "inscriptions tab lists scanned ruin inscriptions")
	if not ir.is_empty():
		var ins_id := str((ir[0] as Dictionary).get("id", ""))
		var tr := s.selected_translation(ins_id)
		t.ok(str(tr.get("source_text", "")).length() > 0, "translation has a glyph source")
		t.ok(str(tr.get("translation_text", "")).length() > 0, "translation has a reading")
		t.gt(float(tr.get("total_count", 0)), 0.0, "translation tracks concepts")
	# Save/load language state through JSON.
	var data := lang.save_data()
	t.eq(Save.check(data), "", "language save_data is JSON-safe")
	var lang2 := LanguageManager.new(false)
	lang2.load_data(JSON.parse_string(JSON.stringify(data)) as Dictionary)
	t.eq(lang2.learned_count("lanternkeepers"), lang.learned_count("lanternkeepers"), "learned words round-trip")
	t.eq(lang2.is_learned("vael", "hello"), true, "Vael word round-trips")
	t.eq(lang2.all_inscriptions().size(), 1, "inscriptions round-trip")
	lang2.load_data({})
	t.eq(lang2.all_inscriptions().size(), 0, "empty language load clears state")
	lang2.dispose()
	var cn := [0]
	s.closed.connect(func(_d: Dictionary) -> void: cn[0] = int(cn[0]) + 1)
	s._close()
	await t.tree.process_frame
	t.eq(cn[0], 1, "decipher screen closes with signal")
	if is_instance_valid(s):
		s.queue_free()
	await t.tree.process_frame
	lang.dispose()
	disc.signals.reload()

func _test_save_load(t: TestCtx) -> void:
	var disc := Discoveries.new(false)
	disc.story_step = disc.signals.total()
	var lang := LanguageManager.new(false)
	lang.discoveries = disc
	lang.learn_word("lanternkeepers", "loom")
	lang.learn_word("korrun", "karr")
	lang.study_ruin("ruin:save", "Kessa I", 4)
	lang.mystery_complete = true
	lang.mystery_choice = "rekindle"
	var data := lang.save_data()
	t.eq(Save.check(data), "", "language save is JSON-safe")
	var parsed: Variant = JSON.parse_string(JSON.stringify(data))
	var lang2 := LanguageManager.new(false)
	var disc2 := Discoveries.new(false)
	disc2.story_step = disc2.signals.total()
	lang2.discoveries = disc2
	lang2.load_data(parsed as Dictionary)
	t.eq(lang2.is_learned("lanternkeepers", "loom"), true, "loom learned restored")
	t.eq(lang2.is_learned("korrun", "hello"), true, "Korrun word restored")
	t.eq(lang2.all_inscriptions().size(), lang.all_inscriptions().size(), "inscriptions restored")
	t.eq(lang2.mystery_complete, true, "mystery completion restored")
	t.eq(lang2.mystery_choice, "rekindle", "mystery choice restored")
	lang2.load_data({"learned": {"lanternkeepers": {"bogus": true}}, "inscriptions": "bad", "mystery_choice": "nope"})
	t.eq(lang2.learned_count("lanternkeepers"), 0, "invalid learned words dropped")
	t.eq(lang2.mystery_choice, "", "invalid choice dropped")
	t.eq(lang2.all_inscriptions().size(), 0, "bad inscriptions tolerated")
	lang2.dispose()
	disc2.signals.reload()
	lang.dispose()
	disc.signals.reload()

func _test_main_integration(t: TestCtx) -> void:
	print("   -- language/mystery main integration --")
	_main = (load(MAIN_SCENE) as PackedScene).instantiate()
	_main.set("forced_mode", "galaxy")
	t.tree.root.add_child(_main)
	await t.step(6)
	t.ok(Game.main == _main, "galaxy main boots")
	var disc := _main.get("discoveries") as Discoveries
	var lang := _main.get("language") as LanguageManager
	var inv := _main.get("inventory") as Inventory
	var rep := _main.get("reputation") as ReputationManager
	if disc == null or lang == null or inv == null or rep == null:
		t.ok(false, "main creates language/discoveries/inventory/reputation")
		await _cleanup_main(t)
		return
	t.ok(lang.discoveries == disc and lang.inventory == inv, "main wires LanguageManager to discoveries and inventory")
	t.ok(Game.get_meta("language", null) == lang, "language manager exposed through Game metadata")
	inv.bank.clear()
	inv.credits = 0
	rep.reset()
	var words_before := lang.learned_count("lanternkeepers")
	var rep_before := rep.rep("lanternkeepers")
	disc.register_scan({
		"id": "poi:0:77:ruins_0", "kind": "poi", "base_name": "Moss-grown Archive",
		"system_id": 0, "meta": {"poi_kind": "ruins", "glyph": true, "planet": "Home II", "biome": "verdant"},
	})
	t.eq(lang.learned_count("lanternkeepers") > words_before, true, "scanning a ruin in main teaches Loomtongue words")
	t.gt(float(rep.rep("lanternkeepers")), float(rep_before), "scanning/learning ruins raises Lanternkeeper standing")
	t.eq(lang.all_inscriptions().size(), 1, "main language manager records the ruin inscription")
	disc.register_scan({
		"id": "anomaly:0:77", "kind": "anomaly", "base_name": "Golden Cradle",
		"system_id": 0, "meta": {"anomaly_kind": "cradle", "body": "anomaly"},
	})
	t.eq(inv.count("relic_shard"), 1, "scanning a cradle in main pays a relic_shard into Inventory")
	t.ok(lang.inscriptions_for_species("lanternkeepers").size() >= 1, "Loomtongue inscriptions present")
	# Decipher screen opens through main with K/screen manager.
	var ui := Game.ui as ScreenManager
	var dec := _main.call("open_decipher", {}) as DecipherScreen
	await t.step(1)
	t.ok(dec != null and ui != null and ui.is_open("decipher"), "main opens the decipher screen")
	if dec != null:
		t.gt(dec.visible_words().size(), 0.0, "decipher screen populated in main")
		ui.close(dec)
		await t.step(2)
	# Player surface/ruin study callback: records an inscription and opens the decipher panel.
	var ins_before_player := lang.all_inscriptions().size()
	var player_r := Game.player as Player
	var studied_ok := player_r != null and player_r._study_ruin_site({"source_id": "surface:0:test_ruin", "planet": "Home II", "system_id": 0})
	t.ok(studied_ok, "Player surface ruin study opens the decipher screen")
	t.gt(float(lang.all_inscriptions().size()), float(ins_before_player), "Player surface ruin study records a new inscription")
	if ui != null and ui.is_open("decipher"):
		ui.close(ui.top())
		await t.step(2)
	# Finale completion opens the epilogue screen and lets the player choose an ending; free play continues.
	disc.story_step = disc.signals.total() - 1
	disc.notify("finale", {})
	t.eq(lang.mystery_complete, true, "main mystery completes on finale")
	await t.step(3)
	t.ok(ui != null and ui.is_open("epilogue"), "epilogue screen opens automatically on finale completion")
	var ep := ui.top() as EpilogueScreen if (ui != null and ui.top() is EpilogueScreen) else null
	if ep != null:
		t.eq(ep.choose("rekindle"), true, "choosing rekindle in the main epilogue works")
		t.eq(lang.mystery_choice, "rekindle", "main language manager records choice")
		ui.close(ep)
		await t.step(2)
		t.ok(not ui.is_open("epilogue"), "epilogue closes back into free play")
	var player := Game.player as Player
	t.ok(player != null and player.state == Player.State.PILOT, "free play continues after the ending")
	t.eq(t.tree.paused, false, "world unpaused after closing epilogue")
	await _cleanup_main(t)

func _cleanup_main(t: TestCtx) -> void:
	t.release_all()
	if t.tree.paused:
		t.tree.paused = false
	if Game.ui != null and is_instance_valid(Game.ui) and Game.ui is ScreenManager:
		(Game.ui as ScreenManager).close_all()
	if _main != null and is_instance_valid(_main):
		_main.queue_free()
	_main = null
	await t.step(4)
