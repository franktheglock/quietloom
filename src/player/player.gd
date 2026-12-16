class_name Player
extends Node
## Player state machine. PILOT reads the flight actions each physics tick and writes the piloted
## vessel's `control` (it never moves the vessel directly). ON_FOOT drives the player's Character
## through OnFootPlayer (guns, gadgets, hacking, pause-and-aim) and guided docking lives in
## Boarding. Screens drive the MENU and BUILDER states through the ScreenManager: B opens the
## builder on the current ship, Esc opens the pause menu. When the player dies the DEAD state
## shows the DeathScreen until the player respawns in a fresh starter ship.
##
## Prompt priority in PILOT: dock candidate -> "F: Dock"; else docked -> "F: Leave cockpit" (tap)
## / "Hold F: Undock" (hold); else -> "F: Leave cockpit". On foot at your own helm: "F: Sit at
## helm". Sitting sets vessel.pilot = character; standing clears it.

enum State { PILOT, MENU, BUILDER, ON_FOOT, DEAD }

const EV_SCREEN_OPENED := "screen_opened"
const EV_SCREEN_CLOSED := "screen_closed"
const UNDOCK_HOLD_TIME := 0.45
const ON_FOOT_CAMERA_RADIUS := 24.0

var vessel: Vessel = null
var state: int = State.PILOT
var character: Character = null
var seated: bool = false

var onfoot: OnFootPlayer = null
var boarding: Boarding = null
var pause_aim: PauseAim = null
var gadgets: Gadgets = null
var death_screen: DeathScreen = null

var _pre_menu_state: int = State.PILOT
var _f_hold: float = 0.0
var _f_hold_active: bool = false
var _f_consumed: bool = false
var _death_paused_by_us: bool = false
var _last_death_cause: String = ""
var _pilot_visible: Array[Vessel] = []
var _fx_overlay: OnFootFx = null

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_PAUSABLE
	_ensure_helpers()
	Ev.on(EV_SCREEN_OPENED, _on_screen_opened)
	Ev.on(EV_SCREEN_CLOSED, _on_screen_closed)
	Ev.on("character_died", _on_character_died)
	Ev.on("vessel_destroyed", _on_vessel_destroyed)

func _exit_tree() -> void:
	Ev.off(EV_SCREEN_OPENED, _on_screen_opened)
	Ev.off(EV_SCREEN_CLOSED, _on_screen_closed)
	Ev.off("character_died", _on_character_died)
	Ev.off("vessel_destroyed", _on_vessel_destroyed)
	if pause_aim != null and is_instance_valid(pause_aim):
		pause_aim.cancel_all()
	if _death_paused_by_us and is_inside_tree():
		var tree := get_tree()
		if tree != null:
			tree.paused = false
	_death_paused_by_us = false
	if death_screen != null and is_instance_valid(death_screen):
		death_screen.queue_free()
	death_screen = null
	var old_char := character
	if vessel != null and is_instance_valid(vessel):
		if vessel.pilot == self or (old_char != null and is_instance_valid(old_char) and vessel.pilot == old_char):
			vessel.pilot = null
		_write_neutral_to(vessel)
	_free_character()

func _ensure_helpers() -> void:
	if pause_aim == null:
		pause_aim = PauseAim.new()
		pause_aim.name = "PauseAim"
		pause_aim.player = self
		add_child(pause_aim)
	if onfoot == null:
		onfoot = OnFootPlayer.new()
		onfoot.name = "OnFootPlayer"
		onfoot.player = self
		add_child(onfoot)
	if boarding == null:
		boarding = Boarding.new()
		boarding.name = "Boarding"
		boarding.player = self
		add_child(boarding)
	if gadgets == null:
		gadgets = Gadgets.new()
		gadgets.name = "Gadgets"
		gadgets.player = self
		add_child(gadgets)

# --- state ----------------------------------------------------------------------------------

func is_on_foot() -> bool:
	return state == State.ON_FOOT

func _set_state(s: int) -> void:
	if state == s:
		return
	state = s
	match s:
		State.PILOT:
			Game.set_player_mode(C.PM_PILOT)
		State.MENU:
			Game.set_player_mode(C.PM_MENU)
		State.BUILDER:
			Game.set_player_mode(C.PM_BUILDER)
		State.ON_FOOT:
			Game.set_player_mode(C.PM_ON_FOOT)
		State.DEAD:
			Game.set_player_mode(C.PM_MENU)

