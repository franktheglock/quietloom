extends RefCounted
## Breaker: combat on foot (attack 3a of the boarding / transitions brief).
## Shoots every wall, machine, prop and interior door from every adjacent floor tile and from tile
## corners / tile boundaries with all four weapons; melee from behind / front / side / out of cone;
## frag (including killing the user), EMP, smoke and breach charge next to walls and doors.

const Harness := preload("res://tests/breaker/boarding/harness.gd")

var h: Harness

func run(t: TestCtx) -> void:
	h = Harness.new(t, "combat_onfoot")
	await h.boot()
	await _case_shooting_surfaces()
	await _case_melee()
	await _case_frag_kills_user()
	await _case_frag_door_and_wall()
	await _case_emp_wall()
	await _case_smoke_wall()
	await _case_breach_wall()
	await h.shutdown()

# --- helpers ---------------------------------------------------------------------------------

func _gallery(with_turret: bool = false) -> ShipDesign:
	var d := ShipDesign.new()
	d.name = "Test Gallery"
	d.kind = "ship"
	for x in 6:
		d.add_part("hull", Vector2i(x, 0))
	d.add_part("cockpit", Vector2i(6, 0))
	if with_turret:
		d.add_part("turret_internal", Vector2i(2, 1))
	return d

func _shoot(v: Vessel, inter: ShipInterior, ch: Character, pos: Vector2, target_local: Vector2, weapon: String) -> Dictionary:
	var p := h.player()
	ch.weapon = weapon
	ch.ammo[weapon] = 999
	ch._next_shot_time = -999.0
	ch.set_vessel(v, pos)
	var dir: Vector2 = target_local - pos
	if dir.length_squared() < 0.0001:
		dir = Vector2.RIGHT
	var res: Dictionary = p.onfoot.fire_direction(dir.normalized())
	return res

func _is_finite_vec(v: Vector2) -> bool:
	return is_finite(v.x) and is_finite(v.y)

# --- A. shooting every surface from every adjacent tile --------------------------------------

