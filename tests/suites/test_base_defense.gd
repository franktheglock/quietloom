extends RefCounted
## Base defense (Milestone 5b): shield absorption before module damage, shield regeneration,
## turret targeting/firing at creatures (14 dmg @ 2/s, 420 px range, nearest first, aim + tracer),
## module destruction + explosion FX event, outpost core destruction, reactor chain explosions,
## rate-limited "Base under attack!" toast, power-loss brownout disabling consumers and lamps,
## and Creative-mode invulnerability.

const PART_IDS: Array[String] = [
	"outpost_core", "solar_panel", "wind_turbine", "reactor", "battery", "storage_vault",
	"refiner", "fabricator", "miner", "landing_pad", "turret", "shield_projector", "lamp",
	"wall", "drone_pad",
]

class FakePlanet extends Node2D:
	var center: Vector2 = Vector2.ZERO
	var radius: float = 1600.0
	var biome: Dictionary = {"windy": false}
	var biome_id: String = "verdant"
	var seed_value: int = 1
	var kind: String = "planet"
	var daylight_value: float = 1.0
	var creatures: Array = []

	func setup_fake(p_seed: int, p_center: Vector2 = Vector2.ZERO, p_radius: float = 1600.0) -> void:
		seed_value = p_seed
		center = p_center
		radius = p_radius
		position = p_center
		set_meta("base_planet_key", "%d:planet:%d:%d" % [p_seed, p_seed, p_seed])

	func daylight() -> float:
		return daylight_value

	func _origin() -> Vector2:
		return center - Vector2(radius, radius)

	func tile_to_world(tx: int, ty: int) -> Vector2:
		return _origin() + Vector2((float(tx) + 0.5) * 16.0, (float(ty) + 0.5) * 16.0)

	func world_to_tile(world_pos: Vector2) -> Vector2i:
		var o := _origin()
		return Vector2i(floori((world_pos.x - o.x) / 16.0), floori((world_pos.y - o.y) / 16.0))

	func contains_world(p: Vector2) -> bool:
		return p.distance_squared_to(center) <= radius * radius

	func is_walkable_at(p: Vector2) -> bool:
		return contains_world(p)

	func get_creatures() -> Array:
		return creatures.duplicate()

class FakeCreature extends RefCounted:
	var alive: bool = true
	var pos: Vector2 = Vector2.ZERO
	var hp: float = 40.0
	var max_hp: float = 40.0
	var hits: int = 0
	var total_dmg: float = 0.0

	func get_world_pos() -> Vector2:
		return pos

	func take_damage(amount: float, _dmg_type: String = "kinetic", _source: Node = null) -> void:
		if not alive:
			return
		hits += 1
		total_dmg += amount
		hp -= amount
		if hp <= 0.0:
			hp = 0.0
			alive = false

var _junk: Array[Node] = []
var _toasts: Array[String] = []
var _explosions: Array[Dictionary] = []
var _destroyed_parts: Array[Dictionary] = []
var _destroyed_bases: Array[Dictionary] = []

func run(t: TestCtx) -> void:
	await t.step(1)
	var prev_mode := Game.mode
	Game.mode = C.GAME_NORMAL
	Ev.on("toast", _on_toast)
	Ev.on("fx_explosion", _on_explosion)
	Ev.on("base_part_destroyed", _on_part_destroyed)
	Ev.on("base_destroyed", _on_base_destroyed)
	_test_fort_and_shield(t)
	_free_junk(t)
	await t.step(1)
	_test_turret_and_power_loss(t)
	_free_junk(t)
	await t.step(1)
	_test_destruction(t)
	_free_junk(t)
	await t.step(1)
	_test_reactor_chain(t)
	_free_junk(t)
	await t.step(1)
	_test_attack_toast_and_creative(t)
	_free_junk(t)
	await t.step(1)
	Game.mode = prev_mode
	Ev.off("toast", _on_toast)
	Ev.off("fx_explosion", _on_explosion)
	Ev.off("base_part_destroyed", _on_part_destroyed)
	Ev.off("base_destroyed", _on_base_destroyed)
	if t.tree.paused:
		t.tree.paused = false

