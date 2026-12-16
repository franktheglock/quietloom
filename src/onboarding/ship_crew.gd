class_name ShipCrew
extends Node
## Named ship crew roster + living crew aboard + role perks.
##   PILOT      sets a course to the navigation waypoint and flies the ship there automatically
##   GUNNER     auto-fires your bound weapons at hostile ships in range
##   ENGINEER   slowly repairs damaged hull parts of your ship
##   MEDIC      heals you while on foot aboard your ship
##   SCAVENGER  +25% loot from crates and scrapped wrecks
## Save provider: "ship_crew".

const SAVE_KEY := "ship_crew"

const ROLES: Dictionary = {
	"pilot": {
		"id": "pilot", "title": "Pilot", "cost": 180, "color": Color(0.50, 0.73, 0.92, 1.0),
		"names": ["Rook Callis", "Ivy Sarn", "Dax Mercer"],
		"summary": "Autopilot: set a waypoint (T then B) and the ship flies itself there.",
		"perk": "Auto-flight to any navigation waypoint",
	},
	"gunner": {
		"id": "gunner", "title": "Gunner", "cost": 220, "color": Color(1.0, 0.416, 0.361, 1.0),
		"names": ["Vesna Holt", "Bram Tallow", "Ossa Vane"],
		"summary": "Auto-fires your bound turrets at hostile ships in range while you fly.",
		"perk": "Automatic turret fire at hostile ships",
	},
	"engineer": {
		"id": "engineer", "title": "Engineer", "cost": 200, "color": Color(0.91, 0.584, 0.18, 1.0),
		"names": ["Mira Sol", "Tarn Ives", "Pella Quist"],
		"summary": "Continuously repairs damaged hull parts of your ship.",
		"perk": "Hull self-repair (+1.6 hp/s)",
	},
	"medic": {
		"id": "medic", "title": "Medic", "cost": 160, "color": Color(0.50, 0.88, 0.63, 1.0),
		"names": ["Yuki Ren", "Grey Anthem", "Sefa Orr"],
		"summary": "Heals you on foot while you are aboard your ship.",
		"perk": "On-foot healing (+2 hp/s)",
	},
	"scavenger": {
		"id": "scavenger", "title": "Scavenger", "cost": 170, "color": Color(0.95, 0.87, 0.63, 1.0),
		"names": ["Kael Ryn", "Dax Corrow", "Juno Pell"],
		"summary": "+25% extra loot from searched crates and scrapped wrecks.",
		"perk": "Salvage yield +25%",
	},
}

const ROLE_ORDER: Array[String] = ["pilot", "gunner", "engineer", "medic", "scavenger"]
const ENGINEER_REPAIR_RATE := 1.6
const MEDIC_HEAL_RATE := 2.0
const SCAVENGER_MULT := 1.25
const GUNNER_RANGE := 950.0
const AUTOPILOT_ARRIVE_DIST := 46.0

var assigned: Dictionary = {}        # role -> {role, name, title, color}
var _crew_nodes: Dictionary = {}     # role -> Character
var _host: Vessel = null
var _sync_t: float = 0.0
var _gunner_target: Vessel = null
var _gunner_enabled: bool = true
var _auto_aim_set: bool = false

# Autopilot / pilot perk.
var _has_destination: bool = false
var _destination: Vector2 = Vector2.ZERO
var _dest_label: String = ""
var _autopilot_off: bool = false
var autopilot_engaged_once: bool = false

func _ready() -> void:
	Save.register(self, SAVE_KEY)
	Ev.on("waypoint_set", _on_waypoint_set)
	Ev.on("player_respawned", _on_player_respawned)
	Ev.on("vessel_spawned", _on_vessel_spawned)

func _exit_tree() -> void:
	Ev.off("waypoint_set", _on_waypoint_set)
	Ev.off("player_respawned", _on_player_respawned)
	Ev.off("vessel_spawned", _on_vessel_spawned)
	_clear_crew_nodes()

func _player() -> Player:
	if Game.player != null and is_instance_valid(Game.player) and Game.player is Player:
		return Game.player as Player
	return null

# --- roster -----------------------------------------------------------------------------------

func reset() -> void:
	assigned.clear()
	_clear_crew_nodes()
	_has_destination = false
	_destination = Vector2.ZERO
	_dest_label = ""
	_autopilot_off = false
	_gunner_target = null
	_clear_gunner_meta()
	Ev.emit("crew_roster_changed", {"assigned": []})

func role_ids() -> Array[String]:
	return ROLE_ORDER.duplicate()

