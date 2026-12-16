class_name StationServices
extends RefCounted
## Station non-market services: shipyard (repair + reputation-discounted blueprint unlocks),
## hangar (store/retrieve owned ships as design blueprints), crew office (hire applicants; uses a
## FleetManager if one is present, otherwise a local roster), bar (rumours / signal hints / buying
## a phrase in the local tongue) and last-safe-station tracking for the death rules.
## Save provider: "services".

const SAVE_KEY := "services"
const SAVE_VERSION := 1
const HANGAR_MAX := 4
const CREW_MAX := 8
const PHRASE_COST := 120
const CREW_ROLES: Array[String] = ["Gunner", "Engineer", "Medic", "Deckhand", "Navigator"]
const CREW_NAMES: Array[String] = ["Mira Sol", "Bram Tallow", "Yuki Ren", "Ossa Vane", "Dax Corrow", "Pella Quist", "Tarn Ives", "Sefa Orr", "Lio Marrow", "Grey Anthem"]

var reputation: ReputationManager = null
var market: MarketManager = null
var missions: MissionManager = null
var language: LanguageManager = null
var inventory: Inventory = null

var hangars: Dictionary = {}        # station_key -> Array[Dictionary] (ShipDesign.to_dict())
var crew_roster_data: Array = []    # [{name, role, station_key, hired_at}]
var last_safe: Dictionary = {}      # {sid, station_id, name, key, time}

var _disposed: bool = false

func _init(p_reputation: ReputationManager = null, p_market: MarketManager = null, p_missions: MissionManager = null, p_language: LanguageManager = null, p_register_save: bool = true) -> void:
	reputation = p_reputation
	market = p_market
	missions = p_missions
	language = p_language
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
	hangars.clear()
	crew_roster_data.clear()
	last_safe = {}

func _inv() -> Inventory:
	if inventory != null:
		return inventory
	return Inventory.current()

func _rep() -> ReputationManager:
	if reputation != null:
		return reputation
	var mv: Variant = Game.main
	if mv != null and is_instance_valid(mv):
		var rv: Variant = (mv as Object).get("reputation")
		if rv is ReputationManager:
			reputation = rv as ReputationManager
			return reputation
	return null

func _lang() -> LanguageManager:
	if language != null:
		return language
	var mv: Variant = Game.main
	if mv != null and is_instance_valid(mv):
		var lv: Variant = (mv as Object).get("language")
		if lv is LanguageManager:
			language = lv as LanguageManager
			return language
	return null

func _fleet() -> Object:
	var mv: Variant = Game.main
	if mv != null and is_instance_valid(mv):
		var fv: Variant = (mv as Object).get("fleet")
		if fv is Object and is_instance_valid(fv):
			return fv as Object
	return null

func station_key(station: Variant) -> String:
	return str(Factions.station_info(station).get("key", "0:0"))

func has_service(station: Variant, service: String) -> bool:
	var info := Factions.station_info(station)
	var sv: Variant = info.get("services", [])
	if sv is Array:
		for s_v: Variant in (sv as Array):
			if str(s_v) == service:
				return true
	return false

func access_allows(station: Variant, what: String = "trade") -> Dictionary:
	var rep_mgr := _rep()
	if rep_mgr == null:
		return {"ok": true, "reason": ""}
	var ac := rep_mgr.station_access(station)
	var key := "trade_allowed" if what == "trade" else "missions_allowed"
	if not bool(ac.get(key, false)):
		return {"ok": false, "reason": str(ac.get("reason", "Refused."))}
	return {"ok": true, "reason": ""}

# --- last safe station ------------------------------------------------------------------------

