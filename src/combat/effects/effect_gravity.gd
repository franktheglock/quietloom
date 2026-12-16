class_name EffectGravity
extends ProjEffect
## Gravity: leaves a gravity well on hit (once) and on expiry.

func _make_well(p: ProjEffect.Ctx, at: Vector2) -> void:
	if p.projectiles == null or p.is_nanite:
		return
	var radius: float = float(params.get("radius", 80.0))
	var dur: float = float(params.get("dur", 1.6))
	if not is_finite(radius) or not is_finite(dur):
		return
	var pull: float = float(params.get("pull", 900.0)) * float(stacks)
	if not is_finite(pull) or radius <= 0.0 or dur <= 0.0:
		return
	p.projectiles.add_well(at, radius, minf(dur, 20.0), clampf(pull, 0.0, 5000.0), p.team)

func on_hit(p: ProjEffect.Ctx, hit: Dictionary) -> bool:
	if p.is_nanite:
		return false
	var i: int = p.effect_idx
	if i < 0 or i >= p.hit_triggered.size():
		return false
	if p.hit_triggered[i] != 0:
		return false
	p.hit_triggered[i] = 1
	var hp: Variant = hit.get("pos", p.pos)
	_make_well(p, hp if hp is Vector2 else p.pos)
	return false

func on_end(p: ProjEffect.Ctx, _hit: Dictionary) -> void:
	if p.is_nanite:
		return
	var i: int = p.effect_idx
	if i >= 0 and i < p.hit_triggered.size() and p.hit_triggered[i] != 0:
		return
	_make_well(p, p.pos)
