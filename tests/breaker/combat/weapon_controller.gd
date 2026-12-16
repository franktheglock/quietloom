extends RefCounted
## Combat breaker: WeaponController edge cases (ammo exhaustion mid-burst, toggle edges, channel
## gating, destroyed/EMP'd weapons, brownout cooldown, overheat self-damage, rebuild mid-fire,
## unknown weapon/mod ids, hostile mod stacks via from_dict and build_effects).

const H := preload("res://tests/breaker/combat/helpers.gd")

var _rng := RandomNumberGenerator.new()

func run(t: TestCtx) -> void:
	_rng.seed = 0x0C0FFEE1
	await t.step(1)
	await _test_ammo_exhaustion(t)
	await _test_toggle_edges(t)
	await _test_gated_parts(t)
	await _test_destroyed_and_emp(t)
	await _test_brownout_cooldown(t)
	await _test_heat_self_damage(t)
	await _test_rebuild_mid_fire(t)
	await _test_unknown_ids_and_sanitize(t)
	Sfx.stop_all()
	await t.step(2)

func _hp_total(v: Vessel) -> float:
	var s := 0.0
	for uid_v: Variant in v.design.parts:
		s += maxf(float(v.hp.get(int(uid_v), 0.0)), 0.0)
	return s

# --- ammo exhaustion mid-burst, refunds -------------------------------------------------------

func _test_ammo_exhaustion(t: TestCtx) -> void:
	var w := H.make_world(t, "WC_Ammo")
	var cm := H.add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	proj.clear()
	# Autocannon: rate 3.5/s, 1 round per shot. Give 5 rounds: fires exactly 5 then goes silent.
	var v := H.spawn(w, H.gun_design("wpn_autocannon"), Vector2.ZERO, C.TEAM_PLAYER)
	await t.step(2)
	var wc: WeaponController = cm.controller_for(v)
	t.ok(wc != null, "autocannon has a WeaponController")
	v.add_cargo("ammo_rounds", 5)
	H.set_fire(v, true)
	await t.step(200)
	t.eq(wc.shots_fired, 5, "autocannon fires exactly the 5 rounds carried, then stops mid-burst")
	t.eq(int(v.cargo.get("ammo_rounds", 0)), 0, "ammo cargo is exhausted, never negative")
	t.eq(v.cargo_used(), 0, "no phantom cargo left after ammo exhaustion")
	await t.step(60)
	t.eq(wc.shots_fired, 5, "stays silent while the trigger is held with no ammo")
	# Reload 2 rounds: two more shots, then silent again.
	v.add_cargo("ammo_rounds", 2)
	await t.step(60)
	t.eq(wc.shots_fired, 7, "adding 2 rounds allows exactly 2 more shots")
	t.eq(int(v.cargo.get("ammo_rounds", 0)), 0, "reloaded rounds consumed")
	# Partial ammo request never eats rounds: ask for 5 per shot while carrying 2.
	H.set_fire(v, false)
	await t.step(2)
	var d2 := H.gun_design("wpn_autocannon")
	d2.parts[d2.part_at(Vector2i(0, 0))]["key"] = "part_1"
	var v2 := H.spawn(w, d2, Vector2(0, 300), C.TEAM_PLAYER)
	await t.step(2)
	var wc2: WeaponController = cm.controller_for(v2)
	# Weapon def copy in controller internals: ammo_per_shot 5 (hostile/injected data edge).
	var raw_def: Dictionary = (wc2.weapons[0]["def"] as Dictionary).duplicate(true)
	raw_def["ammo_per_shot"] = 5
	wc2.weapons[0]["def"] = raw_def
	v2.add_cargo("ammo_rounds", 2)
	H.set_fire(v2, true)
	await t.step(30)
	t.eq(wc2.shots_fired, 0, "insufficient ammo for one shot fires nothing")
	t.eq(int(v2.cargo.get("ammo_rounds", 0)), 2, "partial ammo take is refunded in full")
	H.set_fire(v2, false)
	proj.clear()
	# Railgun (energy + ammo): brownout refunds the ammo and leaves the slug in cargo.
	var v3 := H.spawn(w, H.gun_design("wpn_railgun", {"reactor": false}), Vector2(0, 600), C.TEAM_PLAYER)
	await t.step(2)
	var wc3: WeaponController = cm.controller_for(v3)
	v3.add_cargo("ammo_slugs", 3)
	await t.step(2)
	v3.energy = 5.0  # 5/12 granted < 0.5 -> shot skipped
	H.set_fire(v3, true)
	await t.step(20)
	t.eq(wc3.shots_fired, 0, "brownout railgun shot is skipped")
	t.eq(int(v3.cargo.get("ammo_slugs", 0)), 3, "brownout skip refunds the railgun slug")
	# Now give enough power: fires one shot, consumes one slug.
	v3.energy = 100.0
	await t.step(4)
	H.set_fire(v3, false)
	await t.step(2)
	t.eq(wc3.shots_fired, 1, "railgun fires once power is available")
	t.eq(int(v3.cargo.get("ammo_slugs", 0)), 2, "railgun shot consumes exactly one slug")
	t.eq(proj.active_count(), 1, "railgun slug projectile exists")
	proj.clear()
	await H.free_world(t, w)

