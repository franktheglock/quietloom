extends RefCounted
## WeaponController tests: cooldown, ammo, power/brownout, heat, recoil, pellets/inherit/muzzle,
## toggle parts, channel gating, destroyed and disabled parts.

func run(t: TestCtx) -> void:
	await t.step(2)
	await _test_cooldown_and_rate(t)
	await _test_ammo(t)
	await _test_power_and_brownout(t)
	await _test_heat_and_overcharge(t)
	await _test_recoil(t)
	await _test_pellets_inherit_muzzle(t)
	await _test_toggle(t)
	await _test_channel_gating(t)
	await _test_part_destroyed(t)
	await _test_disabled(t)
	await _test_attach_existing(t)
	# Weapon fire plays positional SFX voices; stop them so no audio playbacks outlive the suite.
	Sfx.stop_all()
	await t.step(4)

# --- helpers ---------------------------------------------------------------------------------

func _world(t: TestCtx) -> Node2D:
	var w := Node2D.new()
	w.name = "TestWorld_Weapons"
	t.tree.root.add_child(w)
	Game.world = w
	return w

func _free_world(t: TestCtx, w: Node) -> void:
	Game.world = null
	if w != null and is_instance_valid(w):
		w.queue_free()
		await t.step(2)

func _add_cm(w: Node) -> CombatManager:
	var cm := CombatManager.new()
	w.add_child(cm)
	return cm

func _spawn(world: Node, design: ShipDesign, pos: Vector2, team: int = C.TEAM_PLAYER, rot: float = 0.0) -> Vessel:
	var v := Vessel.new()
	world.add_child(v)
	v.setup(design, {"pos": pos, "team": team, "rot": rot})
	return v

## Small powered gunboat: weapon at (0,0) facing +X, battery, reactor+radiator+cargo, cockpit.
func _gun_design(weapon_part: String, opts: Dictionary = {}) -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "Gunboat"
	var w_uid: int = d.add_part(weapon_part, Vector2i(0, 0), 0)
	d.add_part("battery", Vector2i(1, 0), 0)
	var with_reactor: bool = bool(opts.get("reactor", true))
	if with_reactor:
		d.add_part("reactor_s", Vector2i(2, 0), 0)
		d.add_part("radiator", Vector2i(3, 0), 0)
		d.add_part("cargo_s", Vector2i(4, 0), 0)
	else:
		d.add_part("radiator", Vector2i(2, 0), 0)
		d.add_part("cargo_s", Vector2i(3, 0), 0)
	d.add_part("cockpit", Vector2i(1, 1), 0)
	if bool(opts.get("sensor", false)):
		var s_uid: int = d.add_part("logic_sensor", Vector2i(2, 1), 0)
		d.parts[s_uid]["custom"] = {"type": "always", "channel": "go"}
	d.parts[w_uid]["key"] = str(opts.get("key", "part_1"))
	d.parts[w_uid]["toggle"] = bool(opts.get("toggle", false))
	d.parts[w_uid]["channel"] = str(opts.get("channel", ""))
	var mods: Array = opts.get("mods", [])
	if not mods.is_empty():
		d.parts[w_uid]["mods"] = mods.duplicate(true)
	return d

func _set_fire(v: Vessel, on: bool, slot: String = "part_1") -> void:
	var fire: Dictionary = v.control.get("fire", {})
	if on:
		fire[slot] = true
	else:
		fire.erase(slot)
	v.control["fire"] = fire

func _muzzle_of(v: Vessel, uid: int) -> Vector2:
	var p: Dictionary = v.design.parts[uid]
	var rot: int = posmod(int(p.get("rot", 0)), 4)
	var dir: Vector2 = v.global_transform.basis_xform(C.facing(rot)).normalized()
	var psize: Vector2i = DB.part_size(str(p.get("def", "")), rot)
	var extent: float = float(psize.x) if (rot & 1) == 0 else float(psize.y)
	return v.part_world_pos(uid) + dir * (extent * float(C.PART) * 0.5)

# --- cooldown --------------------------------------------------------------------------------

