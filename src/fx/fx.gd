class_name Fx
extends Node2D
## Visual effects layer for QUIETLOOM: pooled particles (additive fire/sparks/flashes/rings and
## normal-blend smoke + debris chunks), lightning arcs, a pooled dynamic PointLight2D flash system,
## explosion screen shake, and the WorldEnvironment that drives 2D HDR glow.
##
## Put this node at the world origin inside Game.world_viewport (sibling of Arena/CameraRig), so
## emitter coordinates are world pixels. Everything can also be driven through the Ev bus:
##   fx_explosion {pos, size[, vel|vessel]}, part_damaged {vessel, uid, pos, amount, type, shield},
##   part_destroyed {vessel, uid, pos}, vessel_destroyed {vessel}, fx_muzzle {pos, dir, color, size},
##   fx_hit {pos, normal, type, color}, fx_lightning {from, to}. Missing fields are ignored.
##
## Quality follows Settings (re-read on "settings_changed"):
##   gfx_preset -> particle capacity Low 600 / Medium 1500 / High 3000 / Ultra 5000 times the
##   "particles" density (0..1); dynamic lights Low 0 / Medium 4 / High 8 / Ultra 12; "debris",
##   "shadows" (Medium+ lights only) and "glow" toggles. With capacity 0 (density 0) every emitter is
##   a no-op and neither _process nor _physics_process runs.

const PRESET_CAPACITY := {"Low": 600, "Medium": 1500, "High": 3000, "Ultra": 5000}
const PRESET_LIGHTS := {"Low": 0, "Medium": 4, "High": 8, "Ultra": 12}
const DEFAULT_CAPACITY := 3000
const DEFAULT_LIGHTS := 8

# Texture ids stored per particle in FxPool.tex.
const T_GLOW := 0
const T_GLOW_HARD := 1
const T_RING := 2
const T_SPARK := 3
const T_SMOKE := 4
const T_FLARE := 5
const T_SHIELD := 6
const T_DEBRIS_0 := 7
const T_DEBRIS_1 := 8
const T_DEBRIS_2 := 9
const T_DEBRIS_3 := 10
const TEX_COUNT := 11
const TEX_NAMES: Array[String] = [
	"fx_glow", "fx_glow_hard", "fx_ring", "fx_spark", "fx_smoke", "fx_flare", "fx_shield",
	"fx_debris_0", "fx_debris_1", "fx_debris_2", "fx_debris_3",
]

const MAX_ARCS := 24
const ARC_LIFE := 0.15
const ARC_VARIANTS := 3
const ARC_FLICKER := [1.0, 0.55, 0.95, 0.42, 0.85, 0.32, 0.7]
const ARC_COLOR := Color(0.62, 0.86, 1.0, 1.0)

const MAX_PENDING := 64
const SHAKE_RANGE := 2600.0

var pool: FxPool = null
var density: float = 1.0

var _rng: RandomNumberGenerator = RandomNumberGenerator.new()
var _density: float = 1.0
var _debris_on: bool = true
var _shadows_on: bool = true
var _smoke_layer: FxLayer = null
var _add_layer: FxLayer = null
var _textures: Array[Texture2D] = []
var _aspects: PackedFloat32Array = PackedFloat32Array()

var _environment: Environment = null
var _world_env: WorldEnvironment = null
var _light_tex: Texture2D = null
var _light_half: float = 128.0
var _light_nodes: Array[PointLight2D] = []
var _light_age: PackedFloat32Array = PackedFloat32Array()
var _light_dur: PackedFloat32Array = PackedFloat32Array()
var _light_base: PackedFloat32Array = PackedFloat32Array()
var _light_pos: PackedVector2Array = PackedVector2Array()
var _last_flash_slot: int = -1

var _arc_a: PackedVector2Array = PackedVector2Array()
var _arc_b: PackedVector2Array = PackedVector2Array()
var _arc_age: PackedFloat32Array = PackedFloat32Array()
var _arc_life: PackedFloat32Array = PackedFloat32Array()
var _arc_col: PackedColorArray = PackedColorArray()
var _arc_alive: PackedByteArray = PackedByteArray()
var _arc_polys: Array[PackedVector2Array] = []
var _arc_live: int = 0
var _arc_cursor: int = 0
var _last_dt: float = 1.0 / 60.0

var _pending: Array[Dictionary] = []
var _was_drawing: bool = false
var _perf_tier: int = 0
var _perf_cb: Callable
const PERF_DENSITY: Array[float] = [1.0, 0.85, 0.6, 0.35]

# Recent part destruction: lets fx_explosion inherit the vessel's velocity when the payload has none.
var _last_part_pos: Vector2 = Vector2.ZERO
var _last_part_vel: Vector2 = Vector2.ZERO
var _last_part_tick: int = -1

func _init() -> void:
	z_index = 50
	_rng.randomize()
	pool = FxPool.new(0)
	_build_textures()
	_build_layers()
	_build_environment()
	_init_arcs()
	_apply_settings()

func _ready() -> void:
	Ev.on("fx_explosion", _on_fx_explosion)
	Ev.on("part_damaged", _on_part_damaged)
	Ev.on("part_destroyed", _on_part_destroyed)
	Ev.on("vessel_destroyed", _on_vessel_destroyed)
	Ev.on("fx_muzzle", _on_fx_muzzle)
	Ev.on("fx_hit", _on_fx_hit)
	Ev.on("fx_lightning", _on_fx_lightning)
	Ev.on("settings_changed", _on_settings_changed)
	_perf_cb = Callable(self, "_on_perf_tier_changed")
	Ev.on("perf_tier_changed", _perf_cb)
	_apply_settings()

func _exit_tree() -> void:
	Ev.off("fx_explosion", _on_fx_explosion)
	Ev.off("part_damaged", _on_part_damaged)
	Ev.off("part_destroyed", _on_part_destroyed)
	Ev.off("vessel_destroyed", _on_vessel_destroyed)
	Ev.off("fx_muzzle", _on_fx_muzzle)
	Ev.off("fx_hit", _on_fx_hit)
	Ev.off("fx_lightning", _on_fx_lightning)
	Ev.off("settings_changed", _on_settings_changed)
	if _perf_cb.is_valid():
		Ev.off("perf_tier_changed", _perf_cb)

func _on_perf_tier_changed(_data: Dictionary) -> void:
	_apply_settings()

## Current runtime performance tier applied to optional FX (0 normal .. 3 critical).
func get_perf_tier() -> int:
	return _perf_tier

## Effective particle density after the adaptive tier multiplier.
func effective_density() -> float:
	return _density

# =============================================================================================
# Construction
# =============================================================================================

func _build_textures() -> void:
	_textures.clear()
	_aspects.resize(TEX_COUNT)
	for i in TEX_COUNT:
		var tex_name: String = TEX_NAMES[i]
		var t: Texture2D = null
		if Art.has(tex_name):
			t = Art.tex(tex_name)
		if t == null:
			t = _fallback_tex(i)
		_textures.append(t)
		var w: float = float(maxi(t.get_width(), 1))
		var h: float = float(maxi(t.get_height(), 1))
		_aspects[i] = h / w
	_light_tex = Art.tex("light_radial") if Art.has("light_radial") else null
	if _light_tex == null:
		_light_tex = _radial_tex(64, 2.0, 0.0)
	_light_half = float(maxi(_light_tex.get_width(), 1)) * 0.5

