extends RefCounted
## Headless tests for the FX layer (src/fx/fx.gd, fx_pool.gd, fx_layer.gd): every emitter, pool
## capacity / oldest-recycling, lifetime cleanup, Ev event wiring (with malformed payloads), the
## dynamic light pool, camera shake, quality settings + glow environment, sound selection and the
## particle simulation timing budget.

const PERF_BUDGET_MS := 1.5
const PERF_FRAMES := 200
const SETTING_KEYS: Array[String] = ["gfx_preset", "particles", "debris", "glow", "shadows"]

class ShakeCam extends Camera2D:
	var total: float = 0.0
	var calls: int = 0
	func _init() -> void:
		physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		process_callback = Camera2D.CAMERA2D_PROCESS_IDLE
	func add_trauma(amount: float) -> void:
		total += amount
		calls += 1
	func view_center() -> Vector2:
		return global_position

var _saved: Dictionary = {}

func run(t: TestCtx) -> void:
	await t.step(1)
	_save_settings()
	_set_settings({"gfx_preset": "High", "particles": 1.0, "debris": true, "glow": true, "shadows": true})
	await _test_quality_and_zero(t)
	await _test_emitters(t)
	await _test_capacity_and_recycling(t)
	await _test_lifetime_cleanup(t)
	await _test_events(t)
	await _test_lights(t)
	await _test_shake(t)
	await _test_glow_and_settings(t)
	await _test_sound_selection(t)
	await _test_performance(t)
	_restore_settings()
	await t.step(2)

# --- helpers ---------------------------------------------------------------------------------

func _spawn_fx(t: TestCtx) -> Fx:
	var fx := Fx.new()
	fx.name = "FxTest"
	t.tree.root.add_child(fx)
	return fx

func _free_fx(t: TestCtx, fx: Fx) -> void:
	if fx != null and is_instance_valid(fx):
		fx.queue_free()
	await t.step(2)

func _save_settings() -> void:
	for k in SETTING_KEYS:
		_saved[k] = Settings.get_value(k)

func _restore_settings() -> void:
	for k in SETTING_KEYS:
		Settings.set_value(k, _saved[k], false)
	Ev.emit("settings_changed", {})

func _set_settings(vals: Dictionary) -> void:
	for k: String in vals:
		Settings.set_value(k, vals[k], false)
	Ev.emit("settings_changed", {})

func _slot_with_tex(fx: Fx, tex_id: int) -> int:
	for i in fx.pool.active_n:
		var s: int = fx.pool.active_slot(i)
		if fx.pool.tex[s] == tex_id:
			return s
	return -1

func _voices_has(sound: String) -> bool:
	for n in Sfx.debug_voice_names():
		if str(n) == sound:
			return true
	return false

# --- 1. quality presets and zero-density no-op -----------------------------------------------

func _test_quality_and_zero(t: TestCtx) -> void:
	var fx := _spawn_fx(t)
	t.eq(fx.capacity(), 3000, "High preset with density 1 gives 3000 particle capacity")
	t.eq(fx.light_count(), 8, "High preset gives 8 dynamic lights")
	t.ok(fx.is_physics_processing(), "Fx simulates while it has capacity")
	# density 0: everything off and cost-free
	_set_settings({"particles": 0.0})
	t.eq(fx.capacity(), 0, "density 0 drops capacity to 0")
	t.ok(not fx.is_physics_processing() and not fx.is_processing(), "zero capacity disables both processes")
	fx.explosion(Vector2(10, 10), 2.5)
	fx.sparks(Vector2(10, 10), Vector2.RIGHT, Color.WHITE, 20)
	fx.shield_hit(Vector2(10, 10), Vector2.UP)
	fx.muzzle(Vector2(10, 10), Vector2.RIGHT, Color.WHITE, 1.0)
	fx.smoke(Vector2(10, 10), Vector2.ZERO, 30.0, Color.GRAY)
	fx.ring(Vector2(10, 10), 100.0, Color.WHITE, 0.3)
	fx.lightning(Vector2.ZERO, Vector2(200, 0))
	fx.flash(Vector2(10, 10), 200.0, Color.WHITE, 2.0, 0.5)
	fx.debris(Vector2(10, 10), Vector2.ZERO, 10, Color.WHITE)
	fx.warp_flash(Vector2(10, 10))
	fx.trail(Vector2(10, 10), Color.WHITE, 8.0)
	t.eq(fx.live_count(), 0, "density 0: emitters spawn no particles")
	t.eq(fx.arcs_active(), 0, "density 0: no lightning arcs")
	t.eq(fx.active_lights(), 0, "density 0: no light flashes")
	t.eq(fx.pending_count(), 0, "density 0: nothing pending")
	Ev.emit("fx_explosion", {"pos": Vector2.ZERO, "size": 128.0})
	Ev.emit("part_damaged", {"pos": Vector2.ZERO, "type": "kinetic", "amount": 10.0})
	Ev.emit("vessel_destroyed", {"vessel": null})
	t.eq(fx.live_count(), 0, "density 0: events spawn no particles")
	t.eq(fx.active_lights(), 0, "density 0: events flash no lights")
	# preset table -> capacity and light pool
	var rows: Array = [["Low", 600, 0], ["Medium", 1500, 4], ["High", 3000, 8], ["Ultra", 5000, 12]]
	for row: Array in rows:
		_set_settings({"gfx_preset": row[0], "particles": 1.0})
		t.eq(fx.capacity(), row[1], "%s preset capacity" % row[0])
		t.eq(fx.light_count(), row[2], "%s preset light pool" % row[0])
	_set_settings({"gfx_preset": "High", "particles": 0.5})
	t.eq(fx.capacity(), 1500, "High preset at density 0.5 gives 1500 capacity")
	t.ok(fx.is_physics_processing() and fx.is_processing(), "processing resumes with capacity")
	_set_settings({"gfx_preset": "High", "particles": 1.0})
	t.eq(fx.capacity(), 3000, "restored High density 1 capacity")
	await _free_fx(t, fx)

