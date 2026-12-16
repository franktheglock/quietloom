class_name Creature
extends Node2D
## One procedural creature living on a planet surface. Wanders in a home range on walkable
## ground, reacts to nearby player characters by temperament (passive / skittish / defensive /
## predator), attacks in melee through take_damage and drops loot on death.

const HOME_RANGE := 150.0
const SCAN_GROUP := "characters"

var planet: Planet = null
var kind_id: String = ""
var species_name: String = ""
var temperament: String = "passive"
var shape: String = "grazer"
var hp: float = 20.0
var max_hp: float = 20.0
var speed: float = 30.0
var damage: float = 0.0
var size: float = 10.0
var color: Color = Color(0.6, 0.5, 0.4)
var accent: Color = Color(1.0, 0.9, 0.7)
var herd_id: int = 0
var herd_size: int = 1
var home_pos: Vector2 = Vector2.ZERO
var world_pos: Vector2 = Vector2.ZERO
var facing: float = 0.0
var alive: bool = true
var active: bool = true
var aggro_range: float = 0.0
var flee_range: float = 190.0
var attack_range: float = 0.0
var attack_cooldown: float = 1.1
var scannable: bool = true
var desc: String = ""
var scan: Dictionary = {}
var loot_def: Dictionary = {}
var rng: RandomNumberGenerator = RandomNumberGenerator.new()

var _wander_target: Vector2 = Vector2.ZERO
var _wander_timer: float = 0.0
var _idle_left: float = 0.0
var _attack_timer: float = 0.0
var _provoked: bool = false
var _provoke_timer: float = 0.0
var _anim_t: float = 0.0
var _phase: float = 0.0
var _moving: bool = false
var _last_draw_anim: float = -1.0
var _threat: Node = null
var _threat_pos: Vector2 = Vector2.ZERO
var _threat_dist: float = INF
var _threat_radius: float = 4.0

func setup(p_planet: Planet, def: Dictionary, p_kind: String, p_species: String, p_pos: Vector2, p_home: Vector2, p_seed: int, p_herd_id: int) -> void:
	planet = p_planet
	kind_id = p_kind
	species_name = p_species
	temperament = str(def.get("temperament", "passive"))
	shape = str(def.get("shape", "grazer"))
	max_hp = float(def.get("hp", 20.0))
	hp = max_hp
	speed = float(def.get("speed", 30.0))
	damage = float(def.get("damage", 0.0))
	size = float(def.get("size", 10.0)) * 1.25 * lerpf(0.9, 1.15, TerrainGen.hash01(p_seed, 5, 9))
	herd_id = p_herd_id
	herd_size = 1
	home_pos = p_home
	world_pos = p_pos
	attack_range = maxf(size * 0.9, 8.0)
	aggro_range = float(def.get("aggro", 0.0))
	if aggro_range <= 0.0:
		match temperament:
			"defensive":
				aggro_range = 95.0
			"predator":
				aggro_range = 250.0
			_:
				aggro_range = 0.0
	flee_range = 170.0 + size * 3.0
	loot_def = def.get("loot", {}) if def.get("loot", {}) is Dictionary else {}
	scannable = bool(def.get("scannable", true))
	desc = str(def.get("desc", ""))
	color = _color_from(def.get("color", [0.6, 0.5, 0.4]))
	accent = _color_from(def.get("accent", [0.95, 0.9, 0.75]))
	var v := lerpf(0.88, 1.12, TerrainGen.hash01(p_seed, 11, 13))
	color = Color(clampf(color.r * v, 0.0, 1.0), clampf(color.g * v, 0.0, 1.0), clampf(color.b * v, 0.0, 1.0))
	_phase = TerrainGen.hash01(p_seed, 17, 19) * TAU
	rng.seed = TerrainGen.hash_int(p_seed, 0x51, 3)
	_wander_target = world_pos
	_wander_timer = 0.0
	_attack_timer = 0.0
	_provoked = false
	alive = true
	active = true
	scan = {
		"kind": "creature",
		"id": "creature:%s:%s:%d" % [planet.biome_id, kind_id, planet.seed_value],
		"name": species_name,
		"base": kind_id,
		"desc": desc,
		"temperament": temperament,
		"planet": String(planet.name),
		"biome": planet.biome_id,
		"scannable": scannable,
	}
	position = world_pos - planet.center
	queue_redraw()

