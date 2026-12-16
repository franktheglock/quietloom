class_name SalvageManager
extends RefCounted
## Scrapping derelicts/wrecks and salvage tracking. A pilot docked to (or close beside) a
## derelict can scrap it for parts and trade goods that go straight into the shared Inventory
## bank; the wreck is removed from the system and remembered as scrapped in save provider "scrap".
## Existing Salvage pickups from destroyed ships still collect into vessel cargo (and dock into
## the bank through Inventory.on_docked); "cargo_collected" and "salvage_collected" feed missions.

const SAVE_KEY := "scrap"
const SAVE_VERSION := 1
const SCRAP_RANGE := 420.0
const SCRAP_REACH_FOOT := 90.0

var inventory: Inventory = null
var scrapped: Dictionary = {}        # "sid:wreck_id" -> true
var _disposed: bool = false

func _init(p_register_save: bool = true) -> void:
	if p_register_save:
		Save.register(self, SAVE_KEY)

func dispose() -> void:
	if _disposed:
		return
	_disposed = true
	var cur: Variant = Save.providers.get(SAVE_KEY, null)
	if cur == self:
		Save.unregister(SAVE_KEY)

func reset() -> void:
	scrapped.clear()

func _inv() -> Inventory:
	if inventory != null:
		return inventory
	return Inventory.current()

# --- scrap eligibility ------------------------------------------------------------------------

func is_scrap_target(v: Variant) -> bool:
	if not (v is Vessel) or not is_instance_valid(v):
		return false
	var ves := v as Vessel
	if ves.is_queued_for_deletion() or ves.design == null:
		return false
	if ves.team == C.TEAM_PLAYER:
		return false
	if ves.kind == "station" or bool(ves.get_meta("station", false)):
		return false
	if not ves.is_derelict and not bool(ves.get_meta("wreck", false)):
		return false
	return true

func wreck_key(v: Vessel) -> String:
	if v == null or not is_instance_valid(v):
		return ""
	var sid := int(v.get_meta("system_id", -1))
	if sid < 0 and Game.system is StarSystem:
		sid = (Game.system as StarSystem).sid
	var wid := int(v.get_meta("wreck_id", -1))
	if wid >= 0:
		return "%d:%d" % [sid, wid]
	return "v:%d" % v.get_instance_id()

func is_scrapped(v: Vessel) -> bool:
	if v == null or not is_instance_valid(v):
		return false
	if bool(v.get_meta("scrapped", false)):
		return true
	return scrapped.has(wreck_key(v))

## Nearest scrap-eligible derelict to a world position within max_dist (host position = COM).
func target_near(from_pos: Vector2, max_dist: float = SCRAP_RANGE, exclude: Vessel = null) -> Vessel:
	if not is_inside_tree_ok():
		return null
	var best: Vessel = null
	var best_d := max_dist
	for n_v: Node in _tree_nodes("vessels"):
		if not (n_v is Vessel):
			continue
		var v := n_v as Vessel
		if v == exclude or not is_scrap_target(v) or is_scrapped(v):
			continue
		var d := Targeting.center(v).distance_to(from_pos)
		if d <= best_d:
			best_d = d
			best = v
	return best

func _tree_nodes(group: String) -> Array:
	var loop := Engine.get_main_loop()
	if not (loop is SceneTree):
		return []
	return (loop as SceneTree).get_nodes_in_group(group)

func is_inside_tree_ok() -> bool:
	var loop := Engine.get_main_loop()
	return loop is SceneTree

## Scrap target for the player: a wreck docked directly to the piloted ship wins, otherwise the
## nearest derelict within range of the ship.
func target_for_player(player: Variant, from_pos: Vector2 = Vector2.ZERO) -> Vessel:
	if player == null or not is_instance_valid(player):
		return null
	var pv: Variant = (player as Object).get("vessel")
	if not (pv is Vessel) or not is_instance_valid(pv):
		return null
	var ship := pv as Vessel
	if Boarding.is_docked(ship):
		for lv: Vessel in Boarding.linked_vessels(ship, false):
			if is_scrap_target(lv) and not is_scrapped(lv):
				return lv
	var pos := from_pos
	if pos == Vector2.ZERO:
		pos = Targeting.center(ship)
	return target_near(pos, SCRAP_RANGE, ship)

# --- scrapping --------------------------------------------------------------------------------