# --- toggles flip exactly once per press edge --------------------------------------------------

func _test_toggle_edges(t: TestCtx) -> void:
	var w := H.make_world(t, "WC_Toggle")
	var cm := H.add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	proj.clear()
	var v := H.spawn(w, H.gun_design("wpn_pulse", {"toggle": true}), Vector2.ZERO, C.TEAM_PLAYER)
	await t.step(2)
	var wc: WeaponController = cm.controller_for(v)
	var on_windows := 0
	var off_windows := 0
	# 6 press/release cycles. Each press edge flips the toggle exactly once: odd cycles switch ON,
	# even cycles switch OFF. Hold each state for a few ticks so cooldown lets shots through.
	for cycle in 6:
		var before: int = wc.shots_fired
		# Press edge (fire held for 4 ticks then released).
		H.set_fire(v, true)
		await t.step(4)
		H.set_fire(v, false)
		var after_press: int = wc.shots_fired
		if cycle % 2 == 0:
			# Edge turns the toggle ON; it keeps firing after release too.
			await t.step(30)
			if wc.shots_fired > before:
				on_windows += 1
			t.gt(float(wc.shots_fired - after_press), 0.0, "toggle cycle %d: once ON the weapon keeps firing after the key is released" % cycle)
		else:
			# Edge turns it OFF; nothing fires during the press or after release.
			await t.step(30)
			if wc.shots_fired == before:
				off_windows += 1
			t.eq(wc.shots_fired, before, "toggle cycle %d: press edge switches the weapon OFF exactly once and it stays silent while the key is released (fired %d extra)" % [cycle, wc.shots_fired - before])
			t.eq(after_press, before, "toggle cycle %d: no shot leaks on the OFF edge tick" % cycle)
	t.eq(on_windows, 3, "3 ON edges -> 3 firing bursts")
	t.eq(off_windows, 3, "3 OFF edges -> 3 silent periods")
	# Two toggle weapons sharing one slot flip together and both fire.
	var d2 := ShipDesign.new()
	d2.name = "TwinToggle"
	var w1: int = d2.add_part("wpn_pulse", Vector2i(0, 0), 0)
	var w2: int = d2.add_part("wpn_pulse", Vector2i(0, 1), 0)
	d2.add_part("battery", Vector2i(1, 0), 0)
	d2.add_part("reactor_s", Vector2i(2, 0), 0)
	d2.add_part("radiator", Vector2i(3, 0), 0)
	d2.add_part("cargo_s", Vector2i(4, 0), 0)
	d2.add_part("cockpit", Vector2i(1, 1), 0)
	for u: int in [w1, w2]:
		d2.parts[u]["key"] = "part_1"
		d2.parts[u]["toggle"] = true
	var v2 := H.spawn(w, d2, Vector2(2000, 0), C.TEAM_PLAYER)
	await t.step(2)
	var wc2: WeaponController = cm.controller_for(v2)
	t.eq(wc2.weapon_count(), 2, "two toggle weapons registered")
	proj.clear()
	H.set_fire(v2, true)
	await t.step(2)
	H.set_fire(v2, false)
	await t.step(6)
	t.eq(wc2.shots_fired, 2, "one press edge turns both shared-slot toggles ON -> both fire (2 shots in the first volley)")
	H.set_fire(v2, true)
	await t.step(2)
	H.set_fire(v2, false)
	await t.step(30)
	t.eq(wc2.shots_fired, 2, "second press edge turns both OFF -> no further shots over 0.5 s")
	t.eq(wc2.weapon_count(), 2, "both toggle weapons still registered")
	proj.clear()
	await H.free_world(t, w)