func _case_shooting_surfaces() -> void:
	var label := "shooting surfaces"
	var p := h.player()
	var v := await h.fresh_player_ship(ExampleDesigns.starter_ship())
	var ch := await h.enter()
	if ch == null:
		return
	var inter: ShipInterior = v.get_interior()
	var onfoot: OnFootPlayer = p.onfoot
	v.shield = 0.0
	# Keep every part alive for the whole sweep: one shot must never destroy a part.
	for uid_v: Variant in v.design.parts:
		v.hp[int(uid_v)] = 1000000.0
	ch._rng.seed = 424242
	for uid_v2: Variant in v.design.parts:
		v.hp[int(uid_v2)] = 1000000.0
	# Close every interior door; no physics tick runs during the sweep so they stay closed.
	for dr: Door in inter.doors:
		if dr.kind == "door":
			inter.set_door_open(dr, false)
			dr.hp = 1000000.0
	var origin: Vector2i = inter.origin
	var size: Vector2i = inter.size
	var floor_set: Dictionary = {}
	var solid_tiles: Array[Vector2i] = []
	var door_tiles: Array[Vector2i] = []
	var prop_tiles: Array[Vector2i] = []
	for ly in size.y:
		for lx in size.x:
			var tile := Vector2i(origin.x + lx, origin.y + ly)
			if inter.door_at_tile(tile) != null:
				door_tiles.append(tile)
			elif inter.is_solid(tile):
				solid_tiles.append(tile)
				if inter.prop_kind_at(tile) != "":
					prop_tiles.append(tile)
			elif inter.is_walkable(tile) and inter.prop_kind_at(tile) == "":
				floor_set[tile] = true
	var weapons: Array[String] = ["pistol", "smg", "shotgun", "rifle"]
	var dirs4: Array[Vector2i] = [Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 0), Vector2i(0, -1)]
	var diagonal_dirs: Array[Vector2i] = [Vector2i(1, 1), Vector2i(1, -1), Vector2i(-1, 1), Vector2i(-1, -1)]
	var shots := 0
	var fails: Array[String] = []
	var kind_counts: Dictionary = {}
	# 1) All solid tiles / doors from every orthogonally adjacent floor tile with every weapon.
	for tiles_v: Variant in [solid_tiles, door_tiles]:
		var tiles: Array = tiles_v
		for t_v: Variant in tiles:
			var tile: Vector2i = t_v
			var door: Door = inter.door_at_tile(tile)
			if door != null and door.kind != "door":
				continue
			var target_c: Vector2 = h.room_tile_center(inter, tile)
			var prop: Dictionary = {}
			if inter.prop_kind_at(tile) != "":
				for pr_v: Variant in inter.props:
					if pr_v is Dictionary and (pr_v as Dictionary).get("tile", Vector2i(-99, -99)) == tile:
						prop = pr_v
			var part_uid: int = 0
			if prop.is_empty():
				part_uid = inter.tile_owner_raw(tile)
			else:
				part_uid = int(prop.get("part_uid", 0))
			var exp_kind := "wall"
			if door != null:
				exp_kind = "door"
			elif not prop.is_empty():
				exp_kind = "prop"
			for d: Vector2i in dirs4:
				var adj: Vector2i = tile + d
				if not floor_set.has(adj):
					continue
				var pos: Vector2 = h.room_tile_center(inter, adj)
				for w: String in weapons:
					var hp_before := -1.0
					if prop.is_empty():
						if part_uid != 0 and v.design.parts.has(part_uid):
							hp_before = v.part_hp(part_uid)
					else:
						if part_uid != 0 and v.design.parts.has(part_uid):
							hp_before = v.part_hp(part_uid)
					var door_hp_before: float = door.hp if door != null else 0.0
					var res: Dictionary = _shoot(v, inter, ch, pos, target_c, w)
					shots += 1
					var hk := str(res.get("hit_kind", "none"))
					kind_counts[hk] = int(kind_counts.get(hk, 0)) + 1
					if not bool(res.get("fired", false)):
						fails.append("seed=424242 tile=%s adj=%s w=%s not fired" % [str(tile), str(adj), w])
						continue
					var pierces: bool = door != null and int(OnFootData.weapon(w).get("pierce_doors", 0)) > 0
					if hk != exp_kind and not (pierces and hk != "none"):
						fails.append("seed=424242 tile=%s(exp %s, prop=%s door=%s) adj=%s w=%s hit=%s pos=%s" % [str(tile), exp_kind, inter.prop_kind_at(tile), str(door != null), str(adj), w, hk, str(res.get("local_pos", Vector2.ZERO))])
						continue
					var lp_v: Variant = res.get("local_pos", Vector2.ZERO)
					if not (lp_v is Vector2) or not _is_finite_vec(lp_v as Vector2):
						fails.append("seed=424242 tile=%s adj=%s w=%s non-finite hit pos %s" % [str(tile), str(adj), w, str(lp_v)])
						continue
					if door != null:
						if not (door.hp < door_hp_before):
							fails.append("seed=424242 door tile=%s adj=%s w=%s door hp unchanged (%f)" % [str(tile), str(adj), w, door.hp])
					elif part_uid != 0 and v.design.parts.has(part_uid):
						if not (v.part_hp(part_uid) < hp_before):
							fails.append("seed=424242 tile=%s adj=%s w=%s part %d hp unchanged (%f)" % [str(tile), str(adj), w, part_uid, v.part_hp(part_uid)])
	# 2) Tile corners: diagonal floor tile, character hugging the shared corner of the target tile.
	var corner_shots := 0
	var corner_fails: Array[String] = []
	var eps := 4.6
	for t_v2: Variant in solid_tiles:
		var tile2: Vector2i = t_v2
		var rect := Rect2(float(tile2.x) * 8.0, float(tile2.y) * 8.0, 8.0, 8.0)
		var target_c2: Vector2 = rect.get_center()
		for dd: Vector2i in diagonal_dirs:
			var diag: Vector2i = tile2 + dd
			if not floor_set.has(diag):
				continue
			var corner := Vector2(rect.position.x if dd.x < 0 else rect.end.x, rect.position.y if dd.y < 0 else rect.end.y)
			var pos2 := corner + Vector2(-eps if dd.x < 0 else eps, -eps if dd.y < 0 else eps)
			var pt := Vector2i(floori(pos2.x / 8.0), floori(pos2.y / 8.0))
			if pt != diag:
				continue
			for w2: String in ["pistol", "shotgun"]:
				var res2: Dictionary = _shoot(v, inter, ch, pos2, target_c2, w2)
				corner_shots += 1
				if not bool(res2.get("fired", false)):
					corner_fails.append("seed=424242 tile=%s corner=%s w=%s not fired" % [str(tile2), str(pos2), w2])
					continue
				var hk2 := str(res2.get("hit_kind", "none"))
				var lp2_v: Variant = res2.get("local_pos", null)
				var lp2: Vector2 = lp2_v if (lp2_v is Vector2 and _is_finite_vec(lp2_v as Vector2)) else Vector2(NAN, NAN)
				if hk2 == "none" or not is_finite(lp2.x):
					corner_fails.append("seed=424242 tile=%s corner=%s w=%s hit=%s pos=%s" % [str(tile2), str(pos2), w2, hk2, str(lp2_v)])
	# 3) Standing exactly on tile boundaries (grid lines) next to a wall, firing along/at it.
	var edge_shots := 0
	var edge_fails: Array[String] = []
	for t_v3: Variant in solid_tiles:
		var tile3: Vector2i = t_v3
		var target_c3: Vector2 = h.room_tile_center(inter, tile3)
		for d3: Vector2i in dirs4:
			var adj3: Vector2i = tile3 + d3
			if not floor_set.has(adj3):
				continue
			var pos3: Vector2 = h.room_tile_center(inter, adj3)
			# Shift along the grid line that separates adjacent tiles (perpendicular to the target).
			for sgn_v: Variant in [-1.0, 1.0]:
				var sgn := float(sgn_v)
				var shift: Vector2 = Vector2(-float(d3.y), float(d3.x)) * (4.0 - 0.01) * sgn
				var corner_pos: Vector2 = pos3 + shift
				for w3: String in ["pistol", "rifle"]:
					var res3: Dictionary = _shoot(v, inter, ch, corner_pos, target_c3, w3)
					edge_shots += 1
					if not bool(res3.get("fired", false)):
						edge_fails.append("seed=424242 tile=%s edge_pos=%s w=%s not fired" % [str(tile3), str(corner_pos), w3])
						continue
					var hk3 := str(res3.get("hit_kind", "none"))
					var lp3_v: Variant = res3.get("local_pos", null)
					var lp3: Vector2 = lp3_v if (lp3_v is Vector2 and _is_finite_vec(lp3_v as Vector2)) else Vector2(NAN, NAN)
					if hk3 == "none" or not is_finite(lp3.x):
						edge_fails.append("seed=424242 tile=%s edge_pos=%s w=%s hit=%s pos=%s" % [str(tile3), str(corner_pos), w3, hk3, str(lp3_v)])
	print("   [%s] solid=%d doors=%d props=%d shots=%d kinds=%s corner_shots=%d edge_shots=%d" % [label, solid_tiles.size(), door_tiles.size(), prop_tiles.size(), shots, str(kind_counts), corner_shots, edge_shots])
	print("   [%s] fails=%d corner_fails=%d edge_fails=%d" % [label, fails.size(), corner_fails.size(), edge_fails.size()])
	h.t.eq(fails.size(), 0, "%s: all adjacent-tile shots hit the aimed surface and dealt damage (seed=424242, first failures: %s)" % [label, str(fails.slice(0, 3))])
	h.t.eq(corner_fails.size(), 0, "%s: all corner shots fired and hit something finite (seed=424242, first: %s)" % [label, str(corner_fails.slice(0, 3))])
	h.t.eq(edge_fails.size(), 0, "%s: all tile-boundary shots fired and hit something finite (seed=424242, first: %s)" % [label, str(edge_fails.slice(0, 3))])
	h.t.gt(float(corner_shots), 0.0, "%s: corner shots executed" % label)
	h.t.gt(float(edge_shots), 0.0, "%s: boundary shots executed" % label)
	for uid_v3: Variant in v.hp.keys():
		var hpv: Variant = v.hp[uid_v3]
		if not (hpv is float or hpv is int) or not is_finite(float(hpv)):
			h.t.ok(false, "%s: part %s hp became non-finite (%s)" % [label, str(uid_v3), str(hpv)])
	await h.t.step(2)
	await h.check_invariants(label + " after sweep")
	await h.cleanup_extras()

