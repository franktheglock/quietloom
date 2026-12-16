class_name PauseAim
extends Node
## Tactical pause-and-aim on foot.
##
## Space (action "pause_aim") freezes the tree (`get_tree().paused = true`) while this node keeps
## running (PROCESS_MODE_ALWAYS). In the pause the player aims with the mouse: LMB queues a shot
## along the aim line (0.15 s aim, then fire), RMB queues a move to the clicked point (follows the
## interior path at walk speed, stops on damage), at most 3 queued actions; Backspace clears.
## Space (or Enter) executes: the tree is unpaused and the actions run in order. With the
## Settings "auto_pause_aim" switch on, the pause re-engages after each completed batch.
##
## Public API for the HUD / tests / scenarios: enter_pause(), request_execute(), clear_queue(),
## queue_shot_at(world_pos), queue_move_to(world_pos), cancel_all().

const MAX_ACTIONS := 3
const AIM_TIME := 0.15
const MOVE_SPEED := OnFootData.WALK_SPEED
const SHOT_RETRY_LIMIT := 1.3

var player: Player = null
var active: bool = false
var executing: bool = false
var queue: Array[Dictionary] = []
var preview: Dictionary = {}
var overlay: AimOverlay = null

var _paused_by_us: bool = false
var _exec: Array[Dictionary] = []
var _exec_idx: int = 0
var _exec_phase: String = ""
var _exec_timer: float = 0.0
var _exec_dir: Vector2 = Vector2.RIGHT
var _shot_retry: float = 0.0
var _move_path: PackedVector2Array = PackedVector2Array()
var _move_i: int = 0
var _move_hp: float = 0.0
var _stuck_time: float = 0.0
var _last_pos: Vector2 = Vector2.ZERO
var _move_ticks: int = 0
var _enter_latch: bool = false
var _backspace_latch: bool = false

func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS

func _exit_tree() -> void:
	if _paused_by_us and is_inside_tree():
		var tree := get_tree()
		if tree != null:
			tree.paused = false
	_paused_by_us = false

# --- queries -----------------------------------------------------------------------------------

func is_aiming() -> bool:
	return active

func is_busy() -> bool:
	return active or executing

func queue_size() -> int:
	return queue.size()

# --- main loop ---------------------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	if player == null or not is_instance_valid(player):
		return
	if active:
		_tick_active(delta)
		return
	if executing:
		_tick_exec(delta)
		return
	if player.state == Player.State.ON_FOOT and is_inside_tree():
		if Input.is_action_just_pressed("pause_aim"):
			enter_pause()

func _char() -> Character:
	if player == null or not is_instance_valid(player):
		return null
	var c: Character = player.character
	if c != null and is_instance_valid(c) and not c.is_queued_for_deletion():
		return c
	return null

## World point the cursor is aiming at (Game.world_mouse(), or the OnFootPlayer aim override when
## one is set by tests / screenshot scenarios).
func _aim_world() -> Vector2:
	if player != null and is_instance_valid(player) and player.onfoot != null and is_instance_valid(player.onfoot) and player.onfoot.aim_override_active:
		return player.onfoot.aim_override_world
	return Game.world_mouse()

func _has_ammo(ch: Character) -> bool:
	var w: Dictionary = OnFootData.weapon(ch.weapon)
	if w.is_empty():
		return false
	if not bool(w.get("ammo", true)):
		return true
	if Game.is_creative():
		return true
	return int(ch.ammo.get(ch.weapon, 0)) > 0

# --- enter / leave / cancel --------------------------------------------------------------------

func enter_pause() -> bool:
	if active or executing:
		return false
	if player == null or not is_instance_valid(player) or player.state != Player.State.ON_FOOT:
		return false
	if not is_inside_tree():
		return false
	var ch := _char()
	if ch == null or not ch.alive or not ch.can_act():
		return false
	active = true
	queue.clear()
	_exec.clear()
	_exec_idx = 0
	_exec_phase = ""
	_enter_latch = Input.is_key_pressed(KEY_ENTER) or Input.is_key_pressed(KEY_KP_ENTER)
	if not get_tree().paused:
		get_tree().paused = true
		_paused_by_us = true
	else:
		_paused_by_us = false
	preview = _compute_preview()
	_sync_overlay()
	return true

## Space / Enter while aiming: unpause and execute the queue in order. Empty queue just unpauses.
func request_execute() -> void:
	if not active:
		return
	active = false
	if _paused_by_us and is_inside_tree():
		_paused_by_us = false
		get_tree().paused = false
	preview = {}
	if queue.is_empty():
		_sync_overlay()
		return
	_begin_execute()

