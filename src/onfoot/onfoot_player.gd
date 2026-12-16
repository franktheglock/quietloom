class_name OnFootPlayer
extends Node
## On-foot controller for the player's Character: movement, aiming, guns, reload, melee, gadgets,
## interaction prompts and hacking. Owned by Player; ticks only while Player.state == ON_FOOT and
## the tree is not paused (PauseAim drives the character while pause-and-aim is active/executing).
##
## Public surface used by Player / HUD / PauseAim / tests:
##   character, oxygen, gadgets, selected_gadget, prompt, prompt_alt, aim_override_active
##   on_stand(ch), on_seat(), on_respawn(), forget()
##   aim_world(), aim_local(), aim_dir_local(), set_aim_override_world(p), clear_aim_override()
##   fire_direction(dir_local), select_weapon(id), start_reload(), cancel_reload(), melee()
##   select_gadget(id), cycle_gadget(step), use_gadget()
##   current_interaction(), prompt_text(), hack_state(), is_hacking()
##   helm_stand_spot(interior) [static], find_helm_prop(interior) [static]

const INTERACT_RANGE := 16.0
const RELOAD_TIME := 1.2
const HACK_MOVE_TOLERANCE := 2.5

var player: Player = null
var character: Character = null

var oxygen: float = 100.0
var gadgets: Dictionary = {"frag": 3, "emp": 3, "smoke": 2, "breach": 2}
var selected_gadget: String = "frag"

var aim_override_active: bool = false
var aim_override_world: Vector2 = Vector2.ZERO

# Weapon reload.
var reload_left: float = 0.0
var reload_total: float = 0.0
var reload_weapon: String = ""

# Interaction / hacking.
var prompt: String = ""
var prompt_alt: String = ""
var _interaction: Dictionary = {}
var _hack_target: Dictionary = {}
var _hack_elapsed: float = 0.0
var _hack_duration: float = 0.0
var _hack_label: String = ""
var _hack_origin: Vector2 = Vector2.ZERO
var _hack_hp: float = 0.0
var _hack_blocked: bool = false      # F must be released after a cancelled-by-damage hack
var _interact_latch: bool = false    # ignore the F press that was used to leave the cockpit

var _touched_vessels: Array[Vessel] = []
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()

func _init() -> void:
	_rng.randomize()

# =============================================================================================
# Static interior helpers
# =============================================================================================

static func find_helm_prop(inter: ShipInterior) -> Dictionary:
	if inter == null:
		return {}
	for p_v: Variant in inter.props:
		if p_v is Dictionary and str((p_v as Dictionary).get("kind", "")) == "prop_helm":
			return p_v as Dictionary
	return {}

## A free walkable tile centre right next to the helm prop (where the player stands when leaving
## the pilot seat and where the seated body sits). Falls back to the largest room's centre.
static func helm_stand_spot(inter: ShipInterior) -> Vector2:
	if inter == null:
		return Vector2.ZERO
	var helm := find_helm_prop(inter)
	if not helm.is_empty():
		var t_v: Variant = helm.get("tile", Vector2i.ZERO)
		if t_v is Vector2i:
			var start: Vector2i = t_v
			var visited: Dictionary = {start: true}
			var queue: Array[Vector2i] = [start]
			var qi := 0
			var dirs: Array[Vector2i] = [Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 0), Vector2i(0, -1)]
			while qi < queue.size() and qi < 512:
				var cur: Vector2i = queue[qi]
				qi += 1
				for d: Vector2i in dirs:
					var nb: Vector2i = cur + d
					if visited.has(nb):
						continue
					visited[nb] = true
					if not inter.is_walkable(nb):
						continue
					if inter.prop_kind_at(nb) != "":
						continue
					if inter.door_at_tile(nb) != null:
						continue
					return Vector2((float(nb.x) + 0.5) * float(C.ITILE), (float(nb.y) + 0.5) * float(C.ITILE))
	# Fallback: centre of the largest room.
	var best_center := Vector2.ZERO
	var best_count := -1
	for rid_v: Variant in inter.rooms:
		var room: Dictionary = inter.rooms[rid_v]
		var cnt: int = (room.get("tiles", []) as Array).size()
		if cnt > best_count:
			best_count = cnt
			var c_v: Variant = room.get("center", Vector2.ZERO)
			best_center = c_v if c_v is Vector2 else Vector2.ZERO
	return best_center

