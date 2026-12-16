# Progress

Status of each milestone. "Done" means: the game runs, the headless suite passes, a windowed
screenshot was inspected, and the breaker pass has no open crash or save-corrupting bugs.

| Milestone | Status | Notes |
|---|---|---|
| 0. Foundation | Done | Godot 4.8 project, core singletons, core data tables, headless test runner, screenshot tool, DESIGN.md, DECISIONS.md. |
| 1. Flight and builder | In progress | |
| 2. Combat, weapon mods, part damage | Not started | |
| 3. Docking and boarding | Not started | |
| 4. Procedural galaxy and planets | Not started | |
| 5. Mining, crafting, bases | Not started | |
| 6. Drones, mothership, fleet commands | Not started | |
| 7. Economy, factions, missions, discoveries, story | Not started | |
| 8. Lighting, settings, menus, audio, polish | Not started | |

## Log

- **Foundation.** Godot 4.8 stable (portable) chosen and verified: Compatibility renderer supports HDR 2D glow, normal-mapped 2D lights and 2D shadows (checked by screenshot). Wrote DESIGN.md, DECISIONS.md, core autoloads (Ev, DB, Game, Settings, Keys, Art, Sfx, Save), core data (parts, weapons, mods, resources, tiles), `tests/run.tscn` headless runner, `tests/shot.tscn` screenshot tool, `tools/godot.cmd`, `tools/test.ps1`. Core suite: 1050 checks, 0 failed.
- **Audio (merged).** 63 synthesised sound effects and 4 layered music loops baked to WAV by `tools/bake_audio.gd`; full `Sfx` autoload (voice pool, positional audio, loops, adaptive music). Suite: 1151 checks.
- **2D global illumination (merged).** Radiance cascades in `src/gfx/gi.gd`: jump-flood distance field, 4 to 6 cascade levels traced coarse-to-fine, multiply overlay over the world. Verified by screenshot (colour bleed, walls block light, no ghosting) and measured at +0.34 to +0.76 ms per frame at 1600x900. Suite: 68 checks. Not yet wired into the game world (Milestone 8).
- **Ship core (merged).** `ShipDesign` (stats, validation, blueprints, example designs) and `Vessel` (flight, power, heat, damage, splitting, docking link, hull drawing). Suites: 370 + 275 checks. A 5,000-part ship sets up in about 75 ms.
- **Procedural art (merged).** Every part baked in 4 rotations with normal and emissive maps, plus FX, backgrounds, light cookies and 102 icons; original app icon. Suite: 2,236 checks.
- **Flight (merged).** Real main scene: arena with parallax backdrop and asteroids, CameraRig (follow, zoom, trauma shake), Player state machine (pilot controls, B opens the builder, Esc pause), custom-drawn HUD (hull, shield, power, heat, fuel, speed, binding bar, toasts, aim cursor), ScreenManager (pausing screens), pause menu. Suite: 239 checks. First real screenshot inspected: ship in the arena with baked art and HUD.
- **Builder (merged, complete).** Builder screen on the real part art: palette with search and category icons, pan/zoom canvas, ghost preview, mirror mode, paint, inspector (binding slots, logic config, ordered weapon-mod stack), live stats, validation, blueprint save/load/export/import, undo/redo (200 steps). 582 checks. A 5,000-part design opens in about 0.4 s. Screenshots of the starter ship and a 35-part gunship with a 3-mod weapon stack inspected: looks like a real shipyard.
- **Milestone 1 status: feature-complete.** Physics/flight breaker and builder-abuse breaker are running; milestone closes when their reports are triaged and no crash or save-corrupting bugs remain open.
- **Effects layer (merged and wired).** Pooled particles (`src/fx`), explosions with flash/ring/sparks/debris, lightning, screen shake, pooled flash lights, HDR glow environment. 220 checks; 3,000 particles cost about 0.38 ms per frame of script time. Wired into `main.gd` as `Game.fx`; first peak screenshot inspected.
- **Milestone 2 in progress.** Combat core (projectiles, weapon mods, salvage) and enemy AI workers are running from briefs written by the lead (`briefs/combat_core.md`, `briefs/enemy_ai.md`).
- **Milestone 4 briefs written** (terrain/planets, galaxy/systems/warp, discovery/logbook) — to launch after Milestone 3 merges.
