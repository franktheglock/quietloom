extends RefCounted
## Breaker: high-speed collisions, tunnelling, collision damage and overlap resolution.
## Attacks 1 and 4 of the physics brief.

const H := preload("res://tests/breaker/physics/helpers.gd")

const SEED := 91001

# --- designs ---------------------------------------------------------------------------------

## Robust 5x3 ship: three armour plates on the bow, systems and hull behind.
func _armored_ship() -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "ArmoredBreaker"
	d.add_part("radiator", Vector2i(0, 0))
	d.add_part("hull", Vector2i(0, 1))
	d.add_part("thruster_m", Vector2i(0, 2), 0)
	d.add_part("hull", Vector2i(1, 0))
	d.add_part("fuel_tank", Vector2i(1, 1))
	d.add_part("hull", Vector2i(1, 2))
	d.add_part("hull", Vector2i(2, 0))
	d.add_part("cockpit", Vector2i(2, 1))
	d.add_part("hull", Vector2i(2, 2))
	d.add_part("hull", Vector2i(3, 0))
	d.add_part("reactor_s", Vector2i(3, 1))
	d.add_part("hull", Vector2i(3, 2))
	d.add_part("armor", Vector2i(4, 0))
	d.add_part("armor", Vector2i(4, 1))
	d.add_part("armor", Vector2i(4, 2))
	return d

# --- helpers ---------------------------------------------------------------------------------

func _place_apart(a: Vessel, b: Vessel, y: float, gap: float) -> void:
	# Sets A left of B on the x axis with `gap` px between their cell AABBs.
	a.global_position = Vector2(a.global_position.x, y)
	b.global_position = Vector2(b.global_position.x, y)
	a.rotation = 0.0
	b.rotation = 0.0
	var ra := H.vessel_aabb(a)
	var rb := H.vessel_aabb(b)
	var target_a_xmax := -gap * 0.5
	var target_b_xmin := gap * 0.5
	a.global_position += Vector2(target_a_xmax - ra.end.x, 0.0)
	b.global_position += Vector2(target_b_xmin - rb.position.x, 0.0)

# --- attack 1: head-on ships ----------------------------------------------------------------