# =============================================================================================
# Lifecycle (called by Player)
# =============================================================================================

## The player stood up: `ch` is now walking around inside its vessel.
func on_stand(ch: Character) -> void:
	character = ch
	_cancel_hack()
	_hack_blocked = false
	_interact_latch = Input.is_action_pressed("interact")
	cancel_reload()
	_interaction = {}
	prompt = ""
	prompt_alt = ""
	aim_override_active = false
	for v: Vessel in _touched_vessels:
		if v != null and is_instance_valid(v):
			v.interior_visible = false
	_touched_vessels.clear()

## The player sat at a helm: keep the Character reference but stop on-foot bookkeeping.
func on_seat() -> void:
	_cancel_hack()
	_hack_blocked = false
	_interact_latch = false
	cancel_reload()
	_interaction = {}
	prompt = ""
	prompt_alt = ""
	aim_override_active = false
	for v: Vessel in _touched_vessels:
		if v != null and is_instance_valid(v):
			v.interior_visible = false
	_touched_vessels.clear()

## Fresh loadout after respawn.
func on_respawn() -> void:
	_cancel_hack()
	cancel_reload()
	release_visibility()
	character = null
	reset_loadout()

func forget() -> void:
	_cancel_hack()
	cancel_reload()
	release_visibility()
	character = null

func reset_loadout() -> void:
	gadgets = Gadgets.START_COUNTS.duplicate()
	selected_gadget = "frag"
	oxygen = 100.0
	_interaction = {}
	prompt = ""
	prompt_alt = ""

func release_visibility() -> void:
	for v: Vessel in _touched_vessels:
		if v != null and is_instance_valid(v):
			v.interior_visible = false
	_touched_vessels.clear()

# =============================================================================================
# Queries
# =============================================================================================

func _char_valid() -> bool:
	return character != null and is_instance_valid(character) and not character.is_queued_for_deletion()

func _vessel() -> Vessel:
	if not _char_valid():
		return null
	var v: Vessel = character.vessel
	if v == null or not is_instance_valid(v):
		return null
	return v

func set_aim_override_world(p: Vector2) -> void:
	aim_override_active = true
	aim_override_world = p

func clear_aim_override() -> void:
	aim_override_active = false

func aim_world() -> Vector2:
	if aim_override_active:
		return aim_override_world
	return Game.world_mouse()

func aim_local() -> Vector2:
	var v := _vessel()
	if v == null:
		return Vector2.ZERO
	return v.to_local(aim_world())

func aim_dir_local() -> Vector2:
	if not _char_valid():
		return Vector2.RIGHT
	var v := _vessel()
	if v == null:
		return Vector2.RIGHT.rotated(character.facing)
	var d: Vector2 = v.to_local(aim_world()) - character.interior_pos
	if d.length_squared() < 0.04:
		return Vector2.RIGHT.rotated(character.facing)
	return d.normalized()

func is_reloading() -> bool:
	return reload_left > 0.0

func reload_progress() -> float:
	if reload_left <= 0.0 or reload_total <= 0.0:
		return 0.0
	return clampf(1.0 - reload_left / reload_total, 0.0, 1.0)

func weapon_id() -> String:
	if _char_valid():
		return character.weapon
	return "pistol"

func weapon_name(id: String = "") -> String:
	var wid := id if id != "" else weapon_id()
	match wid:
		"pistol":
			return "Pistol"
		"smg":
			return "SMG"
		"shotgun":
			return "Shotgun"
		"rifle":
			return "Rifle"
		_:
			return wid.capitalize()

func ammo_count(id: String = "") -> int:
	var wid := id if id != "" else weapon_id()
	if not _char_valid():
		return 0
	return int(character.ammo.get(wid, 0))

func ammo_text() -> String:
	var wid := weapon_id()
	var w: Dictionary = OnFootData.weapon(wid)
	if w.is_empty():
		return "-"
	if not bool(w.get("ammo", true)):
		return "∞"
	return str(ammo_count(wid))

func gadget_count(kind: String) -> int:
	return int(gadgets.get(kind, 0))

func current_interaction() -> Dictionary:
	return _interaction

func prompt_text() -> String:
	return prompt

func is_hacking() -> bool:
	return not _hack_target.is_empty()