func _on_screen_opened(d: Dictionary) -> void:
	var nm := str(d.get("name", ""))
	if nm == "pause":
		if state == State.ON_FOOT:
			if pause_aim != null and is_instance_valid(pause_aim):
				pause_aim.cancel_all()
			_pre_menu_state = State.ON_FOOT
			_set_state(State.MENU)
		elif state != State.BUILDER and state != State.DEAD:
			_pre_menu_state = State.PILOT
			_set_state(State.MENU)
	elif nm == "builder":
		_set_state(State.BUILDER)

func _on_screen_closed(d: Dictionary) -> void:
	var nm := str(d.get("name", ""))
	var data_v: Variant = d.get("data", {})
	var data: Dictionary = data_v if data_v is Dictionary else {}
	if nm == "pause":
		if state == State.MENU:
			var restore: int = _pre_menu_state
			if restore != State.ON_FOOT and restore != State.PILOT:
				restore = State.PILOT
			if restore == State.ON_FOOT and (character == null or not is_instance_valid(character) or not character.alive or character.vessel == null):
				restore = State.PILOT
			_set_state(restore)
			if restore == State.ON_FOOT:
				var cam := Game.camera as CameraRig
				if cam != null and is_instance_valid(cam) and character != null and is_instance_valid(character):
					cam.set_target(character, ON_FOOT_CAMERA_RADIUS)
			_pre_menu_state = State.PILOT
	elif nm == "builder":
		if state == State.BUILDER:
			var dv: Variant = data.get("design", null)
			if bool(data.get("saved", false)) and dv is ShipDesign:
				rebuild_vessel(dv as ShipDesign)
			_set_state(State.PILOT)

# --- vessel management ----------------------------------------------------------------------

func _vessel_valid() -> bool:
	return vessel != null and is_instance_valid(vessel) and not vessel.is_queued_for_deletion()

## Switches the piloted vessel at any time (null clears it). Updates vessel.pilot and the camera.
func set_vessel(v: Vessel) -> void:
	_ensure_helpers()
	if pause_aim != null and is_instance_valid(pause_aim):
		pause_aim.cancel_all()
	var old_char: Character = character if (character != null and is_instance_valid(character)) else null
	if old_char != null and onfoot != null:
		onfoot.forget()
	# Release our interior visibility flags before the vessel goes away.
	_clear_pilot_visibility()
	var new_ok: bool = v != null and is_instance_valid(v) and not v.is_queued_for_deletion()
	if _vessel_valid():
		if vessel.pilot == self or (old_char != null and vessel.pilot == old_char):
			vessel.pilot = null
		_write_neutral_to(vessel)
	_free_character()
	character = null
	seated = false
	if new_ok:
		vessel = v
		vessel.pilot = self
	else:
		vessel = null
	if state == State.ON_FOOT or state == State.DEAD:
		_set_state(State.PILOT)
	var cam := Game.camera as CameraRig
	if cam != null and is_instance_valid(cam):
		if _vessel_valid():
			cam.set_target(vessel, _vessel_radius(vessel))
		elif new_ok:
			cam.set_target(v, _vessel_radius(v))
		else:
			cam.set_target(null, 0.0)

## Half-diagonal of a vessel's footprint in world px (camera framing radius).
func _vessel_radius(v: Vessel) -> float:
	if v.design != null:
		var bounds: Rect2i = v.design.bounds()
		if bounds.size.x > 0 and bounds.size.y > 0:
			var w := float(bounds.size.x * C.PART)
			var h := float(bounds.size.y * C.PART)
			return 0.5 * sqrt(w * w + h * h)
	return CameraRig.SMALL_RADIUS

## Creates a vessel in the world at `pos` (the world position of its centre of mass) and pilots it.
func spawn_ship(design: ShipDesign, pos: Vector2, rot: float = 0.0) -> Vessel:
	if design == null:
		return null
	var parent: Node = Game.world if (Game.world != null and is_instance_valid(Game.world)) else get_parent()
	var v := Vessel.new()
	v.name = "PlayerShip"
	parent.add_child(v)
	v.setup(design, {"team": C.TEAM_PLAYER, "pos": pos, "rot": rot})
	set_vessel(v)
	return v