# --- 2. every emitter ------------------------------------------------------------------------

func _test_emitters(t: TestCtx) -> void:
	var fx := _spawn_fx(t)
	var c := Vector2(100.0, 50.0)
	# explosion
	fx.explosion(c, 0.6)
	t.gt(float(fx.live_count()), 0.0, "explosion(0.6) spawns particles")
	t.gt(float(fx.count_in_layer(FxPool.LAYER_SMOKE)), 0.0, "explosion spawns smoke/debris on the normal-blend layer")
	t.gt(float(fx.count_in_layer(FxPool.LAYER_ADD)), 0.0, "explosion spawns fire on the additive layer")
	t.gt(float(fx.count_texture(Fx.T_GLOW_HARD)), 0.0, "explosion has a white-hot core flash")
	t.gt(float(fx.count_texture(Fx.T_RING)), 0.0, "explosion has a shockwave ring")
	t.gt(float(fx.count_texture(Fx.T_SPARK)), 0.0, "explosion has sparks")
	t.ok(fx.count_texture(Fx.T_DEBRIS_0) + fx.count_texture(Fx.T_DEBRIS_1) + fx.count_texture(Fx.T_DEBRIS_2) + fx.count_texture(Fx.T_DEBRIS_3) > 0, "explosion spawns debris chunks when debris is on")
	t.eq(fx.active_lights(), 0, "small explosion throws no light flash")
	fx.clear()
	fx.explosion(c, 2.5)
	t.eq(fx.active_lights(), 1, "big explosion throws one light flash")
	await t.step(1)
	# sparks
	fx.clear()
	var before := fx.live_count()
	fx.sparks(Vector2(20, 20), Vector2.RIGHT, Color(1.0, 0.6, 0.2), 10)
	t.eq(fx.live_count(), before + 11, "sparks(10) spawns an impact flash + 10 sparks")
	t.eq(fx.count_texture(Fx.T_SPARK), 10, "sparks use the spark texture")
	fx.sparks(Vector2(20, 20), Vector2.ZERO, Color.WHITE, 0)
	t.eq(fx.live_count(), before + 11, "sparks with count 0 is a no-op")
	# shield hit
	fx.clear()
	fx.shield_hit(Vector2(30, 40), Vector2.UP)
	t.gt(float(fx.live_count()), 0.0, "shield_hit spawns particles")
	t.gt(float(fx.count_texture(Fx.T_SHIELD)), 0.0, "shield_hit spawns the honeycomb shimmer")
	t.gt(float(fx.count_texture(Fx.T_RING)), 0.0, "shield_hit spawns a ripple ring")
	# muzzle
	fx.clear()
	fx.muzzle(Vector2(60, 10), Vector2.RIGHT, Color(1.0, 0.65, 0.25), 1.2)
	t.gt(float(fx.live_count()), 0.0, "muzzle spawns particles")
	t.gt(float(fx.count_texture(Fx.T_FLARE)), 0.0, "muzzle spawns a flare streak")
	t.gt(float(fx.count_texture(Fx.T_SPARK)), 0.0, "muzzle spawns sparks")
	# smoke
	fx.clear()
	fx.smoke(Vector2(5, 5), Vector2(20, 0), 40.0, Color(0.3, 0.3, 0.32, 0.6))
	t.eq(fx.live_count(), 1, "smoke spawns one puff")
	t.eq(fx.count_in_layer(FxPool.LAYER_SMOKE), 1, "smoke draws on the normal-blend layer")
	# ring
	fx.clear()
	fx.ring(Vector2(0, 0), 120.0, Color(1.5, 1.2, 0.8, 0.9), 0.4)
	t.eq(fx.live_count(), 1, "ring spawns one ring")
	t.eq(fx.count_texture(Fx.T_RING), 1, "ring uses the ring texture")
	# lightning
	fx.clear()
	fx.lightning(Vector2(0, 0), Vector2(300, 40))
	t.eq(fx.arcs_active(), 1, "lightning spawns one arc")
	t.gt(float(fx.live_count()), 0.0, "lightning spawns endpoint glows")
	# flash
	fx.clear()
	fx.flash(Vector2(10, 10), 200.0, Color(1.0, 0.7, 0.4), 1.4, 0.5)
	t.eq(fx.active_lights(), 1, "flash lights a pooled light")
	t.gt(fx.light_energy(fx.last_flash_slot()), 0.0, "flashed light has positive energy")
	# debris
	fx.clear()
	fx.debris(Vector2(7, 9), Vector2(30, 0), 8, Color(0.9, 0.95, 1.0))
	t.eq(fx.live_count(), 8, "debris(8) spawns 8 chunks")
	t.eq(fx.count_in_layer(FxPool.LAYER_SMOKE), 8, "debris draws on the normal-blend layer")
	fx.debris(Vector2(7, 9), Vector2.ZERO, 0, Color.WHITE)
	t.eq(fx.live_count(), 8, "debris with count 0 is a no-op")
	# warp flash
	fx.clear()
	fx.warp_flash(Vector2(-40, 20))
	t.gt(float(fx.live_count()), 0.0, "warp_flash spawns particles")
	t.gt(float(fx.active_lights()), 0.0, "warp_flash flashes a light")
	t.gt(float(fx.count_texture(Fx.T_RING)), 0.0, "warp_flash spawns rings")
	# trail
	fx.clear()
	fx.trail(Vector2(3, 4), Color(0.4, 0.8, 1.0), 8.0)
	t.eq(fx.live_count(), 1, "trail spawns one puff")
	t.eq(fx.count_near(Vector2(3, 4), 0.01), 1, "trail puff starts at the emitter position")
	# debris toggle off: debris() is a no-op, explosions lose their chunks
	_set_settings({"debris": false})
	fx.clear()
	fx.debris(Vector2(0, 0), Vector2.ZERO, 12, Color.WHITE)
	t.eq(fx.live_count(), 0, "debris setting off: debris() spawns nothing")
	fx.explosion(c, 1.5)
	var debris_chunks: int = fx.count_texture(Fx.T_DEBRIS_0) + fx.count_texture(Fx.T_DEBRIS_1) + fx.count_texture(Fx.T_DEBRIS_2) + fx.count_texture(Fx.T_DEBRIS_3)
	t.eq(debris_chunks, 0, "debris setting off: explosions spawn no debris chunks")
	t.gt(float(fx.live_count()), 0.0, "debris setting off: explosions still spawn fire/smoke")
	_set_settings({"debris": true})
	# edge sizes are clamped and never error
	fx.clear()
	fx.explosion(c, 0.0)
	fx.explosion(c, 999.0)
	fx.ring(c, 0.0, Color.WHITE, 0.0)
	fx.muzzle(c, Vector2.ZERO, Color.WHITE, 0.0)
	fx.sparks(c, Vector2.ZERO, Color.WHITE, -3)
	fx.debris(c, Vector2.ZERO, -1, Color.WHITE)
	t.ok(fx.live_count() > 0 and fx.live_count() <= fx.capacity(), "clamped edge-case calls run and stay within capacity")
	await _free_fx(t, fx)

