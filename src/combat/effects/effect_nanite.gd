class_name EffectNanite
extends ProjEffect
## Nanite: repairs the first part hit instead of damaging it and ends the projectile.
## A nanite projectile never damages (Projectiles skips direct damage, explosions and arcs).

func on_hit(p: ProjEffect.Ctx, hit: Dictionary) -> bool:
	var vv: Variant = hit.get("vessel", null)
	if vv is Vessel and is_instance_valid(vv):
		var vessel: Vessel = vv
		var uid: int = int(hit.get("uid", 0))
		if uid != 0 and vessel.design != null:
			vessel.repair_part(uid, float(params.get("heal", 14.0)) * float(stacks))
	return false