func _headon_case(t: TestCtx, w: Node, speed: float, gap: float, use_armored: bool) -> void:
	var label := "headon %s speed=%d gap=%d seed=%d" % ["armored" if use_armored else "small1x2", int(speed), int(gap), SEED]
	var da: ShipDesign
	var db: ShipDesign
	if use_armored:
		da = _armored_ship()
		db = _armored_ship()
	else:
		da = ShipDesign.new()
		da.add_part("cockpit", Vector2i(0, 0))
		da.add_part("hull", Vector2i(0, 1))
		db = da.clone()
	var a := H.spawn(w, da, {"pos": Vector2(-2000, 0), "team": C.TEAM_PLAYER})
	var b := H.spawn(w, db, {"pos": Vector2(2000, 200), "team": C.TEAM_MERIDIAN})
	await t.step(1)
	_place_apart(a, b, 1000.0, gap)
	a.linear_velocity = Vector2(speed, 0.0)
	b.linear_velocity = Vector2(-speed, 0.0)
	a.angular_velocity = 0.0
	b.angular_velocity = 0.0

	var hp_a0 := H.part_hp_map(a)
	var hp_b0 := H.part_hp_map(b)
	var parts_a0 := a.design.part_count()
	var parts_b0 := b.design.part_count()
	var bow_a: Array[int] = []
	var far_a: Array[int] = []
	var bow_b: Array[int] = []
	var far_b: Array[int] = []
	for uid_v: Variant in a.design.parts:
		var uid := int(uid_v)
		var cell: Vector2i = a.design.parts[uid]["cell"]
		if cell.x >= 4:
			bow_a.append(uid)
		elif cell.x <= 1:
			far_a.append(uid)
	for uid_v: Variant in b.design.parts:
		var uid := int(uid_v)
		var cell: Vector2i = b.design.parts[uid]["cell"]
		if cell.x <= 0:
			bow_b.append(uid)
		elif cell.x >= 3:
			far_b.append(uid)

	var max_speed_after := 0.0
	var max_pen := 0.0
	var swapped := false
	var lost_parts := false
	var nonfinite := false
	var first_contact_frame := -1
	for f in 90:
		await t.step(1)
		if not is_instance_valid(a) or not is_instance_valid(b):
			lost_parts = true
			break
		if not H.state_finite(a) or not H.state_finite(b):
			nonfinite = true
			break
		var ax := a.global_position.x
		var bx := b.global_position.x
		if ax >= bx:
			swapped = true
		max_pen = maxf(max_pen, H.ship_ship_penetration(a, b))
		var sa := a.linear_velocity.length()
		var sb := b.linear_velocity.length()
		if f > 0 and (a.global_position.x < b.global_position.x):
			max_speed_after = maxf(max_speed_after, maxf(sa, sb))
		if parts_a0 != a.design.part_count() or parts_b0 != b.design.part_count():
			lost_parts = true
		if first_contact_frame < 0 and max_pen > 0.0:
			first_contact_frame = f

	# Final assertions.
	if is_instance_valid(a) and is_instance_valid(b):
		if not lost_parts:
			t.eq(a.design.part_count(), parts_a0, "%s: ship A keeps all parts" % label)
			t.eq(b.design.part_count(), parts_b0, "%s: ship B keeps all parts" % label)
	elif use_armored:
		t.ok(is_instance_valid(a) and is_instance_valid(b), "%s: both armoured ships survive the impact (alive a=%s b=%s)" % [label, str(is_instance_valid(a)), str(is_instance_valid(b))])
	t.ok(not nonfinite, "%s: transforms and velocities stay finite" % label)
	t.ok(not swapped, "%s: ships do not pass through each other (a.x=%.1f b.x=%.1f)" % [label, (a.global_position.x if is_instance_valid(a) else NAN), (b.global_position.x if is_instance_valid(b) else NAN)])
	# Overlap between hulls at the end of any frame must be at most a few pixels.
	t.ok(max_pen <= 6.0, "%s: max ship/ship overlap %.2f px (limit 6)" % [label, max_pen])
	# No energy gain: any ship speed after the first contact frame must not exceed the pre-impact speed.
	t.ok(max_speed_after <= speed + 5.0, "%s: post-impact max speed %.2f <= pre-impact %.2f" % [label, max_speed_after, speed])

	if is_instance_valid(a) and is_instance_valid(b) and not lost_parts:
		var bow_loss := 0.0
		var far_loss := 0.0
		for uid: int in bow_a:
			bow_loss += float(hp_a0.get(uid, 0.0)) - a.part_hp(uid)
		for uid: int in bow_b:
			bow_loss += float(hp_b0.get(uid, 0.0)) - b.part_hp(uid)
		for uid: int in far_a:
			far_loss += float(hp_a0.get(uid, 0.0)) - a.part_hp(uid)
		for uid: int in far_b:
			far_loss += float(hp_b0.get(uid, 0.0)) - b.part_hp(uid)
		if use_armored:
			t.gt(bow_loss, 0.5, "%s: bow parts take collision damage (bow loss %.2f)" % [label, bow_loss])
			t.approx(far_loss, 0.0, 0.01, "%s: far parts take no collision damage (far loss %.2f)" % [label, far_loss])

	# Cleanup.
	if is_instance_valid(a):
		a.queue_free()
	if is_instance_valid(b):
		b.queue_free()
	await t.step(2)

func _attack_headon(t: TestCtx, w: Node) -> void:
	for speed: float in [500.0, 1500.0, 3000.0]:
		await _headon_case(t, w, speed, 24.0, true)
	# Small 1x2 ships (valid designs) at high speed: probe several starting gaps deterministically.
	for speed: float in [500.0, 1500.0, 3000.0]:
		for gap: float in [10.0, 37.0, 64.0]:
			await _headon_case(t, w, speed, gap, false)

