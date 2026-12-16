extends RefCounted
## Discovery system tests: data tables (species/story/lore), deterministic describer for 300
## synthetic discoveries, first-scan rewards for every kind (paid exactly once), credits_provider
## hook, rename rules, search, JSON-safe save/load round trip, the 7-step signal trail walked from
## start to finale (deterministic from the galaxy seed, target always exists and is never the
## current system), and a scanner integration pass in the real galaxy main (headless).

const MAIN_SCENE := "res://src/main.tscn"
const SAVE_SLOT := "discovery_suite_test"
const KINDS: Array[String] = ["planet", "moon", "star", "station", "wreck", "anomaly", "ship", "asteroid", "flora", "creature", "mineral", "poi"]

var _credits_events: Array = []
var _discovery_events: Array = []
var _story_events: Array = []
var _scan_events: Array = []
var _scan_cancelled: Array = []
var _toasts: Array = []
var _main: Node = null

func _on_credits(d: Dictionary) -> void:
	_credits_events.append(d.duplicate())

func _on_discovery(d: Dictionary) -> void:
	_discovery_events.append(d.duplicate())

func _on_story(d: Dictionary) -> void:
	_story_events.append(d.duplicate())

func _on_scan(d: Dictionary) -> void:
	_scan_events.append(d.duplicate())

func _on_scan_cancelled(d: Dictionary) -> void:
	_scan_cancelled.append(d.duplicate())

func _on_toast(d: Dictionary) -> void:
	_toasts.append(d.duplicate())

func run(t: TestCtx) -> void:
	Ev.on("credits", _on_credits)
	Ev.on("discovery", _on_discovery)
	Ev.on("story", _on_story)
	Ev.on("toast", _on_toast)
	Ev.on("scan_started", _on_scan)
	Ev.on("scan_completed", _on_scan)
	Ev.on("scan_cancelled", _on_scan_cancelled)
	_test_data_tables(t)
	_test_describer(t)
	_test_register_and_rewards(t)
	_test_credits_provider(t)
	_test_rename(t)
	_test_search(t)
	_test_save_load(t)
	_test_signals(t)
	await _test_scanner_in_main(t)
	Ev.off("credits", _on_credits)
	Ev.off("discovery", _on_discovery)
	Ev.off("story", _on_story)
	Ev.off("toast", _on_toast)
	Ev.off("scan_started", _on_scan)
	Ev.off("scan_completed", _on_scan)
	Ev.off("scan_cancelled", _on_scan_cancelled)
	Sfx.stop_all()
	await t.step(2)

# --- data tables ------------------------------------------------------------------------------

func _test_data_tables(t: TestCtx) -> void:
	print("   -- data tables --")
	# lore.json
	var lore_v: Variant = DB.table("lore")
	t.ok(lore_v is Dictionary and not (lore_v as Dictionary).is_empty(), "data/lore.json loaded")
	var lore: Dictionary = lore_v if lore_v is Dictionary else {}
	var kinds: Dictionary = lore.get("kinds", {}) if lore.get("kinds", {}) is Dictionary else {}
	for k: String in KINDS:
		t.ok(kinds.has(k), "lore has templates for kind '%s'" % k)
		var kd: Dictionary = kinds.get(k, {}) if kinds.get(k, {}) is Dictionary else {}
		t.ok((kd.get("openers", []) as Array).size() >= 3, "lore kind '%s' has 3+ opener templates" % k)
		t.ok((kd.get("fragments", []) as Array).size() >= 3, "lore kind '%s' has 3+ fragments" % k)
	# species.json
	var sp_v: Variant = DB.table("species")
	t.ok(sp_v is Dictionary, "data/species.json loaded")
	var sp_tab: Dictionary = sp_v if sp_v is Dictionary else {}
	t.ok(sp_tab.size() >= 4, "species.json has 4+ species (%d)" % sp_tab.size())
	for sid: String in ["meridian", "vael", "korrun", "lanternkeepers"]:
		t.ok(sp_tab.has(sid), "species '%s' present" % sid)
	var required_words: Array[String] = ["hello", "goodbye", "yes", "no", "please", "thank you", "thanks", "trade", "friend", "help", "danger", "star", "light", "dark", "quiet", "loom", "home", "ship", "wait", "follow", "we remember", "the thread holds", "many lights", "do not wake", "not yet"]
	var all_words_by_lang: Dictionary = {}
	var all_good := true
	for sid2_v: Variant in sp_tab:
		var sid2 := str(sid2_v)
		var rec: Dictionary = sp_tab[sid2_v] if sp_tab[sid2_v] is Dictionary else {}
		for f: String in ["id", "name", "adjective", "colors", "biome_affinity", "traits", "greetings", "language", "words"]:
			if not rec.has(f):
				all_good = false
				print("   species %s missing field %s" % [sid2, f])
		if str(rec.get("id", "")) != sid2:
			all_good = false
		var traits: Array = rec.get("traits", []) if rec.get("traits", []) is Array else []
		if traits.size() < 3 or traits.size() > 5:
			all_good = false
		var cols: Array = rec.get("colors", []) if rec.get("colors", []) is Array else []
		if cols.size() < 3:
			all_good = false
		var greetings: Array = rec.get("greetings", []) if rec.get("greetings", []) is Array else []
		if greetings.size() < 3:
			all_good = false
		var lang: Dictionary = rec.get("language", {}) if rec.get("language", {}) is Dictionary else {}
		if str(lang.get("id", "")) == "" or str(lang.get("name", "")) == "":
			all_good = false
		var words: Array = rec.get("words", []) if rec.get("words", []) is Array else []
		if words.size() < 24:
			all_good = false
			print("   species %s has only %d words" % [sid2, words.size()])
		var seen: Dictionary = {}
		var english_seen: Dictionary = {}
		for wv: Variant in words:
			if not (wv is Dictionary):
				all_good = false
				continue
			var wd: Dictionary = wv
			var eng := str(wd.get("english", ""))
			var word := str(wd.get("word", ""))
			if eng == "" or word == "" or not wd.has("note"):
				all_good = false
			if seen.has(word.to_lower()):
				all_good = false
				print("   duplicate word %s in %s" % [word, sid2])
			seen[word.to_lower()] = true
			english_seen[eng.to_lower()] = true
		for rw: String in required_words:
			if not english_seen.has(rw):
				all_good = false
				print("   species %s missing concept '%s'" % [sid2, rw])
		all_words_by_lang[sid2] = seen
	t.ok(all_good, "species.json: every species has all fields, 24+ words, required concepts, unique words")
	# Words must be unique per language (across languages may repeat by chance; check across shared languages).
	var lang_ids: Dictionary = {}
	for sid3_v: Variant in sp_tab:
		var rec3: Dictionary = sp_tab[sid3_v]
		var lid := str((rec3.get("language", {}) as Dictionary).get("id", ""))
		t.ok(lid != "", "species %s has a language id" % str(sid3_v))
		lang_ids[lid] = true
	t.ok(lang_ids.size() == sp_tab.size(), "each species has its own language id")
	# story.json
	var st_v: Variant = DB.table("story")
	t.ok(st_v is Dictionary, "data/story.json loaded")
	var st: Dictionary = st_v if st_v is Dictionary else {}
	var steps_v: Variant = st.get("steps", [])
	t.ok(steps_v is Array, "story.json has steps array")
	var steps: Array = steps_v if steps_v is Array else []
	t.eq(steps.size(), 7, "story.json has 7 steps")
	var order_ok := true
	var steps_ok := true
	var expected_ids: Array[String] = ["lens", "quiet_pocket", "ruin", "relic", "word", "lighthouse", "finale"]
	var expected_events: Array[String] = ["anomaly_scanned", "system_entered", "poi_scanned", "relic_found", "word_learned", "system_entered", "finale"]
	for i in steps.size():
		var sv: Variant = steps[i]
		if not (sv is Dictionary):
			steps_ok = false
			continue
		var step: Dictionary = sv
		for f2: String in ["id", "title", "objective", "hint", "hint_text", "clue", "reward_credits", "unlock_blueprint", "trigger"]:
			if not step.has(f2):
				steps_ok = false
				print("   story step %d missing %s" % [i, f2])
		if str(step.get("id", "")) != expected_ids[i]:
			order_ok = false
		var trig: Dictionary = step.get("trigger", {}) if step.get("trigger", {}) is Dictionary else {}
		if str(trig.get("event", "")) != expected_events[i]:
			order_ok = false
		var rc := int(step.get("reward_credits", 0))
		if rc < 300 or rc > 2500:
			steps_ok = false
		if not (step.get("hint", null) is Dictionary):
			steps_ok = false
		if not (step.get("unlock_blueprint", null) is Array):
			steps_ok = false
		if str(step.get("title", "")) == "" or str(step.get("objective", "")) == "" or str(step.get("clue", "")).length() < 30:
			steps_ok = false
		if str(step.get("hint_text", "")) == "":
			steps_ok = false
	t.ok(steps_ok, "every story step has all fields with sensible values")
	t.ok(order_ok, "story steps are in the required order (lens .. finale)")