func clear_queue() -> void:
	queue.clear()
	if active:
		preview = _compute_preview()
	_sync_overlay()

## Force-stops everything (leaving the cockpit, death, respawn, menu). Unpauses if we paused.
func cancel_all() -> void:
	if _paused_by_us and is_inside_tree():
		var tree := get_tree()
		if tree != null:
			tree.paused = false
	_paused_by_us = false
	active = false
	executing = false
	queue.clear()
	_exec.clear()
	_exec_idx = 0
	_exec_phase = ""
	preview = {}
	_move_path = PackedVector2Array()
	if overlay != null and is_instance_valid(overlay):
		overlay.active = false
		overlay.executing = false
		overlay.queue = []
		overlay.preview = {}
		overlay.visible = false
		overlay.queue_redraw()

# --- aiming (paused) ---------------------------------------------------------------------------

func _tick_active(delta: float) -> void:
	if player.state != Player.State.ON_FOOT:
		cancel_all()
		return
	var ch := _char()
	if ch == null or not ch.alive or not ch.can_act():
		cancel_all()
		return
	preview = _compute_preview()
	var enter_down := Input.is_key_pressed(KEY_ENTER) or Input.is_key_pressed(KEY_KP_ENTER)
	var enter_just: bool = enter_down and not _enter_latch
	_enter_latch = enter_down
	var bs_down := Input.is_key_pressed(KEY_BACKSPACE)
	var bs_just: bool = bs_down and not _backspace_latch
	_backspace_latch = bs_down
	if Input.is_action_just_pressed("pause_aim") or enter_just:
		request_execute()
		return
	if Input.is_action_just_pressed("pause"):
		# Esc backs out of pause-and-aim without executing anything.
		clear_queue()
		request_execute()
		return
	if bs_just:
		clear_queue()
	if Input.is_action_just_pressed("fire"):
		queue_shot_at(_aim_world())
	elif Input.is_action_just_pressed("aim"):
		queue_move_to(_aim_world())
	_sync_overlay()

func _compute_preview() -> Dictionary:
	var ch := _char()
	if ch == null:
		return {}
	var v: Vessel = ch.vessel
	if v == null or not is_instance_valid(v):
		return {}
	var inter: ShipInterior = v.get_interior()
	if inter == null:
		return {}
	var local_mouse: Vector2 = v.to_local(_aim_world())
	var to_mouse: Vector2 = local_mouse - ch.interior_pos
	var dir: Vector2 = to_mouse
	if dir.length_squared() < 0.04:
		dir = Vector2.RIGHT.rotated(ch.facing)
	else:
		dir = dir.normalized()
		ch.face_local(dir.angle())
	var w: Dictionary = OnFootData.weapon(ch.weapon)
	var wrange: float = float(w.get("range", 260.0))
	var muzzle: Vector2 = ch.eye_local()
	var max_d: float = clampf(to_mouse.length(), 0.0, wrange)
	var hit: Dictionary = _trace(inter, v, ch, muzzle, dir, max_d)
	var res: Dictionary = hit
	res["from_local"] = muzzle
	res["dir_local"] = dir
	res["aim_local"] = local_mouse
	return res

## Traces a shot from `muzzle` along `dir` up to `max_dist`: nearest of a living character
## (segment vs circle) and a solid tile / door (interior.raycast). Returns
## {to_local, hit_kind: "character"|"door"|"wall"|"none", target, door, tile}.
func _trace(inter: ShipInterior, vessel: Vessel, actor: Character, muzzle: Vector2, dir: Vector2, max_dist: float) -> Dictionary:
	var wall_dist: float = max_dist
	var ih: Dictionary = {}
	var ih_v: Variant = inter.raycast(muzzle, muzzle + dir * max_dist)
	if ih_v is Dictionary:
		ih = ih_v
	if bool(ih.get("hit", false)):
		var hp_v: Variant = ih.get("pos", muzzle)
		var hp: Vector2 = hp_v if hp_v is Vector2 else muzzle
		wall_dist = clampf((hp - muzzle).dot(dir), 0.0, max_dist)
	# Nearest character on the segment (same rule as Character._nearest_char_on_ray).
	var best_c: Character = null
	var best_t: float = wall_dist + 0.001
	for o_v: Variant in inter.occupants:
		if not is_instance_valid(o_v) or o_v == actor or not (o_v is Character):
			continue
		var c: Character = o_v as Character
		if not c.alive or c.vessel != vessel:
			continue
		var oc: Vector2 = muzzle - c.interior_pos
		var b: float = oc.dot(dir)
		var r: float = c.radius
		var cval: float = oc.dot(oc) - r * r
		var disc: float = b * b - cval
		if disc < 0.0:
			continue
		var sq: float = sqrt(disc)
		var t: float = -b - sq
		if t < 0.0:
			if cval <= 0.0:
				t = 0.0
			else:
				t = -b + sq
				if t < 0.0:
					continue
		if t <= best_t:
			best_t = t
			best_c = c
	if best_c != null:
		return {"to_local": muzzle + dir * best_t, "hit_kind": "character", "target": best_c, "door": null, "tile": Vector2i.ZERO}
	if bool(ih.get("hit", false)):
		var hp2_v: Variant = ih.get("pos", muzzle)
		var hp2: Vector2 = hp2_v if hp2_v is Vector2 else muzzle
		var door_v: Variant = ih.get("door", null)
		var kind := "wall"
		if door_v != null and door_v is Object and is_instance_valid(door_v):
			kind = "door"
		var tile_v: Variant = ih.get("tile", Vector2i.ZERO)
		return {"to_local": hp2, "hit_kind": kind, "target": null, "door": door_v, "tile": tile_v if tile_v is Vector2i else Vector2i.ZERO}
	return {"to_local": muzzle + dir * max_dist, "hit_kind": "none", "target": null, "door": null, "tile": Vector2i.ZERO}

