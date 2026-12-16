class_name Signals
extends RefCounted
## The "signal trail": reads the 7-step main mystery from data/story.json and points the player
## at a real system in the galaxy that matches the active step's hint traits. Step completion
## lives in Discoveries (story_step); this class selects targets, builds hint text and turns
## gameplay notifications ("anomaly_scanned", "system_entered", "poi_scanned", "relic_found",
## "word_learned", "finale") into step completions and rewards.
##
## Story data: DB table "story" -> {title, summary, steps: [{id, title, objective, hint, hint_text,
## trigger {event, match}, clue, reward_credits, unlock_blueprint}]}.

const STORY_TABLE := "story"
const BEYOND_ONE_JUMP_LY := Galaxy.WARP_RANGE_1

var discoveries: Discoveries = null
## Test / tool hooks: inject a galaxy or a current system id without a running main.
var galaxy_override: Galaxy = null
var current_sid_override: int = -1

var _steps: Array = []
var _story_title: String = "The Loom and the Quiet"
var _story_summary: String = ""
var _loaded: bool = false
var _cache_key: String = ""
var _cache_current: Dictionary = {}

# --- data -------------------------------------------------------------------------------------

func _ensure_loaded() -> void:
	if _loaded:
		return
	_loaded = true
	var t: Variant = DB.table(STORY_TABLE)
	var d: Dictionary = t if t is Dictionary else {}
	_story_title = str(d.get("title", _story_title))
	_story_summary = str(d.get("summary", ""))
	var s: Variant = d.get("steps", [])
	_steps = (s as Array) if s is Array else []

func reload() -> void:
	_loaded = false
	_steps = []
	_loaded = false
	_cache_key = ""
	_cache_current = {}

func steps() -> Array:
	_ensure_loaded()
	return _steps

func total() -> int:
	return steps().size()

func story_title() -> String:
	_ensure_loaded()
	return _story_title

func story_summary() -> String:
	_ensure_loaded()
	return _story_summary

func step_at(index: int) -> Dictionary:
	_ensure_loaded()
	if index < 0 or index >= _steps.size():
		return {}
	var v: Variant = _steps[index]
	return v as Dictionary if v is Dictionary else {}

func completed_count() -> int:
	_ensure_loaded()
	var idx := _step_index()
	return clampi(idx, 0, _steps.size())

func is_complete() -> bool:
	_ensure_loaded()
	return _step_index() >= _steps.size()

func _step_index() -> int:
	if discoveries == null:
		return 0
	return clampi(discoveries.story_step, 0, maxi(steps().size(), 0))

# --- galaxy / position context ----------------------------------------------------------------

func _galaxy() -> Galaxy:
	if galaxy_override != null:
		return galaxy_override
	var mv: Variant = Game.main
	if mv != null and is_instance_valid(mv):
		var gv: Variant = (mv as Object).get("galaxy")
		if gv is Galaxy:
			return gv as Galaxy
	if Game.system is StarSystem:
		var g2: Galaxy = (Game.system as StarSystem).galaxy
		if g2 != null:
			return g2
	var pv: Variant = Game.player
	if pv != null and is_instance_valid(pv) and pv.has_method("current_galaxy"):
		var g3: Variant = pv.call("current_galaxy")
		if g3 is Galaxy:
			return g3 as Galaxy
	return null

func current_system_id() -> int:
	if current_sid_override >= 0:
		return current_sid_override
	var pv: Variant = Game.player
	if pv != null and is_instance_valid(pv):
		var sid_v: Variant = (pv as Object).get("system_id")
		if (sid_v is int or sid_v is float) and int(sid_v) >= 0:
			return clampi(int(sid_v), 0, maxi(_galaxy_size() - 1, 0))
	return 0

func _galaxy_size() -> int:
	var g := _galaxy()
	return g.systems.size() if g != null else 0

# --- current signal ---------------------------------------------------------------------------