# --- 3. capacity and oldest recycling --------------------------------------------------------

func _test_capacity_and_recycling(t: TestCtx) -> void:
	var fx := _spawn_fx(t)
	t.eq(fx.capacity(), 3000, "capacity 3000 at High density 1")
	var p_old := Vector2(77777.0, 66666.0)
	var p_keep := Vector2(-77777.0, -66666.0)
	fx.trail(p_old, Color.WHITE, 8.0)
	fx.trail(p_keep, Color.WHITE, 8.0)
	t.eq(fx.live_count(), 2, "two trails live")
	t.eq(fx.count_near(p_old, 1.0), 1, "first particle present at its position")
	for i in 2998:
		fx.trail(Vector2.ZERO, Color.WHITE, 2.0)
	t.eq(fx.live_count(), 3000, "pool fills to exactly capacity")
	t.eq(fx.count_near(p_old, 1.0), 1, "oldest particle still present when the pool is exactly full")
	fx.trail(Vector2.ZERO, Color.WHITE, 2.0)
	t.eq(fx.live_count(), 3000, "one more emit keeps the pool at capacity")
	t.eq(fx.count_near(p_old, 1.0), 0, "overflow recycles the oldest particle")
	t.eq(fx.count_near(p_keep, 1.0), 1, "the second oldest survives the overflow")
	# heavy overdraw with explosions never exceeds capacity
	for i in 250:
		fx.explosion(Vector2(float(i) * 7.0, 30.0), 2.5)
		if fx.live_count() > fx.capacity():
			break
	t.eq(fx.live_count(), 3000, "pool still exactly at capacity after 250 explosions")
	t.ok(fx.live_count() <= fx.capacity(), "live count never exceeds capacity")
	await _free_fx(t, fx)

