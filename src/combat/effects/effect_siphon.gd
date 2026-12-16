class_name EffectSiphon
extends ProjEffect
## Siphon: drains a fraction of the target vessel's energy and fuel into the shooter vessel.

func on_hit(p: ProjEffect.Ctx, hit: Dictionary) -> bool:
	var tv: Variant = hit.get("vessel", null)
	if not (tv is Vessel) or not is_instance_valid(tv):
		return false
	var target: Vessel = tv
	if target.design == null:
		return false
	var sv: Variant = p.shooter
	if not (sv is Vessel) or not is_instance_valid(sv):
		return false
	var shooter: Vessel = sv
	if shooter == target:
		return false
	var frac: float = clampf(float(params.get("amount", 0.08)) * float(stacks), 0.0, 1.0)
	if frac <= 0.0:
		return false
	var e_take: float = target.energy * frac
	if e_take > 0.0:
		target.energy = maxf(0.0, target.energy - e_take)
		var e_cap: float = float(shooter.stats.get("battery", 0.0))
		shooter.energy = minf(e_cap, shooter.energy + e_take)
	var f_take: float = target.fuel * frac
	if f_take > 0.0:
		target.fuel = maxf(0.0, target.fuel - f_take)
		var f_cap: float = float(shooter.stats.get("fuel_cap", 0.0))
		shooter.fuel = minf(f_cap, shooter.fuel + f_take)
	return false