## {step_index, step, target_system_id, target_name, target_pos, distance_ly, direction, jumps,
##  hint_text, hint_line, completed_count, total, completed}
func current() -> Dictionary:
	_ensure_loaded()
	var total_n := _steps.size()
	var idx := _step_index()
	if discoveries == null or idx >= total_n:
		return {
			"step_index": total_n,
			"step": {},
			"target_system_id": -1,
			"target_name": "",
			"target_pos": Vector2.ZERO,
			"distance_ly": 0.0,
			"direction": "",
			"jumps": 0,
			"hint_text": "",
			"hint_line": "",
			"completed_count": mini(idx, total_n),
			"total": total_n,
			"completed": true,
		}
	var step_v: Variant = _steps[idx]
	var step: Dictionary = step_v if step_v is Dictionary else {}
	var galaxy := _galaxy()
	var cur_sid := current_system_id()
	var key := "%d|%d|%d|%d|%d" % [int(discoveries.story_step), cur_sid, galaxy.visited.size() if galaxy != null else 0, galaxy.seed_value if galaxy != null else 0, idx]
	if _cache_key == key and not _cache_current.is_empty():
		return (_cache_current as Dictionary).duplicate(true)
	var hint_text := str(step.get("hint_text", ""))
	var out := {
		"step_index": idx,
		"step": step,
		"target_system_id": -1,
		"target_name": "",
		"target_pos": Vector2.ZERO,
		"distance_ly": 0.0,
		"direction": "",
		"jumps": 0,
		"hint_text": hint_text,
		"hint_line": "",
		"current_sid": cur_sid,
		"completed_count": mini(idx, total_n),
		"total": total_n,
		"completed": false,
	}
	if galaxy != null and galaxy.systems.size() > 0:
		var target_sid := pick_target(galaxy, step, cur_sid)
		if target_sid >= 0:
			var tgt: Dictionary = galaxy.system(target_sid)
			var tpos: Vector2 = tgt.get("pos", Vector2.ZERO)
			var cur_pos: Vector2 = (galaxy.system(cur_sid).get("pos", Vector2.ZERO) as Vector2) if cur_sid >= 0 and cur_sid < galaxy.systems.size() else Vector2.ZERO
			var dist := cur_pos.distance_to(tpos)
			var dir := _direction(cur_pos, tpos)
			var jumps := maxi(1, int(ceil(dist / BEYOND_ONE_JUMP_LY)))
			var tname := str(tgt.get("name", "Unknown"))
			if discoveries != null:
				tname = discoveries.system_name(target_sid)
			out["target_system_id"] = target_sid
			out["target_name"] = tname
			out["target_pos"] = tpos
			out["distance_ly"] = dist
			out["direction"] = dir
			out["jumps"] = jumps
			var line := "Follow the signal: %s, %d %s" % [hint_text if hint_text != "" else "an unvisited star", jumps, "jump" if jumps == 1 else "jumps"]
			if dir != "":
				line += " " + dir
			out["hint_line"] = line
	_cache_key = key
	_cache_current = out.duplicate(true)
	return out

## "Follow the signal: a star with a Quiet pocket, 2 jumps rimward" (or "" when complete).
func hint_line() -> String:
	var c := current()
	return str(c.get("hint_line", ""))

static func _direction(from_pos: Vector2, to_pos: Vector2) -> String:
	var r_from := from_pos.length()
	var r_to := to_pos.length()
	if r_to > r_from + 8.0:
		return "rimward"
	if r_to < r_from - 8.0:
		return "coreward"
	var da := wrapf(to_pos.angle() - from_pos.angle(), -PI, PI)
	if da > 0.15:
		return "spinward"
	if da < -0.15:
		return "trailing"
	return "rimward" if r_to >= r_from else "coreward"

# --- target selection -------------------------------------------------------------------------

