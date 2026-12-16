class_name BaseDefense
extends RefCounted
## Base defenses: turret targeting/firing at creatures, shield absorption and regeneration,
## module damage and destruction (with reactor chain explosions), and a rate-limited
## "Base under attack!" toast. Owned by BaseManager (one instance, stateless).

const SHIELD_CAP := 400.0
const SHIELD_REGEN := 15.0
const TURRET_RANGE := 420.0
const TURRET_DMG := 14.0
const TURRET_RATE := 2.0
const DEFENSE_TICK := 0.25
const ATTACK_TOAST_CD := 10.0
const REACTOR_BLAST_RADIUS := 56.0
const REACTOR_BLAST_DMG := 180.0
const MAX_CHAIN_DEPTH := 12

func tick(mgr: BaseManager, base: PlayerBase, planet: Variant, delta: float) -> void:
	if base == null or delta <= 0.0:
		return
	base.attack_toast_cd = maxf(0.0, base.attack_toast_cd - delta)
	for o_v: Variant in base.modules:
		var m: Dictionary = base.modules[o_v]
		var cv: Variant = m.get("custom", null)
		if cv is Dictionary:
			var c: Dictionary = cv as Dictionary
			var ft := float(c.get("fire_t", 0.0))
			if ft > 0.0:
				c["fire_t"] = maxf(0.0, ft - delta)
	# Shield regeneration while at least one powered projector is enabled.
	if base.shield < SHIELD_CAP:
		var active_proj := 0
		for o2_v: Variant in base.modules:
			var m2: Dictionary = base.modules[o2_v]
			if str(m2.get("id", "")) != "shield_projector":
				continue
			if not bool(m2.get("enabled", true)):
				continue
			var oo_v: Variant = m2.get("origin", Vector2i.ZERO)
			if oo_v is Vector2i and mgr.module_powered(base, oo_v as Vector2i):
				active_proj += 1
		if active_proj > 0 and base.power_ratio > 0.05:
			base.shield = minf(SHIELD_CAP, base.shield + SHIELD_REGEN * float(active_proj) * base.power_ratio * delta)
	base.defense_acc += delta
	var guard := 0
	while base.defense_acc >= DEFENSE_TICK and guard < 8:
		guard += 1
		base.defense_acc -= DEFENSE_TICK
		_tick_turrets(mgr, base, planet, DEFENSE_TICK)
	if base.defense_acc > DEFENSE_TICK * 8.0:
		base.defense_acc = 0.0

func _tick_turrets(mgr: BaseManager, base: PlayerBase, planet: Variant, step: float) -> void:
	if planet == null or not (planet is Object):
		return
	var creatures: Array = []
	if planet.has_method("get_creatures"):
		var cv: Variant = planet.call("get_creatures")
		if cv is Array:
			creatures = cv as Array
	var ratio := clampf(base.power_ratio, 0.0, 1.0)
	for o_v: Variant in base.sorted_origins():
		if not base.modules.has(o_v):
			continue
		var m: Dictionary = base.modules[o_v]
		var id := str(m.get("id", ""))
		if id != "turret":
			continue
		if not bool(m.get("enabled", true)):
			continue
		var origin_v: Variant = m.get("origin", o_v)
		if not (origin_v is Vector2i):
			continue
		var origin: Vector2i = origin_v as Vector2i
		if not mgr.module_powered(base, origin):
			continue
		var d := BaseBuild.def(id)
		var rng := float(d.get("range", TURRET_RANGE))
		var dmg := float(d.get("dmg", TURRET_DMG))
		var rate := maxf(float(d.get("rate", TURRET_RATE)), 0.01)
		var turret_pos := base.module_world_center(m)
		var custom_v: Variant = m.get("custom", null)
		if not (custom_v is Dictionary):
			custom_v = {}
			m["custom"] = custom_v
		var custom: Dictionary = custom_v as Dictionary
		var cd := maxf(0.0, float(m.get("tick", 0.0)) - step * ratio)
		m["tick"] = cd
		# Pick the nearest living creature in range.
		var target: Object = null
		var best_d2 := rng * rng
		var best_pos := Vector2.ZERO
		for c_v: Variant in creatures:
			if not (c_v is Object) or not is_instance_valid(c_v):
				continue
			var c: Object = c_v as Object
			if c.has_method("get") and c.get("alive") != null and not bool(c.get("alive")):
				continue
			if not c.has_method("take_damage"):
				continue
			var cp := _creature_pos(c)
			var d2 := turret_pos.distance_squared_to(cp)
			if d2 <= best_d2:
				best_d2 = d2
				target = c
				best_pos = cp
		if target == null:
			continue
		var dir := best_pos - turret_pos
		if dir.length_squared() < 0.0001:
			continue
		custom["aim"] = dir.angle()
		if cd > 0.0:
			continue
		m["tick"] = 1.0 / rate
		var muzzle := turret_pos + dir.normalized() * 11.0
		target.call("take_damage", dmg, "energy", null)
		mgr.add_tracer(base, muzzle, best_pos, Color(1.0, 0.76, 0.36))
		Ev.emit("fx_tracer", {"from": muzzle, "to": best_pos, "color": Color(1.0, 0.76, 0.36)})
		Sfx.play_at("hit_hull", muzzle, 0.32, 1.35)
		custom["fire_t"] = 0.12
		if not Game.is_creative():
			Ev.emit("noise", {"vessel": null, "pos": muzzle, "radius": 140.0, "kind": "turret", "source": null})

