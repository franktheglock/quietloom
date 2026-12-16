class_name ReputationManager
extends RefCounted
## Per-faction player reputation (-1000..1000, neutral 0), persistence provider "reputation".
## Real actions shift standing: killing faction ships (penalty for that faction, gain for rivals),
## attacking stations, trading, completing/failing missions, learning a people's language.
## Effects: station access/hostility, trade price modifiers, mission availability/reward bonus and
## pirate aggression/truce thresholds.

const SAVE_KEY := "reputation"
const SAVE_VERSION := 1
const MIN_REP := -1000
const MAX_REP := 1000
const HOSTILE_BELOW := -400        # stations/ships treat the player as an enemy; docking refused
const EMBARGO_BELOW := -150        # stations allow docking but refuse trade and contracts
const FRIENDLY_AT := 150
const ALLIED_AT := 500
const TRUCE_AT := 400              # Rust Choir stops hunting the player
const SHIP_KILL_PENALTY := -15
const RIVAL_KILL_GAIN := 4
const STATION_ATTACK_PENALTY := -10
const TRADE_REP_GAIN := 1
const WORD_REP_GAIN := 4

var rep_map: Dictionary = {}       # faction id -> int
var _last_station_hit: Dictionary = {}   # station instance id -> Game.time
var _disposed: bool = false

func _init(p_register_save: bool = true) -> void:
	for id: String in Factions.all_ids():
		rep_map[id] = 0
	if p_register_save:
		Save.register(self, SAVE_KEY)
	Ev.on("vessel_destroyed", _on_vessel_destroyed)
	Ev.on("part_damaged", _on_part_damaged)
	Ev.on("trade", _on_trade)
	Ev.on("word_learned", _on_word_learned)

func dispose() -> void:
	if _disposed:
		return
	_disposed = true
	Ev.off("vessel_destroyed", _on_vessel_destroyed)
	Ev.off("part_damaged", _on_part_damaged)
	Ev.off("trade", _on_trade)
	Ev.off("word_learned", _on_word_learned)
	var cur: Variant = Save.providers.get(SAVE_KEY, null)
	if cur == self:
		Save.unregister(SAVE_KEY)

func reset() -> void:
	rep_map.clear()
	for id: String in Factions.all_ids():
		rep_map[id] = 0
	_last_station_hit.clear()
	_emit_changed("", 0, 0, "reset")

# --- queries / mutations ----------------------------------------------------------------------

func rep(faction: String) -> int:
	if rep_map.has(faction):
		return clampi(int(rep_map[faction]), MIN_REP, MAX_REP)
	return 0

func set_rep(faction: String, value: int) -> int:
	if not Factions.all_ids().has(faction):
		return 0
	var old := rep(faction)
	var nv := clampi(value, MIN_REP, MAX_REP)
	rep_map[faction] = nv
	if nv != old:
		_emit_changed(faction, old, nv, "set")
	return nv

func add_rep(faction: String, delta: int, reason: String = "") -> int:
	if delta == 0 or not Factions.all_ids().has(faction):
		return rep(faction)
	var old := rep(faction)
	var nv := clampi(old + delta, MIN_REP, MAX_REP)
	rep_map[faction] = nv
	if nv != old:
		_emit_changed(faction, old, nv, reason)
	return nv

func _emit_changed(faction: String, old: int, nv: int, reason: String) -> void:
	Ev.emit("reputation_changed", {
		"faction": faction, "old": old, "new": nv, "delta": nv - old, "reason": reason,
	})
	if faction == "" or _rank(old) == _rank(nv):
		return
	var msg := "Standing with %s: %s" % [Factions.display_name(faction), standing(faction)]
	if nv > old:
		Ev.toast(msg, "good")
	else:
		Ev.toast(msg, "warn")

func _rank(v: int) -> int:
	if v <= HOSTILE_BELOW:
		return -2
	if v <= EMBARGO_BELOW:
		return -1
	if v >= ALLIED_AT:
		return 2
	if v >= FRIENDLY_AT:
		return 1
	return 0

func standing(faction: String) -> String:
	if not Factions.known(faction):
		return "Unknown"
	if not Factions.is_galaxy_faction(faction):
		# Vanished Lanternkeepers have no stations: use story wording.
		var lv := rep(faction)
		if lv >= ALLIED_AT:
			return "Remembered"
		if lv >= FRIENDLY_AT:
			return "Recognized"
		if lv <= EMBARGO_BELOW:
			return "Forgotten"
		return "Unread"
	var v := rep(faction)
	if v <= HOSTILE_BELOW:
		return "Hostile"
	if v <= EMBARGO_BELOW:
		return "Distrusted"
	if v >= ALLIED_AT:
		return "Allied"
	if v >= FRIENDLY_AT:
		return "Friendly"
	return "Neutral"

