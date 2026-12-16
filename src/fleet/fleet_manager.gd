class_name FleetManager
extends Node
## Owns the player's fleet: the active vessel, owned AI ships, the mothership, launched and stored
## drones/ships, hangar / drone-bay / factory / quarters capacities, orders, direct-control swaps,
## captures, hired crew (mechanic / gunner / marine with real gameplay effects) and save/load.
##
## Registered as Save provider "fleet". Exposed as FleetManager.current() (Game metadata "fleet" /
## main.fleet). Records live in `units`: vessel instance id -> Dictionary:
##   {vessel, fid, kind: "player"|"ship"|"drone"|"mothership", name, order, owned, docked_to,
##    carrier_fid, hull_max, blueprint, cargo, crew, stored_ships, stored_drones, last_station}

const SAVE_KEY := "fleet"
const SAVE_VERSION := 1
const EV_CHANGED := "fleet_changed"
const MAX_CREW := 8
const MAX_STORED := 16
const MAX_CARGO_ITEM := 1000000
const MAX_SPAWN_OFFSET := 6000.0
const SALVAGE_CLAIM_RANGE := 360.0

var units: Dictionary = {}          # vessel instance id -> record Dictionary
var selected: Array = []            # Vessel references selected on the tactical map / panels
var last_player_vessel: Vessel = null

var _next_fid: int = 1
var _save_registered: bool = false
var _ev_bound: bool = false
var _in_claim: bool = false
var _launch_side: int = 0
var _changed_queued: bool = false
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()

func _init() -> void:
	_rng.randomize()

static func current() -> FleetManager:
	if Game.has_meta("fleet"):
		var mv: Variant = Game.get_meta("fleet")
		if is_instance_valid(mv) and mv is FleetManager:
			return mv as FleetManager
	var main_v: Variant = Game.main
	if main_v != null and is_instance_valid(main_v):
		var fv: Variant = (main_v as Object).get("fleet")
		if is_instance_valid(fv) and fv is FleetManager:
			return fv as FleetManager
	return null

func _ready() -> void:
	_bind_events()
	if Save.providers.get(SAVE_KEY, null) != self:
		Save.register(self, SAVE_KEY)
		_save_registered = true
	_sync_active_player()

func _exit_tree() -> void:
	_unbind_events()
	if _save_registered:
		var cur: Variant = Save.providers.get(SAVE_KEY, null)
		if cur == self:
			Save.unregister(SAVE_KEY)
		_save_registered = false

func _bind_events() -> void:
	if _ev_bound:
		return
	_ev_bound = true
	Ev.on("vessel_claimed", _on_vessel_claimed)
	Ev.on("vessel_destroyed", _on_vessel_destroyed)
	Ev.on("player_respawned", _on_player_respawned)
	Ev.on("docked", _on_docked)

func _unbind_events() -> void:
	if not _ev_bound:
		return
	_ev_bound = false
	Ev.off("vessel_claimed", _on_vessel_claimed)
	Ev.off("vessel_destroyed", _on_vessel_destroyed)
	Ev.off("player_respawned", _on_player_respawned)
	Ev.off("docked", _on_docked)

# =============================================================================================
# Queries / registry
# =============================================================================================

func _rec_vessel(rec: Dictionary) -> Vessel:
	var vv: Variant = rec.get("vessel", null)
	if is_instance_valid(vv) and vv is Vessel:
		return vv as Vessel
	return null

func owned_list() -> Array[Vessel]:
	var out: Array[Vessel] = []
	for k_v: Variant in units.keys():
		var rec: Dictionary = units[k_v]
		var v: Vessel = _rec_vessel(rec)
		if v != null and is_instance_valid(v) and not v.is_queued_for_deletion() and v.design != null:
			if not out.has(v):
				out.append(v)
	return out

func is_owned(vessel: Vessel) -> bool:
	if vessel == null or not is_instance_valid(vessel):
		return false
	var rec: Dictionary = units.get(vessel.get_instance_id(), {})
	return not rec.is_empty() and bool(rec.get("owned", true))

func record_of(vessel: Vessel) -> Dictionary:
	if vessel == null or not is_instance_valid(vessel):
		return {}
	return units.get(vessel.get_instance_id(), {})

func order_of(vessel: Vessel) -> Dictionary:
	var rec := record_of(vessel)
	if rec.is_empty():
		return {}
	var ov: Variant = rec.get("order", {})
	return ov if ov is Dictionary else {}

func owned_count() -> int:
	var n := 0
	for k_v: Variant in units.keys():
		var rec: Dictionary = units[k_v]
		var v: Vessel = _rec_vessel(rec)
		if v != null and is_instance_valid(v) and not v.is_queued_for_deletion():
			n += 1
	return n

func hull_fraction(vessel: Vessel) -> float:
	if vessel == null or not is_instance_valid(vessel) or vessel.design == null:
		return 0.0
	var cur := 0.0
	var mx := 0.0
	for uid_v: Variant in vessel.design.parts.keys():
		var uid: int = int(uid_v)
		mx += vessel.part_hp_max(uid)
		cur += maxf(vessel.part_hp(uid), 0.0)
	if mx <= 0.0:
		return 0.0
	return clampf(cur / mx, 0.0, 1.0)

func hull_max_of(vessel: Vessel) -> float:
	if vessel == null or not is_instance_valid(vessel) or vessel.design == null:
		return 0.0
	var mx := 0.0
	for uid_v: Variant in vessel.design.parts.keys():
		mx += vessel.part_hp_max(int(uid_v))
	return mx

func _default_owned_kind(vessel: Vessel) -> String:
	if vessel == null or not is_instance_valid(vessel):
		return "ship"
	if Game.player != null and is_instance_valid(Game.player):
		var pv: Variant = Game.player.get("vessel")
		if pv == vessel:
			return "player"
	return _ai_kind_for(vessel)

func _ai_kind_for(vessel: Vessel) -> String:
	if vessel == null or not is_instance_valid(vessel):
		return "ship"
	if vessel.kind == "drone" or (vessel.design != null and vessel.design.kind == "drone"):
		return "drone"
	if vessel.kind == "mothership" or (vessel.design != null and vessel.design.kind == "mothership"):
		return "mothership"
	return "ship"

func _make_record(vessel: Vessel, kind: String) -> Dictionary:
	var rec := {
		"vessel": vessel,
		"fid": _next_fid,
		"kind": kind,
		"name": str(vessel.design.name) if (vessel.design != null and str(vessel.design.name) != "") else str(vessel.name),
		"order": {} if kind == "player" else {"type": DroneOrders.AUTO},
		"owned": true,
		"docked_to": 0,
		"carrier_fid": 0,
		"hull_max": hull_max_of(vessel),
		"blueprint": _blueprint_of(vessel),
		"cargo": vessel.cargo,
		"crew": [],
		"stored_ships": [],
		"stored_drones": [],
		"last_station": "",
		"_marine_cd": 0.0,
	}
	_next_fid += 1
	return rec

## Adds `vessel` to the owned roster. Returns the (existing or new) record.
func register_owned(vessel: Vessel, kind: String = "ship") -> Dictionary:
	if vessel == null or not is_instance_valid(vessel) or vessel.is_queued_for_deletion() or vessel.design == null:
		return {}
	var vid: int = vessel.get_instance_id()
	if units.has(vid):
		var existing: Dictionary = units[vid]
		existing["vessel"] = vessel
		existing["hull_max"] = hull_max_of(vessel)
		return existing
	var k: String = kind
	if k == "" or not ["player", "ship", "drone", "mothership"].has(k):
		k = _default_owned_kind(vessel)
	var rec := _make_record(vessel, k)
	units[vid] = rec
	if k != "player":
		_ensure_ai(vessel, rec["order"] as Dictionary)
	else:
		_remove_ai(vessel)
	_emit_changed()
	return rec

func unregister(vessel: Vessel) -> void:
	if vessel == null or not is_instance_valid(vessel):
		return
	var vid: int = vessel.get_instance_id()
	if not units.has(vid):
		return
	units.erase(vid)
	_selection_erase(vessel)
	if last_player_vessel == vessel:
		last_player_vessel = null
	_emit_changed()

func _emit_changed() -> void:
	Ev.emit(EV_CHANGED, {"count": units.size()})

func _find_record_by_fid(fid: int) -> Dictionary:
	if fid <= 0:
		return {}
	for k_v: Variant in units.keys():
		var rec: Dictionary = units[k_v]
		if int(rec.get("fid", 0)) == fid:
			return rec
	return {}

func _find_vessel_by_fid(fid: int) -> Vessel:
	var rec := _find_record_by_fid(fid)
	if rec.is_empty():
		return null
	var v: Vessel = _rec_vessel(rec)
	if v != null and is_instance_valid(v) and not v.is_queued_for_deletion():
		return v
	return null

func carrier_of(vessel: Vessel) -> Vessel:
	var rec := record_of(vessel)
	if rec.is_empty():
		return null
	var car := _find_vessel_by_fid(int(rec.get("carrier_fid", rec.get("docked_to", 0))))
	if car == vessel:
		return null
	return car

func _blueprint_of(vessel: Vessel) -> String:
	if vessel == null or not is_instance_valid(vessel) or vessel.design == null:
		return ""
	return vessel.design.to_blueprint()

func _player_active_vessel() -> Vessel:
	if Game.player != null and is_instance_valid(Game.player):
		var pv: Variant = Game.player.get("vessel")
		if is_instance_valid(pv) and pv is Vessel and not (pv as Vessel).is_queued_for_deletion():
			return pv as Vessel
	return null

