class_name Scanner
extends Node
## Discovery scanner. Selects the best scannable target at 5 Hz depending on the player mode
## (PILOT/DRONE: in front of the ship within sensor range; ON_FOOT: nearby flora, creatures, ore
## tiles, ruin glyphs / POI markers, and the planet itself), runs a 0.7 s scan channel when the
## player presses `scan` (R, handled by Player), registers completed scans in Discoveries, fires
## the story notifications and opens the NamePrompt modal for first-of-kind discoveries.
##
## Owned/created by main.gd (pausable). HUD contract:
##   current: {id, kind, base_name, name, desc, facts, pos, distance, is_new, scanned, label,
##             reward, meta}   (empty Dictionary when there is no target)
##   scanning: bool, scan_progress: float 0..1, hover_progress: float 0..1 (alias), scan_id: String

const SCAN_TIME := 0.7
const REFRESH_INTERVAL := 0.2
const PROMPT_KINDS: Array[String] = ["planet", "moon", "star", "station", "wreck", "anomaly", "flora", "creature"]

var discoveries: Discoveries = null
## Public flag set by tests / tools: skip the NamePrompt modal and keep generated names.
var auto_name: bool = false
## HUD contract (empty when no target).
var current: Dictionary = {}
var scanning: bool = false
var scan_progress: float = 0.0
var hover_progress: float = 0.0
var scan_id: String = ""
var channel_time: float = SCAN_TIME

## Test / tool hooks for on-foot scanning without a planet-side character:
## set debug_foot_pos to a world position, debug_foot_planet to a Planet node (optional) and
## debug_foot_surface = true to enable flora/creature/tile/POI scanning there.
var debug_foot_pos: Variant = null
var debug_foot_planet: Node2D = null
var debug_foot_surface: bool = false

var _candidate: Dictionary = {}
var _refresh_acc: float = 0.0
var _last_sys_sid: int = -1
var _last_galaxy_key: int = 0

func _ready() -> void:
	# Inherit the main node's process mode (pausable); never runs while a screen pauses the tree.
	_resolve_discoveries()

func _resolve_discoveries() -> Discoveries:
	if discoveries != null:
		return discoveries
	var mv: Variant = Game.main
	if mv != null and is_instance_valid(mv):
		var dv: Variant = (mv as Object).get("discoveries")
		if dv is Discoveries:
			discoveries = dv as Discoveries
			return discoveries
	for k_v: Variant in Save.providers.keys():
		var pv: Variant = Save.providers[k_v]
		if pv is Discoveries and is_instance_valid(pv):
			discoveries = pv as Discoveries
			return discoveries
	return null

func _active() -> bool:
	var mode: int = Game.player_mode
	if mode != C.PM_PILOT and mode != C.PM_ON_FOOT and mode != C.PM_DRONE:
		return false
	var pv: Variant = Game.player
	if pv == null or not is_instance_valid(pv):
		return false
	if pv is Player:
		var pl := pv as Player
		if pl.state == Player.State.DEAD or pl.state == Player.State.WARPING or pl.state == Player.State.MENU or pl.state == Player.State.BUILDER:
			return false
		if pl.is_warping():
			return false
	return true

func _physics_process(delta: float) -> void:
	var disc := _resolve_discoveries()
	if disc == null or not _active():
		if not current.is_empty():
			_clear_target()
		elif scanning:
			cancel_scan()
		return
	_refresh_acc += delta
	if _refresh_acc >= REFRESH_INTERVAL:
		_refresh_acc = fmod(_refresh_acc, REFRESH_INTERVAL)
		_refresh_target()
		_check_system_entered()
	if scanning:
		if current.is_empty() or str(current.get("id", "")) != scan_id:
			cancel_scan()
			return
		scan_progress = clampf(scan_progress + delta / maxf(channel_time, 0.05), 0.0, 1.0)
		hover_progress = scan_progress
		if scan_progress >= 1.0:
			_finish_scan()

# --- public controls --------------------------------------------------------------------------

## Starts the 0.7 s scan channel on the current target (the `scan` action calls this).
func request_scan() -> bool:
	if scanning or current.is_empty() or discoveries == null:
		return false
	scanning = true
	scan_progress = 0.0
	hover_progress = 0.0
	scan_id = str(current.get("id", ""))
	Ev.emit("scan_started", {"id": scan_id})
	return true

func cancel_scan() -> void:
	if not scanning:
		return
	var id := scan_id
	scanning = false
	scan_progress = 0.0
	hover_progress = 0.0
	scan_id = ""
	Ev.emit("scan_cancelled", {"id": id})