func standing_color(faction: String) -> Color:
	var v := rep(faction)
	if v <= HOSTILE_BELOW:
		return UiTheme.RED
	if v <= EMBARGO_BELOW:
		return UiTheme.AMBER
	if v >= FRIENDLY_AT:
		return UiTheme.GREEN
	return UiTheme.TEXT_DIM

## Compact signed text like "Meridian Compact  +120 (Friendly)".
func standing_line(faction: String) -> String:
	if not Factions.known(faction) or faction == "none":
		return "%s  ·  %s" % [Factions.display_name(faction), standing(faction)]
	var v := rep(faction)
	var sign_txt := "+%d" % v if v > 0 else str(v)
	return "%s  %s (%s)" % [Factions.display_name(faction), sign_txt, standing(faction)]

func is_hostile(faction: String) -> bool:
	if faction == "" or faction == "none" or faction == Factions.STORY_FACTION:
		return false
	return rep(faction) <= HOSTILE_BELOW

func is_embargoed(faction: String) -> bool:
	if faction == "" or faction == "none" or faction == Factions.STORY_FACTION:
		return false
	return rep(faction) <= EMBARGO_BELOW and not is_hostile(faction)

## Station access rules for a faction id or a station Vessel/Dictionary.
## Returns {allowed, dock_allowed, trade_allowed, missions_allowed, hostile, embargoed, reason}.
func station_access(station_or_faction: Variant) -> Dictionary:
	var faction := ""
	if station_or_faction is Vessel or station_or_faction is Dictionary:
		faction = str(Factions.station_info(station_or_faction).get("faction", "none"))
	else:
		faction = str(station_or_faction)
	if faction == "" or faction == "none" or faction == Factions.STORY_FACTION:
		return {"allowed": true, "dock_allowed": true, "trade_allowed": true, "missions_allowed": true, "hostile": false, "embargoed": false, "reason": ""}
	if is_hostile(faction):
		var nm := Factions.display_name(faction)
		return {
			"allowed": false, "dock_allowed": false, "trade_allowed": false, "missions_allowed": false,
			"hostile": true, "embargoed": false,
			"reason": "%s station defences are hostile — docking refused." % nm,
		}
	if is_embargoed(faction):
		return {
			"allowed": true, "dock_allowed": true, "trade_allowed": false, "missions_allowed": false,
			"hostile": false, "embargoed": true,
			"reason": "%s customs embargo — trade and contracts refused." % Factions.display_name(faction),
		}
	return {"allowed": true, "dock_allowed": true, "trade_allowed": true, "missions_allowed": true, "hostile": false, "embargoed": false, "reason": ""}

func can_dock(station_or_faction: Variant) -> bool:
	return bool(station_access(station_or_faction).get("dock_allowed", false))

func can_trade(station_or_faction: Variant) -> bool:
	return bool(station_access(station_or_faction).get("trade_allowed", false))

func can_missions(station_or_faction: Variant) -> bool:
	return bool(station_access(station_or_faction).get("missions_allowed", false))

## Price multipliers from standing: high rep discounts buying and pays more when selling;
## low (but still trading) rep makes both worse.
func price_buy_mult(faction: String) -> float:
	if faction == "" or faction == "none" or faction == Factions.STORY_FACTION:
		return 1.0
	var v := rep(faction)
	if v > 0:
		return 1.0 - float(mini(v, MAX_REP)) * 0.0002
	if v < 0:
		return 1.0 + float(mini(-v, 150)) * 0.001
	return 1.0

func price_sell_mult(faction: String) -> float:
	if faction == "" or faction == "none" or faction == Factions.STORY_FACTION:
		return 1.0
	var v := rep(faction)
	if v > 0:
		return 1.0 + float(mini(v, MAX_REP)) * 0.00015
	if v < 0:
		return 1.0 - float(mini(-v, 150)) * 0.0008
	return 1.0

## Reputation scales contract rewards: friendly/allied pilots get better-paying boards.
func mission_reward_mult(faction: String) -> float:
	if faction == "" or faction == "none" or faction == Factions.STORY_FACTION:
		return 1.0
	var v := rep(faction)
	if v > 0:
		return 1.0 + float(mini(v, MAX_REP)) * 0.0003
	if v < 0:
		return 1.0 + float(maxi(v, EMBARGO_BELOW)) * 0.0002
	return 1.0

## Extra offer slots unlocked by high standing (0..2).
func mission_offer_bonus(faction: String) -> int:
	var v := rep(faction)
	if v >= ALLIED_AT:
		return 2
	if v >= FRIENDLY_AT:
		return 1
	return 0

