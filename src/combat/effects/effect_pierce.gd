class_name EffectPierce
extends ProjEffect
## Pierce: passes through count*stacks parts, losing (1 - falloff) damage each time.

func on_hit(p: ProjEffect.Ctx, hit: Dictionary) -> bool:
	var i: int = p.effect_idx
	if i < 0 or i >= p.pierce_left.size():
		return false
	if p.pierce_left[i] <= 0:
		return false
	var uid: int = int(hit.get("uid", 0))
	if uid == 0:
		return false
	p.pierce_left[i] -= 1
	p.hit_set[uid] = true
	p.dmg *= float(params.get("falloff", 0.85))
	return true
