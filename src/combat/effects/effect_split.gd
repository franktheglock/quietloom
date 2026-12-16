class_name EffectSplit
extends ProjEffect
## Split: on fire, spawns count*stacks children in a fan centred on the parent direction.
## Each child carries every other effect of the parent, at dmg_mult damage. 12 children max per shot.

const MAX_CHILDREN := 12

func on_fire(p: ProjEffect.Ctx) -> void:
	var n: int = int(params.get("count", 2)) * stacks
	if n <= 0:
		return
	n = mini(n, p.split_budget)
	if n <= 0:
		return
	p.split_budget -= n
	var spread: float = deg_to_rad(float(params.get("spread", 12.0)))
	var dmg_mult: float = float(params.get("dmg_mult", 0.7))
	var base_dir: Vector2 = p.vel
	if base_dir.length_squared() < 0.000001:
		base_dir = Vector2.RIGHT
	base_dir = base_dir.normalized()
	var parent_effects: Array = p.spec.get("effects", [])
	var child_effects: Array = []
	for e: Variant in parent_effects:
		if e is ProjEffect and (e as ProjEffect).type != "split":
			child_effects.append(e)
	var child_dmg: float = p.dmg * dmg_mult
	for i in n:
		var off: float = (float(i) - float(n - 1) * 0.5) * spread
		var d: Vector2 = base_dir.rotated(off)
		p.spawn_child(d, {"dmg": child_dmg, "effects": child_effects})