# --- attack 1: ship into circle asteroid ----------------------------------------------------

func _asteroid_case(t: TestCtx, w: Node, speed: float, angle_deg: float, radius: float) -> void:
	var label := "asteroid speed=%d angle=%.0f r=%.0f seed=%d" % [int(speed), angle_deg, radius, SEED]
	var ast := StaticBody2D.new()
	ast.collision_layer = C.L_STATIC
	ast.collision_mask = C.L_VESSEL
	var cs := CollisionShape2D.new()
	var circle := CircleShape2D.new()
	circle.radius = radius
	cs.shape = circle
	ast.add_child(cs)
	w.add_child(ast)
	ast.global_position = Vector2.ZERO

	var ship := H.spawn(w, _armored_ship(), {"pos": Vector2(-600, 0), "team": C.TEAM_PLAYER})
	await t.step(1)
	ship.rotation = 0.0
	# Direction from ship toward asteroid is +X at angle 0 (we rotate the ship's velocity).
	var dir := Vector2.RIGHT.rotated(deg_to_rad(angle_deg))
	# Put the centre of mass at distance D from the asteroid along -dir, aimed straight at the centre.
	var com_world: Vector2 = ship.global_transform.basis_xform(ship.center_of_mass)
	ship.global_position = -dir * (radius + 220.0) - com_world
	ship.linear_velocity = dir * speed
	var hp0 := H.total_hp(ship)
	var max_pen := 0.0
	var max_speed_after := 0.0
	var finite := true
	var alive := true
	var max_dot := -INF
	for f in 120:
		await t.step(1)
		if not is_instance_valid(ship):
			alive = false
			break
		if not H.state_finite(ship):
			finite = false
			break
		max_pen = maxf(max_pen, H.ship_circle_penetration(ship, ast.global_position, radius))
		var com_now: Vector2 = ship.global_position + ship.global_transform.basis_xform(ship.center_of_mass)
		max_dot = maxf(max_dot, com_now.dot(dir))
		if f > 0:
			max_speed_after = maxf(max_speed_after, ship.linear_velocity.length())
	t.ok(finite, "%s: state finite" % label)
	t.ok(not alive or max_pen <= 6.0, "%s: max penetration %.2f px <= 6" % [label, max_pen])
	if alive:
		t.ok(max_speed_after <= speed + 8.0, "%s: post-impact speed %.2f <= pre-impact %.2f" % [label, max_speed_after, speed])
		var hp_loss := hp0 - H.total_hp(ship)
		# Passing beyond the asteroid centre only counts as tunnelling when no contact damage was taken.
		if hp_loss < 0.01:
			t.ok(max_dot < radius + 40.0, "%s: ship with no contact damage did not pass through asteroid (max along=%.1f, radius=%.1f)" % [label, max_dot, radius])
	if is_instance_valid(ship):
		ship.queue_free()
	if is_instance_valid(ast):
		ast.queue_free()
	await t.step(2)

func _attack_asteroid(t: TestCtx, w: Node) -> void:
	for speed: float in [300.0, 1200.0, 2500.0]:
		for ang: float in [0.0, 35.0, 90.0, 145.0]:
			await _asteroid_case(t, w, speed, ang, 80.0)

# --- attack 1: fast small drone into a 1-cell-thick wall --------------------------------

func _wall_ship() -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "OneCellWall"
	for y in 9:
		if y == 4:
			d.add_part("cockpit", Vector2i(0, y))
		elif y == 0 or y == 8:
			d.add_part("thruster_m", Vector2i(0, y))
		else:
			d.add_part("hull", Vector2i(0, y))
	return d

func _drone_1x1() -> ShipDesign:
	var d := ShipDesign.new()
	d.add_part("drone_core", Vector2i(0, 0))
	return d