# --- describer --------------------------------------------------------------------------------

func _test_describer(t: TestCtx) -> void:
	print("   -- describer --")
	var all_nonempty := true
	var all_deterministic := true
	var all_fact_counts := true
	var no_placeholders := true
	var samples_by_kind: Dictionary = {}
	var reward_meta: Dictionary = {
		"planet": {"biome": "verdant", "planet": "Thal II", "gravity": 1.0, "weather": ["acid rain"], "resources": ["Ferrite Ore", "Copper Ore"], "life": true, "atmosphere": "thin, breathable"},
		"moon": {"biome": "frozen", "planet": "Thal II", "gravity": 0.4, "weather": ["blizzard"], "life": false},
		"star": {"star_type": "G", "temperature": 5800},
		"station": {"faction_name": "Meridian Compact", "services": ["market", "missions"], "economy_name": "Core World"},
		"wreck": {"class": "Derelict Halo", "hull_pct": 42, "cargo_hint": "sealed fuel cells", "tier": 2},
		"anomaly": {"anomaly_kind": "lens", "radius": 1400.0},
		"ship": {"class": "Pirate Raider", "faction_name": "Rust Choir", "threat": "high - armed and hostile", "hull_pct": 88},
		"asteroid": {"field_radius": 1500.0, "ore_hints": ["Iron", "Crystal"]},
		"flora": {"biome": "verdant", "planet": "Thal II"},
		"creature": {"biome": "verdant", "planet": "Thal II", "temperament": "skittish", "size_cm": 140},
		"mineral": {"ore_name": "Ferrite Ore", "hardness": 3, "planet": "Thal II", "biome": "verdant"},
		"poi": {"poi_kind": "ruins", "planet": "Thal II", "biome": "verdant"},
	}
	for i in 300:
		var kind: String = KINDS[i % KINDS.size()]
		var id := "%s:syn:%d" % [kind, i]
		var base := "Synthetic %s %d" % [kind.capitalize(), i]
		var meta: Dictionary = reward_meta.get(kind, {})
		var d1 := Descriptions.describe(kind, id, base, meta)
		var d2 := Descriptions.describe(kind, id, base, meta)
		if d1.strip_edges() == "" or d1.length() < 20:
			all_nonempty = false
		if d1 != d2:
			all_deterministic = false
		if d1.find("{") >= 0 or d1.find("}") >= 0:
			no_placeholders = false
		var f1 := Descriptions.facts(kind, id, meta)
		var f2 := Descriptions.facts(kind, id, meta)
		if f1.size() < 2 or f1.size() > 4 or f1 != f2:
			all_fact_counts = false
		for line: String in f1:
			if line.strip_edges() == "" or line.find("{") >= 0:
				no_placeholders = false
		if i < KINDS.size():
			samples_by_kind[kind] = [d1, f1]
	t.ok(all_nonempty, "300 synthetic descriptions are non-empty and deterministic")
	t.ok(all_deterministic, "describer returns identical text on repeat calls")
	t.ok(all_fact_counts, "300 synthetic fact lists have 2-4 deterministic non-empty lines")
	t.ok(no_placeholders, "no unfilled {placeholders} in descriptions or facts")
	# Different kinds never produce identical descriptions for the same id/base/meta.
	var seen_desc: Dictionary = {}
	var distinct_ok := true
	var empty_meta: Dictionary = {}
	for kind2: String in KINDS:
		var dd := Descriptions.describe(kind2, "shared:0", "Test Object", empty_meta)
		if dd.strip_edges() == "":
			distinct_ok = false
		if seen_desc.has(dd):
			distinct_ok = false
			print("   kinds %s and %s share a description" % [str(seen_desc[dd]), kind2])
		seen_desc[dd] = kind2
		# Even with no meta at all the describer must produce usable text and facts.
		var ff := Descriptions.facts(kind2, "shared:0", empty_meta)
		if ff.size() < 2 or ff.size() > 4:
			distinct_ok = false
	t.ok(distinct_ok, "no two kinds share a sentence template; empty meta still yields 2-4 facts")
	# Species names: consistent per planet+species, differ across planets.
	var sn1 := Descriptions.species_name(12345, "flora", "fern", "fallback")
	var sn2 := Descriptions.species_name(12345, "flora", "fern", "other")
	t.eq(sn1, sn2, "species name is consistent for the same planet seed + kind")
	t.ok(sn1.find(" ") > 0, "species name is a two-word binomen (%s)" % sn1)
	var diff := false
	for sd in range(1, 12):
		if Descriptions.species_name(12345 + sd * 97, "flora", "fern", "fallback") != sn1:
			diff = true
			break
	t.ok(diff, "species names vary across planets")
	t.ok(Descriptions.describe("planet", "planet:0:2", "Thal II", reward_meta["planet"]).length() > 30, "planet description is rich")
	var deep := Descriptions.deep_scan_star("Solace", "G")
	t.ok(deep.begins_with("Deep scan of Solace star: G-type yellow dwarf"), "deep scan star line format")