func role_info(role_id: String) -> Dictionary:
	var v: Variant = ROLES.get(role_id, {})
	return v as Dictionary if v is Dictionary else {}

func role_title(role_id: String) -> String:
	return str(role_info(role_id).get("title", role_id.capitalize()))

func role_cost(role_id: String) -> int:
	return int(role_info(role_id).get("cost", 200))

func role_color(role_id: String) -> Color:
	var c_v: Variant = role_info(role_id).get("color", Color(1.0, 0.70, 0.28, 1.0))
	return c_v as Color if c_v is Color else Color(1.0, 0.70, 0.28, 1.0)

func has_role(role_id: String) -> bool:
	return assigned.has(role_id)

func member(role_id: String) -> Dictionary:
	var v: Variant = assigned.get(role_id, {})
	return v as Dictionary if v is Dictionary else {}

## List of assigned crew dictionaries, ordered by role priority.
func assigned_list() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for rid: String in ROLE_ORDER:
		if assigned.has(rid):
			out.append((assigned[rid] as Dictionary).duplicate())
	return out

func hire_role(role_id: String, inv: Inventory = null) -> bool:
	if assigned.has(role_id) or not ROLES.has(role_id):
		return false
	var info := role_info(role_id)
	var cost := int(info.get("cost", 200))
	# A null wallet means a granted/free hire (tutorial reward, tests); normal hiring always
	# passes the player's Inventory so the cost is deducted.
	if inv != null and not Game.is_creative():
		if not inv.spend_credits(cost):
			return false
	_grant_member(role_id)
	return true

func grant_role_free(role_id: String) -> bool:
	if assigned.has(role_id) or not ROLES.has(role_id):
		return false
	_grant_member(role_id)
	return true

func _grant_member(role_id: String) -> void:
	var info := role_info(role_id)
	var names: Array = info.get("names", [role_title(role_id)])
	var pick := str(names[assigned.size() % maxi(names.size(), 1)])
	assigned[role_id] = {
		"role": role_id,
		"name": pick,
		"title": str(info.get("title", role_id.capitalize())),
		"color": role_color(role_id),
	}
	_sync_crew(true)
	Ev.emit("crew_hired", {"role": role_id, "name": pick})
	Ev.emit("crew_roster_changed", {"assigned": assigned_list()})
	Ev.toast("%s joined as %s — %s" % [pick, role_title(role_id), str(info.get("perk", ""))], "good")

func fire_role(role_id: String) -> void:
	if not assigned.has(role_id):
		return
	assigned.erase(role_id)
	_remove_crew_node(role_id)
	if role_id == "pilot":
		cancel_autopilot("")
	if role_id == "gunner":
		_clear_gunner_meta()
	Ev.emit("crew_roster_changed", {"assigned": assigned_list()})

# --- onboard characters -----------------------------------------------------------------------

func _clear_crew_nodes() -> void:
	for r_v: Variant in _crew_nodes.keys():
		var c_v: Variant = _crew_nodes[r_v]
		if c_v is Character and is_instance_valid(c_v) and not (c_v as Node).is_queued_for_deletion():
			(c_v as Node).queue_free()
	_crew_nodes.clear()
	_host = null

func _remove_crew_node(role_id: String) -> void:
	if not _crew_nodes.has(role_id):
		return
	var c_v: Variant = _crew_nodes[role_id]
	if c_v is Character and is_instance_valid(c_v) and not (c_v as Node).is_queued_for_deletion():
		(c_v as Node).queue_free()
	_crew_nodes.erase(role_id)

func _on_vessel_spawned(data: Dictionary) -> void:
	var p := _player()
	if p == null:
		return
	var v_v: Variant = data.get("vessel", null)
	if v_v is Vessel and p.vessel != null and v_v == p.vessel:
		_sync_crew(true)

func _on_player_respawned(_d: Dictionary) -> void:
	_host = null
	_clear_crew_nodes()
	_clear_gunner_meta()
	_has_destination = false
	_autopilot_off = false