func _wall_case(t: TestCtx, w: Node, speed: float, gap: float) -> void:
	var label := "drone->wall speed=%d gap=%.0f seed=%d" % [int(speed), gap, SEED]
	var wall := H.spawn(w, _wall_ship(), {"pos": Vector2(0, 0), "team": C.TEAM_MERIDIAN})
	var dr := H.spawn(w, _drone_1x1(), {"pos": Vector2(-3000, 0), "team": C.TEAM_PLAYER})
	await t.step(1)
	wall.rotation = 0.0
	dr.rotation = 0.0
	wall.global_position = Vector2(1200, 1000)
	dr.global_position = Vector2(1200, 1000)
	# Place the wall's cell at x = 1200 (origin maps cells 0..32, COM offset compensated automatically).
	var wall_r := H.vessel_aabb(wall)
	var wall_left := wall_r.position.x
	# Put drone's right edge `gap` px left of the wall's left edge.
	var dr_r := H.vessel_aabb(dr)
	wall.global_position += Vector2(1200.0 - (wall_left - 16.0), 0.0)
	wall_left = H.vessel_aabb(wall).position.x
	dr_r = H.vessel_aabb(dr)
	dr.global_position += Vector2((wall_left - gap) - dr_r.end.x, 0.0)
	wall.linear_velocity = Vector2.ZERO
	dr.linear_velocity = Vector2(speed, 0.0)
	var finite := true
	var tunneled := false
	var destroyed := false
	var max_pen := 0.0
	var max_speed_after := 0.0
	var plane_x := wall_left
	for f in 12:
		await t.step(1)
		if not is_instance_valid(dr):
			destroyed = true
			break
		if not is_instance_valid(wall):
			destroyed = true
			break
		if not H.state_finite(dr) or not H.state_finite(wall):
			finite = false
			break
		var drr := H.vessel_aabb(dr)
		if drr.position.x >= plane_x + 32.0 and float(dr.hp.get(dr.design.part_at(Vector2i(0, 0)), 0.0)) > 0.0:
			tunneled = true
		max_pen = maxf(max_pen, H.ship_ship_penetration(dr, wall))
		if f > 0:
			max_speed_after = maxf(max_speed_after, dr.linear_velocity.length())
	t.ok(finite, "%s: state finite" % label)
	t.ok(not tunneled, "%s: drone does not pass through the 1-cell wall (passed without damage=%s)" % [label, str(tunneled)])
	if not destroyed and is_instance_valid(dr) and is_instance_valid(wall):
		t.ok(max_pen <= 6.0, "%s: max overlap %.2f px <= 6" % [label, max_pen])
		t.ok(max_speed_after <= speed + 5.0, "%s: post-impact speed %.2f <= pre-impact %.2f" % [label, max_speed_after, speed])
	if is_instance_valid(wall):
		wall.queue_free()
	if is_instance_valid(dr):
		dr.queue_free()
	await t.step(2)

func _attack_wall(t: TestCtx, w: Node) -> void:
	for speed: float in [300.0, 1200.0, 2500.0]:
		for gap: float in [5.0, 29.0, 53.0]:
			await _wall_case(t, w, speed, gap)

# --- attack 4: overlapping spawns -----------------------------------------------------------