func _build_layers() -> void:
	_smoke_layer = FxLayer.new()
	_smoke_layer.name = "SmokeLayer"
	_smoke_layer.pool = pool
	_smoke_layer.textures = _textures
	_smoke_layer.aspects = _aspects
	_smoke_layer.draw_layer_id = FxPool.LAYER_SMOKE
	add_child(_smoke_layer)

	_add_layer = FxLayer.new()
	_add_layer.name = "AdditiveLayer"
	_add_layer.pool = pool
	_add_layer.textures = _textures
	_add_layer.aspects = _aspects
	_add_layer.draw_layer_id = FxPool.LAYER_ADD
	_add_layer.extra_target = self
	_add_layer.extra_method = &"_draw_arcs"
	var mat := CanvasItemMaterial.new()
	mat.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	_add_layer.material = mat
	add_child(_add_layer)

func _build_environment() -> void:
	_environment = Environment.new()
	_environment.background_mode = Environment.BG_CANVAS
	_environment.glow_enabled = true
	_environment.glow_intensity = 0.62
	_environment.glow_strength = 0.95
	_environment.glow_bloom = 0.06
	_environment.glow_hdr_threshold = 1.0
	_environment.glow_hdr_scale = 1.6
	_environment.glow_blend_mode = Environment.GLOW_BLEND_MODE_ADDITIVE
	# Tight soft bloom: keep the small/medium mips, suppress the widest halo so big blasts do not
	# wash the whole background.
	_environment.set_glow_level(0, 0.0)
	_environment.set_glow_level(1, 0.35)
	_environment.set_glow_level(2, 0.7)
	_environment.set_glow_level(3, 0.9)
	_environment.set_glow_level(4, 0.45)
	_environment.set_glow_level(5, 0.12)
	_environment.set_glow_level(6, 0.0)
	_world_env = WorldEnvironment.new()
	_world_env.name = "FxGlowEnvironment"
	_world_env.environment = _environment
	add_child(_world_env)

func _init_arcs() -> void:
	_arc_a.resize(MAX_ARCS)
	_arc_b.resize(MAX_ARCS)
	_arc_age.resize(MAX_ARCS)
	_arc_life.resize(MAX_ARCS)
	_arc_col.resize(MAX_ARCS)
	_arc_alive.resize(MAX_ARCS)
	_arc_alive.fill(0)
	_arc_polys.resize(MAX_ARCS * ARC_VARIANTS)
	for i in _arc_polys.size():
		_arc_polys[i] = PackedVector2Array()
	_arc_live = 0
	_arc_cursor = 0

# =============================================================================================
# Settings / quality
# =============================================================================================

func _on_settings_changed(_data: Dictionary) -> void:
	_apply_settings()

## Re-reads the quality settings from the Settings autoload immediately (also called on the
## "settings_changed" event).
func sync_settings() -> void:
	_apply_settings()

func _apply_settings() -> void:
	if pool == null:
		return
	var preset: String = str(Settings.get_value("gfx_preset"))
	var base_cap: int = int(PRESET_CAPACITY.get(preset, DEFAULT_CAPACITY))
	var light_cap: int = int(PRESET_LIGHTS.get(preset, DEFAULT_LIGHTS))
	_perf_tier = int(Settings.get_perf_tier()) if Settings.has_method("get_perf_tier") else 0
	var base_density: float = clampf(float(Settings.get_value("particles")), 0.0, 1.0)
	# Adaptive tier: fewer particles/lights and no shadows/glow under sustained load. Capacity is
	# kept so live particles are not dropped and recovery is instant.
	_density = base_density * PERF_DENSITY[clampi(_perf_tier, 0, PERF_DENSITY.size() - 1)] if base_density > 0.0 else 0.0
	density = _density
	_debris_on = bool(Settings.get_value("debris"))
	_shadows_on = bool(Settings.get_value("shadows"))
	if _perf_tier >= 1:
		_shadows_on = false
	if _perf_tier >= 2:
		light_cap = 0
	elif _perf_tier == 1:
		light_cap = mini(light_cap, 4)
	var new_cap: int = 0
	if base_cap > 0 and base_density > 0.0:
		new_cap = int(round(float(base_cap) * base_density))
	if new_cap != pool.capacity:
		pool.resize(new_cap)
	if _environment != null:
		_environment.glow_enabled = bool(Settings.get_value("glow")) and _perf_tier < 2
	_rebuild_lights(light_cap, _shadows_on)
	if new_cap <= 0:
		# Zero capacity: nothing can be emitted, so drop any transient state and stop processing.
		for i in _light_nodes.size():
			_light_nodes[i].visible = false
			_light_nodes[i].energy = 0.0
			_light_age[i] = 0.0
			_light_dur[i] = 0.0
			_light_base[i] = 0.0
		_arc_live = 0
		_arc_alive.fill(0)
		_pending.clear()
	var on: bool = new_cap > 0
	set_physics_process(on)
	set_process(on)
	_was_drawing = false
	if not on:
		_smoke_layer.queue_redraw()
		_add_layer.queue_redraw()

func _rebuild_lights(count: int, shadows: bool) -> void:
	var want_shadow: bool = shadows and count > 0
	if _light_nodes.size() == count:
		for i in count:
			_light_nodes[i].shadow_enabled = want_shadow
		return
	for n in _light_nodes:
		if is_instance_valid(n):
			if n.get_parent() != null:
				n.get_parent().remove_child(n)
			n.queue_free()
	_light_nodes.clear()
	_light_age.resize(count)
	_light_dur.resize(count)
	_light_base.resize(count)
	_light_pos.resize(count)
	for i in count:
		_light_age[i] = 0.0
		_light_dur[i] = 0.0
		_light_base[i] = 0.0
		_light_pos[i] = Vector2.ZERO
		var l := PointLight2D.new()
		l.name = "FxLight%d" % i
		l.texture = _light_tex
		l.blend_mode = Light2D.BLEND_MODE_ADD
		l.energy = 0.0
		l.visible = false
		l.shadow_enabled = want_shadow
		l.shadow_filter = Light2D.SHADOW_FILTER_PCF5
		l.shadow_filter_smooth = 2.0
		l.shadow_color = Color(0.0, 0.0, 0.02, 0.9)
		l.range_item_cull_mask = 1
		l.shadow_item_cull_mask = 1
		# Do not light the parallax backdrop (ArenaBackground sits far behind the world at z <= -100).
		l.range_z_min = -10
		l.range_z_max = 4096
		add_child(l)
		_light_nodes.append(l)
	_last_flash_slot = -1

# =============================================================================================
# Simulation
# =============================================================================================

func _physics_process(delta: float) -> void:
	_last_dt = delta
	if pool.active_n > 0:
		pool.update(delta)
	if _arc_live > 0:
		_step_arcs(delta)
	if _light_nodes.size() > 0:
		_step_lights(delta)
	if _pending.size() > 0:
		_step_pending(delta)

func _process(_delta: float) -> void:
	var vis: bool = pool.active_n > 0 or _arc_live > 0
	if vis or _was_drawing:
		_smoke_layer.queue_redraw()
		_add_layer.queue_redraw()
		_was_drawing = vis