# --- gated parts never fire -------------------------------------------------------------------

func _test_gated_parts(t: TestCtx) -> void:
	var w := H.make_world(t, "WC_Gate")
	var cm := H.add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	proj.clear()
	var v := H.spawn(w, H.gun_design("wpn_pulse", {"channel": "weapons_free"}), Vector2.ZERO, C.TEAM_PLAYER)
	await t.step(2)
	var wc: WeaponController = cm.controller_for(v)
	H.set_fire(v, true)
	await t.step(60)
	t.eq(wc.shots_fired, 0, "channel-gated weapon never fires while its channel is off")
	t.eq(proj.active_count(), 0, "no projectile spawned by a gated weapon")
	v.channels["weapons_free"] = true
	await t.step(30)
	t.gt(float(wc.shots_fired), 0.0, "weapon fires once its channel turns on")
	var shots_on: int = wc.shots_fired
	v.channels["weapons_free"] = false
	await t.step(2)
	shots_on = wc.shots_fired
	await t.step(30)
	t.eq(wc.shots_fired, shots_on, "weapon stops when its channel turns off")
	# Empty channel is always on.
	var v2 := H.spawn(w, H.gun_design("wpn_pulse"), Vector2(0, 400), C.TEAM_PLAYER)
	await t.step(2)
	var wc2: WeaponController = cm.controller_for(v2)
	H.set_fire(v2, true)
	await t.step(10)
	t.gt(float(wc2.shots_fired), 0.0, "a weapon with an empty channel fires without any channel state")
	proj.clear()
	await H.free_world(t, w)

# --- destroyed and EMP'd weapons stop ---------------------------------------------------------