# --- B. melee --------------------------------------------------------------------------------

func _case_melee() -> void:
	var label := "melee"
	var p := h.player()
	var v := await h.fresh_player_ship(_gallery())
	var ch := await h.enter()
	if ch == null:
		return
	var inter: ShipInterior = v.get_interior()
	var onfoot: OnFootPlayer = p.onfoot
	await h.place(ch, v, Vector2(32.0, 16.0))
	# OnFootPlayer._update_aim() faces the character toward the aim point every tick, so pin the
	# aim override on the target tile to keep the attacker facing +x.
	onfoot.set_aim_override_world(v.to_global(Vector2(40.0, 16.0)))
	ch.face_local(0.0)
	await h.t.step(2)
	# Front: target faces the attacker (angle 0 between its facing and the vector to the attacker).
	var front := h.spawn_char(v, "pirate", Vector2(40.0, 16.0))
	front.face_local(PI)
	await h.t.step(1)
	var hit := onfoot.melee()
	h.t.eq(hit, front, "%s: front strike connects" % label)
	h.t.approx(front.hp, 70.0, 0.01, "%s: front strike deals 30 damage" % label)
	h.t.eq(front.knocked_out, false, "%s: front strike does not knock out" % label)
	h.t.gt(front.stunned_until, Game.time + 1.0, "%s: front strike stuns for 1.5 s" % label)
	# Behind: target faces away -> silent takedown (KO 30 s, no damage).
	var back := h.spawn_char(v, "pirate", Vector2(40.0, 16.0))
	await h.place(front, v, Vector2(150.0, 16.0))
	back.face_local(0.0)
	ch.set_vessel(v, Vector2(32.0, 16.0))
	onfoot.set_aim_override_world(v.to_global(Vector2(40.0, 16.0)))
	ch.face_local(0.0)
	await h.t.step(1)
	hit = onfoot.melee()
	h.t.eq(hit, back, "%s: strike from behind connects" % label)
	h.t.eq(back.knocked_out, true, "%s: strike from behind knocks the target out" % label)
	h.t.approx(back.hp, 100.0, 0.001, "%s: silent takedown deals no damage" % label)
	h.t.gt(back.ko_until, Game.time + 25.0, "%s: silent takedown lasts ~30 s (%.1f)" % [label, back.ko_until - Game.time])
	# Side: target faces perpendicular to the attacker (angle 90 deg <= 100) -> normal hit.
	var side := h.spawn_char(v, "pirate", Vector2(40.0, 16.0))
	await h.place(back, v, Vector2(140.0, 16.0))
	side.face_local(PI * 0.5)
	ch.set_vessel(v, Vector2(32.0, 16.0))
	onfoot.set_aim_override_world(v.to_global(Vector2(40.0, 16.0)))
	ch.face_local(0.0)
	await h.t.step(1)
	hit = onfoot.melee()
	h.t.eq(hit, side, "%s: side strike connects" % label)
	h.t.approx(side.hp, 70.0, 0.01, "%s: side strike deals 30 damage" % label)
	h.t.eq(side.knocked_out, false, "%s: side strike does not knock out" % label)
	# Out of cone: target 36 deg off the attacker's facing -> miss.
	var off := h.spawn_char(v, "pirate", Vector2(32.0 + 10.0 * cos(deg_to_rad(36.0)), 16.0 + 10.0 * sin(deg_to_rad(36.0))))
	await h.place(side, v, Vector2(120.0, 16.0))
	ch.set_vessel(v, Vector2(32.0, 16.0))
	onfoot.set_aim_override_world(v.to_global(Vector2(40.0, 16.0)))
	ch.face_local(0.0)
	await h.t.step(1)
	hit = onfoot.melee()
	h.t.eq(hit, null, "%s: target 36 deg outside the 35 deg cone is missed" % label)
	h.t.approx(off.hp, 100.0, 0.001, "%s: missed target keeps full hp" % label)
	# Out of reach (> 14 px) -> miss.
	await h.place(off, v, Vector2(46.5, 16.0))
	ch.set_vessel(v, Vector2(32.0, 16.0))
	onfoot.set_aim_override_world(v.to_global(Vector2(46.5, 16.0)))
	await h.t.step(1)
	hit = onfoot.melee()
	h.t.eq(hit, null, "%s: target at 14.5 px is out of reach" % label)
	# Incapacitated target (stunned) -> silent knockout even from the front.
	await h.place(off, v, Vector2(40.0, 16.0))
	off.stunned_until = Game.time + 5.0
	off.face_local(PI)
	ch.set_vessel(v, Vector2(32.0, 16.0))
	onfoot.set_aim_override_world(v.to_global(Vector2(40.0, 16.0)))
	ch.face_local(0.0)
	await h.t.step(1)
	hit = onfoot.melee()
	h.t.eq(hit, off, "%s: strike on a stunned target connects" % label)
	h.t.eq(off.knocked_out, true, "%s: incapacitated target is knocked out silently" % label)
	h.t.approx(off.hp, 100.0, 0.001, "%s: knockout of an incapacitated target deals no damage" % label)
	# Through the real input path (melee action): fresh target, press action.
	var inp := h.spawn_char(v, "pirate", Vector2(40.0, 16.0))
	await h.place(off, v, Vector2(160.0, 16.0))
	await h.place(side, v, Vector2(170.0, 16.0))
	await h.place(back, v, Vector2(180.0, 16.0))
	await h.place(front, v, Vector2(190.0, 16.0))
	inp.face_local(PI)
	ch.set_vessel(v, Vector2(32.0, 16.0))
	onfoot.set_aim_override_world(v.to_global(Vector2(40.0, 16.0)))
	ch.face_local(0.0)
	await h.t.step(1)
	await h.tap("melee", 2)
	h.t.approx(inp.hp, 70.0, 0.01, "%s: the melee action input triggers a melee attack" % label)
	onfoot.clear_aim_override()
	await h.t.step(2)
	await h.check_invariants(label + " done")
	await h.cleanup_extras()

