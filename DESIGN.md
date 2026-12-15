# QUIETLOOM — Design & Architecture

A single-player, top-down 2D space game for PC, built in Godot 4.8 (GDScript, Compatibility renderer).
You are a **wright**: a salvager-pilot who builds ships out of parts, drifts between star systems,
boards wrecks and pirate hulls, and follows a mystery through a galaxy that went quiet.

Inspirations (mechanics only, nothing copied): Heat Signature (piloting + boarding), Nimbatus (modular
builder + part damage), No Man's Sky (exploration + discovery). All names, art, world, code are original.

Core loop: **Explore -> discover and gather -> craft and build -> fly, fight or sneak -> board, loot or
trade -> upgrade -> push deeper into the galaxy.**

---

## 1. Tech stack, layout, conventions

- Engine: **Godot 4.8 stable**, GDScript only. Renderer: **Compatibility (OpenGL)** — chosen so the game
  hits 60 FPS on weak GPUs and runs on any hardware. HDR 2D + glow, normal-mapped 2D lights and 2D
  shadows all work in this renderer.
- All simulation runs in `_physics_process` (60 Hz). **Physics interpolation is ON** (project setting):
  anything moved in physics ticks is interpolated by the engine. Rules: never set a transform in
  `_process` on a simulated node; the camera is updated in `_process` from
  `target.get_global_transform_interpolated()`; custom-simulated arrays (projectiles) store previous
  positions and lerp with `Engine.get_physics_interpolation_fraction()`; call
  `reset_physics_interpolation()` after teleports.
- Scenes are built **in code** (GDScript). Hand-written `.tscn` is kept to tiny bootstrap scenes
  (`src/main.tscn`, `tests/run.tscn`).
- The **world renders inside a SubViewport** (`Game.world_viewport`, created by `src/main.gd`) so the
  world resolution scale and post FX are independent of the UI. HUD and screens live in the root
  viewport on CanvasLayers. World modules: `Game.world`, `Game.camera`; never call
  `get_global_mouse_position()` on world nodes — use `Game.world_mouse()`.
- GDScript style: tabs, static typing where the type is known, `class_name` on every class, no
  `await` inside physics callbacks, no per-frame allocations in hot loops, data from `data/*.json`.
- Autoloads (singletons) live in `src/core/` and are owned by the lead: `Ev`, `DB`, `Game`, `Settings`,
  `Keys`, `Art`, `Sfx`, `Save`. Workers must not edit core files; if a change is needed, say so in the
  return notes. Use `Ev.emit(name, data)` / `Ev.on(name, callable)` (string-keyed bus) so no one has to
  edit a shared signals file.

```
res://
  project.godot
  data/              JSON content (see §5). Core tables are lead-owned.
  assets/generated/  baked PNG art (albedo / normal / emissive atlases)
  assets/audio/      baked WAV sound effects and music loops
  src/core/          autoloads + const.gd (class_name C)
  src/main.tscn, src/main.gd      bootstrap (owned by the lead)
  src/ship/          ShipDesign, Vessel, hull drawing, interiors, blueprints
  src/builder/       builder screen
  src/combat/        projectiles, weapon effects (mods), damage helpers, AI brains
  src/fx/            particles, debris, screen shake, glow helpers
  src/onfoot/        Character, crew AI, stealth, gadgets, hacking, pause-and-aim
  src/world/         galaxy, star system, bodies (star/planet/moon/asteroid/station/wreck/anomaly),
                     TileWorld, terrain generation/rendering, flora, creatures, weather
  src/player/        player state machine, camera rig, HUD, input handling
  src/survival/      inventory, harvesting/mining, refining, crafting, gear, suit
  src/base/          base building
  src/fleet/         fleet, drones, orders, tactical map, crew, mothership services
  src/economy/       markets, factions, missions, loot, scrapping
  src/discovery/     scanning, logbook, languages, ruins, story
  src/ui/            menus and screens (main menu, settings, inventory, map, terminal, ...)
  src/gfx/           radiance-cascade GI, shaders, lighting helpers
  tools/             art/audio bake scripts, godot.cmd wrapper
  tests/             headless test runner, suites, replays, tester reports
```

