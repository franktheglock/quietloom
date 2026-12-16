# QUIETLOOM — 2D Global Illumination (Radiance Cascades) Research Report

Module: `src/gfx/gi.gd` (`class_name GI`) + `src/gfx/shaders/*.gdshader`
Demo: `tests/scenes/gi_demo.gd` · Tests: `tests/suites/test_gi.gd`

**Status: full radiance-cascade implementation shipped. No fallback needed.**
On the dev machine (AMD Radeon RX 9070 XT, Godot 4.8 Compatibility/OpenGL 3.3, 1600×900) GI adds
**≈ 0.34–0.59 ms at quality 1** (budget 1.5 ms) and **≈ 0.54–0.76 ms at quality 2** (budget 4 ms).

---

## 1. Final algorithm in 5 lines

1. Per frame, submitted occluders (rects / red>0.5 textures) are drawn white-on-black into a
   quarter-resolution occluder SubViewport, and explicit emitters are drawn additively into a
   matching emitter map; a 1+JFA jump-flooding pass chain turns the occluder map into a
   distance-to-occluder texture (in view pixels).
2. K radiance-cascade SubViewports render **coarse → fine** (quality 1: K=4, probe base 8 px,
   r0=32 px; quality 2: K=6, probe base 4 px, r0=16 px; N_k = 8·2^k angular bins, interval k covers
   [r0·2^(k-1), r0·2^k] view pixels). Each texel is one (probe, angle) pair.
3. The trace shader sphere-traces that interval through the distance field. On a hit it records the
   world texture's radiance at the hit point (plus the emitter map, if any); if it reaches the
   interval end unblocked it records the end-point radiance (attenuated by `1/(1+r/falloff_scale)`)
   and adds the average of the two child angular bins of the already-rendered coarser level
   (blocked rays add nothing beyond their near part).
4. The finest merged cascade is collapsed into one scalar irradiance value per probe (angular
   average), sampled bilinearly by the overlay.
5. A full-rect multiply-blend overlay above the world texture outputs
   `scene * clamp(1 + strength * irradiance * occluder_mask, 1, max_boost)` — only ever brightens,
   never writes into the world viewport, so the cascade always reads pure direct-lit scene radiance
   (no feedback loop, no double counting of direct light, no ghost trails).

### Parameters

| | quality 1 (low) | quality 2 (high) |
|---|---|---|
| cascade levels K | 4 | 6 |
| probe base spacing s0 | 8 view px | 4 view px |
| level-k spacing | 8·2^k px (8, 16, 32, 64) | 4·2^k px (4, 8, 16, 32, 64, 128) |
| angular bins N_k | 8·2^k (8…64) | 8·2^k (8…256) |
| ray interval r0·2^k | 32, 64, 128, 256 px | 16, 32, 64, 128, 256, 512 px |
| probe grid at 1600×900 | 200×113 | 400×225 |
| trace pass sizes (w×h) | 1600×113, 1600×57, 1600×29, 1600×15 | 3200×225 … 3328×8 |
| distance field | 1/8 view res (200×113), init + 8 JFA passes (jump 128…1) | 1/4 view res (400×225), init + 9 JFA passes (jump 256…1) |
| SubViewport passes total | 16 (2 maps + 9 DF + 4 cascades + irradiance) | 19 (2 maps + 10 DF + 6 cascades + irradiance) |

Tunables on `GI`: `strength` (0.38), `max_boost` (1.9), `falloff_scale` (500 view px, 0 = off),
`follow_settings` (true). Trying a value: `strength = 0.15` was nearly invisible on the dark demo
floor; `0.38` gave a clearly visible colour tint with a mean +4.1 % frame brightening and max +47 %.

---

## 2. Architecture — what was done differently from the sketch, and why

The brief's step-by-step plan assumed cascade viewports could sample "the screen texture" of the
world. In Godot 4 the render order of viewports is fixed: **children before parents, siblings in
tree order, root viewport last** (`RendererViewport::_sort_active_viewports`). GI is a child of
`world_viewport`, so any SubViewport it creates *inside* `world_viewport` renders **before** the
world and could only read last frame's world texture (plus it would read the previous overlay =
feedback loop). Two changes fix that and give a fully **same-frame** pipeline:

- **Helper viewports live in `world_viewport.get_parent()`**, added after `world_viewport` as
  siblings (one container node `GI_Passes`). They therefore render *after* the world viewport and
  *before* the root viewport in the same frame, sampling the world texture (a plain `sampler2D`
  `ViewportTexture`) with zero latency. GI itself is still added to and lives inside
  `world_viewport` as required.
