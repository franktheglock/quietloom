class_name EffectExplosive
extends ProjEffect
## Explosive: detonates on hit (once per hit, not again on end) and on expiry.

func _blast(p: ProjEffect.Ctx, at: Vector2) -> void:
	var base_r: float = float(params.get("radius", 26.0))
	var radius: float = base_r * (1.0 + 0.5 * float(stacks - 1))
	var dmg_amount: float = p.dmg * float(params.get("frac", 0.45)) * float(stacks)
	p.explode(at, radius, dmg_amount, "explosive")

func on_hit(p: ProjEffect.Ctx, hit: Dictionary) -> bool:
	var i: int = p.effect_idx
	if i < 0 or i >= p.hit_triggered.size():
		return false
	if p.hit_triggered[i] != 0:
		return false
	p.hit_triggered[i] = 1
	var hp: Variant = hit.get("pos", p.pos)
	_blast(p, hp if hp is Vector2 else p.pos)
	return false

func on_end(p: ProjEffect.Ctx, _hit: Dictionary) -> void:
	var i: int = p.effect_idx
	if i >= 0 and i < p.hit_triggered.size() and p.hit_triggered[i] != 0:
		return
	_blast(p, p.pos)