### Running things (Windows, PowerShell)

`tools\godot.cmd` finds the Godot 4.8 binary (`GODOT_BIN` env var, then the known install path, then PATH).

```
tools\godot.cmd --headless --path . --import                         # after adding class_name scripts or assets
tools\godot.cmd --headless --path . --fixed-fps 60 res://tests/run.tscn -- --suite=ship
tools\godot.cmd --path . res://src/main.tscn                         # play (windowed)
tools\godot.cmd --path . --quit-after 600 res://tests/shot.tscn -- --out=user://shot.png
```

`--import` must be re-run whenever a new `class_name` script or imported asset is added, otherwise the
global class cache is stale and scripts fail to parse. `--fixed-fps 60` makes headless runs
deterministic and as fast as the CPU allows. Always pass `--quit-after N` to windowed runs so a hung
scene cannot leave a process behind. Never run two windowed Godot instances on the same project at once.

---

## 2. World model and scale

**One continuous 2D world per star system.** There is no scene change between "space" and "planet
surface": a planet is a huge flat disc that exists in the system at its orbital position, and flying
onto it *is* descending onto it. All coordinates are pixels.

| Constant | Value | Meaning |
|---|---|---|
| `C.PART` | 32 | one ship-part grid cell |
| `C.ITILE` | 8 | interior tile (4x4 per part cell) |
| `C.TTILE` | 16 | planet/asteroid terrain tile |
| `C.CHUNK` | 32 tiles | terrain chunk = 512 px |
| planet radius | 9,000–18,000 px | flat disc |
| moon radius | 2,500–5,000 px | flat disc |
| star radius | ~2,500 px | centre of the system |
| orbits | 40,000–220,000 px from the star | |
| system radius | <= 250,000 px | float32 precision is fine here |

Conventions: ship-local **+X is forward**; rotation 0 faces +X; positive rotation is clockwise on screen.
Grid cell `(cx, cy)` centre in local px is `((cx + 0.5) * 32, (cy + 0.5) * 32)`. The camera never rotates.

**Flight over a planet.** Inside a planet's disc (plus an atmosphere ring of `atmo_height` px) a vessel
is "in atmosphere": it flies *above* the terrain (no collision with ground tiles), the terrain streams
in around the camera, weather and day/night apply, and the camera zoom ramps from the space zoom to the
surface zoom as the vessel crosses the ring inward. Landing (default `L`) needs a clear footprint and
puts the vessel at rest on the ground; take-off lifts it back to flight. Projectiles in atmosphere
collide with solid terrain tiles and ground structures. Space has no up/down.

**Asteroids** are solid, destructible bodies in the plane: vessels collide with them (collision damage)
and weapons/drills remove tiles.

**Zoom by context**: deep space ~0.3, near/over a planet ~0.8, on foot ~2.6 (clamped by vessel size).

**Simulation bubble**: the system holds abstract *agents* (traders, patrols, pirate gangs) that move
between points of interest at the macro level. An agent becomes a real `Vessel` only when it is within
~8,000 px of the player and is despawned (state kept on the agent) when it leaves.

The galaxy is an abstract node map (see §10); warp moves the player between systems.

---

## 3. Shared contracts (read this before writing any module)

### 3.1 `ShipDesign` (`src/ship/ship_design.gd`) — one model for the builder, runtime, saves, enemies

