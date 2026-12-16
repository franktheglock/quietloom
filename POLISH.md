# Polish notes (lead)

Things noticed while reviewing screenshots and play tests. Not bugs (those live in BUGS.md).
Milestone 8 status is tracked inline below (Done / Left with reason).

- **Flight camera zoom for the small starter ship** (was 0.75, tiny on 1600x900) — **Done**:
  `CameraRig.PILOT_ZOOM_SMALL` is now `1.00` (starter ship reads clearly at ~190x90 px on 1600x900).
  `test_flight` zoom checks use the constants and stay green; the atmosphere zoom goal (1.15–1.27)
  still sits above the deep-space goal so `test_landing` passes.
- **Arena nebula layer blur** (1024 texture stretched over the screen reads blurry) — **Left**:
  `src/world/arena_background.gd` / `arena_parallax.gd` are outside the Milestone 8 worker's file
  ownership and untouched. Quick fix for the lead: lower the nebula layer alpha (`0.36 -> ~0.22`)
  and/or draw a second finer detail layer (e.g. a 2x-scaled pass of the same cloud at 0.12–0.18
  alpha with a different offset), or bake a 2048 px seamless cloud. Screenshot `polish_binding_bar.png`
  shows the current large soft blobs.
- **Ship paint** — Done earlier: starter ship uses paint 0 (player white-teal); verified in
  `polish_binding_bar.png`.
- **HUD binding bar bound slots** — **Done**: bound slots now draw the part's own art crop from the
  baked part atlas (`Art.part_tex(def_id, 0)` + `Art.part_rect(def_id, 0)`, 30x30 px) instead of
  text, with `+N` when several parts share a slot. There are no per-part UI icons for most parts
  (`Art.has("icon:wpn_pulse")` is false; the atlas only has generic icons like `hull`), so the old
  `icon:<def_id>` lookup always fell through to `UiTheme.short_part_name`. `Hud.binding_slots(v)` and
  `Hud.binding_icon(def_id)` expose the data for tests; screenshot `polish_binding_bar.png` shows
  pulse laser, shield emitter, reactor, RCS and sensor icons.
- **Starter sensor part** — **Done**: `ExampleDesigns.starter_ship()` now mounts a `sensor` at cell
  (6, 0) inside the existing 7x3 bounds (the docking clamp already reached x=6), giving 900 px
  targeting range instead of the 600 px fallback. Interior room layout/bounds are unchanged; all
  existing starter tests (`test_flight`, `test_interior`, `test_onfoot`, `test_landing`, builder
  suites) stayed green. Galaxy starter refit (`_galaxy_starter_design`) keeps the sensor. Note: the
  sensor draws 6 power; the starter still has 52 generation vs 41 passive draw (11 spare for the
  18-power main thruster while firing, buffered by the 200-energy battery), so long continuous burns
  will slowly drain the battery.
- **Explosion flashes overexposed white** — **Done**: tuned `Fx.explosion` peak values (core flash
  colour 3.0/2.7/2.2 -> 1.62/1.36/0.98 and smaller, halo/fireball colours and sizes reduced, ring
  alpha 0.7 -> 0.52, spark HDR 2.2 -> 1.55, big-blast light energy 1.7 -> 1.25 cap and radius
  ×4.2 -> ×3.6). Particle counts unchanged so `test_fx` (220 checks) and the `breaker/combat/fx_storm`
  suite (20 checks) stay green; `test_polish` asserts the new peak bounds.
- **On-foot camera zoom 2.6 reads small** — **Done**: `CameraRig.ON_FOOT_ZOOM` is now `3.20` (still
  inside `ZOOM_MAX = 3.60`); starter interior fills ~45% of a 1600x900 screen width instead of 37%
  and the on-foot character is easier to read. `test_flight`/`test_onfoot` use the constant.
- **GI wired into the real world** — **Done**: `src/gfx/gi_bridge.gd` (`GIBridge`) + `GI` under
  `world_viewport` (`main.gi` / `main.gi_bridge`, `Game` meta `"gi"`). Submits vessel hull parts and
  emissive parts/shield rings, interior solid tiles/room lights/props/occupants, planet terrain solid
  tiles + glowing flora/creatures, and brief FX flashes; capped and culled to 1.5 screens. Settings
  mapping: High/Ultra -> HIGH, Low/Medium -> off, Custom + gi on -> LOW, any gi off -> off; zero
  submissions and disabled passes when off. Screenshots `polish_gi_interior_{on,off}.png` and
  `polish_gi_planet_{on,off}.png` inspected (interior crop mean +1.6/1.5/1.5 RGB; planet dusk mean
  +5/+18.5/+23 RGB). Rough frame time at 1600x900 vsync-off interior: 1.278 ms on vs 0.572 ms off.
  Core fixes in `src/gfx/gi.gd` needed to make this work (reported): (1) `_sync_settings` took zero
  args while `Ev "settings_changed"` passes a Dictionary, so every settings change threw
  "Expected 0 argument(s)"; now accepts an optional Dictionary. (2) Helper pass SubViewports now set
  `own_world_3d = true`: in the GL Compatibility renderer the Fx `WorldEnvironment` glow is attached
  to the shared World3D and post-processed the GI data buffers, making GI output zero light whenever
  glow was on.
- **Graphics settings actually applied** — **Done / verified**: Fx already consumed glow, shadows,
  particles and debris; `test_polish` now exercises each through `Settings.set_value`/preset changes
  in the real main (glow env on/off, light `shadow_enabled`, particle capacity/spawn counts, debris
  chunks, res_scale SubViewport size, GI quality). No Fx changes were needed beyond explosion tuning.
- **Menus / settings flow** — **Verified windowed**: title screen (Continue/New Game seed+system/
  Load Game/Settings/Quit), settings Graphics/Audio/Controls tabs, pause menu + Controls panel.
  Small fix: Continue button no longer shows `Continue  ()` when the slot has no metadata summary.
- **Adaptive audio** — **Done**: `main.gd` now starts music/ambience in real play (previously nothing
  called `Sfx.music`/`Sfx.loop` outside tests): title menu theme + station hum; flight space base +
  space ambience; combat layer + 4 s hold on nearby hostile/shield hit; warp clears combat/loops;
  landing/surface planet base + weather-aware wind/rain; on-foot interior hum. Music/ambience bus
  routing and live volume sliders/persistence covered by `test_polish`.
- **README** — **Done**: complete player/developer guide at `README.md` (current build scope, run/test/
  screenshot commands, controls, systems, saves, tips, structure, data files, latest counts, known
  limitations, credits).
- **Screenshot tooling** — added `tests/scenarios/polish_{title_menu,settings,pause,binding_bar,gi}.gd`
  and captured `tests/reports/polish_*.png`.