func _on_toast(d: Dictionary) -> void:
	var text := str(d.get("text", ""))
	if text != "":
		_toasts.append(text)
		while _toasts.size() > 120:
			_toasts.remove_at(0)

func _on_explosion(d: Dictionary) -> void:
	_explosions.append(d.duplicate())

func _on_part_destroyed(d: Dictionary) -> void:
	_destroyed_parts.append(d.duplicate())

func _on_base_destroyed(d: Dictionary) -> void:
	_destroyed_bases.append(d.duplicate())

func _free_junk(t: TestCtx) -> void:
	for n_v: Variant in _junk:
		if n_v is Node and is_instance_valid(n_v):
			var n: Node = n_v as Node
			if n.is_inside_tree():
				if n.get_parent() != null:
					n.get_parent().remove_child(n)
				n.queue_free()
			else:
				n.free()
	_junk.clear()
	if t.tree.paused:
		t.tree.paused = false

func _rich_inv() -> Inventory:
	var inv := Inventory.new(false)
	for rid_v: Variant in DB.resources.keys():
		inv.bank[str(rid_v)] = 100000
	inv.credits = 100000
	return inv

func _new_env(t: TestCtx, seed_state: int) -> Dictionary:
	var planet := FakePlanet.new()
	planet.name = "DefensePlanet_%d" % seed_state
	planet.setup_fake(seed_state, Vector2.ZERO, 1600.0)
	t.tree.root.add_child(planet)
	_junk.append(planet)
	var world := Node2D.new()
	world.name = "DefenseViewWorld_%d" % seed_state
	t.tree.root.add_child(world)
	_junk.append(world)
	var mgr := BaseManager.new()
	mgr.inventory = _rich_inv()
	mgr.view_parent = world
	mgr.register_planet(planet)
	_junk.append(mgr)
	return {"manager": mgr, "inventory": mgr.inventory, "planet": planet, "world": world}

func _count_toast(text: String) -> int:
	var n := 0
	for s: String in _toasts:
		if s == text:
			n += 1
	return n

func _place_ok(mgr: BaseManager, base_id: String, part_id: String, origin: Vector2i, planet: FakePlanet) -> bool:
	var r := mgr.place_part(base_id, part_id, origin, planet)
	if not bool(r.get("ok", false)):
		print("   defense setup place failed: %s at %s: %s" % [part_id, str(origin), str(r.get("reason", ""))])
		return false
	return true

## Builds a fully powered fort: core (4) + 5 solar (30) = 34 gen; shield 20 + turret 4 +
## lamp 1 + refiner 8 = 33 demand -> ratio 1.
func _build_fort(t: TestCtx, seed_state: int) -> Dictionary:
	var env := _new_env(t, seed_state)
	var mgr: BaseManager = env["manager"]
	var planet: FakePlanet = env["planet"]
	var o := Vector2i(50, 50)
	var rid := str(mgr.place_part("", "outpost_core", o, planet).get("base_id", ""))
	var origins := {"core": o, "shield": Vector2i(56, 50), "turret": Vector2i(56, 52), "lamp": Vector2i(56, 53), "refiner": Vector2i(56, 54)}
	for i in 5:
		var so := Vector2i(54, 50 + i)
		_place_ok(mgr, rid, "solar_panel", so, planet)
		origins["solar_%d" % i] = so
	_place_ok(mgr, rid, "shield_projector", origins["shield"] as Vector2i, planet)
	_place_ok(mgr, rid, "turret", origins["turret"] as Vector2i, planet)
	_place_ok(mgr, rid, "lamp", origins["lamp"] as Vector2i, planet)
	_place_ok(mgr, rid, "refiner", origins["refiner"] as Vector2i, planet)
	env["base"] = mgr.base_by_id(rid)
	env["origins"] = origins
	return env

# =============================================================================================
# Shield absorption / regeneration / projector bypass
# =============================================================================================

