class_name Discoveries
extends RefCounted
## The discovery logbook and its persistent state: every scanned planet, star, station, wreck,
## anomaly, ship, asteroid field, flora/creature species, mineral and POI; first-scan rewards;
## player renames (discoveries and systems); the main-mystery step machine (Signals).
##
## Save provider: registered with Save.register(self, "discoveries"); save_data() returns
## JSON-safe data only and load_data(d) tolerates missing keys. Numbers come back from JSON as
## floats and are wrapped in int() / float() here.

const SAVE_KEY := "discoveries"
const SAVE_VERSION := 1
const MAX_NAME_LEN := 28
const MAX_FACTS := 4

## Default first-scan rewards by kind. Planets and moons vary by biome richness (see
## default_reward); ship/asteroid/poi round out the table.
const REWARD_BY_KIND: Dictionary = {
	"creature": 350,
	"planet": 150,
	"moon": 200,
	"flora": 90,
	"anomaly": 800,
	"wreck": 200,
	"station": 60,
	"star": 40,
	"mineral": 30,
	"ship": 50,
	"asteroid": 80,
	"poi": 120,
	"species": 0,
}
const LUSH_BIOMES: Array[String] = ["verdant", "jungle", "ocean", "fungal", "crystal", "stormlocked", "machine"]

var entries: Dictionary = {}          # id -> {id, kind, base_name, name, named_by_player, desc, facts, where, system_id, body_id, first_seen_time, scanned, reward_paid, meta}
var credits: int = 0                  # local wallet while no credits_provider is set
var credits_earned: int = 0           # total paid in first-scan rewards
var renamed: Dictionary = {}          # id -> player-chosen name (only player-named entries)
var system_names: Dictionary = {}     # str(sid) -> player-chosen system name
var new_ids: Dictionary = {}          # transient: entries first scanned this session ("NEW" badge)
var credits_provider: Callable = Callable()
var signals: Signals = null
var story_step: int = 0               # number of completed story steps (0 = step 1 active)

func _init(p_register_save: bool = true) -> void:
	signals = Signals.new()
	signals.discoveries = self
	if p_register_save:
		Save.register(self, SAVE_KEY)

## Hook for the economy milestone: fn(delta: int, reason: String). When valid it receives the
## credits instead of the local `credits` counter; the Ev "credits" event is emitted either way.
func set_credits_provider(cb: Callable) -> void:
	credits_provider = cb

func _pay(amount: int, reason: String) -> void:
	if amount <= 0:
		return
	if credits_provider.is_valid():
		credits_provider.call(amount, reason)
	else:
		credits = credits + amount
	Ev.emit("credits", {"delta": amount, "reason": reason})

## Default reward for a kind, with planet/moon richness for planets (lush 500, barren 150).
static func default_reward(kind: String, meta: Dictionary = {}) -> int:
	if kind == "planet" or kind == "moon":
		var biome := str(meta.get("biome", ""))
		var base := 500 if LUSH_BIOMES.has(biome) else 150
		if biome == "frozen" or biome == "tundra" or biome == "desert" or biome == "volcanic":
			base = 220
		if kind == "moon":
			base = maxi(120, int(round(float(base) * 0.55)))
		return base
	return int(REWARD_BY_KIND.get(kind, 50))

# --- scanning ---------------------------------------------------------------------------------