func _test_cooldown_and_rate(t: TestCtx) -> void:
	var w := _world(t)
	var cm := _add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	var d := _gun_design("wpn_pulse")
	var v := _spawn(w, d, Vector2.ZERO)
	await t.step(1)
	var wc: WeaponController = cm.controller_for(v)
	t.ok(wc != null, "WeaponController attached to the vessel")
	t.eq(wc.weapon_count(), 1, "one weapon found")
	var uid: int = v.design.part_at(Vector2i(0, 0))
	var muzzle_events: Array = []
	var cb := func(dd: Dictionary) -> void: muzzle_events.append(dd)
	Ev.on("fx_muzzle", cb)
	_set_fire(v, true)
	await t.step(120)
	Ev.off("fx_muzzle", cb)
	var shots: int = wc.shots_fired
	# rate 5/s, power_ratio 1: 1 shot on tick 1 then every 12 ticks = 10 shots in 120 ticks.
	t.ok(shots >= 9 and shots <= 11, "cooldown paces pulse laser at ~5 shots/s (got %d in 2 s)" % shots)
	t.eq(muzzle_events.size(), shots, "one muzzle event per pulse shot")
	# Projectiles live 1.1 s (66 ticks): the last 5 shots of the 2 s burst are still alive.
	t.eq(proj.active_count(), 5, "one live projectile per shot still in flight")
	t.gt(wc.last_fired, 0.0, "last_fired stamped")
	t.approx(float(wc.last_fired_by_uid.get(uid, 0.0)), wc.last_fired, 0.0001, "per-weapon last fired time recorded")
	_set_fire(v, false)
	await t.step(30)
	t.eq(wc.shots_fired, shots, "releasing the trigger stops fire")
	await t.step(60)
	t.eq(proj.active_count(), 0, "projectiles expired after release")
	# Reduced power ratio scales the fire rate: 1 / (rate * power_ratio) = 0.4 s at ratio 0.5.
	var d2 := _gun_design("wpn_pulse")
	var v2 := _spawn(w, d2, Vector2(0, 400))
	await t.step(1)
	var wc2: WeaponController = cm.controller_for(v2)
	v2.power_mult = 0.5
	_set_fire(v2, true)
	await t.step(120)
	t.ok(wc2.shots_fired >= 4 and wc2.shots_fired <= 6, "power_ratio 0.5 halves the fire rate (got %d in 2 s)" % wc2.shots_fired)
	_set_fire(v2, false)
	proj.clear()
	await _free_world(t, w)

# --- ammo ------------------------------------------------------------------------------------

func _test_ammo(t: TestCtx) -> void:
	var w := _world(t)
	var cm := _add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	var d := _gun_design("wpn_autocannon")
	var v := _spawn(w, d, Vector2.ZERO)
	await t.step(1)
	var wc: WeaponController = cm.controller_for(v)
	t.eq(v.cargo_used(), 0, "no ammo in cargo at start")
	_set_fire(v, true)
	await t.step(30)
	t.eq(wc.shots_fired, 0, "no ammo, no shot")
	t.eq(proj.active_count(), 0, "no projectile fired without ammo")
	# Add exactly three rounds.
	v.add_cargo("ammo_rounds", 3)
	await t.step(120)
	t.eq(wc.shots_fired, 3, "fires once per round until the ammo runs out")
	t.eq(int(v.cargo.get("ammo_rounds", 0)), 0, "ammo consumed from cargo")
	await t.step(60)
	t.eq(wc.shots_fired, 3, "stays silent once ammo is gone")
	# One more round -> one more shot.
	v.add_cargo("ammo_rounds", 1)
	await t.step(30)
	t.eq(wc.shots_fired, 4, "new ammo allows another shot")
	t.eq(int(v.cargo.get("ammo_rounds", 0)), 0, "last round consumed")
	_set_fire(v, false)
	proj.clear()
	await _free_world(t, w)

# --- power / brownout ------------------------------------------------------------------------

