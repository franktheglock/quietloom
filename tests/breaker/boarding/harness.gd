extends RefCounted
## Shared harness for the boarding breaker suites. Boots the real main scene, spawns/cleans up
## test vessels and characters, and checks the cross-system invariants from the brief.

const DT := 1.0 / 60.0

var t: TestCtx
var main: Node = null
var extras: Array = []
var extra_chars: Array = []
var saved_auto_pause: Variant = true
var tag: String = "boarding"

func _init(ctx: TestCtx, p_tag: String = "boarding") -> void:
	t = ctx
	tag = p_tag

func boot() -> void:
	saved_auto_pause = Settings.get_value("auto_pause_aim")
	await t.step(1)
	main = (load("res://src/main.tscn") as PackedScene).instantiate()
	t.tree.root.add_child(main)
	await t.step(4)
	Settings.set_value("auto_pause_aim", false, false)

func shutdown() -> void:
	t.release_all()
	if t.tree.paused:
		t.tree.paused = false
	var p := player()
	if p != null:
		if p.pause_aim != null and is_instance_valid(p.pause_aim):
			p.pause_aim.cancel_all()
	if Game.ui != null and is_instance_valid(Game.ui):
		(Game.ui as ScreenManager).close_all()
	if main != null and is_instance_valid(main):
		main.queue_free()
	await t.step(4)
	Settings.set_value("auto_pause_aim", saved_auto_pause, false)

func player() -> Player:
	return Game.player as Player

func cam() -> CameraRig:
	return Game.camera as CameraRig

func world() -> Node2D:
	return Game.world as Node2D

# --- spawning / cleanup ---------------------------------------------------------------------

func clear_auto_crew(v: Vessel) -> void:
	await t.step(1)
	if v == null or not is_instance_valid(v):
		return
	var inter_v: Variant = v.get_interior()
	if inter_v == null:
		return
	for occ_v: Variant in (inter_v.occupants as Array).duplicate():
		if occ_v is Character:
			var c: Character = occ_v
			if c.alive:
				c.die("test_cleanup")
			if is_instance_valid(c) and c.get_parent() == v:
				c.queue_free()
	if v.pilot is Character:
		v.pilot = null
	await t.step(2)

func cleanup_extras() -> void:
	var p := player()
	if p != null and p.vessel != null and is_instance_valid(p.vessel) and extras.has(p.vessel):
		if p.boarding != null and is_instance_valid(p.boarding):
			p.boarding.detach_and_cleanup(p.vessel)
		p.set_vessel(null)
	for c_v: Variant in extra_chars:
		if is_instance_valid(c_v) and c_v is Node and not (c_v as Node).is_queued_for_deletion():
			(c_v as Node).queue_free()
	extra_chars.clear()
	for v_v: Variant in extras:
		if is_instance_valid(v_v) and v_v is Vessel and not (v_v as Vessel).is_queued_for_deletion():
			(v_v as Vessel).queue_free()
	extras.clear()
	if Game.hud != null and is_instance_valid(Game.hud):
		var hud_v: Variant = Game.hud
		if hud_v is Hud:
			(hud_v as Hud).detection_level = 0.0
			(hud_v as Hud).detection_state = "unaware"
			((hud_v as Hud)._det_sources as Array).clear()
	await t.step(2)