# --- 4. lifetime cleanup ---------------------------------------------------------------------

func _test_lifetime_cleanup(t: TestCtx) -> void:
	var fx := _spawn_fx(t)
	fx.explosion(Vector2(40, 40), 2.5)
	fx.explosion(Vector2(300, -20), 0.6)
	fx.warp_flash(Vector2(-100, 60))
	fx.debris(Vector2(10, 10), Vector2(20, 0), 10, Color.WHITE)
	fx.smoke(Vector2(10, 10), Vector2.ZERO, 40.0, Color(0.3, 0.3, 0.3, 0.6))
	fx.sparks(Vector2(0, 0), Vector2.UP, Color(1, 0.5, 0.2), 12)
	fx.lightning(Vector2(0, 0), Vector2(400, 100))
	fx.flash(Vector2(0, 0), 300.0, Color.WHITE, 1.5, 0.4)
	t.gt(float(fx.live_count()), 0.0, "effects live after emitting")
	t.gt(float(fx.arcs_active()), 0.0, "lightning arc live")
	t.gt(float(fx.active_lights()), 0.0, "light flash live")
	await t.step(60)
	t.eq(fx.arcs_active(), 0, "lightning arc expires after ~0.15 s")
	await t.step(420)
	t.eq(fx.live_count(), 0, "all particles die after their lifetime")
	t.eq(fx.active_lights(), 0, "light flashes expire")
	for i in fx.light_count():
		var l := fx.get_light(i)
		t.ok(l != null and not l.visible and l.energy == 0.0, "expired light %d is off" % i)
	# the pool is still usable after everything died
	fx.trail(Vector2(1, 2), Color.WHITE, 5.0)
	t.eq(fx.live_count(), 1, "pool accepts particles after full cleanup")
	t.eq(fx.count_near(Vector2(1, 2), 0.01), 1, "new particle starts at the emitted position")
	await t.step(1)
	t.eq(fx.live_count(), 1, "particle still alive on the next tick")
	await _free_fx(t, fx)

# --- 5. events -------------------------------------------------------------------------------