func _test_destroyed_and_emp(t: TestCtx) -> void:
	var w := H.make_world(t, "WC_Destroyed")
	var cm := H.add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	proj.clear()
	# Two weapons: part_1 and part_2.
	var d := ShipDesign.new()
	d.name = "TwoGuns"
	var w1: int = d.add_part("wpn_pulse", Vector2i(0, 0), 0)
	var w2: int = d.add_part("wpn_pulse", Vector2i(0, 1), 0)
	d.add_part("battery", Vector2i(1, 0), 0)
	d.add_part("reactor_s", Vector2i(2, 0), 0)
	d.add_part("radiator", Vector2i(3, 0), 0)
	d.add_part("cargo_s", Vector2i(4, 0), 0)
	d.add_part("cockpit", Vector2i(1, 1), 0)
	d.parts[w1]["key"] = "part_1"
	d.parts[w2]["key"] = "part_2"
	var v := H.spawn(w, d, Vector2.ZERO, C.TEAM_PLAYER)
	await t.step(2)
	var wc: WeaponController = cm.controller_for(v)
	t.eq(wc.weapon_count(), 2, "two weapons registered")
	H.set_fire(v, true, "part_1")
	H.set_fire(v, true, "part_2")
	await t.step(30)
	var shots_a: int = wc.shots_fired
	t.gt(float(shots_a), 1.0, "both weapons firing")
	# EMP-disable weapon 1 for 1.0 s: it stops, weapon 2 keeps firing.
	v.set_disabled(w1, 1.0)
	await t.step(2)
	var shots_b: int = wc.shots_fired
	var last1: float = float(wc.last_fired_by_uid.get(w1, -1.0))
	await t.step(24)  # 0.4 s: still disabled
	var shots_c: int = wc.shots_fired
	t.ok(shots_c > shots_b, "the non-disabled weapon keeps firing while weapon 1 is EMP'd")
	t.approx(float(wc.last_fired_by_uid.get(w1, -1.0)), last1, 0.0001, "EMP'd weapon 1 stops firing (no new shot for 0.43 s)")
	t.ok(wc.last_fired > last1 + 0.1, "weapon 2's later shot proves the controller clock kept running while weapon 1 was EMP'd")
	# After the disable expires weapon 1 resumes.
	await t.step(80)
	t.gt(float(wc.last_fired_by_uid.get(w1, 0.0)), last1 + 0.01, "EMP'd weapon resumes firing once the disable expires")
	# Destroy weapon 2 mid-burst: its shots stop, weapon 1 continues, list rebuilds to 1.
	var shots_d: int = wc.shots_fired
	v.damage_part(w2, 9999.0, "kinetic", v.part_world_pos(w2))
	await t.step(3)
	t.eq(wc.weapon_count(), 1, "WeaponController rebuilds its weapon list after a weapon is destroyed mid-burst")
	var last2: float = float(wc.last_fired_by_uid.get(w2, -1.0))
	await t.step(40)
	t.ok(wc.shots_fired > shots_d, "surviving weapon keeps firing after its sibling is destroyed")
	t.eq(float(wc.last_fired_by_uid.get(w2, -1.0)), last2, "destroyed weapon never fires again")
	# Destroy the last weapon: firing stops, no crash.
	v.damage_part(w1, 9999.0, "kinetic", v.part_world_pos(w1))
	var shots_e: int = wc.shots_fired
	await t.step(40)
	t.eq(wc.weapon_count(), 0, "weapon list is empty after the last weapon is destroyed")
	t.eq(wc.shots_fired, shots_e, "no shots after the last weapon is destroyed")
	t.ok(H.state_finite(v), "vessel state stays finite after weapons are destroyed mid-burst")
	proj.clear()
	await H.free_world(t, w)

# --- cooldown with brownout -------------------------------------------------------------------

func _test_brownout_cooldown(t: TestCtx) -> void:
	var w := H.make_world(t, "WC_Brownout")
	var cm := H.add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	proj.clear()
	var v := H.spawn(w, H.gun_design("wpn_pulse", {"reactor": false}), Vector2.ZERO, C.TEAM_PLAYER)
	await t.step(2)
	var wc: WeaponController = cm.controller_for(v)
	t.ok(wc.weapon_count() == 1, "setup: one pulse laser")
	# Brownout: power_ratio 0.25 -> rate 5 * 0.25 = 1.25 shots/s (cooldown 0.8 s).
	v.power_mult = 0.25
	v.energy = 200.0
	H.set_fire(v, true)
	await t.step(120)
	var shots_low: int = wc.shots_fired
	t.ok(shots_low >= 2 and shots_low <= 4, "brownout power_ratio 0.25 slows a 5/s pulse laser to ~1.25/s (got %d shots in 2 s, want 2-4)" % shots_low)
	# Restore power: rate returns to 5/s (about 9-10 shots in the next 2 s including the tail of
	# the current cooldown).
	v.power_mult = 1.0
	v.energy = 200.0
	await t.step(120)
	var shots_high: int = wc.shots_fired - shots_low
	print("   [brownout] shots at power_ratio 0.25: %d in 2 s; restored to 1.0: %d in next 2 s" % [shots_low, shots_high])
	t.ok(shots_high >= 6 and shots_high <= 11, "restoring power returns firing to ~5/s (got %d shots in the next 2 s, want 6-11 including the tail of the brownout cooldown)" % shots_high)
	# Zero power ratio: no shots; restored power resumes.
	v.power_mult = 0.0
	await t.step(2)
	var shots_zero: int = wc.shots_fired
	await t.step(60)
	t.eq(wc.shots_fired, shots_zero, "power_ratio 0 stops firing")
	v.power_mult = 1.0
	v.energy = 200.0
	await t.step(40)
	t.gt(float(wc.shots_fired), float(shots_zero), "firing resumes after power returns")
	t.ok(H.state_finite(v), "vessel state stays finite across brownout cycles")
	proj.clear()
	await H.free_world(t, w)