func _color_from(v: Variant) -> Color:
	if v is Array and (v as Array).size() >= 3:
		return Color(float((v as Array)[0]), float((v as Array)[1]), float((v as Array)[2]))
	return Color(0.6, 0.5, 0.4)

func get_world_pos() -> Vector2:
	return world_pos

func _physics_process(delta: float) -> void:
	if not alive or not active or planet == null:
		return
	if planet.view_mode != "surface" or not is_inside_tree():
		return
	_tick(delta)
	position = world_pos - planet.center
	if absf(_anim_t - _last_draw_anim) >= 0.07:
		_last_draw_anim = _anim_t
		queue_redraw()

func _tick(delta: float) -> void:
	_anim_t += delta
	if _attack_timer > 0.0:
		_attack_timer -= delta
	if _provoke_timer > 0.0:
		_provoke_timer -= delta
		if _provoke_timer <= 0.0:
			_provoked = false
	_scan_threat()
	_moving = false
	match temperament:
		"skittish":
			if _threat != null and _threat_dist < flee_range:
				_flee(delta)
			else:
				_wander(delta)
		"defensive":
			if _threat != null and (_threat_dist < aggro_range or _provoked):
				_chase_or_attack(delta)
			else:
				_wander(delta)
		"predator":
			if _threat != null and _threat_dist < aggro_range:
				_chase_or_attack(delta)
			else:
				_wander(delta)
		_:
			_wander(delta)

func _scan_threat() -> void:
	_threat = null
	_threat_dist = INF
	if planet == null or not is_inside_tree():
		return
	if temperament == "passive" and not _provoked:
		return
	var chars := get_tree().get_nodes_in_group(SCAN_GROUP)
	if chars.is_empty():
		return
	var best_d2 := INF
	for c_v: Variant in chars:
		if not (c_v is Node):
			continue
		var c: Node = c_v
		if c == self:
			continue
		if c.get("alive") != null and not bool(c.get("alive")):
			continue
		if c.get("vessel") != null:
			continue
		var is_p: Variant = c.get("is_player")
		if is_p != null and not bool(is_p):
			continue
		if not c.has_method("take_damage"):
			continue
		var cp := _char_pos(c)
		var d2 := cp.distance_squared_to(world_pos)
		if d2 < best_d2:
			best_d2 = d2
			_threat = c
			_threat_pos = cp
			var rr: Variant = c.get("radius")
			_threat_radius = float(rr) if rr != null else 4.0
	if _threat != null:
		_threat_dist = sqrt(best_d2)

func _char_pos(c: Node) -> Vector2:
	if c.has_method("world_pos"):
		var v: Variant = c.call("world_pos")
		if v is Vector2:
			return v
	if c is Node2D:
		return (c as Node2D).global_position
	return world_pos

func _wander(delta: float) -> void:
	if _idle_left > 0.0:
		_idle_left -= delta
		return
	_wander_timer -= delta
	if _wander_timer <= 0.0:
		_wander_timer = rng.randf_range(2.4, 6.0)
		if rng.randf() < 0.28:
			_idle_left = rng.randf_range(0.6, 2.0)
			return
		var ang := rng.randf_range(0.0, TAU)
		var rad := sqrt(rng.randf()) * HOME_RANGE
		var cand := home_pos + Vector2(cos(ang), sin(ang)) * rad
		if _can_stand(cand):
			_wander_target = cand
	if world_pos.distance_squared_to(_wander_target) < 9.0:
		_wander_timer = minf(_wander_timer, 0.2)
		return
	_move_toward_point(_wander_target, speed * 0.55, delta)