# --- register_scan / rewards ------------------------------------------------------------------

func _test_register_and_rewards(t: TestCtx) -> void:
	print("   -- register_scan rewards --")
	_credits_events.clear()
	_discovery_events.clear()
	_toasts.clear()
	var d := Discoveries.new(false)
	t.eq(d.count(), 0, "new Discoveries is empty")
	t.eq(d.credits, 0, "new Discoveries has 0 credits")
	t.eq(d.credits_earned, 0, "new Discoveries has 0 earned")
	var targets: Array[Dictionary] = [
		{"id": "creature:0:2:grazer", "kind": "creature", "base_name": "Vesper Grazer", "meta": {"temperament": "passive", "biome": "verdant", "planet": "Thal II"}, "reward": 350},
		{"id": "planet:0:2", "kind": "planet", "base_name": "Thal II", "meta": {"biome": "verdant"}, "reward": 0},
		{"id": "planet:0:3", "kind": "planet", "base_name": "Thal III", "meta": {"biome": "barren"}, "reward": 0},
		{"id": "flora:0:2:fern", "kind": "flora", "base_name": "Thal Thornlily", "meta": {"biome": "verdant", "planet": "Thal II"}, "reward": 90},
		{"id": "anomaly:0:0", "kind": "anomaly", "base_name": "The Weeping Lens", "meta": {"anomaly_kind": "lens"}, "reward": 800},
		{"id": "wreck:0:0", "kind": "wreck", "base_name": "Derelict Halo", "meta": {"class": "Derelict Halo", "tier": 2}, "reward": 200},
		{"id": "station:0:1", "kind": "station", "base_name": "Harbor Station", "meta": {"faction_name": "Meridian Compact", "services": ["market"]}, "reward": 60},
		{"id": "star:0", "kind": "star", "base_name": "Solace", "meta": {"star_type": "G"}, "reward": 40},
		{"id": "mineral:0:2:ore_ferrite", "kind": "mineral", "base_name": "Ferrite Vein", "meta": {"ore_name": "Ferrite Ore", "hardness": 3}, "reward": 30},
		{"id": "ship:raider:2", "kind": "ship", "base_name": "Rust Raider", "meta": {"class": "Raider", "faction_name": "Rust Choir"}, "reward": 50},
		{"id": "asteroid:0:0", "kind": "asteroid", "base_name": "Solace Belt I", "meta": {"ore_hints": ["Iron"]}, "reward": 80},
		{"id": "moon:0:1:0", "kind": "moon", "base_name": "Thal II a", "meta": {"biome": "barren"}, "reward": 0},
		{"id": "poi:0:2:ruins_0", "kind": "poi", "base_name": "Sunken Archive", "meta": {"poi_kind": "ruins"}, "reward": 120},
	]
	var expected_order: Array[int] = [350, 500, 150, 90, 800, 200, 60, 40, 30, 50, 80, 120, 120]
	var running := 0
	var all_new := true
	var all_paid := true
	var entries_ok := true
	var rewards_ok := true
	for i in targets.size():
		var tgt: Dictionary = targets[i].duplicate(true)
		tgt["where"] = "Solace"
		tgt["system_id"] = 0
		tgt["body_id"] = "planet:0:2"
		var res := d.register_scan(tgt)
		var exp_reward: int = expected_order[i]
		if not bool(res.get("new", false)):
			all_new = false
		if int(res.get("reward", 0)) != exp_reward:
			rewards_ok = false
			print("   kind %s reward %d want %d" % [str(tgt["kind"]), int(res.get("reward", 0)), exp_reward])
		running += exp_reward
		if d.credits != running:
			all_paid = false
		var e := d.entry(str(tgt["id"]))
		if e.is_empty():
			entries_ok = false
			continue
		# Required entry fields + generated desc/facts.
		for f: String in ["id", "kind", "base_name", "name", "named_by_player", "desc", "facts", "where", "system_id", "body_id", "first_seen_time", "scanned", "reward_paid", "meta"]:
			if not e.has(f):
				entries_ok = false
				print("   entry %s missing %s" % [str(tgt["id"]), f])
		if str(e.get("desc", "")).strip_edges() == "":
			entries_ok = false
		var facts: Array = e.get("facts", []) if e.get("facts", []) is Array else []
		if facts.size() < 2 or facts.size() > 4:
			entries_ok = false
		if str(e.get("name", "")) != str(tgt["base_name"]) or str(e.get("base_name", "")) != str(tgt["base_name"]):
			entries_ok = false
		if bool(e.get("named_by_player", false)) or not bool(e.get("scanned", true)):
			entries_ok = false
		if int(e.get("reward_paid", -1)) != exp_reward:
			entries_ok = false
		if str(e.get("where", "")) != "Solace" or int(e.get("system_id", -1)) != 0:
			entries_ok = false
		if not (e.get("first_seen_time", null) is float):
			entries_ok = false
		# Repeat scan: not new, pays nothing.
		var res2 := d.register_scan(tgt)
		if bool(res2.get("new", true)) or int(res2.get("reward", -1)) != 0:
			all_new = false
			print("   repeat scan of %s was treated as new" % str(tgt["id"]))
		if d.credits != running or d.credits_earned != running:
			all_paid = false
	t.ok(all_new, "first scan of every kind is new; repeat scans return new=false")
	t.ok(rewards_ok, "default/declared rewards per kind are exact (lush 500, barren 150, creature 350, ...)")
	t.ok(all_paid, "first scan pays exactly once; repeat scans pay nothing")
	t.ok(entries_ok, "entries carry id/kind/name/desc/facts/where/times/reward/meta and scanned=true")
	t.eq(d.count(), targets.size(), "entry count matches distinct scans")
	t.eq(d.scanned_count(), targets.size(), "scanned_count matches")
	t.eq(d.credits, running, "local credits equal total rewards")
	t.eq(d.credits_earned, running, "credits_earned equals total first-scan rewards")
	t.eq(d.entries_of_kind("planet").size(), 2, "entries_of_kind('planet') finds 2 planets")
	t.eq(d.entries_of_kind("flora").size(), 1, "entries_of_kind('flora') finds 1")
	# Event stream: one credits event per new scan with delta + reason; discovery events with new=true.
	t.eq(_credits_events.size(), targets.size(), "one credits event per first scan")
	t.ok(_toasts.size() >= targets.size(), "a toast is shown per discovery")
	var ev_ok := true
	for i in targets.size():
		var ce: Dictionary = _credits_events[i]
		if int(ce.get("delta", 0)) != expected_order[i]:
			ev_ok = false
		var reason := str(ce.get("reason", ""))
		if not reason.begins_with("First scan:"):
			ev_ok = false
	t.ok(ev_ok, "credits events carry delta and reason 'First scan: <name>'")
	var disc_ok := _discovery_events.size() == targets.size()
	for de_v: Variant in _discovery_events:
		var de: Dictionary = de_v
		if not bool(de.get("new", false)) or str(de.get("id", "")) == "" or str(de.get("name", "")) == "" or str(de.get("kind", "")) == "":
			disc_ok = false
	t.ok(disc_ok, "discovery events carry kind/id/name/new=true")
	# Custom desc/facts supplied by a target are preserved.
	var d2 := Discoveries.new(false)
	var custom := d2.register_scan({"id": "custom:1", "kind": "wreck", "base_name": "Custom Wreck", "desc": "Hand-written description.", "facts": ["Fact one", "Fact two"], "reward": 111})
	t.ok(bool(custom.get("new", false)), "custom target registers")
	t.eq(str(custom["entry"].get("desc", "")), "Hand-written description.", "supplied desc is kept")
	t.eq((custom["entry"].get("facts", []) as Array).size(), 2, "supplied facts are kept")