# --- C. frag --------------------------------------------------------------------------------

func _case_frag_kills_user() -> void:
	var label := "frag kills the user"
	var p := h.player()
	var v := await h.fresh_player_ship(_gallery())
	var ch := await h.enter()
	if ch == null:
		return
	var onfoot: OnFootPlayer = p.onfoot
	await h.place(ch, v, Vector2(20.0, 16.0))
	ch.face_local(-PI * 0.5)
	onfoot.set_aim_override_world(v.to_global(Vector2(20.0, -40.0)))
	ch.hp = 20.0
	await h.t.step(2)
	onfoot.select_gadget("frag")
	onfoot.use_gadget()
	h.t.eq(p.gadgets.active.size(), 1, "%s: frag thrown at the wall" % label)
	await h.t.step(110)
	h.t.eq(ch.alive, false, "%s: point-blank frag kills a 20 hp character" % label)
	h.t.eq(p.state, Player.State.DEAD, "%s: player state DEAD after a self-killing frag" % label)
	h.t.ok(p.death_screen != null and is_instance_valid(p.death_screen), "%s: death screen shown" % label)
	h.t.eq(p.death_cause(), "explosive", "%s: death cause is explosive (got '%s')" % [label, p.death_cause()])
	h.t.eq(h.t.tree.paused, true, "%s: tree paused by the death screen" % label)
	await h.check_invariants(label + " dead")
	p.respawn()
	await h.t.step(5)
	h.t.eq(p.state, Player.State.PILOT, "%s: respawn returns to PILOT" % label)
	h.t.eq(h.t.tree.paused, false, "%s: tree unpaused after respawn" % label)
	h.t.eq(p.onfoot.gadget_count("frag"), 3, "%s: gadgets reset on respawn" % label)
	onfoot.clear_aim_override()
	await h.check_invariants(label + " respawned")
	await h.cleanup_extras()