func _step_lights(dt: float) -> void:
	var count: int = _light_nodes.size()
	for i in count:
		if _light_age[i] < _light_dur[i]:
			var a: float = _light_age[i] + dt
			_light_age[i] = a
			var node: PointLight2D = _light_nodes[i]
			if a >= _light_dur[i]:
				node.visible = false
				node.energy = 0.0
			else:
				var k: float = 1.0 - a / _light_dur[i]
				node.energy = _light_base[i] * k * k

func _step_arcs(dt: float) -> void:
	for s in MAX_ARCS:
		if _arc_alive[s] == 0:
			continue
		var a: float = _arc_age[s] + dt
		if a >= _arc_life[s]:
			_arc_alive[s] = 0
			_arc_live -= 1
		else:
			_arc_age[s] = a

func _step_pending(dt: float) -> void:
	var i: int = _pending.size() - 1
	while i >= 0:
		var e: Dictionary = _pending[i]
		var t: float = float(e["t"]) - dt
		if t <= 0.0:
			_pending.remove_at(i)
			var pos: Vector2 = e["pos"]
			var sz: float = float(e["size"])
			var vel: Vector2 = e["vel"]
			explosion(pos, sz, vel)
		else:
			e["t"] = t
		i -= 1

# =============================================================================================
# Public emitters
# =============================================================================================

## Full explosion scaled by `size` in "explosion units": a part breaking is about 0.6, a ship
## dying about 2.5. White-hot core flash, additive fireball puffs, shockwave ring, outward sparks,
## lingering smoke, tumbling debris chunks (when "debris" is on), and for big blasts a light flash
## and camera shake. `base_vel` makes the particles drift with a moving ship.
func explosion(pos: Vector2, size: float, base_vel: Vector2 = Vector2.ZERO) -> void:
	if not _enabled():
		return
	var u: float = clampf(size, 0.12, 6.0)
	var r: float = 70.0 * u
	# --- hot core flash + soft halo (tuned so big fights stay orange instead of white-out) ---
	_add(FxPool.LAYER_ADD, T_GLOW_HARD, pos.x, pos.y, base_vel.x, base_vel.y,
		_rnd(0.08, 0.12) + 0.025 * u, r * 0.82, r * 1.75,
		Color(1.62, 1.36, 0.98, 0.92), Color(1.05, 0.42, 0.12, 0.0), 0.0, 0.0, 0.0, 1.25)
	_add(FxPool.LAYER_ADD, T_GLOW, pos.x, pos.y, base_vel.x * 0.9, base_vel.y * 0.9,
		0.18 + 0.08 * u, r * 1.10, r * 2.60,
		Color(1.02, 0.50, 0.19, 0.56), Color(0.55, 0.12, 0.03, 0.0), 0.0, 0.0, 0.0, 1.35)
	# --- fireball puffs ---
	var puffs: int = maxi(3, roundi((8.0 + 4.0 * u) * _density))
	for i in puffs:
		var ang: float = _rng.randf() * TAU
		var dir := Vector2(cos(ang), sin(ang))
		var spd: float = _rnd(22.0, 130.0) * u * _rnd(0.6, 1.0)
		var start_r: float = r * _rnd(0.05, 0.32)
		var sz0: float = r * _rnd(0.55, 1.0)
		var sz1: float = sz0 * _rnd(1.7, 2.3)
		var life_s: float = _rnd(0.36, 0.74) + 0.10 * u
		var hot: float = _rng.randf()
		var c0 := Color(0.98 + 0.44 * hot, 0.46 + 0.40 * hot, 0.11 + 0.22 * hot, 0.80)
		var c1 := Color(0.42, 0.07, 0.02, 0.0)
		var tid: int = T_GLOW_HARD if hot > 0.72 else T_GLOW
		_add(FxPool.LAYER_ADD, tid, pos.x + dir.x * start_r, pos.y + dir.y * start_r,
			base_vel.x + dir.x * spd, base_vel.y + dir.y * spd, life_s, sz0, sz1, c0, c1,
			_rng.randf() * TAU, _rnd(-0.8, 0.8), 2.8, 1.25)
	# --- shockwave ring ---
	ring(pos, r * 2.4, Color(1.12, 0.86, 0.58, 0.52), 0.30 + 0.06 * u)
	# --- outward sparks ---
	var n_sp: int = maxi(4, roundi((10.0 + 7.0 * u) * _density))
	for i in n_sp:
		var ang2: float = _rng.randf() * TAU
		var d2 := Vector2(cos(ang2), sin(ang2))
		var spd2: float = _rnd(190.0, 520.0) * (0.6 + 0.55 * u)
		var l2: float = _rnd(0.3, 0.85) * (0.8 + 0.25 * u)
		var s2: float = _rnd(11.0, 19.0) * (0.75 + 0.35 * u)
		_add(FxPool.LAYER_ADD, T_SPARK, pos.x + d2.x * r * 0.15, pos.y + d2.y * r * 0.15,
			base_vel.x + d2.x * spd2, base_vel.y + d2.y * spd2, l2, s2, s2 * 0.25,
			Color(1.55, 1.05, 0.50, 1.0), Color(0.74, 0.20, 0.04, 0.0), ang2, 0.0, 1.8, 0.8)
	# --- lingering smoke (normal blend, behind the fire) ---
	var n_sm: int = maxi(2, roundi((4.0 + 3.0 * u) * _density))
	for i in n_sm:
		var ang3: float = _rng.randf() * TAU
		var d3 := Vector2(cos(ang3), sin(ang3))
		var spd3: float = _rnd(12.0, 65.0) * u
		var sm0: float = r * _rnd(0.8, 1.2)
		var sm1: float = sm0 * _rnd(2.0, 2.7)
		var l3: float = _rnd(1.1, 2.0) + 0.2 * u
		var shade: float = _rnd(0.24, 0.40)
		var off3: float = r * _rnd(0.1, 0.4)
		_add(FxPool.LAYER_SMOKE, T_SMOKE, pos.x + d3.x * off3, pos.y + d3.y * off3,
			base_vel.x + d3.x * spd3, base_vel.y + d3.y * spd3, l3, sm0, sm1,
			Color(shade * 1.1, shade, shade * 0.97, 0.68), Color(shade * 0.5, shade * 0.5, shade * 0.55, 0.0),
			_rng.randf() * TAU, _rnd(-0.7, 0.7), 1.4, 1.6)
	# --- tumbling debris chunks ---
	if _debris_on:
		var n_db: int = maxi(1, roundi((5.0 + 4.0 * u) * _density))
		for i in n_db:
			var ang4: float = _rng.randf() * TAU
			var d4 := Vector2(cos(ang4), sin(ang4))
			var spd4: float = _rnd(55.0, 210.0) * (0.6 + 0.5 * u)
			var ds: float = _rnd(15.0, 24.0) * (0.8 + 0.4 * u)
			var dtid: int = T_DEBRIS_0 + _rng.randi_range(0, 3)
			var off4: float = r * _rnd(0.1, 0.35)
			_add(FxPool.LAYER_SMOKE, dtid, pos.x + d4.x * off4, pos.y + d4.y * off4,
				base_vel.x + d4.x * spd4, base_vel.y + d4.y * spd4, _rnd(1.4, 2.6) + 0.3 * u,
				ds, ds * 0.92, Color(1.0, 1.0, 1.0, 1.0), Color(1.0, 1.0, 1.0, 0.0),
				_rng.randf() * TAU, _rnd(-8.0, 8.0), 0.55, 1.9)
	# --- big blasts flash a light and shake the camera ---
	if u >= 1.0:
		var energy: float = clampf(0.30 + 0.38 * u, 0.0, 1.25)
		flash(pos, r * 3.6, Color(1.0, 0.70, 0.40), energy, 0.28 + 0.09 * u)
	_shake(pos, u)
	# --- sound ---
	var sname: String = "explode_s"
	if u >= 1.7:
		sname = "explode_l"
	elif u >= 0.95:
		sname = "explode_m"
	var vol: float = clampf(0.55 + 0.3 * sqrt(u), 0.5, 1.0)
	var pitch: float = clampf(1.12 - 0.10 * u, 0.72, 1.15)
	Sfx.play_at(sname, pos, vol, pitch)