## Rebuilds the piloted vessel in place with an edited design: same world transform, rotation,
## velocity, angular velocity and team; hp of parts that still exist is kept (new parts are full);
## energy/fuel/shield/heat pools are carried over (clamped to the new capacities).
func rebuild_vessel(new_design: ShipDesign) -> Vessel:
	if new_design == null:
		return null
	if not _vessel_valid():
		var sp := Vector2.ZERO
		if Game.world != null and is_instance_valid(Game.world):
			var spv: Variant = Game.world.get("spawn_point")
			if spv is Vector2:
				sp = spv as Vector2
		return spawn_ship(new_design, sp, 0.0)
	var old: Vessel = vessel
	var old_xf: Transform2D = old.global_transform
	var old_vel: Vector2 = old.linear_velocity
	var old_ang: float = old.angular_velocity
	var old_hp: Dictionary = old.hp.duplicate()
	var old_energy: float = old.energy
	var old_fuel: float = old.fuel
	var old_shield: float = old.shield
	var old_heat: float = old.heat
	var old_team: int = old.team
	var old_name: String = str(old.name)
	var parent: Node = old.get_parent()
	if parent == null:
		parent = Game.world if (Game.world != null and is_instance_valid(Game.world)) else get_parent()
	var old_index: int = old.get_index() if old.get_parent() == parent else -1

	var hp_given: Dictionary = {}
	for uid_v: Variant in new_design.parts:
		var uid: int = int(uid_v)
		if old_hp.has(uid):
			hp_given[uid] = float(old_hp[uid])

	# Preserve the seated pilot's Character across the rebuild (the old body is a child of `old`).
	var was_seated: bool = seated
	var saved_char: Dictionary = {}
	if was_seated and character != null and is_instance_valid(character) and character.alive:
		saved_char = {
			"kind": character.kind, "hp": character.hp, "max_hp": character.max_hp,
			"weapon": character.weapon, "ammo": character.ammo.duplicate(),
		}

	var nv := Vessel.new()
	nv.name = old_name if old_name != "" else "PlayerShip"
	parent.add_child(nv)
	if old_index >= 0 and nv.get_parent() == parent:
		parent.move_child(nv, mini(old_index, parent.get_child_count() - 1))
	nv.setup(new_design, {
		"team": old_team,
		"xform": old_xf,
		"vel": old_vel,
		"ang_vel": old_ang,
		"hp": hp_given,
	})
	nv.energy = clampf(old_energy, 0.0, float(nv.stats.get("battery", 0.0)))
	nv.fuel = clampf(old_fuel, 0.0, float(nv.stats.get("fuel_cap", 0.0)))
	nv.shield = clampf(old_shield, 0.0, float(nv.stats.get("shield_cap", 0.0)))
	nv.heat = maxf(0.0, old_heat)
	set_vessel(nv)
	if not saved_char.is_empty() and nv.design != null:
		# Re-seat the character in the rebuilt ship.
		_ensure_helpers()
		var ch := Character.new()
		ch.name = "PlayerCharacter"
		ch.setup(str(saved_char.get("kind", "player")), C.TEAM_PLAYER, nv, OnFootPlayer.helm_stand_spot(nv.get_interior()))
		ch.hp = float(saved_char.get("hp", 100.0))
		ch.max_hp = float(saved_char.get("max_hp", 100.0))
		ch.weapon = str(saved_char.get("weapon", "pistol"))
		var ammo_v: Variant = saved_char.get("ammo", {})
		if ammo_v is Dictionary:
			ch.ammo = (ammo_v as Dictionary).duplicate()
		ch.visible = false
		character = ch
		onfoot.character = ch
		nv.pilot = ch
		seated = true
	if is_instance_valid(old) and not old.is_queued_for_deletion():
		old.queue_free()
	return nv

# --- on foot <-> cockpit --------------------------------------------------------------------

func _free_character() -> void:
	var old_c: Character = character if (character != null and is_instance_valid(character)) else null
	character = null
	if old_c != null:
		if old_c.vessel != null and is_instance_valid(old_c.vessel) and old_c.vessel.pilot == old_c:
			old_c.vessel.pilot = null
		var p: Node = old_c.get_parent()
		if p != null:
			p.remove_child(old_c)
		old_c.queue_free()
	if onfoot != null and onfoot.character != null:
		if not is_instance_valid(onfoot.character) or onfoot.character == old_c:
			onfoot.character = null