## Registers a scan produced by the Scanner (`target` = {id, kind, base_name, desc, facts, pos,
## system_id, body_id, meta, reward}). First scan: creates the entry (generating a description
## and facts when not supplied), pays the first-scan reward, toasts, plays Sfx "scan" and emits
## Ev "discovery" {kind, id, name, new: true}. Known entry: returns {new: false}, pays nothing.
func register_scan(target: Dictionary) -> Dictionary:
	var id := str(target.get("id", ""))
	if id == "":
		return {"new": false, "id": "", "reward": 0}
	if entries.has(id):
		var known: Dictionary = entries[id]
		return {"new": false, "id": id, "reward": 0, "entry": known}
	var kind := str(target.get("kind", "generic"))
	if kind == "":
		kind = "generic"
	var base_name := str(target.get("base_name", "")).strip_edges()
	if base_name == "":
		base_name = kind.capitalize()
	var mv: Variant = target.get("meta", {})
	var meta: Dictionary = {}
	if mv is Dictionary and not (mv as Dictionary).is_empty():
		var safe: Variant = json_safe(mv)
		if safe is Dictionary:
			meta = safe as Dictionary
	var desc := str(target.get("desc", "")).strip_edges()
	if desc == "":
		desc = Descriptions.describe(kind, id, base_name, meta)
	var facts := _clean_strings(target.get("facts", []))
	if facts.size() < 2:
		facts = Descriptions.facts(kind, id, meta)
	elif facts.size() > MAX_FACTS:
		facts.resize(MAX_FACTS)
	var reward := int(target.get("reward", 0))
	if reward <= 0:
		reward = default_reward(kind, meta)
	var where := str(target.get("where", "")).strip_edges()
	if where == "":
		where = str(meta.get("where", meta.get("system", "")))
	var sid := -1
	var sid_v: Variant = target.get("system_id", meta.get("system_id", -1))
	if sid_v is int or sid_v is float:
		sid = int(sid_v)
	var entry := {
		"id": id,
		"kind": kind,
		"base_name": base_name,
		"name": base_name,
		"named_by_player": false,
		"desc": desc,
		"facts": facts,
		"where": where,
		"system_id": sid,
		"body_id": str(target.get("body_id", "")),
		"first_seen_time": float(Game.time),
		"scanned": true,
		"reward_paid": reward,
		"meta": meta,
	}
	entries[id] = entry
	new_ids[id] = true
	credits_earned += reward
	var reason := "First scan: " + base_name
	_pay(reward, reason)
	Ev.toast("New discovery: %s  (+%d cr)" % [base_name, reward], "good")
	Sfx.play("scan")
	Ev.emit("discovery", {"kind": kind, "id": id, "name": base_name, "new": true, "reward": reward})
	return {"new": true, "id": id, "reward": reward, "entry": entry}

# --- queries ----------------------------------------------------------------------------------

func entry(id: String) -> Dictionary:
	if entries.has(id):
		var e: Variant = entries[id]
		if e is Dictionary:
			return e as Dictionary
	return {}

func has_entry(id: String) -> bool:
	return entries.has(id)

func is_new(id: String) -> bool:
	return new_ids.has(id)

func mark_seen(id: String) -> void:
	new_ids.erase(id)

func count() -> int:
	return entries.size()

func scanned_count() -> int:
	var n := 0
	for id_v: Variant in entries:
		var e: Variant = entries[id_v]
		if e is Dictionary and bool((e as Dictionary).get("scanned", false)):
			n += 1
	return n

## Real entries of one kind (e.g. "planet", "flora"). Virtual categories (species/signals/story)
## live in the Logbook and are not part of `entries`.
func entries_of_kind(kind: String) -> Array:
	var out: Array = []
	for id_v: Variant in entries:
		var e_v: Variant = entries[id_v]
		if e_v is Dictionary and str((e_v as Dictionary).get("kind", "")) == kind:
			out.append(e_v)
	return out

## Case-insensitive substring search over entry name, description and where (system name).
## Returns the matching entry dictionaries; an empty query returns every entry.
func search(query: String) -> Array:
	var q := query.strip_edges().to_lower()
	var out: Array = []
	for id_v: Variant in entries:
		var e_v: Variant = entries[id_v]
		if not (e_v is Dictionary):
			continue
		var e: Dictionary = e_v
		if q == "":
			out.append(e)
			continue
		if str(e.get("name", "")).to_lower().find(q) >= 0:
			out.append(e)
			continue
		if str(e.get("desc", "")).to_lower().find(q) >= 0:
			out.append(e)
			continue
		if str(e.get("where", "")).to_lower().find(q) >= 0:
			out.append(e)
			continue
		var facts_v: Variant = e.get("facts", [])
		if facts_v is Array:
			for f_v: Variant in (facts_v as Array):
				if str(f_v).to_lower().find(q) >= 0:
					out.append(e)
					break
	return out