## Spray of hot sparks in a cone around `normal` (full circle when `normal` is zero) with a small
## impact flash. `count` is scaled by the particle density.
func sparks(pos: Vector2, normal: Vector2, color: Color, count: int, base_vel: Vector2 = Vector2.ZERO) -> void:
	if not _enabled() or count <= 0:
		return
	var n: int = maxi(1, roundi(float(count) * _density))
	var has_dir: bool = normal.length_squared() > 0.0001
	var base_ang: float = normal.angle() if has_dir else 0.0
	var hot := Color(color.r * 2.0 + 0.45, color.g * 2.0 + 0.45, color.b * 2.0 + 0.45, 1.0)
	var cool := Color(color.r * 0.95, color.g * 0.95, color.b * 0.95, 0.0)
	_add(FxPool.LAYER_ADD, T_GLOW_HARD, pos.x, pos.y, base_vel.x, base_vel.y,
		0.075, 24.0, 46.0, hot, cool, 0.0, 0.0, 0.0, 1.2)
	for i in n:
		var ang: float = base_ang + _rnd(-0.85, 0.85) if has_dir else _rng.randf() * TAU
		var dir := Vector2(cos(ang), sin(ang))
		var spd: float = _rnd(140.0, 430.0)
		var life_s: float = _rnd(0.18, 0.48)
		var s: float = _rnd(6.0, 12.0)
		_add(FxPool.LAYER_ADD, T_SPARK, pos.x + dir.x * 3.0, pos.y + dir.y * 3.0,
			base_vel.x + dir.x * spd, base_vel.y + dir.y * spd, life_s, s, s * 0.3,
			hot, cool, ang, 0.0, 2.2, 0.85)

## Shield impact: a cyan honeycomb shimmer, an expanding ripple ring and a few sparks along the
## surface normal at `pos`.
func shield_hit(pos: Vector2, normal: Vector2, base_vel: Vector2 = Vector2.ZERO) -> void:
	if not _enabled():
		return
	var nrm: Vector2 = normal.normalized() if normal.length_squared() > 0.0001 else Vector2.UP
	var at: Vector2 = pos + nrm * 6.0
	var ang_n: float = nrm.angle()
	_add(FxPool.LAYER_ADD, T_SHIELD, at.x, at.y, base_vel.x, base_vel.y, 0.26, 70.0, 136.0,
		Color(0.75, 1.55, 2.3, 0.9), Color(0.25, 0.55, 1.1, 0.0), ang_n, _rnd(-0.5, 0.5), 0.0, 1.2)
	_add(FxPool.LAYER_ADD, T_RING, at.x, at.y, base_vel.x, base_vel.y, 0.24, 46.0, 150.0,
		Color(1.1, 1.9, 2.6, 0.85), Color(0.3, 0.7, 1.2, 0.0), 0.0, 0.0, 0.0, 1.0)
	var n: int = maxi(2, roundi(5.0 * _density))
	for i in n:
		var ang: float = ang_n + _rnd(-0.9, 0.9)
		var dir := Vector2(cos(ang), sin(ang))
		var spd: float = _rnd(110.0, 300.0)
		_add(FxPool.LAYER_ADD, T_SPARK, at.x, at.y, base_vel.x + dir.x * spd, base_vel.y + dir.y * spd,
			_rnd(0.16, 0.34), _rnd(5.0, 9.0), 2.0,
			Color(1.4, 2.2, 2.8, 0.95), Color(0.4, 0.9, 1.5, 0.0), ang, 0.0, 2.2, 0.9)

## Muzzle flash: a short streak + core glow along `dir` and a few sparks flying forward.
func muzzle(pos: Vector2, dir: Vector2, color: Color, size: float = 1.0, base_vel: Vector2 = Vector2.ZERO) -> void:
	if not _enabled():
		return
	var d: Vector2 = dir.normalized() if dir.length_squared() > 0.0001 else Vector2.RIGHT
	var ang: float = d.angle()
	var s: float = clampf(size, 0.2, 4.0)
	var hot := Color(color.r * 2.4 + 0.5, color.g * 2.4 + 0.5, color.b * 2.4 + 0.5, 1.0)
	var cool := Color(color.r * 1.2, color.g * 1.2, color.b * 1.2, 0.0)
	_add(FxPool.LAYER_ADD, T_FLARE, pos.x + d.x * 12.0 * s, pos.y + d.y * 12.0 * s,
		base_vel.x + d.x * 90.0, base_vel.y + d.y * 90.0, _rnd(0.055, 0.085),
		58.0 * s, 90.0 * s, hot, cool, ang, 0.0, 0.0, 1.0)
	_add(FxPool.LAYER_ADD, T_GLOW_HARD, pos.x + d.x * 8.0 * s, pos.y + d.y * 8.0 * s,
		base_vel.x, base_vel.y, _rnd(0.07, 0.10), 30.0 * s, 58.0 * s, hot, cool, ang, 0.0, 0.0, 1.2)
	var n: int = maxi(1, roundi((3.0 + 2.0 * s) * _density))
	for i in n:
		var a2: float = ang + _rnd(-0.35, 0.35)
		var d2 := Vector2(cos(a2), sin(a2))
		var sp: float = _rnd(190.0, 460.0) * (0.7 + 0.3 * s)
		var ss: float = _rnd(8.0, 13.0) * (0.8 + 0.3 * s)
		_add(FxPool.LAYER_ADD, T_SPARK, pos.x + d.x * 4.0, pos.y + d.y * 4.0,
			base_vel.x + d2.x * sp, base_vel.y + d2.y * sp, _rnd(0.10, 0.24), ss, ss * 0.3,
			hot, cool, a2, 0.0, 2.6, 0.85)
	if s >= 1.2:
		_add(FxPool.LAYER_SMOKE, T_SMOKE, pos.x + d.x * 12.0 * s, pos.y + d.y * 12.0 * s,
			base_vel.x + d.x * 60.0, base_vel.y + d.y * 60.0, _rnd(0.4, 0.7), 12.0 * s, 36.0 * s,
			Color(0.42, 0.42, 0.46, 0.22), Color(0.3, 0.3, 0.34, 0.0), _rng.randf() * TAU, _rnd(-0.5, 0.5), 1.2, 1.5)

## One drifting smoke puff (normal blend). `size` is the full sprite size in px at birth; the puff
## roughly doubles in size while fading out.
func smoke(pos: Vector2, vel: Vector2, size: float, color: Color = Color(0.3, 0.3, 0.32, 0.6)) -> void:
	if not _enabled():
		return
	var s: float = maxf(size, 1.0)
	_add(FxPool.LAYER_SMOKE, T_SMOKE, pos.x, pos.y, vel.x, vel.y, _rnd(0.9, 1.6), s, s * 2.3,
		color, Color(color.r * 0.5, color.g * 0.5, color.b * 0.55, 0.0),
		_rng.randf() * TAU, _rnd(-0.6, 0.6), 0.9, 1.6)