func _test_fort_and_shield(t: TestCtx) -> void:
	print("   -- shield absorption & regeneration --")
	var env := _build_fort(t, 201)
	var mgr: BaseManager = env["manager"]
	var planet: FakePlanet = env["planet"]
	var base: PlayerBase = env["base"]
	var origins: Dictionary = env["origins"]
	t.ok(base != null, "fort base exists")
	if base == null:
		return
	var core_o: Vector2i = origins["core"]
	var lamp_o: Vector2i = origins["lamp"]
	var shield_o: Vector2i = origins["shield"]
	mgr.tick_all(0.1, planet)
	t.approx(base.power_gen, 34.0, 0.01, "fort generates 34 power (core 4 + 5 solar 30)")
	t.approx(base.power_demand, 33.0, 0.01, "fort draws 33 power (shield 20 + turret 4 + lamp 1 + refiner 8)")
	t.approx(base.power_ratio, 1.0, 0.001, "fort has full power ratio")
	t.approx(base.shield, BaseDefense.SHIELD_CAP, 0.01, "shield projector starts with a full 400-point pool")
	t.eq(mgr.module_powered(base, shield_o), true, "shield projector is powered")
	# Shield absorbs damage before modules.
	var core_hp0 := float(base.modules[core_o]["hp"])
	var r1 := mgr.damage_module(base, core_o, 120.0, "kinetic")
	t.approx(float(r1.get("absorbed", 0.0)), 120.0, 0.01, "damage 120 is fully absorbed by the shield")
	t.approx(float(r1.get("dealt", -1.0)), 0.0, 0.01, "no damage reaches the module while shield holds")
	t.eq(bool(r1.get("destroyed", true)), false, "module not destroyed")
	t.approx(base.shield, 280.0, 0.01, "shield pool drops to 280")
	t.approx(float(base.modules[core_o]["hp"]), core_hp0, 0.01, "core hp unchanged after absorbed hit")
	# Overflow splits between shield and module hp.
	var r2 := mgr.damage_module(base, core_o, 300.0, "kinetic")
	t.approx(float(r2.get("absorbed", 0.0)), 280.0, 0.01, "shield absorbs its remaining 280")
	t.approx(float(r2.get("dealt", 0.0)), 20.0, 0.01, "overflow 20 reaches the module")
	t.approx(base.shield, 0.0, 0.01, "shield pool is empty")
	t.approx(float(base.modules[core_o]["hp"]), core_hp0 - 20.0, 0.01, "core hp drops by the overflow amount")
	# Empty shield: full damage goes to the module.
	var r3 := mgr.damage_module(base, core_o, 50.0, "kinetic")
	t.approx(float(r3.get("absorbed", 0.0)), 0.0, 0.01, "empty shield absorbs 0")
	t.approx(float(r3.get("dealt", 0.0)), 50.0, 0.01, "full 50 damage hits the module")
	t.approx(float(base.modules[core_o]["hp"]), core_hp0 - 70.0, 0.01, "core hp reduced by 50 more")
	# Shield regeneration: 15 / s while projector is powered and enabled.
	mgr.tick_all(1.0, planet)
	t.approx(base.shield, 15.0, 0.2, "shield regenerates 15 points in 1 s")
	mgr.tick_all(2.0, planet)
	t.approx(base.shield, 45.0, 0.3, "shield regenerates 15 / s over 2 more seconds")
	# Clamped at 400.
	base.shield = 395.0
	mgr.tick_all(2.0, planet)
	t.approx(base.shield, BaseDefense.SHIELD_CAP, 0.01, "shield regeneration clamps at 400")
	# Disabled projector bypasses the shield (existing pool stays untouched).
	base.shield = 150.0
	t.eq(mgr.toggle_part(base.id, shield_o), true, "projector disabled")
	mgr.tick_all(1.0, planet)
	t.approx(base.shield, 150.0, 0.01, "disabled projector does not regenerate the shield")
	var lamp_hp0 := float(base.modules[lamp_o]["hp"])
	var rd := mgr.damage_module(base, lamp_o, 12.0, "kinetic")
	t.approx(float(rd.get("absorbed", 0.0)), 0.0, 0.01, "disabled projector absorbs no damage")
	t.approx(float(rd.get("dealt", 0.0)), 12.0, 0.01, "damage bypasses the disabled shield")
	t.approx(float(base.modules[lamp_o]["hp"]), lamp_hp0 - 12.0, 0.01, "lamp took the full 12 damage")
	t.approx(base.shield, 150.0, 0.01, "bypassed shield pool still holds 150")
	t.eq(mgr.toggle_part(base.id, shield_o), true, "projector re-enabled")
	mgr.tick_all(1.0, planet)
	t.approx(base.shield, 165.0, 0.2, "re-enabled projector regenerates again")