## Records a station as the respawn point (called on real docking by Player and by tests).
func record_safe_station(station: Variant) -> Dictionary:
	var info := Factions.station_info(station)
	if info.is_empty() or str(info.get("name", "")) == "Station" and str(info.get("key", "")) == "0:0":
		return {}
	var rep_mgr := _rep()
	if rep_mgr != null and not rep_mgr.can_dock(info):
		return {}
	last_safe = {
		"sid": int(info.get("system_id", 0)),
		"station_id": int(info.get("station_id", 0)),
		"name": str(info.get("name", "Station")),
		"key": str(info.get("key", "0:0")),
		"time": float(Game.time),
	}
	var inv := _inv()
	if inv != null:
		inv.last_safe_station = str(last_safe["name"])
	Ev.emit("safe_station_set", last_safe.duplicate())
	return last_safe.duplicate()

func last_safe_station() -> Dictionary:
	if not last_safe.is_empty():
		return last_safe.duplicate()
	# Fallback: Inventory only stores a readable name; try to match it in the current galaxy.
	var inv := _inv()
	var nm := inv.last_safe_station if inv != null else ""
	if nm == "":
		return {}
	var g := _galaxy()
	if g == null:
		return {}
	for sid in g.systems.size():
		if not bool(g.systems[sid].get("has_station", false)):
			continue
		var det := g.system_details(sid)
		var stations: Array = det.get("stations", [])
		for i in stations.size():
			var st: Dictionary = stations[i]
			if str(st.get("name", "")) == nm:
				return {"sid": sid, "station_id": int(st.get("id", 0)), "name": nm, "key": Factions.station_key(sid, int(st.get("id", 0))), "time": 0.0}
	return {}

func _galaxy() -> Galaxy:
	var mv: Variant = Game.main
	if mv != null and is_instance_valid(mv):
		var gv: Variant = (mv as Object).get("galaxy")
		if gv is Galaxy:
			return gv as Galaxy
	var sys := Game.system as StarSystem
	if sys != null:
		return sys.galaxy
	return null

# --- shipyard ---------------------------------------------------------------------------------

func repair_quote(station: Variant, vessel: Vessel) -> Dictionary:
	if vessel == null or not is_instance_valid(vessel) or vessel.design == null:
		return {"ok": false, "reason": "No ship docked.", "cost": 0, "missing_hp": 0.0, "missing_fuel": 0.0, "can_afford": false}
	var missing_hp := 0.0
	for uid_v: Variant in vessel.design.parts:
		var uid := int(uid_v)
		var mx := vessel.part_hp_max(uid)
		var cur := vessel.part_hp(uid)
		if mx > cur:
			missing_hp += mx - cur
	var fuel_cap := float(vessel.stats.get("fuel_cap", 0.0))
	var missing_fuel := maxf(0.0, fuel_cap - vessel.fuel)
	var cost := int(ceil(missing_hp * 0.4 + missing_fuel * 0.25))
	if cost <= 0 and (missing_hp > 0.01 or missing_fuel > 0.01):
		cost = 5
	if missing_hp <= 0.01 and missing_fuel <= 0.01:
		cost = 0
	var inv := _inv()
	var afford := inv != null and inv.credits >= cost
	return {"ok": true, "reason": "", "cost": cost, "missing_hp": missing_hp, "missing_fuel": missing_fuel, "can_afford": afford, "credits": inv.credits if inv != null else 0}

func repair_ship(station: Variant, vessel: Vessel) -> Dictionary:
	if not has_service(station, "shipyard"):
		return {"ok": false, "reason": "No shipyard at this station."}
	var acc := access_allows(station, "trade")
	if not bool(acc.get("ok", false)):
		return {"ok": false, "reason": str(acc.get("reason", "Repairs refused."))}
	var q := repair_quote(station, vessel)
	if not bool(q.get("ok", false)):
		return {"ok": false, "reason": str(q.get("reason", "No ship."))}
	var cost := int(q.get("cost", 0))
	if cost <= 0:
		return {"ok": true, "reason": "Already in perfect repair.", "cost": 0, "credits": _inv().credits if _inv() != null else 0}
	var inv := _inv()
	if inv == null or not inv.spend_credits(cost):
		return {"ok": false, "reason": "Not enough credits (need %d)." % cost}
	for uid_v: Variant in vessel.design.parts:
		var uid := int(uid_v)
		var mx := vessel.part_hp_max(uid)
		var cur := vessel.part_hp(uid)
		if mx > cur:
			vessel.repair_part(uid, mx - cur)
	var fuel_cap := float(vessel.stats.get("fuel_cap", 0.0))
	if fuel_cap > vessel.fuel:
		vessel.fuel = fuel_cap
	Ev.emit("ship_repaired", {"station_key": station_key(station), "cost": cost, "credits": inv.credits})
	Ev.toast("Ship repaired and refuelled (-%d cr)" % cost, "good")
	Sfx.play("hack_ok", 0.5)
	return {"ok": true, "reason": "", "cost": cost, "credits": inv.credits}