## True when the player can stand up from the pilot seat (the ship has a walkable interior with a
## helm prop).
func can_leave_cockpit() -> bool:
	if not _vessel_valid() or vessel.design == null:
		return false
	var inter: ShipInterior = vessel.get_interior()
	if inter == null or inter.rooms.is_empty():
		return false
	return not OnFootPlayer.find_helm_prop(inter).is_empty()

## Leaves the cockpit: the Character appears at the helm prop of the cockpit and the camera follows
## it. Works while docked, landed or in the open sandbox. Returns true on success.
func enter_on_foot() -> bool:
	_ensure_helpers()
	if state != State.PILOT:
		return false
	if boarding != null and boarding.is_docking():
		return false
	if not _vessel_valid():
		return false
	var v: Vessel = vessel
	var inter: ShipInterior = v.get_interior()
	if inter == null or inter.rooms.is_empty():
		Ev.toast("This ship has no interior to walk in.", "warn")
		return false
	# Never step out of a helmless ship: with no helm prop there would be no way to sit back down.
	if OnFootPlayer.find_helm_prop(inter).is_empty():
		return false
	var spot: Vector2 = OnFootPlayer.helm_stand_spot(inter)
	pause_aim.cancel_all()
	_write_neutral_to(v)
	_clear_pilot_visibility()
	# Standing clears the pilot seat.
	if v.pilot == self or v.pilot == character:
		v.pilot = null
	seated = false
	if character == null or not is_instance_valid(character) or not character.alive:
		_free_character()
		character = Character.new()
		character.name = "PlayerCharacter"
		character.setup("player", C.TEAM_PLAYER, v, spot)
		character.facing = 0.0
	else:
		character.visible = true
		character.sneaking = false
		character.sprinting = false
		character.vel = Vector2.ZERO
		character.set_vessel(v, spot)
	onfoot.on_stand(character)
	onfoot.update_visibility_now()
	_set_state(State.ON_FOOT)
	fx_overlay()
	var cam := Game.camera as CameraRig
	if cam != null and is_instance_valid(cam):
		cam.set_target(character, ON_FOOT_CAMERA_RADIUS)
	return true

## Sits at the helm of the vessel the character is in: the Character becomes the seated pilot
## (hidden, `vessel.pilot = character`) and the player is back in PILOT. A helm on a claimed ship
## (team player) also becomes the piloted vessel. Returns true on success.
func sit_at_helm() -> bool:
	_ensure_helpers()
	if state != State.ON_FOOT:
		return false
	if character == null or not is_instance_valid(character) or not character.alive:
		return false
	var cv: Vessel = character.vessel
	if cv == null or not is_instance_valid(cv) or cv.design == null or cv.is_queued_for_deletion():
		return false
	# You can only sit at an actual helm, standing next to it (no remote sitting from mid-air).
	var cinter: ShipInterior = cv.get_interior()
	if cinter == null or OnFootPlayer.find_helm_prop(cinter).is_empty():
		return false
	if character.interior_pos.distance_to(OnFootPlayer.helm_stand_spot(cinter)) > 26.0:
		return false
	pause_aim.cancel_all()
	onfoot.on_seat()
	if cv != vessel:
		if _vessel_valid():
			_write_neutral_to(vessel)
			if vessel.pilot == self or vessel.pilot == character:
				vessel.pilot = null
		_clear_pilot_visibility()
		vessel = cv
	character.sneaking = false
	character.sprinting = false
	character.vel = Vector2.ZERO
	character.visible = false
	vessel.pilot = character
	seated = true
	_write_neutral_to(vessel)
	_set_state(State.PILOT)
	_update_pilot_visibility()
	var cam := Game.camera as CameraRig
	if cam != null and is_instance_valid(cam):
		cam.set_target(vessel, _vessel_radius(vessel))
	return true

func _update_pilot_visibility() -> void:
	if not _vessel_valid():
		_clear_pilot_visibility()
		return
	var docked: bool = boarding != null and boarding.is_docked(vessel)
	var comp: Array[Vessel] = []
	if docked:
		comp = Boarding.linked_vessels(vessel, true)
	for v: Vessel in _pilot_visible:
		if v != null and is_instance_valid(v) and not comp.has(v):
			v.interior_visible = false
	_pilot_visible.clear()
	for v2: Vessel in comp:
		if v2 == null or not is_instance_valid(v2) or v2.is_queued_for_deletion():
			continue
		v2.interior_visible = true
		_pilot_visible.append(v2)