func _test_events(t: TestCtx) -> void:
	var fx := _spawn_fx(t)
	# fx_explosion: pixel size conversion (32 px part = 0.5 units -> no light, 128 px = 2 units -> light)
	Ev.emit("fx_explosion", {"pos": Vector2(50, 60), "size": 32.0})
	t.gt(float(fx.live_count()), 0.0, "fx_explosion spawns particles")
	t.eq(fx.active_lights(), 0, "small part explosion (32 px) throws no light flash")
	fx.clear()
	Ev.emit("fx_explosion", {"pos": Vector2(50, 60), "size": 128.0})
	t.gt(float(fx.active_lights()), 0.0, "big fx_explosion (128 px = 2 units) flashes a light")
	fx.clear()
	# part_damaged: coloured sparks, shield ripple only when shield absorbed
	Ev.emit("part_damaged", {"vessel": null, "uid": 1, "pos": Vector2(10, 10), "amount": 8.0, "type": "kinetic", "shield": false})
	t.gt(float(fx.live_count()), 0.0, "part_damaged spawns sparks")
	t.eq(fx.count_texture(Fx.T_SHIELD), 0, "unshielded hit spawns no shield ripple")
	fx.clear()
	Ev.emit("part_damaged", {"vessel": null, "uid": 1, "pos": Vector2(10, 10), "amount": 8.0, "type": "energy", "shield": true})
	t.gt(float(fx.live_count()), 0.0, "shielded part_damaged spawns ripple particles")
	t.gt(float(fx.count_texture(Fx.T_SHIELD)), 0.0, "shielded hit spawns the honeycomb shimmer")
	t.gt(float(fx.count_texture(Fx.T_RING)), 0.0, "shielded hit spawns the ripple ring")
	for dtype: String in ["kinetic", "energy", "explosive", "emp", "thermal", "collision", "unknown_type"]:
		fx.clear()
		Ev.emit("part_damaged", {"pos": Vector2(5, 5), "amount": 4.0, "type": dtype})
		t.gt(float(fx.live_count()), 0.0, "part_damaged type '%s' spawns particles" % dtype)
	# damage colour mapping
	var expect := {
		"kinetic": Color(1.0, 0.56, 0.18), "energy": Color(0.35, 0.86, 1.0),
		"explosive": Color(1.0, 0.93, 0.62), "emp": Color(0.72, 0.48, 1.0),
		"thermal": Color(1.0, 0.27, 0.16), "collision": Color(0.68, 0.71, 0.76),
	}
	for k: String in expect:
		t.eq(Fx.damage_color(k), expect[k], "damage_color(%s)" % k)
	# sparks really are tinted by the damage type
	fx.clear()
	Ev.emit("part_damaged", {"pos": Vector2.ZERO, "amount": 4.0, "type": "thermal"})
	var si := _slot_with_tex(fx, Fx.T_SPARK)
	t.ok(si >= 0, "thermal hit spawns sparks")
	if si >= 0:
		t.gt(fx.pool.r0[si], fx.pool.b0[si], "thermal sparks are red-hot")
	fx.clear()
	Ev.emit("part_damaged", {"pos": Vector2.ZERO, "amount": 4.0, "type": "energy"})
	si = _slot_with_tex(fx, Fx.T_SPARK)
	t.ok(si >= 0, "energy hit spawns sparks")
	if si >= 0:
		t.gt(fx.pool.b0[si], fx.pool.r0[si], "energy sparks are cyan")
	# fx_muzzle
	fx.clear()
	Ev.emit("fx_muzzle", {"pos": Vector2(10, 10), "dir": Vector2.RIGHT, "color": Color(1.0, 0.6, 0.2), "size": 1.2})
	t.gt(float(fx.live_count()), 0.0, "fx_muzzle spawns particles")
	t.gt(float(fx.count_texture(Fx.T_FLARE)), 0.0, "fx_muzzle spawns a muzzle flare")
	# fx_hit
	fx.clear()
	Ev.emit("fx_hit", {"pos": Vector2(10, 10), "normal": Vector2.UP, "type": "kinetic", "color": Color(1.0, 0.5, 0.2)})
	t.gt(float(fx.live_count()), 0.0, "fx_hit spawns sparks")
	fx.clear()
	Ev.emit("fx_hit", {"pos": Vector2(10, 10), "normal": Vector2.UP, "type": "thermal"})
	t.gt(float(fx.live_count()), 0.0, "fx_hit colours sparks from the damage type when no colour is given")
	# fx_lightning
	fx.clear()
	Ev.emit("fx_lightning", {"from": Vector2(0, 0), "to": Vector2(300, 20)})
	t.eq(fx.arcs_active(), 1, "fx_lightning spawns one arc")
	t.gt(float(fx.live_count()), 0.0, "fx_lightning spawns endpoint glows")
	# unknown events are ignored
	fx.clear()
	Ev.emit("fx_totally_unknown", {"x": 1})
	Ev.emit("toast", {"text": "hi"})
	t.eq(fx.live_count(), 0, "unknown events spawn nothing")
	# malformed payloads with missing / wrong fields are ignored without errors
	var bad_payloads: Array = [
		["fx_explosion", {}], ["fx_explosion", {"pos": "nope"}],
		["part_damaged", {}], ["part_damaged", {"pos": 5}],
		["part_destroyed", {}], ["part_destroyed", {"pos": "x"}],
		["vessel_destroyed", {}], ["vessel_destroyed", {"vessel": null}], ["vessel_destroyed", {"vessel": "ship"}],
		["fx_muzzle", {}], ["fx_muzzle", {"pos": null}],
		["fx_hit", {}], ["fx_hit", {"pos": "x"}],
		["fx_lightning", {}], ["fx_lightning", {"from": Vector2.ZERO}], ["fx_lightning", {"from": "a", "to": "b"}],
	]
	for pair: Array in bad_payloads:
		Ev.emit(pair[0], pair[1])
	t.eq(fx.live_count(), 0, "malformed events spawn nothing")
	t.eq(fx.arcs_active(), 0, "malformed lightning spawns no arc")
	t.eq(fx.pending_count(), 0, "malformed vessel_destroyed queues nothing")
	# tolerant payloads (invalid optional fields fall back to defaults)
	fx.clear()
	Ev.emit("fx_explosion", {"pos": Vector2.ONE, "size": "big"})
	Ev.emit("fx_hit", {"pos": Vector2.ZERO, "normal": "up", "color": 3, "type": 7})
	Ev.emit("part_damaged", {"pos": Vector2.ZERO, "amount": "lots", "type": 9, "shield": "yes"})
	t.gt(float(fx.live_count()), 0.0, "payloads with invalid optional fields still run with defaults")
	# Real vessel events: breaking a part emits part_damaged + part_destroyed + fx_explosion.
	var world := Node2D.new()
	world.name = "FxVesselWorld"
	t.tree.root.add_child(world)
	var v := Vessel.new()
	world.add_child(v)
	v.setup(ExampleDesigns.starter_ship(), {"pos": Vector2(400.0, 250.0), "team": C.TEAM_PIRATE})
	await t.step(2)
	fx.clear()
	var cores: Array[int] = v.design.core_uids()
	var target_uid: int = 0
	for uid_v: Variant in v.design.parts:
		if not cores.has(int(uid_v)):
			target_uid = int(uid_v)
			break
	t.ok(target_uid != 0, "starter ship has a non-core part to break")
	if target_uid != 0:
		v.shield = 0.0
		v.damage_part(target_uid, 100000.0, "kinetic", v.part_world_pos(target_uid))
		t.gt(float(fx.live_count()), 0.0, "breaking a part spawns hit sparks and a part explosion from real vessel events")
		t.gt(float(fx.count_texture(Fx.T_SPARK)), 0.0, "part_damaged from Vessel spawns sparks")
	fx.clear()
	# vessel_destroyed with a real vessel: big blast, light, shake, secondary hull explosions
	Ev.emit("vessel_destroyed", {"vessel": v})
	t.gt(float(fx.live_count()), 0.0, "vessel_destroyed spawns a big explosion")
	t.gt(float(fx.active_lights()), 0.0, "vessel_destroyed flashes a light")
	t.gt(float(fx.pending_count()), 0.0, "vessel_destroyed queues secondary hull explosions")
	var live_after_primary := fx.live_count()
	await t.step(40)
	t.eq(fx.pending_count(), 0, "secondary hull explosions all fire within ~0.45 s")
	t.gt(float(fx.live_count()), float(live_after_primary), "secondary hull explosions add particles")
	world.queue_free()
	await t.step(2)
	await _free_fx(t, fx)