- **The multiply overlay lives in the root viewport**, added as a second child of the existing
  `WorldDisplay` CanvasLayer (found by matching the TextureRect holding the world texture), i.e.
  drawn right after the world texture and below the HUD (layer 1) / UI (layer 2). If that layer
  cannot be found it creates its own `GILayer` CanvasLayer at layer −5. The HUD/UI are never touched.
  Verified with the probe + demo: writes >1 (HDR 2D) pass through SubViewport → root → overlay.

Other choices:
- **Camera mapping** is taken from `world_viewport.canvas_transform` in
  `RenderingServer.frame_pre_draw` (after all `_process` calls, before any viewport draws) rather
  than from `Camera2D.position`. That transform is exactly what the world renders with this frame
  (camera smoothing/limits/physics interpolation/zoom included). The occluder/emitter maps get
  `scale(q) * canvas_transform` as their `canvas_transform` (no second Camera2D needed); proxies
  are drawn in world coordinates.
- **No separate "merge" pass set**: each cascade level does ray-march + merge with the coarser
  level in one shader (K passes instead of 2K−1), since both are per-(probe, angle) operations.
- **Distance field via GPU jump flooding (JFA)**: needed because long coarse rays (up to 512 px)
  would tunnel through thin walls with fixed-step marching. Sphere tracing steps by 0.85×distance
  and lands on a wall instead of skipping it. The very first iteration simply marks occluders;
  the last 1+JFA pass writes distance in view px.
- **Occluders are grown by 2 view px** (half a quarter-res occluder texel) and texture proxies are
  thresholded on the red channel so that thin walls survive rasterisation at quarter resolution.
- **Irradiance collapse pass**: averaging the 8 angular bins per probe into a tiny scalar texture
  means the full-resolution overlay needs one bilinear texture fetch instead of 4 probes × 8 angles.
- **Explicit emitters** become an additive radial-gradient field in a quarter-res emitter map; the
  trace shader adds it at the sampled hit/end point, so emitters are blocked by walls and bleed
  around corners like any other radiance. The emitter map viewport is `UPDATE_DISABLED` on frames
  with no emitters (`em_has = 0` skips the sampling).
- **No cosine weighting in the final average**: top-down 2D has no surface normal; irradiance is
  an isotropic angular mean. (A directional cosine term would break rotational symmetry.)
- **Single bounce, no temporal feedback.** Deliberate: direct light and emissive pixels already
  come from the world texture, and feeding last frame's result back caused ghosting risk for no
  visible gain. "Multi-bounce" appears only as the within-frame cascade merge across intervals.

### Integration (for the lead)

```gdscript
# once, after world_viewport and camera exist (e.g. at the end of main._build / world setup):
var gi := GI.new()
gi.name = "GI"
Game.world_viewport.add_child(gi)          # GI lives inside the world SubViewport
gi.setup(Game.world_viewport, Game.camera)
# optional: gi.follow_settings = false; gi.quality = 2; gi.strength = 0.38

# every frame, while GI is on (before/independently of GI's own _process):
gi.clear_frame()
gi.add_occluder_rect(xf, local_rect)      # walls, hulls, boxes (world transform + local rect)
gi.add_occluder_tex(xf, local_rect, tex)  # rocks/sprites: red > 0.5 blocks
gi.add_emitter(world_pos, radius_world_px, color)   # optional explicit glow source
```

- Submissions are per-frame only; GI handles rendering-time camera sync itself via
  `RenderingServer.frame_pre_draw` (do not submit in `_physics_process` once per tick only — submit
  every rendered frame, e.g. from a world `_process`).
- `setup()`/`_ready` order does not matter: setup before adding to the tree also works, and setup is
  idempotent. Size changes of `world_viewport` (window resize / res_scale change) are detected and
  rebuilt automatically on the next frame.
- **Settings**: with `follow_settings = true` (default) GI listens to `Ev "settings_changed"` and
  `sync_settings()` maps: `gi` toggle → `enabled`; preset `Ultra` → quality 2; preset
  `Low`/`Medium`/`High` → quality 1 (and `gi=false` for Low/Medium turns it off). If you prefer a
  different mapping or drive quality yourself, set `follow_settings = false`.
- `add_emitter` adds **indirect** fill only; draw the visible lamp itself with a sprite and/or
  `PointLight2D` as usual. If the sprite is also bright in the world texture it bounces too, so
  keep explicit emitters modest or draw the lamp dimmer.
- Overlay placement: it is appended to the `CanvasLayer` that contains the `TextureRect` showing
  the world texture (`WorldDisplay` in `src/main.gd`). If you restructure that, keep a CanvasLayer
  between world display and HUD or let GI create its fallback layer at −5 (still below HUD layer 1).

