# Bugs

Open bugs found by the breaker passes and integration testing. Severity: **crash**, **save-corrupt**,
**major**, **minor**, **cosmetic**. Closed bugs move to the table at the bottom with the fix and the
regression test that covers them.

Reports live in `tests/reports/<area>.md`; repro scripts in `tests/breaker/<area>/`.

## Open — accepted / known limitations

No open crash or save-corrupting bugs. The items below were reported by a breaker, investigated, and
either fixed in a later pass or consciously accepted; they stay listed so nobody re-discovers them.

| ID | Sev | Area | Finding | Status / why it is accepted |
|---|---|---|---|---|
| Bphysics-02 | major | collisions | A 1x2 ship at 3000 px/s head-on into another 1x2 ship can still swap sides (relative closing speed 100 px/tick vs 32x64 px shapes); 1500 px/s and all armoured / drone-vs-wall cases no longer tunnel after swept-ray CCD was enabled. | Accepted edge case. Fix would need a custom continuous solver. |
| Bphysics-03 | major | collisions | Transient deep overlap on impact frames: up to ~9 px at 500 px/s and ~25 px at 1500 px/s; asteroid penetrations up to ~31 px at 2500 px/s. Contacts are still reported, damage applies, bodies separate over the next ticks, no energy gain. | Accepted. Engine discrete-solver artefact; solver settings (`solver_iterations`, `default_contact_bias`, `contact_max_allowed_penetration`) were tried in Godot 4.8 and made no difference. |
| Bphysics-04 | major | docking | Docked followers are rigid at the end of each physics step (relative error < 0.01 px), but a probe placed on `SceneTree.physics_frame` observes the follower one tick behind when the leader is rotating hard (3.2 px at 3 rad/s, 5.0 px at 300 px/s). | Accepted. The frozen follower's engine state sync runs after our callback and presents the previous tick's pose for one flush; script callbacks cannot run earlier. Not visible in play (both hulls render from node transforms that are synced in the same step). |
| Bphysics-09 | major | determinism | Two identical fresh worlds in the same process stay bit-identical in flight-only scenarios, but diverge by ~1e-5 px after the first rigid-body contact (and later in violent collisions). | Accepted engine limitation (contact solver ordering between fresh worlds). Not a gameplay bug; no random input is involved. |

## Closed