# --- 6. dynamic light pool -------------------------------------------------------------------

func _test_lights(t: TestCtx) -> void:
	var fx := _spawn_fx(t)
	t.eq(fx.light_count(), 8, "High preset: 8-light pool")
	for i in 8:
		var l := fx.get_light(i)
		t.ok(l != null and l is PointLight2D, "light %d is a PointLight2D" % i)
		t.ok(l != null and l.texture != null, "light %d has a texture" % i)
		t.ok(l != null and l.shadow_enabled, "light %d casts shadows when shadows setting is on" % i)
	# fill the pool
	for i in 8:
		fx.flash(Vector2(float(i) * 100.0, 0.0), 120.0, Color.WHITE, 1.0, 2.0)
	t.eq(fx.active_lights(), 8, "8 flashes fill all 8 lights")
	for i in 8:
		t.ok(fx.get_light(i).position.is_equal_approx(Vector2(float(i) * 100.0, 0.0)), "flash %d landed in light %d" % [i, i])
	# pool is full: the light with the lowest remaining energy is recycled
	await t.step(6)
	var e_before: float = fx.light_energy(3)
	fx.flash(Vector2(999.0, 888.0), 150.0, Color(1.0, 0.5, 0.2), 1.0, 0.5)
	t.eq(fx.light_count(), 8, "light pool size never changes on flash")
	t.eq(fx.last_flash_slot(), 0, "full pool reuses the light with the lowest remaining energy")
	t.ok(fx.get_light(0).position.is_equal_approx(Vector2(999.0, 888.0)), "recycled light moved to the new position")
	await t.step(2)
	t.ok(fx.light_energy(3) < e_before, "other lights keep decaying")
	# free lights are preferred over active ones
	fx.clear()
	t.eq(fx.active_lights(), 0, "clear turns all lights off")
	fx.flash(Vector2(5.0, 5.0), 100.0, Color.WHITE, 1.0, 1.0)
	t.eq(fx.last_flash_slot(), 0, "free light 0 chosen first")
	fx.flash(Vector2(6.0, 6.0), 100.0, Color.WHITE, 1.0, 1.0)
	t.eq(fx.last_flash_slot(), 1, "next free light used while light 0 is active")
	# energy decays and expires
	var e0: float = fx.light_energy(0)
	await t.step(15)
	var e1: float = fx.light_energy(0)
	t.ok(e1 < e0 and e1 > 0.0, "light energy decays over time")
	await t.step(60)
	t.eq(fx.active_lights(), 0, "flashes expire after their duration")
	# light pool per preset + shadow toggle
	_set_settings({"gfx_preset": "Medium", "shadows": true, "particles": 1.0})
	t.eq(fx.light_count(), 4, "Medium preset: 4 lights")
	_set_settings({"shadows": false})
	for i in 4:
		t.ok(not fx.get_light(i).shadow_enabled, "shadows off disables light shadows (%d)" % i)
	_set_settings({"gfx_preset": "Ultra", "shadows": true})
	t.eq(fx.light_count(), 12, "Ultra preset: 12 lights")
	_set_settings({"gfx_preset": "Low"})
	t.eq(fx.light_count(), 0, "Low preset: no lights")
	fx.flash(Vector2(10, 10), 100.0, Color.WHITE, 1.0, 1.0)
	t.eq(fx.active_lights(), 0, "Low preset flash is a no-op")
	_set_settings({"gfx_preset": "High", "shadows": true, "particles": 1.0})
	await _free_fx(t, fx)