# =============================================================================================
# Capacity (parts: hangar / st_hangar / drone_bay / drone_factory / quarters)
# =============================================================================================

func capacity_of(vessel: Vessel) -> Dictionary:
	if vessel == null or not is_instance_valid(vessel) or vessel.design == null:
		return {"hangar_slots": 0, "drone_slots": 0, "factory": 0, "crew_slots": 0}
	return capacity_of_design(vessel.design)

func capacity_of_design(design: ShipDesign) -> Dictionary:
	var out := {"hangar_slots": 0, "drone_slots": 0, "factory": 0, "crew_slots": 0}
	if design == null:
		return out
	var hangar := 0
	var drones := 0
	var factory := 0
	var crew := 0
	for uid_v: Variant in design.parts:
		var p: Dictionary = design.parts[uid_v]
		var def_id: String = str(p.get("def", ""))
		var def: Dictionary = DB.parts.get(def_id, {})
		if def.is_empty():
			continue
		if def_id == "hangar" or def_id == "st_hangar":
			var hv: Variant = def.get("hangar", 1)
			hangar += maxi(1, int(hv) if (hv is int or hv is float) else 1)
		else:
			var hv2: Variant = def.get("hangar", 0)
			if (hv2 is int or hv2 is float) and int(hv2) > 0:
				hangar += int(hv2)
		if def_id == "drone_factory" or int(def.get("factory", 0)) > 0:
			factory += maxi(1, int(def.get("factory", 1)))
		var dv: Variant = def.get("drones", 0)
		if (dv is int or dv is float) and int(dv) > 0:
			drones += int(dv)
		var cv: Variant = def.get("crew", 0)
		if (cv is int or cv is float) and int(cv) > 0:
			crew += int(cv)
	out["hangar_slots"] = hangar
	out["drone_slots"] = drones
	out["factory"] = factory
	out["crew_slots"] = crew
	return out

func _stored_list(rec: Dictionary, key: String) -> Array:
	var v: Variant = rec.get(key, null)
	if not (v is Array):
		v = []
		rec[key] = v
	return v as Array

func _live_drones_for(carrier: Vessel, crec: Dictionary) -> int:
	if carrier == null or not is_instance_valid(carrier) or crec.is_empty():
		return 0
	var fid: int = int(crec.get("fid", 0))
	var n := 0
	for k_v: Variant in units.keys():
		var rec: Dictionary = units[k_v]
		if not bool(rec.get("owned", true)):
			continue
		var v: Vessel = _rec_vessel(rec)
		if v == null or not is_instance_valid(v) or v.is_queued_for_deletion() or v == carrier:
			continue
		if int(rec.get("carrier_fid", rec.get("docked_to", 0))) != fid:
			continue
		if str(rec.get("kind", "")) == "drone" or v.kind == "drone" or (v.design != null and v.design.kind == "drone"):
			n += 1
	return n

## Number of drones associated with `carrier` (stored + launched), or total owned drones when null.
func drone_count(carrier: Vessel = null) -> int:
	if carrier == null:
		var n := 0
		for k_v: Variant in units.keys():
			var rec: Dictionary = units[k_v]
			var v: Vessel = _rec_vessel(rec)
			if v == null or not is_instance_valid(v) or v.is_queued_for_deletion():
				continue
			if str(rec.get("kind", "")) == "drone" or v.kind == "drone" or (v.design != null and v.design.kind == "drone"):
				n += 1
		return n
	var crec := record_of(carrier)
	if crec.is_empty():
		if carrier.design == null:
			return 0
		return 0
	return _stored_list(crec, "stored_drones").size() + _live_drones_for(carrier, crec)

func drone_slots_free(carrier: Vessel) -> int:
	var caps := capacity_of(carrier)
	return maxi(0, int(caps.get("drone_slots", 0)) - drone_count(carrier))

func hangar_slots_free(carrier: Vessel) -> int:
	var caps := capacity_of(carrier)
	var crec := record_of(carrier)
	var used := 0 if crec.is_empty() else _stored_list(crec, "stored_ships").size()
	return maxi(0, int(caps.get("hangar_slots", 0)) - used)

func crew_slots_free(carrier: Vessel) -> int:
	var caps := capacity_of(carrier)
	var crec := record_of(carrier)
	var used := 0 if crec.is_empty() else ((crec.get("crew", []) as Array).size() if crec.get("crew", []) is Array else 0)
	return maxi(0, int(caps.get("crew_slots", 0)) - used)

func _valid_drone_design(design: ShipDesign) -> bool:
	if design == null or design.parts.is_empty() or design.kind != "drone":
		return false
	for uid_v: Variant in design.parts:
		var p: Dictionary = design.parts[uid_v]
		var def: Dictionary = DB.parts.get(str(p.get("def", "")), {})
		if str(def.get("core", "")) == "drone":
			return true
	return false

func _design_radius(design: ShipDesign) -> float:
	if design == null:
		return 20.0
	var b: Rect2i = design.bounds()
	if b.size.x <= 0 or b.size.y <= 0:
		return 20.0
	var w: float = float(b.size.x * C.PART)
	var h: float = float(b.size.y * C.PART)
	return 0.5 * sqrt(w * w + h * h)

func _world_for(carrier: Vessel) -> Node:
	var w: Variant = Game.world
	if is_instance_valid(w) and w is Node and (w as Node).is_inside_tree():
		return w as Node
	if carrier != null and is_instance_valid(carrier):
		var p: Node = carrier.get_parent()
		if p != null and is_instance_valid(p):
			return p
	return null

func _spawn_clear(world: Node, center: Vector2, radius: float) -> Vector2:
	if world == null or not is_instance_valid(world):
		return center
	var list_v: Variant = (world as Object).get("asteroids")
	if not (list_v is Array):
		return center
	var best := center
	for attempt in 8:
		var ang: float = TAU * float(attempt) / 8.0
		var cand: Vector2 = center + Vector2(cos(ang), sin(ang)) * (radius + 180.0) * float(attempt)
		var ok := true
		for a_v: Variant in (list_v as Array):
			if not is_instance_valid(a_v) or not (a_v is Node2D):
				continue
			var a: Node2D = a_v as Node2D
			var rv: Variant = a.get("radius")
			var ar: float = float(rv) if (rv is float or rv is int) else 80.0
			if cand.distance_to(a.global_position) < ar + radius + 60.0:
				ok = false
				break
		if ok:
			return cand
	return best

func _spawn_beside(carrier: Vessel, design: ShipDesign, team: int, node_name: String = "OwnedShip") -> Vessel:
	if carrier == null or not is_instance_valid(carrier) or design == null:
		return null
	var world := _world_for(carrier)
	if world == null:
		return null
	var car_c: Vector2 = Targeting.center(carrier)
	var car_r: float = maxf(Targeting.radius(carrier), 32.0)
	var d_r: float = _design_radius(design)
	var off_extra: float = FleetData.drone_num("launch_offset", 70.0)
	var dist: float = car_r + d_r + off_extra
	_launch_side = (_launch_side + 1) % 4
	var ang_off: float = PI * 0.5 + float(_launch_side) * PI * 0.5
	var dir: Vector2 = Vector2.RIGHT.rotated(carrier.global_rotation + ang_off)
	var pos: Vector2 = _spawn_clear(world, car_c + dir * dist, d_r)
	# Player-owned units use the player's paint (generated drone/ship designs default to pirate red).
	var use_design: ShipDesign = design.clone()
	if team == C.TEAM_PLAYER and use_design.paint == C.TEAM_PIRATE:
		use_design.paint = AIDirector.team_paint(C.TEAM_PLAYER)
	var v := Vessel.new()
	v.name = node_name
	world.add_child(v)
	v.setup(use_design, {"team": team, "pos": pos, "rot": carrier.global_rotation})
	v.linear_velocity = carrier.linear_velocity
	v.reset_physics_interpolation()
	return v

# =============================================================================================
# Drones: launch / recover / build
# =============================================================================================

func launch_drone(carrier: Vessel, design: ShipDesign = null, team: int = C.TEAM_PLAYER) -> Vessel:
	if carrier == null or not is_instance_valid(carrier) or carrier.is_queued_for_deletion() or carrier.design == null:
		return null
	var caps := capacity_of(carrier)
	var slots: int = int(caps.get("drone_slots", 0))
	if slots <= 0:
		return null
	var vid: int = carrier.get_instance_id()
	var crec: Dictionary = units.get(vid, {})
	if crec.is_empty():
		crec = register_owned(carrier, _default_owned_kind(carrier))
	if crec.is_empty():
		return null
	var stored: Array = _stored_list(crec, "stored_drones")
	var total: int = stored.size() + _live_drones_for(carrier, crec)
	var from_stored: bool = design == null and not stored.is_empty()
	# Launching a stored bay drone swaps a stored slot for a launched slot (same total); launching
	# a fresh design needs a free slot.
	if from_stored:
		if total > slots:
			return null
	elif total >= slots:
		return null
	var use_design: ShipDesign = null
	if design == null:
		while not stored.is_empty() and use_design == null:
			var bp: String = str(stored.pop_back())
			if bp != "":
				use_design = ShipDesign.from_blueprint(bp)
		if use_design == null:
			use_design = ExampleDesigns.starter_drone()
	else:
		use_design = design
	if not _valid_drone_design(use_design):
		return null
	var v := _spawn_beside(carrier, use_design, team, "Drone")
	if v == null:
		return null
	if team == C.TEAM_PLAYER:
		var rec := _make_record(v, "drone")
		rec["order"] = {"type": DroneOrders.GUARD, "target": carrier}
		var cfid: int = int(crec.get("fid", 0))
		rec["carrier_fid"] = cfid
		rec["docked_to"] = cfid
		rec["blueprint"] = _blueprint_of(v)
		units[v.get_instance_id()] = rec
		_ensure_ai(v, rec["order"] as Dictionary)
		Ev.emit("drone_launched", {"drone": v, "carrier": carrier})
		_emit_changed()
	return v