```gdscript
class_name ShipDesign extends RefCounted
const BLUEPRINT_PREFIX := "QL1:"
var name: String
var kind: String                 # "ship" | "drone" | "mothership" | "station"
var parts: Dictionary            # uid:int -> {def:String, cell:Vector2i, rot:int, key:String,
                                 #   toggle:bool, channel:String, mods:Array[{id:String,n:int}],
                                 #   paint:int, custom:Dictionary}
var next_uid: int
var paint: int                   # hull colour index
var meta: Dictionary

func add_part(def_id: String, cell: Vector2i, rot: int = 0) -> int      # uid, or -1 if it does not fit
func remove_part(uid: int) -> bool
func move_part(uid: int, cell: Vector2i, rot: int) -> bool
func part_at(cell: Vector2i) -> int                                     # uid or 0
func part_cells(uid: int) -> Array[Vector2i]
func footprint(def_id: String, cell: Vector2i, rot: int) -> Array[Vector2i]
func get_part(uid: int) -> Dictionary
func bounds() -> Rect2i
func part_count() -> int
func core_uids() -> Array[int]                                         # cockpits / drone cores / station cores
func connected_groups() -> Array                                       # Array of Array[int] uids
func validate() -> Dictionary          # {ok:bool, errors:Array[String], warnings:Array[String]}
func compute_stats() -> Dictionary     # see §3.2
func clone() -> ShipDesign
func to_dict() -> Dictionary
static func from_dict(d: Dictionary) -> ShipDesign
func to_blueprint() -> String          # "QL1:" + base64(deflate(JSON)) + checksum
static func from_blueprint(s: String) -> ShipDesign   # null on any error (never throws)
```

Designs are mutable; a `Vessel` owns its own copy and mutates it when parts break off. A blueprint
never stores hit points. Rotation `rot` is 0..3 (x 90 degrees clockwise); a part's facing at rot 0 is
+X. `key` is the binding slot name (`"part_1"`..`"part_12"`, or `""`); `channel` is the logic channel
that gates the part (`""` = always on); `mods` is the ordered weapon-mod stack.

### 3.2 Stats dictionary returned by `compute_stats()`

`mass`, `com` (Vector2, local px), `inertia`, `thrust_fwd/back/left/right`, `torque` (reaction wheel),
`power_gen`, `power_draw` (all consumers running), `battery`, `fuel_cap`, `heat_cap`, `heat_diss`,
`shield_cap`, `shield_regen`, `cargo_cap`, `sensor_range`, `hp_total`, `part_count`, `cost`
(resource id -> qty), `weapons` (Array of uids), `dps` (estimate), plus derived `accel_fwd`,
`turn_accel`. Missing/zero values are always present (never null).

### 3.3 `Vessel` (`src/ship/vessel.gd`) — runtime instance

```gdscript
class_name Vessel extends RigidBody2D
var design: ShipDesign
var hp: Dictionary                 # uid -> current hp
var team: int                      # C.TEAM_*
var kind: String                   # design.kind
var control: Dictionary            # {thrust:Vector2 (local, x fwd / y right), turn:float,
                                   #  fire:Dictionary(slot->bool), boost:bool, brake:bool}
var pilot: Node                    # Character in the seat, or null
var is_derelict: bool
var shield: float; var energy: float; var heat: float; var fuel: float
var power_ratio: float             # 0..1, how well demand is met
var docked_to: Vessel              # rigid dock link (see §7)
var stats: Dictionary              # cached compute_stats()
var brain: Node                    # AI controller (optional)

func setup(design: ShipDesign, opts: Dictionary = {}) -> void   # opts: team, hp, pos, rot, derelict
func rebuild() -> void             # after the design changed: shapes, mass, stats, draw, interior
func part_world_pos(uid: int) -> Vector2
func part_at_world(p: Vector2) -> int                           # uid or 0
func damage_part(uid: int, amount: float, dmg_type: String, hit_pos: Vector2,
                 impulse: Vector2 = Vector2.ZERO, source: Node = null) -> Dictionary
func destroy_part(uid: int, cause: String = "") -> void         # removes it, drops salvage, splits the ship
func set_disabled(uid: int, seconds: float) -> void            # EMP
func apply_burn(uid: int, dps: float, seconds: float) -> void   # fire
func repair_part(uid: int, amount: float) -> void
func living_parts() -> Array[int]
func can_dock(target: Vessel) -> Dictionary                     # {ok, cell, side, reason}
signal part_destroyed(vessel, uid, pos)
signal vessel_split(vessel, fragment)
signal vessel_destroyed(vessel)
```

Physics: layer `C.L_VESSEL`, mask vessels + asteroids/statics. Collision shapes are the occupied cells
merged into as few rectangles as possible (greedy meshing), so a 5,000-part ship is still a handful of
shapes. Mass, centre of mass and inertia come from the parts. Thrusters apply force **at their own
position**, so off-centre thrust spins the ship; the reaction wheel (cockpit/gyro) and RCS counter it
only up to their capacity. That is what makes placement matter.

