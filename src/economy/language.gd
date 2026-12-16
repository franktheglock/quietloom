class_name LanguageManager
extends RefCounted
## Languages, ruins and the mystery in play. Learned words per species (from data/species.json),
## scanned ruin inscriptions translated word-by-word as vocabulary grows, relic shard rewards,
## and the mystery completion / epilogue state. Save provider "language".
##
## Real gameplay paths:
##  - Scanning a ruin POI / glyph stone (Scanner -> Discoveries "discovery" event) records the
##    inscription and teaches Loomtongue words; emits Ev "word_learned".
##  - Walking to a ruin on a planet surface and pressing interact (Player calls study_ruin with
##    notify_story=true) does the same and advances the signal trail.
##  - Station bar phrase purchases call learn_word for Meridian / Vael / Korrun.
##  - Scanning a Lanternkeeper cradle anomaly awards a relic_shard into the Inventory.
##  - Completing the final story step emits Ev "mystery_ready" and opens the EpilogueScreen;
##    choose_mystery("rekindle" | "quiet") emits Ev "mystery_completed"; free play continues.

const SAVE_KEY := "language"
const SAVE_VERSION := 1
const MAX_INSCRIPTIONS := 60
const MAX_LEARNED_PER_SCAN := 2
const SPECIES_LANTERN := "lanternkeepers"
const MYSTERY_CHOICES: Array[String] = ["rekindle", "quiet"]
const CHOICE_LABELS: Dictionary = {
	"rekindle": "Rekindle the Loom",
	"quiet": "Let it sleep quietly",
	"": "Undecided",
}

var discoveries: Discoveries = null
var inventory: Inventory = null
var learned: Dictionary = {}            # species -> {english: true}
var inscriptions: Array = []            # [{id, source_id, source_kind, species, english, planet, system_id, time}]
var mystery_choice: String = ""
var mystery_complete: bool = false
var relic_ids: Dictionary = {}          # discovery id -> true
var _processed_scans: Dictionary = {}   # runtime dedupe of discovery/scan_completed pair
var _disposed: bool = false

func _init(p_register_save: bool = true) -> void:
	if p_register_save:
		Save.register(self, SAVE_KEY)
	Ev.on("discovery", _on_discovery)
	Ev.on("scan_completed", _on_scan_completed)
	Ev.on("story", _on_story)

func dispose() -> void:
	if _disposed:
		return
	_disposed = true
	Ev.off("discovery", _on_discovery)
	Ev.off("scan_completed", _on_scan_completed)
	Ev.off("story", _on_story)
	var cur: Variant = Save.providers.get(SAVE_KEY, null)
	if cur == self:
		Save.unregister(SAVE_KEY)

func reset() -> void:
	learned.clear()
	inscriptions.clear()
	mystery_choice = ""
	mystery_complete = false
	relic_ids.clear()
	_processed_scans.clear()

func _disc() -> Discoveries:
	if discoveries != null:
		return discoveries
	var mv: Variant = Game.main
	if mv != null and is_instance_valid(mv):
		var dv: Variant = (mv as Object).get("discoveries")
		if dv is Discoveries:
			discoveries = dv as Discoveries
			return discoveries
	var pv: Variant = Save.providers.get(Discoveries.SAVE_KEY, null)
	if pv is Discoveries and is_instance_valid(pv):
		discoveries = pv as Discoveries
		return discoveries
	return null

func _inv() -> Inventory:
	if inventory != null:
		return inventory
	return Inventory.current()

# --- species / word data -----------------------------------------------------------------------

func _species_table() -> Dictionary:
	var t_v: Variant = DB.table("species")
	if t_v is Dictionary:
		return t_v as Dictionary
	return {}

func species_ids() -> Array[String]:
	var out: Array[String] = []
	for k_v: Variant in _species_table().keys():
		out.append(str(k_v))
	out.sort()
	return out

func species_def(species_id: String) -> Dictionary:
	var t := _species_table()
	var v: Variant = t.get(species_id, {})
	return v as Dictionary if v is Dictionary else {}

func species_name(species_id: String) -> String:
	return str(species_def(species_id).get("name", species_id.capitalize()))

func language_name(species_id: String) -> String:
	var lang_v: Variant = species_def(species_id).get("language", {})
	if lang_v is Dictionary:
		return str((lang_v as Dictionary).get("name", species_name(species_id)))
	return species_name(species_id)