# --- heat causes self-damage ------------------------------------------------------------------

func _test_heat_self_damage(t: TestCtx) -> void:
	var w := H.make_world(t, "WC_Heat")
	var cm := H.add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	proj.clear()
	# Overcharged x3 railgun: heat_per_shot 10 * 1.5^3 = 33.75 per shot vs radiator cap 40 / diss 12.
	var v := H.spawn(w, H.gun_design("wpn_railgun", {"mods": [{"id": "overcharge", "n": 3}]}), Vector2.ZERO, C.TEAM_PLAYER)
	await t.step(2)
	var wc: WeaponController = cm.controller_for(v)
	v.add_cargo("ammo_slugs", 30)
	await t.step(2)
	var hp0: float = _hp_total(v)
	var cap: float = float(v.stats.get("heat_cap", 0.0))
	t.gt(cap, 0.0, "setup: vessel has a heat capacity (%.1f)" % cap)
	H.set_fire(v, true)
	var max_heat := 0.0
	var heat_went_over := false
	var hp_ever_below := false
	for i in 600:
		await t.step(1)
		if v.heat > max_heat:
			max_heat = v.heat
		if v.heat > cap:
			heat_went_over = true
		if _hp_total(v) < hp0 - 0.01:
			hp_ever_below = true
	H.set_fire(v, false)
	t.gt(float(wc.shots_fired), 0.0, "overcharged railgun fires")
	t.ok(is_finite(v.heat) and is_finite(max_heat), "vessel heat stays finite while overheating")
	t.ok(heat_went_over, "railgun heat crosses heat_cap (max heat %.2f, cap %.2f)" % [max_heat, cap])
	t.ok(hp_ever_below, "overheating deals self-damage to the shooter's own parts (hp %.1f -> %.1f)" % [hp0, _hp_total(v)])
	t.ok(H.state_finite(v), "vessel state stays finite after overheating")
	proj.clear()
	# A plain, non-overcharged pulse gunboat should not overheat during a short burst.
	var v2 := H.spawn(w, H.gun_design("wpn_pulse"), Vector2(0, 500), C.TEAM_PLAYER)
	await t.step(2)
	var hp2: float = _hp_total(v2)
	H.set_fire(v2, true)
	await t.step(120)
	H.set_fire(v2, false)
	t.approx(_hp_total(v2), hp2, 0.01, "a plain pulse gunboat takes no heat self-damage over 2 s of fire")
	proj.clear()
	await H.free_world(t, w)

# --- rebuild mid-fire -------------------------------------------------------------------------