func blueprint_discount(faction: String) -> float:
	var rep_mgr := _rep()
	if rep_mgr == null:
		return 1.0
	var r := rep_mgr.rep(faction)
	return 1.0 - float(clampi(r, 0, 1000)) * 0.00015

func blueprints_for_sale(station: Variant) -> Array:
	var info := Factions.station_info(station)
	var faction := str(info.get("faction", "none"))
	var inv := _inv()
	var disc := blueprint_discount(faction)
	var out: Array = []
	for id_v: Variant in DB.parts:
		var id := str(id_v)
		var def: Dictionary = DB.part(id)
		if def.is_empty():
			continue
		var unlocked := inv == null or inv.available(id)
		var is_locked := inv != null and not inv.available(id) and not Game.is_creative()
		if not is_locked:
			continue
		var base_cost := inv.unlock_cost(id) if inv != null else 0
		var cost := maxi(1, int(round(float(base_cost) * disc)))
		out.append({
			"id": id, "name": str(def.get("name", id.capitalize())),
			"tier": int(def.get("tier", 1)), "cat": str(def.get("cat", "")),
			"base_cost": base_cost, "cost": cost, "locked": true, "unlocked": unlocked,
		})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var ta := int(a.get("tier", 1))
		var tb := int(b.get("tier", 1))
		if ta != tb:
			return ta < tb
		return int(a.get("cost", 0)) < int(b.get("cost", 0))
	)
	return out

func buy_blueprint(station: Variant, part_id: String) -> Dictionary:
	if not has_service(station, "shipyard"):
		return {"ok": false, "reason": "No shipyard at this station."}
	var acc := access_allows(station, "trade")
	if not bool(acc.get("ok", false)):
		return {"ok": false, "reason": str(acc.get("reason", "Trade refused."))}
	var inv := _inv()
	if inv == null:
		return {"ok": false, "reason": "No inventory."}
	if not DB.parts.has(part_id):
		return {"ok": false, "reason": "Unknown blueprint."}
	if inv.available(part_id):
		return {"ok": false, "reason": "Blueprint already unlocked."}
	var info := Factions.station_info(station)
	var disc := blueprint_discount(str(info.get("faction", "none")))
	var base_cost := inv.unlock_cost(part_id)
	var cost := maxi(1, int(round(float(base_cost) * disc)))
	if Game.is_creative():
		inv.unlocked[part_id] = true
		Ev.emit("blueprint_unlocked", {"part_id": part_id, "cost": 0, "source": "shipyard"})
		return {"ok": true, "reason": "", "cost": 0, "credits": inv.credits}
	if not inv.spend_credits(cost):
		return {"ok": false, "reason": "Not enough credits (need %d)." % cost}
	inv.unlocked[part_id] = true
	Ev.emit("blueprint_unlocked", {"part_id": part_id, "cost": cost, "source": "shipyard"})
	Ev.toast("Blueprint unlocked: %s (-%d cr)" % [str(DB.part(part_id).get("name", part_id)), cost], "good")
	return {"ok": true, "reason": "", "cost": cost, "credits": inv.credits}

# --- hangar -----------------------------------------------------------------------------------

func _loaner_design() -> ShipDesign:
	var d := ExampleDesigns.starter_ship().clone()
	d.name = "Hangar Skiff"
	d.paint = 7
	return d