func _test_power_and_brownout(t: TestCtx) -> void:
	var w := _world(t)
	var cm := _add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	# No reactor: energy only comes from the battery.
	var d := _gun_design("wpn_pulse", {"reactor": false})
	var v := _spawn(w, d, Vector2.ZERO)
	await t.step(1)
	var wc: WeaponController = cm.controller_for(v)
	var uid: int = v.design.part_at(Vector2i(0, 0))
	var muzzle_events: Array = []
	var cb := func(dd: Dictionary) -> void: muzzle_events.append(dd)
	Ev.on("fx_muzzle", cb)
	# Too little energy: draw_power grants less than half -> shot skipped.
	v.energy = 1.0
	v.heat = 0.0
	_set_fire(v, true)
	await t.step(10)
	t.eq(wc.shots_fired, 0, "brownout: shot skipped when less than half the power is granted")
	t.eq(proj.active_count(), 0, "brownout: no projectile spawned")
	t.approx(v.energy, 0.0, 0.001, "brownout: remaining energy was drained by the failed draw")
	t.approx(v.heat, 0.0, 0.001, "brownout: no heat added for a skipped shot")
	t.eq(muzzle_events.size(), 0, "brownout: no muzzle event")
	# Enough energy: one shot draws energy_per_shot = 3.
	# (Tick 1: vessel integration recomputes power_ratio; tick 2: controller fires and draws power.)
	v.energy = 50.0
	await t.step(2)
	t.eq(wc.shots_fired, 1, "fires once power is available")
	t.approx(v.energy, 50.0 - 3.0 - 2.0 * 5.0 / 60.0, 0.15, "shot drew energy_per_shot from the battery")
	t.eq(proj.active_count(), 1, "one projectile spawned")
	_set_fire(v, false)
	Ev.off("fx_muzzle", cb)
	proj.clear()
	await _free_world(t, w)

# --- heat / overcharge -----------------------------------------------------------------------

func _test_heat_and_overcharge(t: TestCtx) -> void:
	var w := _world(t)
	var cm := _add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	# Plain pulse shot: heat_per_shot 1.2, minus (diss 12 - reactor 4) / 60 = 0.133.
	var d := _gun_design("wpn_pulse")
	var v := _spawn(w, d, Vector2.ZERO)
	await t.step(2)
	var wc: WeaponController = cm.controller_for(v)
	var uid: int = v.design.part_at(Vector2i(0, 0))
	_set_fire(v, true)
	await t.step(1)
	_set_fire(v, false)
	t.eq(wc.shots_fired, 1, "single pulse shot fired")
	t.approx(v.heat, 1.2 - 8.0 / 60.0, 0.05, "firing added heat_per_shot (net of one tick of dissipation)")
	var info: Dictionary = proj.projectile_info(proj.active_ids()[0])
	t.approx(float(info["dmg"]), 9.0, 0.001, "unmodified pulse damage")
	proj.clear()
	# Overcharge x2: dmg x 1.35^2, heat x 1.5^2, power x 1.3^2.
	var d2 := _gun_design("wpn_pulse", {"mods": [{"id": "overcharge", "n": 2}]})
	var v2 := _spawn(w, d2, Vector2(0, 400))
	await t.step(2)
	var wc2: WeaponController = cm.controller_for(v2)
	var energy_before: float = v2.energy
	_set_fire(v2, true)
	await t.step(1)
	_set_fire(v2, false)
	t.eq(wc2.shots_fired, 1, "overcharged shot fired")
	var info2: Dictionary = proj.projectile_info(proj.active_ids()[0])
	t.approx(float(info2["dmg"]), 9.0 * pow(1.35, 2.0), 0.001, "overcharge x2 multiplies projectile damage by 1.35^2")
	t.approx(v2.heat, 1.2 * pow(1.5, 2.0) - 8.0 / 60.0, 0.06, "overcharge x2 multiplies heat by 1.5^2")
	# energy: -3*1.3^2 for the shot, + (40-5)/60 from the reactor.
	var expected_energy: float = energy_before - 3.0 * pow(1.3, 2.0) + 35.0 / 60.0
	t.approx(v2.energy, expected_energy, 0.15, "overcharge x2 multiplies power draw by 1.3^2")
	proj.clear()
	await _free_world(t, w)