## Deterministic target system for a step: closest matching system to the player, preferring
## unvisited systems and systems beyond one jump, never the current system. Falls back to the
## nearest unvisited system with the hinted faction, then the nearest unvisited system.
func pick_target(galaxy: Galaxy, step: Dictionary, cur_sid: int) -> int:
	if galaxy == null or galaxy.systems.is_empty():
		return -1
	var hint_v: Variant = step.get("hint", {})
	var hint: Dictionary = hint_v if hint_v is Dictionary else {}
	var n := galaxy.systems.size()
	var matched: Array[int] = []
	for sid in n:
		if sid == cur_sid:
			continue
		if matches_system(galaxy, sid, hint):
			matched.append(sid)
	var pool: Array[int] = _narrow(galaxy, matched, cur_sid)
	if pool.is_empty():
		# Fallback 1: nearest unvisited system with the hinted faction.
		var fallback: Array[int] = []
		var want_faction := ""
		if hint.has("faction"):
			var fv: Variant = hint["faction"]
			if fv is Array and not (fv as Array).is_empty():
				want_faction = str((fv as Array)[0])
			else:
				want_faction = str(fv)
		if want_faction != "" and want_faction != "none":
			for sid2 in n:
				if sid2 == cur_sid:
					continue
				if str(galaxy.systems[sid2].get("faction", "")) == want_faction:
					fallback.append(sid2)
		if not fallback.is_empty():
			pool = _narrow(galaxy, fallback, cur_sid)
		if pool.is_empty():
			# Fallback 2: nearest unvisited system (any), never the current one.
			var any_unvisited: Array[int] = []
			for sid3 in n:
				if sid3 == cur_sid:
					continue
				if not galaxy.is_visited(sid3):
					any_unvisited.append(sid3)
			if not any_unvisited.is_empty():
				pool = _narrow(galaxy, any_unvisited, cur_sid)
			elif n > 1:
				var all_other: Array[int] = []
				for sid4 in n:
					if sid4 != cur_sid:
						all_other.append(sid4)
				pool = _narrow(galaxy, all_other, cur_sid)
	if pool.is_empty():
		return -1
	# Nearest to the player (ties -> lower id), already narrowed.
	var origin: Vector2 = galaxy.system(cur_sid).get("pos", Vector2.ZERO) if cur_sid >= 0 and cur_sid < n else Vector2.ZERO
	var best := -1
	var best_d := INF
	for sid5 in pool:
		var d: float = (galaxy.systems[sid5].get("pos", Vector2.ZERO) as Vector2).distance_squared_to(origin)
		if d < best_d - 0.0001 or (absf(d - best_d) <= 0.0001 and (best < 0 or sid5 < best)):
			best_d = d
			best = sid5
	return best

func _narrow(galaxy: Galaxy, ids: Array[int], cur_sid: int) -> Array[int]:
	if ids.is_empty():
		return []
	var unvisited: Array[int] = []
	for sid in ids:
		if not galaxy.is_visited(sid):
			unvisited.append(sid)
	var base: Array[int] = unvisited if not unvisited.is_empty() else ids
	var origin: Vector2 = galaxy.system(cur_sid).get("pos", Vector2.ZERO) if cur_sid >= 0 and cur_sid < galaxy.systems.size() else Vector2.ZERO
	var beyond: Array[int] = []
	for sid2 in base:
		if (galaxy.systems[sid2].get("pos", Vector2.ZERO) as Vector2).distance_to(origin) > BEYOND_ONE_JUMP_LY:
			beyond.append(sid2)
	if not beyond.is_empty():
		return beyond
	return base

## True when a system's generated traits satisfy a step hint. Supported trait keys:
## faction, faction_not, twist, danger_min, danger_max, rim_min, rim_max, has_station,
## anomaly_kind, planet_biome, ruin.
func matches_system(galaxy: Galaxy, sid: int, hint: Dictionary) -> bool:
	if galaxy == null or sid < 0 or sid >= galaxy.systems.size():
		return false
	if hint.is_empty():
		return true
	var sys: Dictionary = galaxy.systems[sid]
	if hint.has("faction"):
		var fv: Variant = hint["faction"]
		var fac := str(sys.get("faction", "none"))
		if fv is Array:
			if not (fv as Array).has(fac):
				return false
		elif str(fv) != fac:
			return false
	if hint.has("faction_not"):
		if str(sys.get("faction", "none")) == str(hint["faction_not"]):
			return false
	if hint.has("twist"):
		if str(sys.get("twist", "")) != str(hint["twist"]):
			return false
	if hint.has("danger_min"):
		if float(sys.get("danger", 0.0)) < float(hint["danger_min"]):
			return false
	if hint.has("danger_max"):
		if float(sys.get("danger", 0.0)) > float(hint["danger_max"]):
			return false
	var pos: Vector2 = sys.get("pos", Vector2.ZERO)
	if hint.has("rim_min"):
		if pos.length() < float(hint["rim_min"]):
			return false
	if hint.has("rim_max"):
		if pos.length() > float(hint["rim_max"]):
			return false
	if hint.has("has_station"):
		if bool(sys.get("has_station", false)) != bool(hint["has_station"]):
			return false
	var need_details := hint.has("anomaly_kind") or hint.has("planet_biome") or hint.has("ruin")
	if not need_details:
		return true
	var det: Dictionary = galaxy.system_details(sid)
	if hint.has("anomaly_kind"):
		var want_ak := str(hint["anomaly_kind"])
		var found_ak := false
		var anomalies: Array = det.get("anomalies", [])
		for a_v: Variant in anomalies:
			if a_v is Dictionary and str((a_v as Dictionary).get("kind", "")) == want_ak:
				found_ak = true
				break
		if not found_ak:
			return false
	if hint.has("planet_biome"):
		var want_b := str(hint["planet_biome"])
		var found_b := false
		var planets: Array = det.get("planets", [])
		for p_v: Variant in planets:
			if p_v is Dictionary and str((p_v as Dictionary).get("biome", "")) == want_b:
				found_b = true
				break
		if not found_b:
			return false
	if hint.has("ruin"):
		if not bool(hint["ruin"]) or not _details_have_poi(det, "ruins"):
			return false
	return true