func _test_credits_provider(t: TestCtx) -> void:
	print("   -- credits_provider hook --")
	_credits_events.clear()
	var d := Discoveries.new(false)
	var received: Array = []
	var cb := func(delta: int, reason: String) -> void:
		received.append([delta, reason])
	d.set_credits_provider(cb)
	var r1 := d.register_scan({"id": "star:9", "kind": "star", "base_name": "Test Star", "reward": 40, "where": "Sys", "system_id": 9})
	var r2 := d.register_scan({"id": "wreck:9:0", "kind": "wreck", "base_name": "Test Wreck", "reward": 200, "where": "Sys", "system_id": 9})
	t.ok(bool(r1.get("new", false)) and bool(r2.get("new", false)), "scans register with custom provider")
	t.eq(d.credits, 0, "local credits untouched when credits_provider is set")
	t.eq(received.size(), 2, "credits_provider called once per first scan")
	if received.size() >= 2:
		t.eq(int((received[0] as Array)[0]), 40, "provider receives the star reward")
		t.eq(str((received[0] as Array)[1]), "First scan: Test Star", "provider receives the reason string")
		t.eq(int((received[1] as Array)[0]), 200, "provider receives the wreck reward")
	t.eq(d.credits_earned, 240, "credits_earned still tracks first-scan rewards")
	t.eq(_credits_events.size(), 2, "Ev credits still emitted when provider is set")
	# Second scan pays nothing; provider not called again.
	d.register_scan({"id": "star:9", "kind": "star", "base_name": "Test Star", "reward": 40})
	t.eq(received.size(), 2, "provider not called for repeat scans")
	# Clearing the provider returns to the local wallet.
	d.set_credits_provider(Callable())
	d.register_scan({"id": "flora:9:0:fern", "kind": "flora", "base_name": "Test Fern", "reward": 90})
	t.eq(d.credits, 90, "local credits used again once provider is cleared")

# --- rename -----------------------------------------------------------------------------------

func _test_rename(t: TestCtx) -> void:
	print("   -- rename --")
	var d := Discoveries.new(false)
	d.register_scan({"id": "planet:0:2", "kind": "planet", "base_name": "Thal II", "reward": 500, "where": "Solace", "system_id": 0})
	d.register_scan({"id": "flora:0:2:fern", "kind": "flora", "base_name": "Thal Thornlily", "reward": 90, "where": "Solace", "system_id": 0})
	_discovery_events.clear()
	t.ok(not d.rename("planet:0:999", "Nope"), "renaming an unknown id fails")
	t.ok(d.rename("planet:0:2", "  New   Dawn  "), "valid rename accepted")
	t.eq(str(d.entry("planet:0:2").get("name", "")), "New Dawn", "name trimmed and whitespace collapsed")
	t.ok(bool(d.entry("planet:0:2").get("named_by_player", false)), "named_by_player set")
	t.eq(str(d.renamed.get("planet:0:2", "")), "New Dawn", "renamed map records the new name")
	t.ok(not d.rename("planet:0:2", ""), "empty name rejected")
	t.ok(not d.rename("planet:0:2", "   "), "whitespace-only name rejected")
	t.ok(not d.rename("planet:0:2", "\t\n"), "control-only name rejected")
	t.eq(str(d.entry("planet:0:2").get("name", "")), "New Dawn", "failed rename leaves the name intact")
	# Control characters stripped; whitespace controls become separators.
	var ctrl_name := "Thal\tThorn\nLily" + String.chr(1) + String.chr(7)
	t.ok(d.rename("flora:0:2:fern", ctrl_name), "rename with control chars accepted after cleaning")
	t.eq(str(d.entry("flora:0:2:fern").get("name", "")), "Thal Thorn Lily", "control characters stripped / turned into spaces")
	# Unicode letters and spaces allowed.
	t.ok(d.rename("planet:0:2", "Élan Ωmega 星"), "unicode rename accepted")
	t.eq(str(d.entry("planet:0:2").get("name", "")), "Élan Ωmega 星", "unicode letters preserved")
	# Length clamp to 28 characters.
	var long_name := "Abcdefghijklmnopqrstuvwxyz0123456789"
	t.ok(d.rename("planet:0:2", long_name), "long rename accepted (clamped)")
	t.eq(str(d.entry("planet:0:2").get("name", "")).length(), 28, "name clamped to 28 characters")
	t.eq(str(d.entry("planet:0:2").get("name", "")), long_name.substr(0, 28), "clamp keeps the leading characters")
	# Rename back to the generated name clears named_by_player.
	t.ok(d.rename("flora:0:2:fern", "Thal Thornlily"), "rename back to base name")
	t.ok(not bool(d.entry("flora:0:2:fern").get("named_by_player", true)), "named_by_player false for the base name")
	# Discovery events fired for renames.
	var renamed_ev := false
	for ev_v: Variant in _discovery_events:
		var evd: Dictionary = ev_v
		if str(evd.get("id", "")) == "planet:0:2" and bool(evd.get("renamed", false)):
			renamed_ev = true
	t.ok(renamed_ev, "rename emits Ev discovery with renamed=true")
	# System names.
	t.ok(d.rename_system(7, "  Home\tPort  "), "rename_system valid")
	t.eq(d.system_name(7), "Home Port", "system_name returns cleaned custom name")
	t.ok(not d.rename_system(7, ""), "rename_system rejects empty")
	t.eq(d.system_name(7), "Home Port", "rejected system rename keeps previous name")
	d.set_system_name(8, "Outpost")
	t.eq(d.system_name(8), "Outpost", "set_system_name works")
	d.set_system_name(8, "")
	t.ok(d.system_name(8) != "Outpost" and d.system_name(8) != "", "empty set_system_name clears override, default name returned")
	t.eq(Discoveries.clean_name("  a" + String.chr(1) + "b  "), "ab", "embedded control character stripped cleanly")