# --- pirate aggression thresholds -------------------------------------------------------------

func pirate_truce() -> bool:
	return rep("rust") >= TRUCE_AT

## 0.4 (truce-ish, wary) .. 1.6 (hunted). Used by the director / reported to callers.
func pirate_aggression_mult() -> float:
	var v := rep("rust")
	if v >= TRUCE_AT:
		return 0.4
	if v <= HOSTILE_BELOW:
		return 1.6
	return clampf(1.0 - float(v) * 0.0007, 0.4, 1.6)

func pirate_aggro_label() -> String:
	if pirate_truce():
		return "Truce"
	if is_hostile("rust"):
		return "Hunted"
	return "Normal"

# --- event handlers ---------------------------------------------------------------------------

func _on_vessel_destroyed(data: Dictionary) -> void:
	var v_v: Variant = data.get("vessel", null)
	if not (v_v is Vessel) or not is_instance_valid(v_v):
		return
	var v := v_v as Vessel
	if v.design == null or v.kind == "station" or bool(v.get_meta("station", false)) or v.is_derelict:
		return
	if v.team == C.TEAM_PLAYER:
		return
	if Game.player != null and is_instance_valid(Game.player):
		var pv: Variant = (Game.player as Object).get("vessel")
		if pv == v:
			return
	var faction := Factions.vessel_faction(v)
	if not Factions.is_galaxy_faction(faction) or faction == "none":
		return
	add_rep(faction, SHIP_KILL_PENALTY, "ship_kill")
	for other: String in Factions.all_ids():
		if other == faction or other == "none" or other == Factions.STORY_FACTION:
			continue
		if Factions.are_rivals(other, faction):
			add_rep(other, RIVAL_KILL_GAIN, "rival_kill")

func _on_part_damaged(data: Dictionary) -> void:
	var v_v: Variant = data.get("vessel", null)
	if not (v_v is Vessel) or not is_instance_valid(v_v):
		return
	var v := v_v as Vessel
	if v.design == null or not (v.kind == "station" or bool(v.get_meta("station", false))):
		return
	if v.team == C.TEAM_PLAYER:
		return
	var amount_v: Variant = data.get("amount", 0.0)
	if not (amount_v is float or amount_v is int) or float(amount_v) <= 0.0:
		return
	# Only count hits when the player is the nearby attacker (avoids ambient crossfire noise).
	if Game.player != null and is_instance_valid(Game.player):
		var pv: Variant = (Game.player as Object).get("vessel")
		if pv is Vessel and is_instance_valid(pv):
			var pc := Targeting.center(pv as Vessel)
			if pc.distance_to(v.global_position) > 3500.0:
				return
	var id := v.get_instance_id()
	var last := float(_last_station_hit.get(id, -1000.0))
	var now := float(Game.time)
	if now - last < 1.0 and now >= last:
		return
	_last_station_hit[id] = now
	var faction := Factions.vessel_faction(v)
	if Factions.is_galaxy_faction(faction) and faction != "none":
		add_rep(faction, STATION_ATTACK_PENALTY, "station_attack")

func _on_trade(data: Dictionary) -> void:
	var faction := str(data.get("faction", ""))
	if Factions.is_galaxy_faction(faction) and faction != "none":
		add_rep(faction, TRADE_REP_GAIN, "trade")

func _on_word_learned(data: Dictionary) -> void:
	var species := str(data.get("species", ""))
	if species == "":
		return
	if Factions.all_ids().has(species):
		add_rep(species, WORD_REP_GAIN, "language")

# --- persistence ------------------------------------------------------------------------------

func save_data() -> Dictionary:
	var out: Dictionary = {}
	for id: String in Factions.all_ids():
		out[id] = rep(id)
	return {"version": SAVE_VERSION, "rep": out}

func load_data(d: Dictionary) -> void:
	rep_map.clear()
	for id: String in Factions.all_ids():
		rep_map[id] = 0
	_last_station_hit.clear()
	var rv: Variant = d.get("rep", {})
	if rv is Dictionary:
		for k_v: Variant in (rv as Dictionary):
			var fid := str(k_v)
			if not Factions.all_ids().has(fid):
				continue
			var v: Variant = (rv as Dictionary)[k_v]
			var iv := 0
			if v is int:
				iv = int(v)
			elif v is float and is_finite(float(v)):
				iv = int(v)
			elif v is String and (v as String).is_valid_int():
				iv = (v as String).to_int()
			rep_map[fid] = clampi(iv, MIN_REP, MAX_REP)
	Ev.emit("reputation_loaded", {"rep": rep_map.duplicate()})