func _sync_crew(force: bool = false) -> void:
	var p := _player()
	if p == null:
		return
	var v: Vessel = p.vessel if p.vessel != null and is_instance_valid(p.vessel) and not p.vessel.is_queued_for_deletion() else null
	if v != _host:
		_clear_crew_nodes()
		_host = v
	if _host == null:
		return
	var inter: ShipInterior = _host.get_interior()
	if inter == null:
		return
	# Drop nodes that are no longer wanted / valid.
	for role_v: Variant in _crew_nodes.keys():
		var rid := str(role_v)
		var c_v: Variant = _crew_nodes[role_v]
		if not assigned.has(rid) or not is_instance_valid(c_v) or (c_v as Node).get_parent() != _host:
			_remove_crew_node(rid)
	for rid2: String in ROLE_ORDER:
		if not assigned.has(rid2):
			continue
		if _crew_nodes.has(rid2):
			var existing: Variant = _crew_nodes[rid2]
			if existing is Character and is_instance_valid(existing):
				continue
		var info: Dictionary = assigned[rid2]
		var post := role_post(inter, rid2)
		var c := Character.new()
		c.name = "Crew_" + rid2
		c.setup("civilian", C.TEAM_PLAYER, _host, post)
		c.facing = PI if rid2 == "pilot" else 0.0
		c.set_meta("crew_role", rid2)
		c.set_meta("crew_name", str(info.get("name", "Crew")))
		_crew_nodes[rid2] = c

func _walkable_near(inter: ShipInterior, p: Vector2) -> Vector2:
	if p.is_finite():
		var t := Vector2i(int(floor(p.x / float(C.ITILE))), int(floor(p.y / float(C.ITILE))))
		for ring in 5:
			for dy in range(-ring, ring + 1):
				for dx in range(-ring, ring + 1):
					if maxi(absi(dx), absi(dy)) != ring:
						continue
					var tt := t + Vector2i(dx, dy)
					if inter.is_walkable(tt) and inter.prop_kind_at(tt) == "":
						return Vector2((float(tt.x) + 0.5) * float(C.ITILE), (float(tt.y) + 0.5) * float(C.ITILE))
	if not inter.rooms.is_empty():
		var first_v: Variant = inter.rooms.values()[0]
		if first_v is Dictionary:
			var c_v: Variant = (first_v as Dictionary).get("center", Vector2.ZERO)
			if c_v is Vector2:
				return c_v as Vector2
	return Vector2(16.0, 16.0)

func _prop_pos(inter: ShipInterior, kind: String) -> Variant:
	for p_v: Variant in inter.props:
		if p_v is Dictionary and str((p_v as Dictionary).get("kind", "")) == kind:
			return Hacking.prop_tile_center(p_v as Dictionary)
	return null

func _room_center_of_type(inter: ShipInterior, rtype: String) -> Variant:
	for rid_v: Variant in inter.rooms:
		var room: Dictionary = inter.rooms[rid_v]
		if str(room.get("type", "")) == rtype:
			var c_v: Variant = room.get("center", null)
			if c_v is Vector2:
				return c_v
	return null

## Where a crew role stands inside `inter`: pilot/gunner around the helm, engineer at the reactor
## core, medic by a medbed / medbay, scavenger in a cargo hold.
func role_post(inter: ShipInterior, role_id: String) -> Vector2:
	var anchor: Variant = null
	match role_id:
		"pilot":
			anchor = _prop_pos(inter, "prop_helm")
			if anchor is Vector2:
				return _walkable_near(inter, (anchor as Vector2) + Vector2(-10.0, 10.0))
		"gunner":
			anchor = _prop_pos(inter, "prop_helm")
			if anchor is Vector2:
				return _walkable_near(inter, (anchor as Vector2) + Vector2(12.0, -12.0))
		"engineer":
			anchor = _prop_pos(inter, "prop_core")
			if anchor is Vector2:
				return _walkable_near(inter, (anchor as Vector2) + Vector2(7.0, 6.0))
			anchor = _room_center_of_type(inter, "reactor")
		"medic":
			anchor = _prop_pos(inter, "prop_medbed")
			if anchor is Vector2:
				return _walkable_near(inter, (anchor as Vector2) + Vector2(6.0, 6.0))
			anchor = _room_center_of_type(inter, "medbay")
		"scavenger":
			anchor = _prop_pos(inter, "prop_crate")
			if anchor is Vector2:
				return _walkable_near(inter, (anchor as Vector2) + Vector2(0.0, 7.0))
			anchor = _room_center_of_type(inter, "cargo")
		_:
			anchor = _prop_pos(inter, "prop_helm")
	if anchor is Vector2:
		return _walkable_near(inter, anchor as Vector2)
	return _walkable_near(inter, Vector2.ZERO)