# --- 7. screen shake -------------------------------------------------------------------------

func _test_shake(t: TestCtx) -> void:
	var fx := _spawn_fx(t)
	var prev_cam: Camera2D = Game.camera
	var cam := ShakeCam.new()
	cam.name = "FxShakeCam"
	t.tree.root.add_child(cam)
	cam.global_position = Vector2.ZERO
	Game.camera = cam
	fx.explosion(Vector2(120.0, 0.0), 2.5)
	t.gt(float(cam.calls), 0.0, "big explosion at camera centre requests shake")
	t.gt(cam.total, 0.1, "trauma amount is meaningful")
	var k_centre: float = cam.total
	cam.total = 0.0
	cam.calls = 0
	fx.explosion(Vector2(900.0, 0.0), 2.5)
	var k_mid: float = cam.total
	t.gt(k_mid, 0.0, "explosion near the camera still shakes")
	t.lt(k_mid, k_centre, "trauma falls off with distance from the camera centre")
	cam.total = 0.0
	cam.calls = 0
	fx.explosion(Vector2(9000.0, 0.0), 2.5)
	t.eq(cam.calls, 0, "far explosion requests no shake")
	fx.explosion(Vector2(50.0, 0.0), 0.6)
	t.eq(cam.calls, 0, "small part explosion requests no shake")
	cam.total = 0.0
	cam.calls = 0
	fx.explosion(Vector2(50.0, 0.0), 1.2)
	var k_small: float = cam.total
	t.gt(k_small, 0.0, "medium-big explosion shakes")
	t.lt(k_small, k_centre, "trauma scales with explosion size")
	cam.total = 0.0
	cam.calls = 0
	fx.warp_flash(Vector2.ZERO)
	t.gt(cam.total, 0.0, "warp_flash shakes the camera")
	# cameras without add_trauma and a missing camera are tolerated
	var plain := Camera2D.new()
	plain.name = "FxPlainCam"
	plain.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	plain.process_callback = Camera2D.CAMERA2D_PROCESS_IDLE
	t.tree.root.add_child(plain)
	Game.camera = plain
	fx.explosion(Vector2.ZERO, 2.5)
	t.ok(true, "explosion with a plain Camera2D does not error")
	Game.camera = null
	fx.explosion(Vector2.ZERO, 2.5)
	t.ok(true, "explosion with no camera does not error")
	Game.camera = prev_cam
	plain.queue_free()
	cam.queue_free()
	await t.step(2)
	await _free_fx(t, fx)

# --- 8. glow environment and settings --------------------------------------------------------

