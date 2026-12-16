class_name ProjEffect
extends RefCounted
## Base class of every composable weapon-mod effect. Hooks are called by Projectiles in order.
## `params` are the per-stack values from data/mods.json (read-only, shared between effects).
##
## `Ctx` (inner class) is the per-projectile effect context. One instance is kept per projectile
## slot and reused; effects share only this context, so any combination of mods works.

var type: String = ""
var stacks: int = 1
var params: Dictionary = {}
var mod_id: String = ""

## Per-projectile effect context (one RefCounted per projectile slot, reused).
class Ctx extends RefCounted:
	var pid: int = -1
	var pos: Vector2 = Vector2.ZERO
	var vel: Vector2 = Vector2.ZERO
	var dmg: float = 0.0
	var life: float = 0.0
	var age: float = 0.0
	var team: int = C.TEAM_NEUTRAL
	var shooter: Node = null
	var shooter_vessel: Vessel = null
	var spec: Dictionary = {}
	var projectiles: Node = null          # the Projectiles node (untyped to avoid a class cycle)
	var hit_set: Dictionary = {}          # part uid -> true (parts this projectile already hit)
	var type: String = "kinetic"
	var size: float = 3.0
	var color: Color = Color.WHITE
	var weapon: String = ""
	var gravity_pull: float = 1.0
	var effect_idx: int = -1
	var pierce_left: PackedInt32Array = PackedInt32Array()
	var bounce_left: PackedInt32Array = PackedInt32Array()
	var hit_triggered: PackedByteArray = PackedByteArray()
	var dead: bool = false
	var is_nanite: bool = false
	var has_step: bool = false
	var serial: int = 0
	var speed: float = 0.0
	var split_budget: int = 0
	## Shared [remaining children] for one shot family (parent + every split descendant), so
	## nested spawn_child calls can never create more than 12 descendants per original shot.
	var split_shared: Array = []

	## Key of a part for the already-hit set: parts are numbered per vessel (every design starts
	## at uid 1), so hits are tracked per (vessel instance, part uid).
	func hit_key(v: Vessel, uid: int) -> int:
		if v != null and is_instance_valid(v):
			return v.get_instance_id() * 1048576 + (uid & 0xFFFFF)
		return uid

	## Records that this projectile (family) already hit `uid` on `v`.
	func mark_hit(v: Vessel, uid: int) -> void:
		hit_set[hit_key(v, uid)] = true

	## True when `uid` on `v` was already hit by this projectile (pierce / bounce bookkeeping).
	func was_hit(v: Vessel, uid: int) -> bool:
		return hit_set.has(hit_key(v, uid))

	## Marks the projectile for ending after the current hook (on_end still runs).
	func kill() -> void:
		dead = true

	## Spawns a child projectile from this one's slot (used by split).
	func spawn_child(dir: Vector2, overrides: Dictionary = {}) -> int:
		if projectiles == null:
			return -1
		return int(projectiles.spawn_child(pid, dir, overrides))

	## Area explosion at `at` (damages hostile parts/characters, pushes vessels, emits fx_explosion).
	func explode(at: Vector2, radius: float, dmg_amount: float, dmg_type: String) -> void:
		if projectiles != null:
			projectiles.explode_at(self, at, radius, dmg_amount, dmg_type)

	## Lightning arc / direct arc damage. `to` may be a Vector2 or a target dictionary
	## {pos, vessel, uid, node}.
	func arc(from: Vector2, to: Variant, dmg_amount: float, dmg_type: String) -> void:
		if projectiles != null:
			projectiles.arc_at(self, from, to, dmg_amount, dmg_type)

	## Nearest hostile vessel or registered character target within range:
	## {pos, vel, vessel, node} or {} when nothing is in range.
	func find_target(at: Vector2, range_px: float) -> Dictionary:
		if projectiles == null:
			return {}
		return projectiles.find_target_for(self, at, range_px)

	## Hostile vessels whose bounding circle overlaps range around pos (excluding the shooter).
	func find_hostile_vessels(at: Vector2, range_px: float) -> Array:
		if projectiles == null:
			return []
		var ex: Vessel = null
		if is_instance_valid(shooter_vessel):
			ex = shooter_vessel
		return projectiles.hostile_vessels_within(at, range_px, team, ex)

	## Instance id of the shooter vessel, or -1 when it was freed / never had one.
	func shooter_id() -> int:
		if is_instance_valid(shooter_vessel):
			return shooter_vessel.get_instance_id()
		return -1

	## The shooter node if it still exists, else null.
	func shooter_node() -> Node:
		if is_instance_valid(shooter):
			return shooter as Node
		return null

	## Unique parts touched by a circle (sampled on a 16 px grid): Array of {vessel, uid}.
	func collect_parts(at: Vector2, radius: float) -> Array:
		if projectiles == null:
			return []
		return projectiles.collect_parts_near(at, radius)

## Split, on fire.
func on_fire(_p: Ctx) -> void:
	pass

## Homing, proximity, gravity bending.
func on_step(_p: Ctx, _delta: float) -> void:
	pass

## Returns true when the projectile survives the hit (pierce / bounce).
func on_hit(_p: Ctx, _hit: Dictionary) -> bool:
	return false

## Projectile ended (hit that was not survived, life expiry, proximity fuse).
func on_end(_p: Ctx, _hit: Dictionary) -> void:
	pass

## Creates the effect for a mod id from data/mods.json. Returns null for unknown mods.
static func create(mod_id_in: String, stacks_in: int) -> ProjEffect:
	if not DB.mods.has(mod_id_in):
		return null
	var md: Dictionary = DB.mods[mod_id_in]
	var eff_type: String = str(md.get("effect", ""))
	var pv: Variant = md.get("params", {})
	var eff_params: Dictionary = pv if pv is Dictionary else {}
	var eff: ProjEffect = create_typed(eff_type, stacks_in, eff_params)
	if eff != null:
		eff.mod_id = mod_id_in
	return eff

## Creates an effect from an explicit effect type and parameter dictionary (used for weapon
## base effects such as splash / homing / pierce / emp / proximity).
static func create_typed(eff_type: String, stacks_in: int, eff_params: Dictionary) -> ProjEffect:
	var eff: ProjEffect = null
	match eff_type:
		"split":
			eff = EffectSplit.new()
		"homing":
			eff = EffectHoming.new()
		"bounce":
			eff = EffectBounce.new()
		"pierce":
			eff = EffectPierce.new()
		"explosive":
			eff = EffectExplosive.new()
		"emp":
			eff = EffectEmp.new()
		"fire":
			eff = EffectFire.new()
		"chain":
			eff = EffectChain.new()
		"gravity":
			eff = EffectGravity.new()
		"cryo":
			eff = EffectCryo.new()
		"corrosive":
			eff = EffectCorrosive.new()
		"proximity":
			eff = EffectProximity.new()
		"nanite":
			eff = EffectNanite.new()
		"overcharge":
			eff = EffectOvercharge.new()
		"siphon":
			eff = EffectSiphon.new()
		_:
			return null
	eff.type = eff_type
	eff.stacks = maxi(1, stacks_in)
	eff.params = eff_params
	return eff