# --- recoil ----------------------------------------------------------------------------------

func _test_recoil(t: TestCtx) -> void:
	var w := _world(t)
	var cm := _add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	var d := _gun_design("wpn_autocannon")
	var rot := 0.7
	var v := _spawn(w, d, Vector2.ZERO, C.TEAM_PLAYER, rot)
	await t.step(2)
	v.cargo["ammo_rounds"] = 5
	var wc: WeaponController = cm.controller_for(v)
	var aim: Vector2 = Vector2.RIGHT.rotated(rot)
	var before: Vector2 = v.linear_velocity
	_set_fire(v, true)
	await t.step(1)
	_set_fire(v, false)
	t.eq(wc.shots_fired, 1, "autocannon fired once")
	var after: Vector2 = v.linear_velocity
	var dv: Vector2 = after - before
	# impulse -aim * recoil (60) at the muzzle; linear dv = impulse / mass (damping negligible).
	var expected: float = 60.0 / maxf(v.mass, 0.001)
	t.approx(dv.dot(-aim), expected, expected * 0.08 + 0.05, "recoil impulse pushes the ship opposite its aim")
	t.approx(dv.dot(Vector2(-aim.y, aim.x)), 0.0, expected * 0.1 + 0.05, "no sideways recoil")
	# The shot itself leaves along the rotated facing.
	var id: int = proj.active_ids()[0]
	var pv: Vector2 = proj.projectile_vel(id)
	# velocity includes inherited ship velocity (before recoil) + aim*1300
	var rel: Vector2 = pv - before
	t.approx(rel.normalized().dot(aim), 1.0, 0.02, "projectile flies along the rotated weapon facing")
	proj.clear()
	await _free_world(t, w)

# --- pellets / inherit / muzzle --------------------------------------------------------------

func _test_pellets_inherit_muzzle(t: TestCtx) -> void:
	var w := _world(t)
	var cm := _add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	var d := _gun_design("wpn_scatter")
	var v := _spawn(w, d, Vector2.ZERO)
	await t.step(1)
	var wc: WeaponController = cm.controller_for(v)
	var uid: int = v.design.part_at(Vector2i(0, 0))
	var events: Array = []
	var cb := func(dd: Dictionary) -> void: events.append(dd)
	Ev.on("fx_muzzle", cb)
	v.cargo["ammo_rounds"] = 5
	_set_fire(v, true)
	await t.step(1)
	_set_fire(v, false)
	Ev.off("fx_muzzle", cb)
	t.eq(wc.shots_fired, 1, "scatter cannon fired one volley")
	t.eq(proj.active_count(), 7, "7 pellets per scatter shot")
	t.eq(events.size(), 1, "one fx_muzzle event per volley")
	if events.size() == 1:
		var ev: Dictionary = events[0]
		var expected_pos: Vector2 = _muzzle_of(v, uid)
		# The ship may have moved a hair from the recoil impulse after the event; allow 1 px.
		var ev_pos: Vector2 = ev.get("pos", Vector2.ZERO)
		t.approx(ev_pos.distance_to(expected_pos), 0.0, 2.0, "fx_muzzle at the muzzle (part centre + facing * half length)")
		var ev_dir: Vector2 = ev.get("dir", Vector2.ZERO)
		t.gt(ev_dir.dot(Vector2.RIGHT), 0.99, "fx_muzzle dir is the weapon facing")
		t.ok(ev.has("color") and ev.has("size"), "fx_muzzle carries colour and size")
	# Spread: 14 degrees total -> within +-7 deg of the facing.
	var max_dev := 0.0
	for id: int in proj.active_ids():
		var ang: float = absf(rad_to_deg(angle_difference(0.0, proj.projectile_vel(id).angle())))
		max_dev = maxf(max_dev, ang)
	t.ok(max_dev <= 7.01, "pellets stay inside the spread cone (max dev %.2f deg)" % max_dev)
	t.gt(max_dev, 0.05, "pellets have random deviation")
	proj.clear()
	# Inherit vessel velocity: pulse fired from a moving ship carries the ship's velocity.
	var d2 := _gun_design("wpn_pulse")
	var v2 := _spawn(w, d2, Vector2(0, 500))
	await t.step(2)
	var wc2: WeaponController = cm.controller_for(v2)
	v2.linear_velocity = Vector2(0, 300)
	_set_fire(v2, true)
	await t.step(1)
	_set_fire(v2, false)
	t.eq(wc2.shots_fired, 1, "pulse fired from moving ship")
	var id2: int = proj.active_ids()[0]
	var vel2: Vector2 = proj.projectile_vel(id2)
	t.approx(vel2.x, 1500.0, 40.0, "projectile speed along facing")
	t.approx(vel2.y, 300.0, 20.0, "projectile inherits the vessel's velocity")
	proj.clear()
	await _free_world(t, w)