## Expanding additive shockwave ring that reaches `radius` px (bright band) after `duration` s.
func ring(pos: Vector2, radius: float, color: Color, duration: float = 0.35) -> void:
	if not _enabled():
		return
	var r: float = clampf(radius, 4.0, 6000.0)
	var d: float = maxf(duration, 0.03)
	# fx_ring's bright band sits at 0.8 of its half-size: visible radius = 0.4 * sprite size.
	_add(FxPool.LAYER_ADD, T_RING, pos.x, pos.y, 0.0, 0.0, d, r * 0.5, r * 2.5, color,
		Color(color.r * 0.6, color.g * 0.5, color.b * 0.5, 0.0), 0.0, 0.0, 0.0, 1.0)

## Jagged additive lightning bolt between two points that flickers for about 0.15 s, with a short
## light flash at the midpoint and an "arc" sound.
func lightning(from: Vector2, to: Vector2) -> void:
	if not _enabled():
		return
	if from.distance_squared_to(to) < 4.0:
		return
	var slot: int = _arc_cursor
	_arc_cursor = (_arc_cursor + 1) % MAX_ARCS
	if _arc_alive[slot] == 0:
		_arc_live += 1
	_arc_alive[slot] = 1
	_arc_a[slot] = from
	_arc_b[slot] = to
	_arc_age[slot] = 0.0
	_arc_life[slot] = ARC_LIFE
	_arc_col[slot] = ARC_COLOR
	for v in ARC_VARIANTS:
		_arc_polys[slot * ARC_VARIANTS + v] = _build_arc(from, to)
	var mid: Vector2 = (from + to) * 0.5
	var hot := Color(2.0, 2.4, 3.0, 1.0)
	var cool := Color(0.5, 0.8, 1.6, 0.0)
	# endpoint pops
	_add(FxPool.LAYER_ADD, T_GLOW_HARD, from.x, from.y, 0.0, 0.0, 0.13, 26.0, 54.0, hot, cool, 0.0, 0.0, 0.0, 1.2)
	_add(FxPool.LAYER_ADD, T_GLOW_HARD, to.x, to.y, 0.0, 0.0, 0.16, 32.0, 70.0, hot, cool, 0.0, 0.0, 0.0, 1.2)
	flash(mid, clampf(from.distance_to(to) * 0.45, 90.0, 280.0), Color(0.55, 0.75, 1.0), 0.7, 0.14)
	Sfx.play_at("arc", mid, 0.6, 1.0)

## Dynamic light flash: uses the free/weakest pooled PointLight2D (lowest remaining energy),
## fades with a squared falloff over `duration` seconds. No-op when the light pool is empty.
func flash(pos: Vector2, radius: float, color: Color, energy: float, duration: float) -> void:
	if not _enabled() or _light_nodes.is_empty():
		return
	var count: int = _light_nodes.size()
	var best: int = 0
	var best_rem: float = INF
	for i in count:
		var rem: float = _light_remaining(i)
		if rem < best_rem - 0.00001:
			best_rem = rem
			best = i
	var d: float = maxf(duration, 0.03)
	var node: PointLight2D = _light_nodes[best]
	node.position = pos
	node.color = color
	node.texture_scale = clampf(radius / _light_half, 0.02, 48.0)
	node.energy = energy
	node.visible = true
	_light_age[best] = 0.0
	_light_dur[best] = d
	_light_base[best] = energy
	_light_pos[best] = pos
	_last_flash_slot = best

## Tumbling debris chunks at `pos`: `vel` is their shared drift velocity (e.g. the ship's velocity),
## `count` is scaled by density, `color` tints the chunks. No-op when the "debris" setting is off.
func debris(pos: Vector2, vel: Vector2, count: int, color: Color = Color(1.0, 1.0, 1.0, 1.0)) -> void:
	if not _enabled() or not _debris_on or count <= 0:
		return
	var n: int = maxi(1, roundi(float(count) * _density))
	for i in n:
		var ang: float = _rng.randf() * TAU
		var d := Vector2(cos(ang), sin(ang))
		var sp: float = _rnd(45.0, 190.0)
		var sz: float = _rnd(15.0, 26.0)
		var tid: int = T_DEBRIS_0 + _rng.randi_range(0, 3)
		var off: float = _rnd(2.0, 10.0)
		_add(FxPool.LAYER_SMOKE, tid, pos.x + d.x * off, pos.y + d.y * off,
			vel.x + d.x * sp, vel.y + d.y * sp, _rnd(1.4, 2.5), sz, sz * 0.94,
			color, Color(color.r, color.g, color.b, 0.0), _rng.randf() * TAU, _rnd(-9.0, 9.0), 0.6, 1.9)

## Big blue-white warp flash: layered core glow, two expanding rings, radial streaks, a bright
## light flash and a little camera shake.
func warp_flash(pos: Vector2) -> void:
	if not _enabled():
		return
	_add(FxPool.LAYER_ADD, T_GLOW_HARD, pos.x, pos.y, 0.0, 0.0, 0.14, 55.0, 280.0,
		Color(2.6, 3.0, 3.6, 1.0), Color(0.7, 1.2, 2.2, 0.0), 0.0, 0.0, 0.0, 1.4)
	_add(FxPool.LAYER_ADD, T_GLOW, pos.x, pos.y, 0.0, 0.0, 0.42, 85.0, 470.0,
		Color(1.2, 1.75, 2.5, 0.75), Color(0.25, 0.5, 1.1, 0.0), 0.0, 0.0, 0.0, 1.2)
	_add(FxPool.LAYER_ADD, T_RING, pos.x, pos.y, 0.0, 0.0, 0.38, 40.0, 760.0,
		Color(1.7, 2.1, 2.8, 0.9), Color(0.5, 0.85, 1.7, 0.0), 0.0, 0.0, 0.0, 1.0)
	_add(FxPool.LAYER_ADD, T_RING, pos.x, pos.y, 0.0, 0.0, 0.55, 90.0, 500.0,
		Color(0.95, 1.4, 2.2, 0.5), Color(0.25, 0.45, 1.0, 0.0), 0.0, 0.0, 0.0, 1.0)
	# cross of long light streaks (flare texture rotated 0/90/45/135 degrees)
	for k in 4:
		var fa: float = float(k) * PI * 0.25
		var fl_len: float = 420.0 if (k & 1) == 0 else 300.0
		_add(FxPool.LAYER_ADD, T_FLARE, pos.x, pos.y, 0.0, 0.0, 0.20 + 0.02 * float(k & 1),
			fl_len * 0.35, fl_len, Color(1.9, 2.35, 3.1, 0.9), Color(0.45, 0.75, 1.7, 0.0), fa, 0.0, 0.0, 1.1)
	var n: int = maxi(6, roundi(18.0 * _density))
	for i in n:
		var ang: float = _rng.randf() * TAU
		var d := Vector2(cos(ang), sin(ang))
		var sp: float = _rnd(220.0, 620.0)
		var s: float = _rnd(11.0, 20.0)
		_add(FxPool.LAYER_ADD, T_SPARK, pos.x, pos.y, d.x * sp, d.y * sp, _rnd(0.3, 0.62),
			s, s * 0.3, Color(1.8, 2.3, 2.9, 0.95), Color(0.5, 0.95, 1.8, 0.0), ang, 0.0, 2.0, 0.85)
	flash(pos, 460.0, Color(0.62, 0.78, 1.0), 1.4, 0.5)
	_shake(pos, 1.5)