func hangar_ships(station: Variant) -> Array:
	var key := station_key(station)
	var arr_v: Variant = hangars.get(key, null)
	if arr_v is Array:
		return (arr_v as Array).duplicate(true)
	return []

func store_current_ship(station: Variant) -> Dictionary:
	if not has_service(station, "hangar"):
		return {"ok": false, "reason": "No hangar service at this station."}
	var acc := access_allows(station, "trade")
	if not bool(acc.get("ok", false)):
		return {"ok": false, "reason": str(acc.get("reason", "Refused."))}
	var player := Game.player as Player
	if player == null or not is_instance_valid(player) or player.vessel == null or not is_instance_valid(player.vessel) or player.vessel.design == null:
		return {"ok": false, "reason": "No ship to store."}
	if player.state != Player.State.PILOT:
		return {"ok": false, "reason": "Dock and sit at the helm before storing a ship."}
	var fleet := _fleet()
	if fleet != null and fleet.has_method("store_current_ship"):
		return fleet.call("store_current_ship", station)
	var key := station_key(station)
	var arr: Array = hangars.get(key, []) if hangars.get(key, []) is Array else []
	if arr.size() >= HANGAR_MAX:
		return {"ok": false, "reason": "Hangar full (%d ships)." % HANGAR_MAX}
	var vessel := player.vessel
	var stored_name := str(vessel.design.name)
	var dict := vessel.design.to_dict()
	var inv := _inv()
	if inv != null:
		inv.transfer_cargo(vessel)
	if player.boarding != null and is_instance_valid(player.boarding):
		player.boarding.detach_and_cleanup(vessel)
	var loaner := _loaner_design()
	arr.append({"name": stored_name, "design": dict, "stored_at": float(Game.time)})
	hangars[key] = arr
	player.rebuild_vessel(loaner)
	Ev.emit("ship_stored", {"station_key": key, "name": stored_name})
	Ev.toast("Stored %s in the hangar (flying a Hangar Skiff)" % stored_name, "info")
	return {"ok": true, "reason": "", "name": stored_name, "count": arr.size()}

func retrieve_ship(station: Variant, index: int) -> Dictionary:
	if not has_service(station, "hangar"):
		return {"ok": false, "reason": "No hangar service at this station."}
	var acc := access_allows(station, "trade")
	if not bool(acc.get("ok", false)):
		return {"ok": false, "reason": str(acc.get("reason", "Refused."))}
	var player := Game.player as Player
	if player == null or not is_instance_valid(player) or player.state != Player.State.PILOT:
		return {"ok": false, "reason": "Dock and sit at the helm to retrieve a ship."}
	var fleet := _fleet()
	if fleet != null and fleet.has_method("retrieve_ship"):
		return fleet.call("retrieve_ship", station, index)
	var key := station_key(station)
	var arr_v: Variant = hangars.get(key, null)
	if not (arr_v is Array):
		return {"ok": false, "reason": "Hangar is empty."}
	var arr: Array = arr_v as Array
	if index < 0 or index >= arr.size():
		return {"ok": false, "reason": "No such ship in the hangar."}
	var rec_v: Variant = arr[index]
	if not (rec_v is Dictionary):
		return {"ok": false, "reason": "Stored ship record is corrupt."}
	var design := ShipDesign.from_dict((rec_v as Dictionary).get("design", {}) as Dictionary)
	if design == null:
		return {"ok": false, "reason": "Stored ship blueprint could not be restored."}
	var old := player.vessel
	var inv := _inv()
	if old != null and is_instance_valid(old):
		if inv != null:
			inv.transfer_cargo(old)
		if player.boarding != null and is_instance_valid(player.boarding):
			player.boarding.detach_and_cleanup(old)
	arr.remove_at(index)
	hangars[key] = arr
	player.rebuild_vessel(design)
	Ev.emit("ship_retrieved", {"station_key": key, "name": design.name})
	Ev.toast("Retrieved %s from the hangar" % design.name, "good")
	return {"ok": true, "reason": "", "name": design.name, "count": arr.size()}

# --- crew office ------------------------------------------------------------------------------