# --- toggle ----------------------------------------------------------------------------------

func _test_toggle(t: TestCtx) -> void:
	var w := _world(t)
	var cm := _add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	var d := _gun_design("wpn_pulse", {"toggle": true})
	var v := _spawn(w, d, Vector2.ZERO)
	await t.step(1)
	var wc: WeaponController = cm.controller_for(v)
	# Press edge -> toggled on, fires even after the key is released.
	_set_fire(v, true)
	await t.step(1)
	_set_fire(v, false)
	await t.step(30)
	var shots_on: int = wc.shots_fired
	t.ok(shots_on >= 2, "toggle on: keeps firing after the key is released (got %d)" % shots_on)
	t.eq(proj.active_count(), shots_on, "each toggle shot spawned a projectile")
	# Second press edge -> toggled off, stops firing.
	_set_fire(v, true)
	await t.step(1)
	_set_fire(v, false)
	await t.step(2)
	var shots_off: int = wc.shots_fired
	await t.step(60)
	t.eq(wc.shots_fired, shots_off, "toggle off: stops firing until pressed again")
	# Third press edge -> on again.
	_set_fire(v, true)
	await t.step(1)
	_set_fire(v, false)
	await t.step(30)
	t.gt(float(wc.shots_fired), float(shots_off), "toggle on again: resumes firing")
	# A held key does not re-toggle every tick.
	var shots_hold: int = wc.shots_fired
	await t.step(24)
	t.ok(wc.shots_fired > shots_hold, "toggle stays on while firing without further presses")
	proj.clear()
	await _free_world(t, w)

# --- channel gating --------------------------------------------------------------------------

func _test_channel_gating(t: TestCtx) -> void:
	var w := _world(t)
	var cm := _add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	var d := _gun_design("wpn_pulse", {"channel": "go", "sensor": true})
	var v := _spawn(w, d, Vector2.ZERO)
	await t.step(1)
	var wc: WeaponController = cm.controller_for(v)
	var sensor_uid: int = v.design.part_at(Vector2i(2, 1))
	t.ok(sensor_uid != 0, "logic sensor part present")
	_set_fire(v, true)
	# Channels are evaluated every LOGIC_PERIOD (0.1 s = 6 ticks): first ticks are gated off.
	await t.step(3)
	t.eq(wc.shots_fired, 0, "channel gating: weapon does not fire while its channel is off")
	await t.step(20)
	t.ok(bool(v.channels.get("go", false)), "always-sensor turns the channel on")
	var shots_on: int = wc.shots_fired
	t.gt(float(shots_on), 0.0, "weapon fires once its channel is on")
	# Make the sensor condition false -> channel drops -> weapon stops.
	v.design.parts[sensor_uid]["custom"] = {"type": "hull_pct", "op": "<", "value": 0.0, "channel": "go"}
	await t.step(10)
	t.eq(bool(v.channels.get("go", false)), false, "channel turns off when its sensor is false")
	var shots_off: int = wc.shots_fired
	await t.step(40)
	t.eq(wc.shots_fired, shots_off, "weapon stops firing while its channel is off")
	proj.clear()
	await _free_world(t, w)

# --- destroyed part --------------------------------------------------------------------------