**No changes to files outside `src/gfx/**`, `tests/scenes/gi_demo.gd`, `tests/suites/test_gi.gd`,
`tests/reports/**` are required.** Only wiring in `src/main.gd` / world setup and the per-frame
submission calls are needed.

---

## 3. Demo scene and screenshot verification

Run (windowed; never two at once; always `--quit-after`):

```
tools\godot.cmd --path . --quit-after 900 res://tests/shot.tscn -- --scene=res://src/main.tscn ^
    --script=res://tests/scenes/gi_demo.gd --frames=40 --out=res://tests/out/gi_high.png --giq=2
```

Extra demo options: `--gion=0|1`, `--giq=1|2`, `--gicam=x,y,zoom`, `--gipan=1` (camera animates
every frame), `--gifreeze=1` (freeze animated lights for exact A/B diffs), `--giresize=WxH`
(resizes the window at frame 12), `--gicamlog=1`, `--gibench=1`.

The demo builds its world in code inside the real `src/main.tscn` world SubViewport: dark tiled
floor, steel outer walls, a dividing wall with a doorway, a closed box room with a bright hot
panel + blue PointLight2D inside and a doorway at bottom-left, a rotated box, a textured rock
occluder (red>0.5), five HDR emissive panels (cyan/amber/magenta/hot/blue, unshaded), two explicit
GI emitters (green/violet LEDs), and three shadow-casting PointLight2D direct lights (one moving).

Screenshots committed in this folder (1600×900, 40 frames):
- `tests/reports/gi_demo_off.png` — GI disabled (`--gion=0`)
- `tests/reports/gi_demo_low.png` — quality 1
- `tests/reports/gi_demo_high.png` — quality 2
- `tests/reports/gi_demo_gi_contribution_x4.png` — (GI-on − GI-off) × 4, lights frozen (shows
  exactly what GI adds)

(Work in progress captures and crops are in `tests/out/`, which is git-ignored.)

### What I checked in the images

| Check | Result |
|---|---|
| **Colour bleed / tint** | Cyan panel tints the floor beside it cyan (irradiance at 230,300 = 0.50, 1.33, 1.70); violet LED glow is visibly purple on floor/wall; green LED washes the lower-left floor teal-green (1.38, 4.73, 2.67 near it); magenta/amber panels tint their surroundings; box-room interior glows blue/orange. Visible in both quality levels. |
| **Light bleeds around corners** | Corridor light spills through the dividing-wall doorway and wraps past its corners into the left room; the box room's interior light spills out of its bottom-left doorway; contribution image shows smooth soft gradients around doorway edges. |
| **Walls block GI (no glow through a wall)** | Box room interior irradiance ≈ (0.86, 1.14, 1.91); outside above the top wall (1200,200) = (0.20, 0.23, 0.43) and outside the right wall (1390,450) = (0.15, 0.18, 0.33) — only background-level bounce. Pixel deltas on the closed-room exterior are +0.004…+0.016 (≈ +5–15 % of the very dark ambient floor), versus +60 % and more in lit/emitting areas. The rotated box and rock also produce visible GI shadow wedges. |
| **Not washed out / never darkens** | With lights frozen, GI-on minus GI-off over all 1.44 M pixels: mean +4.1 % (max channel), max +47 %, 10.9 % of pixels gain >10 %, **0 pixels darker (min per-channel diff = 0)**. Overlay clamps boost to [1, 1.9]. |
| **Banding / blockiness** | Inspected 3× nearest-neighbour zooms around the moving light, LED halos and box-room walls: smooth gradients, no visible probe grid or blockiness at 1×. In the ×4-amplified difference only, faint concentric ring / cascade-level contouring is visible around the brightest emitters (not perceptible in normal framing). |
| **Camera panning (no swimming)** | Animated camera (`--gipan=1`, frozen lights): captured frame 31 (rendered camera center 767.8889, 445.9888) vs a static-camera run placed at exactly that center: mean abs diff 0.00016, max 0.0118 (only at the room light, which still animates slightly between runs because of wall-clock `t`), **0 of 360 000 sampled pixels differ by > 0.02**. Same-frame tracking confirmed. |
| **Zoom** | `--gicam=700,400,1.6` screenshot: halos stay centred on panels/LEDs, softness consistent, no misalignment. |
| **Moving light / ghost trail** | Pipeline is stateless per frame (no history textures). 3-shot sequence with the light moving (`--shots=3 --every=12`) shows the glow only at the light's current position, no lingering trail. |
| **Window resize** | `--giresize=1280x720` at frame 12 (real window resize → `main._apply_resolution` → viewport resize → GI rebuild): screenshot at frame 32 is correctly aligned at 1280×720 with GI active and no errors/warnings. |
| **Disabled mode** | `--gion=0`: overlay hidden, all pass viewports `UPDATE_DISABLED`; frame is byte-identical in structure to a plain world render (see off screenshot). |

