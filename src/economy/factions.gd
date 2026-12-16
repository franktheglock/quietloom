class_name Factions
extends RefCounted
## Static faction data + helpers shared by reputation, markets, missions and station services.
## Data lives in data/factions.json. The six galaxy-power / system ids match Galaxy.FACTIONS
## (meridian, rust, vael, korrun, swarm, none); "lanternkeepers" is the vanished seventh standing
## that can only be raised through story / ruins / language.

const DATA_TABLE := "factions"
const STORY_FACTION := "lanternkeepers"
const NONE := "none"

## Ids that own stations/ships and drive access/hostility rules (Galaxy.FACTIONS order).
static func galaxy_ids() -> Array[String]:
	var out: Array[String] = []
	for id: String in Galaxy.FACTIONS:
		out.append(id)
	return out

## Every tracked standing, including the vanished Lanternkeepers.
static func all_ids() -> Array[String]:
	var out := galaxy_ids()
	out.append(STORY_FACTION)
	return out

static func table() -> Dictionary:
	var t_v: Variant = DB.table(DATA_TABLE)
	if t_v is Dictionary:
		return t_v as Dictionary
	return {}

static func def(faction_id: String) -> Dictionary:
	var t := table()
	var v: Variant = t.get(faction_id, {})
	if v is Dictionary:
		return v as Dictionary
	return {}

static func known(faction_id: String) -> bool:
	return all_ids().has(faction_id)

static func is_galaxy_faction(faction_id: String) -> bool:
	return Galaxy.FACTIONS.has(faction_id)

static func display_name(faction_id: String) -> String:
	if faction_id == "":
		return "Unclaimed"
	if faction_id == STORY_FACTION:
		return "Lanternkeepers"
	var d := def(faction_id)
	var nm := str(d.get("name", ""))
	if nm != "":
		return nm
	if faction_id == "none":
		return "Unclaimed"
	return Galaxy.faction_display(faction_id)

static func short_name(faction_id: String) -> String:
	var d := def(faction_id)
	var nm := str(d.get("short", ""))
	if nm != "":
		return nm
	return display_name(faction_id)

static func color(faction_id: String) -> Color:
	if faction_id == STORY_FACTION:
		return Color(1.0, 0.80, 0.42)
	if Galaxy.FACTION_COLORS.has(faction_id):
		return Galaxy.FACTION_COLORS[faction_id] as Color
	return Color(0.62, 0.66, 0.72)

static func species_for(faction_id: String) -> String:
	var d := def(faction_id)
	var sp := str(d.get("species", ""))
	if sp == "" and (faction_id == "meridian" or faction_id == "vael" or faction_id == "korrun" or faction_id == STORY_FACTION):
		return faction_id
	return sp

static func rivals_of(faction_id: String) -> Array:
	var d := def(faction_id)
	var rv: Variant = d.get("rivals", [])
	if rv is Array:
		return rv as Array
	return []

## Symmetric rival test: either side listing the other counts.
static func are_rivals(a: String, b: String) -> bool:
	if a == "" or b == "" or a == b:
		return false
	if rivals_of(a).has(b) or rivals_of(b).has(a):
		return true
	return false

static func team_to_faction(team: int) -> String:
	match team:
		C.TEAM_PLAYER:
			return "player"
		C.TEAM_MERIDIAN:
			return "meridian"
		C.TEAM_PIRATE:
			return "rust"
		C.TEAM_VAEL:
			return "vael"
		C.TEAM_KORRUN:
			return "korrun"
		C.TEAM_SWARM:
			return "swarm"
		_:
			return NONE

static func faction_to_team(faction_id: String) -> int:
	match faction_id:
		"meridian":
			return C.TEAM_MERIDIAN
		"rust":
			return C.TEAM_PIRATE
		"vael":
			return C.TEAM_VAEL
		"korrun":
			return C.TEAM_KORRUN
		"swarm":
			return C.TEAM_SWARM
		_:
			return C.TEAM_NEUTRAL

## Faction that owns a vessel/station: station metadata wins, otherwise the team mapping.
static func vessel_faction(v: Vessel) -> String:
	if v == null or not is_instance_valid(v):
		return ""
	if v.has_meta("faction"):
		var f := str(v.get_meta("faction"))
		if f != "":
			return f
	if v.design != null and v.design.meta.has("faction"):
		var f2 := str(v.design.meta.get("faction", ""))
		if f2 != "":
			return f2
	var tf := team_to_faction(v.team)
	if tf == "player":
		return "player"
	return tf

static func station_key(system_id: int, station_id: int) -> String:
	return "%d:%d" % [system_id, station_id]

## Normalises a station Vessel or a station-like Dictionary into one info shape.
static func station_info(station: Variant) -> Dictionary:
	var out := {
		"key": "",
		"system_id": 0,
		"station_id": 0,
		"name": "Station",
		"faction": "none",
		"design": "independent",
		"economy": "frontier",
		"services": [],
	}
	if station == null:
		return out
	if station is Vessel:
		var v := station as Vessel
		if not is_instance_valid(v):
			return out
		out["system_id"] = int(v.get_meta("system_id", 0))
		out["station_id"] = int(v.get_meta("station_id", 0))
		out["name"] = str(v.get_meta("station_name", v.design.name if v.design != null else "Station"))
		out["faction"] = str(v.get_meta("faction", "none"))
		out["design"] = str(v.get_meta("design_id", "independent"))
		out["economy"] = str(v.get_meta("economy", "frontier"))
		var sv: Variant = v.get_meta("services", [])
		var list: Array = []
		if sv is Array:
			for s_v: Variant in (sv as Array):
				list.append(str(s_v))
		out["services"] = list
		out["key"] = station_key(int(out["system_id"]), int(out["station_id"]))
		return out
	if station is Dictionary:
		var d := station as Dictionary
		out["system_id"] = int(d.get("system_id", d.get("sid", 0)))
		out["station_id"] = int(d.get("station_id", d.get("stid", 0)))
		out["name"] = str(d.get("name", "Station"))
		out["faction"] = str(d.get("faction", "none"))
		out["design"] = str(d.get("design", d.get("design_id", "independent")))
		out["economy"] = str(d.get("economy", "frontier"))
		var sv2: Variant = d.get("services", [])
		var list2: Array = []
		if sv2 is Array:
			for s2_v: Variant in (sv2 as Array):
				list2.append(str(s2_v))
		out["services"] = list2
		var k := str(d.get("key", ""))
		out["key"] = k if k != "" else station_key(int(out["system_id"]), int(out["station_id"]))
		return out
	return out
