class_name EffectEmp
extends ProjEffect
## EMP: disables the hit part and parts within radius for dur*stacks seconds.

func on_hit(p: ProjEffect.Ctx, hit: Dictionary) -> bool:
	var vv: Variant = hit.get("vessel", null)
	if not is_instance_valid(vv) or not (vv is Vessel):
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
	# The burst only shuts down hostile vessels (never the shooter or its allies, which may be
	# closer to the blast point than the target).
	var ex_id: int = -1
	if is_instance_valid(p.shooter_vessel):
		ex_id = p.shooter_vessel.get_instance_id()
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
			if not is_instance_valid(tv) or not (tv is Vessel):
				continue
			var other: Vessel = tv
			if other.get_instance_id() == ex_id or not C.hostile(p.team, other.team):
				continue
			other.set_disabled(int(e.get("uid", 0)), dur)
	return false