Power, heat and ammo are real limits: `power_ratio` scales thrusters, fire rate and shield regen; heat
above `heat_cap` cooks parts; ammo comes out of the vessel's cargo.

### 3.4 Damage and splitting (one system for everything)

`damage_part` is the single entry point for weapons, collisions, fire, explosions, interior fights and
sabotage. Order: invulnerability check -> shield absorbs (except EMP) -> armor of the part reduces ->
hp. A destroyed part is removed from the design; then connectivity is recomputed. Every group of
parts no longer connected to a core becomes its own `Vessel` fragment with the same hp, inheriting
velocity plus a small separating impulse. A fragment with a drone core keeps fighting for its team; any
other fragment is a derelict wreck that can be salvaged, boarded or claimed. The group that keeps the
pilot's core keeps the vessel's identity, pilot, cargo and control. A vessel without a core is
`is_derelict` (dead in space, crew may still be alive inside).

Damage types: `kinetic`, `energy`, `explosive`, `emp`, `thermal`, `melee`, `collision`, `vacuum`,
`radiation`, `acid`, `fall`.

### 3.5 `TileWorld` (`src/world/tile_world.gd`) — every walkable/blocking tile space

```gdscript
class_name TileWorld extends RefCounted
var tile_size: int                 # 8 interiors, 16 terrain
var chunk_tiles: int
func get_tile(x: int, y: int) -> int                 # tile id, 0 = empty
func set_tile(x: int, y: int, id: int) -> void       # marks the chunk dirty
func is_solid(x: int, y: int) -> bool
func tile_flags(x: int, y: int) -> int
func raycast(from: Vector2, to: Vector2) -> Dictionary   # {hit, pos, normal, tile:Vector2i, id}
func resolve_circle(pos: Vector2, radius: float) -> Vector2   # returns pushed-out position
func line_of_sight(a: Vector2, b: Vector2) -> bool
func dirty_chunks() -> Array[Vector2i]
```
Used for planet terrain, moons, asteroids (world coords) and vessel interiors (vessel-local coords).
Tile ids and flags come from `data/tiles.json`.

### 3.6 `Ev` events (names used across modules)

`toast` {text, kind}, `vessel_destroyed` {vessel}, `part_destroyed` {vessel, uid, pos},
`player_mode` {mode}, `discovery` {kind, id}, `credits` {delta}, `warp` {from, to}, `save_request`
{reason}, `base_changed`, `fleet_changed`, `mission_updated`, `story` {step}.
Add new names freely; nobody edits the bus.

### 3.7 Save system (`Save` autoload)

Every persistent system registers a provider object with `save_data() -> Dictionary` and
`load_data(d: Dictionary) -> void` (plus optional `save_version() -> int`). `Save.save_game(slot)`,
`Save.load_game(slot)`, `Save.autosave(reason)`; files are versioned JSON in `user://saves/` written
atomically (temp file + rename) with a checksum and a `.bak` of the previous save. Loading validates
every field and falls back to defaults for missing ones. JSON round-trips every number as a float,
so `load_data` wraps numbers in `int()` / `float()`. Transient action state (mid-docking,
mid-warp, a fight in progress) is never saved: a save taken mid-action restores the player at the last
safe checkpoint (in space beside the thing they were docked to, landed on the same spot, etc.).
Saves happen on docking, landing, warping, entering/leaving the builder, on quit, and on request.

---

## 4. Game modes and flow

`Game.mode`: `NORMAL` or `CREATIVE` (all parts free, no damage taken, infinite fuel/ammo, no death).
`Game.player_mode`: `PILOT`, `ON_FOOT`, `DRONE`, `BUILDER`, `TERMINAL`, `GALAXY_MAP`, `TACTICAL`,
`MENU`. The `Player` state machine (`src/player/player.gd`) owns transitions; other modules ask
`Game.player` rather than toggling things themselves.

Death (Normal): lose the ship that was destroyed and everything in its cargo; keep blueprints,
discoveries, languages, story progress, reputation, credits and stored ships. Respawn at the last
station or base visited with a free loaner pod if you own no other ship.