func _clear_pilot_visibility() -> void:
	for v: Vessel in _pilot_visible:
		if v != null and is_instance_valid(v):
			v.interior_visible = false
	_pilot_visible.clear()

# --- death / respawn ------------------------------------------------------------------------

func _on_character_died(d: Dictionary) -> void:
	var c_v: Variant = d.get("character", null)
	if character == null or not (c_v is Character) or c_v != character:
		return
	var cause := str(d.get("cause", "unknown"))
	if Game.is_creative():
		# Creative mode: no death, the player gets back up.
		var ch: Character = character
		if is_instance_valid(ch):
			ch.alive = true
			ch.hp = ch.max_hp
			ch.knocked_out = false
			ch.ko_until = 0.0
			ch.stunned_until = 0.0
			if ch.vessel != null and is_instance_valid(ch.vessel):
				ch.set_vessel(ch.vessel, ch.interior_pos)
			ch.queue_redraw()
		return
	_die(cause)

func _on_vessel_destroyed(d: Dictionary) -> void:
	var v_v: Variant = d.get("vessel", null)
	if not (v_v is Vessel):
		return
	var v: Vessel = v_v as Vessel
	if v != vessel:
		return
	if boarding != null and is_instance_valid(boarding):
		boarding.abort_dock()
	if state == State.ON_FOOT:
		if character == null or not is_instance_valid(character) or character.vessel == v:
			_die("ship destroyed")
		else:
			_pilot_visible.erase(v)
		return
	if state == State.PILOT or state == State.MENU or state == State.BUILDER:
		_die("ship destroyed")

func _die(cause: String) -> void:
	if state == State.DEAD:
		return
	_last_death_cause = cause
	if pause_aim != null and is_instance_valid(pause_aim):
		pause_aim.cancel_all()
	if boarding != null and is_instance_valid(boarding):
		boarding.abort_dock()
	_write_neutral()
	Ev.emit("player_died", {"cause": cause})
	_set_state(State.DEAD)
	_show_death_screen(cause)

func _show_death_screen(cause: String) -> void:
	if death_screen != null and is_instance_valid(death_screen):
		return
	if not is_inside_tree():
		return
	var ds := DeathScreen.new()
	ds.name = "DeathScreen"
	ds.cause = cause
	ds.player = self
	death_screen = ds
	var host: Node = null
	if Game.ui != null and is_instance_valid(Game.ui):
		host = Game.ui.get_parent()
		if host == null:
			host = Game.ui
	elif Game.hud != null and is_instance_valid(Game.hud) and Game.hud.get_parent() != null:
		host = Game.hud.get_parent()
	if host == null:
		host = get_tree().root
	host.add_child(ds)
	if ds is Control:
		(ds as Control).set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	if not get_tree().paused:
		get_tree().paused = true
		_death_paused_by_us = true

func _close_death_screen() -> void:
	if death_screen != null and is_instance_valid(death_screen):
		var p: Node = death_screen.get_parent()
		if p != null:
			p.remove_child(death_screen)
		death_screen.queue_free()
	death_screen = null
	if _death_paused_by_us and is_inside_tree():
		get_tree().paused = false
	_death_paused_by_us = false

func death_cause() -> String:
	return _last_death_cause

## Respawns the player in a fresh ExampleDesigns.starter_ship() at the arena spawn, back in PILOT.
func respawn() -> void:
	if not is_inside_tree():
		return
	_ensure_helpers()
	_close_death_screen()
	pause_aim.cancel_all()
	if boarding != null and is_instance_valid(boarding):
		boarding.abort_dock()
	var old_v: Vessel = vessel if _vessel_valid() else null
	_clear_pilot_visibility()
	vessel = null
	if old_v != null:
		if boarding != null and is_instance_valid(boarding):
			boarding.detach_and_cleanup(old_v)
		if old_v.pilot == self or old_v.pilot == character:
			old_v.pilot = null
		_write_neutral_to(old_v)
		old_v.queue_free()
	if onfoot != null and is_instance_valid(onfoot):
		onfoot.on_respawn()
	_free_character()
	if gadgets != null and is_instance_valid(gadgets):
		gadgets.clear_all()
	var spawn := Vector2.ZERO
	if Game.world != null and is_instance_valid(Game.world):
		var sp: Variant = Game.world.get("spawn_point")
		if sp is Vector2:
			spawn = sp as Vector2
	seated = false
	_last_death_cause = ""
	_set_state(State.PILOT)
	var nv := spawn_ship(ExampleDesigns.starter_ship(), spawn, 0.0)
	if nv != null:
		nv.pilot = self
		_set_state(State.PILOT)
		var cam := Game.camera as CameraRig
		if cam != null and is_instance_valid(cam):
			cam.set_target(nv, _vessel_radius(nv))
			cam.reset_zoom_nudge()
	Ev.emit("player_respawned", {"vessel": nv})