# =============================================================================================
# Turrets + power loss / brownout
# =============================================================================================

func _test_turret_and_power_loss(t: TestCtx) -> void:
	print("   -- turrets & power loss --")
	var env := _build_fort(t, 202)
	var mgr: BaseManager = env["manager"]
	var planet: FakePlanet = env["planet"]
	var base: PlayerBase = env["base"]
	var origins: Dictionary = env["origins"]
	var inv: Inventory = env["inventory"]
	if base == null:
		return
	var turret_o: Vector2i = origins["turret"]
	var lamp_o: Vector2i = origins["lamp"]
	var ref_o: Vector2i = origins["refiner"]
	var core_o: Vector2i = origins["core"]
	mgr.tick_all(0.1, planet)
	t.eq(mgr.module_powered(base, turret_o), true, "turret is powered in the fort")
	t.ok(base.view != null and is_instance_valid(base.view), "base view exists under view_parent")
	var lamp_light: PointLight2D = base.view.get_lamp_light(lamp_o) if base.view != null and is_instance_valid(base.view) else null
	t.ok(lamp_light != null, "lamp module creates a PointLight2D")
	if lamp_light != null:
		t.eq(lamp_light.enabled, true, "lamp light enabled when powered")
		t.gt(lamp_light.energy, 0.4, "powered lamp has healthy light energy")
	var turret_pos := base.module_world_center(base.modules[turret_o])
	# Nearest creature is targeted first.
	var near_c := FakeCreature.new()
	near_c.pos = turret_pos + Vector2(100.0, 0.0)
	planet.creatures.append(near_c)
	var far_c := FakeCreature.new()
	far_c.pos = turret_pos + Vector2(300.0, 0.0)
	planet.creatures.append(far_c)
	base.tracers.clear()
	mgr.tick_all(0.3, planet)
	t.approx(near_c.total_dmg, 14.0, 0.01, "first turret shot deals exactly 14 damage")
	t.eq(near_c.hits, 1, "nearest creature was hit once")
	t.eq(far_c.hits, 0, "farther creature was not targeted yet")
	t.ok(base.tracers.size() >= 1, "turret shot adds a visible tracer")
	if not base.tracers.is_empty():
		var tr: Dictionary = base.tracers[base.tracers.size() - 1]
		var to_v: Variant = tr.get("to", Vector2.ZERO)
		t.ok(to_v is Vector2 and (to_v as Vector2).distance_to(near_c.pos) < 0.5, "tracer ends at the target position")
		var from_v: Variant = tr.get("from", Vector2.ZERO)
		t.ok(from_v is Vector2 and (from_v as Vector2).distance_to(turret_pos) < 16.0, "tracer starts at the turret")
	var custom: Dictionary = base.modules[turret_o].get("custom", {})
	var aim := float(custom.get("aim", 99.0))
	t.approx(aim, 0.0, 0.05, "turret aims at the target (+X = 0 rad)")
	# 2 shots/s: over 2 more seconds the nearest creature dies and the turret turns to the next one.
	mgr.tick_all(2.0, planet)
	t.eq(near_c.alive, false, "turret kills the nearest creature")
	t.ok(near_c.hits >= 3, "kill needed at least 3 hits of 14 (%d hits)" % near_c.hits)
	# Next target in range was engaged during those ticks.
	mgr.tick_all(2.0, planet)
	t.eq(far_c.alive, false, "turret then kills the next creature in range")
	# Out of range (420 px) creature is ignored until it approaches.
	var out_c := FakeCreature.new()
	out_c.pos = turret_pos + Vector2(500.0, 0.0)
	planet.creatures.append(out_c)
	mgr.tick_all(1.0, planet)
	t.eq(out_c.hits, 0, "turret ignores creatures beyond 420 px")
	out_c.pos = turret_pos + Vector2(0.0, 320.0)
	mgr.tick_all(1.0, planet)
	t.gt(float(out_c.hits), 0.0, "turret opens fire once the creature enters 420 px")
	aim = float((base.modules[turret_o].get("custom", {}) as Dictionary).get("aim", 0.0))
	t.approx(absf(aim), PI * 0.5, 0.08, "turret aim rotates toward the new target")
	out_c.alive = false
	# Disabled turret does not fire.
	planet.creatures.clear()
	var d_c := FakeCreature.new()
	d_c.pos = turret_pos + Vector2(120.0, 0.0)
	planet.creatures.append(d_c)
	t.eq(mgr.toggle_part(base.id, turret_o), true, "turret disabled")
	mgr.tick_all(1.0, planet)
	t.eq(d_c.hits, 0, "disabled turret does not fire")
	t.eq(mgr.toggle_part(base.id, turret_o), true, "turret re-enabled")
	planet.creatures.clear()
	# ---- power loss: disable core and every solar panel ----
	base.modules[ref_o]["tick"] = 0.0
	inv.bank["ferrite_ore"] = 2
	mgr.transfer(inv, base, "ferrite_ore", 2)
	mgr.tick_all(0.5, planet)
	t.eq(mgr.module_powered(base, ref_o), true, "refiner powered before power loss")
	t.eq(mgr.module_powered(base, lamp_o), true, "lamp powered before power loss")
	var ref_tick_before := float(base.modules[ref_o].get("tick", 0.0))
	t.ok(ref_tick_before > 0.3, "refiner has accumulated progress before power loss (%.2f)" % ref_tick_before)
	t.eq(mgr.toggle_part(base.id, core_o), true, "core generator disabled")
	for i in 5:
		t.eq(mgr.toggle_part(base.id, origins["solar_%d" % i] as Vector2i), true, "solar panel %d disabled" % i)
	mgr.tick_all(1.0, planet)
	t.approx(base.power_gen, 0.0, 0.01, "no generation after core + solar panels are disabled")
	t.approx(base.power_ratio, 0.0, 0.001, "base power ratio collapses to 0")
	t.eq(mgr.module_powered(base, lamp_o), false, "lamp module unpowered during blackout")
	t.eq(mgr.module_powered(base, ref_o), false, "refiner module unpowered during blackout")
	t.eq(mgr.module_powered(base, turret_o), false, "turret module unpowered during blackout")
	t.approx(float(base.modules[ref_o].get("tick", 0.0)), ref_tick_before, 0.05, "refiner stops progressing while unpowered")
	if lamp_light != null:
		t.eq(lamp_light.enabled, false, "lamp PointLight2D disabled during blackout")
		t.approx(lamp_light.energy, 0.0, 0.001, "lamp light energy dims to 0 during blackout")
	# Turret does not fire and shield does not regenerate without power.
	base.shield = 0.0
	var e_c := FakeCreature.new()
	e_c.pos = turret_pos + Vector2(150.0, 0.0)
	planet.creatures.append(e_c)
	mgr.tick_all(2.0, planet)
	t.eq(e_c.hits, 0, "unpowered turret cannot fire at a creature in range")
	t.approx(base.shield, 0.0, 0.01, "unpowered shield projector does not regenerate")
	# Restore power: consumers and lights come back.
	t.eq(mgr.toggle_part(base.id, core_o), true, "core re-enabled")
	for j in 5:
		t.eq(mgr.toggle_part(base.id, origins["solar_%d" % j] as Vector2i), true, "solar panel %d re-enabled" % j)
	mgr.tick_all(1.0, planet)
	t.approx(base.power_ratio, 1.0, 0.001, "power ratio restored")
	t.eq(mgr.module_powered(base, lamp_o), true, "lamp powered again after restoration")
	if lamp_light != null:
		t.eq(lamp_light.enabled, true, "lamp light re-enabled after restoration")
		t.gt(lamp_light.energy, 0.4, "lamp light energy restored")
	t.gt(float(e_c.hits), 0.0, "turret resumes firing after power is restored")
	t.gt(float(base.modules[ref_o].get("tick", 0.0)), ref_tick_before, "refiner resumes progress after power returns")
	t.gt(base.shield, 0.0, "shield regenerates again after power returns")

