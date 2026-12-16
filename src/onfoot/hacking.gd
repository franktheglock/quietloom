class_name Hacking
extends RefCounted
## Interaction / hacking rules for on-foot play. Pure helpers: OnFootPlayer owns the hold timer
## (progress ring) and calls `Hacking.apply()` when a hack completes.
##
## Targets (within 16 px of the character):
##   door (interior "door")   1.2 s  toggle lock
##   enemy helm               2.0 s  "Claim vessel" when no living, conscious hostile crew with
##                                   alive_crew is aboard; otherwise 3.0 s "Sabotage helm"
##   own helm                 press  "Sit at helm" (handled by OnFootPlayer / Player)
##   reactor core prop        3.0 s  scram power (energy = 0, power_mult = 0.2 for 20 s, rooms dark)
##   internal turret prop     2.5 s  Ev "turret_hack" {vessel, prop, seconds}
##   crate prop               1.0 s  loot via Ev "loot" {items} (prop marked looted)
##
## Events emitted: "turret_hack", "vessel_claimed", "loot", plus "door_hacked" / "loot" helpers.

const HACK_RANGE := 16.0
const TIME_DOOR := 1.2
const TIME_CLAIM := 2.0
const TIME_SABOTAGE := 3.0
const TIME_REACTOR := 3.0
const TIME_TURRET := 2.5
const TIME_CRATE := 1.0

const SCRAM_SECONDS := 20.0
const REACTOR_POWER_MULT := 0.2
const TURRET_HACK_SECONDS := 60.0

## Loot pools for searched crates: resource id -> [min, max].
const LOOT_ROUNDS: Array = [["ammo_rounds", 8, 20], ["ammo_slugs", 4, 10]]
const LOOT_RESOURCES: Array = [
	["ferrite_plate", 1, 3], ["copper_wire", 1, 2], ["circuits", 1, 2],
	["carbon_fiber", 1, 2], ["medkit", 1, 1], ["oxygen_can", 1, 1], ["fuel_cell", 1, 2],
]

# --- geometry helpers --------------------------------------------------------------------------

static func point_rect_dist(p: Vector2, r: Rect2) -> float:
	var cx: float = clampf(p.x, r.position.x, r.position.x + r.size.x)
	var cy: float = clampf(p.y, r.position.y, r.position.y + r.size.y)
	return Vector2(cx, cy).distance_to(p)

static func tile_rect(t: Vector2i) -> Rect2:
	return Rect2(float(t.x) * float(C.ITILE), float(t.y) * float(C.ITILE), float(C.ITILE), float(C.ITILE))

static func prop_rect(prop: Dictionary) -> Rect2:
	var t_v: Variant = prop.get("tile", Vector2i.ZERO)
	var t: Vector2i = t_v if t_v is Vector2i else Vector2i.ZERO
	return tile_rect(t)

static func door_rect(door: Variant) -> Rect2:
	if door == null or not (door is Object) or not is_instance_valid(door):
		return Rect2()
	var tiles_v: Variant = door.get("tiles")
	if not (tiles_v is Array) or (tiles_v as Array).is_empty():
		var p_v: Variant = door.get("pos")
		var p: Vector2 = p_v if p_v is Vector2 else Vector2.ZERO
		return Rect2(p, Vector2.ZERO)
	var min_x := 1 << 30
	var min_y := 1 << 30
	var max_x := -(1 << 30)
	var max_y := -(1 << 30)
	for t_v2: Variant in (tiles_v as Array):
		if not (t_v2 is Vector2i):
			continue
		var t: Vector2i = t_v2
		min_x = mini(min_x, t.x)
		min_y = mini(min_y, t.y)
		max_x = maxi(max_x, t.x)
		max_y = maxi(max_y, t.y)
	return Rect2(float(min_x) * float(C.ITILE), float(min_y) * float(C.ITILE), float(max_x - min_x + 1) * float(C.ITILE), float(max_y - min_y + 1) * float(C.ITILE))

static func door_dist(door: Variant, p: Vector2) -> float:
	return point_rect_dist(p, door_rect(door))

# --- crew / vessel state -----------------------------------------------------------------------

## True when `vessel` still has a living, conscious crew member with `alive_crew == true` whose
## team is hostile to the player.
static func has_hostile_crew(vessel: Vessel) -> bool:
	if vessel == null or not is_instance_valid(vessel):
		return false
	var inter: ShipInterior = vessel.get_interior()
	if inter == null:
		return false
	for o_v: Variant in inter.occupants:
		if not is_instance_valid(o_v) or not (o_v is Character):
			continue
		var c: Character = o_v as Character
		if c.vessel != vessel or not c.alive or c.knocked_out:
			continue
		if not c.alive_crew:
			continue
		if C.hostile(C.TEAM_PLAYER, c.team):
			return true
	return false