func hack_state() -> Dictionary:
	if _hack_target.is_empty():
		return {"active": false, "progress": 0.0, "label": ""}
	var p: float = 0.0
	if _hack_duration > 0.0:
		p = clampf(_hack_elapsed / _hack_duration, 0.0, 1.0)
	return {"active": true, "progress": p, "label": _hack_label}

# =============================================================================================
# Per-tick simulation
# =============================================================================================

func _physics_process(delta: float) -> void:
	if player == null or not is_instance_valid(player):
		return
	if player.state != Player.State.ON_FOOT:
		return
	if not _char_valid():
		return
	if not character.alive:
		_cancel_hack()
		cancel_reload()
		_interaction = {}
		prompt = ""
		prompt_alt = ""
		return
	var pa: PauseAim = player.pause_aim
	if pa != null and (pa.active or pa.executing):
		return
	_tick_oxygen(delta)
	character.tick(delta)
	if not character.alive:
		return
	_update_visibility()
	_ensure_camera_target()
	_update_aim()
	_handle_movement(delta)
	_handle_weapons(delta)
	_scan_interaction()
	_handle_interaction(delta)

func _tick_oxygen(delta: float) -> void:
	if Game.is_creative():
		oxygen = 100.0
		return
	var env: Dictionary = character.environment()
	var vacuum: bool = float(env.get("pressure", 1.0)) < 0.1
	if vacuum:
		oxygen = maxf(0.0, oxygen - 5.0 * delta)
		if oxygen <= 0.0:
			character.take_damage(12.0 * delta, "vacuum", null)
	else:
		oxygen = minf(100.0, oxygen + 20.0 * delta)

func _update_aim() -> void:
	var v := _vessel()
	if v == null:
		return
	var d: Vector2 = v.to_local(aim_world()) - character.interior_pos
	if d.length_squared() > 0.25:
		character.face_local(d.angle())

## Keeps the camera on the character even after a dock-door transfer reparents the body (which
## briefly removes it from the tree and makes CameraRig drop its target).
func _ensure_camera_target() -> void:
	var cam := Game.camera as CameraRig
	if cam == null or not is_instance_valid(cam):
		return
	if cam.get_target() != character:
		cam.set_target(character, Player.ON_FOOT_CAMERA_RADIUS)

## Immediately refreshes interior visibility + seen rooms for the vessel the character is in and
## every vessel docked to it (called when stepping out of the cockpit).
func update_visibility_now() -> void:
	_update_visibility()

func _update_visibility() -> void:
	var cur := _vessel()
	if cur == null:
		return
	var want: Array[Vessel] = Boarding.linked_vessels(cur, true)
	for v: Vessel in _touched_vessels:
		if v != null and is_instance_valid(v) and not want.has(v):
			v.interior_visible = false
	_touched_vessels.clear()
	var ch_world: Vector2 = character.world_pos()
	for v2: Vessel in want:
		if v2 == null or not is_instance_valid(v2) or v2.is_queued_for_deletion():
			continue
		v2.interior_visible = true
		_touched_vessels.append(v2)
		_update_vision_for(v2, ch_world)

func _update_vision_for(v: Vessel, ch_world: Vector2) -> void:
	if v.design == null:
		return
	var inter: ShipInterior = v.get_interior()
	if inter == null:
		return
	var vr: Dictionary = inter.visible_rooms
	vr.clear()
	var my_local: Vector2 = v.to_local(ch_world)
	var my_room: int = int(inter.room_at(my_local))
	for rid_v: Variant in inter.rooms:
		var rid: int = int(rid_v)
		if rid == my_room:
			vr[rid] = true
			continue
		var room: Dictionary = inter.rooms[rid_v]
		var c_v: Variant = room.get("center", Vector2.ZERO)
		var c: Vector2 = c_v if c_v is Vector2 else Vector2.ZERO
		var seen: bool = inter.line_of_sight(my_local, c)
		if not seen:
			for off: Vector2 in [Vector2(8.0, 0.0), Vector2(-8.0, 0.0), Vector2(0.0, 8.0), Vector2(0.0, -8.0)]:
				var sp: Vector2 = c + off
				var t := Vector2i(floori(sp.x / float(C.ITILE)), floori(sp.y / float(C.ITILE)))
				if inter.is_walkable(t) and inter.line_of_sight(my_local, sp):
					seen = true
					break
		if seen:
			vr[rid] = true
	inter.sync_seen()