func _test_rebuild_mid_fire(t: TestCtx) -> void:
	var w := H.make_world(t, "WC_Rebuild")
	var cm := H.add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	proj.clear()
	var v := H.spawn(w, H.gun_design("wpn_pulse"), Vector2.ZERO, C.TEAM_PLAYER)
	await t.step(2)
	var wc: WeaponController = cm.controller_for(v)
	H.set_fire(v, true)
	await t.step(20)
	t.gt(float(wc.shots_fired), 0.0, "setup: weapon firing before rebuild")
	# Add a hull part and rebuild while firing.
	var added_uid: int = v.design.add_part("hull", Vector2i(0, 1))
	v.rebuild()
	await t.step(10)
	t.eq(added_uid > 0, true, "setup: hull added to the design mid-fire")
	# Add a second weapon bound to part_1 mid-burst, rebuild; it must join the firing rotation.
	var w2_uid: int = v.design.add_part("wpn_pulse", Vector2i(0, 2), 0)
	if w2_uid > 0:
		v.design.parts[w2_uid]["key"] = "part_1"
	v.rebuild()
	await t.step(3)
	t.eq(wc.weapon_count(), 2, "weapon added mid-fire is picked up by the controller after rebuild")
	var shots_before_second: int = wc.shots_fired
	await t.step(20)
	t.ok(wc.shots_fired > shots_before_second, "weapons keep firing after a structure_changed rebuild mid-burst")
	# Remove the added weapon again via destroy_part mid-burst and rebuild; no crash.
	if w2_uid > 0 and v.design.parts.has(w2_uid):
		v.destroy_part(w2_uid, "test")
	await t.step(5)
	t.eq(wc.weapon_count(), 1, "weapon removed mid-fire leaves one weapon after rebuild")
	var shots_after_removal: int = wc.shots_fired
	await t.step(20)
	t.gt(float(wc.shots_fired), float(shots_after_removal), "remaining weapon kept firing through the removal")
	H.set_fire(v, false)
	await t.step(4)
	# Spam rebuild()/structure_changed every tick while firing for 60 ticks.
	H.set_fire(v, true)
	var shots_start: int = wc.shots_fired
	for i in 60:
		if i % 3 == 0:
			v.structure_changed.emit()
		if i % 7 == 0:
			v.rebuild()
		await t.step(1)
	H.set_fire(v, false)
	t.ok(wc.shots_fired > shots_start, "weapon keeps firing through repeated structure_changed/rebuild spam")
	t.eq(wc.weapon_count(), 1, "weapon count stays 1 through rebuild spam")
	t.ok(H.state_finite(v), "vessel state stays finite through rebuild spam")
	proj.clear()
	await H.free_world(t, w)

# --- unknown ids, hostile stacks via from_dict, build_effects clamping ------------------------

