class_name MissionManager
extends RefCounted
## Station mission boards + active contract tracking (deliver/hunt/mine/survey/salvage/escort,
## including bounty contracts). Deterministic offers per station/seed/epoch/level, max 4 active,
## progress driven by real game events/state, turn-in rewards (credits, reputation, items,
## blueprint), abandon / fail / expire, escort hauler + bounty target vessels.
## Save provider: "missions".

const SAVE_KEY := "missions"
const SAVE_VERSION := 1
const DATA_TABLE := "missions"
const TYPES: Array[String] = ["deliver", "hunt", "mine", "survey", "salvage", "escort"]
const HISTORY_MAX := 40

var reputation: ReputationManager = null
var inventory: Inventory = null
var discoveries: Discoveries = null
var salvage: SalvageManager = null

var active: Array[Dictionary] = []
var history: Array = []
var epochs: Dictionary = {}          # station_key -> int
var taken: Dictionary = {}           # offer id -> true

var _offers_cache: Dictionary = {}   # station_key -> {expires_at, epoch, offers}
var _runtime: Dictionary = {}        # mission id -> {spawned: bool}
var _disposed: bool = false

func _init(p_reputation: ReputationManager = null, p_register_save: bool = true) -> void:
	reputation = p_reputation
	if p_register_save:
		Save.register(self, SAVE_KEY)
	Ev.on("vessel_destroyed", _on_vessel_destroyed)
	Ev.on("cargo_collected", _on_cargo_collected)
	Ev.on("salvage_collected", _on_salvage_collected)
	Ev.on("discovery", _on_discovery)
	Ev.on("scan_completed", _on_scan_completed)
	Ev.on("warp", _on_warp)
	Ev.on("docked", _on_docked)
	Ev.on("resource_gained", _on_resource_gained)
	Ev.on("trade", _on_trade)
	Ev.on("player_died", _on_player_died)

func dispose() -> void:
	if _disposed:
		return
	_disposed = true
	Ev.off("vessel_destroyed", _on_vessel_destroyed)
	Ev.off("cargo_collected", _on_cargo_collected)
	Ev.off("salvage_collected", _on_salvage_collected)
	Ev.off("discovery", _on_discovery)
	Ev.off("scan_completed", _on_scan_completed)
	Ev.off("warp", _on_warp)
	Ev.off("docked", _on_docked)
	Ev.off("resource_gained", _on_resource_gained)
	Ev.off("trade", _on_trade)
	Ev.off("player_died", _on_player_died)
	var cur: Variant = Save.providers.get(SAVE_KEY, null)
	if cur == self:
		Save.unregister(SAVE_KEY)

func reset() -> void:
	for m_v: Variant in active:
		if m_v is Dictionary:
			_cleanup_vessels(m_v as Dictionary)
	active.clear()
	history.clear()
	epochs.clear()
	taken.clear()
	_offers_cache.clear()
	_runtime.clear()

func _inv() -> Inventory:
	if inventory != null:
		return inventory
	return Inventory.current()

func _disc() -> Discoveries:
	if discoveries != null:
		return discoveries
	var mv: Variant = Game.main
	if mv != null and is_instance_valid(mv):
		var dv: Variant = (mv as Object).get("discoveries")
		if dv is Discoveries:
			discoveries = dv as Discoveries
			return discoveries
	return null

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

func _galaxy() -> Galaxy:
	var mv: Variant = Game.main
	if mv != null and is_instance_valid(mv):
		var gv: Variant = (mv as Object).get("galaxy")
		if gv is Galaxy:
			return gv as Galaxy
	var sys := Game.system as StarSystem
	if sys != null and sys.galaxy != null:
		return sys.galaxy
	var pv: Variant = Game.player
	if pv != null and is_instance_valid(pv) and (pv as Object).has_method("current_galaxy"):
		var g2: Variant = (pv as Object).call("current_galaxy")
		if g2 is Galaxy:
			return g2 as Galaxy
	return null

func _cfg() -> Dictionary:
	var t_v: Variant = DB.table(DATA_TABLE)
	if t_v is Dictionary:
		return t_v as Dictionary
	return {}

func _type_cfg(mtype: String) -> Dictionary:
	var tv: Variant = _cfg().get("types", {})
	if tv is Dictionary:
		var d: Variant = (tv as Dictionary).get(mtype, {})
		if d is Dictionary:
			return d as Dictionary
	return {}

func _cfg_int(key: String, fallback: int) -> int:
	var v: Variant = _cfg().get(key, fallback)
	if v is float or v is int:
		return int(v)
	return fallback

func max_active() -> int:
	return maxi(1, _cfg_int("max_active", 4))

# --- station info helpers ---------------------------------------------------------------------

func _fallback_station_from_offer(offer: Dictionary) -> Dictionary:
	var sid := int(offer.get("giver_sid", 0))
	var stid := int(offer.get("giver_station_id", 0))
	return {
		"key": Factions.station_key(sid, stid),
		"system_id": sid,
		"station_id": stid,
		"name": str(offer.get("giver_station_name", "Station")),
		"faction": str(offer.get("giver_faction", "none")),
		"economy": str(offer.get("giver_economy", "frontier")),
		"services": ["market", "missions"],
	}

func _station_info_any(station: Variant, offer: Dictionary = {}) -> Dictionary:
	if station == null:
		return _fallback_station_from_offer(offer)
	var info := Factions.station_info(station)
	if str(info.get("key", "")) == "" or (int(info.get("system_id", 0)) == 0 and int(info.get("station_id", 0)) == 0 and str(info.get("name", "Station")) == "Station"):
		return _fallback_station_from_offer(offer)
	return info

func _has_missions_service(info: Dictionary) -> bool:
	var sv: Variant = info.get("services", [])
	if not (sv is Array):
		return true
	if (sv as Array).is_empty():
		return true
	for s_v: Variant in (sv as Array):
		if str(s_v) == "missions":
			return true
	return false

# --- deterministic offers ---------------------------------------------------------------------

func board_level(station: Variant) -> int:
	var info := Factions.station_info(station)
	var sid := int(info.get("system_id", 0))
	var danger := 0.15
	var g := _galaxy()
	if g != null and sid >= 0 and sid < g.systems.size():
		danger = float(g.systems[sid].get("danger", 0.15))
	var lvl := 1 + int(round(clampf(danger, 0.0, 1.0) * 3.0))
	var rep_mgr := _rep()
	if rep_mgr != null:
		var r := rep_mgr.rep(str(info.get("faction", "none")))
		if r >= ReputationManager.FRIENDLY_AT:
			lvl += 1
		if r >= ReputationManager.ALLIED_AT:
			lvl += 1
	return clampi(lvl, 1, 5)

