class_name EffectGravity
extends ProjEffect
## Gravity: leaves a gravity well on hit (once) and on expiry.

func _make_well(p: ProjEffect.Ctx, at: Vector2) -> void:
	if p.projectiles == null:
		return
	var radius: float = float(params.get("radius", 80.0))
	var dur: float = float(params.get("dur", 1.6))
	var pull: float = float(params.get("pull", 900.0)) * float(stacks)
	if radius <= 0.0 or dur <= 0.0:
		return
	p.projectiles.add_well(at, radius, dur, pull, p.team)

func on_hit(p: ProjEffect.Ctx, hit: Dictionary) -> bool:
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
	var i: int = p.effect_idx
	if i >= 0 and i < p.hit_triggered.size() and p.hit_triggered[i] != 0:
		return
	_make_well(p, p.pos)