## Docks `drone` back into its carrier's drone bay when within recover range. Frees the node and
## stores its blueprint in the bay (frees the launched slot, keeps the stored bay slot).
func recover_drone(drone: Vessel) -> bool:
	if drone == null or not is_instance_valid(drone) or drone.is_queued_for_deletion() or drone.design == null:
		return false
	var rec := record_of(drone)
	if rec.is_empty():
		return false
	if not bool(rec.get("owned", true)):
		return false
	if _player_active_vessel() == drone:
		return false
	if str(rec.get("kind", "")) != "drone" and drone.kind != "drone" and drone.design.kind != "drone":
		return false
	var carrier: Vessel = carrier_of(drone)
	if carrier == null or carrier == drone or carrier.is_queued_for_deletion():
		return false
	var range_px: float = FleetData.drone_num("recover_range", 420.0)
	if Targeting.center(drone).distance_to(Targeting.center(carrier)) > range_px:
		return false
	var caps := capacity_of(carrier)
	if int(caps.get("drone_slots", 0)) <= 0:
		return false
	var crec := record_of(carrier)
	if crec.is_empty():
		return false
	var bp := _blueprint_of(drone)
	if bp == "":
		bp = str(rec.get("blueprint", ""))
	var stored: Array = _stored_list(crec, "stored_drones")
	if bp != "" and stored.size() < 64:
		stored.append(bp)
	units.erase(drone.get_instance_id())
	_selection_erase(drone)
	if last_player_vessel == drone:
		last_player_vessel = null
	_remove_ai(drone)
	drone.queue_free()
	Ev.emit("fleet_drone_recovered", {"drone": drone, "carrier": carrier})
	_emit_changed()
	return true

func _cargo_has(vessel: Vessel, cost: Dictionary) -> bool:
	if vessel == null or not is_instance_valid(vessel):
		return false
	for k_v: Variant in cost:
		var need: int = int(cost[k_v])
		if need <= 0:
			continue
		if int(vessel.cargo.get(str(k_v), 0)) < need:
			return false
	return true

func _cargo_spend(vessel: Vessel, cost: Dictionary) -> bool:
	if not _cargo_has(vessel, cost):
		return false
	for k_v: Variant in cost:
		var need: int = int(cost[k_v])
		if need > 0:
			vessel.take_cargo(str(k_v), need)
	return true