func _case_frag_door_and_wall() -> void:
	var label := "frag next to door and wall"
	var p := h.player()
	var v := await h.fresh_player_ship(_gallery())
	var ch := await h.enter()
	if ch == null:
		return
	var onfoot: OnFootPlayer = p.onfoot
	var inter: ShipInterior = v.get_interior()
	var door: Door = null
	for dr: Door in inter.doors:
		if dr.kind == "door":
			door = dr
	h.t.ok(door != null, "%s: gallery has a door" % label)
	if door == null:
		return
	# Closed door between corridor (x<184) and cockpit; stand at (170,16), aim at the door centre.
	await h.place(ch, v, Vector2(170.0, 16.0))
	onfoot.set_aim_override_world(v.to_global(Vector2(192.0, 16.0)))
	await h.t.step(60)
	h.t.eq(door.open, false, "%s: door closed before the throw" % label)
	var door_hp0: float = door.hp
	var hp0: float = ch.hp
	onfoot.select_gadget("frag")
	var ok: bool = onfoot.use_gadget()
	h.t.ok(ok, "%s: frag thrown at the door" % label)
	await h.t.step(115)
	h.t.ok(door.hp < door_hp0, "%s: frag next to a door damages the door (%.1f -> %.1f)" % [label, door_hp0, door.hp])
	h.t.gt(hp0 - ch.hp, 20.0, "%s: frag next to a door also hurts the thrower at 22 px (hp %.1f -> %.1f)" % [label, hp0, ch.hp])
	# And a frag thrown at a wall damages the hull parts around it.
	var hull_part: int = v.design.part_at(Vector2i(2, 0))
	var hull_hp0: float = v.part_hp(hull_part)
	ch.hp = 100.0
	await h.place(ch, v, Vector2(20.0, 16.0))
	onfoot.set_aim_override_world(v.to_global(Vector2(20.0, -40.0)))
	await h.t.step(2)
	ok = onfoot.use_gadget()
	h.t.ok(ok, "%s: frag thrown at the ceiling wall" % label)
	await h.t.step(115)
	h.t.lt(v.part_hp(hull_part), hull_hp0, "%s: frag next to a wall damages the hull part behind it" % label)
	onfoot.clear_aim_override()
	await h.check_invariants(label + " done")
	await h.cleanup_extras()