---

## 5. Data files (`data/*.json`)

Core tables (lead-owned, already written): `parts.json`, `weapons.json`, `mods.json`,
`resources.json`, `tiles.json`. Later tables are written by the milestone that owns them:
`recipes.json`, `gear.json`, `upgrades.json`, `base_parts.json`, `biomes.json`, `flora.json`,
`creatures.json`, `weather.json`, `species.json`, `story.json`, `factions.json`, `missions.json`,
`names.json`, `logic.json`.

`DB` loads every `data/*.json` at start into `DB.tables[basename]`. Helper lookups (`DB.part(id)`,
`DB.weapon(id)`, `DB.mod(id)`, `DB.res(id)`, `DB.tile(id)`, ...) return an empty Dictionary for
unknown ids and log a warning once.

**Part** (`parts.json`, key = part id): `name`, `cat` (structure | propulsion | power | defense |
control | cargo | weapons | utility | crew | logic | station), `size` [w,h], `mass`, `hp`, `armor`
(0..1 reduction), `cost` {resource: qty}, `tier` 1..3, `interior` (room type), optional `power`
(negative = draw), `heat`, `heat_cap`, `heat_diss`, `thrust`, `torque`, `omni` (RCS), `fuel_cap`,
`energy_cap`, `shield`, `shield_regen`, `cargo`, `sensor`, `weapon` (id in weapons.json), `tractor`,
`drill`, `repair`, `crew`, `hangar`, `drones`, `factory`, `dock` (clamp), `airlock`, `logic`
(sensor | timer | gate), `service` (station service id), `desc`, `art` {shape, color, emissive}.
A part's facing at rot 0 is +X: thrusters push along it, weapons fire along it, clamps and airlocks
open on that side.

**Weapon core** (`weapons.json`): `name`, `dmg`, `type` (damage type), `rate` (shots/s), `speed`,
`life` (s), `spread` (deg), `pellets`, `ammo` (resource id or null), `ammo_per_shot`,
`energy_per_shot`, `heat_per_shot`, `size`, `color`, `sfx`, `recoil`, `splash`, `homing`, `pierce`,
`desc`, `tier`.

**Weapon mod** (`mods.json`): `name`, `desc`, `max` (stacks), `effect` (effect type, §6), `params`
(per stack), `cost`, optional `dmg_mult`, `heat_mult`, `energy_mult`, `tier`.

**Resource** (`resources.json`): `name`, `cat` (raw | refined | component | ammo | consumable |
artifact), `value` (base credits), `color`, `desc`, optional `fuel`, `energy`.

**Tile** (`tiles.json`, array; `id` is the byte index, 0 = empty): `key`, `name`, `flags` (solid,
liquid, floor, hazard, glass, door, breach...), `dmg`, `dmg_type`, `hard` (hits to mine), `drop`
{resource: chance}, `color`, `map` (colour on the orbital map), `sound`.

---

## 6. Weapons and composable mods

Every weapon fires **projectiles** through one system (`src/combat/projectiles.gd`), very fast bolts
included, so all mods work on all weapons. A shot is a plain Dictionary spec
(`dmg, type, speed, life, size, color, effects:[...]`) plus the shooter and team.

Mods are **effect objects** (`src/combat/proj_effect.gd`) with optional hooks; a weapon's mod stack is
turned into an ordered list of effects, and the projectile calls every hook of every effect in order.
Effects only share the projectile's own state, so any combination works. Limits (max projectiles per
shot, lifetime, global cap) keep absurd stacks bounded instead of crashing.

```gdscript
class_name ProjEffect extends RefCounted
var type: String; var stacks: int; var params: Dictionary
func on_fire(p) -> void: pass          # p.spawn_child(dir, spec) for split
func on_step(p, delta) -> void: pass   # homing, gravity bending, fuse timers
func on_hit(p, hit) -> bool: return false   # true = projectile survives (pierce / bounce)
func on_end(p, hit) -> void: pass      # explosion, gravity well, EMP burst on expiry
```

