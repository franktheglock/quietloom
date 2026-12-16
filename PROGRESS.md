# Progress

Status of each milestone. "Done" means: the game runs, the headless suite passes, a windowed
screenshot was inspected, and the breaker pass has no open crash or save-corrupting bugs.

| Milestone | Status | Notes |
|---|---|---|
| 0. Foundation | Done | Godot 4.8 project, core singletons, core data tables, headless test runner, screenshot tool, DESIGN.md, DECISIONS.md. |
| 1. Flight and builder | Done | Flight, builder, ship core, art, audio. Physics breaker: 13 findings fixed or accepted (BUGS.md). Builder-abuse breaker (15 findings: 2 crash, 1 save-corrupt, 12 minor): all fixed, all 10 breaker suites green. |
| 2. Combat, weapon mods, part damage | Feature-complete | FX, combat core, enemy AI, HUD targeting all merged. Breaker passes (physics/combat) still to run. |
| 3. Docking and boarding | In progress | Interiors, character, art merged. On-foot play and crew AI workers running. |
| 4. Procedural galaxy and planets | In progress | Terrain/planet worker launched; galaxy/warp and discovery to follow Milestone 3. |
| 5. Mining, crafting, bases | Not started | |
| 6. Drones, mothership, fleet commands | Not started | |
| 7. Economy, factions, missions, discoveries, story | Not started | |
| 8. Lighting, settings, menus, audio, polish | Not started | |

## Lead integration queue (wiring to do in `src/main.gd` / merged files)

- [ ] Player fire groups in `Player._write_pilot_controls`: LMB (`fire` action) triggers slot `part_1` (primary group); the `part_1..part_12` actions trigger their own slot directly (`control.fire["part_N"] = true`). Do after the on-foot worker's `player.gd` merges. Starter ship carries a pulse laser bound to `part_1` at (5,0).
- [ ] Create `CrewSpawner` in `main.gd` (`Game.crew`) when `src/onfoot/crew_spawner.gd` merges.
- [ ] HUD binding bar: show the bound part's sprite/icon per slot (currently key label + dot).
- [ ] Explosion flashes are overexposed white in big fights (fx tuning: lower peak energy / size).
- [ ] Starter ship has no sensor part (targeting range falls back to the 600 px minimum).

## Log