# --- screens --------------------------------------------------------------------------------

## Opens the pause menu (pauses the world through the ScreenManager). Returns the screen or null.
func open_pause() -> Node:
	var ui := Game.ui as ScreenManager
	if ui == null or not is_instance_valid(ui):
		return null
	if not ui.has_screen("pause"):
		Ev.toast("Pause menu is not available.", "warn")
		return null
	return ui.open("pause", {})

## Opens the builder on the current ship (free editing in the arena). Returns the screen or null.
func open_builder() -> Node:
	var ui := Game.ui as ScreenManager
	if ui == null or not is_instance_valid(ui):
		return null
	if ui.is_open("builder"):
		return ui.open("builder", {})
	if not ui.has_screen("builder"):
		Ev.toast("Ship builder is not available.", "warn")
		return null
	if state == State.ON_FOOT or (state == State.MENU and _pre_menu_state == State.ON_FOOT):
		Ev.toast("Sit at the helm to edit your ship.", "warn")
		return null
	if state != State.PILOT:
		return null
	if not _vessel_valid():
		Ev.toast("No ship to edit.", "warn")
		return null
	var scr: Node = ui.open("builder", {"design": vessel.design.clone(), "live": true})
	if scr == null:
		Ev.toast("Ship builder could not be opened.", "warn")
	return scr

# --- prompts / HUD queries ------------------------------------------------------------------

## Primary interaction prompt for the HUD ("" when there is nothing to do).
func prompt_text() -> String:
	if state == State.ON_FOOT:
		return onfoot.prompt if (onfoot != null and is_instance_valid(onfoot)) else ""
	if state == State.PILOT:
		if boarding == null or not is_instance_valid(boarding):
			return ""
		var key: String = Keys.label("interact")
		if boarding.is_docking():
			return "Docking…"
		if boarding.has_candidate():
			return "%s: Dock" % key
		if _vessel_valid() and can_leave_cockpit():
			return "%s: Leave cockpit" % key
		return ""
	return ""

## Secondary prompt line under the primary one (e.g. "Hold F: Undock" while docked in PILOT).
func prompt_secondary_text() -> String:
	if state == State.PILOT and _vessel_valid() and boarding != null and is_instance_valid(boarding):
		if boarding.is_docking():
			return ""
		if not boarding.has_candidate() and boarding.is_docked(vessel):
			return "Hold %s: Undock" % Keys.label("interact")
	return ""

## Active hack state for the HUD progress ring: {active, progress (0..1), label}.
func hack_state() -> Dictionary:
	if onfoot != null and is_instance_valid(onfoot):
		return onfoot.hack_state()
	return {"active": false, "progress": 0.0, "label": ""}

## World-space overlay node for on-foot tracers / burst rings (created under Game.world on demand).
func fx_overlay() -> OnFootFx:
	if Game.world == null or not is_instance_valid(Game.world):
		return null
	if _fx_overlay != null and is_instance_valid(_fx_overlay) and _fx_overlay.get_parent() == Game.world:
		return _fx_overlay
	var existing: Node = Game.world.get_node_or_null("OnFootFx")
	if existing is OnFootFx and is_instance_valid(existing):
		_fx_overlay = existing as OnFootFx
		return _fx_overlay
	_fx_overlay = OnFootFx.new()
	_fx_overlay.name = "OnFootFx"
	Game.world.add_child(_fx_overlay)
	return _fx_overlay

# --- input / simulation ---------------------------------------------------------------------