# --- search -----------------------------------------------------------------------------------

func _test_search(t: TestCtx) -> void:
	print("   -- search --")
	var d := Discoveries.new(false)
	d.register_scan({"id": "planet:0:2", "kind": "planet", "base_name": "Thal II", "desc": "A moss-green world of slow rivers.", "where": "Solace Reach", "system_id": 0, "meta": {"biome": "verdant"}})
	d.register_scan({"id": "anomaly:0:0", "kind": "anomaly", "base_name": "The Weeping Lens", "where": "KX-441", "system_id": 1, "meta": {"anomaly_kind": "lens"}})
	d.register_scan({"id": "flora:0:2:fern", "kind": "flora", "base_name": "Thal Thornlily", "where": "Solace Reach", "system_id": 0, "meta": {"biome": "verdant"}})
	t.eq(d.search("thal").size(), 2, "search by name (case-insensitive)")
	t.eq(d.search("LENS").size(), 1, "search by name uppercase query")
	t.eq(d.search("moss-GREEN").size(), 1, "search desc substring case-insensitive")
	t.eq(d.search("kx-441").size(), 1, "search by where/system")
	t.eq(d.search("rivers").size(), 1, "search inside desc")
	t.eq(d.search("Solace Reach").size(), 2, "search by full system name")
	t.eq(d.search("zzzz-no-match").size(), 0, "unmatched query returns empty")
	t.eq(d.search("").size(), 3, "empty query returns all entries")
	# Search stays consistent after a rename.
	d.rename("planet:0:2", "Bright Haven")
	t.eq(d.search("Bright Haven").size(), 1, "search finds the renamed entry")
	t.eq(d.search("Thal II").size(), 0, "old generated name no longer matches (entry renamed)")

# --- save / load ------------------------------------------------------------------------------

func _loose_equal(a: Variant, b: Variant) -> bool:
	if (a is int or a is float) and (b is int or b is float):
		return absf(float(a) - float(b)) <= 0.0001
	if a is Array and b is Array:
		if (a as Array).size() != (b as Array).size():
			return false
		for i in (a as Array).size():
			if not _loose_equal((a as Array)[i], (b as Array)[i]):
				return false
		return true
	if a is Dictionary and b is Dictionary:
		if (a as Dictionary).size() != (b as Dictionary).size():
			return false
		for k_v: Variant in (a as Dictionary):
			if not (b as Dictionary).has(k_v):
				return false
			if not _loose_equal((a as Dictionary)[k_v], (b as Dictionary)[k_v]):
				return false
		return true
	if a == null or b == null:
		return a == null and b == null
	return str(a) == str(b)

