class_name AudioManifest
extends RefCounted
## Single source of truth for the baked audio set: file names, categories and which are loops.

const WEAPONS := ["laser", "cannon", "shotgun", "rail", "missile", "plasma", "arc", "beam", "mine", "torpedo"]
const IMPACTS := ["hit_hull", "hit_shield", "hit_rock", "hit_flesh"]
const EXPLOSIONS := ["explode_s", "explode_m", "explode_l"]
const SHIP := ["thruster", "boost", "alarm", "shield_down", "shield_up", "dock", "undock", "land",
	"takeoff", "warp", "cruise", "overheat", "part_break"]
const ON_FOOT := ["step", "gunshot", "silenced", "melee", "hurt", "death", "grenade", "hack_ok",
	"hack_fail", "door", "breach", "pickup"]
const UI := ["click", "hover", "confirm", "cancel", "error", "toast", "scan", "craft", "place",
	"remove", "build", "credits", "levelup", "save"]
const AMBIENCE := ["amb_space", "amb_planet_wind", "amb_rain", "amb_station"]
const CREATURES := ["creature_a", "creature_b", "creature_c"]
const MUSIC_TRACKS := ["menu", "space", "planet", "combat"]

## SFX loops that Sfx.loop() accepts (files with the same basename).
const SFX_LOOPS := ["thruster", "boost", "alarm", "cruise", "amb_space", "amb_planet_wind",
	"amb_rain", "amb_station"]

static func sfx_names() -> Array[String]:
	var out: Array[String] = []
	for group: Array in [WEAPONS, IMPACTS, EXPLOSIONS, SHIP, ON_FOOT, UI, AMBIENCE, CREATURES]:
		for n: String in group:
			out.append(n)
	return out

## Basenames of the music WAV files ("music_" + track).
static func music_file_names() -> Array[String]:
	var out: Array[String] = []
	for track: String in MUSIC_TRACKS:
		out.append("music_" + track)
	return out

static func all_file_names() -> Array[String]:
	var out: Array[String] = sfx_names()
	out.append_array(music_file_names())
	return out

static func loop_file_names() -> Array[String]:
	var out: Array[String] = []
	for n: String in SFX_LOOPS:
		out.append(n)
	out.append_array(music_file_names())
	return out

static func is_loop_file(filename: String) -> bool:
	return loop_file_names().has(filename)
