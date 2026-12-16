class_name EffectEmp
extends ProjEffect
## EMP: disables the hit part and parts within radius for dur*stacks seconds.

func on_hit(p: ProjEffect.Ctx, hit: Dictionary) -> bool:
	var vv: Variant = hit.get("vessel", null)
	if not (vv is Vessel) or not is_instance_valid(vv):
		return false
	var vessel: Vessel = vv
	if vessel.design == null:
		return false
	var dur: float = float(params.get("dur", 1.5)) * float(stacks)
	if dur <= 0.0:
		return false
	var uid: int = int(hit.get("uid", 0))
	if uid != 0:
		vessel.set_disabled(uid, dur)
	var radius: float = float(params.get("radius", 20.0))
	if radius > 0.0:
		var hp: Variant = hit.get("pos", p.pos)
		var at: Vector2 = hp if hp is Vector2 else p.pos
		var parts: Array = p.collect_parts(at, radius)
		for entry_v: Variant in parts:
			if not (entry_v is Dictionary):
				continue
			var e: Dictionary = entry_v
			var tv: Variant = e.get("vessel", null)
			if tv is Vessel and is_instance_valid(tv):
				(tv as Vessel).set_disabled(int(e.get("uid", 0)), dur)
	return false