| ID | Sev | Fix | Regression test |
|---|---|---|---|
| Bphysics-01 | crash | `dock_to` refuses when the vessel is already a follower or when the target is in its own dock chain; `_sync_docked_targets` has a depth guard. | `tests/suites/test_regressions_physics.gd` `_test_b01_mutual_dock` + `breaker/physics/docking` |
| Bphysics-05 | major | `dock_transform` used the wrong facing sign; `dock_candidate` now measures the approach from the clamp cell, so every returned pose passes `can_dock`. | `_test_b05_candidate_pose_agrees` (80 random poses) + breaker's 300 poses |
| Bphysics-06 | major | `destroy_part` releases docked targets whose clamp was destroyed; `_physics_process` releases any follower whose clamp stopped working (destroyed, EMP, gated). | `_test_b06_clamp_loss_releases` + `breaker/physics/volatile` |
| Bphysics-07 | major | `dock_to` checks `_clamp_working` (alive, not EMP-disabled, channel on). | `_test_b07_inactive_clamp` |
| Bphysics-08 | major | Overheat / burn deaths that land in a fragment split this tick are resolved in the fragment (`_destroy_uid_anywhere`); no 0-hp part lingers. | `_test_b08_overheat_split` + `breaker/physics/volatile` |
| Bphysics-10 | minor | Reactor `volatile` raised to 90 (small) / 240 (large) so a fresh reactor block chain-detonates. | `_test_b10_reactor_chain` + `breaker/physics/volatile` |
| Bphysics-11 | minor | `draw_power` rejects non-finite amounts (returns 0, energy untouched). | `_test_b11_draw_power_nan` + `breaker/physics/systems` |
| Bphysics-12 | minor | `ShipDesign._copy_part` ignores non-string channel values instead of stringifying them. | `_test_b12_channel_types` + `breaker/physics/systems` |
| Bphysics-13 | minor | Thruster hot loop uses packed arrays and one net force + torque per tick; hull/glow draws use a cached display list and plumes read packed arrays; overheat tint refresh throttled to ~7 Hz. 2000-thruster ship: 43.7 -> 6.1 ms/tick. | `breaker/physics/performance` (scene C passes) |
| Bbuilder-01 | crash | `Blueprints.import_string` strips whitespace with native replaces and rejects oversized input by length first (linear time). | `breaker/builder/blueprint_fuzz` |
| Bbuilder-02 | save-corrupt | Blueprint files are named `stem__<10-hex sha256 of exact name>.json`, so colliding stems never share a file; `_find_path` never falls back to a file whose stored name differs. | `breaker/builder/blueprints_files` |
| Bbuilder-03 | minor | Undo/redo history entries record `prev_uid`/`next_uid`; `undo()`/`redo()` restore `next_uid` (including groups and whole-design replace). | `breaker/builder/model_soak` |
| Bbuilder-04 | minor | `can_undo()`/`can_redo()` are false while a group is open (matching `undo()`/`redo()`). | `breaker/builder/model_soak` |
| Bbuilder-05 | minor | `move()` drops no-op move actions before committing, so mirrored no-op moves add no history step. | `breaker/builder/model_soak` |
| Bbuilder-06 | minor | `from_dict` sanitises channel names through `_clean_channel` (valid 1..16 `[A-Za-z0-9_]` or empty). | `breaker/builder/dict_hostile`, `blueprint_fuzz` |
| Bbuilder-07 | minor | `_to_int` clamps to +-2147483000 and `_parse_cell` range-checks Vector2 before narrowing, so huge cells are dropped, never wrapped. | `breaker/builder/absurd_ships` |
| Bbuilder-08 | crash | `_sanitize_json` is now iterative (explicit stack) with ancestor-based cycle cutting (`<cycle>`): 2000-deep nesting is preserved with no stack use, cyclic custom/meta is cut safely. | `breaker/builder/hostile_deep` |
| Bbuilder-09 | minor | `from_blueprint` validates the full zlib header (method, window <= 32K, no FDICT, header checksum) before decompressing; remaining Godot zlib warnings on crafted corrupt streams are harmless log noise. | `breaker/builder/blueprint_fuzz` |
| Bbuilder-10 | minor | Payload limit raised to 1 MiB; `to_blueprint()` returns `""` instead of emitting a share string longer than `from_blueprint()` accepts. | `breaker/builder/blueprint_fuzz` (premise updated) |
| Bbuilder-11 | minor | Payloads whose first non-whitespace byte is not `{` are rejected before JSON parsing; JSON parsed with `JSON.new().parse()`. | `breaker/builder/blueprint_fuzz` |
| Bbuilder-12 | minor | `_sanitize_scalar` turns NaN/INF into `"nan"`/`"inf"`/`"-inf"` and ints beyond 2^53-1 into decimal strings; `Save.check` rejects non-finite floats. | `breaker/builder/serial_roundtrip`, `test_core` |
| Bbuilder-13 | minor | `from_dict` clamps design and part `paint` to 0..`ShipDesign.MAX_PAINT` (15). | `breaker/builder/dict_hostile` |
| Bbuilder-14 | minor | `BuilderModel.as_bool()` strict coercion for `allow_apply`/`live` args and economy callbacks (`available`, `can_afford`): only a real `true` is true. | `breaker/builder/screen_headless` |
| Bbuilder-15 | cosmetic | `_read_file` parses with `JSON.new().parse()` so corrupt blueprint files produce no engine error spam. | `breaker/builder/blueprints_files` |
| Bboarding-01 | major | The guided-dock ease stores the dock pose in the target's own frame and re-evaluates it every tick (`Boarding._to_rel`, refreshed in `_tick_dock`/`_complete_dock`), so rotating or drifting targets are met flush; the pair is kept collision-free during the ease so a spinning hull cannot smash the approaching clamp. | `breaker/boarding/docking_edges` |
| Bboarding-02 | major | `Vessel._physics_process` releases a follower when the follower's own docked hull cell no longer exists or its facing side is blocked (`_dock_follower_valid`), in addition to the clamp check. | `breaker/boarding/docking_edges` |
| Bboarding-03 | minor | Every link break (`Vessel._detach_from_leader`, leader freed, follower freed) emits `vessel_undocked`; `Boarding` listens and, for any vessel left unlinked, closes dock doors, clears `hatches_enabled` and `interior_visible`. | `breaker/boarding/docking_edges` |
| Bboarding-04 | major | `ShipInterior.rebuild()` calls `_reconcile_occupants()`: any body standing on a tile that is no longer walkable is moved to the nearest walkable tile centre of the rebuilt interior (or dies with the section when nothing walkable remains). | `breaker/boarding/docking_edges`, `onfoot_ships`, `crew_soak` |
| Bboarding-05 | major | `Player.enter_on_foot()` refuses a ship without a helm prop, `sit_at_helm()` requires a helm prop and the character standing within 26 px of its stand spot, the leave-cockpit prompt only appears when `can_leave_cockpit()`, and F does nothing in a helmless ship (no more ON_FOOT soft lock). | `breaker/boarding/onfoot_ships` |
| Bboarding-06 | major | `breach_room()` evacuates living occupants from a door's tiles into the breached room before closing/locking it (`_evacuate_door`), and leaves the door open if that is impossible. | `breaker/boarding/crew_soak`, `breach_fire` |
| Bboarding-07 | minor | `Door.breach_locked` marks only doors the breach itself locked; `seal_breach()` unlocks just those, so doors locked before the breach stay locked. | `breaker/boarding/breach_fire` |