func crew_applicants(station: Variant) -> Array:
	var info := Factions.station_info(station)
	var key := str(info.get("key", "0:0"))
	var rng := RandomNumberGenerator.new()
	rng.seed = hash("%d|crew|%s" % [int(Game.galaxy_seed), key])
	var out: Array = []
	for i in 3:
		var nm := str(CREW_NAMES[rng.randi_range(0, CREW_NAMES.size() - 1)])
		var role := str(CREW_ROLES[rng.randi_range(0, CREW_ROLES.size() - 1)])
		var cost := rng.randi_range(140, 360) + int(info.get("station_id", 0)) * 20
		out.append({"index": i, "name": nm, "role": role, "cost": cost, "bonus": role.to_lower()})
	return out

func crew_roster() -> Array:
	return crew_roster_data.duplicate(true)

func hire_crew(station: Variant, index: int) -> Dictionary:
	if not has_service(station, "crew"):
		return {"ok": false, "reason": "No crew office at this station."}
	var acc := access_allows(station, "trade")
	if not bool(acc.get("ok", false)):
		return {"ok": false, "reason": str(acc.get("reason", "Refused."))}
	var fleet := _fleet()
	if fleet != null and fleet.has_method("hire_crew"):
		return fleet.call("hire_crew", station, index)
	if crew_roster_data.size() >= CREW_MAX:
		return {"ok": false, "reason": "Crew roster full (%d max)." % CREW_MAX}
	var applicants := crew_applicants(station)
	if index < 0 or index >= applicants.size():
		return {"ok": false, "reason": "No such applicant."}
	var app: Dictionary = applicants[index]
	var cost := int(app.get("cost", 100))
	var inv := _inv()
	if inv == null or not inv.spend_credits(cost):
		return {"ok": false, "reason": "Not enough credits (need %d)." % cost}
	var rec := {
		"name": str(app.get("name", "Crew")), "role": str(app.get("role", "Deckhand")),
		"station_key": station_key(station), "hired_at": float(Game.time),
	}
	crew_roster_data.append(rec)
	Ev.toast("Hired %s (%s) for %d cr" % [str(rec["name"]), str(rec["role"]), cost], "good")
	Ev.emit("crew_hired", {"station_key": station_key(station), "crew": rec.duplicate(), "cost": cost})
	return {"ok": true, "reason": "", "crew": rec.duplicate(), "cost": cost, "credits": inv.credits}

# --- bar --------------------------------------------------------------------------------------