func all_word_defs(species_id: String) -> Array:
	var wv: Variant = species_def(species_id).get("words", [])
	if wv is Array:
		return wv as Array
	return []

func _word_def_by(species_id: String, key: String) -> Dictionary:
	var q := key.strip_edges().to_lower()
	if q == "":
		return {}
	for w_v: Variant in all_word_defs(species_id):
		if not (w_v is Dictionary):
			continue
		var wd: Dictionary = w_v
		if str(wd.get("english", "")).to_lower() == q or str(wd.get("word", "")).to_lower() == q:
			return wd
	return {}

func word_for(species_id: String, english: String) -> String:
	var wd := _word_def_by(species_id, english)
	return str(wd.get("word", ""))

func is_learned(species_id: String, key: String) -> bool:
	var wd := _word_def_by(species_id, key)
	if wd.is_empty():
		return false
	var eng := str(wd.get("english", "")).to_lower()
	if learned.has(species_id) and learned[species_id] is Dictionary:
		return bool((learned[species_id] as Dictionary).get(eng, false))
	return false

func learned_count(species_id: String) -> int:
	var n := 0
	for w_v: Variant in all_word_defs(species_id):
		if not (w_v is Dictionary):
			continue
		var eng := str((w_v as Dictionary).get("english", "")).to_lower()
		if learned.has(species_id) and learned[species_id] is Dictionary and bool((learned[species_id] as Dictionary).get(eng, false)):
			n += 1
	return n

func total_count(species_id: String) -> int:
	return all_word_defs(species_id).size()

## Full word list for the Decipher screen: learned flag + note + native word.
func words_for(species_id: String) -> Array:
	var out: Array = []
	for w_v: Variant in all_word_defs(species_id):
		if not (w_v is Dictionary):
			continue
		var wd: Dictionary = w_v
		var eng := str(wd.get("english", "")).to_lower()
		var flag := learned.has(species_id) and learned[species_id] is Dictionary and bool((learned[species_id] as Dictionary).get(eng, false))
		out.append({
			"english": eng,
			"word": str(wd.get("word", "")),
			"note": str(wd.get("note", "")),
			"learned": flag,
		})
	return out

func learned_word_keys(species_id: String) -> Array[String]:
	var out: Array[String] = []
	for w_v: Variant in words_for(species_id):
		var rec: Dictionary = w_v
		if bool(rec.get("learned", false)):
			out.append(str(rec.get("english", "")))
	return out

## Learn one word by english meaning or native word. Returns {ok, already, species, english, word, note}.
func learn_word(species_id: String, key: String, reason: String = "") -> Dictionary:
	var wd := _word_def_by(species_id, key)
	if wd.is_empty():
		return {"ok": false, "already": false, "reason": "Unknown word."}
	var eng := str(wd.get("english", "")).to_lower()
	if not learned.has(species_id) or not (learned[species_id] is Dictionary):
		learned[species_id] = {}
	if bool((learned[species_id] as Dictionary).get(eng, false)):
		return {"ok": false, "already": true, "species": species_id, "english": eng, "word": str(wd.get("word", "")), "note": str(wd.get("note", ""))}
	(learned[species_id] as Dictionary)[eng] = true
	var res := {
		"ok": true, "already": false, "species": species_id, "english": eng,
		"word": str(wd.get("word", "")), "note": str(wd.get("note", "")), "reason": reason,
	}
	Ev.emit("word_learned", {
		"species": species_id, "word": res["word"], "english": eng, "reason": reason,
	})
	Ev.toast("Learned %s: %s = %s" % [language_name(species_id), str(res["word"]), eng], "good")
	return res

# --- inscriptions / translation ---------------------------------------------------------------

func _ruin_phrases() -> Array:
	var lore: Variant = DB.table("lore")
	if lore is Dictionary:
		var rv: Variant = (lore as Dictionary).get("ruin_inscriptions", [])
		if rv is Array and not (rv as Array).is_empty():
			return rv as Array
	return [
		"THE THREAD HOLDS WHILE ONE OF US REMEMBERS",
		"WE KEPT THE LIGHTS SO NONE WOULD FLY BLIND",
		"MANY LIGHTS, ONE LOOM, NO STAR ALONE",
	]

