class_name EffectHoming
extends ProjEffect
## Homing: steers the projectile toward the nearest hostile target within range, keeping speed.

func on_step(p: ProjEffect.Ctx, delta: float) -> void:
	var turn: float = float(params.get("turn", 3.0)) * float(stacks)
	var range_px: float = float(params.get("range", 800.0))
	if turn <= 0.0:
		return
	var speed: float = p.vel.length()
	if speed <= 0.0001:
		return
	var target: Dictionary = p.find_target(p.pos, range_px)
	if target.is_empty():
		return
	var tp: Vector2 = target.get("pos", p.pos)
	var to: Vector2 = tp - p.pos
	if to.length_squared() < 0.0001:
		return
	var cur: float = p.vel.angle()
	var want: float = to.angle()
	var diff: float = angle_difference(cur, want)
	var step: float = clampf(diff, -turn * delta, turn * delta)
	p.vel = Vector2.from_angle(cur + step) * speed
