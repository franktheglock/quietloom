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