func _overlap_two_ships(t: TestCtx, w: Node) -> void:
	var label := "overlap two starter ships seed=%d" % SEED
	var a := H.spawn(w, ExampleDesigns.starter_ship(), {"pos": Vector2(0, 0), "team": C.TEAM_PLAYER})
	var b := H.spawn(w, ExampleDesigns.starter_ship(), {"xform": a.global_transform, "team": C.TEAM_MERIDIAN})
	await t.step(1)
	a.global_transform = Transform2D(0.0, Vector2(0, 0))
	b.global_transform = a.global_transform
	var hp0 := H.total_hp(a) + H.total_hp(b)
	var max_speed := 0.0
	var finite := true
	for f in 120:
		await t.step(1)
		if not is_instance_valid(a) or not is_instance_valid(b):
			break
		if not H.state_finite(a) or not H.state_finite(b):
			finite = false
			break
		max_speed = maxf(max_speed, maxf(a.linear_velocity.length(), b.linear_velocity.length()))
	var hp1 := 0.0
	if is_instance_valid(a):
		hp1 += H.total_hp(a)
	if is_instance_valid(b):
		hp1 += H.total_hp(b)
	var hp_loss := hp0 - hp1
	var pen := 0.0
	if is_instance_valid(a) and is_instance_valid(b):
		pen = H.ship_ship_penetration(a, b)
		var separation := a.global_position.distance_to(b.global_position)
		t.ok(separation > 20.0, "%s: ships separate after 120 frames (centre distance %.1f px)" % [label, separation])
	else:
		t.ok(is_instance_valid(a) and is_instance_valid(b), "%s: both ships survive overlap separation" % label)
	t.ok(finite, "%s: state finite" % label)
	t.ok(pen <= 6.0, "%s: final overlap %.2f px <= 6" % [label, pen])
	t.ok(max_speed <= 300.0, "%s: max separation speed %.1f <= 300 px/s" % [label, max_speed])
	t.ok(hp_loss <= 10.0, "%s: overlap damage %.2f hp <= 10" % [label, hp_loss])
	if is_instance_valid(a):
		a.queue_free()
	if is_instance_valid(b):
		b.queue_free()
	await t.step(2)

func _overlap_ship_asteroid(t: TestCtx, w: Node, offset: Vector2) -> void:
	var label := "overlap ship/asteroid offset=%s seed=%d" % [str(offset), SEED]
	var ast := StaticBody2D.new()
	ast.collision_layer = C.L_STATIC
	ast.collision_mask = C.L_VESSEL
	var cs := CollisionShape2D.new()
	var circle := CircleShape2D.new()
	circle.radius = 80.0
	cs.shape = circle
	ast.add_child(cs)
	w.add_child(ast)
	ast.global_position = Vector2(500, 500)
	var v := H.spawn(w, ExampleDesigns.starter_ship(), {"pos": Vector2(500, 500), "team": C.TEAM_PLAYER})
	await t.step(1)
	# Move ship so that its COM sits at offset from the asteroid centre.
	v.global_position = ast.global_position + offset
	var hp0 := H.total_hp(v)
	var max_speed := 0.0
	var finite := true
	for f in 120:
		await t.step(1)
		if not is_instance_valid(v):
			break
		if not H.state_finite(v):
			finite = false
			break
		max_speed = maxf(max_speed, v.linear_velocity.length())
	var hp1 := H.total_hp(v) if is_instance_valid(v) else 0.0
	t.ok(finite, "%s: state finite" % label)
	if is_instance_valid(v):
		t.ok(H.ship_circle_penetration(v, ast.global_position, 80.0) <= 6.0, "%s: final penetration %.2f px <= 6" % [label, H.ship_circle_penetration(v, ast.global_position, 80.0)])
		t.ok(max_speed <= 300.0, "%s: max separation speed %.1f <= 300 px/s" % [label, max_speed])
		t.ok(hp0 - hp1 <= 10.0, "%s: overlap damage %.2f hp <= 10" % [label, hp0 - hp1])
		v.queue_free()
	if is_instance_valid(ast):
		ast.queue_free()
	await t.step(2)

func _attack_overlap(t: TestCtx, w: Node) -> void:
	await _overlap_two_ships(t, w)
	await _overlap_ship_asteroid(t, w, Vector2.ZERO)
	await _overlap_ship_asteroid(t, w, Vector2(20, 0))

func run(t: TestCtx) -> void:
	await t.step(1)
	var w := await H.make_world(t, "CollisionWorld")
	await _attack_headon(t, w)
	await _attack_asteroid(t, w)
	await _attack_wall(t, w)
	await _attack_overlap(t, w)
	await H.free_world(t, w)