## Stops a vessel's AI brain and commands the flight-assist brake so the ship comes to rest.
static func stop_brain(v: Vessel) -> void:
	if v == null or not is_instance_valid(v):
		return
	var c: Dictionary = v.control
	c["thrust"] = Vector2.ZERO
	c["turn"] = 0.0
	c["boost"] = false
	c["brake"] = true
	c["fire"] = {}
	var b: Variant = v.brain
	if b != null and is_instance_valid(b) and b is Node:
		var bn: Node = b as Node
		if "state" in bn:
			bn.set("state", "dead")
		bn.set_physics_process(false)
		bn.set_process(false)
		bn.set_meta("disabled", true)

# --- target classification ---------------------------------------------------------------------

## Classifies a prop into an interaction target dictionary, or {} when it cannot be used.
## `own_vessel` is the vessel the player currently pilots (may be null / a different vessel).
static func classify_prop(prop: Dictionary, vessel: Vessel, own_vessel: Variant, key: String) -> Dictionary:
	if prop.is_empty() or vessel == null or not is_instance_valid(vessel):
		return {}
	var kind := str(prop.get("kind", ""))
	match kind:
		"prop_helm":
			if vessel == own_vessel or vessel.team == C.TEAM_PLAYER:
				return {"type": "sit", "prompt": "%s: Sit at helm" % key, "hold": false, "duration": 0.0, "prop": prop}
			if has_hostile_crew(vessel):
				return {"type": "sabotage", "prompt": "Hold %s: Sabotage helm" % key, "hold": true, "duration": TIME_SABOTAGE, "prop": prop, "label": "Sabotage helm"}
			return {"type": "claim", "prompt": "Hold %s: Claim vessel" % key, "hold": true, "duration": TIME_CLAIM, "prop": prop, "label": "Claim vessel"}
		"prop_core":
			return {"type": "reactor", "prompt": "Hold %s: Hack reactor" % key, "hold": true, "duration": TIME_REACTOR, "prop": prop, "label": "Hack reactor"}
		"prop_turret":
			return {"type": "turret", "prompt": "Hold %s: Hack turret" % key, "hold": true, "duration": TIME_TURRET, "prop": prop, "label": "Hack turret"}
		"prop_crate":
			if bool(prop.get("looted", false)):
				return {}
			return {"type": "crate", "prompt": "%s: Search crate" % key, "hold": false, "duration": TIME_CRATE, "prop": prop, "label": "Searching crate"}
		_:
			return {}

## Classifies an interior door as a hackable target, or {} when it is not one (exterior hatches,
## dynamic dock tubes, broken doors and doors on your own / friendly vessels are skipped).
## Your own ship's doors simply auto-open as you walk up to them; hacking is only for other ships.
static func classify_door(door: Variant, key: String, vessel: Vessel = null, own_vessel: Variant = null) -> Dictionary:
	if door == null or not (door is Object) or not is_instance_valid(door):
		return {}
	var kind := str(door.get("kind"))
	if kind != "door":
		return {}
	if bool(door.get("broken")):
		return {}
	if vessel != null:
		if vessel.team == C.TEAM_PLAYER:
			return {}
		if own_vessel != null and is_instance_valid(own_vessel) and vessel == own_vessel:
			return {}
	return {"type": "door", "prompt": "Hold %s: Hack door" % key, "hold": true, "duration": TIME_DOOR, "door": door, "label": "Hacking door"}

# --- applying a completed hack -----------------------------------------------------------------