func _shuffle(arr: Array, rng: RandomNumberGenerator) -> void:
	for i in range(arr.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var tmp: Variant = arr[i]
		arr[i] = arr[j]
		arr[j] = tmp

func offer_count_for(station: Variant) -> int:
	var info := Factions.station_info(station)
	var n := _cfg_int("offer_count", 4)
	var rep_mgr := _rep()
	if rep_mgr != null:
		n += rep_mgr.mission_offer_bonus(str(info.get("faction", "none")))
	return clampi(n, 2, 6)

## Pure deterministic offer generation for a station + epoch. Returns [] when the station has no
## mission service or the player is hostile/embargoed with the owning faction.
func generate_offers(station: Variant, epoch_override: int = -1) -> Array:
	var info := Factions.station_info(station)
	if not _has_missions_service(info):
		return []
	var rep_mgr := _rep()
	if rep_mgr != null:
		var ac := rep_mgr.station_access(info)
		if not bool(ac.get("missions_allowed", false)):
			return []
	var key := str(info.get("key", "0:0"))
	var epoch := epoch_override if epoch_override >= 0 else int(epochs.get(key, 0))
	var level := board_level(info)
	var rng := RandomNumberGenerator.new()
	rng.seed = hash("%d|missions|%s|%d|%d" % [int(Game.galaxy_seed), key, epoch, level])
	var order: Array = []
	for t: String in TYPES:
		order.append(t)
	_shuffle(order, rng)
	var n := offer_count_for(info)
	var out: Array = []
	for i in n:
		var mtype := str(order[i % order.size()])
		var offer := _make_offer(mtype, info, level, i, epoch, rng)
		if not offer.is_empty():
			out.append(offer)
	return out

## Offers currently on display at a station: deterministic for the epoch, hides taken contracts,
## and rotates when the board TTL elapses.
func offers_for_station(station: Variant, force_refresh: bool = false) -> Array:
	var info := Factions.station_info(station)
	if not _has_missions_service(info):
		return []
	var rep_mgr := _rep()
	if rep_mgr != null:
		var ac := rep_mgr.station_access(info)
		if not bool(ac.get("missions_allowed", false)):
			return []
	var key := str(info.get("key", "0:0"))
	var ttl := 900.0
	var ttv: Variant = _cfg().get("offer_ttl", 900.0)
	if ttv is float or ttv is int:
		ttl = float(ttv)
	var now := float(Game.time)
	var cache_v: Variant = _offers_cache.get(key, null)
	var has_cache := cache_v is Dictionary
	if force_refresh or not has_cache or now > float((cache_v as Dictionary).get("expires_at", -1.0)):
		if has_cache and not force_refresh:
			epochs[key] = int(epochs.get(key, 0)) + 1
		var epoch := int(epochs.get(key, 0))
		var raw := generate_offers(station, epoch)
		_offers_cache[key] = {"expires_at": now + ttl, "epoch": epoch, "offers": raw}
		cache_v = _offers_cache[key]
	var raw_list: Array = (cache_v as Dictionary).get("offers", [])
	var out: Array = []
	for ov: Variant in raw_list:
		if not (ov is Dictionary):
			continue
		var offer: Dictionary = (ov as Dictionary).duplicate(true)
		if taken.has(str(offer.get("id", ""))):
			continue
		offer["expires_at"] = float((cache_v as Dictionary).get("expires_at", now + ttl))
		out.append(offer)
	return out

func refresh_board(station: Variant) -> Array:
	var info := Factions.station_info(station)
	var key := str(info.get("key", "0:0"))
	epochs[key] = int(epochs.get(key, 0)) + 1
	_offers_cache.erase(key)
	return offers_for_station(station, true)

func _reward_scale(level: int, faction: String) -> float:
	var scale := 0.85 + 0.30 * float(maxi(level - 1, 0))
	var rep_mgr := _rep()
	if rep_mgr != null:
		scale *= rep_mgr.mission_reward_mult(faction)
	return scale

func _make_offer(mtype: String, info: Dictionary, level: int, index: int, epoch: int, rng: RandomNumberGenerator) -> Dictionary:
	var cfg := _type_cfg(mtype)
	if cfg.is_empty():
		return {}
	var giver_faction := str(info.get("faction", "none"))
	var giver_sid := int(info.get("system_id", 0))
	var giver_stid := int(info.get("station_id", 0))
	var giver_name := str(info.get("name", "Station"))
	var key := str(info.get("key", "0:0"))
	var id := "m:%s:%d:%d:%d:%s" % [key, epoch, index, level, mtype]
	var base_reward := float(cfg.get("base_reward", 180))
	var rep_reward := int(cfg.get("rep_reward", 8))
	var reward := int(round(base_reward * _reward_scale(level, giver_faction) / 5.0)) * 5
	if reward < 20:
		reward = 20
	rep_reward = maxi(1, int(round(float(rep_reward) * (1.0 + 0.25 * float(level - 1)))))
	var time_limit := float(cfg.get("time_limit", 1200.0))
	var offer := {
		"id": id,
		"type": mtype,
		"state": "offered",
		"title": str(cfg.get("title", mtype.capitalize())),
		"desc": "",
		"objective": "",
		"giver_faction": giver_faction,
		"giver_sid": giver_sid,
		"giver_station_id": giver_stid,
		"giver_station_name": giver_name,
		"giver_economy": str(info.get("economy", "frontier")),
		"station_key": key,
		"difficulty": level,
		"reward_credits": reward,
		"reward_rep": rep_reward,
		"reward_items": {},
		"reward_blueprint": "",
		"target_sid": giver_sid,
		"target": {},
		"goal": 1,
		"progress": 0,
		"time_limit": time_limit,
		"bounty": false,
		"generated_epoch": epoch,
		"accepted_at": 0.0,
		"deadline": 0.0,
	}
	var g := _galaxy()
	match mtype:
		"deliver":
			var items: Array = cfg.get("items", ["ferrite_plate"])
			var item := str(items[rng.randi_range(0, items.size() - 1)])
			var qmin := int(cfg.get("qty_min", 4))
			var qmax := int(cfg.get("qty_max", 10))
			var qty := rng.randi_range(qmin, qmax) + level
			var dest_sid := giver_sid
			var dest_stid := giver_stid
			var dest_name := giver_name
			if g != null and g.systems.size() > 1:
				var cand: Array[int] = []
				for sid in g.systems.size():
					if sid == giver_sid:
						continue
					if bool(g.systems[sid].get("has_station", false)):
						cand.append(sid)
				if not cand.is_empty():
					cand.sort_custom(func(a: int, b: int) -> bool:
						var da := g.distance_ly(giver_sid, a)
						var db := g.distance_ly(giver_sid, b)
						if absf(da - db) <= 0.0001:
							return a < b
						return da < db
					)
					var pool_n := mini(cand.size(), 14)
					dest_sid = cand[rng.randi_range(0, pool_n - 1)]
					var det: Dictionary = g.system_details(dest_sid)
					var stations: Array = det.get("stations", [])
					if not stations.is_empty():
						var st: Dictionary = stations[rng.randi_range(0, stations.size() - 1)]
						dest_stid = int(st.get("id", 0))
						dest_name = str(st.get("name", "Station"))
					var sys: Dictionary = g.system(dest_sid)
					dest_name = "%s (%s)" % [dest_name, str(sys.get("name", "System %d" % dest_sid))]
			var item_name := str(DB.res(item).get("name", item.capitalize()))
			offer["title"] = "Deliver %d %s" % [qty, item_name]
			offer["desc"] = "Haul %d units of %s to %s. Dock at the destination station and hand the cargo over at its mission board." % [qty, item_name, dest_name]
			offer["objective"] = "Haul %d %s to %s" % [qty, item_name, dest_name]
			offer["target"] = {
				"item": item, "qty": qty,
				"dest_sid": dest_sid, "dest_station_id": dest_stid,
				"dest_station_name": dest_name,
				"dest_station_key": Factions.station_key(dest_sid, dest_stid),
			}
			offer["goal"] = qty
			offer["target_sid"] = dest_sid
		"hunt":
			var candidates: Array = ["rust", "swarm"]
			if giver_faction == "rust":
				candidates = ["meridian", "vael", "korrun"]
			var target_faction := str(candidates[rng.randi_range(0, candidates.size() - 1)])
			var cmin := int(cfg.get("count_min", 2))
			var cmax := int(cfg.get("count_max", 5))
			var count := rng.randi_range(cmin, cmax) + maxi(level - 1, 0)
			var bounty := rng.randf() < 0.6 or index == 0
			var target_name := ""
			if bounty:
				var names: Array = cfg.get("bounty_names", ["Bounty Target"])
				target_name = str(names[rng.randi_range(0, names.size() - 1)])
			var fshort := Factions.short_name(target_faction)
			if bounty:
				offer["title"] = "Bounty: %s" % target_name
				offer["desc"] = "A %s bounty is posted for %s and its escorts. Destroy %d %s vessels in this system or anywhere they are found." % [fshort, target_name, count, fshort]
				offer["objective"] = "Destroy %d %s ships (bounty: %s)" % [count, fshort, target_name]
			else:
				offer["title"] = "Clear %d %s Ships" % [count, fshort]
				offer["desc"] = "The %s want %d %s raiders removed from the lanes." % [Factions.display_name(giver_faction), count, fshort]
				offer["objective"] = "Destroy %d %s ships" % [count, fshort]
			offer["target"] = {
				"faction": target_faction,
				"team": Factions.faction_to_team(target_faction),
				"count": count,
				"bounty": bounty,
				"target_name": target_name,
			}
			offer["goal"] = count
			offer["bounty"] = bounty
			offer["target_sid"] = giver_sid
			if level >= 2 and rng.randf() < 0.25:
				var brs: Array = _cfg().get("blueprint_rewards", [])
				if not brs.is_empty():
					offer["reward_blueprint"] = str(brs[rng.randi_range(0, brs.size() - 1)])
		"mine":
			var resources: Array = cfg.get("resources", ["ferrite_ore"])
			var rid := str(resources[rng.randi_range(0, resources.size() - 1)])
			var qmin2 := int(cfg.get("qty_min", 8))
			var qmax2 := int(cfg.get("qty_max", 22))
			var qty2 := rng.randi_range(qmin2, qmax2) + level * 2
			var rname := str(DB.res(rid).get("name", rid.capitalize()))
			offer["title"] = "Mine %d %s" % [qty2, rname]
			offer["desc"] = "Break %d units of %s out of planet seams or asteroid fields and deliver them at the station." % [qty2, rname]
			offer["objective"] = "Mine %d %s" % [qty2, rname]
			offer["target"] = {"item": rid, "qty": qty2}
			offer["goal"] = qty2
			offer["target_sid"] = giver_sid
		"survey":
			var visit_variant := g != null and g.systems.size() > 1 and rng.randf() < 0.22
			if visit_variant:
				var dest2 := giver_sid
				for _try in 12:
					var pick := rng.randi_range(0, g.systems.size() - 1)
					if pick != giver_sid:
						dest2 = pick
						break
				var sys2: Dictionary = g.system(dest2)
				var dname := str(sys2.get("name", "System %d" % dest2))
				var disc := _disc()
				if disc != null:
					dname = disc.system_name(dest2)
				offer["title"] = "Survey Jump: %s" % dname
				offer["desc"] = "Jump to %s and run a survey sweep of the system." % dname
				offer["objective"] = "Jump to %s" % dname
				offer["target"] = {"kind": "visit_system", "system_id": dest2, "count": 1}
				offer["goal"] = 1
				offer["target_sid"] = dest2
			else:
				var kinds: Array = cfg.get("kinds", ["planet", "anomaly", "poi", "asteroid", "star"])
				var kind := str(kinds[rng.randi_range(0, kinds.size() - 1)])
				var kmin := int(cfg.get("count_min", 2))
				var kmax := int(cfg.get("count_max", 4))
				var count2 := rng.randi_range(kmin, kmax)
				var klabel := _kind_label(kind)
				offer["title"] = "Survey %d %s" % [count2, klabel]
				offer["desc"] = "Scan %d new %s targets with your ship or on-foot scanner and report back." % [count2, klabel]
				offer["objective"] = "Scan %d new %s targets" % [count2, klabel]
				offer["target"] = {"kind": kind, "system_id": -1, "count": count2}
				offer["goal"] = count2
				offer["target_sid"] = giver_sid
			if level >= 2 and rng.randf() < 0.30:
				var brs2: Array = _cfg().get("blueprint_rewards", [])
				if not brs2.is_empty():
					offer["reward_blueprint"] = str(brs2[rng.randi_range(0, brs2.size() - 1)])
		"salvage":
			var smin := int(cfg.get("count_min", 4))
			var smax := int(cfg.get("count_max", 10))
			var scount := rng.randi_range(smin, smax) + level
			offer["title"] = "Salvage %d Units" % scount
			offer["desc"] = "Scrap derelicts or collect salvage from destroyed ships until %d units are logged, then claim the contract." % scount
			offer["objective"] = "Salvage %d units of wreck/ship scrap" % scount
			offer["target"] = {"count": scount}
			offer["goal"] = scount
			offer["target_sid"] = giver_sid
			offer["reward_items"] = {"ferrite_plate": 2 + level}
		"escort":
			var dmin := float(cfg.get("distance_min", 3200.0))
			var dmax := float(cfg.get("distance_max", 5200.0))
			var dist := rng.randf_range(dmin, dmax)
			var hnames: Array = ["Mule", "Cinder", "Tessa", "Orrin", "Kestrel", "Bramble", "Pell", "Haven"]
			var hname := "Hauler %s" % str(hnames[rng.randi_range(0, hnames.size() - 1)])
			offer["title"] = "Escort %s" % hname
			offer["desc"] = "Guard %s while it runs from the station to its waypoint %d px out. If the hauler is destroyed the contract fails." % [hname, int(round(dist))]
			offer["objective"] = "Escort %s to its waypoint" % hname
			offer["target"] = {"distance": dist, "hauler_name": hname}
			offer["goal"] = 100
			offer["target_sid"] = giver_sid
			offer["reward_items"] = {"fuel_cell": 1}
			if level >= 2 and rng.randf() < 0.35:
				var brs3: Array = _cfg().get("blueprint_rewards", [])
				if not brs3.is_empty():
					offer["reward_blueprint"] = str(brs3[rng.randi_range(0, brs3.size() - 1)])
	if mtype == "hunt" and bool(offer.get("bounty", false)):
		offer["reward_credits"] = int(offer["reward_credits"]) + 60
	return offer

func _kind_label(kind: String) -> String:
	match kind:
		"planet":
			return "Planets"
		"anomaly":
			return "Anomalies"
		"poi":
			return "Ruin/Site POIs"
		"asteroid":
			return "Asteroid Fields"
		"star":
			return "Stars"
		_:
			return kind.capitalize()

# --- accepting / tracking ---------------------------------------------------------------------

func active_count() -> int:
	return active.size()

func mission_by_id(mission_id: String) -> Dictionary:
	for m_v: Variant in active:
		if m_v is Dictionary and str((m_v as Dictionary).get("id", "")) == mission_id:
			return m_v as Dictionary
	return {}

func is_mission_active(mission_id: String) -> bool:
	return not mission_by_id(mission_id).is_empty()

## Accepts an offer from a station board (station optional; falls back to the offer's giver).
func accept_offer(offer: Dictionary, station: Variant = null) -> Dictionary:
	if offer.is_empty() or str(offer.get("id", "")) == "":
		return {"ok": false, "reason": "No contract selected."}
	if active.size() >= max_active():
		return {"ok": false, "reason": "You can only hold %d active contracts." % max_active()}
	var id := str(offer.get("id", ""))
	for m_v: Variant in active:
		if m_v is Dictionary and str((m_v as Dictionary).get("id", "")) == id:
			return {"ok": false, "reason": "Contract already active."}
	if taken.has(id):
		return {"ok": false, "reason": "Contract no longer offered."}
	var exp_v: Variant = offer.get("expires_at", 0.0)
	if (exp_v is float or exp_v is int) and float(exp_v) > 0.0 and float(Game.time) > float(exp_v):
		return {"ok": false, "reason": "Contract offer expired."}
	var info := _station_info_any(station, offer)
	var rep_mgr := _rep()
	if rep_mgr != null:
		var ac := rep_mgr.station_access(info)
		if not bool(ac.get("missions_allowed", false)):
			return {"ok": false, "reason": str(ac.get("reason", "Contracts refused."))}
	var m: Dictionary = offer.duplicate(true)
	m["state"] = "active"
	m["progress"] = 0
	m["accepted_at"] = float(Game.time)
	var tl := float(m.get("time_limit", 0.0))
	m["deadline"] = float(Game.time) + tl if tl > 0.0 else 0.0
	m["station_key"] = str(info.get("key", m.get("station_key", "")))
	var tv: Variant = m.get("target", {})
	if not (tv is Dictionary):
		m["target"] = {}
	elif str(m.get("type", "")) == "survey":
		m["seen"] = []
	taken[id] = true
	active.append(m)
	_runtime[id] = {"spawned": false}
	var target: Dictionary = m["target"] if m.get("target", {}) is Dictionary else {}
	var inv := _inv()
	if str(m.get("type", "")) == "mine" and inv != null:
		m["last_count"] = inv.count(str(target.get("item", "")))
	_after_accept(m, station)
	Ev.emit("mission_accepted", {"mission": m.duplicate(true)})
	Ev.emit("mission_updated", {"mission_id": id, "mission": m.duplicate(true)})
	Ev.toast("Contract accepted: %s" % str(m.get("title", "Contract")), "good")
	return {"ok": true, "reason": "", "mission": m}

func _after_accept(m: Dictionary, station: Variant) -> void:
	var mtype := str(m.get("type", ""))
	var tv: Variant = m.get("target", {})
	var target: Dictionary = tv if tv is Dictionary else {}
	if mtype == "hunt" and bool(target.get("bounty", false)):
		_spawn_bounty_vessel(m, station)
	elif mtype == "escort":
		_prepare_escort_route(m, station)
		_spawn_escort_vessel(m)

# --- spawned vessels --------------------------------------------------------------------------

func _world() -> Node:
	return Game.world if (Game.world != null and is_instance_valid(Game.world)) else null

func _inventory_tree_nodes(group_name: String) -> Array:
	var loop := Engine.get_main_loop()
	if not (loop is SceneTree):
		return []
	return (loop as SceneTree).get_nodes_in_group(group_name)

func _find_vessel_with_meta(meta_key: String, id: String) -> Vessel:
	for n_v: Node in _inventory_tree_nodes("vessels"):
		if not (n_v is Vessel) or not is_instance_valid(n_v):
			continue
		var v := n_v as Vessel
		if v.is_queued_for_deletion():
			continue
		if str(v.get_meta(meta_key, "")) == id:
			return v
	return null

func _station_spawn_origin(station: Variant) -> Vector2:
	if station is Vessel and is_instance_valid(station):
		return Targeting.center(station as Vessel)
	if station != null and station is Dictionary:
		var info := Factions.station_info(station)
		var sys := Game.system as StarSystem
		if sys != null and sys.sid == int(info.get("system_id", sys.sid)):
			for st_v: Variant in sys.station_list:
				if st_v is Vessel and is_instance_valid(st_v):
					if int((st_v as Vessel).get_meta("station_id", -1)) == int(info.get("station_id", 0)):
						return Targeting.center(st_v as Vessel)
	return _player_pos()

func _player_pos() -> Vector2:
	var pv: Variant = Game.player
	if pv != null and is_instance_valid(pv):
		var vv: Variant = (pv as Object).get("vessel")
		if vv is Vessel and is_instance_valid(vv):
			return Targeting.center(vv as Vessel)
	var sys := Game.system as StarSystem
	if sys != null:
		return sys.spawn_point
	return Vector2.ZERO

func _spawn_bounty_vessel(m: Dictionary, station: Variant) -> void:
	if not (_world() is StarSystem):
		return
	var director: Variant = Game.director
	if director == null or not is_instance_valid(director) or not (director as Object).has_method("spawn_ship"):
		return
	var tv: Variant = m.get("target", {})
	var target: Dictionary = tv if tv is Dictionary else {}
	var tfaction := str(target.get("faction", "rust"))
	var team := int(target.get("team", Factions.faction_to_team(tfaction)))
	var level := int(m.get("difficulty", 1))
	var seed_v: int = hash(str(m.get("id", ""))) & 0x7fffffff
	var design := ShipGenerator.generate("fighter", 900 + level * 250, seed_v, clampi(level, 1, 3))
	if design == null:
		return
	design.name = str(target.get("target_name", "Bounty Target"))
	var origin := _station_spawn_origin(station)
	var ang := float(seed_v % 628) * 0.01
	var pos := origin + Vector2(1300.0, 0.0).rotated(ang)
	var vv: Variant = (director as Object).call("spawn_ship", design, pos, team, {"rot": 0.0, "skill": clampf(0.35 + 0.12 * float(level), 0.3, 0.95), "aggression": 0.7})
	if not (vv is Vessel) or not is_instance_valid(vv):
		return
	var v := vv as Vessel
	v.set_meta("bounty_mission", str(m.get("id", "")))
	v.set_meta("bounty_name", str(target.get("target_name", "")))

func _prepare_escort_route(m: Dictionary, station: Variant) -> void:
	var tv: Variant = m.get("target", {})
	var target: Dictionary = tv if tv is Dictionary else {}
	var dist := float(target.get("distance", 3600.0))
	var origin := _station_spawn_origin(station)
	var id := str(m.get("id", ""))
	var h: int = hash(id) & 0x7fffffff
	var ang := float(h % 628) * 0.01
	var dir := Vector2(cos(ang), sin(ang))
	var spawn_pos := origin + dir * 620.0
	var waypoint := origin + dir * maxf(dist, 900.0)
	m["origin"] = [origin.x, origin.y]
	m["waypoint"] = [waypoint.x, waypoint.y]
	m["spawn_pos"] = [spawn_pos.x, spawn_pos.y]
	m["total_distance"] = maxf(1.0, spawn_pos.distance_to(waypoint))

func _spawn_escort_vessel(m: Dictionary) -> void:
	if not (_world() is StarSystem):
		return
	var id := str(m.get("id", ""))
	if not _runtime.has(id):
		_runtime[id] = {"spawned": false}
	var rt: Dictionary = _runtime[id]
	if bool(rt.get("spawned", false)):
		return
	var sp_v: Variant = m.get("spawn_pos", null)
	if not (sp_v is Array) or (sp_v as Array).size() < 2:
		return
	if not m.has("waypoint") or not (m.get("waypoint", []) is Array):
		return
	var spawn_pos := Vector2(float((sp_v as Array)[0]), float((sp_v as Array)[1]))
	var tv: Variant = m.get("target", {})
	var target: Dictionary = tv if tv is Dictionary else {}
	var level := int(m.get("difficulty", 1))
	var seed_v: int = hash(id) & 0x7fffffff
	var design := ShipGenerator.generate("hauler", 1400 + level * 300, seed_v, 1)
	if design == null:
		design = ExampleDesigns.hauler()
	design.name = str(target.get("hauler_name", "Hauler"))
	var v: Vessel = null
	var director: Variant = Game.director
	if director != null and is_instance_valid(director) and (director as Object).has_method("spawn_ship"):
		var vv: Variant = (director as Object).call("spawn_ship", design, spawn_pos, C.TEAM_MERIDIAN, {"rot": 0.0, "brain": false, "pacifist": true})
		if vv is Vessel and is_instance_valid(vv):
			v = vv as Vessel
	if v == null:
		var world := _world()
		if world == null:
			return
		v = Vessel.new()
		v.name = "EscortHauler"
		world.add_child(v)
		v.setup(design, {"team": C.TEAM_MERIDIAN, "pos": spawn_pos, "rot": 0.0})
	v.set_meta("escort_mission_id", id)
	v.set_meta("escort", true)
	v.linear_velocity = Vector2.ZERO
	rt["spawned"] = true
	_runtime[id] = rt

func _cleanup_vessels(m: Dictionary) -> void:
	var id := str(m.get("id", ""))
	if id == "":
		return
	for meta_key: String in ["escort_mission_id", "bounty_mission"]:
		var v := _find_vessel_with_meta(meta_key, id)
		if v != null and is_instance_valid(v) and not v.is_queued_for_deletion():
			if v.get_parent() != null:
				v.get_parent().remove_child(v)
			v.queue_free()
	_runtime.erase(id)

# --- event handlers ---------------------------------------------------------------------------

func _emit_update(m: Dictionary) -> void:
	Ev.emit("mission_updated", {"mission_id": str(m.get("id", "")), "mission": m.duplicate(true)})

func _check_ready(m: Dictionary) -> bool:
	var changed := false
	var goal := maxi(1, int(m.get("goal", 1)))
	var prog := int(m.get("progress", 0))
	if prog > goal:
		prog = goal
		m["progress"] = prog
		changed = true
	var st := str(m.get("state", "active"))
	if st == "active" and prog >= goal:
		m["state"] = "ready"
		changed = true
	elif st == "ready" and prog < goal and str(m.get("type", "")) == "deliver":
		m["state"] = "active"
		changed = true
	return changed

func _on_vessel_destroyed(data: Dictionary) -> void:
	var v_v: Variant = data.get("vessel", null)
	if not (v_v is Vessel) or not is_instance_valid(v_v):
		return
	var victim := v_v as Vessel
	if victim.design == null:
		return
	# Escort hauler lost -> fail.
	var escort_id := str(victim.get_meta("escort_mission_id", ""))
	if escort_id != "":
		fail_mission(escort_id, "hauler destroyed")
		return
	if victim.team == C.TEAM_PLAYER or victim.kind == "station" or bool(victim.get_meta("station", false)) or victim.is_derelict:
		return
	var victim_faction := Factions.vessel_faction(victim)
	var bounty_for := str(victim.get_meta("bounty_mission", ""))
	for m_v: Variant in active.duplicate():
		if not (m_v is Dictionary):
			continue
		var m := m_v as Dictionary
		if str(m.get("type", "")) != "hunt":
			continue
		if str(m.get("state", "active")) == "ready":
			continue
		var tv: Variant = m.get("target", {})
		var target: Dictionary = tv if tv is Dictionary else {}
		var hit := false
		if bounty_for != "" and bounty_for == str(m.get("id", "")):
			hit = true
		elif victim.team == int(target.get("team", -99)) or victim_faction == str(target.get("faction", "")):
			hit = true
		if not hit:
			continue
		if bounty_for != "" and bounty_for == str(m.get("id", "")):
			m["progress"] = int(m.get("goal", 1))
		else:
			m["progress"] = mini(int(m.get("goal", 1)), int(m.get("progress", 0)) + 1)
		_check_ready(m)
		_emit_update(m)

func _salvage_units(items_v: Variant) -> int:
	if not (items_v is Dictionary):
		return 0
	var total := 0
	for k_v: Variant in (items_v as Dictionary):
		var q := int((items_v as Dictionary)[k_v])
		if q > 0:
			total += q
	return total

func _add_salvage_progress(units: int) -> void:
	if units <= 0:
		return
	for m_v: Variant in active:
		if not (m_v is Dictionary):
			continue
		var m := m_v as Dictionary
		if str(m.get("type", "")) != "salvage" or str(m.get("state", "active")) == "ready":
			continue
		m["progress"] = mini(int(m.get("goal", 1)), int(m.get("progress", 0)) + units)
		_check_ready(m)
		_emit_update(m)

func _on_cargo_collected(data: Dictionary) -> void:
	_add_salvage_progress(_salvage_units(data.get("items", {})))

func _on_salvage_collected(data: Dictionary) -> void:
	_add_salvage_progress(_salvage_units(data.get("items", {})))

func _survey_scan(id: String, kind: String, system_id: int) -> void:
	if id == "" or kind == "":
		return
	for m_v: Variant in active:
		if not (m_v is Dictionary):
			continue
		var m := m_v as Dictionary
		if str(m.get("type", "")) != "survey" or str(m.get("state", "active")) == "ready":
			continue
		var tv: Variant = m.get("target", {})
		var target: Dictionary = tv if tv is Dictionary else {}
		var want_kind := str(target.get("kind", "any"))
		if want_kind == "visit_system":
			continue
		if want_kind != "any" and want_kind != kind:
			continue
		var want_sid := int(target.get("system_id", -1))
		if want_sid >= 0 and system_id >= 0 and want_sid != system_id:
			continue
		var seen_v: Variant = m.get("seen", [])
		var seen: Array = seen_v if seen_v is Array else []
		if seen.has(id):
			continue
		seen.append(id)
		m["seen"] = seen
		m["progress"] = mini(int(m.get("goal", 1)), int(m.get("progress", 0)) + 1)
		_check_ready(m)
		_emit_update(m)

func _on_discovery(data: Dictionary) -> void:
	if not bool(data.get("new", true)):
		return
	var id := str(data.get("id", ""))
	if id == "":
		return
	var kind := str(data.get("kind", ""))
	var sid := -1
	var disc := _disc()
	var entry := disc.entry(id) if disc != null else {}
	if not entry.is_empty():
		kind = str(entry.get("kind", kind))
		sid = int(entry.get("system_id", -1))
	var meta_v: Variant = entry.get("meta", {}) if entry.get("meta", {}) is Dictionary else {}
	if meta_v is Dictionary:
		sid = int((meta_v as Dictionary).get("system_id", sid))
	if sid < 0 and data.has("system_id"):
		sid = int(data.get("system_id", -1))
	_survey_scan(id, kind, sid)

func _on_scan_completed(data: Dictionary) -> void:
	if not bool(data.get("new", true)):
		return
	var id := str(data.get("id", ""))
	if id == "":
		return
	var kind := str(data.get("kind", ""))
	var sid := -1
	var disc := _disc()
	var entry := disc.entry(id) if disc != null else {}
	if not entry.is_empty():
		kind = str(entry.get("kind", kind))
		sid = int(entry.get("system_id", -1))
	elif kind == "":
		return
	_survey_scan(id, kind, sid)

func _on_warp(data: Dictionary) -> void:
	var to := int(data.get("to", -1))
	if to < 0:
		return
	for m_v: Variant in active:
		if not (m_v is Dictionary):
			continue
		var m := m_v as Dictionary
		if str(m.get("type", "")) != "survey" or str(m.get("state", "active")) == "ready":
			continue
		var tv: Variant = m.get("target", {})
		var target: Dictionary = tv if tv is Dictionary else {}
		if str(target.get("kind", "")) != "visit_system":
			continue
		if int(target.get("system_id", -1)) != to:
			continue
		m["progress"] = int(m.get("goal", 1))
		_check_ready(m)
		_emit_update(m)

func _on_docked(data: Dictionary) -> void:
	var target_v: Variant = data.get("target", null)
	if not (target_v is Vessel) or not is_instance_valid(target_v):
		return
	var info := Factions.station_info(target_v as Vessel)
	var key := str(info.get("key", ""))
	var inv := _inv()
	for m_v: Variant in active:
		if not (m_v is Dictionary):
			continue
		var m := m_v as Dictionary
		if str(m.get("type", "")) != "deliver":
			continue
		var tv: Variant = m.get("target", {})
		var target: Dictionary = tv if tv is Dictionary else {}
		if str(target.get("dest_station_key", "")) != key:
			continue
		var qty := int(target.get("qty", m.get("goal", 1)))
		var count := inv.count(str(target.get("item", ""))) if inv != null else 0
		var new_prog := mini(qty, count)
		var old_prog := int(m.get("progress", 0))
		if new_prog != old_prog:
			m["progress"] = new_prog
			_check_ready(m)
			_emit_update(m)
		if new_prog >= qty and old_prog < qty:
			Ev.toast("Contract ready to turn in: %s" % str(m.get("title", "")), "good")

func _on_resource_gained(data: Dictionary) -> void:
	var id := str(data.get("id", data.get("item", "")))
	var qty := int(data.get("qty", data.get("amount", 0)))
	if id == "" or qty <= 0:
		return
	var inv := _inv()
	for m_v: Variant in active:
		if not (m_v is Dictionary):
			continue
		var m := m_v as Dictionary
		if str(m.get("type", "")) != "mine" or str(m.get("state", "active")) == "ready":
			continue
		var tv: Variant = m.get("target", {})
		var target: Dictionary = tv if tv is Dictionary else {}
		if str(target.get("item", "")) != id:
			continue
		if inv != null:
			m["last_count"] = inv.count(id)
		m["progress"] = mini(int(m.get("goal", 1)), int(m.get("progress", 0)) + qty)
		_check_ready(m)
		_emit_update(m)

func _on_trade(data: Dictionary) -> void:
	if str(data.get("kind", "")) != "buy":
		return
	var id := str(data.get("item", data.get("item_id", "")))
	if id == "":
		return
	var inv := _inv()
	var count := inv.count(id) if inv != null else 0
	for m_v: Variant in active:
		if not (m_v is Dictionary):
			continue
		var m := m_v as Dictionary
		if str(m.get("type", "")) != "mine":
			continue
		var tv: Variant = m.get("target", {})
		var target: Dictionary = tv if tv is Dictionary else {}
		if str(target.get("item", "")) == id:
			# Bought ore is not mined ore: re-baseline so the Inventory poll skips it.
			m["last_count"] = count

func _on_player_died(_data: Dictionary) -> void:
	var fail_ids: Array[String] = []
	for m_v: Variant in active:
		if m_v is Dictionary and str((m_v as Dictionary).get("type", "")) == "escort":
			fail_ids.append(str((m_v as Dictionary).get("id", "")))
	for id: String in fail_ids:
		fail_mission(id, "hauler lost")

# --- progress / completion / abandon / fail ---------------------------------------------------

## Advances timed/escort/mine/deliver contracts. Main calls this each physics tick; tests call it
## directly after changing state (Inventory, Game.time, hauler position).
func update(delta: float = 0.0) -> void:
	if _disposed:
		return
	var inv := _inv()
	var now := float(Game.time)
	var to_fail: Array = []   # [[id, reason], ...]
	for m_v: Variant in active:
		if not (m_v is Dictionary):
			continue
		var m := m_v as Dictionary
		var mtype := str(m.get("type", ""))
		var id := str(m.get("id", ""))
		var deadline := float(m.get("deadline", 0.0))
		if deadline > 0.0 and now > deadline:
			to_fail.append([id, "expired"])
			continue
		if str(m.get("state", "active")) == "ready":
			if mtype != "deliver":
				continue
		if mtype == "deliver" and inv != null:
			var tv: Variant = m.get("target", {})
			var target: Dictionary = tv if tv is Dictionary else {}
			var qty := int(target.get("qty", m.get("goal", 1)))
			var count := mini(qty, inv.count(str(target.get("item", ""))))
			if count != int(m.get("progress", 0)):
				m["progress"] = count
				_check_ready(m)
				_emit_update(m)
		elif mtype == "mine" and inv != null:
			var tv2: Variant = m.get("target", {})
			var target2: Dictionary = tv2 if tv2 is Dictionary else {}
			var item := str(target2.get("item", ""))
			var cur := inv.count(item)
			var last := int(m.get("last_count", cur))
			if cur > last:
				m["progress"] = mini(int(m.get("goal", 1)), int(m.get("progress", 0)) + (cur - last))
				m["last_count"] = cur
				_check_ready(m)
				_emit_update(m)
			elif cur < last:
				m["last_count"] = cur
		elif mtype == "escort":
			var fr := _update_escort(m, delta)
			if fr != "":
				to_fail.append([id, fr])
	for item_v: Variant in to_fail:
		var pair: Array = item_v as Array
		fail_mission(str(pair[0]), str(pair[1]))

## Moves/checks one escort hauler. Returns "" or a fail reason (the caller applies fail_mission
## after iterating the active array so the array is not mutated mid-loop).
func _update_escort(m: Dictionary, delta: float) -> String:
	var id := str(m.get("id", ""))
	var hauler := _find_vessel_with_meta("escort_mission_id", id)
	var rt_v: Variant = _runtime.get(id, null)
	if rt_v == null or not (rt_v is Dictionary):
		_runtime[id] = {"spawned": false}
		rt_v = _runtime[id]
	var rt: Dictionary = rt_v as Dictionary
	if hauler == null:
		if bool(rt.get("spawned", false)):
			return "hauler lost"
		_spawn_escort_vessel(m)
		hauler = _find_vessel_with_meta("escort_mission_id", id)
		if hauler == null:
			return ""
	var wp_v: Variant = m.get("waypoint", null)
	if not (wp_v is Array) or (wp_v as Array).size() < 2:
		return ""
	var wp := Vector2(float((wp_v as Array)[0]), float((wp_v as Array)[1]))
	var pos := Targeting.center(hauler)
	var to := wp - pos
	var dist := to.length()
	var total := maxf(1.0, float(m.get("total_distance", 1.0)))
	var pct := clampi(roundi((1.0 - dist / total) * 100.0), 0, 100)
	if dist <= 240.0:
		pct = 100
	if pct > int(m.get("progress", 0)):
		m["progress"] = pct
		if pct >= 100:
			m["state"] = "ready"
			hauler.linear_velocity = Vector2.ZERO
			hauler.angular_velocity = 0.0
		_emit_update(m)
	if pct >= 100:
		return ""
	if dist > 1.0 and delta > 0.0:
		var dir := to / dist
		var cur_v := hauler.linear_velocity
		var want_v := dir * 170.0
		var t := clampf(delta * 2.0, 0.0, 1.0)
		hauler.linear_velocity = cur_v.lerp(want_v, t)
		hauler.rotation = lerp_angle(hauler.rotation, dir.angle(), clampf(delta * 2.5, 0.0, 1.0))
	return ""

## Convenience completion check for tests / UI: refresh deliver/mine state from current inventory.
func refresh_progress() -> void:
	update(0.0)

func can_turn_in(mission_id: String, station: Variant = null) -> Dictionary:
	var m := mission_by_id(mission_id)
	if m.is_empty():
		return {"ok": false, "reason": "Contract is not active."}
	var mtype := str(m.get("type", ""))
	var tv: Variant = m.get("target", {})
	var target: Dictionary = tv if tv is Dictionary else {}
	var inv := _inv()
	if mtype == "deliver":
		if inv == null:
			return {"ok": false, "reason": "No inventory."}
		var qty := int(target.get("qty", m.get("goal", 1)))
		var item := str(target.get("item", ""))
		var have := inv.count(item)
		m["progress"] = mini(qty, have)
		_check_ready(m)
		if have < qty:
			return {"ok": false, "reason": "Need %d %s (have %d)." % [qty, str(DB.res(item).get("name", item)), have]}
		var dest_key := str(target.get("dest_station_key", ""))
		if station != null:
			var info := _station_info_any(station, m)
			if str(info.get("key", "")) != dest_key:
				return {"ok": false, "reason": "Deliver the cargo at %s." % str(target.get("dest_station_name", "the destination station"))}
			var rep_mgr := _rep()
			if rep_mgr != null:
				var ac := rep_mgr.station_access(info)
				if not bool(ac.get("missions_allowed", false)):
					return {"ok": false, "reason": str(ac.get("reason", "Contracts refused."))}
		return {"ok": true, "reason": "", "mission": m}
	if str(m.get("state", "active")) != "ready":
		return {"ok": false, "reason": "Contract is not complete yet."}
	if station != null:
		var info2 := _station_info_any(station, m)
		var rep_mgr2 := _rep()
		if rep_mgr2 != null:
			var ac2 := rep_mgr2.station_access(info2)
			if not bool(ac2.get("missions_allowed", false)):
				return {"ok": false, "reason": str(ac2.get("reason", "Contracts refused."))}
	return {"ok": true, "reason": "", "mission": m}

## Turns in a completed contract at a station: pays credits/items, reputation and blueprint
## rewards, moves it to history and emits Ev "mission_completed".
func turn_in(mission_id: String, station: Variant = null) -> Dictionary:
	var chk := can_turn_in(mission_id, station)
	if not bool(chk.get("ok", false)):
		return {"ok": false, "reason": str(chk.get("reason", "Cannot turn in."))}
	var m := mission_by_id(mission_id)
	var inv := _inv()
	var mtype := str(m.get("type", ""))
	var tv: Variant = m.get("target", {})
	var target: Dictionary = tv if tv is Dictionary else {}
	if mtype == "deliver" and inv != null:
		var qty := int(target.get("qty", m.get("goal", 1)))
		if inv.remove(str(target.get("item", "")), qty) < qty:
			return {"ok": false, "reason": "Cargo missing."}
	var reward := maxi(0, int(m.get("reward_credits", 0)))
	if inv != null:
		if reward > 0:
			inv.add_credits(reward)
			Ev.emit("credits", {"delta": reward, "reason": "Contract: %s" % str(m.get("title", ""))})
		var rv: Variant = m.get("reward_items", {})
		if rv is Dictionary:
			for k_v: Variant in (rv as Dictionary):
				var rid := str(k_v)
				var q := int((rv as Dictionary)[k_v])
				if q > 0:
					inv.add(rid, q)
		var bp := str(m.get("reward_blueprint", ""))
		if bp != "" and DB.parts.has(bp) and not bool(inv.unlocked.get(bp, false)):
			inv.unlocked[bp] = true
			Ev.emit("blueprint_unlocked", {"part_id": bp, "cost": 0, "source": "mission"})
	var rep_mgr := _rep()
	if rep_mgr != null:
		rep_mgr.add_rep(str(m.get("giver_faction", "none")), int(m.get("reward_rep", 0)), "mission_complete")
	m["state"] = "completed"
	m["completed_at"] = float(Game.time)
	active.erase(m)
	history.append(m.duplicate(true))
	while history.size() > HISTORY_MAX:
		history.remove_at(0)
	_cleanup_vessels(m)
	Ev.toast("Contract complete: %s  (+%d cr)" % [str(m.get("title", "Contract")), reward], "good")
	Ev.emit("mission_completed", {"mission_id": mission_id, "mission": m.duplicate(true), "reward": reward})
	Ev.emit("mission_updated", {"mission_id": mission_id, "mission": m.duplicate(true)})
	Ev.emit("save_request", {"reason": "mission_complete"})
	return {"ok": true, "reason": "", "reward": reward, "mission": m, "credits": inv.credits if inv != null else 0}

## Abandon an active contract (small reputation penalty with the giver).
func abandon_mission(mission_id: String) -> Dictionary:
	var m := mission_by_id(mission_id)
	if m.is_empty():
		return {"ok": false, "reason": "Contract is not active."}
	m["state"] = "abandoned"
	active.erase(m)
	history.append(m.duplicate(true))
	while history.size() > HISTORY_MAX:
		history.remove_at(0)
	var pen := _cfg_int("abandon_rep", -4)
	var rep_mgr := _rep()
	if rep_mgr != null and pen != 0:
		rep_mgr.add_rep(str(m.get("giver_faction", "none")), pen, "mission_abandoned")
	_cleanup_vessels(m)
	Ev.toast("Contract abandoned: %s" % str(m.get("title", "Contract")), "warn")
	Ev.emit("mission_abandoned", {"mission_id": mission_id, "mission": m.duplicate(true), "rep_delta": pen})
	Ev.emit("mission_updated", {"mission_id": mission_id, "mission": m.duplicate(true)})
	return {"ok": true, "reason": "", "rep_delta": pen}

## Fail an active contract (timeout, lost hauler, etc.) and apply the reputation penalty.
func fail_mission(mission_id: String, reason: String = "failed") -> Dictionary:
	var m := mission_by_id(mission_id)
	if m.is_empty():
		return {"ok": false, "reason": "Contract is not active."}
	m["state"] = "failed"
	m["fail_reason"] = reason
	active.erase(m)
	history.append(m.duplicate(true))
	while history.size() > HISTORY_MAX:
		history.remove_at(0)
	var pen := _cfg_int("fail_rep", -6)
	var rep_mgr := _rep()
	if rep_mgr != null and pen != 0:
		rep_mgr.add_rep(str(m.get("giver_faction", "none")), pen, "mission_failed")
	_cleanup_vessels(m)
	Ev.toast("Contract failed: %s (%s)" % [str(m.get("title", "Contract")), reason], "bad")
	Ev.emit("mission_failed", {"mission_id": mission_id, "reason": reason, "mission": m.duplicate(true), "rep_delta": pen})
	Ev.emit("mission_updated", {"mission_id": mission_id, "mission": m.duplicate(true)})
	return {"ok": true, "reason": reason}

## Short progress text for tracker rows.
func progress_text(m: Dictionary) -> String:
	var mtype := str(m.get("type", ""))
	var tv: Variant = m.get("target", {})
	var target: Dictionary = tv if tv is Dictionary else {}
	var prog := int(m.get("progress", 0))
	var goal := maxi(1, int(m.get("goal", 1)))
	match mtype:
		"deliver":
			return "%d/%d %s" % [mini(prog, goal), goal, str(DB.res(str(target.get("item", ""))).get("name", "cargo"))]
		"hunt":
			var bn := str(target.get("target_name", ""))
			if bn != "":
				return "%d/%d kills · %s" % [prog, goal, bn]
			return "%d/%d kills" % [prog, goal]
		"mine":
			return "%d/%d %s" % [prog, goal, str(DB.res(str(target.get("item", ""))).get("name", "ore"))]
		"survey":
			return "%d/%d scanned" % [prog, goal]
		"salvage":
			return "%d/%d units" % [prog, goal]
		"escort":
			return "%d%% to waypoint" % prog
		_:
			return "%d/%d" % [prog, goal]

## Sanitised copy safe for Save.check (strips runtime-only keys, ensures primitives).
func _sanitize_mission(m: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	for k_v: Variant in m:
		var key := str(k_v)
		if key.begins_with("_"):
			continue
		var v: Variant = m[k_v]
		if v is Dictionary:
			var d: Dictionary = {}
			for k2_v: Variant in (v as Dictionary):
				var v2: Variant = (v as Dictionary)[k2_v]
				if v2 is Dictionary:
					var d2: Dictionary = {}
					for k3_v: Variant in (v2 as Dictionary):
						var v3: Variant = (v2 as Dictionary)[k3_v]
						if v3 is int or v3 is float or v3 is String or v3 is bool:
							d2[str(k3_v)] = v3
					d[str(k2_v)] = d2
				elif v2 is Array:
					var a2: Array = []
					for av2: Variant in (v2 as Array):
						if av2 is String or av2 is int or av2 is float or av2 is bool:
							a2.append(av2)
					d[str(k2_v)] = a2
				elif v2 is int or v2 is float or v2 is String or v2 is bool:
					d[str(k2_v)] = v2
			out[key] = d
		elif v is Array:
			var a: Array = []
			for av: Variant in (v as Array):
				if av is String or av is int or av is float or av is bool:
					a.append(av)
			out[key] = a
		elif v is int or v is float or v is String or v is bool:
			out[key] = v
		elif v == null:
			out[key] = ""
	return out

# --- persistence ------------------------------------------------------------------------------

func save_data() -> Dictionary:
	var active_out: Array = []
	for m_v: Variant in active:
		if m_v is Dictionary:
			active_out.append(_sanitize_mission(m_v as Dictionary))
	var hist_out: Array = []
	for h_i in range(maxi(0, history.size() - HISTORY_MAX), history.size()):
		var hv: Variant = history[h_i]
		if hv is Dictionary:
			hist_out.append(_sanitize_mission(hv as Dictionary))
	var epochs_out: Dictionary = {}
	for k_v: Variant in epochs:
		epochs_out[str(k_v)] = int(epochs[k_v])
	var taken_out: Dictionary = {}
	for k2_v: Variant in taken:
		if bool(taken[k2_v]):
			taken_out[str(k2_v)] = true
	return {
		"version": SAVE_VERSION,
		"active": active_out,
		"history": hist_out,
		"epochs": epochs_out,
		"taken": taken_out,
	}

func load_data(d: Dictionary) -> void:
	for m_v: Variant in active:
		if m_v is Dictionary:
			_cleanup_vessels(m_v as Dictionary)
	active.clear()
	history.clear()
	epochs.clear()
	taken.clear()
	_offers_cache.clear()
	_runtime.clear()
	var ep_v: Variant = d.get("epochs", {})
	if ep_v is Dictionary:
		for k_v: Variant in (ep_v as Dictionary):
			epochs[str(k_v)] = maxi(0, _to_int((ep_v as Dictionary)[k_v], 0))
	var tk_v: Variant = d.get("taken", {})
	if tk_v is Dictionary:
		for k2_v: Variant in (tk_v as Dictionary):
			if bool((tk_v as Dictionary)[k2_v]):
				taken[str(k2_v)] = true
	var av: Variant = d.get("active", [])
	if av is Array:
		for mv: Variant in (av as Array):
			if not (mv is Dictionary):
				continue
			var m := _restore_mission(mv as Dictionary)
			if not m.is_empty():
				if str(m.get("type", "")) == "mine":
					var inv := _inv()
					var tv: Variant = m.get("target", {})
					var target: Dictionary = tv if tv is Dictionary else {}
					m["last_count"] = inv.count(str(target.get("item", ""))) if inv != null else 0
				active.append(m)
	var hv2: Variant = d.get("history", [])
	if hv2 is Array:
		for h_v: Variant in (hv2 as Array):
			if h_v is Dictionary:
				var hm := _restore_mission(h_v as Dictionary)
				if not hm.is_empty():
					hm["state"] = str((h_v as Dictionary).get("state", "completed"))
					history.append(hm)

func _restore_mission(src: Dictionary) -> Dictionary:
	var id := str(src.get("id", ""))
	var mtype := str(src.get("type", ""))
	if id == "" or not TYPES.has(mtype):
		return {}
	var m: Dictionary = {}
	for k_v: Variant in src:
		var key := str(k_v)
		var v: Variant = src[k_v]
		if v is float and (key in ["difficulty", "goal", "progress", "reward_credits", "reward_rep", "giver_sid", "giver_station_id", "target_sid", "generated_epoch", "last_count"]):
			m[key] = int(v)
		elif v is Dictionary:
			var d: Dictionary = {}
			for k2_v: Variant in (v as Dictionary):
				var v2: Variant = (v as Dictionary)[k2_v]
				if v2 is float and (str(k2_v) in ["qty", "count", "team", "dest_sid", "dest_station_id", "system_id"]):
					d[str(k2_v)] = int(v2)
				elif v2 is Array:
					var a: Array = []
					for a2v: Variant in (v2 as Array):
						a.append(a2v)
					d[str(k2_v)] = a
				else:
					d[str(k2_v)] = v2
			m[key] = d
		else:
			m[key] = v
	m["id"] = id
	m["type"] = mtype
	if not m.has("state"):
		m["state"] = "active"
	if not m.has("target") or not (m.get("target", {}) is Dictionary):
		m["target"] = {}
	if not m.has("goal"):
		m["goal"] = 1
	if not m.has("progress"):
		m["progress"] = 0
	if not m.has("reward_credits"):
		m["reward_credits"] = 0
	if not m.has("reward_rep"):
		m["reward_rep"] = 0
	if not m.has("reward_items") or not (m.get("reward_items", {}) is Dictionary):
		m["reward_items"] = {}
	if not m.has("reward_blueprint"):
		m["reward_blueprint"] = ""
	if not m.has("giver_faction"):
		m["giver_faction"] = "none"
	if not m.has("station_key"):
		m["station_key"] = Factions.station_key(int(m.get("giver_sid", 0)), int(m.get("giver_station_id", 0)))
	if mtype == "survey" and not (m.get("seen", []) is Array):
		m["seen"] = []
	if mtype == "mine" and not m.has("last_count"):
		m["last_count"] = -1
	m["_restored"] = true
	return m

static func _to_int(v: Variant, def_value: int = 0) -> int:
	if v is int:
		return v
	if v is float and is_finite(float(v)):
		return int(v)
	if v is String and (v as String).is_valid_int():
		return (v as String).to_int()
	return def_value