## Deterministic scrap yield for a wreck: hull/armor -> plates/alloy, cargo -> wire/circuits,
## thrusters/reactors -> fuel cells/copper wire, plus a small trade-goods bundle.
func scrap_yields(v: Vessel) -> Dictionary:
	var out: Dictionary = {}
	if v == null or not is_instance_valid(v) or v.design == null:
		return out
	var key := wreck_key(v)
	var rng := RandomNumberGenerator.new()
	rng.seed = hash("%d|%s" % [int(Game.galaxy_seed), key])
	var tier := clampi(int(v.get_meta("tier", 1)), 1, 3)
	var hull_count := 0
	var cargo_count := 0
	var reactor_count := 0
	var thruster_count := 0
	var armor_count := 0
	for uid_v: Variant in v.design.parts:
		var p_v: Variant = v.design.parts[uid_v]
		if not (p_v is Dictionary):
			continue
		var def_id := str((p_v as Dictionary).get("def", ""))
		if def_id.begins_with("hull") or def_id == "hull_wedge":
			hull_count += 1
		elif def_id.begins_with("armor"):
			armor_count += 1
		elif def_id.begins_with("cargo"):
			cargo_count += 1
		elif def_id.begins_with("reactor"):
			reactor_count += 1
		elif def_id.begins_with("thruster"):
			thruster_count += 1
	var plates := maxi(2, 2 + hull_count + armor_count + tier * rng.randi_range(1, 2))
	out["ferrite_plate"] = int(out.get("ferrite_plate", 0)) + plates
	if armor_count > 0 or tier >= 2:
		out["titanium_alloy"] = int(out.get("titanium_alloy", 0)) + maxi(1, armor_count + rng.randi_range(0, tier))
	out["copper_wire"] = int(out.get("copper_wire", 0)) + maxi(1, cargo_count + thruster_count + rng.randi_range(1, 2))
	if cargo_count > 0 or rng.randf() < 0.6:
		out["circuits"] = int(out.get("circuits", 0)) + maxi(1, cargo_count + rng.randi_range(0, 1))
	if reactor_count > 0 or rng.randf() < 0.55:
		out["fuel_cell"] = int(out.get("fuel_cell", 0)) + maxi(1, reactor_count + rng.randi_range(0, 1))
	if rng.randf() < 0.25 + 0.1 * float(tier):
		out["carbon_fiber"] = int(out.get("carbon_fiber", 0)) + rng.randi_range(1, 2)
	if rng.randf() < 0.15 + 0.1 * float(tier):
		out["lumen_crystal"] = int(out.get("lumen_crystal", 0)) + 1
	if rng.randf() < 0.08 + 0.06 * float(tier):
		out["glass"] = int(out.get("glass", 0)) + rng.randi_range(1, 2)
	if rng.randf() < 0.10:
		out["ammo_rounds"] = int(out.get("ammo_rounds", 0)) + rng.randi_range(6, 16)
	return out

## Scrap a derelict: adds yields to the Inventory bank, removes the wreck from its system and
## records it so it never respawns. Returns {ok, reason, yields, key}.
func scrap(v: Variant, inv_override: Inventory = null) -> Dictionary:
	if not (v is Vessel) or not is_instance_valid(v):
		return {"ok": false, "reason": "No wreck in reach."}
	var ves := v as Vessel
	if not is_scrap_target(ves):
		return {"ok": false, "reason": "That cannot be scrapped."}
	if is_scrapped(ves):
		return {"ok": false, "reason": "Already scrapped."}
	var inv := inv_override if inv_override != null else _inv()
	if inv == null:
		return {"ok": false, "reason": "No inventory to store scrap."}
	var key := wreck_key(ves)
	var yields := scrap_yields(ves)
	# Scavenger crew perk: +25% scrap yield while a Scavenger is aboard the player's ship.
	var scav_mult := 1.0
	if Game.has_meta("ship_crew"):
		var sc_v: Variant = Game.get_meta("ship_crew")
		if sc_v is ShipCrew and is_instance_valid(sc_v):
			scav_mult = (sc_v as ShipCrew).salvage_yield_mult()
	var stored: Dictionary = {}
	for id_v: Variant in yields:
		var id := str(id_v)
		var qty := int(yields[id_v])
		if qty <= 0:
			continue
		if scav_mult > 1.0:
			qty = maxi(qty + 1, int(ceil(float(qty) * scav_mult)))
		var added := inv.add(id, qty)
		if added > 0:
			stored[id] = added
	scrapped[key] = true
	ves.set_meta("scrapped", true)
	var sid := int(ves.get_meta("system_id", -1))
	if sid < 0 and Game.system is StarSystem:
		sid = (Game.system as StarSystem).sid
	_remove_from_system(ves)
	var total := 0
	for id2_v: Variant in stored:
		total += int(stored[id2_v])
	var names: Array[String] = []
	for id3_v: Variant in stored:
		names.append("%s x%d" % [str(DB.res(str(id3_v)).get("name", str(id3_v))), int(stored[id3_v])])
	var summary := ", ".join(names)
	Ev.toast("Scrapped wreck: %s" % summary if summary != "" else "Scrapped wreck", "good")
	Sfx.play("pickup", 0.65)
	Ev.emit("wreck_scrapped", {
		"vessel": ves, "key": key, "system_id": sid,
		"wreck_id": int(ves.get_meta("wreck_id", -1)), "yields": stored, "total": total,
	})
	Ev.emit("salvage_collected", {"items": stored, "source": "scrap", "key": key, "system_id": sid})
	if ves.get_parent() != null:
		ves.get_parent().remove_child(ves)
	ves.queue_free()
	return {"ok": true, "reason": "", "yields": stored, "key": key, "total": total}