Effects: `split` (fan of extra projectiles on fire), `homing`, `bounce`, `pierce`, `explosive`, `emp`,
`fire`, `chain` (lightning arcs to nearby targets), `gravity` (well that drags projectiles, debris and
bodies), `cryo`, `corrosive`, `proximity`, `nanite` (repairs what it hits), `overcharge`, `siphon`.
`on_hit` receives `{vessel, uid, pos, normal, character, tile}`; pierce passes through, bounce
reflects about the normal, both decrement their own counters, so "pierce 2 then bounce 2" works.

Projectiles are simulated in flat arrays (no node per bullet), drawn with one `_draw()` pass
(interpolated), and tested against vessels by transforming into vessel-local space and looking up the
part cell under the bullet (stepping along the path so fast shots cannot tunnel), against terrain
through `TileWorld`, and against on-foot characters and pickups as circles.

---

## 7. Interiors, docking and boarding

A vessel's **interior is generated from its parts**: each part cell is 4x4 interior tiles (8 px). The
outer ring of a cell is wall where the neighbour cell is empty (space) or belongs to a different room
type; two tiles of the ring become a **door** (auto, lockable, hackable) on each shared edge between
different room types; cells of the same room type are open to each other. A part's `interior` field is
its room type (corridor, cockpit, engine, reactor, cargo, quarters, medbay, hangar, dronebay, factory,
lab, brig, airlock, station rooms...). So a ship's rooms, doors and cover literally are its modules.
Interiors are built lazily, cached, and rebuilt when the design changes. Interiors of crewed ships,
stations, wrecks and the mothership are walkable; drones have none.

**Docking**: a docking clamp on your ship latched onto a cell edge of the target creates a rigid link
(`docked_to`); both vessels get a door at the shared edge and the player walks through. Enemy pilots
keep trying to fly while you are aboard. Leaving the cockpit (`F`) puts the player on foot inside
their own ship.

**On foot** (`Character`, `src/onfoot/character.gd`): custom circle-vs-`TileWorld` movement, attached
to a vessel's local frame when inside one (so you move with a flying ship), against the planet
terrain when outside. Environment is per room: pressurised, vacuum (breach), fire, smoke, toxic.

**Systems**: guns, melee (silent takedowns), gadgets (EMP/frag/smoke grenades, breaching charge),
stealth (view cones, light, noise, detection meter, bodies), doors (lock/hack/breach), hacking
(doors, turrets, terminals, helm), **hull breaches** that vent rooms (suit oxygen drains in vacuum),
and **pause-and-aim**: time stops, you aim shots or queue moves with a preview, then time resumes.

**Inside <-> outside**: damaging a part from inside damages the same part seen from outside (it breaks
off, taking its room with it); outside hits breach rooms and kill what is inside. A destroyed room
kills or ejects its occupants.

**Crew**: enemy crew patrol, investigate noise, fight, search; your hired crew repair, man turrets and
defend against boarders. Claim a ship from its helm once no living hostile crew remains.

---

## 8. Builder (the most important system)

Free-form grid editor for ships, drones and motherships, opened at station shipyards, the
mothership's hangar/factory, or anywhere in Creative. Requirements:

- Place / remove / rotate / move / pick parts; drag-painting; mirror symmetry; paint colours; undo/redo.
- Palette by category with search, cost and stat readouts, tier locks.
- Live stats: mass, acceleration, turn, thrust balance per direction, power balance, heat, shield,
  cargo, fuel, cost, part count; markers for centre of mass, thrust vectors and warnings.
- Validation with clickable errors (no core, disconnected parts, not enough power, ...).
- **Bind any part to any key**: binding slots `part_1..part_12`, hold or toggle; the slots themselves
  are rebindable in Settings.
