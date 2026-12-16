class_name EffectBounce
extends ProjEffect
## Bounce: reflects the projectile off hulls and terrain, count*stacks times.

func on_hit(p: ProjEffect.Ctx, hit: Dictionary) -> bool:
	var i: int = p.effect_idx
	if i < 0 or i >= p.bounce_left.size():
		return false
	if p.bounce_left[i] <= 0:
		return false
	p.bounce_left[i] -= 1
	var n_v: Variant = hit.get("normal", Vector2.ZERO)
	var n: Vector2 = n_v if n_v is Vector2 else Vector2.ZERO
	if n.length_squared() < 0.0001:
		n = -p.vel
	if n.length_squared() < 0.0001:
		n = Vector2.UP
	n = n.normalized()
	p.vel = p.vel.bounce(n)
	var hp: Variant = hit.get("pos", p.pos)
	var hit_pos: Vector2 = hp if hp is Vector2 else p.pos
	p.pos = hit_pos + n * 0.75
	if str(hit.get("kind", "")) == "vessel":
		var uid: int = int(hit.get("uid", 0))
		if uid != 0:
			var hv: Variant = hit.get("vessel", null)
			p.mark_hit(hv if (hv is Vessel and is_instance_valid(hv)) else null, uid)
	return true