# --- renaming ---------------------------------------------------------------------------------

## Cleans a player-typed name: strips control characters (tabs/newlines become spaces), collapses
## whitespace, trims, clamps to 28 characters. Returns "" when nothing usable remains.
static func clean_name(raw: String) -> String:
	var out := ""
	var pending_space := false
	var count := 0
	var n := raw.length()
	var i := 0
	while i < n and count < MAX_NAME_LEN:
		var code := raw.unicode_at(i)
		i += 1
		var is_ws := code == 32 or code == 9 or code == 10 or code == 13 or code == 11 or code == 12 or code == 0x85 or code == 0xA0
		if code < 32 or code == 127 or (code >= 0x80 and code <= 0x9F):
			if is_ws:
				if count > 0:
					pending_space = true
			continue
		if is_ws:
			if count > 0:
				pending_space = true
			continue
		if pending_space and count < MAX_NAME_LEN:
			out += " "
			count += 1
			pending_space = false
		if count >= MAX_NAME_LEN:
			break
		out += String.chr(code)
		count += 1
	return out.strip_edges()

## Renames a discovery. Returns false for an unknown id or a name that cleans to "".
func rename(id: String, new_name: String) -> bool:
	if not entries.has(id):
		return false
	var cleaned := clean_name(new_name)
	if cleaned == "":
		return false
	var e_v: Variant = entries[id]
	if not (e_v is Dictionary):
		return false
	var e: Dictionary = e_v
	var base := str(e.get("base_name", ""))
	e["name"] = cleaned
	e["named_by_player"] = cleaned != base
	if cleaned != base:
		renamed[id] = cleaned
		new_ids.erase(id)
	else:
		renamed.erase(id)
	Ev.emit("discovery", {"kind": str(e.get("kind", "")), "id": id, "name": cleaned, "new": false, "renamed": true})
	return true

## Renames a star system (shown on the galaxy map / logbook where wired). False when empty.
func rename_system(sid: int, new_name: String) -> bool:
	var cleaned := clean_name(new_name)
	if cleaned == "":
		return false
	var key := str(sid)
	system_names[key] = cleaned
	Ev.emit("system_renamed", {"sid": sid, "name": cleaned})
	return true

## Tolerant setter used by loading / tools: an empty name clears the custom name.
func set_system_name(sid: int, new_name: String) -> void:
	var cleaned := clean_name(new_name)
	var key := str(sid)
	if cleaned == "":
		system_names.erase(key)
	else:
		system_names[key] = cleaned

## Player-chosen system name, or the galaxy's generated name when none was chosen.
func system_name(sid: int) -> String:
	var key := str(sid)
	if system_names.has(key):
		return str(system_names[key])
	var galaxy: Galaxy = null
	var mv: Variant = Game.main
	if mv != null and is_instance_valid(mv):
		var gv: Variant = (mv as Object).get("galaxy")
		if gv is Galaxy:
			galaxy = gv as Galaxy
	if galaxy == null and Game.system is StarSystem:
		galaxy = (Game.system as StarSystem).galaxy
	if galaxy != null and sid >= 0 and sid < galaxy.systems.size():
		return str(galaxy.systems[sid].get("name", "System %d" % sid))
	return "System %d" % sid

func system_name_overridden(sid: int) -> bool:
	return system_names.has(str(sid))

# --- story / signal trail ---------------------------------------------------------------------

func notify(event: String, data: Dictionary = {}) -> bool:
	if signals == null:
		return false
	return signals.notify(event, data)