func _test_glow_and_settings(t: TestCtx) -> void:
	var fx := _spawn_fx(t)
	var we := fx.get_world_environment()
	t.ok(we != null and we is WorldEnvironment, "Fx creates a WorldEnvironment")
	t.eq(we.get_parent(), fx, "WorldEnvironment lives inside the world viewport with Fx")
	var env := fx.get_environment()
	t.ok(env != null, "glow environment exists")
	if env != null:
		t.ok(env.glow_enabled, "glow is on when the glow setting is on")
		t.eq(env.background_mode, Environment.BG_CANVAS, "environment uses canvas background for 2D glow")
		t.approx(env.glow_hdr_threshold, 1.0, 0.25, "HDR glow threshold is about 1.0")
		t.eq(env.glow_blend_mode, Environment.GLOW_BLEND_MODE_ADDITIVE, "glow blends additively (soft bloom)")
		t.gt(env.glow_bloom, 0.0, "glow bloom is enabled")
	_set_settings({"glow": false})
	t.ok(env != null and not env.glow_enabled, "settings toggle turns glow off")
	_set_settings({"glow": true})
	t.ok(env != null and env.glow_enabled, "settings toggle turns glow back on")
	# shrinking the pool on a preset change drops particles above the new capacity
	for i in 200:
		fx.trail(Vector2(float(i), 0.0), Color.WHITE, 4.0)
	t.eq(fx.live_count(), 200, "200 live particles at High")
	_set_settings({"gfx_preset": "Low", "particles": 1.0})
	t.eq(fx.capacity(), 600, "Low preset capacity 600")
	t.ok(fx.live_count() <= 600, "live particles fit the new capacity")
	_set_settings({"particles": 0.0})
	t.eq(fx.capacity(), 0, "density 0 -> capacity 0")
	t.eq(fx.live_count(), 0, "shrinking to zero clears the pool")
	_set_settings({"gfx_preset": "High", "particles": 1.0, "glow": true})
	t.eq(fx.capacity(), 3000, "back to High capacity 3000")
	t.ok(fx.is_physics_processing(), "simulation resumes")
	await _free_fx(t, fx)

# --- 9. sound selection ----------------------------------------------------------------------

func _test_sound_selection(t: TestCtx) -> void:
	var fx := _spawn_fx(t)
	Sfx.stop_all()
	await t.step(1)
	fx.explosion(Vector2.ZERO, 0.5)
	t.ok(_voices_has("explode_s"), "small explosion plays explode_s")
	Sfx.stop_all()
	fx.explosion(Vector2.ZERO, 1.2)
	t.ok(_voices_has("explode_m"), "medium explosion plays explode_m")
	Sfx.stop_all()
	fx.explosion(Vector2.ZERO, 2.5)
	t.ok(_voices_has("explode_l"), "big explosion plays explode_l")
	Sfx.stop_all()
	Ev.emit("part_damaged", {"pos": Vector2.ZERO, "type": "kinetic", "amount": 5.0, "shield": false})
	t.ok(_voices_has("hit_hull"), "unshielded part hit plays hit_hull")
	Sfx.stop_all()
	Ev.emit("part_damaged", {"pos": Vector2.ZERO, "type": "energy", "amount": 5.0, "shield": true})
	t.ok(_voices_has("hit_shield"), "shielded part hit plays hit_shield")
	Sfx.stop_all()
	fx.lightning(Vector2.ZERO, Vector2(300.0, 0.0))
	t.ok(_voices_has("arc"), "lightning plays arc")
	Sfx.stop_all()
	await _free_fx(t, fx)

# --- 10. performance -------------------------------------------------------------------------

func _test_performance(t: TestCtx) -> void:
	var fx := _spawn_fx(t)
	t.eq(fx.capacity(), 3000, "performance test runs at 3000 capacity")
	fx.set_physics_process(false)
	fx.set_process(false)
	fx.clear()
	# Fill with a representative mix of additive and normal-blend particles with long lives, so
	# exactly 3000 particles stay live for the whole measurement.
	for i in 3000:
		var add_side: bool = (i & 1) == 0
		var layer_id: int = FxPool.LAYER_ADD if add_side else FxPool.LAYER_SMOKE
		var tex_id: int = Fx.T_GLOW if add_side else Fx.T_SMOKE
		fx.pool.add(layer_id, tex_id, float(i % 100), float(i / 100), 40.0, -25.0, 100.0, 24.0, 48.0,
			Color(1.6, 0.9, 0.4, 0.9), Color(0.4, 0.1, 0.05, 0.0), float(i) * 0.1, 1.5, 1.4, 1.2)
	t.eq(fx.live_count(), 3000, "benchmark pool has exactly 3000 live particles")
	var dt: float = 1.0 / 60.0
	for i in 30:
		fx._physics_process(dt)
	var t0: int = Time.get_ticks_usec()
	for i in PERF_FRAMES:
		fx._physics_process(dt)
	var elapsed_us: int = Time.get_ticks_usec() - t0
	var ms_per_frame: float = float(elapsed_us) / 1000.0 / float(PERF_FRAMES)
	print("   FX timing: %d live particles -> %.3f ms/frame script time (%d frames in %.1f ms)" % [
		fx.live_count(), ms_per_frame, PERF_FRAMES, float(elapsed_us) / 1000.0])
	t.eq(fx.live_count(), 3000, "all 3000 particles stay live during the benchmark")
	t.lt(ms_per_frame, PERF_BUDGET_MS, "3000 live particles cost under %.1f ms/frame of script time" % PERF_BUDGET_MS)
	await _free_fx(t, fx)