func _clean_cost(raw: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	for k_v: Variant in raw:
		var id: String = str(k_v)
		var q: int = int(raw[k_v])
		if id != "" and q > 0:
			out[id] = q
	return out

func _resolve_inventory(inv: Variant) -> Inventory:
	if inv is Inventory and is_instance_valid(inv):
		return inv as Inventory
	return Inventory.current()

## Builds `design` from blueprints/resources into `carrier`'s drone bay (needs a drone_factory part
## and a free drone slot). Resources come from the Inventory bank if it can afford them, otherwise
## from the carrier's own cargo. Creative mode is free.
func build_drone(carrier: Vessel, design: ShipDesign, inv: Variant = null) -> bool:
	if carrier == null or not is_instance_valid(carrier) or carrier.design == null or design == null:
		return false
	if not _valid_drone_design(design):
		return false
	var caps := capacity_of(carrier)
	if int(caps.get("factory", 0)) <= 0:
		return false
	var slots: int = int(caps.get("drone_slots", 0))
	if slots <= 0:
		return false
	var crec := record_of(carrier)
	if crec.is_empty():
		crec = register_owned(carrier, _default_owned_kind(carrier))
	if crec.is_empty():
		return false
	var total: int = _stored_list(crec, "stored_drones").size() + _live_drones_for(carrier, crec)
	if total >= slots:
		return false
	var bp := design.to_blueprint()
	if bp == "":
		return false
	var st: Dictionary = design.compute_stats()
	var cost_v: Variant = st.get("cost", {})
	var cost := _clean_cost(cost_v as Dictionary if cost_v is Dictionary else {})
	if not Game.is_creative():
		var paid := false
		if cost.is_empty():
			paid = true
		else:
			var bank: Inventory = _resolve_inventory(inv)
			if bank != null and bank.can_afford(cost) and bank.spend(cost):
				paid = true
			elif _cargo_spend(carrier, cost):
				paid = true
		if not paid:
			return false
	var stored: Array = _stored_list(crec, "stored_drones")
	stored.append(bp)
	Ev.emit("drone_built", {"carrier": carrier, "design": design})
	_emit_changed()
	return true

# =============================================================================================
# Hangar: launch / recover stored ships
# =============================================================================================

func stored_ships_of(carrier: Vessel) -> Array:
	var rec := record_of(carrier)
	if rec.is_empty():
		return []
	return _stored_list(rec, "stored_ships")

func stored_drones_of(carrier: Vessel) -> Array:
	var rec := record_of(carrier)
	if rec.is_empty():
		return []
	return _stored_list(rec, "stored_drones")

## Launches a ship from `carrier`'s hangar. `ship_record` may be null (launch the last stored ship),
## a record dictionary {name, blueprint, hp_ratio, cargo} or a blueprint string.
func launch_ship(carrier: Vessel, ship_record: Variant = null) -> Vessel:
	if carrier == null or not is_instance_valid(carrier) or carrier.is_queued_for_deletion() or carrier.design == null:
		return null
	var caps := capacity_of(carrier)
	if int(caps.get("hangar_slots", 0)) <= 0:
		return null
	var crec := record_of(carrier)
	if crec.is_empty():
		crec = register_owned(carrier, _default_owned_kind(carrier))
	if crec.is_empty():
		return null
	var stored: Array = _stored_list(crec, "stored_ships")
	var data: Dictionary = {}
	var bp := ""
	if ship_record == null:
		if stored.is_empty():
			return null
		var sv: Variant = stored.pop_back()
		if sv is Dictionary:
			data = sv as Dictionary
			bp = str(data.get("blueprint", ""))
		elif sv is String:
			bp = str(sv)
	elif ship_record is Dictionary:
		data = (ship_record as Dictionary).duplicate(true)
		bp = str(data.get("blueprint", ""))
		for i in range(stored.size() - 1, -1, -1):
			var e: Variant = stored[i]
			var ebp: String = str((e as Dictionary).get("blueprint", "")) if e is Dictionary else (str(e) if e is String else "")
			if ebp == bp and bp != "":
				stored.remove_at(i)
				break
	elif ship_record is String or ship_record is StringName:
		bp = str(ship_record)
		for i in range(stored.size() - 1, -1, -1):
			var e2: Variant = stored[i]
			var ebp2: String = str((e2 as Dictionary).get("blueprint", "")) if e2 is Dictionary else (str(e2) if e2 is String else "")
			if ebp2 == bp and bp != "":
				stored.remove_at(i)
				break
	else:
		return null
	if bp == "":
		return null
	var design := ShipDesign.from_blueprint(bp)
	if design == null or design.parts.is_empty() or design.kind == "station" or design.kind == "drone":
		return null
	var nm := str(data.get("name", "")).left(80)
	if nm != "":
		design.name = nm
	var v := _spawn_beside(carrier, design, C.TEAM_PLAYER, "OwnedShip")
	if v == null:
		return null
	_apply_hp_ratio(v, float(data.get("hp_ratio", 1.0)))
	_apply_cargo(v, data.get("cargo", {}))
	var rec := _make_record(v, _ai_kind_for(v))
	var cfid: int = int(crec.get("fid", 0))
	rec["order"] = {"type": DroneOrders.GUARD, "target": carrier}
	rec["carrier_fid"] = cfid
	rec["docked_to"] = cfid
	rec["blueprint"] = _blueprint_of(v)
	units[v.get_instance_id()] = rec
	_ensure_ai(v, rec["order"] as Dictionary)
	Ev.emit("fleet_ship_launched", {"vessel": v, "carrier": carrier})
	_emit_changed()
	return v

## Docks an owned AI ship into a nearby owned vessel's hangar (frees the node, stores blueprint,
## hp ratio and cargo). The carrier may be the ship's own recorded carrier or any owned carrier
## with a free hangar slot within recover range.
func recover_ship(vessel: Vessel) -> bool:
	if vessel == null or not is_instance_valid(vessel) or vessel.is_queued_for_deletion() or vessel.design == null:
		return false
	var rec := record_of(vessel)
	if rec.is_empty() or not bool(rec.get("owned", true)):
		return false
	if _player_active_vessel() == vessel or str(rec.get("kind", "")) == "player":
		return false
	if vessel.kind == "drone" or vessel.design.kind == "drone" or str(rec.get("kind", "")) == "drone":
		return recover_drone(vessel)
	var range_px: float = FleetData.drone_num("recover_range", 420.0)
	var vpos: Vector2 = Targeting.center(vessel)
	var best_carrier: Vessel = null
	var best_d := INF
	var direct := carrier_of(vessel)
	var candidates: Array[Vessel] = []
	if direct != null:
		candidates.append(direct)
	for v in owned_list():
		if v != vessel and v != direct:
			candidates.append(v)
	for cand in candidates:
		if cand == null or not is_instance_valid(cand) or cand == vessel or cand.is_queued_for_deletion():
			continue
		var ccaps := capacity_of(cand)
		if int(ccaps.get("hangar_slots", 0)) <= 0:
			continue
		var crec := record_of(cand)
		if crec.is_empty():
			continue
		if _stored_list(crec, "stored_ships").size() >= int(ccaps.get("hangar_slots", 0)):
			continue
		var d: float = vpos.distance_to(Targeting.center(cand))
		if d > range_px:
			continue
		if d < best_d:
			best_d = d
			best_carrier = cand
	if best_carrier == null:
		return false
	var c_rec := record_of(best_carrier)
	var stored: Array = _stored_list(c_rec, "stored_ships")
	if stored.size() >= 128:
		return false
	var bp := _blueprint_of(vessel)
	var nm := str(vessel.design.name) if vessel.design != null else str(vessel.name)
	stored.append({
		"name": nm,
		"blueprint": bp,
		"hp_ratio": hull_fraction(vessel),
		"cargo": _clean_cargo(vessel.cargo),
	})
	units.erase(vessel.get_instance_id())
	_selection_erase(vessel)
	if last_player_vessel == vessel:
		last_player_vessel = null
	_remove_ai(vessel)
	vessel.queue_free()
	Ev.emit("fleet_ship_recovered", {"vessel": vessel, "carrier": best_carrier})
	_emit_changed()
	return true

func recover_vessel(vessel: Vessel) -> bool:
	if vessel == null or not is_instance_valid(vessel) or vessel.design == null:
		return false
	if vessel.kind == "drone" or vessel.design.kind == "drone":
		return recover_drone(vessel)
	return recover_ship(vessel)

# =============================================================================================
# Orders / selection / direct control / capture
# =============================================================================================

func issue_order(vessel: Vessel, order: Dictionary) -> bool:
	var rec := record_of(vessel)
	if rec.is_empty() or not bool(rec.get("owned", true)):
		return false
	if vessel == null or not is_instance_valid(vessel) or vessel.is_queued_for_deletion() or vessel.design == null:
		return false
	if _player_active_vessel() == vessel:
		return false
	var norm: Dictionary = DroneOrders.normalize(order, vessel)
	if norm.is_empty():
		return false
	if DroneOrders.type_of(norm) == DroneOrders.RETURN and not norm.has("carrier"):
		var car: Vessel = carrier_of(vessel)
		if car == null or not is_instance_valid(car):
			car = _player_active_vessel()
		if car == null or car == vessel:
			return false
		norm["carrier"] = car
	rec["order"] = norm
	_ensure_ai(vessel, norm)
	Ev.emit("fleet_order", {"vessel": vessel, "order": norm})
	_emit_changed()
	return true

func issue_order_to_selected(order: Dictionary) -> bool:
	var any := false
	for v in selected_vessels():
		if issue_order(v, order):
			any = true
	return any

func select(vessel: Vessel, additive: bool = false) -> void:
	if vessel == null or not is_instance_valid(vessel) or not is_owned(vessel):
		return
	if not additive:
		selected.clear()
	if selected.has(vessel):
		if additive:
			selected.erase(vessel)
		return
	selected.append(vessel)
	Ev.emit("fleet_selection_changed", {"selected": selected_vessels()})

func clear_selection() -> void:
	if selected.is_empty():
		return
	selected.clear()
	Ev.emit("fleet_selection_changed", {"selected": selected_vessels()})

func selected_vessels() -> Array[Vessel]:
	var out: Array[Vessel] = []
	for i in range(selected.size() - 1, -1, -1):
		var sv: Variant = selected[i]
		if not is_instance_valid(sv) or not (sv is Vessel) or (sv as Vessel).is_queued_for_deletion():
			selected.remove_at(i)
		else:
			out.append(sv as Vessel)
	return out

func _selection_erase(vessel: Vessel) -> void:
	if vessel == null:
		return
	for i in range(selected.size() - 1, -1, -1):
		if selected[i] == vessel:
			selected.remove_at(i)

func _ensure_ai(vessel: Vessel, order: Dictionary = {}) -> void:
	if vessel == null or not is_instance_valid(vessel) or vessel.is_queued_for_deletion() or vessel.design == null:
		return
	if _player_active_vessel() == vessel:
		return
	var existing: Node = vessel.get_node_or_null("DroneAI")
	var ai: DroneAI = null
	if is_instance_valid(existing) and existing is DroneAI:
		ai = existing as DroneAI
	else:
		ai = DroneAI.new()
		ai.name = "DroneAI"
		ai.vessel = vessel
		ai.fleet = self
		vessel.add_child(ai)
	ai.vessel = vessel
	ai.fleet = self
	ai.set_physics_process(true)
	vessel.brain = ai
	# Keep the record's default order present for owned AI vessels.
	var rec := record_of(vessel)
	if rec.is_empty():
		return
	var cur: Variant = rec.get("order", null)
	if not (cur is Dictionary) or (cur as Dictionary).is_empty():
		if not order.is_empty():
			rec["order"] = order.duplicate()
		elif str(rec.get("kind", "")) != "player":
			rec["order"] = {"type": DroneOrders.AUTO}

func _remove_ai(vessel: Vessel) -> void:
	if vessel == null or not is_instance_valid(vessel) or vessel.is_queued_for_deletion():
		return
	var child: Node = vessel.get_node_or_null("DroneAI")
	if child == null and is_instance_valid(vessel.brain) and vessel.brain is DroneAI:
		child = vessel.brain as Node
	if child == null or not is_instance_valid(child):
		return
	if child is Node:
		(child as Node).set_physics_process(false)
	if vessel.brain == child:
		vessel.brain = null
	if child.get_parent() == vessel:
		vessel.remove_child(child)
	child.queue_free()

func _stop_enemy_brain(vessel: Vessel) -> void:
	if vessel == null or not is_instance_valid(vessel):
		return
	var brain_v: Variant = vessel.brain
	if brain_v != null and is_instance_valid(brain_v):
		if brain_v is AIBrain:
			Hacking.stop_brain(vessel)
		elif brain_v is EnemyFleetAI:
			(brain_v as Node).set_physics_process(false)
			(brain_v as Node).set_process(false)
		elif brain_v is DroneAI:
			(brain_v as Node).set_physics_process(false)
		if vessel.brain != null:
			var bn: Node = vessel.brain as Node
			if is_instance_valid(bn) and bn is Node:
				bn.set_physics_process(false)
				if bn.get_parent() == vessel:
					vessel.remove_child(bn)
				bn.queue_free()
		vessel.brain = null
	# Any leftover known brain children (unreferenced) are stopped too.
	for c: Node in vessel.get_children():
		if c is EnemyFleetAI or c is AIBrain:
			if c is AIBrain:
				Hacking.stop_brain(vessel)
			c.set_physics_process(false)
			vessel.remove_child(c)
			c.queue_free()

## Direct control swap: the player takes the helm of an owned vessel; the previously piloted
## vessel becomes an owned AI ship guarding the new one.
func take_control(vessel: Vessel) -> bool:
	if vessel == null or not is_instance_valid(vessel) or vessel.is_queued_for_deletion() or vessel.design == null:
		return false
	var rec := record_of(vessel)
	if rec.is_empty() or not bool(rec.get("owned", true)):
		return false
	if vessel.team != C.TEAM_PLAYER or vessel.is_derelict or not vessel.is_inside_tree():
		return false
	var player: Player = Game.player as Player
	if player == null or not is_instance_valid(player):
		return false
	if player.vessel == vessel:
		return false
	if vessel.docked_to != null:
		# A docked follower is rigidly locked to its leader; undock first.
		return false
	var old_v: Vessel = _player_active_vessel()
	if old_v != null and old_v == vessel:
		return false
	if player.boarding != null and is_instance_valid(player.boarding) and player.boarding.is_docking():
		player.boarding.abort_dock()
	_remove_ai(vessel)
	player.set_vessel(vessel)
	if old_v != null and is_instance_valid(old_v) and old_v != vessel:
		var old_rec := record_of(old_v)
		if old_rec.is_empty():
			old_rec = register_owned(old_v, _ai_kind_for(old_v))
		old_rec["kind"] = _ai_kind_for(old_v)
		old_rec["order"] = {"type": DroneOrders.GUARD, "target": vessel}
		if bool(old_rec.get("owned", true)):
			_ensure_ai(old_v, old_rec["order"] as Dictionary)
		last_player_vessel = old_v
	var rec2 := record_of(vessel)
	if rec2.is_empty():
		rec2 = _make_record(vessel, "player")
		units[vessel.get_instance_id()] = rec2
	else:
		rec2["kind"] = "player"
		rec2["order"] = {}
	rec2["vessel"] = vessel
	rec2["hull_max"] = hull_max_of(vessel)
	Ev.emit("fleet_control_changed", {"vessel": vessel, "old": old_v})
	_emit_changed()
	return true

## Releases direct control back to the previous active vessel (or another owned non-drone ship).
func release_control() -> bool:
	var cur: Vessel = _player_active_vessel()
	if cur == null:
		return false
	var target: Vessel = null
	if last_player_vessel != null and is_instance_valid(last_player_vessel) and last_player_vessel != cur and is_owned(last_player_vessel):
		if last_player_vessel.team == C.TEAM_PLAYER and not last_player_vessel.is_derelict and last_player_vessel.design != null:
			target = last_player_vessel
	if target == null:
		for v in owned_list():
			if v == cur or v.is_derelict or v.team != C.TEAM_PLAYER:
				continue
			if v.kind == "drone" or (v.design != null and v.design.kind == "drone"):
				continue
			target = v
			break
	if target == null:
		for v2 in owned_list():
			if v2 != cur and not v2.is_derelict and v2.team == C.TEAM_PLAYER:
				target = v2
				break
	if target == null:
		return false
	return take_control(target)

## Nearest unowned derelict / wreck that `source` can claim through the salvage interact (F).
func salvage_claim_candidate(source: Vessel) -> Vessel:
	if source == null or not is_instance_valid(source) or source.is_queued_for_deletion() or source.design == null:
		return null
	if not is_inside_tree():
		return null
	var pos: Vector2 = Targeting.center(source)
	var best: Vessel = null
	var best_d := SALVAGE_CLAIM_RANGE
	for n_v: Node in get_tree().get_nodes_in_group("vessels"):
		if not (n_v is Vessel):
			continue
		var v: Vessel = n_v as Vessel
		if v == source or not is_instance_valid(v) or v.is_queued_for_deletion() or v.design == null or not v.is_inside_tree():
			continue
		if is_owned(v) or v.team == C.TEAM_PLAYER:
			continue
		if v.kind == "station" or Inventory.is_station(v) or v.has_meta("station"):
			continue
		if not v.is_derelict and not v.has_meta("wreck"):
			continue
		var d: float = Targeting.center(v).distance_to(pos)
		if d <= best_d:
			best_d = d
			best = v
	return best

func _purge_hostile_crew(vessel: Vessel) -> void:
	var player_char: Character = null
	if Game.player != null and is_instance_valid(Game.player):
		var pc_v: Variant = Game.player.get("character")
		if is_instance_valid(pc_v) and pc_v is Character:
			player_char = pc_v as Character
	var inter: ShipInterior = vessel.get_interior()
	if inter != null:
		var remove: Array[Character] = []
		for o_v: Variant in inter.occupants:
			if not is_instance_valid(o_v) or not (o_v is Character):
				continue
			var c: Character = o_v as Character
			if c == player_char:
				continue
			if c.team != C.TEAM_PLAYER:
				remove.append(c)
		for c2 in remove:
			if vessel.pilot == c2:
				vessel.pilot = null
			inter.occupants.erase(c2)
			if c2.get_parent() != null and not c2.is_queued_for_deletion():
				c2.queue_free()
	# A hostile pilot (even without an interior occupant entry) is removed too.
	var pilot_v: Variant = vessel.pilot
	if is_instance_valid(pilot_v) and pilot_v is Character and pilot_v != player_char:
		var pc: Character = pilot_v as Character
		if pc.team != C.TEAM_PLAYER:
			vessel.pilot = null
			if pc.get_parent() != null and not pc.is_queued_for_deletion():
				pc.queue_free()
	elif pilot_v != null and not is_instance_valid(pilot_v):
		vessel.pilot = null

## Claims a captured enemy vessel or derelict: hostile crew is cleared, the team becomes the
## player's, the hull is unhidden/unfrozen and the ship joins the roster as an owned AI vessel.
func claim_vessel(vessel: Vessel) -> bool:
	if vessel == null or not is_instance_valid(vessel) or vessel.is_queued_for_deletion() or vessel.design == null:
		return false
	if vessel.kind == "station" or Inventory.is_station(vessel):
		return false
	if _in_claim:
		return false
	_in_claim = true
	var old_team: int = vessel.team
	var already_owned: bool = is_owned(vessel)
	if not already_owned:
		_stop_enemy_brain(vessel)
		_purge_hostile_crew(vessel)
	vessel.team = C.TEAM_PLAYER
	vessel.is_derelict = false
	vessel.set_meta("claimed_from", old_team)
	if vessel is CanvasItem:
		(vessel as CanvasItem).visible = true
	if vessel.is_inside_tree():
		vessel.reset_physics_interpolation()
	var player_v: Vessel = _player_active_vessel()
	var kind := ""
	if player_v == vessel:
		kind = "player"
	elif str(vessel.kind) == "drone" or vessel.design.kind == "drone":
		kind = "drone"
	elif str(vessel.kind) == "mothership" or vessel.design.kind == "mothership":
		kind = "mothership"
	else:
		kind = "ship"
	var rec := record_of(vessel)
	if rec.is_empty():
		rec = _make_record(vessel, kind)
		if kind != "player":
			# A freshly claimed hull holds its position until the player sits at the helm or
			# gives it an order (so it does not fly off with the boarding party still aboard).
			rec["order"] = {"type": DroneOrders.GUARD, "target": Targeting.center(vessel)}
		units[vessel.get_instance_id()] = rec
	else:
		rec["kind"] = kind
	rec["vessel"] = vessel
	rec["hull_max"] = hull_max_of(vessel)
	rec["blueprint"] = _blueprint_of(vessel)
	if kind != "player":
		_ensure_ai(vessel, rec.get("order", {}) as Dictionary)
	else:
		_remove_ai(vessel)
	_in_claim = false
	if not already_owned:
		Ev.emit("fleet_claimed", {"vessel": vessel, "old_team": old_team})
		_emit_changed()
	return true

# =============================================================================================
# Crew hiring / roster / real effects
# =============================================================================================

func crew_roster(carrier: Vessel) -> Array:
	var rec := record_of(carrier)
	if rec.is_empty():
		return []
	var arr_v: Variant = rec.get("crew", [])
	return (arr_v as Array).duplicate() if arr_v is Array else []

func crew_cost(role: String) -> int:
	return FleetData.cost_for(role)

## Hires a crew member (role: "mechanic" | "gunner" | "marine") for `carrier`. Costs credits from
## the Inventory wallet and takes one quarters slot. Creative mode hires for free.
func hire_crew(carrier: Vessel, role: String, inv: Variant = null) -> bool:
	if carrier == null or not is_instance_valid(carrier) or carrier.is_queued_for_deletion() or carrier.design == null:
		return false
	var def := FleetData.crew_role(role)
	if def.is_empty():
		return false
	var rec := record_of(carrier)
	if rec.is_empty():
		rec = register_owned(carrier, _default_owned_kind(carrier))
	if rec.is_empty():
		return false
	var caps := capacity_of(carrier)
	var crew_arr: Array = _crew_array(rec)
	if crew_arr.size() >= int(caps.get("crew_slots", 0)):
		return false
	if crew_arr.size() >= MAX_CREW:
		return false
	var cost: int = int(def.get("cost", 0))
	if not Game.is_creative() and cost > 0:
		var bank: Inventory = _resolve_inventory(inv)
		if bank == null or not bank.spend_credits(cost):
			return false
	crew_arr.append(role)
	Ev.emit("fleet_crew_changed", {"vessel": carrier, "crew": crew_arr.duplicate()})
	_emit_changed()
	return true

func _crew_array(rec: Dictionary) -> Array:
	var cv: Variant = rec.get("crew", null)
	if not (cv is Array):
		cv = []
		rec["crew"] = cv
	return cv as Array

func fire_crew(carrier: Vessel, idx: int) -> bool:
	var rec := record_of(carrier)
	if rec.is_empty():
		return false
	var crew_arr: Array = _crew_array(rec)
	if idx < 0 or idx >= crew_arr.size():
		return false
	crew_arr.remove_at(idx)
	Ev.emit("fleet_crew_changed", {"vessel": carrier, "crew": crew_arr.duplicate()})
	_emit_changed()
	return true

func _crew_count_of(rec: Dictionary, role: String) -> int:
	var cv: Variant = rec.get("crew", null)
	if not (cv is Array):
		return 0
	var n := 0
	for r_v: Variant in (cv as Array):
		if str(r_v) == role:
			n += 1
	return n

func _controller_for(vessel: Vessel) -> WeaponController:
	if vessel == null or not is_instance_valid(vessel):
		return null
	var cv: Variant = Game.combat
	if cv != null and is_instance_valid(cv) and cv is Object and (cv as Object).has_method("controller_for"):
		var r: Variant = (cv as Object).call("controller_for", vessel)
		if r is WeaponController:
			return r as WeaponController
	var child: Node = vessel.get_node_or_null("WeaponController")
	if child is WeaponController:
		return child as WeaponController
	return null

func _hostile_chars_aboard(vessel: Vessel) -> Array[Character]:
	var out: Array[Character] = []
	if vessel == null or not is_instance_valid(vessel):
		return out
	var iv: Variant = vessel.get("_interior")
	if iv == null or not is_instance_valid(iv) or not (iv is Object):
		return out
	var ov: Variant = (iv as Object).get("occupants")
	if not (ov is Array):
		return out
	for o_v: Variant in (ov as Array):
		if not is_instance_valid(o_v) or not (o_v is Character):
			continue
		var c: Character = o_v as Character
		if not c.alive or c.vessel != vessel or c.is_player:
			continue
		if C.hostile(vessel.team, c.team):
			out.append(c)
	return out

# =============================================================================================
# Per-tick: sync, crew effects, prune
# =============================================================================================

func _physics_process(delta: float) -> void:
	_prune_units()
	_sync_active_player()
	if units.is_empty():
		return
	_tick_crew_effects(delta)

func _prune_units() -> void:
	var changed := false
	var keys: Array = units.keys()
	for k_v: Variant in keys:
		var rec: Dictionary = units[k_v]
		var v: Vessel = _rec_vessel(rec)
		if v == null or not is_instance_valid(v) or v.is_queued_for_deletion() or v.design == null:
			units.erase(k_v)
			if v != null and is_instance_valid(v):
				_selection_erase(v)
			changed = true
	if changed:
		_emit_changed()

func _sync_active_player() -> void:
	var pv: Vessel = _player_active_vessel()
	var changed := false
	for k_v: Variant in units.keys():
		var rec: Dictionary = units[k_v]
		if str(rec.get("kind", "")) != "player":
			continue
		var v: Vessel = _rec_vessel(rec)
		if v == pv:
			continue
		if v != null and is_instance_valid(v) and not v.is_queued_for_deletion():
			rec["kind"] = _ai_kind_for(v)
			if not (rec.get("order", null) is Dictionary) or (rec.get("order", {}) as Dictionary).is_empty():
				rec["order"] = {"type": DroneOrders.GUARD, "target": pv if pv != null else Vector2.ZERO}
			if bool(rec.get("owned", true)):
				_ensure_ai(v, rec.get("order", {}) as Dictionary)
			changed = true
	if pv != null:
		var vid: int = pv.get_instance_id()
		var rec2: Dictionary = units.get(vid, {})
		if rec2.is_empty():
			rec2 = _make_record(pv, "player")
			units[vid] = rec2
			_remove_ai(pv)
			changed = true
		elif str(rec2.get("kind", "")) != "player":
			rec2["kind"] = "player"
			rec2["order"] = {}
			_remove_ai(pv)
			changed = true
	if changed:
		_emit_changed()

func _tick_crew_effects(delta: float) -> void:
	for k_v: Variant in units.keys():
		var rec: Dictionary = units[k_v]
		var v: Vessel = _rec_vessel(rec)
		if v == null or not is_instance_valid(v) or v.is_queued_for_deletion() or v.design == null:
			continue
		var crew_v: Variant = rec.get("crew", null)
		if not (crew_v is Array) or (crew_v as Array).is_empty():
			continue
		var crew_arr: Array = crew_v as Array
		# --- mechanic: repairs living parts while out of combat ---
		var mechanics := 0
		var gunners := 0
		var marines := 0
		for role_v: Variant in crew_arr:
			match str(role_v):
				"mechanic":
					mechanics += 1
				"gunner":
					gunners += 1
				"marine":
					marines += 1
		if mechanics > 0:
			var mdef := FleetData.crew_role("mechanic")
			var range_px: float = float(mdef.get("out_of_combat_range", 1400.0))
			var in_combat: bool = not _hostile_chars_aboard(v).is_empty()
			if not in_combat:
				var hostile: Vessel = Targeting.nearest_hostile(Targeting.center(v), v.team, range_px)
				in_combat = hostile != null
			if not in_combat:
				var amt: float = float(mdef.get("repair_hp_per_sec", 6.0)) * float(mechanics) * delta
				if amt > 0.0:
					var uids: Array = v.design.parts.keys()
					for uid_v: Variant in uids:
						var uid: int = int(uid_v)
						var cur: float = v.part_hp(uid)
						if cur > 0.0 and cur < v.part_hp_max(uid):
							v.repair_part(uid, amt)
		if gunners > 0:
			var gdef := FleetData.crew_role("gunner")
			var bonus: float = clampf(float(gdef.get("fire_rate_bonus", 0.25)) * float(gunners), 0.0, 4.0)
			if bonus > 0.0:
				var wc := _controller_for(v)
				if wc != null and not wc.weapons.is_empty():
					var extra: float = delta * bonus
					for w_v: Variant in wc.weapons:
						if not (w_v is Dictionary):
							continue
						var wd: Dictionary = w_v as Dictionary
						var cd: float = float(wd.get("cooldown", 0.0))
						if cd > 0.0:
							wd["cooldown"] = maxf(0.0, cd - extra)
		if marines > 0:
			var def_m := FleetData.crew_role("marine")
			var boarders: Array[Character] = _hostile_chars_aboard(v)
			if not boarders.is_empty():
				var dps: float = float(def_m.get("boarder_dps", 6.0)) * float(marines)
				var dmg: float = dps * delta
				for bc in boarders:
					if is_instance_valid(bc) and bc.alive:
						bc.take_damage(dmg, "kinetic", null)
				var stun_cd: float = 0.0
				var cd_v: Variant = rec.get("_marine_cd", 0.0)
				if cd_v is float or cd_v is int:
					stun_cd = float(cd_v) - delta
				if stun_cd <= 0.0:
					stun_cd = maxf(float(def_m.get("stun_every", 2.5)), 0.25)
					var stun_s: float = maxf(float(def_m.get("stun_seconds", 1.0)), 0.0)
					for bc2 in boarders:
						if is_instance_valid(bc2) and bc2.alive:
							bc2.stun(stun_s)
				rec["_marine_cd"] = stun_cd
			else:
				rec["_marine_cd"] = 0.0

# =============================================================================================
# Events
# =============================================================================================

func _on_vessel_claimed(data: Dictionary) -> void:
	var vv: Variant = data.get("vessel", null)
	if is_instance_valid(vv) and vv is Vessel:
		claim_vessel(vv as Vessel)

func _on_vessel_destroyed(data: Dictionary) -> void:
	var vv: Variant = data.get("vessel", null)
	if not is_instance_valid(vv) or not (vv is Vessel):
		return
	var v: Vessel = vv as Vessel
	var vid: int = v.get_instance_id()
	if units.has(vid):
		units.erase(vid)
		_selection_erase(v)
		if last_player_vessel == v:
			last_player_vessel = null
		_emit_changed()

func _on_player_respawned(data: Dictionary) -> void:
	var vv: Variant = data.get("vessel", null)
	if not is_instance_valid(vv) or not (vv is Vessel):
		return
	var v: Vessel = vv as Vessel
	var vid: int = v.get_instance_id()
	if not units.has(vid):
		var rec := _make_record(v, "player")
		units[vid] = rec
		_remove_ai(v)
		_emit_changed()

func _on_docked(data: Dictionary) -> void:
	var vv: Variant = data.get("vessel", null)
	var tv: Variant = data.get("target", null)
	if not is_instance_valid(vv) or not is_instance_valid(tv) or not (vv is Vessel) or not (tv is Vessel):
		return
	var rec := record_of(vv as Vessel)
	if rec.is_empty():
		return
	var target: Vessel = tv as Vessel
	var nm := str(target.get_meta("station_name", ""))
	if nm == "" and target.design != null:
		nm = str(target.design.name)
	rec["last_station"] = nm

# =============================================================================================
# Persistence
# =============================================================================================

func _clean_cargo(cargo: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	if cargo == null:
		return out
	for k_v: Variant in cargo.keys():
		var id: String = str(k_v)
		if id == "" or id.length() > 80:
			continue
		var q_v: Variant = cargo[k_v]
		var q := 0
		if q_v is int or q_v is float:
			q = int(q_v)
		if q > 0:
			out[id] = mini(q, MAX_CARGO_ITEM)
	return out

func _sanitize_stored_ship(entry: Variant) -> Dictionary:
	var out: Dictionary = {}
	if entry is Dictionary:
		var e: Dictionary = entry as Dictionary
		var bp := str(e.get("blueprint", ""))
		if bp == "" or ShipDesign.from_blueprint(bp) == null:
			return {}
		out["name"] = str(e.get("name", "")).left(80)
		out["blueprint"] = bp
		var hr_v: Variant = e.get("hp_ratio", 1.0)
		var hr := 1.0
		if hr_v is float or hr_v is int:
			hr = clampf(float(hr_v), 0.05, 1.0)
		out["hp_ratio"] = hr
		var cv: Variant = e.get("cargo", {})
		out["cargo"] = _clean_cargo(cv as Dictionary) if cv is Dictionary else {}
	elif entry is String or entry is StringName:
		var bp2 := str(entry)
		if bp2 == "" or ShipDesign.from_blueprint(bp2) == null:
			return {}
		out["name"] = ""
		out["blueprint"] = bp2
		out["hp_ratio"] = 1.0
		out["cargo"] = {}
	return out

func _order_to_save(order: Dictionary) -> Dictionary:
	var t: String = DroneOrders.type_of(order)
	if t == "" or t == DroneOrders.AUTO:
		return {"type": DroneOrders.AUTO}
	var out: Dictionary = {"type": t}
	var tv: Variant = order.get("target", null)
	match t:
		DroneOrders.MOVE:
			if tv is Vector2:
				out["pos"] = [_f(tv.x), _f(tv.y)]
		DroneOrders.GUARD:
			if tv is Vector2:
				out["pos"] = [_f(tv.x), _f(tv.y)]
			elif is_instance_valid(tv) and tv is Vessel:
				var trec := record_of(tv as Vessel)
				if not trec.is_empty():
					out["target_fid"] = int(trec.get("fid", 0))
				out["pos"] = [_f(Targeting.center(tv as Vessel).x), _f(Targeting.center(tv as Vessel).y)]
		DroneOrders.ATTACK:
			if is_instance_valid(tv) and tv is Vessel:
				var arec := record_of(tv as Vessel)
				if not arec.is_empty():
					out["target_fid"] = int(arec.get("fid", 0))
				out["pos"] = [_f(Targeting.center(tv as Vessel).x), _f(Targeting.center(tv as Vessel).y)]
		DroneOrders.MINE, DroneOrders.SALVAGE:
			var p: Vector2 = DroneOrders.target_point(order)
			if is_finite(p.x) and is_finite(p.y):
				out["pos"] = [_f(p.x), _f(p.y)]
		DroneOrders.RETURN:
			var cv: Variant = order.get("carrier", null)
			if is_instance_valid(cv) and cv is Vessel:
				var crec := record_of(cv as Vessel)
				if not crec.is_empty():
					out["carrier_fid"] = int(crec.get("fid", 0))
	return out

func _f(v: float) -> float:
	return v if is_finite(v) else 0.0

func save_data() -> Dictionary:
	var out_units: Array = []
	var active_center := Vector2.ZERO
	var active_v: Vessel = _player_active_vessel()
	if active_v != null and is_instance_valid(active_v):
		active_center = Targeting.center(active_v)
	for k_v: Variant in units.keys():
		var rec: Dictionary = units[k_v]
		var v: Vessel = _rec_vessel(rec)
		if v == null or not is_instance_valid(v) or v.is_queued_for_deletion() or v.design == null:
			continue
		var stored_ships: Array = []
		for s_v: Variant in _stored_list(rec, "stored_ships"):
			if s_v is Dictionary:
				var sd: Dictionary = s_v as Dictionary
				var bp_s := str(sd.get("blueprint", ""))
				if bp_s != "":
					stored_ships.append({
						"name": str(sd.get("name", "")).left(80),
						"blueprint": bp_s,
						"hp_ratio": clampf(float(sd.get("hp_ratio", 1.0)), 0.05, 1.0) if (sd.get("hp_ratio", 1.0) is float or sd.get("hp_ratio", 1.0) is int) else 1.0,
						"cargo": _clean_cargo(sd.get("cargo", {}) as Dictionary) if sd.get("cargo", {}) is Dictionary else {},
					})
		var stored_drones: Array = []
		for d_v: Variant in _stored_list(rec, "stored_drones"):
			var dbp := str(d_v)
			if dbp != "" and stored_drones.size() < 32 and ShipDesign.from_blueprint(dbp) != null:
				stored_drones.append(dbp)
		var crew_out: Array = []
		for cr_v: Variant in _crew_array(rec):
			var role := str(cr_v)
			if not FleetData.crew_role(role).is_empty() and crew_out.size() < MAX_CREW:
				crew_out.append(role)
		var offset: Vector2 = Targeting.center(v) - active_center
		if not is_finite(offset.x) or not is_finite(offset.y) or offset.length() > MAX_SPAWN_OFFSET:
			offset = offset.limit_length(MAX_SPAWN_OFFSET) if is_finite(offset.x) and is_finite(offset.y) else Vector2.ZERO
		out_units.append({
			"fid": int(rec.get("fid", 0)),
			"kind": str(rec.get("kind", "ship")),
			"name": str(rec.get("name", "")).left(80),
			"blueprint": _blueprint_of(v),
			"hp_ratio": clampf(hull_fraction(v), 0.02, 1.0),
			"cargo": _clean_cargo(v.cargo),
			"order": _order_to_save((rec.get("order", {}) as Dictionary) if (rec.get("order", {}) is Dictionary) else {}),
			"carrier_fid": int(rec.get("carrier_fid", 0)),
			"crew": crew_out,
			"stored_ships": stored_ships,
			"stored_drones": stored_drones,
			"last_station": str(rec.get("last_station", "")).left(120),
			"offset": [_f(offset.x), _f(offset.y)],
			"rot": _f(v.global_rotation),
		})
	return {
		"version": SAVE_VERSION,
		"units": out_units,
	}

static func _as_dict(v: Variant) -> Dictionary:
	return (v as Dictionary) if v is Dictionary else {}

static func _as_array(v: Variant) -> Array:
	return (v as Array) if v is Array else []

static func _as_str(v: Variant, max_len: int = 0) -> String:
	var s := ""
	if v is String:
		s = v
	elif v is StringName:
		s = String(v)
	if max_len > 0 and s.length() > max_len:
		s = s.left(max_len)
	return s

static func _as_int(v: Variant, fallback: int = 0) -> int:
	if v is int:
		return int(v)
	if v is float:
		return int(v) if is_finite(float(v)) else fallback
	if v is bool:
		return fallback
	return fallback

static func _as_float(v: Variant, fallback: float = 0.0) -> float:
	if v is int:
		return float(v)
	if v is float:
		return float(v) if is_finite(float(v)) else fallback
	return fallback

static func _as_vec2(v: Variant, fallback: Vector2 = Vector2.ZERO) -> Vector2:
	if v is Array and (v as Array).size() >= 2:
		var arr: Array = v as Array
		var x: Variant = arr[0]
		var y: Variant = arr[1]
		if (x is float or x is int) and (y is float or y is int):
			var fx := _as_float(x, NAN)
			var fy := _as_float(y, NAN)
			if is_finite(fx) and is_finite(fy):
				return Vector2(fx, fy)
	return fallback

func _apply_hp_ratio(vessel: Vessel, ratio: float) -> void:
	if vessel == null or not is_instance_valid(vessel) or vessel.design == null:
		return
	var r: float = clampf(ratio, 0.02, 1.0) if is_finite(ratio) else 1.0
	for uid_v: Variant in vessel.design.parts.keys():
		var uid: int = int(uid_v)
		vessel.hp[uid] = maxf(0.001, vessel.part_hp_max(uid) * r)

func _apply_cargo(vessel: Vessel, cargo_v: Variant) -> void:
	if vessel == null or not is_instance_valid(vessel):
		return
	vessel.cargo.clear()
	var d := _as_dict(cargo_v)
	for k_v: Variant in d.keys():
		var id := _as_str(k_v, 80)
		if id == "":
			continue
		var q: int = clampi(_as_int(d[k_v], 0), 0, MAX_CARGO_ITEM)
		if q > 0:
			vessel.cargo[id] = q

func _apply_design_to_active(pv: Vessel, design: ShipDesign) -> void:
	var player: Player = Game.player as Player
	var xf: Transform2D = pv.global_transform
	var vel: Vector2 = pv.linear_velocity
	var ang: float = pv.angular_velocity
	var prev_freeze: bool = pv.freeze
	var prev_mode: int = pv.freeze_mode
	pv.setup(design, {"team": C.TEAM_PLAYER, "xform": xf, "vel": vel, "ang_vel": ang})
	pv.freeze_mode = prev_mode
	pv.freeze = prev_freeze
	pv.linear_velocity = vel
	pv.angular_velocity = ang
	if pv.is_inside_tree():
		pv.reset_physics_interpolation()
	if player != null and is_instance_valid(player):
		if player.character != null and is_instance_valid(player.character) and player.seated:
			pv.pilot = player.character
		else:
			pv.pilot = player
	var cam_v: Variant = Game.camera
	if cam_v != null and is_instance_valid(cam_v) and cam_v is CameraRig:
		var rad: float = _design_radius(design)
		(cam_v as CameraRig).set_target(pv, maxf(rad, 24.0))

func _order_from_save(d: Dictionary, fid_map: Dictionary, fid_to_vessel: Dictionary, default_carrier: Vessel) -> Dictionary:
	var t: String = _as_str(d.get("type", ""))
	if not DroneOrders.is_valid_type(t) or t == DroneOrders.AUTO:
		return {"type": DroneOrders.AUTO}
	var pos := _as_vec2(d.get("pos", null), Vector2.INF)
	match t:
		DroneOrders.MOVE:
			if is_finite(pos.x) and is_finite(pos.y):
				return {"type": DroneOrders.MOVE, "target": pos}
			return {"type": DroneOrders.AUTO}
		DroneOrders.GUARD:
			var tf: int = _as_int(d.get("target_fid", 0), 0)
			if tf > 0 and fid_to_vessel.has(tf):
				var tv: Vessel = fid_to_vessel[tf]
				if tv != null and is_instance_valid(tv):
					return {"type": DroneOrders.GUARD, "target": tv}
			if is_finite(pos.x) and is_finite(pos.y):
				return {"type": DroneOrders.GUARD, "target": pos}
			return {"type": DroneOrders.AUTO}
		DroneOrders.ATTACK:
			var tf2: int = _as_int(d.get("target_fid", 0), 0)
			if tf2 > 0 and fid_to_vessel.has(tf2):
				var tv2: Vessel = fid_to_vessel[tf2]
				if tv2 != null and is_instance_valid(tv2):
					return {"type": DroneOrders.ATTACK, "target": tv2}
			if is_finite(pos.x) and is_finite(pos.y):
				return {"type": DroneOrders.GUARD, "target": pos}
			return {"type": DroneOrders.AUTO}
		DroneOrders.MINE, DroneOrders.SALVAGE:
			if is_finite(pos.x) and is_finite(pos.y):
				return {"type": t, "target": pos}
			return {"type": DroneOrders.AUTO}
		DroneOrders.RETURN:
			var cf: int = _as_int(d.get("carrier_fid", 0), 0)
			if cf > 0 and fid_to_vessel.has(cf):
				var cv: Vessel = fid_to_vessel[cf]
				if cv != null and is_instance_valid(cv):
					return {"type": DroneOrders.RETURN, "carrier": cv}
			if default_carrier != null and is_instance_valid(default_carrier):
				return {"type": DroneOrders.RETURN, "carrier": default_carrier}
			return {"type": DroneOrders.RETURN}
	return {"type": DroneOrders.AUTO}

## Restores the fleet from save data. Tolerant of missing/garbage fields: every value is clamped
## or skipped. Adopts the current player vessel for the saved active ship (re-applying its blueprint
## in place), then respawns owned AI ships/drones near the player when a world is available.
func load_data(d: Dictionary) -> void:
	reset()
	var entries := _as_array(d.get("units", []))
	var pv: Vessel = _player_active_vessel()
	if pv == null or not is_instance_valid(pv) or not pv.is_inside_tree():
		pv = null
	# --- pass 1: find the active player entry ---
	var active_entry: Dictionary = {}
	for e_v: Variant in entries:
		if not (e_v is Dictionary):
			continue
		var e: Dictionary = e_v as Dictionary
		if _as_str(e.get("kind", "")) == "player":
			active_entry = e
			break
	var fid_map: Dictionary = {}          # saved fid -> new fid
	var fid_to_vessel: Dictionary = {}    # saved fid -> Vessel
	var created: Array[Dictionary] = []   # {rec, saved_carrier_fid, old_fid}
	var active_rec: Dictionary = {}
	var active_fid_new: int = 0
	if pv != null and not active_entry.is_empty():
		var abp := _as_str(active_entry.get("blueprint", ""))
		var adesign: ShipDesign = ShipDesign.from_blueprint(abp) if abp != "" else null
		if adesign != null and not adesign.parts.is_empty() and adesign.kind != "station":
			var aname := _as_str(active_entry.get("name", ""), 80)
			if aname != "":
				adesign.name = aname
			_apply_design_to_active(pv, adesign)
		_apply_hp_ratio(pv, _as_float(active_entry.get("hp_ratio", 1.0), 1.0))
		_apply_cargo(pv, active_entry.get("cargo", {}))
		active_rec = _make_record(pv, "player")
		active_rec["order"] = {}
		_restore_meta_fields(active_rec, active_entry)
		units[pv.get_instance_id()] = active_rec
		_remove_ai(pv)
		var old_fid: int = _as_int(active_entry.get("fid", 0), 0)
		if old_fid > 0 and not fid_map.has(old_fid):
			fid_map[old_fid] = int(active_rec.get("fid", 0))
		fid_to_vessel[old_fid] = pv
		active_fid_new = int(active_rec.get("fid", 0))
		created.append({"rec": active_rec, "saved_carrier_fid": 0, "old_fid": old_fid})
	elif pv != null:
		active_rec = _make_record(pv, "player")
		active_rec["order"] = {}
		units[pv.get_instance_id()] = active_rec
		_remove_ai(pv)
		active_fid_new = int(active_rec.get("fid", 0))
		fid_to_vessel[0] = pv
	var base_center: Vector2 = Targeting.center(pv) if pv != null else Vector2.ZERO
	# --- pass 2: respawn the other owned units (AI ships / mothership / drones) ---
	var world: Node = null
	if pv != null and pv.get_parent() != null and pv.get_parent().is_inside_tree():
		world = pv.get_parent()
	else:
		var wv: Variant = Game.world
		if is_instance_valid(wv) and wv is Node and (wv as Node).is_inside_tree():
			world = wv as Node
	var skipped_active := false
	for e2_v: Variant in entries:
		if not (e2_v is Dictionary):
			continue
		var e2: Dictionary = e2_v as Dictionary
		var kind_s: String = _as_str(e2.get("kind", "ship"))
		var bp: String = _as_str(e2.get("blueprint", ""))
		if not (bp is String) or bp == "":
			continue
		if kind_s == "player":
			if not skipped_active:
				skipped_active = true
				continue
			kind_s = "ship"
		if world == null:
			continue
		var design: ShipDesign = ShipDesign.from_blueprint(bp)
		if design == null or design.parts.is_empty() or design.kind == "station":
			continue
		var nm := _as_str(e2.get("name", ""), 80)
		if nm != "":
			design.name = nm
		var off := _as_vec2(e2.get("offset", null), Vector2.ZERO)
		if off.length() > MAX_SPAWN_OFFSET:
			off = off.limit_length(MAX_SPAWN_OFFSET)
		var rot := _as_float(e2.get("rot", pv.global_rotation if pv != null else 0.0), 0.0)
		var pos: Vector2 = base_center + off
		if pv == null:
			var sp_v: Variant = (world as Object).get("spawn_point")
			pos = (sp_v if sp_v is Vector2 else Vector2.ZERO) + off
		var v := Vessel.new()
		v.name = "OwnedShip"
		world.add_child(v)
		v.setup(design, {"team": C.TEAM_PLAYER, "pos": pos, "rot": rot})
		_apply_hp_ratio(v, _as_float(e2.get("hp_ratio", 1.0), 1.0))
		_apply_cargo(v, e2.get("cargo", {}))
		var k: String = kind_s if ["ship", "drone", "mothership"].has(kind_s) else _ai_kind_for(v)
		if k == "drone" and not _valid_drone_design(design):
			k = _ai_kind_for(v)
		var rec := _make_record(v, k)
		_restore_meta_fields(rec, e2)
		rec["order"] = {}  # resolved after fid map is complete
		rec["_saved_order"] = e2.get("order", {})
		var old_fid2: int = _as_int(e2.get("fid", 0), 0)
		if old_fid2 > 0 and fid_map.has(old_fid2):
			# duplicate fid: assign a fresh record fid
			rec["fid"] = _next_fid
			_next_fid += 1
		if old_fid2 > 0 and not fid_map.has(old_fid2):
			fid_map[old_fid2] = int(rec.get("fid", 0))
		fid_to_vessel[old_fid2] = v
		units[v.get_instance_id()] = rec
		created.append({"rec": rec, "saved_carrier_fid": _as_int(e2.get("carrier_fid", e2.get("docked_to", 0)), 0), "old_fid": old_fid2})
	# --- pass 3: resolve carrier links and orders ---
	var default_carrier: Vessel = pv
	for item_v: Variant in created:
		var item: Dictionary = item_v as Dictionary
		var rec2: Dictionary = item.get("rec", {}) as Dictionary
		if rec2.is_empty():
			continue
		var v2: Vessel = _rec_vessel(rec2)
		if v2 == null or not is_instance_valid(v2):
			continue
		var scf: int = int(item.get("saved_carrier_fid", 0))
		if scf > 0:
			var cf_new: int = int(fid_map.get(scf, 0))
			var car := _find_vessel_by_fid(cf_new)
			if car != null and car != v2:
				rec2["carrier_fid"] = cf_new
				rec2["docked_to"] = cf_new
		if str(rec2.get("kind", "")) == "player":
			rec2.erase("_saved_order")
			continue
		var saved_order := _as_dict(rec2.get("_saved_order", {}))
		rec2.erase("_saved_order")
		var ord := _order_from_save(saved_order, fid_map, fid_to_vessel, default_carrier)
		rec2["order"] = ord
		_ensure_ai(v2, ord)
	if not active_rec.is_empty():
		active_rec.erase("_saved_order")
	# Leave a clean roster even with zero valid entries: the active player vessel is re-synced.
	_emit_changed()

func _restore_meta_fields(rec: Dictionary, e: Dictionary) -> void:
	var stored_ships: Array = []
	for s_v: Variant in _as_array(e.get("stored_ships", [])):
		var ss := _sanitize_stored_ship(s_v)
		if not ss.is_empty() and stored_ships.size() < MAX_STORED:
			stored_ships.append(ss)
	rec["stored_ships"] = stored_ships
	var stored_drones: Array = []
	for d_v: Variant in _as_array(e.get("stored_drones", [])):
		var dbp := _as_str(d_v, 0)
		if dbp == "" or stored_drones.size() >= 32:
			continue
		var dd := ShipDesign.from_blueprint(dbp)
		if dd != null and not dd.parts.is_empty():
			stored_drones.append(dbp)
	rec["stored_drones"] = stored_drones
	var crew: Array = []
	for c_v: Variant in _as_array(e.get("crew", [])):
		var role := _as_str(c_v, 32)
		if not FleetData.crew_role(role).is_empty() and crew.size() < MAX_CREW:
			crew.append(role)
	rec["crew"] = crew
	rec["last_station"] = _as_str(e.get("last_station", ""), 120)

## Clears the roster for a new game: owned AI ships/drones are freed, records/selection reset.
## The player's current vessel is left untouched and auto-registered again on the next tick.
func reset() -> void:
	var keep: Vessel = _player_active_vessel()
	for k_v: Variant in units.keys():
		var rec: Dictionary = units[k_v]
		var v: Vessel = _rec_vessel(rec)
		if v != null and is_instance_valid(v) and not v.is_queued_for_deletion() and v != keep and bool(rec.get("owned", true)):
			_remove_ai(v)
			v.queue_free()
	units.clear()
	selected.clear()
	last_player_vessel = null
	_next_fid = 1
	_launch_side = 0
	_emit_changed()

## Test / scenario helper: spawns a fresh owned vessel near `pos` into the current world and adds
## it to the roster with an AI controller (used for motherships, escorts and demos).
func deploy_owned(design: ShipDesign, pos: Vector2, rot: float = 0.0, kind: String = "ship") -> Vessel:
	if design == null or design.parts.is_empty():
		return null
	var world: Variant = Game.world
	if not is_instance_valid(world) or not (world is Node) or not (world as Node).is_inside_tree():
		return null
	var v := Vessel.new()
	v.name = "OwnedShip"
	(world as Node).add_child(v)
	v.setup(design, {"team": C.TEAM_PLAYER, "pos": pos, "rot": rot})
	var k: String = kind
	if k == "" or not ["player", "ship", "drone", "mothership"].has(k):
		k = _default_owned_kind(v)
	var rec := register_owned(v, k)
	if rec.is_empty():
		return null
	if k != "player":
		var anchor: Variant = pos
		if Game.player != null and is_instance_valid(Game.player):
			var pv: Variant = Game.player.get("vessel")
			if is_instance_valid(pv) and pv is Vessel and pv != v:
				anchor = pv as Vessel
		rec["order"] = {"type": DroneOrders.GUARD, "target": anchor}
		_ensure_ai(v, rec["order"] as Dictionary)
	return v