## Applies the effect of a completed hack. Returns true when something changed.
static func apply(target: Dictionary, vessel: Vessel, actor: Character, gm: Gadgets) -> bool:
	if target.is_empty() or vessel == null or not is_instance_valid(vessel):
		return false
	var type := str(target.get("type", ""))
	var inter: ShipInterior = vessel.get_interior()
	if inter == null:
		return false
	match type:
		"door":
			var door: Variant = target.get("door", null)
			if door == null or not (door is Object) or not is_instance_valid(door):
				return false
			if not inter.doors.has(door) or bool(door.get("broken")):
				return false
			inter.set_door_locked(door, not bool(door.get("locked")))
			var now_locked := bool(door.get("locked"))
			var dpos_v: Variant = door.get("pos")
			var dpos: Vector2 = dpos_v if dpos_v is Vector2 else Vector2.ZERO
			Sfx.play_at("hack_ok", vessel.to_global(dpos), 0.7)
			Ev.emit("door_hacked", {"vessel": vessel, "door": door, "locked": now_locked, "by": actor})
			return true
		"claim":
			if has_hostile_crew(vessel):
				Sfx.play_at("hack_fail", vessel.global_position, 0.6)
				return false
			vessel.team = C.TEAM_PLAYER
			vessel.is_derelict = false
			stop_brain(vessel)
			Sfx.play("hack_ok", 0.8)
			Ev.emit("vessel_claimed", {"vessel": vessel})
			Ev.toast("Vessel claimed", "good")
			return true
		"sabotage":
			stop_brain(vessel)
			Sfx.play_at("hack_ok", vessel.global_position, 0.7)
			Ev.toast("Helm sabotaged", "good")
			Ev.emit("helm_sabotaged", {"vessel": vessel, "by": actor})
			return true
		"reactor":
			vessel.energy = 0.0
			vessel.power_mult = REACTOR_POWER_MULT
			for rid_v: Variant in inter.rooms.keys():
				var rid: int = int(rid_v)
				inter.set_room_lit(rid, false)
				if gm != null:
					gm.schedule_relight(vessel, rid, SCRAM_SECONDS)
			if gm != null:
				gm.schedule_power_restore(vessel, SCRAM_SECONDS)
			Sfx.play_at("hack_ok", vessel.global_position, 0.7)
			Ev.toast("Reactor scrammed", "good")
			Ev.emit("reactor_scrammed", {"vessel": vessel, "seconds": SCRAM_SECONDS, "by": actor})
			return true
		"turret":
			var prop: Dictionary = target.get("prop", {})
			if prop.is_empty() or not inter.props.has(prop):
				return false
			Sfx.play_at("hack_ok", vessel.to_global(prop_tile_center(prop)), 0.7)
			Ev.emit("turret_hack", {"vessel": vessel, "prop": prop, "seconds": TURRET_HACK_SECONDS})
			Ev.toast("Turret hacked", "good")
			return true
		"crate":
			var cprop_v: Variant = target.get("prop", null)
			if not (cprop_v is Dictionary):
				return false
			var cprop: Dictionary = cprop_v
			if bool(cprop.get("looted", false)) or not inter.props.has(cprop):
				return false
			cprop["looted"] = true
			var rng := RandomNumberGenerator.new()
			rng.seed = hash([int(cprop.get("tile", Vector2i.ZERO).x), int(cprop.get("tile", Vector2i.ZERO).y), vessel.get_instance_id()])
			var items := make_loot(rng)
			# Scavenger crew perk: extra yield from searched crates, and the loot actually goes
			# into the shared Inventory bank (it used to only emit the event).
			if Game.has_meta("ship_crew"):
				var sc_v: Variant = Game.get_meta("ship_crew")
				if sc_v is ShipCrew and is_instance_valid(sc_v):
					items = (sc_v as ShipCrew).apply_scavenge(items)
			var inv_loot := Inventory.current()
			if inv_loot != null:
				for lid_v: Variant in items:
					inv_loot.add(str(lid_v), int(items[lid_v]))
			Sfx.play_at("pickup", vessel.to_global(prop_tile_center(cprop)), 0.7)
			Ev.emit("loot", {"items": items, "vessel": vessel, "by": actor})
			Ev.toast("Found: %s" % loot_text(items), "good")
			return true
		_:
			return false

static func prop_tile_center(prop: Dictionary) -> Vector2:
	var t_v: Variant = prop.get("tile", Vector2i.ZERO)
	if not (t_v is Vector2i):
		return Vector2.ZERO
	var t: Vector2i = t_v
	return Vector2((float(t.x) + 0.5) * float(C.ITILE), (float(t.y) + 0.5) * float(C.ITILE))

## Deterministic-ish small loot bundle: a little ammo plus one or two resources.
static func make_loot(rng: RandomNumberGenerator) -> Dictionary:
	var items: Dictionary = {}
	var ammo_pick: Array = LOOT_ROUNDS[rng.randi_range(0, LOOT_ROUNDS.size() - 1)]
	items[str(ammo_pick[0])] = rng.randi_range(int(ammo_pick[1]), int(ammo_pick[2]))
	var n_res := rng.randi_range(1, 2)
	var used: Dictionary = {}
	var guard := 0
	while n_res > 0 and guard < 12:
		guard += 1
		var pick: Array = LOOT_RESOURCES[rng.randi_range(0, LOOT_RESOURCES.size() - 1)]
		var id := str(pick[0])
		if used.has(id):
			continue
		used[id] = true
		items[id] = int(items.get(id, 0)) + rng.randi_range(int(pick[1]), int(pick[2]))
		n_res -= 1
	return items

static func loot_text(items: Dictionary) -> String:
	var parts: Array[String] = []
	for k_v: Variant in items:
		parts.append("%s x%d" % [str(k_v).replace("_", " "), int(items[k_v])])
	return ", ".join(parts)