func _flee(delta: float) -> void:
	var away := world_pos - _threat_pos
	if away.length_squared() < 1e-6:
		away = Vector2.RIGHT
	var dir := away.normalized()
	var step := speed * delta
	var cand := world_pos + dir * step
	if _can_stand(cand):
		world_pos = cand
		facing = dir.angle()
		_moving = true
		return
	# slide around the obstacle: pick a walkable side direction
	var perp := Vector2(-dir.y, dir.x)
	for side: float in [1.0, -1.0]:
		var side_dir := (dir * 0.35 + perp * side).normalized()
		var c2 := world_pos + side_dir * step
		if _can_stand(c2):
			world_pos = c2
			facing = side_dir.angle()
			_moving = true
			return

func _chase_or_attack(delta: float) -> void:
	if _threat == null:
		_wander(delta)
		return
	if _threat_dist <= attack_range + _threat_radius + 1.0:
		if damage > 0.0 and _attack_timer <= 0.0:
			_attack_timer = attack_cooldown
			_threat.call("take_damage", damage, "melee", self)
			if has_node("/root/Sfx"):
				Sfx.play_at("melee", world_pos, 0.45)
		if _threat_pos.distance_squared_to(world_pos) > 1e-4:
			facing = (_threat_pos - world_pos).angle()
		return
	_move_toward_point(_threat_pos, speed, delta)

func _move_toward_point(target: Vector2, spd: float, delta: float) -> void:
	var diff := target - world_pos
	var d := diff.length()
	if d < 0.01:
		return
	var dir := diff / d
	var step := minf(spd * delta, d)
	var cand := world_pos + dir * step
	if _can_stand(cand):
		world_pos = cand
		facing = dir.angle()
		_moving = true
		return
	# try sliding along one axis, then give up and pick a new wander target next tick
	if absf(dir.x) > 0.05:
		var cx := world_pos + Vector2(dir.x * step, 0.0)
		if _can_stand(cx):
			world_pos = cx
			facing = dir.angle()
			_moving = true
			return
	if absf(dir.y) > 0.05:
		var cy := world_pos + Vector2(0.0, dir.y * step)
		if _can_stand(cy):
			world_pos = cy
			facing = dir.angle()
			_moving = true
			return
	_wander_timer = 0.0
	_provoked = true
	_provoke_timer = maxf(_provoke_timer, 0.5)

func _can_stand(p: Vector2) -> bool:
	if planet == null:
		return false
	if not planet.is_walkable_at(p):
		return false
	var r := maxf(size * 0.32, 2.0)
	for i in 4:
		var ang := float(i) * PI * 0.5 + 0.6
		if not planet.is_walkable_at(p + Vector2(cos(ang), sin(ang)) * r):
			return false
	return true

func take_damage(amount: float, dmg_type: String = "kinetic", source: Node = null) -> void:
	if not alive:
		return
	hp -= maxf(amount, 0.0)
	_provoked = true
	_provoke_timer = 12.0
	if source != null:
		_provoked = true
	if hp <= 0.0:
		die(source)
	else:
		queue_redraw()

func die(_source: Node = null) -> void:
	if not alive:
		return
	alive = false
	hp = 0.0
	_moving = false
	var loot := {}
	for res_v: Variant in loot_def:
		var res := str(res_v)
		var rng_v: Variant = loot_def[res_v]
		var amount := 0
		if rng_v is Array and (rng_v as Array).size() >= 2:
			amount = rng.randi_range(int((rng_v as Array)[0]), int((rng_v as Array)[1]))
		elif rng_v is int or rng_v is float:
			amount = int(rng_v)
		if amount > 0 and not DB.res(res).is_empty():
			loot[res] = amount
	Ev.emit("creature_died", {
		"creature": self,
		"pos": world_pos,
		"loot": loot,
		"species": species_name,
		"kind": kind_id,
		"planet": planet,
	})
	if planet != null:
		planet.on_creature_died(self)
	queue_free()