func _test_save_load(t: TestCtx) -> void:
	print("   -- save/load round trip --")
	var d1 := Discoveries.new(false)
	d1.register_scan({"id": "planet:0:2", "kind": "planet", "base_name": "Thal II", "where": "Solace", "system_id": 0, "body_id": "planet:0:2", "reward": 500, "meta": {"biome": "verdant", "gravity": 1.02, "weather": ["rain", "storm"], "value": 500}})
	d1.register_scan({"id": "flora:0:2:fern", "kind": "flora", "base_name": "Thal Thornlily", "where": "Solace", "system_id": 0, "body_id": "planet:0:2", "reward": 90, "meta": {"biome": "verdant"}})
	d1.register_scan({"id": "anomaly:0:0", "kind": "anomaly", "base_name": "The Weeping Lens", "where": "Solace", "system_id": 0, "body_id": "anomaly:0", "reward": 800, "meta": {"anomaly_kind": "lens"}})
	d1.rename("planet:0:2", "Bright Haven")
	d1.rename_system(0, "Hearth")
	d1.set_system_name(5, "Far Gate")
	# Advance the story one step so story state is saved.
	d1.notify("anomaly_scanned", {"kind": "lens"})
	t.eq(d1.story_step, 1, "story advanced before save")
	var data := d1.save_data()
	t.eq(Save.check(data), "", "save_data() is JSON-safe")
	var json := JSON.stringify(data)
	var parsed_v: Variant = JSON.parse_string(json)
	t.ok(parsed_v is Dictionary, "save data survives JSON stringify/parse")
	var parsed: Dictionary = parsed_v if parsed_v is Dictionary else {}
	var d2 := Discoveries.new(false)
	d2.load_data(parsed)
	t.eq(d2.count(), d1.count(), "entry count round-trips")
	t.eq(d2.credits, d1.credits, "credits round-trip as int")
	t.ok(d2.credits is int, "credits is an int after load")
	t.eq(d2.credits_earned, d1.credits_earned, "credits_earned round-trips")
	t.eq(d2.story_step, d1.story_step, "story step round-trips")
	t.eq(str(d2.renamed.get("planet:0:2", "")), "Bright Haven", "renamed map round-trips")
	t.eq(d2.system_name(0), "Hearth", "custom system name round-trips")
	t.eq(d2.system_name(5), "Far Gate", "second custom system name round-trips")
	var e_orig := d1.entry("planet:0:2")
	var e_load := d2.entry("planet:0:2")
	var fields_ok := true
	for f: String in ["id", "kind", "base_name", "name", "named_by_player", "desc", "facts", "where", "body_id", "scanned"]:
		if str(e_orig.get(f, "")) != str(e_load.get(f, "")):
			fields_ok = false
			print("   field %s mismatch after round-trip" % f)
	if not _loose_equal(e_orig.get("meta", {}), e_load.get("meta", {})):
		fields_ok = false
		print("   meta mismatch after round-trip: %s vs %s" % [str(e_orig.get("meta", {})), str(e_load.get("meta", {}))])
	if not (e_load.get("named_by_player", null) is bool) or not (e_load.get("scanned", null) is bool):
		fields_ok = false
	if not (e_load.get("facts", null) is Array) or (e_load.get("facts", []) as Array).size() != (e_orig.get("facts", []) as Array).size():
		fields_ok = false
	t.ok(fields_ok, "entry fields (including facts/meta/flags) round-trip")
	t.ok(e_load.get("reward_paid", null) is int, "reward_paid is an int after load")
	t.ok(int(e_load.get("reward_paid", -1)) == 500, "reward_paid value survives")
	t.ok(e_load.get("system_id", null) is int and int(e_load["system_id"]) == 0, "system_id is an int after load")
	t.ok(e_load.get("first_seen_time", null) is float, "first_seen_time is a float after load")
	var fl := d2.entry("flora:0:2:fern")
	t.ok(str(fl.get("base_name", "")) == "Thal Thornlily" and not bool(fl.get("named_by_player", true)), "un-renamed entry keeps base name / flag")
	# New entry after load still pays out (no duplicate).
	var r_again := d2.register_scan({"id": "planet:0:2", "kind": "planet", "base_name": "Thal II", "reward": 500})
	t.ok(not bool(r_again.get("new", true)), "loaded entry is recognised as already scanned")
	# Tolerant of missing keys / garbage.
	var d3 := Discoveries.new(false)
	d3.load_data({})
	t.eq(d3.count(), 0, "load_data({}) yields empty logbook")
	t.eq(d3.credits, 0, "load_data({}) credits 0")
	t.eq(d3.story_step, 0, "load_data({}) story step 0")
	d3.load_data({"entries": {"weird": "not a dict", "x": {"id": "x", "kind": "star", "name": "X"}}, "credits": "oops", "renamed": [], "system_names": "bad", "story": "nope"})
	t.eq(d3.count(), 1, "load_data tolerates malformed entry maps")
	var ex := d3.entry("x")
	t.eq(str(ex.get("kind", "")), "star", "minimal entry loads with defaults")
	t.eq((ex.get("facts", []) as Array).size(), 0, "missing facts default to empty array")
	t.ok(int(ex.get("system_id", 0)) == -1, "missing system_id defaults to -1")
	# Real Save provider round trip through the Save autoload.
	var d4 := Discoveries.new(false)
	d4.register_scan({"id": "star:3", "kind": "star", "base_name": "Provider Star", "where": "Sys 3", "system_id": 3, "meta": {"star_type": "K", "vec": Vector2(1, 2)}})
	d4.rename("star:3", "Provider's Light")
	d4.set_credits_provider(func(_delta: int, _reason: String) -> void: pass)
	d4.register_scan({"id": "star:4", "kind": "star", "base_name": "Other Star", "where": "Sys 4", "system_id": 4})
	var prev_mode := Game.mode
	var prev_seed := Game.galaxy_seed
	var prev_time := Game.time
	Save.register(d4, "discovery_suite_provider")
	Save.delete_save(SAVE_SLOT)
	var saved := Save.save_game(SAVE_SLOT, "test")
	t.ok(saved, "Save.save_game writes the Discoveries provider (%s)" % Save.last_error)
	var d5 := Discoveries.new(false)
	Save.register(d5, "discovery_suite_provider")
	var loaded := Save.load_game(SAVE_SLOT)
	t.ok(loaded, "Save.load_game reads the Discoveries provider (%s)" % Save.last_error)
	t.eq(d5.count(), 2, "provider entries load through Save")
	t.eq(str(d5.entry("star:3").get("name", "")), "Provider's Light", "renamed entry loads through Save")
	t.ok(not bool(d5.register_scan({"id": "star:3", "kind": "star", "base_name": "Provider Star"}).get("new", true)), "loaded provider entry is known")
	Save.unregister("discovery_suite_provider")
	Save.delete_save(SAVE_SLOT)
	Game.mode = prev_mode
	Game.galaxy_seed = prev_seed
	Game.time = prev_time

# --- signal trail -----------------------------------------------------------------------------