## Small additive glow puff (engine / projectile trail).
func trail(pos: Vector2, color: Color, size: float = 8.0) -> void:
	if not _enabled():
		return
	var s: float = maxf(size, 1.0)
	_add(FxPool.LAYER_ADD, T_GLOW, pos.x, pos.y, _rnd(-12.0, 12.0), _rnd(-12.0, 12.0),
		_rnd(0.22, 0.38), s, s * 0.25,
		Color(color.r * 1.7 + 0.12, color.g * 1.7 + 0.12, color.b * 1.7 + 0.12, color.a),
		Color(color.r * 0.7, color.g * 0.7, color.b * 0.7, 0.0), 0.0, 0.0, 1.2, 0.9)

## Kills every live particle, arc and light flash and drops pending secondary explosions.
func clear() -> void:
	if pool != null:
		pool.clear()
	_arc_live = 0
	_arc_alive.fill(0)
	_pending.clear()
	for i in _light_nodes.size():
		_light_nodes[i].visible = false
		_light_nodes[i].energy = 0.0
		_light_age[i] = 0.0
		_light_dur[i] = 0.0
		_light_base[i] = 0.0
	_was_drawing = true

# =============================================================================================
# Event wiring
# =============================================================================================

func _on_part_destroyed(data: Dictionary) -> void:
	var pv: Variant = data.get("pos")
	if not (pv is Vector2):
		return
	var pos: Vector2 = pv
	_last_part_pos = pos
	_last_part_vel = _vessel_vel(data.get("vessel"))
	_last_part_tick = Engine.get_physics_frames()

func _on_fx_explosion(data: Dictionary) -> void:
	var pv: Variant = data.get("pos")
	if not (pv is Vector2):
		return
	var pos: Vector2 = pv
	var size: float = _num(data, "size", 1.0)
	if size > 6.0:
		# Vessel.destroy_part emits the part size in pixels (32 px per cell): 64 px = 1 unit.
		size = clampf(size / 64.0, 0.35, 3.2)
	var vel: Vector2 = _vec(data, "vel", Vector2.ZERO)
	if vel == Vector2.ZERO:
		vel = _vessel_vel(data.get("vessel"))
	if vel == Vector2.ZERO and _last_part_tick == Engine.get_physics_frames() and pos.distance_squared_to(_last_part_pos) < 9.0:
		vel = _last_part_vel
	explosion(pos, size, vel)

func _on_part_damaged(data: Dictionary) -> void:
	if not _enabled():
		return
	var pv: Variant = data.get("pos")
	if not (pv is Vector2):
		return
	var pos: Vector2 = pv
	var vessel: Variant = data.get("vessel")
	var vel: Vector2 = _vec(data, "vel", _vessel_vel(vessel))
	var normal := Vector2.ZERO
	if vessel is Node2D and is_instance_valid(vessel as Object):
		var from_c: Vector2 = pos - (vessel as Node2D).global_position
		if from_c.length_squared() > 0.01:
			normal = from_c.normalized()
	if normal == Vector2.ZERO:
		normal = Vector2.RIGHT.rotated(_rng.randf() * TAU)
	var dtype: String = str(data.get("type", "kinetic"))
	var color: Color = damage_color(dtype)
	var amount: float = _num(data, "amount", 6.0)
	var shielded: bool = _flag(data, "shield", false)
	if shielded:
		shield_hit(pos, normal, vel)
		Sfx.play_at("hit_shield", pos, 0.55, clampf(1.05 - amount * 0.0015, 0.8, 1.1) + _rnd(-0.06, 0.06))
	else:
		var cnt: int = clampi(4 + int(sqrt(maxf(amount, 0.0)) * 1.6), 4, 18)
		sparks(pos, normal, color, cnt, vel)
		Sfx.play_at("hit_hull", pos, 0.5, 1.0 + _rnd(-0.08, 0.08))

func _on_vessel_destroyed(data: Dictionary) -> void:
	if not _enabled():
		return
	var v: Variant = data.get("vessel")
	if not (v is Node2D) or not is_instance_valid(v as Object):
		return
	var node: Node2D = v as Node2D
	var pos: Vector2 = node.global_position
	var vel: Vector2 = _vessel_vel(v)
	var bounds := Rect2i(0, 0, 4, 4)
	var design_v: Variant = node.get("design")
	if design_v is ShipDesign:
		var b: Rect2i = (design_v as ShipDesign).bounds()
		if b.size.x > 0 and b.size.y > 0:
			bounds = b
	var w_px: float = float(bounds.size.x * C.PART)
	var h_px: float = float(bounds.size.y * C.PART)
	var diag: float = sqrt(w_px * w_px + h_px * h_px)
	var scale: float = clampf(diag / 260.0, 0.75, 2.4)
	explosion(pos, 2.5 * scale, vel)
	# Secondary explosions across the hull, staggered over the next half second.
	var n_sec: int = clampi(int(4 + scale * 2.0), 3, 8)
	var x0: float = float(bounds.position.x) * C.PART
	var y0: float = float(bounds.position.y) * C.PART
	for i in n_sec:
		var lx: float = x0 + _rng.randf() * w_px
		var ly: float = y0 + _rng.randf() * h_px
		var wpos: Vector2 = node.global_transform * Vector2(lx, ly)
		if _pending.size() >= MAX_PENDING:
			explosion(wpos, _rnd(0.45, 0.92), vel)
		else:
			_pending.append({"t": _rnd(0.04, 0.45), "pos": wpos, "size": _rnd(0.45, 0.92), "vel": vel})

func _on_fx_muzzle(data: Dictionary) -> void:
	if not _enabled():
		return
	var pv: Variant = data.get("pos")
	if not (pv is Vector2):
		return
	var pos: Vector2 = pv
	var dir: Vector2 = _vec(data, "dir", Vector2.RIGHT)
	var color: Color = _col(data, "color", Color(1.0, 0.72, 0.36))
	var size: float = _num(data, "size", 1.0)
	var vel: Vector2 = _vec(data, "vel", _vessel_vel(data.get("vessel")))
	muzzle(pos, dir, color, size, vel)

func _on_fx_hit(data: Dictionary) -> void:
	if not _enabled():
		return
	var pv: Variant = data.get("pos")
	if not (pv is Vector2):
		return
	var pos: Vector2 = pv
	var normal: Vector2 = _vec(data, "normal", Vector2.ZERO)
	var dtype: String = str(data.get("type", ""))
	var color: Color = _col(data, "color", damage_color(dtype))
	var vel: Vector2 = _vec(data, "vel", _vessel_vel(data.get("vessel")))
	sparks(pos, normal, color, 7 + _rng.randi_range(0, 3), vel)

func _on_fx_lightning(data: Dictionary) -> void:
	if not _enabled():
		return
	var a: Variant = data.get("from")
	var b: Variant = data.get("to")
	if not (a is Vector2) or not (b is Vector2):
		return
	var from_v: Vector2 = a
	var to_v: Vector2 = b
	lightning(from_v, to_v)