# --- drawing --------------------------------------------------------------------------------

func _draw() -> void:
	if not alive:
		return
	var bob := sin(_anim_t * (7.0 if _moving else 2.2) + _phase) * (1.6 if _moving else 0.7)
	var fwd := Vector2.RIGHT.rotated(facing)
	var side := Vector2.UP.rotated(facing)
	var dark := Color(color.r * 0.45, color.g * 0.45, color.b * 0.5, 1.0)
	var light := Color(minf(color.r + 0.22, 1.0), minf(color.g + 0.22, 1.0), minf(color.b + 0.2, 1.0), 1.0)
	# ground shadow
	draw_set_transform(Vector2(0.0, size * 0.32), facing, Vector2(1.0, 0.42))
	draw_circle(Vector2.ZERO, size * 1.05, Color(0.0, 0.0, 0.0, 0.22))
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	var center_p := Vector2(0.0, bob)
	match shape:
		"wisp":
			draw_circle(center_p, size * 2.2, Color(accent.r, accent.g, accent.b, 0.1))
			draw_circle(center_p, size * 1.35, Color(accent.r, accent.g, accent.b, 0.2))
			draw_circle(center_p, size * 0.8, color.lightened(0.25))
			draw_circle(center_p + Vector2(-size * 0.2, -size * 0.2), size * 0.3, accent)
			draw_circle(center_p + Vector2(size * 0.35, size * 0.25), size * 0.18, accent)
			return
		"flitter":
			var flap := sin(_anim_t * 16.0 + _phase) * 0.75
			var wl := Vector2(-size * 0.4, -size * (0.5 + flap))
			var wr := Vector2(-size * 0.4, size * (0.5 + flap))
			draw_set_transform(center_p, facing, Vector2.ONE)
			draw_colored_polygon(PackedVector2Array([Vector2(size * 0.3, -size * 0.2), Vector2(-size * 0.2, 0.0), wl * 1.9]), color.darkened(0.15))
			draw_colored_polygon(PackedVector2Array([Vector2(size * 0.3, size * 0.2), Vector2(-size * 0.2, 0.0), wr * 1.9]), color.darkened(0.15))
			draw_circle(Vector2.ZERO, size * 0.62, color)
			draw_circle(Vector2(size * 0.34, 0.0), size * 0.24, accent)
			draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
			return
		"sentinel":
			var pts := PackedVector2Array()
			for i in 6:
				pts.append(center_p + Vector2.RIGHT.rotated(float(i) * TAU / 6.0 + facing) * size)
			draw_colored_polygon(pts, color)
			draw_polyline(pts + PackedVector2Array([pts[0]]), light, 1.4)
			draw_line(center_p, center_p + fwd * size * 1.05, light, 1.6)
			draw_circle(center_p + fwd * size * 0.35, size * 0.3, accent)
			draw_circle(center_p + fwd * size * 0.42, size * 0.12, Color(1.0, 1.0, 1.0, 0.85))
			return
		"borer", "leviathan":
			var n := 3 if shape == "borer" else 6
			for i in range(n, 0, -1):
				var back := fwd * (-size * 0.85 * float(i))
				var sway2 := side * sin(_anim_t * 3.0 + _phase + float(i) * 0.8) * size * 0.35 * (float(i) / float(n))
				var r := size * (0.82 - 0.1 * float(i) / float(n))
				draw_circle(center_p + back + sway2, r, color.darkened(0.12 * float(i % 2)))
			draw_line(center_p + fwd * size * 0.35 + side * size * 0.45, center_p + fwd * size * 0.9 + side * size * 0.55, accent, 2.0)
			draw_line(center_p + fwd * size * 0.35 - side * size * 0.45, center_p + fwd * size * 0.9 - side * size * 0.55, accent, 2.0)
			draw_circle(center_p + fwd * size * 0.3 + side * size * 0.32, maxf(1.2, size * 0.8 * 0.11), accent)
			draw_circle(center_p + fwd * size * 0.3 - side * size * 0.32, maxf(1.2, size * 0.8 * 0.11), accent)
			return
	# --- legged, shelled and horned shapes ---
	var leg_count := 4
	if shape == "skitter":
		leg_count = 6
	elif shape == "brute" or shape == "ram":
		leg_count = 4
	# legs
	for i in leg_count:
		var pair := i / 2
		var lat := -1.0 if i % 2 == 0 else 1.0
		var along := (float(pair) - float(leg_count / 2 - 1) * 0.5) * size * 0.55
		var swing := sin(_anim_t * 9.0 + _phase + float(i) * 1.9) * (size * 0.28 if _moving else 0.0)
		var hip := center_p + fwd * along + side * lat * size * 0.55
		var foot := hip + fwd * (swing + along * 0.25) + side * lat * size * 0.6 + Vector2(0.0, size * 0.25)
		draw_line(hip, Vector2(foot.x, maxf(foot.y, center_p.y + size * 0.5)), dark, maxf(1.6, size * 0.16))
	# body (scaled circle = ellipse pointing along facing)
	draw_set_transform(center_p, facing, Vector2(1.0, 0.66 if shape != "skitter" else 0.8))
	draw_circle(Vector2.ZERO, size, color)
	draw_circle(Vector2(-size * 0.1, -size * 0.16), size * 0.62, light)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	if shape == "shellback":
		draw_set_transform(center_p, facing, Vector2(1.0, 0.66))
		draw_circle(Vector2.ZERO, size * 0.8, dark)
		draw_circle(Vector2(-size * 0.12, -size * 0.1), size * 0.48, accent.darkened(0.35))
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	if shape == "mimic":
		for i in 4:
			var ang2 := facing + (float(i) - 1.5) * 0.55
			draw_line(center_p, center_p + Vector2.RIGHT.rotated(ang2) * size * 1.45, color.lightened(0.12), 2.0)
	if shape == "prowler" or shape == "stalker" or shape == "drone_hound":
		var tail_l := size * 1.1
		var sw := sin(_anim_t * 4.0 + _phase) * size * 0.35
		draw_line(center_p - fwd * size * 0.8, center_p - fwd * (size * 0.8 + tail_l) + side * sw, dark, maxf(1.6, size * 0.16))
	if shape == "ram":
		for sgn: float in [-1.0, 1.0]:
			var hp2 := center_p + fwd * size * 0.55 + side * sgn * size * 0.42
			draw_arc(hp2 + fwd * size * 0.2, size * 0.32, 0.0, PI * 1.2, 8, accent, 2.2)
	if shape == "brute":
		for sgn: float in [-1.0, 1.0]:
			var hp3 := center_p + fwd * size * 0.65 + side * sgn * size * 0.42
			draw_line(hp3, hp3 + (fwd * 0.6 + side * sgn * 0.5) * size * 0.8, accent, 2.8)
	if shape == "skitter":
		for i in 3:
			var st := center_p + fwd * (float(i) - 1.0) * size * 0.45 + side * ((i % 2) * 2.0 - 1.0) * size * 0.25
			draw_circle(st, size * 0.16, accent)
	# eyes
	var eye_r := maxf(1.1, size * 0.11)
	draw_circle(center_p + fwd * size * 0.56 + side * size * 0.3, eye_r, accent)
	draw_circle(center_p + fwd * size * 0.56 - side * size * 0.3, eye_r, accent)
	if _provoked and temperament != "passive":
		draw_circle(center_p + fwd * size * 1.05, size * 0.16, Color(1.0, 0.3, 0.25, 0.8))