func _handle_movement(delta: float) -> void:
	var v := _vessel()
	if v == null:
		return
	var sneak: bool = Input.is_action_pressed("sneak")
	var sprint: bool = Input.is_action_pressed("sprint") and not sneak
	character.sneaking = sneak
	var ix: float = Input.get_axis("move_left", "move_right")
	var iy: float = Input.get_axis("move_up", "move_down")
	var dir_world := Vector2(ix, iy)
	if dir_world.length_squared() > 1.0:
		dir_world = dir_world.normalized()
	var dir_local: Vector2 = dir_world.rotated(-v.global_rotation)
	var speed := OnFootData.WALK_SPEED
	if sneak:
		speed = OnFootData.SNEAK_SPEED
	elif sprint:
		speed = OnFootData.SPRINT_SPEED
	var moving: bool = dir_local.length_squared() > 0.0001 and character.can_act()
	character.sprinting = sprint and moving
	if moving:
		character.move_local(dir_local, speed, delta)
	else:
		character.move_local(Vector2.ZERO, 0.0, delta)

func _handle_weapons(delta: float) -> void:
	if reload_left > 0.0:
		reload_left -= delta
		if reload_left <= 0.0:
			_finish_reload()
	# Switch weapons with the binding slots 1..4.
	var n: int = mini(OnFootData.WEAPON_ORDER.size(), Keys.SLOT_ACTIONS.size())
	for i in n:
		if Input.is_action_just_pressed(str(Keys.SLOT_ACTIONS[i])):
			select_weapon(str(OnFootData.WEAPON_ORDER[i]))
	if Input.is_action_just_pressed("reload"):
		start_reload()
	if Input.is_action_just_pressed("melee"):
		melee()
	if Input.is_action_just_pressed("gadget"):
		use_gadget()
	if Input.is_action_just_pressed("aim"):
		cycle_gadget(1)
	var wid: String = character.weapon
	var w: Dictionary = OnFootData.weapon(wid)
	if w.is_empty():
		return
	var automatic: bool = wid == "smg"
	var want_fire: bool = Input.is_action_pressed("fire") if automatic else Input.is_action_just_pressed("fire")
	if not want_fire:
		return
	if reload_left > 0.0:
		return
	var res: Dictionary = fire_direction(aim_dir_local())
	if bool(res.get("fired", false)):
		return
	var uses_ammo: bool = bool(w.get("ammo", true))
	if uses_ammo and not Game.is_creative() and int(character.ammo.get(wid, 0)) <= 0:
		if Input.is_action_just_pressed("fire") or automatic:
			if not start_reload():
				Sfx.play("error", 0.35)

## Fires the current weapon along `dir_local` (vessel-local). Returns Character.fire_weapon's result.
func fire_direction(dir_local: Vector2) -> Dictionary:
	if player == null or player.state != Player.State.ON_FOOT:
		return {"fired": false}
	if not _char_valid() or not character.alive:
		return {"fired": false}
	if reload_left > 0.0:
		return {"fired": false}
	if not character.can_act():
		return {"fired": false}
	var res: Dictionary = character.fire_weapon(dir_local)
	if bool(res.get("fired", false)) and Game.is_creative():
		var w: Dictionary = OnFootData.weapon(character.weapon)
		if bool(w.get("ammo", true)):
			character.ammo[character.weapon] = int(character.ammo.get(character.weapon, 0)) + 1
	return res

func select_weapon(id: String) -> bool:
	if not OnFootData.has_weapon(id):
		return false
	if not _char_valid():
		return false
	if character.weapon == id:
		return false
	character.weapon = id
	if reload_left > 0.0:
		cancel_reload()
	return true

## Starts a 1.2 s reload when the current weapon uses ammo and is not already full.
func start_reload() -> bool:
	if not _char_valid() or not character.alive:
		return false
	if reload_left > 0.0:
		return false
	var wid: String = character.weapon
	var w: Dictionary = OnFootData.weapon(wid)
	if w.is_empty() or not bool(w.get("ammo", true)):
		return false
	var full: int = int(OnFootData.START_AMMO.get(wid, 0))
	if full <= 0:
		return false
	if int(character.ammo.get(wid, 0)) >= full:
		return false
	reload_weapon = wid
	reload_total = RELOAD_TIME
	reload_left = RELOAD_TIME
	Sfx.play_at("click", character.world_pos(), 0.5)
	return true