## Puts the player back in PILOT in a brand-new ship with the given design/transform.
func fresh_player_ship(design: ShipDesign = null, xf: Transform2D = Transform2D.IDENTITY, clear_others: bool = true) -> Vessel:
	var p := player()
	t.release_all()
	if p.pause_aim != null and is_instance_valid(p.pause_aim):
		p.pause_aim.cancel_all()
	if t.tree.paused:
		t.tree.paused = false
	if p.state == Player.State.DEAD:
		p.respawn()
		await t.step(2)
	if Game.ui != null and is_instance_valid(Game.ui):
		(Game.ui as ScreenManager).close_all()
		await t.step(1)
	var old_pv: Vessel = p.vessel if (p.vessel != null and is_instance_valid(p.vessel)) else null
	var seated_char: Character = p.character if (p.character != null and is_instance_valid(p.character)) else null
	if old_pv != null and p.boarding != null and is_instance_valid(p.boarding) and not extras.has(old_pv):
		p.boarding.detach_and_cleanup(old_pv)
	if old_pv != null or p.state == Player.State.ON_FOOT or seated_char != null:
		p.set_vessel(null)
	await cleanup_extras()
	if clear_others:
		for n_v: Node in t.tree.get_nodes_in_group("vessels"):
			if n_v is Vessel and is_instance_valid(n_v) and not (n_v as Node).is_queued_for_deletion() and n_v != p.vessel:
				var ov: Vessel = n_v as Vessel
				if ov.docked_to != null or not (ov.get("_docked_targets") as Array).is_empty():
					ov.undock()
				ov.queue_free()
	if p.onfoot != null and is_instance_valid(p.onfoot):
		p.onfoot.on_respawn()
	if p.gadgets != null and is_instance_valid(p.gadgets):
		p.gadgets.clear_all()
	await t.step(2)
	var d: ShipDesign = design if design != null else ExampleDesigns.starter_ship()
	var v: Vessel = p.spawn_ship(d, xf.origin, 0.0)
	v.global_transform = xf
	v.linear_velocity = Vector2.ZERO
	v.angular_velocity = 0.0
	v.reset_physics_interpolation()
	await t.step(2)
	return v

func spawn_vessel(design: ShipDesign, xf: Transform2D, team: int, auto_crew: bool = false) -> Vessel:
	var v := Vessel.new()
	v.name = "TestVessel"
	world().add_child(v)
	v.setup(design, {"team": team, "pos": xf.origin})
	v.global_transform = xf
	v.linear_velocity = Vector2.ZERO
	v.angular_velocity = 0.0
	v.reset_physics_interpolation()
	extras.append(v)
	if not auto_crew:
		await clear_auto_crew(v)
	return v

func spawn_char(v: Vessel, kind: String, local_pos: Vector2, team: int = C.TEAM_PIRATE, crew: bool = false) -> Character:
	var c := Character.new()
	c.name = "TestCrew"
	world().add_child(c)
	c.setup(kind, team, v, local_pos)
	c.alive_crew = crew
	extra_chars.append(c)
	return c

func enter() -> Character:
	var p := player()
	var ok: bool = p.enter_on_foot()
	await t.step(2)
	if not ok:
		t.ok(false, "%s: enter_on_foot failed (state=%d vessel=%s)" % [tag, p.state, str(p.vessel)])
	return p.character

func place(ch: Character, v: Vessel, local_pos: Vector2) -> void:
	ch.set_vessel(v, local_pos)
	await t.step(1)

func tap(action: String, frames: int = 2) -> void:
	Input.action_press(action)
	await t.step(frames)
	Input.action_release(action)
	await t.step(2)

# --- random helpers / props -----------------------------------------------------------------

func rng(seed_value: int) -> RandomNumberGenerator:
	var r := RandomNumberGenerator.new()
	r.seed = seed_value
	return r

func prop_tiles(inter: ShipInterior, kind: String) -> Array:
	var out: Array = []
	for p_v: Variant in inter.props:
		if p_v is Dictionary and str((p_v as Dictionary).get("kind", "")) == kind:
			out.append((p_v as Dictionary).get("tile", Vector2i.ZERO))
	return out

func room_tile_center(inter: ShipInterior, t_v: Vector2i) -> Vector2:
	return Vector2((float(t_v.x) + 0.5) * float(C.ITILE), (float(t_v.y) + 0.5) * float(C.ITILE))

func first_walkable_tile_in_room(inter: ShipInterior, rid: int) -> Vector2i:
	if not inter.rooms.has(rid):
		return Vector2i(2147483647, 2147483647)
	for t_v: Variant in (inter.rooms[rid] as Dictionary).get("tiles", []):
		var tile: Vector2i = t_v
		if inter.is_walkable(tile) and inter.door_at_tile(tile) == null:
			return tile
	return Vector2i(2147483647, 2147483647)

# --- invariants -----------------------------------------------------------------------------

