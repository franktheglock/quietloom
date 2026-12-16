class_name EffectChain
extends ProjEffect
## Chain lightning: arcs to jumps*stacks other hostile targets within range, each taking
## dmg*frac. Other vessels are preferred before other parts of the same vessel.

func on_hit(p: ProjEffect.Ctx, hit: Dictionary) -> bool:
	var max_jumps: int = int(params.get("jumps", 2)) * stacks
	if max_jumps <= 0:
		return false
	var range_px: float = float(params.get("range", 140.0))
	var dmg: float = p.dmg * float(params.get("frac", 0.5))
	if dmg <= 0.0:
		return false
	var dmg_type: String = p.type
	var hv: Variant = hit.get("vessel", null)
	var hit_vessel: Vessel = hv if (hv is Vessel and is_instance_valid(hv)) else null
	var hp: Variant = hit.get("pos", p.pos)
	var from_pos: Vector2 = hp if hp is Vector2 else p.pos
	var visited: Dictionary = {}          # vessel -> {uid: true}
	if hit_vessel != null:
		visited[hit_vessel] = {int(hit.get("uid", 0)): true}
	var other_vessels: Array = p.find_hostile_vessels(from_pos, range_px)
	var jumps_done: int = 0
	while jumps_done < max_jumps:
		var target: Dictionary = _pick_target(p, from_pos, range_px, other_vessels, hit_vessel, visited)
		if target.is_empty():
			break
		var tv: Vessel = target["vessel"]
		var tuid: int = int(target["uid"])
		if not visited.has(tv):
			visited[tv] = {}
		(visited[tv] as Dictionary)[tuid] = true
		p.arc(from_pos, target, dmg, dmg_type)
		var tp: Variant = target.get("pos", from_pos)
		from_pos = tp if tp is Vector2 else from_pos
		jumps_done += 1
	return false

## Picks the nearest unvisited living part within range: other hostile vessels first, then
## other parts of the originally hit vessel.
func _pick_target(p: ProjEffect.Ctx, from_pos: Vector2, range_px: float, other_vessels: Array, hit_vessel: Vessel, visited: Dictionary) -> Dictionary:
	var best: Dictionary = {}
	var best_d2: float = range_px * range_px
	var range2: float = best_d2
	for vv: Variant in other_vessels:
		if not is_instance_valid(vv) or not (vv is Vessel):
			continue
		var v: Vessel = vv
		var sid: int = p.shooter_id()
		if (sid >= 0 and v.get_instance_id() == sid) or v == hit_vessel or v.design == null:
			continue
		if not C.hostile(p.team, v.team):
			continue
		var seen: Dictionary = visited.get(v, {})
		var uids: Array[int] = v.living_parts()
		for uid: int in uids:
			if seen.has(uid):
				continue
			var wp: Vector2 = v.part_world_pos(uid)
			if wp.distance_squared_to(from_pos) > range2:
				continue
			var d2: float = wp.distance_squared_to(from_pos)
			if d2 <= best_d2:
				best_d2 = d2
				best = {"pos": wp, "vel": v.linear_velocity, "vessel": v, "uid": uid, "node": null}
	if not best.is_empty():
		return best
	if hit_vessel != null and is_instance_valid(hit_vessel) and hit_vessel.design != null:
		var seen_hit: Dictionary = visited.get(hit_vessel, {})
		for uid: int in hit_vessel.living_parts():
			if seen_hit.has(uid):
				continue
			var wp2: Vector2 = hit_vessel.part_world_pos(uid)
			if wp2.distance_squared_to(from_pos) > range2:
				continue
			var d2b: float = wp2.distance_squared_to(from_pos)
			if d2b <= best_d2:
				best_d2 = d2b
				best = {"pos": wp2, "vel": hit_vessel.linear_velocity, "vessel": hit_vessel, "uid": uid, "node": null}
	return best