**Caveat**: the headless test suite cannot execute shaders (dummy renderer). Shader compilation
and output were verified only through the windowed runs above; log output was clean (no errors, no
warnings, no leaked objects).

---

## 4. Measured cost

Command: `tools\godot.cmd --path . --quit-after 9000 res://tests/shot.tscn -- --scene=res://src/main.tscn --script=res://tests/scenes/gi_demo.gd --gibench=1`

Method: window size 1600×900, world viewport 1600×900, vsync disabled
(`DisplayServer.window_set_vsync_mode(VSYNC_DISABLED)`, `Engine.max_fps = 0`). For each config:
20 warm-up frames, then 600 frames timed with `Time.get_ticks_usec()` between consecutive
`RenderingServer.frame_post_draw` signals (frame_present-to-frame_present, i.e. real frame time
including GPU work). The bench runs the configs twice (off → low → high) and reports the second
pass. GPU: AMD Radeon RX 9070 XT; CPU: Intel i5-13600KF; Godot 4.8 stable Compatibility (OpenGL
3.3 Core 26.11.2).

| run | off | quality 1 (low) | Δ low | quality 2 (high) | Δ high |
|---|---|---|---|---|---|
| 1 | 0.290 ms (3443 fps) | 0.876 ms (1141 fps) | **+0.586 ms** | 0.973 ms (1028 fps) | **+0.683 ms** |
| 2 | 0.294 ms (3400 fps) | 0.771 ms (1297 fps) | **+0.477 ms** | 1.052 ms (950 fps) | **+0.758 ms** |
| 3 | 0.381 ms (2624 fps) | 0.720 ms (1388 fps) | **+0.339 ms** | 0.919 ms (1089 fps) | **+0.538 ms** |
| earlier run | 0.339 ms | 0.707 ms | +0.368 ms | 0.929 ms | +0.590 ms |

Raw per-pass numbers (run 1): off pass0 0.275 / pass1 0.290; low pass0 1.068 / pass1 0.876; high
pass0 1.088 / pass1 0.973 ms.

- **Quality 1: +0.34…+0.59 ms** (budget ≈ 1.5 ms) — **well inside budget**.
- **Quality 2: +0.54…+0.76 ms** (budget ≈ 4 ms) — **well inside budget**.
- Quality 1 and quality 2 cost nearly the same, even though quality 2 has ~4× the cascade pixels.
  The cost is dominated by the fixed per-viewport overhead (pass count 16 vs 19, render-target
  switches + uniform updates in GL Compatibility), not by fill. On a much weaker GPU, expect fill to
  matter more, but the pass chain is small (all passes are ≤ 3328×225, most are 400×225 or less).
- Disabled: 0 extra passes, `_process` does nothing, overlay hidden.

---

## 5. Headless test results

`powershell -ExecutionPolicy Bypass -File tools\test.ps1`

```
== test_core
   1050 checks, 0 failed
== test_gi
   68 checks, 0 failed
RESULT: 2 suites, 1118 checks, 0 failed checks, 0 failed suites
```

`test_gi.gd` covers: defaults, submission bookkeeping (rects / textures / null / empty / zero
radius), property clamping, disabled mode ignoring submissions and disabling every pass +
hiding the overlay, quality switching 2→1→0→2 (level count, irradiance grid, pass count,
overlay rebuild, update modes), idempotent `setup()`, viewport resize rebuild, `follow_settings=false`,
and teardown (pass root + overlay freed when GI leaves the tree; freeing host together with GI).
**Rendering output is not verifiable headless** (dummy renderer); visual correctness and shader
compilation rest on the windowed screenshot checks above.

---

## 6. What worked, what did not, trade-offs

**Worked / kept**
- Sibling-pass render order trick: same-frame GI, no lag, no ghosting, no feedback, clean disable.
- JFA distance field + sphere tracing: long coarse rays reliably stop at thin walls; no visible
  light leaks through walls; sphere trace cost per ray is tiny.
- Packing (probe, angle) along the pass-width axis: one texel = one ray, all levels have width
  ≈ 2× viewport width at high / 1× at low, simple integer indexing for child merges.