func _remove_from_system(v: Vessel) -> void:
	var sys := Game.system as StarSystem
	if sys == null:
		return
	if sys.wrecks.has(v):
		sys.wrecks.erase(v)
	var wid := int(v.get_meta("wreck_id", -1))
	if wid >= 0 and sys.details.has("wrecks"):
		var wr_v: Variant = sys.details.get("wrecks", [])
		if wr_v is Array:
			var arr: Array = wr_v as Array
			for i in range(arr.size() - 1, -1, -1):
				var rec_v: Variant = arr[i]
				if rec_v is Dictionary and int((rec_v as Dictionary).get("id", -1)) == wid:
					arr.remove_at(i)

## Removes wrecks that were already scrapped from a freshly built system (after warp/new game/load).
func apply_to_system(sys: StarSystem) -> void:
	if sys == null or not is_instance_valid(sys):
		return
	var sid := sys.sid
	var removed: Array = []
	for w_v: Variant in sys.wrecks:
		if not (w_v is Vessel) or not is_instance_valid(w_v):
			continue
		var wv := w_v as Vessel
		var wid := int(wv.get_meta("wreck_id", -1))
		var wkey := "%d:%d" % [sid, wid] if wid >= 0 else wreck_key(wv)
		if scrapped.has(wkey) or scrapped.has(wreck_key(wv)):
			removed.append(wv)
	for r_v: Variant in removed:
		var rv := r_v as Vessel
		sys.wrecks.erase(rv)
		if rv.get_parent() != null:
			rv.get_parent().remove_child(rv)
		rv.queue_free()
	if removed.is_empty() or not sys.details.has("wrecks"):
		return
	var arr_v: Variant = sys.details.get("wrecks", [])
	if not (arr_v is Array):
		return
	var arr2: Array = arr_v as Array
	for i in range(arr2.size() - 1, -1, -1):
		var rec_v: Variant = arr2[i]
		if rec_v is Dictionary and scrapped.has("%d:%d" % [sid, int((rec_v as Dictionary).get("id", -1))]):
			arr2.remove_at(i)

## Scrap while on foot next to a derelict (not normally reachable in space, kept for tests/docked).
func scrap_near_foot(pos: Vector2, inv_override: Inventory = null) -> Dictionary:
	var target := target_near(pos, SCRAP_REACH_FOOT)
	if target == null:
		return {"ok": false, "reason": "No wreck in reach."}
	return scrap(target, inv_override)

# --- persistence ------------------------------------------------------------------------------

func save_data() -> Dictionary:
	var out: Dictionary = {}
	for k_v: Variant in scrapped:
		if bool(scrapped[k_v]):
			out[str(k_v)] = true
	return {"version": SAVE_VERSION, "scrapped": out}

func load_data(d: Dictionary) -> void:
	scrapped.clear()
	var sv: Variant = d.get("scrapped", {})
	if sv is Dictionary:
		for k_v: Variant in (sv as Dictionary):
			if bool((sv as Dictionary)[k_v]):
				scrapped[str(k_v)] = true
	if Game.system is StarSystem:
		apply_to_system(Game.system as StarSystem)