## Queues a shot toward the world-space point `world_pos` (direction only; the shot keeps going
## along that line up to the weapon range). Returns true when it was queued.
func queue_shot_at(world_pos: Vector2) -> bool:
	if queue.size() >= MAX_ACTIONS:
		return false
	var ch := _char()
	if ch == null or not ch.alive or not ch.can_act():
		return false
	var v: Vessel = ch.vessel
	if v == null or not is_instance_valid(v):
		return false
	var inter: ShipInterior = v.get_interior()
	if inter == null:
		return false
	if not _has_ammo(ch):
		Sfx.play("error", 0.45)
		return false
	var local: Vector2 = v.to_local(world_pos)
	var dir: Vector2 = local - ch.interior_pos
	if dir.length_squared() < 0.04:
		dir = Vector2.RIGHT.rotated(ch.facing)
	dir = dir.normalized()
	var w: Dictionary = OnFootData.weapon(ch.weapon)
	var wrange: float = float(w.get("range", 260.0))
	var muzzle: Vector2 = ch.interior_pos + dir * 3.0
	var hit: Dictionary = _trace(inter, v, ch, muzzle, dir, wrange)
	var to_l_v: Variant = hit.get("to_local", muzzle)
	var to_l: Vector2 = to_l_v if to_l_v is Vector2 else muzzle
	queue.append({"type": "shot", "dir": dir, "marker": to_l, "target_hit": str(hit.get("hit_kind", "none"))})
	Sfx.play("click", 0.45)
	_sync_overlay()
	return true

## Queues a move to the world-space point `world_pos` along the interior path. Returns true when
## a path was found and the action was queued.
func queue_move_to(world_pos: Vector2) -> bool:
	if queue.size() >= MAX_ACTIONS:
		return false
	var ch := _char()
	if ch == null or not ch.alive or not ch.can_act():
		return false
	var v: Vessel = ch.vessel
	if v == null or not is_instance_valid(v):
		return false
	var inter: ShipInterior = v.get_interior()
	if inter == null:
		return false
	var target: Vector2 = v.to_local(world_pos)
	var path: PackedVector2Array = inter.path(ch.interior_pos, target, false)
	if path.size() < 2:
		Sfx.play("error", 0.4)
		return false
	var end_pt: Vector2 = path[path.size() - 1]
	queue.append({"type": "move", "target": end_pt, "path": path, "marker": end_pt})
	Sfx.play("click", 0.45)
	_sync_overlay()
	return true

# --- executing ---------------------------------------------------------------------------------

func _begin_execute() -> void:
	executing = true
	_exec.clear()
	for a_v: Variant in queue:
		_exec.append((a_v as Dictionary).duplicate())
	queue.clear()
	_exec_idx = 0
	_exec_phase = ""
	_start_action()
	_sync_overlay()