func _phrase_for(source_id: String, edition: int) -> String:
	var phrases := _ruin_phrases()
	var h: int = hash("%s|%d" % [source_id, edition]) & 0x7fffffff
	return str(phrases[h % phrases.size()])

## Greedy longest-match tokenisation against species lexicon. Each part is
## {text, concept, learned, native}. Non-concept tokens carry concept "".
func _match_parts(species_id: String, text: String) -> Array:
	var defs: Array = []
	for w_v: Variant in all_word_defs(species_id):
		if w_v is Dictionary:
			var eng := str((w_v as Dictionary).get("english", "")).to_lower()
			if eng != "":
				defs.append({"english": eng, "words": eng.split(" ", false), "native": str((w_v as Dictionary).get("word", "")), "note": str((w_v as Dictionary).get("note", ""))})
	defs.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var la := (a["words"] as Array).size()
		var lb := (b["words"] as Array).size()
		if la != lb:
			return la > lb
		return str(a["english"]) > str(b["english"])
	)
	var tokens := text.split(" ", false)
	var lower: Array[String] = []
	for tok: String in tokens:
		var clean := tok.to_lower()
		for ch: String in [",", ".", ";", ":", "!", "?", "\"", "'", "(", ")", "[" , "]", "—", "–"]:
			clean = clean.replace(ch, "")
		lower.append(clean.strip_edges())
	var out: Array = []
	var i := 0
	while i < tokens.size():
		var matched: Dictionary = {}
		for d_v: Variant in defs:
			var d: Dictionary = d_v
			var dw: Array = d["words"]
			if i + dw.size() > tokens.size():
				continue
			var ok := true
			for j in dw.size():
				if lower[i + j] != str(dw[j]):
					ok = false
					break
			if ok:
				matched = d
				break
		if not matched.is_empty():
			var dw2: Array = matched["words"]
			var span_text := ""
			for j2 in dw2.size():
				span_text += (" " if j2 > 0 else "") + tokens[i + j2]
			var concept := str(matched["english"])
			out.append({
				"text": span_text,
				"concept": concept,
				"learned": is_learned(species_id, concept),
				"native": str(matched["native"]),
				"note": str(matched["note"]),
			})
			i += dw2.size()
		else:
			out.append({"text": tokens[i], "concept": "", "learned": false, "native": "", "note": ""})
			i += 1
	return out

func concepts_in(species_id: String, text: String) -> Array[String]:
	var out: Array[String] = []
	for part_v: Variant in _match_parts(species_id, text):
		var part: Dictionary = part_v
		var concept := str(part.get("concept", ""))
		if concept != "" and not out.has(concept):
			out.append(concept)
	return out

## Adds a scanned/studied inscription and teaches up to two new words. Returns
## {inscription, learned: Array[Dictionary]}.
func study_ruin(source_id: String, planet_name: String = "", system_id: int = -1, source_kind: String = "ruins", notify_story: bool = false) -> Dictionary:
	if source_id == "":
		source_id = "ruin_anon"
	var edition := 0
	for ins_v: Variant in inscriptions:
		if ins_v is Dictionary and str((ins_v as Dictionary).get("source_id", "")) == source_id:
			edition += 1
	var english := _phrase_for(source_id, edition)
	var species := SPECIES_LANTERN
	var learned_now: Array = []
	# The first Lanternkeeper ruin/glyph always teaches LOAMA = loom (the story beat).
	if not is_learned(species, "loom"):
		var r0 := learn_word(species, "loom", "ruin")
		if bool(r0.get("ok", false)):
			learned_now.append(r0)
	var concepts := concepts_in(species, english)
	for c: String in concepts:
		if learned_now.size() >= MAX_LEARNED_PER_SCAN:
			break
		if is_learned(species, c):
			continue
		var r := learn_word(species, c, "ruin")
		if bool(r.get("ok", false)):
			learned_now.append(r)
	# If the phrase had nothing new, teach one general word from the lexicon instead.
	if learned_now.is_empty():
		for w_v: Variant in all_word_defs(species):
			if not (w_v is Dictionary):
				continue
			var eng := str((w_v as Dictionary).get("english", "")).to_lower()
			if eng != "" and not is_learned(species, eng):
				var r2 := learn_word(species, eng, "ruin")
				if bool(r2.get("ok", false)):
					learned_now.append(r2)
				break
	var rec := {
		"id": "%s:%d" % [source_id, edition],
		"source_id": source_id,
		"source_kind": source_kind,
		"species": species,
		"english": english,
		"planet": planet_name,
		"system_id": system_id,
		"time": float(Game.time),
	}
	inscriptions.append(rec)
	if inscriptions.size() > MAX_INSCRIPTIONS:
		inscriptions.remove_at(0)
	Ev.emit("inscription_scanned", {"inscription": rec.duplicate(true), "learned": learned_now})
	var disc := _disc()
	if notify_story and disc != null:
		disc.notify("poi_scanned", {"kind": "ruins", "id": source_id, "sid": system_id, "name": "Ruin"})
		for l_v: Variant in learned_now:
			var lr: Dictionary = l_v
			disc.notify("word_learned", {
				"species": species, "word": str(lr.get("word", "")),
				"english": str(lr.get("english", "")), "id": source_id, "sid": system_id,
			})
	return {"inscription": rec, "learned": learned_now}