- **Foundation.** Godot 4.8 stable (portable) chosen and verified: Compatibility renderer supports HDR 2D glow, normal-mapped 2D lights and 2D shadows (checked by screenshot). Wrote DESIGN.md, DECISIONS.md, core autoloads (Ev, DB, Game, Settings, Keys, Art, Sfx, Save), core data (parts, weapons, mods, resources, tiles), `tests/run.tscn` headless runner, `tests/shot.tscn` screenshot tool, `tools/godot.cmd`, `tools/test.ps1`. Core suite: 1050 checks, 0 failed.
- **Audio (merged).** 63 synthesised sound effects and 4 layered music loops baked to WAV by `tools/bake_audio.gd`; full `Sfx` autoload (voice pool, positional audio, loops, adaptive music). Suite: 1151 checks.
- **2D global illumination (merged).** Radiance cascades in `src/gfx/gi.gd`: jump-flood distance field, 4 to 6 cascade levels traced coarse-to-fine, multiply overlay over the world. Verified by screenshot (colour bleed, walls block light, no ghosting) and measured at +0.34 to +0.76 ms per frame at 1600x900. Suite: 68 checks. Not yet wired into the game world (Milestone 8).
- **Ship core (merged).** `ShipDesign` (stats, validation, blueprints, example designs) and `Vessel` (flight, power, heat, damage, splitting, docking link, hull drawing). Suites: 370 + 275 checks. A 5,000-part ship sets up in about 75 ms.
- **Procedural art (merged).** Every part baked in 4 rotations with normal and emissive maps, plus FX, backgrounds, light cookies and 102 icons; original app icon. Suite: 2,236 checks.
- **Flight (merged).** Real main scene: arena with parallax backdrop and asteroids, CameraRig (follow, zoom, trauma shake), Player state machine (pilot controls, B opens the builder, Esc pause), custom-drawn HUD (hull, shield, power, heat, fuel, speed, binding bar, toasts, aim cursor), ScreenManager (pausing screens), pause menu. Suite: 239 checks.
- **Builder (merged, complete).** Builder screen on the real part art: palette, pan/zoom canvas, ghost preview, mirror mode, paint, inspector (binding slots, logic config, ordered weapon-mod stack), live stats, validation, blueprint save/load/export/import, undo/redo. 584 checks. A 5,000-part design opens in about 0.4 s. Screenshots inspected.
- **Physics breaker (merged, triaged).** 9 headless breaker suites under `tests/breaker/physics/`. Report `tests/reports/physics.md`, triage in `BUGS.md`. Fixed: mutual-dock stack-overflow crash, dock pose disagreement, clamp loss not releasing target, inactive clamp docking, 0-hp parts across overheat splits, reactor chain, `draw_power(NaN)`, malformed channel strings, 2000-thruster performance (43.7 -> 6.1 ms/tick). CCD switched to swept-ray mode. Regression suite `test_regressions_physics.gd` (27 checks). Accepted limits: transient collision overlap, one-tick follower pose inside the physics flush, engine contact-order determinism.
- **Builder-abuse breaker (merged, triaged, all fixed).** 10 breaker suites under `tests/breaker/builder/` (absurd ships, stats recompute, serialisation round-trips, blueprint fuzzing, hostile dicts, hostile deep nesting, model soak, file storage, headless screen, perf). 15 findings: 2 crash, 1 save-corrupt, 12 minor. Fixes: linear-time `import_string`; unique hashed blueprint file names (no stem collisions); iterative `_sanitize_json` (2000-deep nesting preserved, cyclic custom cut `<cycle>`, no stack overflow); native SHA-256 checksum prefix and native base64 decode; 1 MiB payload limit with `to_blueprint()` refusing over-limit exports; early `{` check before JSON parse; NaN/INF and big-int canonicalisation (`Save.check` rejects non-finite floats); channel sanitising, paint clamping, cell wrap protection on load; undo/redo restores `next_uid`, `can_undo` honest inside groups, mirrored no-op moves record no step; robust `as_bool` coercion; silent JSON parsing for corrupt blueprint files. Four breaker repro scripts were updated where they asserted the old behaviour as a precondition. All 10 suites pass. **Milestone 1 closed.**
- **Effects layer (merged and wired).** Pooled particles (`src/fx`), explosions with flash/ring/sparks/debris, lightning, screen shake, pooled flash lights, HDR glow environment. 220 checks; 3,000 particles cost about 0.38 ms per frame of script time. Wired into `main.gd` as `Game.fx`.
- **Enemy AI (merged and wired).** `AIBrain`, `ShipGenerator` (6 roles + wrecks), `AIDirector` (waves, traders), `Targeting`, HUD target panel/bracket/radar. Wired into the arena as `Game.director` (ambient spawning off in headless and `--arena=empty`). Suites: 320 + 82 + 96 checks.
- **Combat core (merged and wired).** `Projectiles` (flat-array sim, interpolated additive draw, wells, hit providers), `ProjEffect` + 15 composable mod effects, `WeaponController` (ammo, power, heat, recoil, toggles, channel gating), `Salvage` pickups, `CombatManager` (creates `Game.projectiles`, attaches controllers on `vessel_spawned`). Suites: 65 + 1241 + 75 + 61 checks; `test_ai` 82 with real weapons. Lead combat check in the real main scene: pirate wave via the director, explosions and shield ripples rendered, HUD radar/target panel live (`tests/scenarios/lead_combat_demo.gd`). Starter ship armed with a pulse laser at (5,0) bound to `part_1`.
- **Character body (merged).** `src/onfoot/character.gd` + `onfoot_data.gd`: movement on the interior grid, riding along with a moving ship, crossing dock doors between docked vessels, hazards, hitscan weapons with melee; 253 checks against the real interior.
- **Interior/character art (merged).** 48 interior tiles (floors, walls, machines, doors both orientations, props) with normal and emissive maps, 7 character kinds x 3 frames, 11 on-foot icons. Contact sheet inspected. Art suite: 3,275 checks.
- **Ship interiors (merged).** `ShipInterior` generated from a ship's parts (rooms, 4-tile doors, hatches, dock doors, props, machines), atmosphere/fire/smoke simulation, pathfinding, and the cut-away `InteriorView` chunk renderer. Suite: 550 checks. Cross-dock walking fixed: `ShipInterior.resolve_circle` accepts open doorway rects that make the out-of-bounds doorway band passable while docked.
- **Crew AI (merged and wired).** `Vision` (cones, light/sneak/smoke modifiers, exposure), `CrewBrain` (patrol, guard, investigate, combat, search, flee, down; hearing, bodies, alerts, detection events), `CrewSpawner` (crews every crewed vessel, pilots at the helm, civilians on stations, camera-bubble freezing), `InternalTurret` (room defence, EMP and hack reactions), `AIBrain` no-pilot/boarded reactions. Suite: 245 checks; 5-minute station soak with 12 crew clean. Wired as `Game.crew` in the world viewport.
- **Milestone 3 in progress.** On-foot play worker (boarding, gadgets, hacking, pause-and-aim, HUD) still running.
- **Milestone 4 terrain worker launched** (`briefs/terrain.md`): `TileWorld`, biome terrain streaming, planet surfaces, weather, flora, creatures, POIs.