func bar_rumors(station: Variant) -> Array[String]:
	var info := Factions.station_info(station)
	var key := str(info.get("key", "0:0"))
	var rng := RandomNumberGenerator.new()
	rng.seed = hash("%d|bar|%s" % [int(Game.galaxy_seed), key])
	var pool: Array[String] = []
	var mv: Variant = Game.main
	if mv != null and is_instance_valid(mv):
		var disc_v: Variant = (mv as Object).get("discoveries")
		if disc_v is Discoveries:
			var disc := disc_v as Discoveries
			if disc.signals != null:
				var hl := disc.signals.hint_line()
				if hl != "":
					pool.append(hl)
	var sid := int(info.get("system_id", -1))
	var g := _galaxy()
	var det: Dictionary = {}
	if g != null and sid >= 0 and sid < g.systems.size():
		det = g.system_details(sid)
	elif Game.system is StarSystem:
		var sys := Game.system as StarSystem
		det = sys.details
	if not det.is_empty():
		var wrecks: Array = det.get("wrecks", [])
		if not wrecks.is_empty():
			pool.append("Salvagers say there %s %d derelict%s drifting in this system — good scrap if you can reach them." % ["is" if wrecks.size() == 1 else "are", wrecks.size(), "" if wrecks.size() == 1 else "s"])
		var anomalies: Array = det.get("anomalies", [])
		if not anomalies.is_empty():
			var an: Dictionary = anomalies[0]
			pool.append("A pilot swears the %s out there sings on a channel nobody recorded." % str(an.get("name", "anomaly")))
		var planets: Array = det.get("planets", [])
		for p_v: Variant in planets:
			if not (p_v is Dictionary):
				continue
			var p: Dictionary = p_v
			var pois := Poi.generate(int(p.get("seed_value", 0)), float(p.get("radius", 9000.0)), Vector2.ZERO, str(p.get("biome", "")))
			var found_ruin := false
			for poi_v: Variant in pois:
				if poi_v is Dictionary and str((poi_v as Dictionary).get("kind", "")) == "ruins":
					pool.append("Lanternkeeper ruins stand on %s. The glyph stones still remember words, they say." % str(p.get("name", "a world")))
					found_ruin = true
					break
			if found_ruin:
				break
	var econ := str(info.get("economy", "frontier"))
	var econ_def: Dictionary = {}
	var et_v: Variant = DB.table("economies")
	if et_v is Dictionary and (et_v as Dictionary).has(econ) and (et_v as Dictionary)[econ] is Dictionary:
		econ_def = (et_v as Dictionary)[econ] as Dictionary
	var imports: Array = econ_def.get("imports", [])
	if not imports.is_empty():
		var imp := str(imports[rng.randi_range(0, imports.size() - 1)])
		pool.append("Market gossip: %s pays premium rates for %s." % [str(econ_def.get("name", econ.capitalize())), str(DB.res(imp).get("name", imp.capitalize()))])
	var faction := str(info.get("faction", "none"))
	var rep_mgr := _rep()
	if rep_mgr != null:
		pool.append("Fleet talk: the %s currently regard you as %s." % [Factions.display_name(faction), rep_mgr.standing(faction).to_lower()])
	pool.append("A dock hand says the Fringe worlds always need fuel cells and medkits — buy low in the core, sell high on the rim.")
	pool.append("Rust Choir crews respect a pilot with a reputation. Keep their standing above +400 and they stop hunting you in the open.")
	# Deterministic shuffle and return 4 distinct lines.
	_shuffle_strings(pool, rng)
	var out: Array[String] = []
	for s: String in pool:
		if not out.has(s):
			out.append(s)
		if out.size() >= 4:
			break
	return out