## Translation view for one inscription: Loomtongue source, partial English translation,
## concept list and completion percentage.
func translation_for(ins: Dictionary) -> Dictionary:
	var species := str(ins.get("species", SPECIES_LANTERN))
	var english := str(ins.get("english", ""))
	var parts := _match_parts(species, english)
	var src_parts: Array[String] = []
	var trans_parts: Array[String] = []
	var concepts: Array = []
	var total := 0
	var known := 0
	for pv: Variant in parts:
		var p: Dictionary = pv
		var concept := str(p.get("concept", ""))
		if concept == "":
			src_parts.append(str(p.get("text", "")))
			trans_parts.append(str(p.get("text", "")))
			continue
		var is_kn := bool(p.get("learned", false))
		total += 1
		if is_kn:
			known += 1
		src_parts.append(str(p.get("native", "?")) if is_kn else "[?]")
		trans_parts.append(str(p.get("text", "")) if is_kn else "[.....]")
		concepts.append({"concept": concept, "native": str(p.get("native", "")), "learned": is_kn, "note": str(p.get("note", ""))})
	var pct := 100 if total == 0 else int(round(100.0 * float(known) / float(total)))
	return {
		"id": str(ins.get("id", "")),
		"species": species,
		"english": english,
		"source_text": " ".join(src_parts),
		"translation_text": " ".join(trans_parts),
		"concepts": concepts,
		"known_count": known,
		"total_count": total,
		"percent": pct,
		"planet": str(ins.get("planet", "")),
		"system_id": int(ins.get("system_id", -1)),
	}
	
func inscriptions_for_species(species_id: String) -> Array:
	var out: Array = []
	for ins_v: Variant in inscriptions:
		if ins_v is Dictionary and str((ins_v as Dictionary).get("species", "")) == species_id:
			out.append(ins_v)
	return out

func all_inscriptions() -> Array:
	return inscriptions.duplicate()

# --- event handlers ---------------------------------------------------------------------------

func _on_discovery(data: Dictionary) -> void:
	if not bool(data.get("new", true)):
		return
	var id := str(data.get("id", ""))
	if id == "":
		return
	_processed_scans[id] = true
	var disc := _disc()
	var entry := disc.entry(id) if disc != null else {}
	var kind := str(entry.get("kind", data.get("kind", "")))
	var meta: Dictionary = entry.get("meta", {}) if entry.get("meta", {}) is Dictionary else {}
	_handle_discovery(id, kind, meta, entry)

func _handle_discovery(id: String, kind: String, meta: Dictionary, entry: Dictionary) -> void:
	if kind == "anomaly" and str(meta.get("anomaly_kind", "")) == "cradle":
		_reward_relic(id)
	elif kind == "poi":
		var pk := str(meta.get("poi_kind", ""))
		var glyph := bool(meta.get("glyph", false)) or id.ends_with(":glyph")
		if pk == "ruins" or glyph:
			var planet := str(meta.get("planet", ""))
			var sid := int(meta.get("system_id", entry.get("system_id", -1)))
			study_ruin(id, planet, sid, "scan", false)