# =============================================================================================
# Module destruction, core loss, explosion FX
# =============================================================================================

func _test_destruction(t: TestCtx) -> void:
	print("   -- module destruction & explosions --")
	var env := _new_env(t, 203)
	var mgr: BaseManager = env["manager"]
	var planet: FakePlanet = env["planet"]
	var o := Vector2i(50, 50)
	var rid := str(mgr.place_part("", "outpost_core", o, planet).get("base_id", ""))
	var wall_o := Vector2i(54, 50)
	t.eq(_place_ok(mgr, rid, "wall", wall_o, planet), true, "wall placed for destruction test")
	var base := mgr.base_by_id(rid)
	_explosions.clear()
	_destroyed_parts.clear()
	_destroyed_bases.clear()
	mgr.tick_all(0.1, planet)
	# Partial damage does not destroy.
	var partial := mgr.damage_module(base, wall_o, 100.0, "kinetic")
	t.eq(bool(partial.get("destroyed", true)), false, "100 damage does not destroy a 300 hp wall")
	t.approx(float(base.modules[wall_o]["hp"]), 200.0, 0.01, "wall hp drops to 200")
	t.eq(_explosions.size(), 0, "no explosion for a surviving module")
	# Lethal damage destroys the module with explosion FX + event.
	var wall_center := base.module_world_center(base.modules[wall_o])
	var lethal := mgr.damage_module(base, wall_o, 500.0, "explosive")
	t.eq(bool(lethal.get("destroyed", false)), true, "lethal damage destroys the wall")
	t.eq(base.modules.has(wall_o), false, "destroyed wall is removed from the base")
	t.eq(_destroyed_parts.size(), 1, "base_part_destroyed event emitted once")
	if not _destroyed_parts.is_empty():
		t.eq(str(_destroyed_parts[0].get("id", "")), "wall", "destroyed part event names the wall")
		t.eq(_destroyed_parts[0].get("origin", Vector2i(-1, -1)), wall_o, "destroyed part event carries its origin")
	t.eq(_explosions.size(), 1, "destruction emits one fx_explosion event")
	if not _explosions.is_empty():
		var pos_v: Variant = _explosions[0].get("pos", null)
		t.ok(pos_v is Vector2 and (pos_v as Vector2).distance_to(wall_center) < 0.5, "explosion happens at the module centre")
		t.gt(float(_explosions[0].get("size", 0.0)), 0.0, "explosion carries a size")
	# Damaging a tile with no module returns ok false.
	var missing := mgr.damage_module(base, Vector2i(99, 99), 50.0)
	t.eq(bool(missing.get("ok", true)), false, "damage to an empty tile reports ok false")
	# Destroying the outpost core destroys the whole base.
	tok_core(t, mgr, base, o)
	t.eq(mgr.all_bases().size(), 0, "destroying the core removes the base")
	t.eq(mgr.base_by_id(rid), null, "base_by_id is null after core destruction")
	t.eq(_destroyed_bases.size(), 1, "base_destroyed event emitted for the core loss")