func _test_signals(t: TestCtx) -> void:
	print("   -- signal trail --")
	var galaxy := Galaxy.generate(Galaxy.DEFAULT_SEED)
	var events: Array = [
		["anomaly_scanned", {"kind": "lens"}],
		["system_entered", {"twist": "quiet"}],
		["poi_scanned", {"kind": "ruins"}],
		["relic_found", {}],
		["word_learned", {}],
		["system_entered", {"twist": "lighthouse"}],
		["finale", {}],
	]
	var d := Discoveries.new(false)
	var sig := d.signals
	sig.galaxy_override = galaxy
	sig.current_sid_override = 0
	_story_events.clear()
	_credits_events.clear()
	var total_reward := 0
	var walk_ok := true
	var rewards_ok := true
	var events_ok := true
	var cur := sig.current()
	t.eq(int(cur.get("total", 0)), 7, "signal trail has 7 steps")
	t.eq(int(cur.get("completed_count", 0)), 0, "starts at 0 completed")
	t.ok(not bool(cur.get("completed", true)), "not complete at start")
	t.eq(int(cur.get("step_index", -1)), 0, "starts at step 1 (index 0)")
	for step_i in 7:
		cur = sig.current()
		t.eq(int(cur.get("completed_count", -1)), step_i, "step %d: completed_count" % step_i)
		var tid := int(cur.get("target_system_id", -1))
		if tid < 0 or tid >= galaxy.systems.size():
			walk_ok = false
			print("   step %d target missing (%d)" % [step_i, tid])
			break
		if tid == 0:
			walk_ok = false
			print("   step %d targets the current system" % step_i)
		if int(cur.get("current_sid", -1)) == tid:
			walk_ok = false
		var step: Dictionary = cur.get("step", {}) if cur.get("step", {}) is Dictionary else {}
		var expect_step: Dictionary = sig.step_at(step_i)
		if str(step.get("id", "")) != str(expect_step.get("id", "")):
			walk_ok = false
		var hint: Dictionary = step.get("hint", {}) if step.get("hint", {}) is Dictionary else {}
		if not sig.matches_system(galaxy, tid, hint):
			walk_ok = false
			print("   step %d target system %d does not match hint %s" % [step_i, tid, str(hint)])
		var tname := str(cur.get("target_name", ""))
		if tname == "" or tname != d.system_name(tid):
			walk_ok = false
		if not (cur.get("target_pos", null) is Vector2):
			walk_ok = false
		if float(cur.get("distance_ly", 0.0)) <= 0.0:
			walk_ok = false
		var hl := str(cur.get("hint_line", ""))
		if not hl.begins_with("Follow the signal: ") or str(cur.get("hint_text", "")) == "":
			walk_ok = false
		if int(cur.get("jumps", 0)) < 1 or str(cur.get("direction", "")) == "":
			walk_ok = false
		# Wrong event must not advance the step.
		var wrong := "relic_found" if step_i != 3 else "finale"
		if d.notify(wrong, {}):
			events_ok = false
		if d.story_step != step_i:
			events_ok = false
		if str(events[step_i][0]) == "system_entered":
			# Entering a system without the required twist does not complete the step.
			if d.notify("system_entered", {"twist": "anomaly_rich", "sid": 0}):
				events_ok = false
			if d.story_step != step_i:
				events_ok = false
		var ev_name: String = str(events[step_i][0])
		var ev_data: Dictionary = (events[step_i][1] as Dictionary).duplicate()
		ev_data["sid"] = tid
		var done := d.notify(ev_name, ev_data)
		if not done:
			events_ok = false
			print("   step %d did not complete on %s %s" % [step_i, ev_name, str(ev_data)])
			break
		var step_reward := int(step.get("reward_credits", 0))
		total_reward += step_reward
		if d.credits != total_reward:
			rewards_ok = false
			print("   step %d credits %d want %d" % [step_i, d.credits, total_reward])
		if d.credits_earned != 0:
			rewards_ok = false
		if d.story_step != step_i + 1:
			events_ok = false
		# Story event with step/title/clue.
		if _story_events.size() != step_i + 1:
			events_ok = false
		else:
			var sev: Dictionary = _story_events[step_i]
			if int(sev.get("step", -1)) != step_i or str(sev.get("title", "")) != str(step.get("title", "")) or str(sev.get("clue", "")) != str(step.get("clue", "")):
				events_ok = false
		# Re-completing the same step is impossible.
		if d.notify(ev_name, ev_data):
			events_ok = false
		# Even when the player sits in the previous target system, the next target differs from it.
		sig.current_sid_override = tid
		var nxt := sig.current()
		if not bool(nxt.get("completed", false)):
			var ntid := int(nxt.get("target_system_id", -1))
			if ntid < 0 or ntid >= galaxy.systems.size() or ntid == tid:
				walk_ok = false
				print("   step %d next target %d invalid or equals current %d" % [step_i, ntid, tid])
		sig.current_sid_override = 0
	t.ok(walk_ok, "7 steps walk with a real target system matching each hint, never the current system")
	t.ok(events_ok, "only the right notify events advance steps; story events carry step/title/clue")
	t.ok(rewards_ok, "each completed step pays its reward exactly once")
	var end_state := sig.current()
	t.ok(bool(end_state.get("completed", false)), "trail reports completed after the finale")
	t.eq(int(end_state.get("completed_count", 0)), 7, "completed_count == 7 after finale")
	t.eq(int(end_state.get("total", 0)), 7, "total == 7")
	t.ok(d.notify("finale", {}) == false, "no further steps after the finale")
	t.ok(not _credits_events.is_empty(), "story rewards emit credits events")
	# Determinism across two fresh galaxies with the same seed, and validity across several seeds.
	var det_ok := true
	for seed_i in 3:
		var sd := Galaxy.DEFAULT_SEED + seed_i * 7919
		var ga := Galaxy.generate(sd)
		var gb := Galaxy.generate(sd)
		var da := Discoveries.new(false)
		var db := Discoveries.new(false)
		da.signals.galaxy_override = ga
		db.signals.galaxy_override = gb
		da.signals.current_sid_override = 0
		db.signals.current_sid_override = 0
		for s_i in 7:
			var ca := da.signals.current()
			var cb := db.signals.current()
			if int(ca.get("target_system_id", -2)) != int(cb.get("target_system_id", -1)):
				det_ok = false
			if str(ca.get("hint_line", "a")) != str(cb.get("hint_line", "b")):
				det_ok = false
			var tid2 := int(cb.get("target_system_id", -1))
			if tid2 < 0 or tid2 >= gb.systems.size() or tid2 == 0:
				det_ok = false
				print("   seed %d step %d invalid target %d" % [sd, s_i, tid2])
			var ev2: Array = events[s_i]
			var data2: Dictionary = (ev2[1] as Dictionary).duplicate()
			data2["sid"] = tid2
			if not db.notify(str(ev2[0]), data2):
				det_ok = false
				break
			# Advance da's story the same way (without relying on the galaxy).
			da.story_step = s_i + 1
			var c_again := da.signals.current()
			if int(c_again.get("step_index", -1)) != mini(s_i + 1, 7):
				det_ok = false
	t.ok(det_ok, "signal targets are deterministic from the galaxy seed and valid across seeds")
	# Hint line format check (matches the logbook card wording).
	var g3 := Galaxy.generate(Galaxy.DEFAULT_SEED)
	var d3 := Discoveries.new(false)
	d3.signals.galaxy_override = g3
	d3.signals.current_sid_override = 0
	var h3 := d3.signals.current()
	var line := str(h3.get("hint_line", ""))
	t.ok(line.find("Follow the signal: ") == 0 and (line.find("jump") > 0) and (line.find("rimward") > 0 or line.find("coreward") > 0 or line.find("spinward") > 0 or line.find("trailing") > 0), "hint line reads like 'Follow the signal: <hint>, N jumps <direction>' (%s)" % line)
	# Signal state persists through Discoveries save/load.
	d.story_step = 3
	var sd_data := d.save_data()
	var d_loaded := Discoveries.new(false)
	d_loaded.load_data(JSON.parse_string(JSON.stringify(sd_data)))
	t.eq(d_loaded.story_step, 3, "story progress saved/loaded")

# --- scanner integration in the real galaxy main ---------------------------------------------