## Forces an immediate target refresh (tests / mode changes).
func refresh_now() -> void:
	_refresh_acc = 0.0
	_refresh_target()

# --- target selection -------------------------------------------------------------------------

func _refresh_target() -> void:
	var sys := Game.system as StarSystem
	var galaxy: Galaxy = sys.galaxy if sys != null else null
	var mode: int = Game.player_mode
	var pool: Array[Dictionary] = []
	if mode == C.PM_ON_FOOT:
		pool = _foot_candidates(sys, galaxy)
	else:
		pool = _pilot_candidates(sys, galaxy)
	var best: Dictionary = {}
	var best_score := INF
	for cand: Dictionary in pool:
		var sc := float(cand.get("score", INF))
		var d := float(cand.get("distance", INF))
		if sc < best_score - 0.0001:
			best_score = sc
			best = cand
		elif absf(sc - best_score) <= 0.0001:
			var bd := float(best.get("distance", INF))
			if d < bd - 0.0001 or (absf(d - bd) <= 0.0001 and str(cand.get("id", "")) < str(best.get("id", ""))):
				best = cand
	_apply_candidate(best, sys, galaxy)

func _pilot_candidates(sys: StarSystem, galaxy: Galaxy) -> Array[Dictionary]:
	var pv: Variant = Game.player
	if pv == null or not is_instance_valid(pv):
		return []
	var vv: Variant = (pv as Object).get("vessel")
	if not (vv is Vessel) or not is_instance_valid(vv):
		return []
	var v := vv as Vessel
	if v.is_queued_for_deletion() or v.design == null:
		return []
	var from := Targeting.center(v)
	var forward := Vector2.RIGHT.rotated(v.global_rotation)
	var sensor := maxf(float(v.stats.get("sensor_range", 0.0)), ScanTargets.MIN_SENSOR_RANGE)
	return ScanTargets.pilot_candidates(sys, galaxy, from, forward, sensor, v, discoveries)

func _foot_candidates(sys: StarSystem, galaxy: Galaxy) -> Array[Dictionary]:
	if sys == null:
		return []
	var pos := Vector2.ZERO
	var planet_entry: Dictionary = {}
	var on_surface := false
	if debug_foot_pos is Vector2:
		pos = debug_foot_pos
		on_surface = debug_foot_surface
		planet_entry = ScanTargets.find_foot_planet(sys, pos, debug_foot_planet)
	else:
		var pv: Variant = Game.player
		if pv == null or not is_instance_valid(pv):
			return []
		var cv: Variant = (pv as Object).get("character")
		if cv == null or not is_instance_valid(cv):
			var onfoot_v: Variant = (pv as Object).get("onfoot")
			if onfoot_v != null and is_instance_valid(onfoot_v):
				cv = (onfoot_v as Object).get("character")
		if cv == null or not is_instance_valid(cv):
			return []
		var ch := cv as Character
		pos = ch.world_pos() if ch.has_method("world_pos") else ch.global_position
		var vessel: Variant = ch.vessel
		if vessel == null:
			# Standing on a planet surface (external character).
			on_surface = true
			planet_entry = ScanTargets.find_foot_planet(sys, pos)
		else:
			on_surface = false
			var prefer: Variant = null
			var lp: Variant = (pv as Object).get("_landed_planet")
			if lp != null and is_instance_valid(lp) and lp is Node2D:
				prefer = lp
			else:
				var ap: Variant = (pv as Object).get("_atmo_planet")
				if ap != null and is_instance_valid(ap) and ap is Node2D:
					prefer = ap
			planet_entry = ScanTargets.find_foot_planet(sys, pos, prefer as Node2D)
			if planet_entry.is_empty() and vessel is Vessel and is_instance_valid(vessel):
				var vv := vessel as Vessel
				var near := sys.nearest_body(Targeting.center(vv), 2500.0)
				if not near.is_empty():
					var node_v: Variant = near.get("node", null)
					if node_v != null and is_instance_valid(node_v):
						planet_entry = ScanTargets.find_foot_planet(sys, pos, node_v as Node2D)
	var mouse_world := pos
	if Game.camera != null and is_instance_valid(Game.camera):
		mouse_world = Game.world_mouse()
	return ScanTargets.foot_candidates(sys, planet_entry, pos, mouse_world, on_surface, discoveries)