func tok_core(t: TestCtx, mgr: BaseManager, base: PlayerBase, core_o: Vector2i) -> void:
	var res := mgr.damage_module(base, core_o, 99999.0, "kinetic")
	t.eq(bool(res.get("destroyed", false)), true, "core destroyed by lethal damage")
	t.eq(bool(res.get("ok", false)), true, "core damage result is ok")

# =============================================================================================
# Reactor chain explosions
# =============================================================================================

func _test_reactor_chain(t: TestCtx) -> void:
	print("   -- reactor chain --")
	var env := _new_env(t, 204)
	var mgr: BaseManager = env["manager"]
	var planet: FakePlanet = env["planet"]
	var o := Vector2i(50, 50)
	var rid := str(mgr.place_part("", "outpost_core", o, planet).get("base_id", ""))
	var wall_o := Vector2i(53, 50)
	var ra_o := Vector2i(54, 50)
	var rb_o := Vector2i(56, 50)
	var rc_o := Vector2i(58, 50)
	t.eq(_place_ok(mgr, rid, "wall", wall_o, planet), true, "wall placed near reactor A")
	t.eq(_place_ok(mgr, rid, "reactor", ra_o, planet), true, "reactor A placed")
	t.eq(_place_ok(mgr, rid, "reactor", rb_o, planet), true, "reactor B placed adjacent to A")
	t.eq(_place_ok(mgr, rid, "reactor", rc_o, planet), true, "reactor C placed adjacent to B")
	var base := mgr.base_by_id(rid)
	_explosions.clear()
	_destroyed_parts.clear()
	_destroyed_bases.clear()
	mgr.tick_all(0.1, planet)
	var wall_hp0 := float(base.modules[wall_o]["hp"])
	t.approx(wall_hp0, 300.0, 0.01, "wall starts at 300 hp")
	# Destroy reactor A: its blast destroys B and C in a chain; the wall is hit once and survives.
	var res := mgr.damage_module(base, ra_o, 9999.0, "explosive")
	t.eq(bool(res.get("destroyed", false)), true, "reactor A destroyed")
	t.eq(base.modules.has(ra_o), false, "reactor A removed")
	t.eq(base.modules.has(rb_o), false, "reactor B destroyed by the chain blast")
	t.eq(base.modules.has(rc_o), false, "reactor C destroyed by the chained blast")
	t.eq(base.modules.has(o), true, "outpost core outside the blast radius survives")
	t.eq(base.modules.has(wall_o), true, "wall survives a single reactor blast")
	t.approx(float(base.modules[wall_o]["hp"]), wall_hp0 - BaseDefense.REACTOR_BLAST_DMG, 0.01, "wall took exactly one reactor blast (180)")
	t.ok(_explosions.size() >= 3, "chain emits explosion FX for every reactor (%d)" % _explosions.size())
	var reactor_events := 0
	for ev: Dictionary in _destroyed_parts:
		if str(ev.get("id", "")) == "reactor":
			reactor_events += 1
	t.eq(reactor_events, 3, "base_part_destroyed fired for all three reactors")
	t.eq(_destroyed_bases.size(), 0, "base survives the reactor chain")