func _unhandled_input(event: InputEvent) -> void:
	if state != State.PILOT and state != State.ON_FOOT:
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if not mb.pressed:
			return
		var cam := Game.camera as CameraRig
		if cam == null or not is_instance_valid(cam):
			return
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			cam.nudge_zoom(1)
			if get_viewport() != null:
				get_viewport().set_input_as_handled()
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			cam.nudge_zoom(-1)
			if get_viewport() != null:
				get_viewport().set_input_as_handled()

func _physics_process(delta: float) -> void:
	if state == State.ON_FOOT:
		if character == null or not is_instance_valid(character) or character.is_queued_for_deletion():
			_die("ship destroyed")
			return
		if Input.is_action_just_pressed("pause"):
			open_pause()
		return
	if state != State.PILOT:
		_write_neutral()
		return
	if Input.is_action_just_pressed("pause"):
		_write_neutral()
		open_pause()
		return
	if Input.is_action_just_pressed("builder"):
		_write_neutral()
		open_builder()
		return
	if _vessel_valid():
		_write_pilot_controls(vessel)
		_handle_pilot_interact(delta)
		_update_pilot_visibility()
	else:
		_write_neutral()
		_f_hold_active = false
		_f_consumed = false
		if vessel != null and not is_instance_valid(vessel):
			_die("ship destroyed")

func _handle_pilot_interact(delta: float) -> void:
	if boarding == null or not is_instance_valid(boarding):
		return
	if boarding.is_docking():
		_f_hold_active = false
		return
	var f_just: bool = Input.is_action_just_pressed("interact")
	var f_down: bool = Input.is_action_pressed("interact")
	var f_up: bool = Input.is_action_just_released("interact")
	if boarding.has_candidate():
		_f_hold_active = false
		_f_consumed = false
		if f_just:
			boarding.begin_dock(boarding.candidate_vessel, boarding.candidate)
		return
	if boarding.is_docked(vessel):
		if f_just and not _f_consumed:
			_f_hold_active = true
			_f_hold = 0.0
		if _f_hold_active:
			if f_down:
				_f_hold += delta
				if _f_hold >= UNDOCK_HOLD_TIME:
					_f_hold_active = false
					_f_consumed = true
					boarding.undock_now(vessel)
					return
			elif not f_just:
				var was_tap: bool = _f_hold < UNDOCK_HOLD_TIME
				_f_hold_active = false
				if was_tap and not _f_consumed:
					enter_on_foot()
				if f_up:
					_f_consumed = false
		elif f_up:
			_f_consumed = false
		return
	# Not docked: tap F to leave the cockpit.
	_f_hold_active = false
	_f_consumed = false
	if f_just:
		enter_on_foot()

## Writes the flight actions into the vessel's control dictionary (local x fwd, local y right).
func _write_pilot_controls(v: Vessel) -> void:
	var c: Dictionary = v.control
	var fwd := 1.0 if Input.is_action_pressed("thrust_fwd") else 0.0
	var back := 1.0 if Input.is_action_pressed("thrust_back") else 0.0
	var left := 1.0 if Input.is_action_pressed("strafe_left") else 0.0
	var right := 1.0 if Input.is_action_pressed("strafe_right") else 0.0
	var turn_l := 1.0 if Input.is_action_pressed("turn_left") else 0.0
	var turn_r := 1.0 if Input.is_action_pressed("turn_right") else 0.0
	c["thrust"] = Vector2(fwd - back, right - left)
	c["turn"] = turn_r - turn_l
	c["boost"] = Input.is_action_pressed("boost")
	c["brake"] = Input.is_action_pressed("brake")
	# Weapons: the primary fire button (LMB) fires binding group part_1; the 12 binding keys
	# (part_1..part_12) each fire their own group directly. Toggle weapons flip on press edges
	# inside the WeaponController.
	var fire_map: Dictionary = {}
	if Input.is_action_pressed("fire"):
		fire_map["part_1"] = true
	for i in C.BIND_SLOTS:
		var slot: String = Keys.SLOT_ACTIONS[i]
		if Input.is_action_pressed(slot):
			fire_map[slot] = true
	c["fire"] = fire_map

func _write_neutral_to(v: Vessel) -> void:
	if v == null or not is_instance_valid(v):
		return
	var c: Dictionary = v.control
	c["thrust"] = Vector2.ZERO
	c["turn"] = 0.0
	c["boost"] = false
	c["brake"] = false
	c["fire"] = {}

func _write_neutral() -> void:
	if _vessel_valid():
		_write_neutral_to(vessel)
