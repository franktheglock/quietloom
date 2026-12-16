extends RefCounted
## Shared helpers for the combat breaker suites (no class_name on purpose).

static func make_world(t: TestCtx, wname: String = "CombatBreakerWorld") -> Node2D:
	var w := Node2D.new()
	w.name = wname
	t.tree.root.add_child(w)
	Game.world = w
	return w

static func free_world(t: TestCtx, w: Node) -> void:
	if w != null and is_instance_valid(w):
		if Game.world == w:
			Game.world = null
		w.queue_free()
		await t.step(3)

static func add_cm(w: Node) -> CombatManager:
	var cm := CombatManager.new()
	cm.name = "CombatManager"
	w.add_child(cm)
	return cm

static func spawn(w: Node, d: ShipDesign, pos: Vector2, team: int = C.TEAM_PLAYER, opts: Dictionary = {}) -> Vessel:
	var v := Vessel.new()
	v.name = "V"
	w.add_child(v)
	var o: Dictionary = opts.duplicate()
	o["pos"] = pos
	o["team"] = team
	v.setup(d, o)
	if bool(o.get("freeze", false)):
		v.freeze_mode = RigidBody2D.FREEZE_MODE_STATIC
		v.freeze = true
		v.linear_velocity = Vector2.ZERO
		v.angular_velocity = 0.0
		v.reset_physics_interpolation()
	return v

static func is_finite_vec(v: Vector2) -> bool:
	return is_finite(v.x) and is_finite(v.y)

static func state_finite(v: Vessel) -> bool:
	if v == null or not is_instance_valid(v):
		return false
	if not is_finite_vec(v.global_position) or not is_finite_vec(v.linear_velocity):
		return false
	if not is_finite(v.rotation) or not is_finite(v.angular_velocity):
		return false
	if not is_finite(v.energy) or not is_finite(v.fuel) or not is_finite(v.shield):
		return false
	if not is_finite(v.heat) or not is_finite(v.power_ratio):
		return false
	for k_v: Variant in v.hp:
		if not is_finite(float(v.hp[k_v])):
			return false
	return true

## Every live projectile has finite pos, vel, dmg and the active list is consistent.
static func projectiles_sane(proj: Projectiles, label: String = "") -> Dictionary:
	var bad := {}
	if proj.active_count() > Projectiles.CAPACITY:
		bad["over_cap"] = proj.active_count()
	var seen := {}
	for id: int in proj.active_ids():
		if seen.has(id):
			bad["duplicate_active_id"] = id
		seen[id] = true
		if not proj.is_alive(id):
			bad["active_but_not_alive"] = id
		var info: Dictionary = proj.projectile_info(id)
		if info.is_empty():
			bad["no_info"] = id
			continue
		var p: Vector2 = info["pos"]
		var v: Vector2 = info["vel"]
		var d: float = float(info["dmg"])
		if not is_finite_vec(p) or not is_finite_vec(v) or not is_finite(d):
			bad["non_finite"] = {"id": id, "pos": p, "vel": v, "dmg": d}
			break
		var life: float = float(info["life"])
		var age: float = float(info["age"])
		if not is_finite(life) or not is_finite(age):
			bad["non_finite_time"] = {"id": id, "life": life, "age": age}
			break
		if age > 60.0:
			bad["ancient"] = {"id": id, "age": age}
			break
	if bad.is_empty():
		return {}
	bad["label"] = label
	return bad

static func hp_snapshot(v: Vessel) -> Dictionary:
	var out := {}
	for uid_v: Variant in v.design.parts:
		out[int(uid_v)] = float(v.hp.get(int(uid_v), 0.0))
	return out

static func total_hp(v: Vessel) -> float:
	var s := 0.0
	for uid_v: Variant in v.design.parts:
		s += maxf(float(v.hp.get(int(uid_v), 0.0)), 0.0)
	return s

