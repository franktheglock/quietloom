class_name EffectCryo
extends ProjEffect
## Cryo: chills the hit vessel (power ratio reduced) for dur seconds.

func on_hit(p: ProjEffect.Ctx, hit: Dictionary) -> bool:
	var vv: Variant = hit.get("vessel", null)
	if not (vv is Vessel) or not is_instance_valid(vv):
		return false
	var vessel: Vessel = vv
	vessel.apply_chill(float(params.get("slow", 0.35)) * float(stacks), float(params.get("dur", 3.0)))
	return false
