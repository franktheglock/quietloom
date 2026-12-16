class_name EffectCorrosive
extends ProjEffect
## Corrosive: strips armor from the hit part for dur seconds.

func on_hit(p: ProjEffect.Ctx, hit: Dictionary) -> bool:
	var vv: Variant = hit.get("vessel", null)
	if not is_instance_valid(vv) or not (vv is Vessel):
		return false
	var vessel: Vessel = vv
	var uid: int = int(hit.get("uid", 0))
	if uid == 0 or vessel.design == null:
		return false
	vessel.apply_shred(uid, float(params.get("shred", 0.2)) * float(stacks), float(params.get("dur", 6.0)))
	return false