# =============================================================================================
# Attack toast rate limit + Creative invulnerability
# =============================================================================================

func _test_attack_toast_and_creative(t: TestCtx) -> void:
	print("   -- attack toast rate limit & creative invulnerability --")
	var env := _new_env(t, 205)
	var mgr: BaseManager = env["manager"]
	var planet: FakePlanet = env["planet"]
	var o := Vector2i(50, 50)
	var rid := str(mgr.place_part("", "outpost_core", o, planet).get("base_id", ""))
	var wall_o := Vector2i(54, 50)
	t.eq(_place_ok(mgr, rid, "wall", wall_o, planet), true, "wall placed for toast test")
	var base := mgr.base_by_id(rid)
	_toasts.clear()
	mgr.tick_all(0.1, planet)
	mgr.damage_module(base, wall_o, 1.0)
	t.eq(_count_toast("Base under attack!"), 1, "first damage emits 'Base under attack!' toast")
	mgr.damage_module(base, wall_o, 1.0)
	mgr.damage_module(base, wall_o, 1.0)
	t.eq(_count_toast("Base under attack!"), 1, "repeated hits are rate-limited to one toast")
	mgr.tick_all(5.0, planet)
	mgr.damage_module(base, wall_o, 1.0)
	t.eq(_count_toast("Base under attack!"), 1, "still rate-limited after 5 s")
	mgr.tick_all(6.0, planet)
	mgr.damage_module(base, wall_o, 1.0)
	t.eq(_count_toast("Base under attack!"), 2, "toast allowed again after the 10 s cooldown")
	mgr.tick_all(1.0, planet)
	mgr.damage_module(base, wall_o, 1.0)
	t.eq(_count_toast("Base under attack!"), 2, "second cooldown rate-limits immediately")
	# Creative mode: modules invulnerable.
	var hp_before := float(base.modules[wall_o]["hp"])
	Game.mode = C.GAME_CREATIVE
	var r := mgr.damage_module(base, wall_o, 99999.0, "kinetic")
	t.eq(bool(r.get("blocked", false)), true, "creative damage is blocked")
	t.eq(bool(r.get("destroyed", true)), false, "creative modules never get destroyed")
	t.eq(base.modules.has(wall_o), true, "creative wall still exists after lethal hit")
	t.approx(float(base.modules[wall_o]["hp"]), hp_before, 0.01, "creative wall hp unchanged")
	t.eq(_count_toast("Base under attack!"), 2, "blocked creative damage does not emit an attack toast")
	Game.mode = C.GAME_NORMAL
