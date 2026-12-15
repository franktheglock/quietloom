class_name C
## Shared constants. Nobody edits this without the lead; propose additions in your return notes.

# --- sizes (pixels) ---
const PART := 32          # one ship-part grid cell
const ITILE := 8          # interior tile (4x4 per part cell)
const TTILE := 16         # terrain tile (planets, moons, asteroids)
const CHUNK := 32         # terrain tiles per chunk side (512 px)
const IPART := 4          # interior tiles per part cell side

# --- physics layers (bit values) ---
const L_VESSEL := 1
const L_STATIC := 2       # asteroids and other immovable bodies
const L_TERRAIN := 4      # terrain colliders (landed structures, ground targets)
const L_SENSOR := 8

# --- teams ---
const TEAM_PLAYER := 0
const TEAM_MERIDIAN := 1
const TEAM_PIRATE := 2
const TEAM_VAEL := 3
const TEAM_KORRUN := 4
const TEAM_SWARM := 5
const TEAM_NEUTRAL := 6

# --- game modes ---
const GAME_NORMAL := 0
const GAME_CREATIVE := 1

# --- player modes ---
const PM_PILOT := 0
const PM_ON_FOOT := 1
const PM_DRONE := 2
const PM_BUILDER := 3
const PM_TERMINAL := 4
const PM_GALAXY_MAP := 5
const PM_TACTICAL := 6
const PM_MENU := 7

# --- tile flags ---
const T_FLOOR := 1        # walkable
const T_SOLID := 2        # blocks movement and bullets
const T_LIQUID := 4       # slows and hurts (see dmg)
const T_HAZARD := 8       # hurts to stand on / breathe
const T_DOOR := 16
const T_GLASS := 32       # blocks movement, not sight
const T_BREACH := 64      # hole to vacuum
const T_VISION := 128     # blocks sight only (cover that can be shot over)

# --- binding slots ---
const BIND_SLOTS := 12

static func facing(rot: int) -> Vector2:
	return Vector2.RIGHT.rotated(float(rot & 3) * PI * 0.5)

static func is_creative(mode: int) -> bool:
	return mode == GAME_CREATIVE

## Default hostility rules. The faction table (data/factions.json) replaces this in the economy milestone.
static func hostile(a: int, b: int) -> bool:
	if a == b or a == TEAM_NEUTRAL or b == TEAM_NEUTRAL:
		return false
	if a == TEAM_SWARM or b == TEAM_SWARM:
		return true
	if a == TEAM_PIRATE or b == TEAM_PIRATE:
		return true
	return false