func _test_unknown_ids_and_sanitize(t: TestCtx) -> void:
	var w := H.make_world(t, "WC_Ids")
	var cm := H.add_cm(w)
	await t.step(1)
	var proj: Projectiles = cm.projectiles
	proj.clear()
	# 1) Unknown mod id in a design's raw mod list: ignored, known mod still applies.
	var d1 := H.gun_design("wpn_pulse")
	d1.parts[d1.part_at(Vector2i(0, 0))]["mods"] = [{"id": "no_such_mod", "n": 3}, {"id": "overcharge", "n": 1}]
	var v1 := H.spawn(w, d1, Vector2.ZERO, C.TEAM_PLAYER)
	await t.step(2)
	var wc1: WeaponController = cm.controller_for(v1)
	H.set_fire(v1, true)
	await t.step(2)
	H.set_fire(v1, false)
	t.eq(wc1.shots_fired, 1, "weapon with an unknown mod id still fires")
	if proj.active_count() > 0:
		var info: Dictionary = proj.projectile_info(proj.active_ids()[0])
		t.approx(float(info["dmg"]), 9.0 * 1.35, 0.001, "unknown mod is dropped, the known overcharge mod still applies")
	proj.clear()
	# 2) Unknown weapon id (DB.weapons entry missing): weapon silently skipped, no crash.
	var saved_w: Variant = DB.weapons.get("pulse", null)
	DB.weapons.erase("pulse")
	var d2 := H.gun_design("wpn_pulse")
	var v2 := H.spawn(w, d2, Vector2(0, 400), C.TEAM_PLAYER)
	await t.step(2)
	var wc2: WeaponController = cm.controller_for(v2)
	H.set_fire(v2, true)
	await t.step(10)
	var unknown_shots: int = wc2.shots_fired
	var unknown_count: int = wc2.weapon_count()
	H.set_fire(v2, false)
	if saved_w != null:
		DB.weapons["pulse"] = saved_w
	t.eq(unknown_count, 0, "weapon part whose weapon id is missing from weapons table is skipped")
	t.eq(unknown_shots, 0, "unknown weapon id never fires or crashes")
	# 3) from_dict with negative / huge / unknown mod stacks: sanitised to 1..max.
	var raw := {
		"name": "HostileMods", "kind": "ship", "next_uid": 20,
		"parts": [
			{"uid": 1, "def": "wpn_pulse", "cell": [0, 0], "rot": 0, "key": "part_1", "mods": [
				{"id": "overcharge", "n": -50}, {"id": "split", "n": -3}, {"id": "pierce", "n": 999999999},
				{"id": "homing", "n": 1.0e30}, {"id": "no_such_mod", "n": 2}, "junk", 42,
			]},
			{"uid": 2, "def": "battery", "cell": [1, 0], "rot": 0},
			{"uid": 3, "def": "reactor_s", "cell": [2, 0], "rot": 0},
			{"uid": 4, "def": "radiator", "cell": [3, 0], "rot": 0},
			{"uid": 5, "def": "cargo_s", "cell": [4, 0], "rot": 0},
			{"uid": 6, "def": "cockpit", "cell": [1, 1], "rot": 0},
		],
	}
	var hd: ShipDesign = ShipDesign.from_dict(raw)
	t.ok(hd != null and hd.parts.has(1), "from_dict built the hostile-mod ship")
	var mods_out: Array = hd.parts[1]["mods"]
	var sanitized_ok := not mods_out.is_empty()
	for m_v: Variant in mods_out:
		var m: Dictionary = m_v
		var mid := str(m.get("id", ""))
		var n := int(m.get("n", 0))
		var mx: int = int(DB.mod(mid).get("max", 1))
		if not DB.mods.has(mid) or n < 1 or n > mx:
			sanitized_ok = false
	t.ok(sanitized_ok, "from_dict clamps negative/huge mod stacks into 1..max and drops unknown mods (got %s)" % str(mods_out))
	var v3 := H.spawn(w, hd, Vector2(0, 900), C.TEAM_PLAYER, {"freeze": true})
	await t.step(2)
	var wc3: WeaponController = cm.controller_for(v3)
	H.set_fire(v3, true)
	var bad := 0
	for i in 90:
		await t.step(1)
		var s: Dictionary = H.projectiles_sane(proj, "from_dict hostile mods tick %d" % i)
		if not s.is_empty():
			bad += 1
	H.set_fire(v3, false)
	t.eq(bad, 0, "hostile-mod ship fires bounded finite projectiles (no hang, no NaN/INF)")
	t.gt(float(wc3.shots_fired), 0.0, "hostile-mod ship actually fires")
	proj.clear()
	# 4) build_effects raw mod entries: stacks must be clamped to the mod's max from mods.json so
	# overcharge multipliers (and explosive radii) stay finite/bounded.
	var effs: Array[ProjEffect] = WeaponController.build_effects(DB.weapon("pulse"), [{"id": "overcharge", "n": 1000000}])
	var stacks_seen: int = effs[0].stacks if effs.size() > 0 else -1
	var mults: Dictionary = WeaponController.shot_multipliers(effs)
	t.ok(stacks_seen >= 1 and stacks_seen <= int(DB.mod("overcharge").get("max", 3)), "build_effects clamps raw mod stacks to mods.json max (got stacks=%d, max=%d)" % [stacks_seen, int(DB.mod("overcharge").get("max", 3))])
	t.ok(is_finite(float(mults["dmg"])) and is_finite(float(mults["heat"])) and is_finite(float(mults["energy"])), "raw huge overcharge stack produces finite shot multipliers (got dmg=%s heat=%s energy=%s)" % [str(mults["dmg"]), str(mults["heat"]), str(mults["energy"])])
	var blow: Array[ProjEffect] = WeaponController.build_effects(DB.weapon("mine"), [{"id": "explosive", "n": 1000000}])
	var blow_stacks: int = blow[blow.size() - 1].stacks if blow.size() > 0 else -1
	t.ok(blow_stacks <= int(DB.mod("explosive").get("max", 1)), "build_effects clamps explosive mod stacks to max (got %d; an unclamped radius %d px would hang collect_parts_near)" % [blow_stacks, int(26.0 * (1.0 + 0.5 * maxf(float(blow_stacks - 1), 0.0)))])
	await H.free_world(t, w)