## Nearest friendly crew member to `local_pos` in `inter` (for the F talk prompt).
func crew_near(inter: ShipInterior, local_pos: Vector2, radius: float) -> Dictionary:
	if inter == null or _host == null or inter.vessel != _host:
		return {}
	var best := {}
	var best_d := radius
	for role_v: Variant in _crew_nodes:
		var rid := str(role_v)
		var c_v: Variant = _crew_nodes[role_v]
		if not (c_v is Character) or not is_instance_valid(c_v):
			continue
		var c: Character = c_v as Character
		if c.vessel != inter.vessel or not c.alive:
			continue
		var d: float = c.interior_pos.distance_to(local_pos)
		if d <= best_d:
			best_d = d
			var info: Dictionary = member(rid)
			best = {"role": rid, "name": str(info.get("name", "Crew")), "title": str(info.get("title", rid.capitalize())), "character": c, "pos": c.interior_pos}
	return best

func crew_world_positions() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for role_v: Variant in _crew_nodes:
		var c_v: Variant = _crew_nodes[role_v]
		if c_v is Character and is_instance_valid(c_v):
			var c: Character = c_v as Character
			if c.alive:
				out.append({"role": str(role_v), "name": str(c.get_meta("crew_name", "Crew")), "pos": c.interior_pos})
	return out

## F talk interaction: pilot toggles autopilot, gunner toggles auto-fire, others report their perk.
func talk_to(role_id: String) -> String:
	if not assigned.has(role_id):
		return ""
	var info: Dictionary = assigned[role_id]
	var nm := str(info.get("name", "Crew"))
	var msg := ""
	match role_id:
		"pilot":
			if not has_custom_destination():
				msg = "%s (%s): Set a waypoint on the tactical map (T, then B) and I'll fly us there." % [nm, role_title(role_id)]
			elif autopilot_active():
				_autopilot_off = true
				msg = "%s: Autopilot paused — taking the stick." % nm
			else:
				if _has_destination:
					_autopilot_off = false
					msg = "%s: Course set for %s — autopilot engaged." % [nm, _dest_label if _dest_label != "" else "the waypoint"]
				else:
					msg = "%s: No waypoint set. Tactical map (T), then B." % nm
		"gunner":
			_gunner_enabled = not _gunner_enabled
			if not _gunner_enabled:
				_clear_gunner_meta()
			msg = "%s: Auto-fire %s." % [nm, "ONLINE" if _gunner_enabled else "STANDBY"]
		"engineer":
			msg = "%s (Engineer): I keep the hull patched — %.1f hp/s while aboard." % [nm, ENGINEER_REPAIR_RATE]
		"medic":
			msg = "%s (Medic): I'll patch you up on foot — %.0f hp/s while aboard." % [nm, MEDIC_HEAL_RATE]
		"scavenger":
			msg = "%s (Scavenger): +25%% more from every crate and wreck." % nm
	Ev.toast(msg, "info")
	Ev.emit("crew_talked", {"role": role_id})
	return msg

# --- perks ------------------------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	_sync_t -= delta
	if _sync_t <= 0.0:
		_sync_t = 0.25
		_sync_crew()
	var p := _player()
	if p == null:
		return
	_tick_autopilot_meta(p)
	_tick_engineer(p, delta)
	_tick_medic(p, delta)
	_tick_gunner(p, delta)

func _tick_autopilot_meta(_p: Player) -> void:
	if not autopilot_active():
		return
	if _host == null or not is_instance_valid(_host):
		return
	if is_docked(_host):
		return

func _tick_engineer(p: Player, delta: float) -> void:
	if not has_role("engineer"):
		return
	var v: Vessel = p.vessel
	if v == null or not is_instance_valid(v) or v.is_queued_for_deletion() or v.design == null:
		return
	var left := ENGINEER_REPAIR_RATE * delta
	if left <= 0.0:
		return
	for uid_v: Variant in v.design.parts:
		if left <= 0.0:
			break
		var uid: int = int(uid_v)
		var mx: float = v.part_hp_max(uid)
		var cur: float = v.part_hp(uid)
		if cur <= 0.0 or cur >= mx:
			continue
		var amt := minf(left, mx - cur)
		v.repair_part(uid, amt)
		left -= amt

func _tick_medic(p: Player, delta: float) -> void:
	if not has_role("medic"):
		return
	if p.state != Player.State.ON_FOOT:
		return
	var ch: Character = p.character
	if ch == null or not is_instance_valid(ch) or not ch.alive or ch.vessel == null:
		return
	if ch.vessel != p.vessel:
		return
	if ch.hp < ch.max_hp:
		ch.hp = minf(ch.max_hp, ch.hp + MEDIC_HEAL_RATE * delta)