func _on_scan_completed(data: Dictionary) -> void:
	var id := str(data.get("id", ""))
	if id == "":
		return
	var is_new := bool(data.get("new", false))
	if _processed_scans.has(id) and is_new:
		return
	var disc := _disc()
	var entry := disc.entry(id) if disc != null else {}
	if entry.is_empty():
		return
	var kind := str(entry.get("kind", ""))
	var meta: Dictionary = entry.get("meta", {}) if entry.get("meta", {}) is Dictionary else {}
	if kind != "poi":
		return
	var pk := str(meta.get("poi_kind", ""))
	if pk != "ruins" and not bool(meta.get("glyph", false)) and not id.ends_with(":glyph"):
		return
	if not _processed_scans.has(id):
		_processed_scans[id] = true
		_handle_discovery(id, kind, meta, entry)
	else:
		# Re-scanning a known glyph/ruin teaches another word.
		study_ruin(id, str(meta.get("planet", "")), int(meta.get("system_id", entry.get("system_id", -1))), "rescan", false)

func _reward_relic(id: String) -> void:
	if relic_ids.has(id):
		return
	relic_ids[id] = true
	var inv := _inv()
	if inv != null:
		inv.add("relic_shard", 1)
	Ev.toast("Recovered a Relic Shard from the cradle (+1 Relic Shard)", "good")
	Ev.emit("relic_recovered", {"id": id, "item": "relic_shard", "qty": 1})

func _on_story(data: Dictionary) -> void:
	var disc := _disc()
	var total := 7
	if disc != null and disc.signals != null:
		total = disc.signals.total()
	var step := int(data.get("step", 0))
	if total <= 0 or step < total - 1:
		return
	mystery_complete = true
	Ev.emit("mystery_ready", {
		"step": step,
		"total": total,
		"title": str(data.get("title", "The Loom Heart")),
		"clue": str(data.get("clue", "")),
		"choice": mystery_choice,
	})
	var mv: Variant = Game.main
	if mv != null and is_instance_valid(mv) and (mv as Object).has_method("open_epilogue"):
		(mv as Object).call_deferred("open_epilogue", {})

# --- mystery choice / epilogue ----------------------------------------------------------------

func mystery_step_count() -> int:
	var disc := _disc()
	if disc != null and disc.signals != null:
		return disc.signals.total()
	return 7

func mystery_story_step() -> int:
	var disc := _disc()
	if disc != null:
		return int(disc.story_step)
	return 7 if mystery_complete else 0

func mystery_progress() -> Dictionary:
	var total := mystery_step_count()
	var done := clampi(mystery_story_step(), 0, total)
	return {
		"completed": done,
		"total": total,
		"is_complete": done >= total or mystery_complete,
		"choice": mystery_choice,
		"choice_label": str(CHOICE_LABELS.get(mystery_choice, "Undecided")),
	}

## Record the player's ending choice ("rekindle" or "quiet"). Emits Ev "mystery_completed".
## Free play continues afterwards; choice cannot be changed once made.
func choose_mystery(choice: String) -> bool:
	if not MYSTERY_CHOICES.has(choice):
		return false
	if not mystery_complete:
		return false
	if mystery_choice != "":
		return false
	mystery_choice = choice
	var total := mystery_step_count()
	Ev.emit("mystery_choice", {"choice": choice, "label": str(CHOICE_LABELS.get(choice, choice))})
	Ev.emit("mystery_completed", {
		"choice": choice,
		"label": str(CHOICE_LABELS.get(choice, choice)),
		"step": total - 1,
		"total": total,
		"free_play": true,
	})
	Ev.toast("The Loom and the Quiet: %s. Free play continues." % str(CHOICE_LABELS.get(choice, choice)), "good")
	Ev.emit("save_request", {"reason": "mystery"})
	return true

func epilogue_text(choice: String = "") -> String:
	var c := choice if choice != "" else mystery_choice
	if c == "rekindle":
		return "You tie the last loose thread back into the Loom. Star by star the lanterns answer, and across the dark the Quiet draws back from the light. The galaxy will not go blind again - not while a thread still holds."
	if c == "quiet":
		return "You let the Loom sleep. The old lanterns dim one by one, and the Quiet settles over them like snow. No lattice of golden filaments binds the stars now - only the small light you carry from port to port, and the memory of those who kept it burning."
	if mystery_complete:
		return "The Lighthouse stands open behind you. The last thread waits for a hand to tie it - rekindle the Loom, or let it sleep quietly."
	return "The signal trail is still unfolding. Follow the clues in the Logbook and uncover the Lanternkeepers' ruins."