# --- D. EMP next to wall ---------------------------------------------------------------------

func _case_emp_wall() -> void:
	var label := "EMP next to wall"
	var p := h.player()
	var v := await h.fresh_player_ship(_gallery())
	var ch := await h.enter()
	if ch == null:
		return
	var onfoot: OnFootPlayer = p.onfoot
	var inter: ShipInterior = v.get_interior()
	await h.place(ch, v, Vector2(20.0, 16.0))
	ch.face_local(-PI * 0.5)
	onfoot.set_aim_override_world(v.to_global(Vector2(20.0, -40.0)))
	var room: int = inter.room_at(Vector2(20.0, 16.0))
	h.t.ok(room >= 0, "%s: corridor room found" % label)
	var bystander := h.spawn_char(v, "pirate", Vector2(34.0, 16.0))
	await h.t.step(2)
	onfoot.select_gadget("emp")
	var ok: bool = onfoot.use_gadget()
	h.t.ok(ok, "%s: EMP thrown at the wall" % label)
	await h.t.step(110)
	h.t.ok(not ch.can_act(), "%s: the thrower next to the wall is stunned by their own EMP" % label)
	h.t.ok(not bystander.can_act(), "%s: a bystander within 70 px is stunned" % label)
	h.t.gt(ch.stunned_until, Game.time + 4.0, "%s: EMP stun lasts ~6 s" % label)
	h.t.eq(bool((inter.rooms[room] as Dictionary)["lit"]), false, "%s: the room goes dark" % label)
	var relight_left := 0.0
	for tm_v: Variant in p.gadgets.timers:
		var tm: Dictionary = tm_v
		if str(tm.get("kind", "")) == "relight" and int(tm.get("room", -1)) == room:
			relight_left = float(tm.get("left", 0.0))
	h.t.gt(relight_left, 18.0, "%s: lights scheduled to return after 20 s (left %.2f)" % [label, relight_left])
	# Stunned characters cannot act: gadget use is refused while stunned.
	h.t.eq(onfoot.use_gadget(), false, "%s: stunned player cannot throw a gadget" % label)
	# Fast-forward the 20 s relight.
	await h.t.step(1210)
	h.t.eq(bool((inter.rooms[room] as Dictionary)["lit"]), true, "%s: room lights come back after 20 s" % label)
	h.t.ok(ch.can_act(), "%s: stun wears off" % label)
	onfoot.clear_aim_override()
	await h.check_invariants(label + " done")
	await h.cleanup_extras()

# --- E. smoke next to wall -------------------------------------------------------------------