- **Logic**: named channels; sensors (enemy in range, hull %, shield %, heat %, cargo %, fuel %, timer,
  distance), AND/OR/XOR/NOT gates, and any part can be gated by a channel (e.g. "fire only when an
  enemy is in range", "thrusters off when overheated"). Drones use the same logic for automation.
- **Weapon mod stacks**: per weapon part, ordered list of mods with stack counts.
- Blueprints: save/load locally, export/import a shareable string, built-in example blueprints.
- Must stay responsive with thousands of parts (redraw only on change, debounce stats).
- Editing a real ship charges resources/credits for added parts and refunds removed ones.

---

## 9. Galaxy, systems, planets

Seeded with a 64-bit galaxy seed. ~500 systems on a spiral disc; each has a name, star type, 0–6
planets, moons, asteroid fields, 1–3 stations, wrecks, anomalies, faction owner, danger and economy.
Everything is derived deterministically from `(galaxy_seed, ids)` — no stored world data.

- **Galaxy map**: node map with warp range rings; warp needs a warp drive of sufficient range and
  warp fuel; unknown systems can be visited blind.
- **In-system**: star, planets (disc + orbital map texture), moons, asteroid fields, stations
  (walkable vessels with services), wrecks (derelicts to board/salvage), anomalies (precursor sites,
  weird physics pockets, the story locations).
- **Planets**: disc terrain generated in 512 px chunks from biome noise (temperature/moisture/oddness +
  distance from centre); 10+ biomes with distinct palettes, ground/wall/liquid tiles, weather, hazards,
  resources, flora and creatures; day/night; orbital map texture; smooth LOD from orbit to ground;
  points of interest: ruins, alien sites, wrecks, resource deposits, drone nests, enemy bases.
- **Discovery**: scan (`R`) planets, flora, creatures, minerals, ruins, anomalies, wrecks, ships;
  first scans pay credits; everything goes into the logbook with a generated description; the player
  can rename discoveries. Ruins hold inscriptions and relics; alien species have languages learned
  word by word; a main mystery (the **Loom** and the **Quiet**) is followed through leads, and free
  play continues after the ending.

---

## 10. Survival, crafting, bases

Light survival: health, suit oxygen (drains in vacuum/toxic air, refills in pressurised rooms), one
hazard-protection meter per hazard type that drains in the hazard and recharges in safety. No hunger.

Harvest flora and creatures, mine ore veins and asteroids (ship drills and mining lasers, on-foot
mining tool), collect drops; refine raw resources; craft parts, ammo, gear, consumables and upgrades.
Inventory is one shared resource pool plus per-vessel cargo.

**Bases** on planets: outpost core, power (solar, wind, reactor, battery), storage, refiner,
fabricator, automated miner, landing pad (repair/refuel/respawn), defenses (turrets, walls, shields),
lights, drone pad. Bases have their own power pool and inventories and persist per planet.

---

## 11. Fleet, drones, mothership

The mothership is a big walkable, pilotable vessel with hangars (store ships/drones), drone bays
(launch and control drones) and a drone factory (build drones from blueprints for resources). Drones
are vessels with a drone core: pilot them directly, give orders (move, attack, guard, mine, salvage,
return) on the tactical map or with hotkeys, or let their logic and sensors automate them. Own
multiple ships, keep captured ones, hire crew (repair, gunnery, boarding defence). Enemy factions
field fleets with the same tools and can board you.

**Tactical map** (`T`): paused overview of the local system with unit selection and right-click
orders.

---

## 12. Economy, factions, missions

Factions with reputation (trade prices, station access, hostility, mission offers): Meridian Compact
(human traders), Rust Choir (pirates), the Vael and the Korrun (alien species), machine swarms, and
the vanished Lanternkeepers. Stations have markets with prices that vary by economy and stock; loot
from wrecks, containers and destroyed ships; credits; bounty boards and missions (deliver, hunt,
mine, survey, salvage, escort); scrapping derelicts for parts and resources.

---

## 13. Graphics, lighting, audio, settings

- Procedural art baked by `tools/` scripts into atlases (albedo + normal + emissive): ship parts,
  interior tiles, terrain tiles, flora, creatures, characters, icons, FX. Planet-specific variants
  are generated at runtime and cached.
- Normal-mapped sprites lit by 2D lights; dynamic shadows from vessels, terrain and structures;
  parallax star/nebula/cloud layers; glow (HDR 2D); particles; debris; screen shake; bloom on
  projectiles, engines, explosions.
- **2D global illumination with radiance cascades** (`src/gfx/`): screen-space light transport that
  bounces light off walls and floors with colour bleed, computed in cascades in shaders on
  SubViewports and composited as a multiply lightmap. It must be switchable and cheap to turn off.
- Audio is synthesised in code and baked to WAV: weapons, explosions, impacts, thrusters, UI,
  footsteps, ambience, creature calls, and adaptive music layers.
- Settings: Low/Medium/High/Ultra presets plus individual toggles (GI, shadows, glow, particles,
  debris, resolution scale), window mode, vsync, FPS cap, key rebinding, audio sliders (master, music,
  sfx), gameplay options. Low must reach 60 FPS on a weak GPU (no GI, no shadows, low particle
  budget, resolution scale 0.75).

---

## 14. Controls (defaults; all rebindable)

| Action | Key | | Action | Key |
|---|---|---|---|---|
| thrust_fwd / move_up | W | | interact (dock, board, sit, use) | F |
| thrust_back / move_down | S | | land / take off | L |
| turn_left / move_left | A | | cruise drive | X |
| turn_right / move_right | D | | scan | R |
| strafe_left | Q | | target next | Tab |
| strafe_right | E | | part bindings | 1..0, -, = |
| boost / sprint | Shift | | galaxy map | M |
| brake (flight assist) | Space | | tactical map | T |
| sneak | Ctrl | | inventory | I |
| fire | LMB | | logbook | J |
| aim / gadget | RMB | | builder | B |
| melee | V | | pause-and-aim (on foot) | Space |
| reload | R | | pause menu | Esc |

---

## 15. Milestones and acceptance

1. **Flight and builder** — fly a ship in an arena; builder edits it; handling reflects the build;
   blueprints save/load/share; power/heat/fuel basics.
2. **Combat, weapon mods, part damage** — projectiles, all mods, shields, parts break off and ships
   split, salvage, enemy ships, FX.
3. **Docking and boarding** — interiors, on-foot play, docking, crew AI, stealth, hacking, breaches,
   pause-and-aim, inside/outside damage.
4. **Procedural galaxy and planets** — galaxy map and warp, systems, planet terrain and biomes,
   transition, scanning, naming, logbook.
5. **Mining, crafting, bases** — inventory, harvesting, refining, crafting, gear, suit, base building,
   Creative mode.
6. **Drones, mothership, fleet commands** — mothership services, drones, orders, tactical map, crew,
   enemy fleets and boarding.
7. **Economy, factions, missions, discoveries, story** — markets, reputation, missions, scrapping,
   languages, ruins, the mystery, complete save/load.
8. **Lighting, settings, menus, audio, polish** — radiance cascades, shadows, settings, main menu,
   audio, README.

Rule: a milestone is done only when the game runs, the headless suite passes, a windowed screenshot
has been inspected, and the breaker pass has no open crash or save-corrupting bugs.

---

## 16. Testing strategy

`tests/run.tscn` runs suites in `tests/suites/*.gd` headless with `--fixed-fps 60`. A suite is a
script with `func run(t)`; `t` offers `t.ok(cond, msg)`, `t.eq(a, b, msg)`, `t.step(frames)`,
`t.spawn_ship(blueprint_or_design, pos, team)`, `t.press(action)`, `t.release(action)`. Suites must
not depend on a window. Input replays (`tests/replays/*.json`: frame-indexed action presses) drive the
real input path through `Input.action_press/release`.

**Breaker passes** (testers write and run headless scripts and replays, report bugs, never edit game
code; each writes `tests/reports/<area>.md`):
1. Builder abuse — absurd ships, thousands of parts, weird mod combos, broken blueprints.
2. Physics and combat — high-speed collisions, parts splitting, clipping.
3. Boarding and transitions — docking while exploding, dying while landing or warping, stuck AI.
4. Generation — many seeds, unreachable resources, broken terrain, soft locks.
5. Economy and saves — duplication, negative values, save/load mid-action.
6. Performance — stress scenes, every preset, leaks.

Bugs go into `BUGS.md` with severity (crash / save-corrupt / major / minor / cosmetic), repro steps
and owner; each fix gets a regression test in `tests/suites/` and a tester confirms it.