func cancel_reload() -> void:
	reload_left = 0.0
	reload_total = 0.0
	reload_weapon = ""

func _finish_reload() -> void:
	var wid := reload_weapon
	reload_left = 0.0
	reload_total = 0.0
	reload_weapon = ""
	if wid == "" or not _char_valid() or not character.alive:
		return
	if character.weapon != wid:
		return
	var full: int = int(OnFootData.START_AMMO.get(wid, 0))
	if full > 0:
		character.ammo[wid] = maxi(int(character.ammo.get(wid, 0)), full)

func melee() -> Character:
	if not _char_valid() or not character.alive:
		return null
	return character.melee_attack()

# --- gadgets -----------------------------------------------------------------------------------

func select_gadget(kind: String) -> bool:
	if not Gadgets.GADGET_ORDER.has(kind):
		return false
	if selected_gadget == kind:
		return false
	selected_gadget = kind
	Sfx.play("hover", 0.4)
	return true

func cycle_gadget(step: int = 1) -> String:
	var order: Array[String] = Gadgets.GADGET_ORDER
	var idx: int = order.find(selected_gadget)
	if idx < 0:
		idx = 0
	idx = posmod(idx + step, order.size())
	selected_gadget = order[idx]
	Sfx.play("hover", 0.4)
	return selected_gadget

func use_gadget() -> bool:
	if not _char_valid() or not character.alive or not character.can_act():
		return false
	var kind: String = selected_gadget
	var count: int = int(gadgets.get(kind, 0))
	if count <= 0:
		Sfx.play("error", 0.45)
		Ev.toast("%s out of charges" % str(Gadgets.NAMES.get(kind, kind)), "warn")
		return false
	var v := _vessel()
	if v == null:
		return false
	var inter: ShipInterior = v.get_interior()
	if inter == null:
		return false
	var gm: Gadgets = player.gadgets if (player != null and is_instance_valid(player)) else null
	if gm == null:
		return false
	if kind == "breach":
		var room: int = int(inter.room_at(character.interior_pos))
		if not gm.place_breach(v, character, character.interior_pos, aim_dir_local(), room):
			Sfx.play("error", 0.45)
			Ev.toast("No wall or door in reach", "warn")
			return false
		gadgets[kind] = count - 1
		return true
	var to_aim: Vector2 = aim_local() - character.interior_pos
	var dist: float = clampf(to_aim.length(), 0.0, Gadgets.THROW_RANGE)
	var dir: Vector2 = to_aim.normalized() if to_aim.length_squared() > 0.04 else aim_dir_local()
	if dist < 8.0:
		dir = aim_dir_local()
		dist = 24.0
	if not gm.throw_grenade(kind, v, character, character.interior_pos, dir, dist):
		return false
	gadgets[kind] = count - 1
	return true

# --- interaction / hacking ---------------------------------------------------------------------

func _scan_interaction() -> void:
	_interaction = {}
	prompt = ""
	prompt_alt = ""
	var v := _vessel()
	if v == null or not character.alive:
		return
	var inter: ShipInterior = v.get_interior()
	if inter == null:
		return
	var pos: Vector2 = character.interior_pos
	var key: String = Keys.label("interact")
	var best: Dictionary = {}
	var best_d := INF
	# Props in reach.
	var prop: Dictionary = inter.prop_near(pos, INTERACT_RANGE)
	if not prop.is_empty():
		var d: float = Hacking.point_rect_dist(pos, Hacking.prop_rect(prop))
		if d <= INTERACT_RANGE:
			var own: Variant = player.vessel if (player != null and is_instance_valid(player)) else null
			var t: Dictionary = Hacking.classify_prop(prop, v, own, key)
			if not t.is_empty():
				t["dist"] = d
				best = t
				best_d = d
	# Doors in reach.
	var door: Door = inter.door_near(pos, INTERACT_RANGE)
	if door != null:
		var d2: float = Hacking.door_dist(door, pos)
		if d2 <= INTERACT_RANGE and d2 < best_d:
			var t2: Dictionary = Hacking.classify_door(door, key)
			if not t2.is_empty():
				t2["dist"] = d2
				best = t2
				best_d = d2
	_interaction = best
	prompt = str(best.get("prompt", ""))
	if _hack_target.is_empty():
		return
	# Drop an in-progress hack whose target vanished or changed.
	if not _same_target(_hack_target, _interaction) or not _target_valid(_hack_target):
		_cancel_hack()