## Called by Signals when the active step's trigger matched: pays the step reward, advances the
## step machine, toasts the title, emits Ev "story" {step, title, clue, ...} and requests a save.
func complete_story_step(index: int, step: Dictionary) -> bool:
	if index != story_step:
		return false
	var title := str(step.get("title", "Signal"))
	var clue := str(step.get("clue", ""))
	var reward := int(step.get("reward_credits", 0))
	story_step = index + 1
	if reward > 0:
		_pay(reward, "Signal complete: " + title)
	Ev.toast("Signal complete: %s  (+%d cr)" % [title, reward], "good")
	var unlock_v: Variant = step.get("unlock_blueprint", [])
	Ev.emit("story", {
		"step": index,
		"id": str(step.get("id", "")),
		"title": title,
		"clue": clue,
		"reward": reward,
		"unlock_blueprint": unlock_v if unlock_v is Array else [],
	})
	Ev.emit("save_request", {"reason": "story"})
	return true

# --- persistence ------------------------------------------------------------------------------

## Clears all logbook progress for a fresh game (new seed / new campaign). Player-chosen names,
## story progress, entries and local credits reset; the credits provider (if any) is untouched.
func reset() -> void:
	entries.clear()
	renamed.clear()
	system_names.clear()
	new_ids.clear()
	story_step = 0
	credits_earned = 0
	if not credits_provider.is_valid():
		credits = 0
	if signals != null:
		signals.reload()
	Ev.emit("discoveries_loaded", {})

func save_data() -> Dictionary:
	var e_out: Dictionary = {}
	for id_v: Variant in entries:
		var ev: Variant = entries[id_v]
		if not (ev is Dictionary):
			continue
		var e: Dictionary = ev
		var facts_safe: Array = []
		var facts_v: Variant = e.get("facts", [])
		if facts_v is Array:
			for f_v: Variant in (facts_v as Array):
				facts_safe.append(str(f_v))
		var meta_safe: Variant = json_safe(e.get("meta", {}))
		var out_rec := {
			"id": str(e.get("id", id_v)),
			"kind": str(e.get("kind", "")),
			"base_name": str(e.get("base_name", "")),
			"name": str(e.get("name", "")),
			"named_by_player": bool(e.get("named_by_player", false)),
			"desc": str(e.get("desc", "")),
			"facts": facts_safe,
			"where": str(e.get("where", "")),
			"system_id": int(e.get("system_id", -1)),
			"body_id": str(e.get("body_id", "")),
			"first_seen_time": float(e.get("first_seen_time", 0.0)),
			"scanned": bool(e.get("scanned", true)),
			"reward_paid": int(e.get("reward_paid", 0)),
			"meta": meta_safe if meta_safe is Dictionary else {},
		}
		e_out[str(id_v)] = out_rec
	var ren_out: Dictionary = {}
	for k_v: Variant in renamed:
		ren_out[str(k_v)] = str(renamed[k_v])
	var sys_out: Dictionary = {}
	for k2: Variant in system_names:
		sys_out[str(k2)] = str(system_names[k2])
	return {
		"version": SAVE_VERSION,
		"entries": e_out,
		"credits": credits,
		"credits_earned": credits_earned,
		"renamed": ren_out,
		"system_names": sys_out,
		"story": signals.save_state() if signals != null else {"step": story_step},
	}