# =============================================================================================
# Arc drawing (called from FxLayer._draw of the additive layer)
# =============================================================================================

func _build_arc(from: Vector2, to: Vector2) -> PackedVector2Array:
	var delta: Vector2 = to - from
	var dist: float = delta.length()
	var perp: Vector2 = Vector2(-delta.y, delta.x) / maxf(dist, 0.001)
	var segs: int = clampi(int(dist / 26.0), 4, 18)
	var amp: float = clampf(dist * 0.11, 10.0, 54.0)
	var pts := PackedVector2Array()
	pts.resize(segs + 1)
	pts[0] = from
	pts[segs] = to
	for i in range(1, segs):
		var t: float = float(i) / float(segs)
		var env: float = sin(t * PI)
		var off: float = _rnd(-1.0, 1.0) * amp * (0.35 + 0.65 * env)
		if _rng.randf() < 0.22:
			off *= 1.55
		pts[i] = from + delta * t + perp * off
	return pts

func _draw_arcs(ci: CanvasItem) -> void:
	if _arc_live <= 0:
		return
	var f: float = clampf(Engine.get_physics_interpolation_fraction(), 0.0, 1.0)
	var flicker: Array = ARC_FLICKER
	var fcount: int = flicker.size()
	for s in MAX_ARCS:
		if _arc_alive[s] == 0:
			continue
		var life_s: float = _arc_life[s]
		var age_s: float = minf(life_s, _arc_age[s] + _last_dt * f)
		var t: float = age_s / life_s
		var tick: int = int(age_s * 60.0)
		var variant: int = tick % ARC_VARIANTS
		var poly: PackedVector2Array = _arc_polys[s * ARC_VARIANTS + variant]
		if poly.size() < 2:
			continue
		var fade: float = pow(1.0 - t, 0.65)
		var k: float = fade * float(flicker[tick % fcount])
		if k <= 0.01:
			continue
		var c: Color = _arc_col[s]
		ci.draw_polyline(poly, Color(c.r * 1.6 * k, c.g * 1.6 * k, c.b * 1.7 * k, 0.45 * k), 8.0, true)
		ci.draw_polyline(poly, Color(c.r * 5.2 * k, c.g * 5.2 * k, c.b * 5.6 * k, k), 2.4, true)
		var end_col := Color(c.r * 4.6 * k, c.g * 4.6 * k, c.b * 5.0 * k, k)
		ci.draw_circle(poly[0], 4.5 * k + 1.0, end_col)
		ci.draw_circle(poly[poly.size() - 1], 4.5 * k + 1.0, end_col)

# =============================================================================================
# Helpers
# =============================================================================================

func _enabled() -> bool:
	return pool != null and pool.capacity > 0 and _density > 0.0

func _rnd(a: float, b: float) -> float:
	return _rng.randf_range(a, b)

func _add(layer_id: int, tex_id: int, x: float, y: float, nvx: float, nvy: float, life_s: float, size0: float, size1: float, c0: Color, c1: Color, rot_: float = 0.0, spin_: float = 0.0, drag_: float = 0.0, alpha_ease_: float = 1.0) -> int:
	return pool.add(layer_id, tex_id, x, y, nvx, nvy, life_s, size0, size1, c0, c1, rot_, spin_, drag_, alpha_ease_)

func _light_remaining(i: int) -> float:
	var dur: float = _light_dur[i]
	if dur <= 0.0 or _light_age[i] >= dur:
		return 0.0
	var k: float = 1.0 - _light_age[i] / dur
	return _light_base[i] * k * k

func _shake(pos: Vector2, size_units: float) -> void:
	if size_units <= 0.8:
		return
	var cam: Camera2D = Game.camera
	if cam == null or not is_instance_valid(cam) or not cam.has_method("add_trauma"):
		return
	var centre: Vector2 = _camera_center(cam)
	var dist: float = pos.distance_to(centre)
	var near: float = clampf(1.0 - dist / SHAKE_RANGE, 0.0, 1.0)
	if near <= 0.0:
		return
	var k: float = clampf((size_units - 0.8) * 0.26, 0.0, 0.65) * near
	if k > 0.004:
		cam.call("add_trauma", k)

func _camera_center(cam: Camera2D) -> Vector2:
	if cam.has_method("view_center"):
		var v: Variant = cam.call("view_center")
		if v is Vector2:
			return v
	if cam.is_inside_tree():
		return cam.get_screen_center_position()
	return cam.global_position

## Colour of the sparks for a damage type: kinetic orange, energy cyan, explosive yellow-white,
## emp violet, thermal red, collision grey; other types get sensible tints.
static func damage_color(dmg_type: String) -> Color:
	match dmg_type:
		"kinetic":
			return Color(1.0, 0.56, 0.18)
		"energy":
			return Color(0.35, 0.86, 1.0)
		"explosive":
			return Color(1.0, 0.93, 0.62)
		"emp":
			return Color(0.72, 0.48, 1.0)
		"thermal":
			return Color(1.0, 0.27, 0.16)
		"collision":
			return Color(0.68, 0.71, 0.76)
		"melee":
			return Color(1.0, 0.78, 0.68)
		"acid":
			return Color(0.6, 0.95, 0.25)
		"radiation":
			return Color(0.55, 1.0, 0.4)
		"vacuum":
			return Color(0.6, 0.8, 1.0)
		_:
			return Color(1.0, 0.82, 0.55)

static func _num(data: Dictionary, key: String, fallback: float) -> float:
	var v: Variant = data.get(key)
	if v is float or v is int:
		return float(v)
	return fallback

static func _vec(data: Dictionary, key: String, fallback: Vector2) -> Vector2:
	var v: Variant = data.get(key)
	if v is Vector2:
		return v as Vector2
	if v is Vector2i:
		return Vector2(v as Vector2i)
	return fallback

static func _col(data: Dictionary, key: String, fallback: Color) -> Color:
	var v: Variant = data.get(key)
	if v is Color:
		return v as Color
	if v is String:
		var s: String = v as String
		if s != "" and Color.html_is_valid(s):
			return Color.html(s)
	return fallback

static func _flag(data: Dictionary, key: String, fallback: bool) -> bool:
	var v: Variant = data.get(key)
	if v is bool:
		return v as bool
	if v is float or v is int:
		return float(v) != 0.0
	if v is String:
		return (v as String) != ""
	return fallback

static func _vessel_vel(v: Variant) -> Vector2:
	if v is RigidBody2D and is_instance_valid(v as Object):
		return (v as RigidBody2D).linear_velocity
	return Vector2.ZERO

# =============================================================================================
# Introspection helpers (tests / debugging)
# =============================================================================================

func capacity() -> int:
	return pool.capacity if pool != null else 0

func live_count() -> int:
	return pool.active_n if pool != null else 0

func arcs_active() -> int:
	return _arc_live

func pending_count() -> int:
	return _pending.size()

func light_count() -> int:
	return _light_nodes.size()

func active_lights() -> int:
	var n: int = 0
	for i in _light_nodes.size():
		if _light_age[i] < _light_dur[i] and _light_nodes[i].visible:
			n += 1
	return n

func light_energy(i: int) -> float:
	if i < 0 or i >= _light_nodes.size():
		return 0.0
	return _light_nodes[i].energy

