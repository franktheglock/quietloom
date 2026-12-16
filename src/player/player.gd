class_name Player
extends Node
## Player state machine. PILOT reads the flight actions each physics tick and writes the piloted
## vessel's `control` (it never moves the vessel directly). Screens drive the MENU and BUILDER
## states through the ScreenManager: B opens the builder on the current ship, Esc opens the pause
## menu. More modes (on foot, tactical map, ...) plug into the same state switch later.

enum State { PILOT, MENU, BUILDER }

const EV_SCREEN_OPENED := "screen_opened"
const EV_SCREEN_CLOSED := "screen_closed"

var vessel: Vessel = null
var state: int = State.PILOT

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_PAUSABLE
	Ev.on(EV_SCREEN_OPENED, _on_screen_opened)
	Ev.on(EV_SCREEN_CLOSED, _on_screen_closed)

func _exit_tree() -> void:
	Ev.off(EV_SCREEN_OPENED, _on_screen_opened)
	Ev.off(EV_SCREEN_CLOSED, _on_screen_closed)
	if vessel != null and is_instance_valid(vessel) and vessel.pilot == self:
		vessel.pilot = null

# --- state ----------------------------------------------------------------------------------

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

func _on_screen_opened(d: Dictionary) -> void:
	var nm := str(d.get("name", ""))
	if nm == "pause":
		if state != State.BUILDER:
			_set_state(State.MENU)
	elif nm == "builder":
		_set_state(State.BUILDER)

func _on_screen_closed(d: Dictionary) -> void:
	var nm := str(d.get("name", ""))
	var data_v: Variant = d.get("data", {})
	var data: Dictionary = data_v if data_v is Dictionary else {}
	if nm == "pause":
		if state == State.MENU:
			_set_state(State.PILOT)
	elif nm == "builder":
		if state == State.BUILDER:
			if bool(data.get("saved", false)):
				var dv: Variant = data.get("design", null)
				if dv is ShipDesign:
					rebuild_vessel(dv as ShipDesign)
			_set_state(State.PILOT)

# --- vessel management ----------------------------------------------------------------------

func _vessel_valid() -> bool:
	return vessel != null and is_instance_valid(vessel) and not vessel.is_queued_for_deletion()

## Switches the piloted vessel at any time (null clears it). Updates vessel.pilot and the camera.
func set_vessel(v: Vessel) -> void:
	if vessel != null and is_instance_valid(vessel):
		if vessel.pilot == self:
			vessel.pilot = null
		_write_neutral_to(vessel)
	if v != null and is_instance_valid(v) and not v.is_queued_for_deletion():
		vessel = v
		vessel.pilot = self
	else:
		vessel = null
	var cam := Game.camera as CameraRig
	if cam != null and is_instance_valid(cam):
		if vessel != null:
			cam.set_target(vessel, _vessel_radius(vessel))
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
	if is_instance_valid(old) and not old.is_queued_for_deletion():
		old.queue_free()
	return nv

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
	if not _vessel_valid():
		Ev.toast("No ship to edit.", "warn")
		return null
	var scr: Node = ui.open("builder", {"design": vessel.design.clone(), "live": true})
	if scr == null:
		Ev.toast("Ship builder could not be opened.", "warn")
	return scr

# --- input / simulation ---------------------------------------------------------------------

func _unhandled_input(event: InputEvent) -> void:
	if state != State.PILOT:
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

func _physics_process(_delta: float) -> void:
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
	else:
		_write_neutral()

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

func _write_neutral_to(v: Vessel) -> void:
	if v == null or not is_instance_valid(v):
		return
	var c: Dictionary = v.control
	c["thrust"] = Vector2.ZERO
	c["turn"] = 0.0
	c["boost"] = false
	c["brake"] = false

func _write_neutral() -> void:
	if _vessel_valid():
		_write_neutral_to(vessel)