func _apply_candidate(cand: Dictionary, sys: StarSystem, galaxy: Galaxy) -> void:
	if discoveries == null:
		return
	if cand.is_empty():
		_clear_target()
		return
	var cid := str(cand.get("id", ""))
	if not current.is_empty() and str(current.get("id", "")) == cid:
		# Same target: keep the channel alive, refresh distance / name / scanned state.
		_candidate = cand
		var target := ScanTargets.build_target(cand, sys, galaxy, discoveries)
		var entry := discoveries.entry(cid)
		current["distance"] = float(cand.get("distance", 0.0))
		current["pos"] = target.get("pos", cand.get("pos", Vector2.ZERO))
		if not entry.is_empty():
			current["name"] = str(entry.get("name", target.get("base_name", "")))
			current["scanned"] = true
			current["is_new"] = false
			current["label"] = "%s ✓" % str(current["name"])
		return
	if scanning:
		cancel_scan()
	_candidate = cand
	var built := ScanTargets.build_target(cand, sys, galaxy, discoveries)
	current = _make_current(cand, built)

func _make_current(cand: Dictionary, target: Dictionary) -> Dictionary:
	var id := str(target.get("id", ""))
	var entry := discoveries.entry(id) if discoveries != null else {}
	var scanned := not entry.is_empty()
	var disp := str(entry.get("name", target.get("base_name", ""))) if scanned else str(target.get("base_name", ""))
	var label := ("%s ✓" % disp) if scanned else ("Scan %s" % disp)
	return {
		"id": id,
		"kind": str(target.get("kind", "")),
		"base_name": str(target.get("base_name", "")),
		"name": disp,
		"desc": str(target.get("desc", "")),
		"facts": target.get("facts", []),
		"pos": target.get("pos", cand.get("pos", Vector2.ZERO)),
		"distance": float(cand.get("distance", 0.0)),
		"is_new": not scanned,
		"scanned": scanned,
		"label": label,
		"reward": int(target.get("reward", 0)),
		"meta": target.get("meta", {}),
	}

func _clear_target() -> void:
	if scanning:
		cancel_scan()
	current = {}
	_candidate = {}

# --- completing a scan ------------------------------------------------------------------------

func _finish_scan() -> void:
	var id := scan_id
	var cand := _candidate
	scanning = false
	scan_progress = 0.0
	hover_progress = 0.0
	scan_id = ""
	if discoveries == null or cand.is_empty():
		return
	var sys := Game.system as StarSystem
	var galaxy: Galaxy = sys.galaxy if sys != null else null
	var target := ScanTargets.build_target(cand, sys, galaxy, discoveries)
	var result := discoveries.register_scan(target)
	Ev.emit("scan_completed", {"id": id, "new": bool(result.get("new", false))})
	# Story hooks (every completed scan, so re-scanning a known ruin can still advance a step).
	var events := ScanTargets.notification_events(target, sys, galaxy)
	for ev_v: Variant in events:
		if ev_v is Array and (ev_v as Array).size() >= 2:
			var pair: Array = ev_v
			discoveries.notify(str(pair[0]), pair[1] if pair[1] is Dictionary else {})
	if bool(result.get("new", false)) and PROMPT_KINDS.has(str(target.get("kind", ""))):
		var entry := discoveries.entry(id)
		if not entry.is_empty() and not bool(entry.get("named_by_player", false)):
			_open_name_prompt(id, str(entry.get("name", target.get("base_name", ""))))
	# Refresh the current target so its label flips to "<name> ✓".
	_refresh_target()

func _open_name_prompt(id: String, generated: String) -> void:
	if auto_name:
		return
	if DisplayServer.get_name() == "headless":
		return
	if not is_inside_tree():
		return
	var tree := get_tree()
	if tree == null or tree.paused:
		return
	var ui_v: Variant = Game.ui
	if ui_v == null or not is_instance_valid(ui_v):
		return
	var host: Node = (ui_v as Node).get_parent()
	if host == null or not is_instance_valid(host) or not host.is_inside_tree():
		host = ui_v as Node
	if host == null or not is_inside_tree():
		return
	var np := NamePrompt.new()
	np.configure(id, generated, discoveries)
	host.add_child(np)

# --- story: system entered --------------------------------------------------------------------

func _check_system_entered() -> void:
	if discoveries == null:
		return
	var sys := Game.system as StarSystem
	if sys == null or sys.galaxy == null:
		_last_sys_sid = -1
		return
	var sid := sys.sid
	if sid == _last_sys_sid:
		return
	_last_sys_sid = sid
	var galaxy := sys.galaxy
	if sid < 0 or sid >= galaxy.systems.size():
		return
	var s: Dictionary = galaxy.systems[sid]
	discoveries.notify("system_entered", {
		"sid": sid,
		"twist": str(s.get("twist", "")),
		"faction": str(s.get("faction", "none")),
		"danger": float(s.get("danger", 0.0)),
		"system": discoveries.system_name(sid),
	})