func _creature_pos(c: Object) -> Vector2:
	if c.has_method("get_world_pos"):
		var v: Variant = c.call("get_world_pos")
		if v is Vector2:
			return v as Vector2
	if c is Node2D:
		return (c as Node2D).global_position
	return Vector2.ZERO

func _has_active_shield(mgr: BaseManager, base: PlayerBase) -> bool:
	for o_v: Variant in base.modules:
		var m: Dictionary = base.modules[o_v]
		if str(m.get("id", "")) != "shield_projector":
			continue
		if not bool(m.get("enabled", true)):
			continue
		var ov: Variant = m.get("origin", Vector2i.ZERO)
		if ov is Vector2i and mgr.module_powered(base, ov as Vector2i):
			return true
	return false

func note_attack(base: PlayerBase) -> void:
	if base == null:
		return
	if base.attack_toast_cd > 0.0:
		return
	base.attack_toast_cd = ATTACK_TOAST_CD
	Ev.toast("Base under attack!", "warn")

## Applies damage to one module: shield absorbs first (when a powered projector is on), the rest
## drains module hp; at 0 hp the module is destroyed with an explosion (reactors chain).
## Creative mode modules are invulnerable.
func damage_module(mgr: BaseManager, base: PlayerBase, tile_origin: Vector2i, amount: float, _dmg_type: String = "kinetic") -> Dictionary:
	var res := {"ok": false, "absorbed": 0.0, "dealt": 0.0, "destroyed": false, "hp": 0.0, "shield": 0.0, "blocked": false}
	if base == null or not base.modules.has(tile_origin):
		return res
	var m: Dictionary = base.modules[tile_origin]
	res["ok"] = true
	res["hp"] = float(m.get("hp", 0.0))
	res["shield"] = base.shield
	if Game.is_creative():
		res["blocked"] = true
		return res
	var dmg := maxf(amount, 0.0)
	if dmg <= 0.0:
		return res
	if base.shield > 0.0 and _has_active_shield(mgr, base):
		var absorbed := minf(base.shield, dmg)
		base.shield -= absorbed
		dmg -= absorbed
		res["absorbed"] = absorbed
	if dmg > 0.0:
		var hp := maxf(0.0, float(m.get("hp", 0.0)) - dmg)
		m["hp"] = hp
		res["dealt"] = dmg
		res["hp"] = hp
		if hp <= 0.0:
			_destroy_module(mgr, base, tile_origin, 0)
			res["destroyed"] = true
	if float(res["absorbed"]) > 0.0 or float(res["dealt"]) > 0.0:
		note_attack(base)
	res["shield"] = base.shield
	mgr.sync_base_view(base)
	Ev.emit("base_changed")
	return res

func _destroy_module(mgr: BaseManager, base: PlayerBase, origin: Vector2i, chain_depth: int) -> void:
	if base == null or not base.modules.has(origin):
		return
	var m: Dictionary = base.modules[origin]
	var id := str(m.get("id", ""))
	var center := base.module_world_center(m)
	base.modules.erase(origin)
	base.powered.erase(origin)
	var size_v: Variant = m.get("size", Vector2i.ONE)
	var sz: Vector2i = size_v as Vector2i if size_v is Vector2i else Vector2i.ONE
	var blast_size := 1.0 + float(maxi(sz.x, sz.y)) * 0.5
	Ev.emit("fx_explosion", {"pos": center, "size": blast_size})
	if id == "reactor":
		blast_size += 1.4
	Sfx.play_at("explode_m" if id == "reactor" else "explode_s", center, 0.75)
	Ev.emit("base_part_destroyed", {"base_id": base.id, "origin": origin, "id": id})
	if id == "outpost_core":
		mgr.destroy_base_after_core(base)
		return
	mgr.sync_base_view(base)
	if id == "reactor" and chain_depth < MAX_CHAIN_DEPTH:
		_reactor_blast(mgr, base, center, chain_depth)
	Ev.emit("base_changed")

func _reactor_blast(mgr: BaseManager, base: PlayerBase, center: Vector2, chain_depth: int) -> void:
	Ev.emit("fx_explosion", {"pos": center, "size": 2.6})
	# Snapshot nearby modules first: destroying one reactor may destroy another reactor in its chain.
	var targets: Array[Vector2i] = []
	var r2 := REACTOR_BLAST_RADIUS * REACTOR_BLAST_RADIUS
	for o_v: Variant in base.modules.keys():
		if not (o_v is Vector2i):
			continue
		var origin: Vector2i = o_v as Vector2i
		var m: Dictionary = base.modules[origin]
		var oc := base.module_world_center(m)
		if oc.distance_squared_to(center) <= r2:
			targets.append(origin)
	for t_v: Vector2i in targets:
		if not base.modules.has(t_v):
			continue
		var tm: Dictionary = base.modules[t_v]
		var hp := maxf(0.0, float(tm.get("hp", 0.0)) - REACTOR_BLAST_DMG)
		tm["hp"] = hp
		if hp <= 0.0:
			_destroy_module(mgr, base, t_v, chain_depth + 1)
			if not mgr.has_base(base.id):
				return
	mgr.sync_base_view(base)