func _clear_gunner_meta() -> void:
	var p := _player()
	if p != null and p.vessel != null and is_instance_valid(p.vessel):
		if p.vessel.has_meta("gunner_aim_pos"):
			p.vessel.remove_meta("gunner_aim_pos")
	_auto_aim_set = false
	_gunner_target = null

func gunner_target() -> Vessel:
	if _gunner_target != null and is_instance_valid(_gunner_target) and not _gunner_target.is_queued_for_deletion():
		return _gunner_target
	return null

func _nearest_hostile(v: Vessel, max_range: float) -> Vessel:
	var tree := get_tree()
	if tree == null:
		return null
	var c := Targeting.center(v)
	var best: Vessel = null
	var best_d := max_range
	for n_v: Node in tree.get_nodes_in_group("vessels"):
		if not (n_v is Vessel) or not is_instance_valid(n_v) or n_v == v:
			continue
		var ov: Vessel = n_v as Vessel
		if ov.is_queued_for_deletion() or ov.design == null or ov.is_derelict:
			continue
		if not C.hostile(v.team, ov.team):
			continue
		var d := Targeting.center(ov).distance_to(c)
		if d <= best_d:
			best_d = d
			best = ov
	return best

func _tick_gunner(p: Player, delta: float) -> void:
	_tick_gunner_state(p, delta)
	# Second pass is applied by the helper; kept as one function for ordering clarity.

func _tick_gunner_state(p: Player, _delta: float) -> void:
	if not has_role("gunner") or not _gunner_enabled or p.state != Player.State.PILOT:
		if _gunner_target != null or _auto_aim_set:
			_clear_gunner_meta()
		return
	var v: Vessel = p.vessel
	if v == null or not is_instance_valid(v) or v.is_queued_for_deletion() or v.design == null:
		return
	if v.is_derelict:
		return
	var want_range := maxf(GUNNER_RANGE, float(v.stats.get("sensor_range", 0.0)))
	var tgt := _nearest_hostile(v, want_range)
	if tgt == null:
		_clear_gunner_meta()
		return
	_gunner_target = tgt
	# Player manual fire (LMB / weapon keys) takes priority over the gunner this frame.
	var player_firing := Input.is_action_pressed("fire")
	if not player_firing:
		for i in C.BIND_SLOTS:
			if Input.is_action_pressed(str(Keys.SLOT_ACTIONS[i])):
				player_firing = true
				break
	var c: Dictionary = v.control
	var fire_v: Variant = c.get("fire", {})
	var fire: Dictionary = fire_v if fire_v is Dictionary else {}
	if player_firing:
		if v.has_meta("gunner_aim_pos"):
			v.remove_meta("gunner_aim_pos")
		_auto_aim_set = false
		return
	# Auto-fire every bound weapon slot.
	for uid_v: Variant in v.design.parts:
		var part: Dictionary = v.design.parts[uid_v]
		var key := str(part.get("key", ""))
		if key != "" and Keys.SLOT_ACTIONS.has(key):
			fire[key] = true
	c["fire"] = fire
	v.set_meta("gunner_aim_pos", Targeting.center(tgt))
	_auto_aim_set = true

func salvage_yield_mult() -> float:
	return SCAVENGER_MULT if has_role("scavenger") else 1.0

func apply_scavenge(items: Dictionary) -> Dictionary:
	var m := salvage_yield_mult()
	if m <= 1.0:
		return items
	var out: Dictionary = {}
	for k_v: Variant in items:
		var q := int(items[k_v])
		if q > 0:
			out[str(k_v)] = maxi(q + 1, int(ceil(float(q) * m)))
	return out

# --- autopilot / pilot perk -------------------------------------------------------------------

func _on_waypoint_set(d: Dictionary) -> void:
	if not has_role("pilot"):
		return
	var wv: Variant = d.get("world_pos", null)
	if not (wv is Vector2):
		return
	_destination = wv as Vector2
	_dest_label = str(d.get("label", "Waypoint"))
	_has_destination = true
	_autopilot_off = false
	autopilot_engaged_once = true
	Ev.toast("Pilot: course set for %s — autopilot engaged." % _dest_label, "good")
	Ev.emit("autopilot_engaged", {"destination": _destination, "label": _dest_label})

func has_custom_destination() -> bool:
	return _has_destination

func destination() -> Vector2:
	return _destination

func destination_label() -> String:
	return _dest_label

func autopilot_active() -> bool:
	return has_role("pilot") and _has_destination and not _autopilot_off