func _handle_interaction(delta: float) -> void:
	var key_down: bool = Input.is_action_pressed("interact")
	if not key_down:
		_hack_blocked = false
		_interact_latch = false
	var t: Dictionary = _interaction
	if t.is_empty():
		_cancel_hack()
		return
	var typ := str(t.get("type", ""))
	var key_just: bool = Input.is_action_just_pressed("interact") and not _interact_latch
	if typ == "sit":
		_cancel_hack()
		if key_just and player != null and is_instance_valid(player):
			player.sit_at_helm()
		return
	if bool(t.get("hold", false)):
		if not key_down:
			_cancel_hack()
			return
		if _hack_blocked or _interact_latch:
			return
		if _hack_target.is_empty() or not _same_target(_hack_target, t):
			_cancel_hack()
			_begin_hack(t)
		_tick_hack(delta)
	else:
		# Press-start timed action (crate): runs to completion without holding.
		if key_just and not _hack_blocked and _hack_target.is_empty():
			_begin_hack(t)
		if _hack_target.is_empty():
			return
		if not _same_target(_hack_target, t):
			_cancel_hack()
			return
		_tick_hack(delta)

func _begin_hack(t: Dictionary) -> void:
	_hack_target = t.duplicate()
	_hack_elapsed = 0.0
	_hack_duration = maxf(float(t.get("duration", 1.0)), 0.01)
	_hack_label = str(t.get("label", t.get("prompt", "")))
	_hack_origin = character.interior_pos
	_hack_hp = character.hp

func _cancel_hack() -> void:
	_hack_target = {}
	_hack_elapsed = 0.0
	_hack_duration = 0.0
	_hack_label = ""

func _tick_hack(delta: float) -> void:
	if not _char_valid() or not character.alive:
		_cancel_hack()
		return
	if character.hp < _hack_hp - 0.001:
		_cancel_hack()
		_hack_blocked = true
		Sfx.play_at("hack_fail", character.world_pos(), 0.5)
		return
	if not character.can_act():
		_cancel_hack()
		return
	if character.interior_pos.distance_to(_hack_origin) > HACK_MOVE_TOLERANCE:
		_cancel_hack()
		return
	if not _target_valid(_hack_target):
		_cancel_hack()
		return
	_hack_elapsed += delta
	if _hack_elapsed >= _hack_duration:
		var t: Dictionary = _hack_target
		_cancel_hack()
		var v := _vessel()
		if v != null:
			var gm: Gadgets = player.gadgets if (player != null and is_instance_valid(player)) else null
			Hacking.apply(t, v, character, gm)

func _target_valid(t: Dictionary) -> bool:
	if t.is_empty():
		return false
	var v := _vessel()
	if v == null or v.design == null:
		return false
	var inter: ShipInterior = v.get_interior()
	if inter == null:
		return false
	var typ := str(t.get("type", ""))
	match typ:
		"door":
			var door_v: Variant = t.get("door", null)
			if door_v == null or not (door_v is Object) or not is_instance_valid(door_v):
				return false
			return inter.doors.has(door_v) and not bool(door_v.get("broken"))
		"crate":
			var prop_v: Variant = t.get("prop", null)
			if not (prop_v is Dictionary):
				return false
			var prop: Dictionary = prop_v
			return not bool(prop.get("looted", false)) and inter.props.has(prop)
		"reactor", "turret", "claim", "sabotage":
			var prop2_v: Variant = t.get("prop", null)
			if not (prop2_v is Dictionary):
				return false
			return inter.props.has(prop2_v)
		_:
			return false

func _same_target(a: Dictionary, b: Dictionary) -> bool:
	if a.is_empty() or b.is_empty():
		return false
	if str(a.get("type", "")) != str(b.get("type", "")):
		return false
	var typ := str(a.get("type", ""))
	if typ == "door":
		return a.get("door", null) == b.get("door", null)
	return is_same(a.get("prop", null), b.get("prop", null))