func _shuffle_strings(arr: Array[String], rng: RandomNumberGenerator) -> void:
	for i in range(arr.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var tmp := arr[i]
		arr[i] = arr[j]
		arr[j] = tmp

## Buys one phrase of the local language at the bar (120 cr). Returns {ok, reason, word, english,
## species, cost, credits}.
func buy_phrase(station: Variant) -> Dictionary:
	if not has_service(station, "bar"):
		return {"ok": false, "reason": "No bar at this station."}
	var acc := access_allows(station, "trade")
	if not bool(acc.get("ok", false)):
		return {"ok": false, "reason": str(acc.get("reason", "Refused."))}
	var info := Factions.station_info(station)
	var faction := str(info.get("faction", "none"))
	if faction == "swarm":
		return {"ok": false, "reason": "The Swarm has no words to sell."}
	if faction == "rust" or faction == "none":
		faction = "meridian"
	var species := Factions.species_for(faction)
	if species == "":
		species = "meridian"
	var lang := _lang()
	if lang == null:
		return {"ok": false, "reason": "No linguist available."}
	var inv := _inv()
	if inv == null:
		return {"ok": false, "reason": "No inventory."}
	if inv.credits < PHRASE_COST:
		return {"ok": false, "reason": "Not enough credits (need %d)." % PHRASE_COST}
	var pick := ""
	for w_v: Variant in lang.words_for(species):
		var rec: Dictionary = w_v
		if not bool(rec.get("learned", false)):
			pick = str(rec.get("english", ""))
			break
	if pick == "":
		return {"ok": false, "reason": "You already know every phrase here."}
	if not inv.spend_credits(PHRASE_COST):
		return {"ok": false, "reason": "Not enough credits."}
	var res := lang.learn_word(species, pick, "bar")
	Ev.emit("phrase_bought", {"station_key": station_key(station), "species": species, "english": pick, "cost": PHRASE_COST})
	return {
		"ok": true, "reason": "", "species": species,
		"english": str(res.get("english", pick)), "word": str(res.get("word", "")),
		"note": str(res.get("note", "")), "cost": PHRASE_COST, "credits": inv.credits,
	}

# --- persistence ------------------------------------------------------------------------------

func save_data() -> Dictionary:
	var hang_out: Dictionary = {}
	for key_v: Variant in hangars:
		var arr_v: Variant = hangars[key_v]
		if not (arr_v is Array):
			continue
		var list: Array = []
		for rec_v: Variant in (arr_v as Array):
			if rec_v is Dictionary:
				list.append({
					"name": str((rec_v as Dictionary).get("name", "Ship")),
					"design": (rec_v as Dictionary).get("design", {}),
					"stored_at": float((rec_v as Dictionary).get("stored_at", 0.0)),
				})
		if not list.is_empty():
			hang_out[str(key_v)] = list
	var crew_out: Array = []
	for c_v: Variant in crew_roster_data:
		if c_v is Dictionary:
			crew_out.append({
				"name": str((c_v as Dictionary).get("name", "Crew")),
				"role": str((c_v as Dictionary).get("role", "Deckhand")),
				"station_key": str((c_v as Dictionary).get("station_key", "")),
				"hired_at": float((c_v as Dictionary).get("hired_at", 0.0)),
			})
	return {
		"version": SAVE_VERSION,
		"hangars": hang_out,
		"crew": crew_out,
		"last_safe": last_safe.duplicate(true),
	}

func load_data(d: Dictionary) -> void:
	hangars.clear()
	crew_roster_data.clear()
	last_safe = {}
	var hv: Variant = d.get("hangars", {})
	if hv is Dictionary:
		for key_v: Variant in (hv as Dictionary):
			var list_v: Variant = (hv as Dictionary)[key_v]
			if not (list_v is Array):
				continue
			var list: Array = []
			for rec_v: Variant in (list_v as Array):
				if not (rec_v is Dictionary):
					continue
				var rec: Dictionary = rec_v
				var design_v: Variant = rec.get("design", {})
				if not (design_v is Dictionary):
					continue
				list.append({
					"name": str(rec.get("name", (design_v as Dictionary).get("name", "Ship"))),
					"design": design_v,
					"stored_at": float(rec.get("stored_at", 0.0)) if (rec.get("stored_at", 0.0) is float or rec.get("stored_at", 0.0) is int) else 0.0,
				})
			if not list.is_empty() and list.size() <= HANGAR_MAX:
				hangars[str(key_v)] = list
	var cv: Variant = d.get("crew", [])
	if cv is Array:
		for c_v: Variant in (cv as Array):
			if not (c_v is Dictionary) or crew_roster_data.size() >= CREW_MAX:
				continue
			var c: Dictionary = c_v
			crew_roster_data.append({
				"name": str(c.get("name", "Crew")), "role": str(c.get("role", "Deckhand")),
				"station_key": str(c.get("station_key", "")),
				"hired_at": float(c.get("hired_at", 0.0)) if (c.get("hired_at", 0.0) is float or c.get("hired_at", 0.0) is int) else 0.0,
			})
	var ls_v: Variant = d.get("last_safe", {})
	if ls_v is Dictionary and not (ls_v as Dictionary).is_empty():
		var ls: Dictionary = ls_v
		last_safe = {
			"sid": _to_int(ls.get("sid", 0), 0),
			"station_id": _to_int(ls.get("station_id", 0), 0),
			"name": str(ls.get("name", "Station")),
			"key": str(ls.get("key", "0:0")),
			"time": float(ls.get("time", 0.0)) if (ls.get("time", 0.0) is float or ls.get("time", 0.0) is int) else 0.0,
		}

static func _to_int(v: Variant, def_value: int = 0) -> int:
	if v is int:
		return v
	if v is float and is_finite(float(v)):
		return int(v)
	if v is String and (v as String).is_valid_int():
		return (v as String).to_int()
	return def_value