# --- persistence ------------------------------------------------------------------------------

func save_data() -> Dictionary:
	var learned_out: Dictionary = {}
	for sp_v: Variant in learned:
		var sp := str(sp_v)
		if not (learned[sp_v] is Dictionary):
			continue
		var words_out: Dictionary = {}
		for eng_v: Variant in (learned[sp_v] as Dictionary):
			if bool((learned[sp_v] as Dictionary)[eng_v]):
				words_out[str(eng_v)] = true
		if not words_out.is_empty():
			learned_out[sp] = words_out
	var ins_out: Array = []
	for ins_v: Variant in inscriptions:
		if not (ins_v is Dictionary):
			continue
		var ins: Dictionary = ins_v
		ins_out.append({
			"id": str(ins.get("id", "")),
			"source_id": str(ins.get("source_id", "")),
			"source_kind": str(ins.get("source_kind", "ruins")),
			"species": str(ins.get("species", SPECIES_LANTERN)),
			"english": str(ins.get("english", "")),
			"planet": str(ins.get("planet", "")),
			"system_id": int(ins.get("system_id", -1)),
			"time": float(ins.get("time", 0.0)),
		})
	var relic_out: Dictionary = {}
	for k_v: Variant in relic_ids:
		if bool(relic_ids[k_v]):
			relic_out[str(k_v)] = true
	return {
		"version": SAVE_VERSION,
		"learned": learned_out,
		"inscriptions": ins_out,
		"mystery_choice": mystery_choice,
		"mystery_complete": mystery_complete,
		"relic_ids": relic_out,
	}

func load_data(d: Dictionary) -> void:
	learned.clear()
	inscriptions.clear()
	mystery_choice = ""
	mystery_complete = false
	relic_ids.clear()
	_processed_scans.clear()
	var lv: Variant = d.get("learned", {})
	if lv is Dictionary:
		for sp_v: Variant in (lv as Dictionary):
			var sp := str(sp_v)
			if species_def(sp).is_empty():
				continue
			var wv: Variant = (lv as Dictionary)[sp_v]
			if not (wv is Dictionary):
				continue
			for eng_v: Variant in (wv as Dictionary):
				var eng := str(eng_v).to_lower()
				if bool((wv as Dictionary)[eng_v]) and not _word_def_by(sp, eng).is_empty():
					if not learned.has(sp):
						learned[sp] = {}
					(learned[sp] as Dictionary)[eng] = true
	var iv: Variant = d.get("inscriptions", [])
	if iv is Array:
		for rec_v: Variant in (iv as Array):
			if not (rec_v is Dictionary):
				continue
			var rec: Dictionary = rec_v
			var english := str(rec.get("english", ""))
			if english == "":
				continue
			inscriptions.append({
				"id": str(rec.get("id", "")),
				"source_id": str(rec.get("source_id", "")),
				"source_kind": str(rec.get("source_kind", "ruins")),
				"species": str(rec.get("species", SPECIES_LANTERN)),
				"english": english,
				"planet": str(rec.get("planet", "")),
				"system_id": _to_int(rec.get("system_id", -1), -1),
				"time": _to_float(rec.get("time", 0.0)),
			})
			if inscriptions.size() > MAX_INSCRIPTIONS:
				inscriptions.remove_at(0)
	var mc := str(d.get("mystery_choice", ""))
	mystery_choice = mc if MYSTERY_CHOICES.has(mc) else ""
	mystery_complete = bool(d.get("mystery_complete", false))
	var rv: Variant = d.get("relic_ids", {})
	if rv is Dictionary:
		for k_v: Variant in (rv as Dictionary):
			if bool((rv as Dictionary)[k_v]):
				relic_ids[str(k_v)] = true
	var disc := _disc()
	if disc != null and disc.signals != null and disc.story_step >= disc.signals.total() and disc.signals.total() > 0:
		mystery_complete = true

static func _to_int(v: Variant, def_value: int = 0) -> int:
	if v is int:
		return v
	if v is float and is_finite(float(v)):
		return int(v)
	if v is String and (v as String).is_valid_int():
		return (v as String).to_int()
	return def_value

static func _to_float(v: Variant, def_value: float = 0.0) -> float:
	if v is float:
		return v if is_finite(float(v)) else def_value
	if v is int:
		return float(v)
	return def_value