func load_data(d: Dictionary) -> void:
	entries.clear()
	new_ids.clear()
	renamed.clear()
	system_names.clear()
	story_step = 0
	credits = maxi(0, _to_int(d.get("credits", 0)))
	credits_earned = maxi(0, _to_int(d.get("credits_earned", 0)))
	var ren_v: Variant = d.get("renamed", {})
	if ren_v is Dictionary:
		for k_v: Variant in (ren_v as Dictionary):
			renamed[str(k_v)] = str((ren_v as Dictionary)[k_v])
	var sys_v: Variant = d.get("system_names", {})
	if sys_v is Dictionary:
		for k2: Variant in (sys_v as Dictionary):
			var cleaned := clean_name(str((sys_v as Dictionary)[k2]))
			if cleaned != "":
				system_names[str(k2)] = cleaned
	var ent_v: Variant = d.get("entries", {})
	if ent_v is Dictionary:
		for key_v: Variant in (ent_v as Dictionary):
			var rec_v: Variant = (ent_v as Dictionary)[key_v]
			if not (rec_v is Dictionary):
				continue
			var rec: Dictionary = rec_v
			var id := str(rec.get("id", key_v))
			if id == "":
				continue
			var facts: Array = _clean_strings(rec.get("facts", []))
			if facts.size() > MAX_FACTS:
				facts.resize(MAX_FACTS)
			var meta_v: Variant = rec.get("meta", {})
			var meta_safe: Variant = json_safe(meta_v) if meta_v is Dictionary else {}
			var entry := {
				"id": id,
				"kind": str(rec.get("kind", "generic")),
				"base_name": str(rec.get("base_name", rec.get("name", id))),
				"name": str(rec.get("name", rec.get("base_name", id))),
				"named_by_player": bool(rec.get("named_by_player", false)),
				"desc": str(rec.get("desc", "")),
				"facts": facts,
				"where": str(rec.get("where", "")),
				"system_id": _to_int(rec.get("system_id", -1), -1),
				"body_id": str(rec.get("body_id", "")),
				"first_seen_time": _to_float(rec.get("first_seen_time", 0.0)),
				"scanned": bool(rec.get("scanned", true)),
				"reward_paid": maxi(0, _to_int(rec.get("reward_paid", 0))),
				"meta": meta_safe if meta_safe is Dictionary else {},
			}
			entries[id] = entry
	var story_v: Variant = d.get("story", {})
	if story_v is Dictionary and signals != null:
		signals.load_state(story_v)
	elif signals != null:
		signals.load_state({"step": 0})
	Ev.emit("discoveries_loaded", {"count": entries.size()})

# --- helpers ----------------------------------------------------------------------------------

static func _to_int(v: Variant, default_value: int = 0) -> int:
	if v is int:
		return v
	if v is float:
		if not is_finite(float(v)):
			return default_value
		return int(v)
	if v is String and (v as String).is_valid_int():
		return (v as String).to_int()
	return default_value

static func _to_float(v: Variant, default_value: float = 0.0) -> float:
	if v is float:
		return v if is_finite(float(v)) else default_value
	if v is int:
		return float(v)
	return default_value

static func _clean_strings(v: Variant) -> Array:
	var out: Array = []
	if v is Array:
		for item_v: Variant in (v as Array):
			var s := str(item_v).strip_edges()
			if s != "":
				out.append(s)
	return out

## Converts arbitrary values to JSON-safe ones (vectors -> [x, y], colours -> [r, g, b, a],
## non-finite floats -> 0.0, unknown objects -> null, string dictionary keys only).
static func json_safe(v: Variant) -> Variant:
	match typeof(v):
		TYPE_NIL, TYPE_BOOL, TYPE_INT, TYPE_STRING:
			return v
		TYPE_FLOAT:
			return v if is_finite(float(v)) else 0.0
		TYPE_VECTOR2:
			var p: Vector2 = v
			return [p.x, p.y]
		TYPE_VECTOR2I:
			var pi: Vector2i = v
			return [pi.x, pi.y]
		TYPE_COLOR:
			var c: Color = v
			return [c.r, c.g, c.b, c.a]
		TYPE_ARRAY:
			var arr_out: Array = []
			for item_v: Variant in (v as Array):
				arr_out.append(json_safe(item_v))
			return arr_out
		TYPE_DICTIONARY:
			var dict_out: Dictionary = {}
			for k_v: Variant in (v as Dictionary):
				dict_out[str(k_v)] = json_safe((v as Dictionary)[k_v])
			return dict_out
		_:
			return null