func _test_scanner_in_main(t: TestCtx) -> void:
	print("   -- scanner in real galaxy main --")
	await t.step(1)
	_scan_events.clear()
	_credits_events.clear()
	_discovery_events.clear()
	var prev_seed := Game.galaxy_seed
	Game.galaxy_seed = Galaxy.DEFAULT_SEED
	var scene: PackedScene = load(MAIN_SCENE)
	_main = scene.instantiate()
	_main.set("forced_mode", "galaxy")
	t.tree.root.add_child(_main)
	await t.step(4)
	var main := _main as Object
	var scanner_v: Variant = main.get("scanner")
	var disc_v: Variant = main.get("discoveries")
	t.ok(scanner_v is Scanner, "main creates a Scanner")
	t.ok(disc_v is Discoveries, "main creates Discoveries")
	var scanner := scanner_v as Scanner
	var disc := disc_v as Discoveries
	t.ok(Save.providers.get(Discoveries.SAVE_KEY) == disc, "Discoveries registered as save provider")
	var ui_v: Variant = Game.ui
	t.ok(ui_v is ScreenManager and (ui_v as ScreenManager).is_registered("logbook"), "logbook screen registered")
	t.ok(Game.hud != null and is_instance_valid(Game.hud), "HUD exists")
	var trail_node: Variant = (Game.hud as Node).get_node_or_null("SignalTrail")
	t.ok(trail_node is SignalTrail, "HUD has a SignalTrail child widget")
	var player := Game.player as Player
	t.ok(player != null and player.vessel != null, "starter ship spawned")
	scanner.auto_name = true
	# Fly the ship to the nearest station and point at it, then let the 5 Hz selector pick it up.
	var sys := Game.system as StarSystem
	t.ok(sys != null and not sys.station_list.is_empty(), "home system has stations")
	var st := sys.station_list[0] as Vessel
	var st_center := Targeting.center(st)
	var st_rad := Targeting.radius(st)
	var stand_off := st_rad + 700.0
	var from := st_center + Vector2(stand_off, 0.0)
	player.place_ship(from, PI)   # facing -X, straight at the station
	player.vessel.freeze = true
	await t.step(20)
	t.ok(not scanner.current.is_empty(), "scanner selects the station in front of the ship")
	if not scanner.current.is_empty():
		var cur := scanner.current
		t.eq(str(cur.get("kind", "")), "station", "selected target is the station")
		t.eq(str(cur.get("id", "")), "station:%d:%d" % [sys.sid, int(st.get_meta("station_id", 0))], "target id follows station:<sid>:<station_id>")
		t.ok(bool(cur.get("is_new", false)) and not bool(cur.get("scanned", true)), "new target is unscanned")
		t.ok(str(cur.get("label", "")).begins_with("Scan "), "label is 'Scan <name>' before scanning")
		t.ok(str(cur.get("desc", "")).length() > 20, "current target carries a generated description")
		var facts_v: Variant = cur.get("facts", [])
		t.ok(facts_v is Array and (facts_v as Array).size() >= 2, "current target carries facts")
		# Start the channel and complete it (0.7 s = 42 physics ticks at 60 Hz).
		t.ok(scanner.request_scan(), "request_scan starts the channel")
		t.ok(scanner.scanning, "scanner is scanning")
		await t.step(10)
		t.ok(scanner.scanning and scanner.scan_progress > 0.05 and scanner.scan_progress < 1.0, "scan progress advances while target stays in range")
		t.ok(absf(scanner.hover_progress - scanner.scan_progress) < 0.001, "hover_progress mirrors scan_progress")
		await t.step(45)
		t.ok(not scanner.scanning, "scan channel finished")
		var entry := disc.entry(str(cur.get("id", "")))
		t.ok(not entry.is_empty(), "completed scan created a logbook entry")
		t.eq(str(entry.get("kind", "")), "station", "entry kind is station")
		t.eq(int(entry.get("reward_paid", 0)), 60, "station first scan paid 60 cr")
		t.eq(disc.credits, 60, "credits added to the main Discoveries wallet")
		var scomp_ok := false
		for ev_v: Variant in _scan_events:
			var evd: Dictionary = ev_v
			if str(evd.get("id", "")) == str(cur.get("id", "")):
				scomp_ok = true
		t.ok(scomp_ok, "scan_started / scan_completed events emitted for the station")
		t.ok(not scanner.current.is_empty() and bool(scanner.current.get("scanned", false)), "current target now reports scanned")
		t.eq(str(scanner.current.get("label", "")), "%s ✓" % str(entry.get("name", "")), "label switches to '<name> ✓' after scanning")
		# Second scan of the same station pays nothing.
		var credits_before := disc.credits
		scanner.request_scan()
		await t.step(55)
		t.eq(disc.credits, credits_before, "re-scanning the station pays nothing")
		# Story: scanning a home-system anomaly of no special kind does nothing; forcing lens completes step 1.
		var lens_event := false
		for a_v: Variant in sys.anomaly_nodes:
			var an := a_v as AsteroidFieldNode.Anomaly
			if an != null and an.kind == "lens":
				lens_event = true
		if lens_event:
			disc.notify("anomaly_scanned", {"kind": "lens"})
			t.eq(disc.story_step, 1, "lens anomaly notification advances story step 1 in main")
		# Cancel path: start a channel and move the station out of range before it finishes.
		_scan_cancelled.clear()
		player.place_ship(st_center + Vector2(stand_off, 0.0), PI)
		await t.step(8)
		t.ok(scanner.request_scan(), "request_scan starts a channel for the cancel test")
		await t.step(8)
		player.place_ship(st_center + Vector2(200000.0, 0.0), 0.0)
		await t.step(20)
		t.ok(not scanner.scanning, "moving the target out of range cancels the channel")
		t.ok(_scan_cancelled.size() >= 1 and str((_scan_cancelled[0] as Dictionary).get("id", "")) == str(cur.get("id", "")), "scan_cancelled event carries the cancelled id")
		t.eq(disc.credits, credits_before, "cancelled scan pays nothing")
		t.ok(scanner.current.is_empty() or str(scanner.current.get("kind", "")) != "station", "moving away drops the station target")
	# Logbook action J opens the logbook through the Player and pauses the world.
	player.place_ship(from, PI)
	player.vessel.freeze = true
	await t.step(6)
	t.tap("logbook", 2)
	await t.step(4)
	var log_open := false
	if Game.ui is ScreenManager:
		log_open = (Game.ui as ScreenManager).is_open("logbook")
	t.ok(log_open, "Player opens the logbook on the logbook action (J)")
	t.ok(t.tree.paused, "logbook pauses the world")
	if Game.ui is ScreenManager:
		(Game.ui as ScreenManager).close_all()
	await t.step(4)
	t.ok(not t.tree.paused, "closing the logbook resumes the world")
	# Cleanup.
	scanner.auto_name = false
	t.release_all()
	if t.tree.paused:
		t.tree.paused = false
	_main.queue_free()
	_main = null
	await t.step(4)
	Game.galaxy_seed = prev_seed
	Save.delete_save(SAVE_SLOT)