func get_light(i: int) -> PointLight2D:
	if i < 0 or i >= _light_nodes.size():
		return null
	return _light_nodes[i]

func last_flash_slot() -> int:
	return _last_flash_slot

func get_world_environment() -> WorldEnvironment:
	return _world_env

func get_environment() -> Environment:
	return _environment

func count_in_layer(layer_id: int) -> int:
	var n: int = 0
	for i in pool.active_n:
		if pool.layer[pool._active[i]] == layer_id:
			n += 1
	return n

func count_texture(tex_id: int) -> int:
	var n: int = 0
	for i in pool.active_n:
		if pool.tex[pool._active[i]] == tex_id:
			n += 1
	return n

func count_near(pos: Vector2, radius: float) -> int:
	var r2: float = radius * radius
	var n: int = 0
	for i in pool.active_n:
		var s: int = pool._active[i]
		var dx: float = pool.px[s] - pos.x
		var dy: float = pool.py[s] - pos.y
		if dx * dx + dy * dy <= r2:
			n += 1
	return n

# =============================================================================================
# Procedural fallbacks (only used when the baked FX textures are missing)
# =============================================================================================

func _img_tex(img: Image) -> ImageTexture:
	return ImageTexture.create_from_image(img)

func _radial_tex(sz: int, power: float, hard: float) -> ImageTexture:
	var img := Image.create_empty(sz, sz, false, Image.FORMAT_RGBA8)
	var c: float = float(sz) * 0.5 - 0.5
	var rad: float = float(sz) * 0.5
	for y in sz:
		for x in sz:
			var dx: float = float(x) - c
			var dy: float = float(y) - c
			var r: float = sqrt(dx * dx + dy * dy) / rad
			var a: float = pow(clampf(1.0 - r, 0.0, 1.0), power)
			if hard > 0.0:
				a = clampf(a + pow(clampf(1.0 - r * 2.4, 0.0, 1.0), 2.0) * hard, 0.0, 1.0)
			img.set_pixel(x, y, Color(1.0, 1.0, 1.0, a))
	return _img_tex(img)

func _ring_tex(sz: int) -> ImageTexture:
	var img := Image.create_empty(sz, sz, false, Image.FORMAT_RGBA8)
	var c: float = float(sz) * 0.5 - 0.5
	var rad: float = float(sz) * 0.5
	for y in sz:
		for x in sz:
			var dx: float = float(x) - c
			var dy: float = float(y) - c
			var d: float = sqrt(dx * dx + dy * dy) / rad
			var a: float = exp(-pow((d - 0.80) / 0.05, 2.0)) + exp(-pow((d - 0.80) / 0.14, 2.0)) * 0.22
			img.set_pixel(x, y, Color(1.0, 0.98, 0.95, clampf(a, 0.0, 1.0)))
	return _img_tex(img)

func _spark_tex() -> ImageTexture:
	var img := Image.create_empty(16, 16, false, Image.FORMAT_RGBA8)
	for y in 16:
		for x in 16:
			var dx: float = float(x) - 7.5
			var dy: float = float(y) - 7.5
			var core: float = exp(-(dx * dx + dy * dy) / 3.2)
			var hs: float = exp(-(dx * dx) / 26.0) * exp(-(dy * dy) / 1.1)
			var vs: float = exp(-(dy * dy) / 26.0) * exp(-(dx * dx) / 1.1)
			img.set_pixel(x, y, Color(1.0, 0.95, 0.82, clampf(core + hs + vs, 0.0, 1.0)))
	return _img_tex(img)

func _smoke_tex() -> ImageTexture:
	var sz: int = 48
	var img := Image.create_empty(sz, sz, false, Image.FORMAT_RGBA8)
	var puffs: Array = [
		[Vector2(23.0, 25.0), 13.0, 0.85], [Vector2(15.0, 21.0), 8.5, 0.55],
		[Vector2(32.0, 22.0), 9.0, 0.6], [Vector2(19.0, 33.0), 9.0, 0.6],
		[Vector2(31.0, 32.0), 8.5, 0.55],
	]
	for y in sz:
		for x in sz:
			var total: float = 0.0
			for p: Array in puffs:
				var pc: Vector2 = p[0]
				var pr: float = float(p[1])
				var ddx: float = (float(x) - pc.x) / pr
				var ddy: float = (float(y) - pc.y) / pr
				var d2: float = ddx * ddx + ddy * ddy
				if d2 < 1.0:
					var w: float = 1.0 - d2
					total += w * w * float(p[2])
			var ex: float = (float(x) - float(sz) * 0.5 + 0.5) / (float(sz) * 0.5)
			var ey: float = (float(y) - float(sz) * 0.5 + 0.5) / (float(sz) * 0.5)
			var edge: float = clampf(1.0 - sqrt(ex * ex + ey * ey), 0.0, 1.0)
			var a: float = clampf(total * 0.9, 0.0, 1.0) * clampf(edge * 3.0, 0.0, 1.0)
			img.set_pixel(x, y, Color(0.86, 0.84, 0.82, a))
	return _img_tex(img)

func _flare_tex() -> ImageTexture:
	var img := Image.create_empty(64, 16, false, Image.FORMAT_RGBA8)
	for y in 16:
		for x in 64:
			var dx: float = (float(x) - 31.5) / 32.0
			var dy: float = (float(y) - 7.5) / 8.0
			var core: float = exp(-(dx * dx) / 0.015) * exp(-(dy * dy) / 0.28)
			var streak: float = exp(-(dx * dx) * 7.0) * exp(-(dy * dy) * 46.0)
			var wide: float = exp(-(dx * dx) * 2.6) * exp(-(dy * dy) * 16.0) * 0.35
			img.set_pixel(x, y, Color(1.0, 0.95, 0.85, clampf(core + streak + wide, 0.0, 1.0)))
	return _img_tex(img)

func _debris_tex(variant: int) -> ImageTexture:
	var cols: Array[Color] = [
		Color(0.62, 0.68, 0.76), Color(0.34, 0.31, 0.32), Color(0.88, 0.52, 0.24), Color(0.2, 0.44, 0.64),
	]
	var base: Color = cols[posmod(variant, cols.size())]
	var img := Image.create_empty(16, 16, false, Image.FORMAT_RGBA8)
	for y in 16:
		for x in 16:
			var dx: float = absf(float(x) - 7.5)
			var dy: float = absf(float(y) - 7.5)
			var edge: float = dx * 0.85 + dy * 1.0 + (0.9 if (x + y) % 5 == 0 else 0.0)
			if edge <= 6.4:
				var shade: float = 1.0 if y < 8 else 0.68
				img.set_pixel(x, y, Color(base.r * shade, base.g * shade, base.b * shade, 1.0))
	return _img_tex(img)

func _fallback_tex(id: int) -> Texture2D:
	match id:
		T_GLOW:
			return _radial_tex(32, 2.2, 0.0)
		T_GLOW_HARD:
			return _radial_tex(32, 2.6, 0.9)
		T_RING, T_SHIELD:
			return _ring_tex(64)
		T_SPARK:
			return _spark_tex()
		T_SMOKE:
			return _smoke_tex()
		T_FLARE:
			return _flare_tex()
		T_DEBRIS_0, T_DEBRIS_1, T_DEBRIS_2, T_DEBRIS_3:
			return _debris_tex(id - T_DEBRIS_0)
	return _radial_tex(32, 2.0, 0.0)