static func restore_hp(v: Vessel) -> void:
	for uid_v: Variant in v.design.parts:
		var uid: int = int(uid_v)
		v.hp[uid] = v.part_hp_max(uid)

static func spec(dmg: float, speed: float = 900.0, life: float = 1.2, effects: Array = [], size: float = 3.0, type: String = "kinetic") -> Dictionary:
	return {
		"dmg": dmg, "type": type, "speed": speed, "life": life, "size": size,
		"color": Color(0.5, 0.9, 1.0), "effects": effects, "weapon": "test",
	}

static func fx(effect: String, stacks: int = 1) -> ProjEffect:
	return ProjEffect.create(effect, stacks)

static func block_design() -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "Block"
	for y in 3:
		for x in 3:
			if x == 1 and y == 1:
				d.add_part("cockpit", Vector2i(x, y))
			else:
				d.add_part("hull", Vector2i(x, y))
	return d

static func row_design(n: int, cockpit_at: int = 0, part: String = "hull") -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "Row"
	for x in n:
		if x == cockpit_at:
			d.add_part("cockpit", Vector2i(x, 0))
		else:
			d.add_part(part, Vector2i(x, 0))
	return d

static func col_design(n: int, cockpit_at: int = 0, part: String = "hull") -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "Col"
	for y in n:
		if y == cockpit_at:
			d.add_part("cockpit", Vector2i(0, y))
		else:
			d.add_part(part, Vector2i(0, y))
	return d

## Small armed ship: weapon at (0,0) facing +X, battery, reactor, radiator, cargo, cockpit.
static func gun_design(weapon_part: String = "wpn_pulse", opts: Dictionary = {}) -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "Gunboat"
	var w_uid: int = d.add_part(weapon_part, Vector2i(0, 0), 0)
	d.add_part("battery", Vector2i(1, 0), 0)
	if bool(opts.get("reactor", true)):
		d.add_part("reactor_s", Vector2i(2, 0), 0)
		d.add_part("radiator", Vector2i(3, 0), 0)
		d.add_part("cargo_s", Vector2i(4, 0), 0)
	else:
		d.add_part("radiator", Vector2i(2, 0), 0)
		d.add_part("cargo_s", Vector2i(3, 0), 0)
	d.add_part("cockpit", Vector2i(1, 1), 0)
	if bool(opts.get("heat_bank", false)):
		d.add_part("radiator", Vector2i(2, 1), 0)
		d.add_part("radiator", Vector2i(3, 1), 0)
	d.parts[w_uid]["key"] = str(opts.get("key", "part_1"))
	d.parts[w_uid]["toggle"] = bool(opts.get("toggle", false))
	d.parts[w_uid]["channel"] = str(opts.get("channel", ""))
	var mods: Array = opts.get("mods", [])
	if not mods.is_empty():
		d.parts[w_uid]["mods"] = mods.duplicate(true)
	return d

static func set_fire(v: Vessel, on: bool, slot: String = "part_1") -> void:
	var fire: Dictionary = v.control.get("fire", {})
	if on:
		fire[slot] = true
	else:
		fire.erase(slot)
	v.control["fire"] = fire

static func step_until_empty(t: TestCtx, proj: Projectiles, max_frames: int = 600) -> int:
	var n := 0
	while proj.active_count() > 0 and n < max_frames:
		await t.step(1)
		n += 1
	return n

static func all_mods_entries(max_only: bool = true) -> Array:
	var out: Array = []
	for id_v: Variant in DB.mods.keys():
		var id := str(id_v)
		out.append({"id": id, "n": int(DB.mod(id).get("max", 1)) if max_only else 1})
	return out

static func total_shots(cm: CombatManager, vessels: Array) -> int:
	var n := 0
	for v: Vessel in vessels:
		if v == null or not is_instance_valid(v):
			continue
		var wc: WeaponController = cm.controller_for(v)
		if wc != null:
			n += wc.shots_fired
	return n