func _details_have_poi(det: Dictionary, poi_kind: String) -> bool:
	var planets: Array = det.get("planets", [])
	for p_v: Variant in planets:
		if not (p_v is Dictionary):
			continue
		var p: Dictionary = p_v
		var pois := Poi.generate(int(p.get("seed_value", 0)), float(p.get("radius", 9000.0)), Vector2.ZERO, str(p.get("biome", "")))
		for poi_v: Variant in pois:
			if poi_v is Dictionary and str((poi_v as Dictionary).get("kind", "")) == poi_kind:
				return true
		var moons: Array = p.get("moons", [])
		for m_v: Variant in moons:
			if not (m_v is Dictionary):
				continue
			var m: Dictionary = m_v
			var mpois := Poi.generate(int(m.get("seed_value", 0)), float(m.get("radius", 3200.0)), Vector2.ZERO, str(m.get("biome", "")))
			for mpoi_v: Variant in mpois:
				if mpoi_v is Dictionary and str((mpoi_v as Dictionary).get("kind", "")) == poi_kind:
					return true
	return false

# --- notifications / step completion ----------------------------------------------------------

## Called by the Scanner / Discoveries (and tests) when the player does something:
## "anomaly_scanned" {kind}, "system_entered" {twist, sid}, "poi_scanned" {kind},
## "relic_found", "word_learned", "finale". Completes the active step (paying its reward and
## emitting "story") when the step's trigger matches. Returns true when a step completed.
func notify(event: String, data: Dictionary = {}) -> bool:
	_ensure_loaded()
	if discoveries == null or event == "":
		return false
	var idx := _step_index()
	if idx < 0 or idx >= _steps.size():
		return false
	var step_v: Variant = _steps[idx]
	if not (step_v is Dictionary):
		return false
	var step: Dictionary = step_v
	var trig_v: Variant = step.get("trigger", {})
	var trig: Dictionary = trig_v if trig_v is Dictionary else {}
	if str(trig.get("event", "")) != event:
		return false
	var match_v: Variant = trig.get("match", {})
	if match_v is Dictionary:
		var m: Dictionary = match_v
		for k_v: Variant in m:
			var key := str(k_v)
			if not data.has(key):
				return false
			if not _loose_eq(data[key], m[k_v]):
				return false
	var completed := discoveries.complete_story_step(idx, step)
	if completed:
		_cache_key = ""
	return completed

static func _loose_eq(a: Variant, b: Variant) -> bool:
	if (a is int or a is float) and (b is int or b is float):
		return is_equal_approx(float(a), float(b))
	return str(a) == str(b)

# --- persistence ------------------------------------------------------------------------------

func save_state() -> Dictionary:
	return {
		"step": int(discoveries.story_step if discoveries != null else 0),
		"completed": completed_count(),
	}

func load_state(d: Dictionary) -> void:
	if discoveries == null:
		return
	var sv: Variant = d.get("step", 0)
	var s := 0
	if sv is int or sv is float:
		s = int(sv)
	discoveries.story_step = clampi(s, 0, maxi(steps().size(), 0))
	_cache_key = ""
