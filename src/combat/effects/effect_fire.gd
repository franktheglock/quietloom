class_name EffectFire
extends ProjEffect
## Fire: sets the hit part burning for dur seconds at dps*stacks.

func on_hit(p: ProjEffect.Ctx, hit: Dictionary) -> bool:
	var vv: Variant = hit.get("vessel", null)
	if not is_instance_valid(vv) or not (vv is Vessel):
		return false
	var vessel: Vessel = vv
	var uid: int = int(hit.get("uid", 0))
	if uid == 0 or vessel.design == null:
		return false
	vessel.apply_burn(uid, float(params.get("dps", 6.0)) * float(stacks), float(params.get("dur", 4.0)))
	return false