func cancel_autopilot(reason: String = "") -> void:
	if not _has_destination and not _autopilot_off:
		return
	_has_destination = false
	_autopilot_off = false
	if reason != "":
		Ev.toast("Autopilot disengaged — manual control.", "info")
	Ev.emit("autopilot_disengaged", {"reason": reason})
	if Game.has_meta("waypoints"):
		var wv: Variant = Game.get_meta("waypoints")
		if wv is WaypointSystem and is_instance_valid(wv) and (wv as WaypointSystem).has_custom():
			(wv as WaypointSystem).clear_custom()

static func is_docked(v: Vessel) -> bool:
	if v == null or not is_instance_valid(v):
		return true
	var dt: Variant = v.get("docked_to")
	if dt != null and is_instance_valid(dt):
		return true
	var arr: Variant = v.get("_docked_targets")
	if arr is Array and not (arr as Array).is_empty():
		return true
	return false

## Steering controls for the pilot perk: same shape as Player._write_pilot_controls produces
## (fwd/back/left/right booleans + brake/boost). Returns neutral + brake when docked or done.
func autopilot_controls(v: Vessel, _delta: float) -> Dictionary:
	var out := {
		"thrust_fwd": false, "thrust_back": false, "turn_left": false, "turn_right": false,
		"strafe_left": false, "strafe_right": false, "brake": false, "boost": false,
	}
	if v == null or not is_instance_valid(v) or not _has_destination:
		return out
	if is_docked(v):
		out["brake"] = true
		return out
	var com_v: Variant = v.stats.get("com", Vector2.ZERO)
	var com: Vector2 = com_v if com_v is Vector2 else Vector2.ZERO
	var pos: Vector2 = v.global_position + com.rotated(v.global_rotation)
	var to_dest := _destination - pos
	var dist := to_dest.length()
	var speed := v.linear_velocity.length()
	if dist <= AUTOPILOT_ARRIVE_DIST and speed <= 42.0:
		_has_destination = false
		Ev.toast("Pilot: arrived at %s." % (_dest_label if _dest_label != "" else "waypoint"), "good")
		Ev.emit("autopilot_arrived", {"label": _dest_label})
		if Game.has_meta("waypoints"):
			var wv: Variant = Game.get_meta("waypoints")
			if wv is WaypointSystem and is_instance_valid(wv) and (wv as WaypointSystem).has_custom():
				(wv as WaypointSystem).clear_custom()
		out["brake"] = true
		return out
	var desired := to_dest / maxf(dist, 0.001)
	var heading := Vector2.RIGHT.rotated(v.global_rotation)
	var ang := heading.angle_to(desired)
	if ang > 0.06:
		out["turn_right"] = true
	elif ang < -0.06:
		out["turn_left"] = true
	var abs_ang := absf(ang)
	if abs_ang > 0.85:
		# Face the target first; only feather the throttle if roughly pointed.
		out["thrust_fwd"] = false
		out["brake"] = speed > 90.0
		return out
	# Approaching: brake inside 180 px or when too fast for the remaining distance.
	if dist < 170.0:
		out["brake"] = speed > 18.0
		out["thrust_back"] = speed > 70.0
		return out
	if dist < 380.0 and speed > 150.0:
		out["brake"] = true
		return out
	if abs_ang < 0.55 or dist > 600.0:
		out["thrust_fwd"] = true
	return out

# --- save provider ----------------------------------------------------------------------------

func save_data() -> Dictionary:
	var roles_out: Dictionary = {}
	for role_v: Variant in assigned:
		var rid := str(role_v)
		roles_out[rid] = str((assigned[role_v] as Dictionary).get("name", ""))
	return {"roles": roles_out}

func load_data(d: Dictionary) -> void:
	assigned.clear()
	var r_v: Variant = d.get("roles", {})
	if r_v is Dictionary:
		for k_v: Variant in (r_v as Dictionary):
			var rid := str(k_v)
			if not ROLES.has(rid):
				continue
			var info := role_info(rid)
			var nm := str((r_v as Dictionary)[k_v])
			if nm == "":
				var names: Array = info.get("names", [rid.capitalize()])
				nm = str(names[0]) if not names.is_empty() else rid.capitalize()
			assigned[rid] = {"role": rid, "name": nm, "title": str(info.get("title", rid.capitalize())), "color": role_color(rid)}
	_has_destination = false
	_autopilot_off = false
	_clear_gunner_meta()
	Ev.emit("crew_roster_changed", {"assigned": assigned_list()})