## One valid Player.state, matching Game.player_mode, a valid camera target, and (in PILOT) a
## live vessel.
func check_invariants(label: String) -> bool:
	var ok_all := true
	var p := player()
	if p == null:
		t.ok(false, "%s: no player" % label)
		return false
	var valid_state: bool = p.state in [Player.State.PILOT, Player.State.MENU, Player.State.BUILDER, Player.State.ON_FOOT, Player.State.DEAD]
	ok_all = t.ok(valid_state, "%s: valid Player.state (got %d)" % [label, p.state]) and ok_all
	var want_mode := -1
	match p.state:
		Player.State.PILOT:
			want_mode = C.PM_PILOT
		Player.State.MENU, Player.State.DEAD:
			want_mode = C.PM_MENU
		Player.State.BUILDER:
			want_mode = C.PM_BUILDER
		Player.State.ON_FOOT:
			want_mode = C.PM_ON_FOOT
	if want_mode >= 0:
		ok_all = t.eq(Game.player_mode, want_mode, "%s: Game.player_mode matches Player.state (%d)" % [label, p.state]) and ok_all
	var c := cam()
	var cam_ok: bool = c != null and is_instance_valid(c)
	if cam_ok:
		var tgt: Variant = c.get_target()
		# CameraRig drops a target that leaves the tree; while the death screen is up a null
		# target is tolerated, a freed (dangling) target never is.
		if tgt != null and not is_instance_valid(tgt):
			t.ok(false, "%s: camera target is a freed object" % label)
			ok_all = false
		elif p.state != Player.State.DEAD and (tgt == null or not is_instance_valid(tgt)):
			t.ok(false, "%s: camera target is null in state %d" % [label, p.state])
			ok_all = false
	else:
		t.ok(false, "%s: camera missing" % label)
		ok_all = false
	if p.state == Player.State.PILOT:
		var v: Vessel = p.vessel
		if v == null or not is_instance_valid(v) or v.design == null:
			t.ok(false, "%s: PILOT with a null/freed vessel and no death screen" % label)
			ok_all = false
		else:
			ok_all = t.ok(c.get_target() == v, "%s: camera follows the piloted vessel" % label) and ok_all
	elif p.state == Player.State.ON_FOOT:
		var ch: Character = p.character
		if ch == null or not is_instance_valid(ch):
			t.ok(false, "%s: ON_FOOT without a valid character" % label)
			ok_all = false
		elif ch.vessel == null or not is_instance_valid(ch.vessel):
			t.ok(false, "%s: ON_FOOT character has no live vessel" % label)
			ok_all = false
		else:
			var parent_ok: bool = ch.get_parent() == ch.vessel or ch.get_parent() == world()
			ok_all = t.ok(parent_ok, "%s: character is a child of its vessel or the world (parent=%s)" % [label, str(ch.get_parent())]) and ok_all
			ok_all = t.ok(c.get_target() == ch, "%s: camera follows the character" % label) and ok_all
	if p.state == Player.State.DEAD:
		ok_all = t.ok(p.death_screen != null and is_instance_valid(p.death_screen), "%s: DEAD shows a death screen" % label) and ok_all
	return ok_all

## Character must sit on a walkable interior tile (or in an open dock doorway band) of its vessel.
func check_char_walkable(label: String, ch: Character, inter: ShipInterior) -> bool:
	var tile := Vector2i(floori(ch.interior_pos.x / float(C.ITILE)), floori(ch.interior_pos.y / float(C.ITILE)))
	if inter.is_walkable(tile):
		return t.ok(true, "%s: character on walkable tile %s" % [label, str(tile)])
	# Allowed in a doorway band between open dock doors.
	var w: Vector2 = ch.world_pos()
	if ch.vessel != null and is_instance_valid(ch.vessel) and ch.vessel.docked_to != null:
		return t.ok(true, "%s: character in dock doorway band (tile %s)" % [label, str(tile)])
	return t.ok(false, "%s: character NOT on a walkable tile (tile=%s pos=%s world=%s)" % [label, str(tile), str(ch.interior_pos), str(w)])