func _start_action() -> void:
	_shot_retry = 0.0
	_exec_timer = 0.0
	var ch := _char()
	if ch == null or not ch.alive or player == null or player.state != Player.State.ON_FOOT:
		_finish_execute(true)
		return
	if _exec_idx >= _exec.size():
		_finish_execute(false)
		return
	var action: Dictionary = _exec[_exec_idx]
	var typ := str(action.get("type", ""))
	if typ == "shot":
		_exec_phase = "aim"
		_exec_timer = AIM_TIME
		_exec_dir = action.get("dir", Vector2.RIGHT)
	elif typ == "move":
		var v: Vessel = ch.vessel
		var inter: ShipInterior = v.get_interior() if (v != null and is_instance_valid(v)) else null
		if inter == null:
			_exec_idx += 1
			_start_action()
			return
		var target_v: Variant = action.get("target", ch.interior_pos)
		var target: Vector2 = target_v if target_v is Vector2 else ch.interior_pos
		var path: PackedVector2Array = inter.path(ch.interior_pos, target, false)
		if path.size() < 2:
			_exec_idx += 1
			_start_action()
			return
		_move_path = path
		_move_i = 1
		_move_hp = ch.hp
		_stuck_time = 0.0
		_move_ticks = 0
		_last_pos = ch.interior_pos
		_exec_phase = "move"
		action["path"] = path
	else:
		_exec_idx += 1
		_start_action()

func _tick_exec(delta: float) -> void:
	var ch := _char()
	if ch == null or not ch.alive or player == null or player.state != Player.State.ON_FOOT:
		_finish_execute(true)
		return
	if _exec_phase == "aim":
		ch.face_local(_exec_dir.angle())
		_exec_timer -= delta
		if _exec_timer <= 0.0:
			var fired := false
			if player.onfoot != null and is_instance_valid(player.onfoot):
				var res: Dictionary = player.onfoot.fire_direction(_exec_dir)
				fired = bool(res.get("fired", false))
			else:
				var res2: Dictionary = ch.fire_weapon(_exec_dir)
				fired = bool(res2.get("fired", false))
			if fired:
				_exec_idx += 1
				_start_action()
			elif not _has_ammo(ch):
				_exec_idx += 1
				_start_action()
			else:
				# Weapon still cycling (rate limit): keep aiming and retry next tick.
				_shot_retry += delta
				if _shot_retry > SHOT_RETRY_LIMIT:
					_exec_idx += 1
					_start_action()
	elif _exec_phase == "move":
		if ch.hp < _move_hp - 0.0001 or not ch.can_act():
			_finish_execute(true)
			return
		var v: Vessel = ch.vessel
		if v == null or not is_instance_valid(v):
			_finish_execute(true)
			return
		if _move_i >= _move_path.size():
			_exec_idx += 1
			_start_action()
			return
		var wp: Vector2 = _move_path[_move_i]
		var to_wp: Vector2 = wp - ch.interior_pos
		var d: float = to_wp.length()
		if d <= 0.6:
			_move_i += 1
			if _move_i >= _move_path.size():
				_exec_idx += 1
				_start_action()
			return
		ch.move_local(to_wp / d, MOVE_SPEED, delta)
		_move_ticks += 1
		if _move_ticks >= 30:
			_move_ticks = 0
			if ch.interior_pos.distance_to(_last_pos) < 1.0:
				_stuck_time += 0.5
				if _stuck_time >= 1.0:
					_finish_execute(true)
					return
			else:
				_stuck_time = 0.0
			_last_pos = ch.interior_pos
	else:
		_finish_execute(true)

func _finish_execute(cancelled: bool) -> void:
	executing = false
	_exec.clear()
	_exec_idx = 0
	_exec_phase = ""
	queue.clear()
	preview = {}
	_sync_overlay()
	if cancelled:
		return
	if player == null or not is_instance_valid(player) or player.state != Player.State.ON_FOOT:
		return
	if bool(Settings.get_value("auto_pause_aim")):
		var ch := _char()
		if ch != null and ch.alive and ch.can_act():
			enter_pause()

# --- overlay -----------------------------------------------------------------------------------

func _ensure_overlay() -> void:
	var world: Node = Game.world
	if world == null or not is_instance_valid(world):
		if overlay != null and is_instance_valid(overlay):
			overlay.visible = false
		return
	if overlay == null or not is_instance_valid(overlay):
		overlay = AimOverlay.new()
		overlay.name = "AimOverlay"
		world.add_child(overlay)
	elif overlay.get_parent() != world:
		if overlay.get_parent() != null:
			overlay.get_parent().remove_child(overlay)
		world.add_child(overlay)

func _sync_overlay() -> void:
	_ensure_overlay()
	if overlay == null or not is_instance_valid(overlay):
		return
	var ch := _char()
	overlay.vessel = ch.vessel if ch != null else null
	overlay.character = ch
	overlay.active = active
	overlay.executing = executing
	overlay.exec_idx = _exec_idx
	overlay.preview = preview if active else {}
	if active:
		overlay.queue = queue
	elif executing:
		overlay.queue = _exec
	else:
		overlay.queue = []
	overlay.visible = active or executing
	overlay.queue_redraw()