func _test_part_destroyed(t: TestCtx) -> void:
	var w := _world(t)
	var cm := _add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	var d := _gun_design("wpn_pulse")
	var v := _spawn(w, d, Vector2.ZERO)
	await t.step(1)
	var wc: WeaponController = cm.controller_for(v)
	var uid: int = v.design.part_at(Vector2i(0, 0))
	_set_fire(v, true)
	await t.step(30)
	var before: int = wc.shots_fired
	t.gt(float(before), 0.0, "weapon fired before being destroyed")
	v.destroy_part(uid, "test")
	await t.step(3)
	t.eq(wc.weapon_count(), 0, "weapon list rebuilt after the part was destroyed")
	await t.step(60)
	t.eq(wc.shots_fired, before, "weapons stop when their part is destroyed")
	# Re-adding a weapon part rebuilds the list and fires again.
	var nuid: int = v.design.add_part("wpn_pulse", Vector2i(0, 0), 0)
	v.design.parts[nuid]["key"] = "part_1"
	v.rebuild()
	await t.step(2)
	t.eq(wc.weapon_count(), 1, "new weapon part picked up on structure_changed")
	await t.step(30)
	t.gt(float(wc.shots_fired), float(before), "fires again with the replacement weapon")
	proj.clear()
	await _free_world(t, w)

# --- manager attachment ----------------------------------------------------------------------

func _test_attach_existing(t: TestCtx) -> void:
	var w := Node2D.new()
	w.name = "TestWorld_Attach"
	t.tree.root.add_child(w)
	Game.world = w
	# Vessel already in the tree before any CombatManager exists.
	var v := _spawn(w, _gun_design("wpn_pulse"), Vector2.ZERO)
	await t.step(1)
	t.eq(v.get_node_or_null("WeaponController"), null, "no controller before a CombatManager exists")
	var cm := CombatManager.new()
	w.add_child(cm)
	await t.step(1)
	var wc: WeaponController = cm.controller_for(v)
	t.ok(wc != null and wc.get_parent() == v, "existing vessel gets a WeaponController when CombatManager starts")
	t.ok(cm.projectiles != null and cm.projectiles.get_parent() == cm, "CombatManager creates the Projectiles node as its child")
	t.ok(cm.salvage != null and cm.salvage.get_parent() == cm, "CombatManager owns the salvage node")
	# Vessel spawned after the manager.
	var v2 := _spawn(w, _gun_design("wpn_pulse"), Vector2(0, 400))
	await t.step(1)
	t.ok(cm.controller_for(v2) != null, "new vessel gets a controller on vessel_spawned")
	# A second CombatManager must not attach a second controller to either vessel.
	var cm2 := CombatManager.new()
	w.add_child(cm2)
	await t.step(1)
	var count_v := 0
	for c: Node in v.get_children():
		if c is WeaponController:
			count_v += 1
	var count_v2 := 0
	for c: Node in v2.get_children():
		if c is WeaponController:
			count_v2 += 1
	t.eq(count_v, 1, "never attaches a second WeaponController to an existing vessel")
	t.eq(count_v2, 1, "never attaches a second WeaponController to a new vessel")
	await _free_world(t, w)

# --- disabled part ---------------------------------------------------------------------------

func _test_disabled(t: TestCtx) -> void:
	var w := _world(t)
	var cm := _add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	var d := _gun_design("wpn_pulse")
	var v := _spawn(w, d, Vector2.ZERO)
	await t.step(1)
	var wc: WeaponController = cm.controller_for(v)
	var uid: int = v.design.part_at(Vector2i(0, 0))
	_set_fire(v, true)
	await t.step(20)
	var before: int = wc.shots_fired
	t.gt(float(before), 0.0, "weapon fired before being disabled")
	v.set_disabled(uid, 1.0)
	await t.step(2)
	var at_disable: int = wc.shots_fired
	await t.step(40)
	t.eq(wc.shots_fired, at_disable, "disabled parts do not fire")
	await t.step(40)
	t.ok(not v.is_part_disabled(uid), "disable expired after 1 s")
	t.gt(float(wc.shots_fired), float(at_disable), "weapon fires again once the disable expires")
	_set_fire(v, false)
	proj.clear()
	await _free_world(t, w)
