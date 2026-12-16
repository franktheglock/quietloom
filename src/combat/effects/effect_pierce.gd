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
	var hv: Variant = hit.get("vessel", null)
	var h_vessel: Vessel = hv if (hv is Vessel and is_instance_valid(hv)) else null
	p.pierce_left[i] -= 1
	p.mark_hit(h_vessel, uid)
	var fall: float = float(params.get("falloff", 0.85))
	p.dmg *= clampf(fall if is_finite(fall) else 0.85, 0.05, 1.0)
	return true
