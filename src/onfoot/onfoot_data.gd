class_name OnFootData
extends RefCounted
## Static tables for on-foot play: character movement speeds, weapon stats, starting ammo and
## fallback colours per character kind. Owned by the on-foot body worker; later workers read it.
##
## Weapon table fields:
##   dmg         damage per pellet (character) / per shot (walls take 0.25x, props take 1.5x)
##   rate        shots per second
##   range       max ray length in vessel-local px
##   spread      cone half-angle in degrees (uniform random per pellet)
##   pellets     number of rays per trigger pull
##   noise       noise event radius in px
##   sound       Sfx name passed to Sfx.play_at
##   ammo        true when the weapon consumes rounds from Character.ammo (pistol is infinite)
##   pierce_doors  how many closed doors one shot passes through (rifle: 1)
##   color       tracer / muzzle flash colour
##   muzzle_size fx_muzzle size hint

const WALK_SPEED := 70.0
const SPRINT_SPEED := 115.0
const SNEAK_SPEED := 38.0
const STEP_NOISE_RADIUS := 60.0

const WEAPON_ORDER := ["pistol", "smg", "shotgun", "rifle"]

const WEAPONS: Dictionary = {
	"pistol": {
		"dmg": 22.0, "rate": 2.5, "range": 260.0, "spread": 1.5, "pellets": 1,
		"noise": 90.0, "sound": "silenced", "ammo": false, "pierce_doors": 0,
		"color": Color(0.82, 0.94, 1.0), "muzzle_size": 0.7,
	},
	"smg": {
		"dmg": 9.0, "rate": 10.0, "range": 220.0, "spread": 6.0, "pellets": 1,
		"noise": 320.0, "sound": "gunshot", "ammo": true, "pierce_doors": 0,
		"color": Color(1.0, 0.78, 0.42), "muzzle_size": 0.8,
	},
	"shotgun": {
		"dmg": 7.0, "rate": 1.1, "range": 130.0, "spread": 12.0, "pellets": 8,
		"noise": 380.0, "sound": "shotgun", "ammo": true, "pierce_doors": 0,
		"color": Color(1.0, 0.62, 0.28), "muzzle_size": 1.2,
	},
	"rifle": {
		"dmg": 45.0, "rate": 1.2, "range": 340.0, "spread": 0.5, "pellets": 1,
		"noise": 360.0, "sound": "gunshot", "ammo": true, "pierce_doors": 1,
		"color": Color(0.55, 0.82, 1.0), "muzzle_size": 1.1,
	},
}

## Starting rounds. Pistol is infinite (-1); it is never decremented.
const START_AMMO: Dictionary = {
	"pistol": -1,
	"smg": 90,
	"shotgun": 16,
	"rifle": 10,
}

const KIND_COLORS: Dictionary = {
	"player": Color(0.35, 0.85, 0.82),
	"pirate": Color(0.88, 0.30, 0.26),
	"meridian": Color(0.38, 0.62, 0.94),
	"vael": Color(0.68, 0.80, 0.34),
	"korrun": Color(0.66, 0.47, 0.90),
	"swarm": Color(0.90, 0.55, 0.20),
	"civilian": Color(0.72, 0.74, 0.78),
}

## Shared weapon-definition dictionary (do not mutate) or {} for unknown ids.
static func weapon(id: String) -> Dictionary:
	return WEAPONS.get(id, {})

static func has_weapon(id: String) -> bool:
	return WEAPONS.has(id)

## Fresh ammo dictionary for a newly spawned character.
static func starting_ammo() -> Dictionary:
	return START_AMMO.duplicate()

## Fallback body colour for a sprite kind.
static func kind_color(k: String) -> Color:
	var c: Variant = KIND_COLORS.get(k, null)
	if c is Color:
		return c
	return KIND_COLORS["civilian"]