func _case_smoke_wall() -> void:
	var label := "smoke next to wall"
	var p := h.player()
	var v := await h.fresh_player_ship(_gallery())
	var ch := await h.enter()
	if ch == null:
		return
	var onfoot: OnFootPlayer = p.onfoot
	var inter: ShipInterior = v.get_interior()
	await h.place(ch, v, Vector2(20.0, 16.0))
	ch.face_local(-PI * 0.5)
	onfoot.set_aim_override_world(v.to_global(Vector2(20.0, -40.0)))
	var room: int = inter.room_at(Vector2(20.0, 16.0))
	var los0: bool = inter.line_of_sight(Vector2(20.0, 16.0), Vector2(170.0, 16.0))
	print("   [%s] before smoke: room=%d los=%s occ=%s" % [label, room, str(los0), str(inter.occupants)])
	await h.t.step(2)
	onfoot.select_gadget("smoke")
	var ok: bool = onfoot.use_gadget()
	h.t.ok(ok, "%s: smoke thrown at the wall" % label)
	await h.t.step(100)
	h.t.gt(float((inter.rooms[room] as Dictionary)["smoke"]), 11.0, "%s: smoke fills the room for 14 s" % label)
	h.t.eq(inter.room_at(Vector2(20.0, 16.0)), room, "%s: smoke grenade landed in the corridor next to the wall" % label)
	h.t.eq(inter.is_walkable(Vector2i(2, 1)), true, "%s: wall behind the smoke stays intact" % label)
	h.t.eq(inter.line_of_sight(Vector2(20.0, 16.0), Vector2(170.0, 16.0)), false, "%s: smoke blocks line of sight beyond 24 px" % label)
	await h.t.step(880)
	var smoke_left: float = float((inter.rooms[room] as Dictionary)["smoke"])
	var los1: bool = inter.line_of_sight(Vector2(20.0, 16.0), Vector2(170.0, 16.0))
	print("   [%s] after 14.6 s: smoke=%.3f los=%s dev_state=%d" % [label, smoke_left, str(los1), p.state])
	h.t.lt(smoke_left, 1.0, "%s: smoke clears after ~14 s" % label)
	h.t.eq(los1, true, "%s: line of sight returns after the smoke clears (smoke=%.2f, dev_state=%d)" % [label, smoke_left, p.state])
	onfoot.clear_aim_override()
	await h.check_invariants(label + " done")
	await h.cleanup_extras()

# --- F. breach charge next to wall -----------------------------------------------------------

func _case_breach_wall() -> void:
	var label := "breach charge next to wall"
	var p := h.player()
	var v := await h.fresh_player_ship(_gallery())
	var ch := await h.enter()
	if ch == null:
		return
	var onfoot: OnFootPlayer = p.onfoot
	var inter: ShipInterior = v.get_interior()
	await h.place(ch, v, Vector2(20.0, 16.0))
	ch.face_local(-PI * 0.5)
	onfoot.set_aim_override_world(v.to_global(Vector2(20.0, -40.0)))
	var room: int = inter.room_at(Vector2(20.0, 16.0))
	var block := [Vector2i(2, 0), Vector2i(3, 0), Vector2i(2, 1), Vector2i(3, 1)]
	await h.t.step(2)
	onfoot.select_gadget("breach")
	var ok: bool = onfoot.use_gadget()
	h.t.ok(ok, "%s: charge placed against the ceiling wall" % label)
	h.t.eq(p.gadgets.charges.size(), 1, "%s: one charge armed" % label)
	await h.t.step(185)
	h.t.eq(p.gadgets.charges.size(), 0, "%s: charge detonated after 3 s" % label)
	var opened := 0
	var floors_intact := true
	for t_v: Variant in block:
		var tile: Vector2i = t_v
		if tile.y == 0:
			if int(inter.get_tile(tile)) == 0:
				opened += 1
		elif int(inter.get_tile(tile)) == 0:
			floors_intact = false
	h.t.gt(float(opened), 0.0, "%s: wall tiles of the 2x2 block blown into space (%d of 2)" % [label, opened])
	h.t.eq(floors_intact, true, "%s: floor tiles of the block stay intact" % label)
	h.t.eq(bool((inter.rooms[room] as Dictionary)["breached"]), true, "%s: room vents to space" % label)
	h.t.approx(ch.hp, 60.0, 0.01, "%s: blast deals 40 damage within 30 px" % label)
	var pressure0: float = float((inter.rooms[room] as Dictionary)["pressure"])
	await h.t.step(60)
	h.t.lt(float((inter.rooms[room] as Dictionary)["pressure"]), pressure0, "%s: breached room loses pressure" % label)
	await h.t.step(190)
	h.t.lt(float((inter.rooms[room] as Dictionary)["pressure"]), 0.1, "%s: breached room reaches vacuum" % label)
	# The player's suit oxygen drains in vacuum.
	var o0: float = onfoot.oxygen
	await h.t.step(30)
	h.t.lt(onfoot.oxygen, o0, "%s: suit oxygen drains in the breached room" % label)
	onfoot.clear_aim_override()
	await h.check_invariants(label + " done")
	await h.cleanup_extras()
