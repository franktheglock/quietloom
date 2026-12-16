class_name EffectProximity
extends ProjEffect
## Proximity fuse: ends the projectile when a hostile target is within radius*stacks.

func on_step(p: ProjEffect.Ctx, _delta: float) -> void:
	var radius: float = float(params.get("radius", 40.0)) * float(stacks)
	if radius <= 0.0:
		return
	var target: Dictionary = p.find_target(p.pos, radius)
	if not target.is_empty():
		p.kill()