- Fusing ray-march and merge into one pass per level (rendered coarsest first) — 6 passes on high.
- Scalar irradiance collapse pass → one bilinear fetch in the full-res multiply overlay.
- Reading `world_viewport.canvas_transform` instead of the Camera2D position: exact alignment
  even with the project's physics-interpolation camera behaviour.
- Occluder growth + red-channel threshold proxy shader (draws via white texture quad so
  overlapping proxies never erase each other).

**Did not work / rejected**
- Putting cascade viewports as children of `world_viewport`: they render before the world
  (previous-frame radiance) and would read their own overlay (feedback). Rejected.
- Compositing the overlay inside `world_viewport` (even with reprojection): same feedback issue
  because the world viewport texture would contain the overlay. Rejected in favour of a root-level
  overlay in the WorldDisplay CanvasLayer.
- Fixed-step ray marching without a distance field: coarse-level rays (128–512 px intervals) skip
  walls entirely → light leaks. Replaced by JFA + sphere tracing.
- `strength = 0.15` with the first lighting pass: GI was invisible on the dark floor. `0.38` with
  `max_boost = 1.9` gives obvious tint/glow without washing out.
- Feeding last frame's result back for multi-bounce: skipped (ghost risk, minimal visible gain).
- `SubViewport.CLEAR_ALWAYS` does not exist in GDScript (the enum is `Viewport.CLEAR_MODE_ALWAYS`).

**Trade-offs / known limitations**
- **Single bounce**, screen-space, low-frequency: GI is a smooth fill, not a mirror; light from
  sources farther than 512 view px (quality 2) / 256 view px (quality 1) from a probe is not
  gathered. At quality 1 (High preset) the reach is short; quality 2 extends to 512 px.
- **Temporal**: none — zero latency, no history, no flicker from reprojection, but no temporal
  denoising either. Very small emitters (smaller than the ~2D angular bin footprint) contribute
  only when a ray endpoint or hit lands on them; in practice bright panels/lit areas/lights work
  well, sub-pixel sparkles are mostly ignored.
- **Banding**: faint concentric ring / level-transition banding exists in the ×4-amplified
  difference around the brightest emitters; not noticeable at 1× in the demo. A small blur in the
  irradiance pass would hide it further and is a cheap next step if it ever shows on real content.
- **Unblocked endpoint falloff**: `1/(1 + r_end/500)` is a heuristic (floor-as-emitter bias
  control), not physically derived. `falloff_scale = 0` disables it.
- **Occluder resolution**: quarter-res map with 2 view-px growth keeps thin walls solid but makes
  shadows slightly "fat" (≈ 2–4 px at quality 2, walls ~8 px fatter in GI at quality 1 because its
  distance field is 1/8 res). Probes on/inside occluder texels gather nothing and the overlay
  masks 90 % of GI on occluder pixels, so walls don't glow from self-bounce.
- **Grazing rays**: the sphere trace is capped at 20 iterations; if a ray is still inside its
  interval after 20 steps it is conservatively treated as blocked at the interval end (no leaks,
  possible slight over-occlusion along grazing walls).
- **Size / precision limits**: cascade pass width ≈ 2× viewport width at high quality, so the
  module targets up to ~8K-wide viewports (GL max texture 16384); JFA seeds are stored in RG16F
  (exact integers up to 2048 occluder texels ≈ 8190 px view width). Fine for 4K and below.
- **Rotation**: camera rotation is assumed to be zero (per DESIGN). The occluder/emitter canvases
  would follow rotation via the canvas transform, but cascade rays are screen-aligned and
  `_cur_zoom` growth uses scale only.
- **Demo direct lights**: Godot's 2D shadow occluders self-shadow the occluder sprite's own face;
  the demo insets its `LightOccluder2D` shapes by 8 px so walls still show lit faces. This is a
  demo-only concern (GI occluders are separate and full-size).
- **Explicit emitters**: the emitter map is a soft radial disc of `color` (alpha also scales);
  values > 1 are allowed and treated as HDR radiance.
- **Settings mapping** is a policy call (see §2); change `follow_settings` or the `_sync_settings`
  match if different preset behaviour is wanted.

**Possible future improvements (not done)**
- Multi-bounce feedback using a damped fraction of the previous irradiance and depth rejection.
- Irradiance-pass blur / 5-tap tent to remove the residual ring banding.
- Pack 4 angles per RGBA texel to cut fragment count and pass width 4× (fewer fill ops, same rays).
- Merge some JFA passes into a single shader loop with multiple ping-pong taps, or share one
  distance-field pass with other screen-space effects.
- Optional per-light submission (direct-light positions as emitters) if the lead wants GI fill from
  PointLight2D sources that are not represented by bright pixels.
