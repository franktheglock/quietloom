class_name TacticalMap
extends Control
## Paused tactical overview screen (registered as "tactical" in main.gd SCREENS, pause_world=true,
## opened with the "tactical" action T). Draws the local system from Game.world / Game.system /
## FleetDirector / FleetManager (star, planets, moons, asteroid fields, anomalies, stations,
## wrecks, vessels, pickups), shows the owned fleet roster + enemy fleets + selected unit status,
## and lets the player select owned units (click / Tab) and give orders (right-click context or
## keys: G guard, M mine, V salvage, R return, A auto, C take control) with order lines/targets.
##
## Public API (also used by tests): to_screen(), to_world(), screen_pos_of(), select_vessel(),
## cycle_selection(), right_click_world(), set_cursor_world(), order_move/attack/guard/mine/
## salvage/return/auto(), issue_order_action(), take_control_selected(), roster_entries().

signal closed(data: Dictionary)

const TEAM_COLORS: Dictionary = {
	C.TEAM_PLAYER: Color(1.0, 0.70, 0.28, 1.0),
	C.TEAM_MERIDIAN: Color(0.38, 0.76, 0.98, 1.0),
	C.TEAM_PIRATE: Color(0.98, 0.38, 0.32, 1.0),
	C.TEAM_VAEL: Color(0.72, 0.56, 0.98, 1.0),
	C.TEAM_KORRUN: Color(1.0, 0.62, 0.30, 1.0),
	C.TEAM_SWARM: Color(0.72, 0.90, 0.32, 1.0),
	C.TEAM_NEUTRAL: Color(0.68, 0.73, 0.77, 1.0),
}
const MAP_TOP := 84.0
const MAP_BOTTOM := 46.0
const MAP_MARGIN := 18.0
const GAP := 12.0
const ROW_H := 60.0
const ENEMY_SECTION_H := 138.0
const DETAILS_H := 132.0
const ROSTER_HEADER_H := 68.0
const MAX_PICK_PX := 20.0
const PLANET_COLORS: Dictionary = {
	"verdant": Color(0.36, 0.72, 0.46),
	"desert": Color(0.84, 0.62, 0.36),
	"ocean": Color(0.24, 0.52, 0.82),
	"frozen": Color(0.68, 0.86, 0.94),
	"barren": Color(0.56, 0.54, 0.52),
	"volcanic": Color(0.82, 0.36, 0.24),
	"toxic": Color(0.58, 0.78, 0.26),
	"jungle": Color(0.24, 0.64, 0.40),
	"gas": Color(0.72, 0.60, 0.86),
	"crystal": Color(0.48, 0.80, 0.86),
	"fungal": Color(0.60, 0.52, 0.72),
	"swamp": Color(0.44, 0.52, 0.28),
	"tundra": Color(0.62, 0.70, 0.74),
}

var pause_world: bool = true
var view_radius: float = 3500.0
var view_focus: Vector2 = Vector2.ZERO

var _args: Dictionary = {}
var _opened_frame: int = -1
var _has_focus: bool = false
var _selected: Vessel = null
var _hover_vessel: Vessel = null
var _hover_body: Dictionary = {}
var _hover_pickup: Dictionary = {}
var _mouse_pos: Vector2 = Vector2.ZERO
var _mouse_world: Vector2 = Vector2.ZERO
var _status: String = "Click an owned unit or press Tab, then right-click to give an order."
var _status_kind: String = "info"
var _time: float = 0.0
var _close_rect: Rect2 = Rect2()
var _roster_rects: Array[Dictionary] = []
var _sb_view: StyleBoxFlat = null
var _sb_panel: StyleBoxFlat = null
var _sb_row: StyleBoxFlat = null
var _sb_row_sel: StyleBoxFlat = null
var _sb_chip: StyleBoxFlat = null
var _sb_close: StyleBoxFlat = null
var _sb_tip: StyleBoxFlat = null

func setup(args: Dictionary) -> void:
	_args = args
	var rv: Variant = args.get("radius", null)
	if (rv is float or rv is int) and float(rv) > 0.0:
		view_radius = clampf(float(rv), 600.0, 60000.0)
	var fv: Variant = args.get("focus", null)
	if fv is Vector2:
		view_focus = fv as Vector2
		_has_focus = true
	var sel_v: Variant = args.get("selected", null)
	if is_instance_valid(sel_v) and sel_v is Vessel:
		_selected = sel_v as Vessel

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_ALL
	theme = UiTheme.make_theme()
	_opened_frame = Engine.get_process_frames()
	_sb_view = UiTheme.panel_style(Color(0.044, 0.033, 0.024, 0.96), Color(1.0, 0.70, 0.28, 0.30), 10, 1)
	_sb_panel = UiTheme.panel_style(Color(0.072, 0.055, 0.039, 0.94), Color(1.0, 0.70, 0.28, 0.34), 10, 1)
	_sb_row = UiTheme.panel_style(Color(0.070, 0.053, 0.038, 0.85), Color(1.0, 1.0, 1.0, 0.08), 6, 1)
	_sb_row_sel = UiTheme.panel_style(Color(0.065, 0.20, 0.20, 0.94), Color(1.0, 0.70, 0.28, 0.85), 6, 1)
	_sb_chip = UiTheme.panel_style(Color(0.083, 0.063, 0.045, 0.90), Color(1.0, 0.70, 0.28, 0.26), 7, 1)
	_sb_close = UiTheme.panel_style(Color(0.136, 0.103, 0.074, 0.94), Color(1.0, 0.70, 0.24, 0.55), 6, 1)
	_sb_tip = UiTheme.panel_style(Color(0.051, 0.039, 0.028, 0.97), Color(1.0, 0.70, 0.28, 0.45), 7, 1)
	var dt: Dictionary = FleetData.section("tactical")
	var rv: Variant = dt.get("view_radius", null)
	if not _args.has("radius") and (rv is float or rv is int) and float(rv) > 0.0:
		view_radius = clampf(float(rv), 600.0, 60000.0)
	resized.connect(queue_redraw)
	if not _has_focus:
		view_focus = _default_focus()
		_has_focus = true
	focus.call_deferred()

func focus() -> void:
	if is_inside_tree():
		grab_focus()

func _default_focus() -> Vector2:
	var pv: Vessel = _player_vessel()
	if pv != null:
		return Targeting.center(pv)
	var wv: Variant = Game.world
	if wv != null and is_instance_valid(wv):
		var spv: Variant = (wv as Object).get("spawn_point")
		if spv is Vector2:
			return spv as Vector2
	if Game.system is StarSystem:
		return (Game.system as StarSystem).star_pos
	return Vector2.ZERO

func _process(delta: float) -> void:
	if not visible:
		return
	_time += delta
	queue_redraw()

func _close() -> void:
	closed.emit({})

# =============================================================================================
# Context helpers
# =============================================================================================

func _get_fleet() -> FleetManager:
	return FleetManager.current()

func _get_director() -> FleetDirector:
	if Game.has_meta("fleet_director"):
		var mv: Variant = Game.get_meta("fleet_director")
		if is_instance_valid(mv) and mv is FleetDirector:
			return mv as FleetDirector
	var wv: Variant = Game.world
	if is_instance_valid(wv) and wv is Node:
		var n: Node = (wv as Node).get_node_or_null("FleetDirector")
		if is_instance_valid(n) and n is FleetDirector:
			return n as FleetDirector
	return null

func _player_vessel() -> Vessel:
	if Game.player == null or not is_instance_valid(Game.player):
		return null
	var pv: Variant = Game.player.get("vessel")
	if is_instance_valid(pv) and pv is Vessel and not (pv as Vessel).is_queued_for_deletion() and (pv as Vessel).design != null:
		return pv as Vessel
	return null

func _row_vessel(row: Dictionary) -> Vessel:
	var vv: Variant = row.get("vessel", null)
	if is_instance_valid(vv) and vv is Vessel and not (vv as Vessel).is_queued_for_deletion():
		return vv as Vessel
	return null

func _owned_units() -> Array[Vessel]:
	var fleet := _get_fleet()
	if fleet == null:
		return []
	var out: Array[Vessel] = []
	var pv := _player_vessel()
	# Active player vessel first, then the rest of the roster in registration order.
	if pv != null and fleet.is_owned(pv):
		out.append(pv)
	for v in fleet.owned_list():
		if v != pv:
			out.append(v)
	return out

func _is_owned(v: Vessel) -> bool:
	var fleet := _get_fleet()
	return fleet != null and fleet.is_owned(v)

func _active_owned(v: Vessel) -> bool:
	return v != null and _player_vessel() == v

func _map_size() -> Vector2:
	var s: Vector2 = size
	if s.x < 10.0 or s.y < 10.0:
		s = Vector2(1600.0, 900.0)
	return s

func _panel_width() -> float:
	var dt: Dictionary = FleetData.section("tactical")
	var pw: Variant = dt.get("panel_width", null)
	if pw is float or pw is int:
		return clampf(float(pw), 260.0, 560.0)
	return 384.0

func _map_rect() -> Rect2:
	var sz := _map_size()
	var pw := _panel_width()
	var w: float = maxf(240.0, sz.x - pw - MAP_MARGIN * 3.0 - GAP)
	var h: float = maxf(180.0, sz.y - MAP_TOP - MAP_BOTTOM)
	return Rect2(MAP_MARGIN, MAP_TOP, w, h)

func _panel_rect() -> Rect2:
	var sz := _map_size()
	var mr := _map_rect()
	var pw := _panel_width()
	return Rect2(mr.end.x + GAP, MAP_TOP, pw, maxf(180.0, sz.y - MAP_TOP - MAP_BOTTOM))

func _fit_scale() -> float:
	var mr := _map_rect()
	return minf(mr.size.x, mr.size.y) / (2.0 * maxf(view_radius, 100.0) * 1.12)

func to_screen(world_pos: Vector2) -> Vector2:
	var mr := _map_rect()
	return mr.get_center() + (world_pos - view_focus) * _fit_scale()

func to_world(screen_pos: Vector2) -> Vector2:
	var mr := _map_rect()
	return view_focus + (screen_pos - mr.get_center()) / _fit_scale()

func screen_pos_of(vessel: Vessel) -> Vector2:
	if vessel == null or not is_instance_valid(vessel):
		return Vector2.ZERO
	return to_screen(Targeting.center(vessel))

func _status_msg(text: String, kind: String = "info") -> void:
	_status = text
	_status_kind = kind

# =============================================================================================
# Input
# =============================================================================================

func _input(event: InputEvent) -> void:
	if Engine.get_process_frames() <= _opened_frame:
		return
	if event is InputEventKey:
		var k := event as InputEventKey
		if not k.pressed or k.echo:
			return
		var kc: int = k.keycode if k.keycode != 0 else k.physical_keycode
		var pc: int = k.physical_keycode if k.physical_keycode != 0 else kc
		if kc == KEY_ESCAPE or pc == KEY_ESCAPE or k.is_action_pressed("tactical"):
			accept_event()
			_close()
			return
		if kc == KEY_TAB or pc == KEY_TAB:
			accept_event()
			cycle_selection(-1 if k.shift_pressed else 1)
			return
		if kc == KEY_B or pc == KEY_B:
			accept_event()
			set_waypoint_at_cursor()
			return
		var okeys: Dictionary = DroneOrders.order_keys()
		for action_v: Variant in okeys.keys():
			var action := str(action_v)
			var label := str(okeys[action_v])
			if _key_matches(k, kc, pc, label):
				accept_event()
				issue_order_action(action)
				return
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		_mouse_pos = mb.position
		_mouse_world = to_world(mb.position)
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			if mb.pressed:
				view_radius = clampf(view_radius * 0.86, 600.0, 60000.0)
				accept_event()
				queue_redraw()
			return
		if mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			if mb.pressed:
				view_radius = clampf(view_radius / 0.86, 600.0, 60000.0)
				accept_event()
				queue_redraw()
			return
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				if _close_rect.size.x > 0.0 and _close_rect.has_point(mb.position):
					accept_event()
					_close()
					return
				if _panel_rect().has_point(mb.position):
					for rr_v: Variant in _roster_rects:
						var rr: Dictionary = rr_v as Dictionary
						var rect_v: Variant = rr.get("rect", null)
						if rect_v is Rect2 and (rect_v as Rect2).has_point(mb.position):
							var rv: Variant = rr.get("vessel", null)
							if is_instance_valid(rv) and rv is Vessel:
								select_vessel(rv as Vessel)
							break
					accept_event()
					return
				if _map_rect().has_point(mb.position):
					accept_event()
					var hit := _vessel_at_screen(mb.position)
					if hit != null:
						if _is_owned(hit):
							select_vessel(hit)
						else:
							_hover_vessel = hit
							_status_msg("%s — %s. Select an owned unit and right-click to attack." % [_vessel_label(hit), _team_label(hit.team)], "warn")
					else:
						_status_msg("No owned unit at that position.", "info")
			return
		if mb.button_index == MOUSE_BUTTON_RIGHT:
			if mb.pressed:
				if _map_rect().has_point(mb.position):
					accept_event()
					right_click_world(_mouse_world)
			return
	elif event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		_mouse_pos = mm.position
		_mouse_world = to_world(mm.position)
		_update_hover()

func _key_matches(k: InputEventKey, kc: int, pc: int, label: String) -> bool:
	if label == "":
		return false
	var want: int = 0
	if label.length() == 1:
		want = OS.find_keycode_from_string(label)
	elif label == "Tab":
		want = KEY_TAB
	elif label == "Space":
		want = KEY_SPACE
	if want != 0 and (kc == want or pc == want):
		return true
	return false

func _update_hover() -> void:
	if not _map_rect().has_point(_mouse_pos):
		_hover_vessel = null
		_hover_body = {}
		_hover_pickup = {}
		return
	_hover_vessel = _vessel_at_screen(_mouse_pos)
	_hover_body = _body_at_screen(_mouse_pos)
	_hover_pickup = _pickup_at_screen(_mouse_pos)

## Moves the virtual cursor to a world point (tests / scenarios / keyboard aiming).
func set_cursor_world(world_pos: Vector2) -> void:
	_mouse_world = world_pos
	_mouse_pos = to_screen(world_pos)
	_update_hover()

# =============================================================================================
# Selection / orders API
# =============================================================================================

func selected_vessel() -> Vessel:
	if _selected != null and (not is_instance_valid(_selected) or _selected.is_queued_for_deletion() or _selected.design == null):
		_selected = null
	if _selected == null:
		return null
	if not _is_owned(_selected):
		_selected = null
		return null
	return _selected

func select_vessel(vessel: Vessel) -> bool:
	if vessel == null or not is_instance_valid(vessel) or not _is_owned(vessel):
		return false
	_selected = vessel
	var fleet := _get_fleet()
	if fleet != null:
		fleet.select(vessel)
	_status_msg("%s selected — RMB orders · G guard · M mine · V salvage · R return · A auto · C take control" % _short_name(_vessel_label(vessel)), "info")
	queue_redraw()
	return true

func cycle_selection(step: int = 1) -> Vessel:
	var list := _owned_units()
	if list.is_empty():
		_selected = null
		_status_msg("No owned ships or drones in the fleet.", "warn")
		queue_redraw()
		return null
	var cur := selected_vessel()
	var idx := -1
	if cur != null:
		idx = list.find(cur)
	var dir := 1 if step >= 0 else -1
	var nxt: Vessel = list[(idx + dir + list.size()) % list.size()]
	select_vessel(nxt)
	return nxt

func _issue_to_selected(order: Dictionary) -> bool:
	var sel := selected_vessel()
	if sel == null:
		_status_msg("Select an owned unit first (click it or press Tab).", "warn")
		queue_redraw()
		return false
	if _active_owned(sel):
		_status_msg("You are piloting %s — press C to switch to another unit and order that one." % _vessel_label(sel), "warn")
		queue_redraw()
		return false
	var fleet := _get_fleet()
	if fleet == null:
		_status_msg("No fleet command link.", "warn")
		queue_redraw()
		return false
	var ok := fleet.issue_order(sel, order)
	if ok:
		var stored := fleet.order_of(sel)
		_status_msg("%s: %s" % [_vessel_label(sel), _order_text_for(stored)], "good")
	else:
		_status_msg("Order rejected for %s." % _vessel_label(sel), "warn")
	queue_redraw()
	return ok

func order_move(world_pos: Vector2) -> bool:
	return _issue_to_selected({"type": DroneOrders.MOVE, "target": world_pos})

func order_attack(target: Vessel) -> bool:
	if target == null or not is_instance_valid(target):
		return false
	return _issue_to_selected({"type": DroneOrders.ATTACK, "target": target})

func order_guard(target: Variant) -> bool:
	return _issue_to_selected({"type": DroneOrders.GUARD, "target": target})

func order_mine(target: Variant) -> bool:
	return _issue_to_selected({"type": DroneOrders.MINE, "target": target})

func order_salvage(target: Variant) -> bool:
	return _issue_to_selected({"type": DroneOrders.SALVAGE, "target": target})

func order_return() -> bool:
	return _issue_to_selected({"type": DroneOrders.RETURN})

func order_auto() -> bool:
	return _issue_to_selected({"type": DroneOrders.AUTO})

## Context order from the cursor world point: hostile vessel -> attack, owned vessel -> guard,
## derelict -> salvage, pickup -> salvage, planet/field/rock -> mine, empty space -> move.
## Sets the shared navigation waypoint at the cursor's world position (G on the tactical map).
## With a Pilot crew member aboard your ship, closing the map engages autopilot to fly there.
func set_waypoint_at_cursor() -> void:
	# Sample the live cursor position too, in case the player opened the map and pressed G
	# without moving the mouse first.
	var mp := get_local_mouse_position()
	if _map_rect().has_point(mp):
		_mouse_world = to_world(mp)
	set_custom_waypoint(_mouse_world)

func set_custom_waypoint(world_pos: Vector2) -> void:
	if not Game.has_meta("waypoints"):
		_status_msg("Navigation waypoints are unavailable.", "warn")
		queue_redraw()
		return
	var wv: Variant = Game.get_meta("waypoints")
	if wv is WaypointSystem and is_instance_valid(wv):
		(wv as WaypointSystem).set_custom(world_pos, "Waypoint")
		_status_msg("Waypoint set. A Pilot crew member will fly the ship there.", "good")
	queue_redraw()

func right_click_world(world_pos: Vector2) -> bool:
	set_cursor_world(world_pos)
	var sp := to_screen(world_pos)
	var v := _vessel_at_screen(sp)
	if v == null:
		v = _vessel_near_world(world_pos)
	if v != null:
		if v == selected_vessel():
			_status_msg("Cannot order a vessel onto itself.", "warn")
			return false
		if _is_owned(v) or (v.team == C.TEAM_PLAYER and not C.hostile(C.TEAM_PLAYER, v.team)):
			return order_guard(v)
		if C.hostile(C.TEAM_PLAYER, v.team) and not v.is_derelict:
			return order_attack(v)
		if v.is_derelict:
			return order_salvage(v)
		return order_move(Targeting.center(v))
	var pk := _pickup_at_screen(sp)
	if pk.is_empty():
		pk = _pickup_near_world(world_pos)
	if not pk.is_empty():
		return order_salvage(pk)
	var body := _body_at_screen(sp)
	if body.is_empty():
		body = _body_near_world(world_pos)
	if not body.is_empty():
		var node_v: Variant = body.get("node", null)
		if node_v != null:
			return order_mine(node_v)
	return order_move(world_pos)

func issue_order_action(action: String) -> bool:
	match action:
		"take_control":
			return take_control_selected()
		"auto":
			return order_auto()
		"return":
			return order_return()
	var sel := selected_vessel()
	if sel == null:
		_status_msg("Select an owned unit first (click it or press Tab).", "warn")
		queue_redraw()
		return false
	if action == "guard":
		var hv := _hover_vessel
		if hv != null and is_instance_valid(hv) and not C.hostile(C.TEAM_PLAYER, hv.team):
			return order_guard(hv)
		return order_guard(to_world(_mouse_pos))
	if action == "mine":
		var body := _hover_body
		if not body.is_empty():
			var node_v: Variant = body.get("node", null)
			if node_v != null:
				return order_mine(node_v)
		return order_mine(to_world(_mouse_pos))
	if action == "salvage":
		if not _hover_pickup.is_empty():
			return order_salvage(_hover_pickup)
		var hv2 := _hover_vessel
		if hv2 != null and is_instance_valid(hv2) and (hv2.is_derelict or not C.hostile(C.TEAM_PLAYER, hv2.team)):
			return order_salvage(hv2)
		return order_salvage(to_world(_mouse_pos))
	return false

func take_control_selected() -> bool:
	var sel := selected_vessel()
	if sel == null:
		_status_msg("Select an owned unit to take control of.", "warn")
		queue_redraw()
		return false
	if _active_owned(sel):
		_status_msg("You are already piloting %s." % _vessel_label(sel), "warn")
		queue_redraw()
		return false
	var fleet := _get_fleet()
	if fleet == null:
		return false
	var ok := fleet.take_control(sel)
	if ok:
		_status_msg("Piloting %s." % _vessel_label(sel), "good")
		_close()
	else:
		_status_msg("Cannot take control of %s right now." % _vessel_label(sel), "warn")
		queue_redraw()
	return ok

# =============================================================================================
# Picking helpers
# =============================================================================================

func _vessel_at_screen(sp: Vector2) -> Vessel:
	if not is_inside_tree():
		return null
	var mr := _map_rect()
	var best: Vessel = null
	var best_d := MAX_PICK_PX
	for n_v: Node in get_tree().get_nodes_in_group("vessels"):
		if not (n_v is Vessel):
			continue
		var v: Vessel = n_v as Vessel
		if v.is_queued_for_deletion() or v.design == null or not v.is_inside_tree():
			continue
		var pos := to_screen(Targeting.center(v))
		if not mr.has_point(pos):
			continue
		var r_v := clampf(Targeting.radius(v) * _fit_scale(), 4.0, 26.0)
		var d: float = pos.distance_to(sp)
		var reach: float = maxf(MAX_PICK_PX, r_v + 6.0)
		if d <= reach and d < best_d:
			best_d = d
			best = v
		elif d <= reach and best != null and is_equal_approx(d, best_d) and _is_owned(v) and not _is_owned(best):
			best = v
	return best

func _vessel_near_world(wp: Vector2) -> Vessel:
	if not is_inside_tree():
		return null
	var best: Vessel = null
	var best_d := 1.0
	for n_v: Node in get_tree().get_nodes_in_group("vessels"):
		if not (n_v is Vessel):
			continue
		var v: Vessel = n_v as Vessel
		if v.is_queued_for_deletion() or v.design == null or not v.is_inside_tree():
			continue
		if not _map_rect().has_point(to_screen(Targeting.center(v))):
			continue
		var center := Targeting.center(v)
		var rad: float = maxf(Targeting.radius(v) * 1.05, 90.0)
		var d: float = center.distance_to(wp)
		if d <= rad and d / rad < best_d:
			best_d = d / rad
			best = v
	return best

func _pickup_at_screen(sp: Vector2) -> Dictionary:
	var salv := _salvage_node()
	if salv == null:
		return {}
	var arr_v: Variant = salv.get("pickups")
	if not (arr_v is Array):
		return {}
	var best: Dictionary = {}
	var best_d := 16.0
	for pk_v: Variant in (arr_v as Array):
		if not (pk_v is Dictionary):
			continue
		var pk: Dictionary = pk_v as Dictionary
		var pv: Variant = pk.get("pos", null)
		if not (pv is Vector2):
			continue
		var pos := to_screen(pv as Vector2)
		if not _map_rect().has_point(pos):
			continue
		var d: float = pos.distance_to(sp)
		if d <= best_d:
			best_d = d
			best = pk
	return best

func _pickup_near_world(wp: Vector2) -> Dictionary:
	var salv := _salvage_node()
	if salv == null:
		return {}
	var arr_v: Variant = salv.get("pickups")
	if not (arr_v is Array):
		return {}
	for pk_v: Variant in (arr_v as Array):
		if not (pk_v is Dictionary):
			continue
		var pk: Dictionary = pk_v as Dictionary
		var pv: Variant = pk.get("pos", null)
		if pv is Vector2 and (pv as Vector2).distance_to(wp) <= 120.0:
			return pk
	return {}

func _salvage_node() -> Node:
	var cv: Variant = Game.combat
	if cv != null and is_instance_valid(cv) and cv is Object:
		var sv: Variant = (cv as Object).get("salvage")
		if is_instance_valid(sv) and sv is Node:
			return sv as Node
	return null

func _body_draw_r(item: Dictionary, scale: float) -> float:
	var kind: String = str(item.get("kind", "planet"))
	var wr: float = float(item.get("world_r", 100.0))
	match kind:
		"star":
			return 34.0
		"planet":
			return clampf(wr * scale, 10.0, 78.0)
		"moon":
			return clampf(wr * scale, 5.0, 26.0)
		"field":
			return clampf(wr * scale, 14.0, 88.0)
		"anomaly":
			return 12.0
		"asteroid":
			return clampf(wr * scale, 4.0, 14.0)
	return 10.0

func _clamp_to_rect(p: Vector2, r: Rect2, margin: float) -> Vector2:
	return Vector2(clampf(p.x, r.position.x + margin, r.end.x - margin), clampf(p.y, r.position.y + margin, r.end.y - margin))

func _body_at_screen(sp: Vector2) -> Dictionary:
	var mr := _map_rect()
	var scale := _fit_scale()
	var layout := _bodies_layout()
	var inner := mr.grow(-10.0)
	for item_v: Variant in layout:
		var item: Dictionary = item_v as Dictionary
		var wp: Vector2 = item.get("pos", Vector2.ZERO)
		var scr := to_screen(wp)
		if not inner.has_point(scr):
			scr = _clamp_to_rect(scr, mr, 18.0)
		var r := _body_draw_r(item, scale)
		if sp.distance_to(scr) <= maxf(r + 8.0, 14.0):
			return item
	return {}

func _body_near_world(wp: Vector2) -> Dictionary:
	var layout := _bodies_layout()
	for item_v: Variant in layout:
		var item: Dictionary = item_v as Dictionary
		var kind: String = str(item.get("kind", ""))
		if kind == "star" or kind == "anomaly":
			continue
		var pos: Vector2 = item.get("pos", Vector2.ZERO)
		var wr: float = float(item.get("world_r", 100.0))
		if kind == "planet" or kind == "moon" or kind == "field" or kind == "asteroid":
			if pos.distance_to(wp) <= maxf(wr, 200.0):
				return item
	return {}

# =============================================================================================
# World layout data for drawing / picking
# =============================================================================================

func _biome_color(biome_id: String) -> Color:
	if PLANET_COLORS.has(biome_id):
		return PLANET_COLORS[biome_id] as Color
	var h := absi(biome_id.hash()) % 7
	match h:
		0:
			return Color(0.42, 0.72, 0.50)
		1:
			return Color(0.82, 0.62, 0.40)
		2:
			return Color(0.32, 0.56, 0.82)
		3:
			return Color(0.70, 0.84, 0.92)
		4:
			return Color(0.60, 0.56, 0.52)
		5:
			return Color(0.78, 0.42, 0.32)
	return Color(0.56, 0.76, 0.40)

func _bodies_layout() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var world: Variant = Game.world
	var sys_v: Variant = Game.system
	if sys_v == null and world is StarSystem:
		sys_v = world
	if sys_v is StarSystem and is_instance_valid(sys_v):
		var sys: StarSystem = sys_v as StarSystem
		out.append({"kind": "star", "name": "Star", "pos": sys.star_pos, "world_r": 2400.0, "color": Color(1.0, 0.86, 0.52), "node": sys.star})
		for entry_v: Variant in sys.body_entries:
			if not (entry_v is Dictionary):
				continue
			var entry: Dictionary = entry_v as Dictionary
			var pos_v: Variant = entry.get("center", null)
			var pos := Vector2.ZERO
			if pos_v is Vector2:
				pos = pos_v as Vector2
			else:
				var n_v: Variant = entry.get("node", null)
				if is_instance_valid(n_v) and n_v is Node2D:
					pos = (n_v as Node2D).global_position
			var biome := str(entry.get("biome", "barren"))
			var kind := str(entry.get("kind", "planet"))
			out.append({
				"kind": kind,
				"name": str(entry.get("name", kind.capitalize())),
				"pos": pos,
				"world_r": float(entry.get("radius", 4000.0)),
				"color": _biome_color(biome),
				"node": entry.get("node", null),
			})
		var fields_v: Variant = sys.get("fields")
		if fields_v is Array:
			for f_v: Variant in (fields_v as Array):
				if is_instance_valid(f_v) and f_v is Node2D:
					var ctr_v: Variant = f_v.get("center")
					var ctr: Vector2 = ctr_v if ctr_v is Vector2 else (f_v as Node2D).global_position
					out.append({"kind": "field", "name": "Asteroid Field", "pos": ctr, "world_r": float(f_v.get("field_radius")), "color": Color(0.60, 0.68, 0.78), "node": f_v})
		var anoms_v: Variant = sys.get("anomaly_nodes")
		if anoms_v is Array:
			for a_v: Variant in (anoms_v as Array):
				if is_instance_valid(a_v) and a_v is Node2D:
					out.append({"kind": "anomaly", "name": "Anomaly", "pos": (a_v as Node2D).global_position, "world_r": 300.0, "color": Color(0.72, 0.52, 0.96), "node": a_v})
	elif is_inside_tree():
		for n_v: Node in get_tree().get_nodes_in_group("asteroids"):
			if is_instance_valid(n_v) and n_v is Node2D and not n_v.is_queued_for_deletion():
				var rv: Variant = n_v.get("radius")
				var ar: float = float(rv) if (rv is float or rv is int) else 80.0
				out.append({"kind": "asteroid", "name": "Asteroid", "pos": (n_v as Node2D).global_position, "world_r": ar, "color": Color(0.48, 0.52, 0.58), "node": n_v})
	return out

# =============================================================================================
# Drawing
# =============================================================================================

func _draw() -> void:
	var sz := _map_size()
	var font := UiTheme.font()
	# Deep navy background with a soft top band.
	draw_rect(Rect2(Vector2.ZERO, sz), Color(0.026, 0.020, 0.014, 1.0))
	draw_rect(Rect2(0.0, 0.0, sz.x, sz.y * 0.28), Color(0.055, 0.042, 0.030, 0.55))
	_draw_header(sz, font)
	var mr := _map_rect()
	draw_style_box(_sb_view, mr)
	# Clip grid and content to the map rect by only drawing points inside it.
	_draw_map_background(mr)
	var layout := _bodies_layout()
	_draw_bodies(layout, mr)
	_draw_pickups(mr)
	_draw_vessels(mr)
	_draw_orders(mr)
	_draw_status_chip(mr, font)
	if _hover_vessel != null and is_instance_valid(_hover_vessel) and mr.has_point(_mouse_pos):
		_draw_vessel_tooltip(sz, font, _hover_vessel)
	elif not _hover_pickup.is_empty() and mr.has_point(_mouse_pos):
		_draw_pickup_tooltip(sz, font, _hover_pickup)
	_draw_side_panel(sz, font)
	_draw_footer(sz, font)

func _draw_header(sz: Vector2, font: Font) -> void:
	draw_string(UiTheme.display_font(), Vector2(28.0, 50.0), "TACTICAL MAP", HORIZONTAL_ALIGNMENT_LEFT, -1, 48, Color(1.0, 0.83, 0.58, 1.0))
	var sub := _context_subtitle()
	var tw := UiTheme.display_font().get_string_size("TACTICAL MAP", HORIZONTAL_ALIGNMENT_LEFT, -1, 48).x
	draw_string(font, Vector2(28.0 + tw + 18.0, 46.0), sub, HORIZONTAL_ALIGNMENT_LEFT, -1, 16, UiTheme.TEXT_DIM)
	# Close button + pause chip at the top-right.
	var close_w := 132.0
	var close_h := 34.0
	_close_rect = Rect2(sz.x - 28.0 - close_w, 18.0, close_w, close_h)
	draw_style_box(_sb_close, _close_rect)
	var ctext := "CLOSE [%s]" % Keys.label("tactical")
	var cw := font.get_string_size(ctext, HORIZONTAL_ALIGNMENT_LEFT, -1, 14).x
	draw_string(font, Vector2(_close_rect.position.x + (close_w - cw) * 0.5, _close_rect.position.y + 23.0), ctext, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, UiTheme.AMBER)
	var pause_text := "PAUSED — SIMULATION FROZEN"
	var pw := font.get_string_size(pause_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 14).x + 34.0
	var pr := Rect2(_close_rect.position.x - 14.0 - pw, 18.0, pw, close_h)
	draw_style_box(_sb_chip, pr)
	draw_circle(Vector2(pr.position.x + 16.0, pr.position.y + 17.0), 4.0, UiTheme.AMBER)
	draw_string(font, Vector2(pr.position.x + 26.0, pr.position.y + 23.0), pause_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, UiTheme.AMBER)

func _context_subtitle() -> String:
	var sys_v: Variant = Game.system
	if sys_v == null and Game.world is StarSystem:
		sys_v = Game.world
	if sys_v is StarSystem and is_instance_valid(sys_v):
		var sys: StarSystem = sys_v as StarSystem
		var nm := str(sys.call("display_name")) if sys.has_method("display_name") else "Star System"
		return nm
	return "Arena Sandbox"

func _draw_map_background(mr: Rect2) -> void:
	# Soft inner glow at the centre.
	draw_circle(mr.get_center(), minf(mr.size.x, mr.size.y) * 0.45, Color(0.10, 0.26, 0.34, 0.10))
	draw_circle(mr.get_center(), minf(mr.size.x, mr.size.y) * 0.24, Color(0.16, 0.36, 0.42, 0.06))
	# Grid lines (screen-space 56 px) clipped to the map rect.
	var step := 56.0
	var x := mr.position.x + fmod(mr.size.x * 0.5, step)
	while x < mr.end.x:
		draw_line(Vector2(x, mr.position.y + 2.0), Vector2(x, mr.end.y - 2.0), Color(0.30, 0.48, 0.76, 0.06), 1.0)
		x += step
	var y := mr.position.y + fmod(mr.size.y * 0.5, step)
	while y < mr.end.y:
		draw_line(Vector2(mr.position.x + 2.0, y), Vector2(mr.end.x - 2.0, y), Color(0.30, 0.48, 0.76, 0.06), 1.0)
		y += step
	# Range rings around the focus.
	var center := mr.get_center()
	var scale := _fit_scale()
	for km in [1000.0, 2000.0, 3000.0]:
		var rr: float = km * scale
		if rr <= 0.0:
			continue
		var seg := 48
		for i in seg:
			if i % 2 == 1:
				continue
			var a0: float = TAU * float(i) / float(seg)
			var a1: float = TAU * float(i + 1) / float(seg)
			draw_arc(center, rr, a0, a1, 4, Color(1.0, 0.70, 0.28, 0.12), 1.0, true)
	# Cardinal marks.
	draw_line(center + Vector2(-14.0, 0.0), center + Vector2(14.0, 0.0), Color(1.0, 0.70, 0.28, 0.18), 1.0, true)
	draw_line(center + Vector2(0.0, -14.0), center + Vector2(0.0, 14.0), Color(1.0, 0.70, 0.28, 0.18), 1.0, true)
	draw_arc(center, 6.0, 0.0, TAU, 20, Color(1.0, 0.70, 0.28, 0.35), 1.2, true)

func _edge_rect(mr: Rect2) -> Rect2:
	return Rect2(mr.position.x + 26.0, mr.position.y + 22.0, mr.size.x - 52.0, maxf(40.0, mr.size.y - 72.0))

func _draw_bodies(layout: Array[Dictionary], mr: Rect2) -> void:
	var scale := _fit_scale()
	var font := UiTheme.font()
	var inner := mr.grow(-12.0)
	var edge_rect := _edge_rect(mr)
	var label_rects: Array = []
	for item_v: Variant in layout:
		var item: Dictionary = item_v as Dictionary
		var kind: String = str(item.get("kind", "planet"))
		var wp: Vector2 = item.get("pos", Vector2.ZERO)
		var scr := to_screen(wp)
		var r := _body_draw_r(item, scale)
		var col: Color = item.get("color", Color(0.6, 0.7, 0.8)) as Color
		var nm: String = str(item.get("name", ""))
		var on := inner.has_point(scr)
		if not on:
			# Off-screen arena rocks are not repeated as edge markers; system landmarks are.
			if kind == "asteroid":
				continue
			var mp := _clamp_to_rect(scr, edge_rect, 0.0)
			draw_circle(mp, 4.2, Color(col.r, col.g, col.b, 0.85))
			draw_arc(mp, 7.0, 0.0, TAU, 14, Color(col.r, col.g, col.b, 0.30), 1.2, true)
			var enm := _short_name(nm)
			if enm != "":
				var tw := font.get_string_size(enm, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x
				var lp := Vector2(mp.x + 11.0, mp.y - 3.0)
				if lp.x + tw > edge_rect.end.x:
					lp.x = mp.x - tw - 11.0
				lp.x = clampf(lp.x, edge_rect.position.x, maxf(edge_rect.position.x, edge_rect.end.x - tw))
				lp.y = clampf(lp.y, edge_rect.position.y + 12.0, edge_rect.end.y)
				var lrect := Rect2(lp.x - 2.0, lp.y - 12.0, tw + 4.0, 15.0)
				var overlap := false
				for lr_v: Variant in label_rects:
					if (lr_v as Rect2).intersects(lrect):
						overlap = true
						break
				if not overlap:
					label_rects.append(lrect)
					draw_string(font, lp, enm, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(col.r, col.g, col.b, 0.86))
			continue
		match kind:
			"star":
				draw_circle(scr, r * 3.1, Color(col.r, col.g, col.b, 0.045))
				draw_circle(scr, r * 1.7, Color(col.r, col.g, col.b, 0.10))
				draw_circle(scr, r, Color(col.r, col.g, col.b, 0.92))
				draw_circle(scr, r * 0.55, Color(1.0, 0.98, 0.88, 0.65))
				draw_arc(scr, r + 5.0, 0.0, TAU, 30, Color(col.r, col.g, col.b, 0.35), 1.0, true)
				if nm != "":
					draw_string(font, scr + Vector2(r + 9.0, 4.0), nm.to_upper(), HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(col.r, col.g, col.b, 0.88))
			"planet", "moon":
				draw_circle(scr, r, Color(col.r * 0.72, col.g * 0.72, col.b * 0.72, 0.88))
				draw_circle(scr + Vector2(-r * 0.22, -r * 0.22), r * 0.62, Color(col.r, col.g, col.b, 0.55))
				draw_arc(scr, r + 1.5, 0.0, TAU, 26, Color(col.r, col.g, col.b, 0.80), 1.3, true)
				if kind == "planet":
					# Oblique orbit hint ring.
					draw_arc(scr, r + 5.0, 0.35, 2.65, 18, Color(col.r, col.g, col.b, 0.20), 1.0, true)
				if nm != "":
					draw_string(font, scr + Vector2(r + 8.0, 4.0), nm, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(0.86, 0.93, 0.96, 0.94 if kind == "planet" else 0.78))
			"field":
				draw_circle(scr, r, Color(0.42, 0.50, 0.60, 0.12))
				var segs := 24
				for i in segs:
					if i % 2 == 1:
						continue
					var a0: float = TAU * float(i) / float(segs)
					var a1: float = TAU * float(i + 1) / float(segs)
					draw_arc(scr, r, a0, a1, 6, Color(0.62, 0.72, 0.86, 0.62), 1.3, true)
				# A few rock dots inside.
				for k in 7:
					var ang: float = float(k) * 2.399 + 0.4
					var rr: float = r * (0.22 + 0.12 * float(k % 3))
					draw_circle(scr + Vector2(cos(ang), sin(ang)) * rr, 1.5, Color(0.72, 0.78, 0.86, 0.55))
				draw_string(font, scr + Vector2(-r * 0.5, r + 17.0), "ASTEROID FIELD", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.66, 0.76, 0.88, 0.78))
			"anomaly":
				var pulse := 0.65 + 0.35 * sin(_time * 3.0)
				draw_circle(scr, r * 1.8, Color(col.r, col.g, col.b, 0.10 * pulse))
				var pts := PackedVector2Array([scr + Vector2(0.0, -r), scr + Vector2(r, 0.0), scr + Vector2(0.0, r), scr + Vector2(-r, 0.0)])
				draw_colored_polygon(pts, Color(col.r, col.g, col.b, 0.55 + 0.25 * pulse))
				draw_polyline(PackedVector2Array([pts[0], pts[1], pts[2], pts[3], pts[0]]), Color(col.r, col.g, col.b, 0.95), 1.4, true)
				draw_string(font, scr + Vector2(r + 8.0, 4.0), nm, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(col.r, col.g, col.b, 0.90))
			"asteroid":
				draw_circle(scr, r, Color(0.42, 0.45, 0.50, 0.82))
				draw_arc(scr, r, 0.0, TAU, 12, Color(0.62, 0.66, 0.72, 0.55), 1.0, true)

func _team_color(team: int) -> Color:
	return TEAM_COLORS.get(team, TEAM_COLORS[C.TEAM_NEUTRAL]) as Color

func _team_label(team: int) -> String:
	match team:
		C.TEAM_PLAYER:
			return "Player"
		C.TEAM_PIRATE:
			return "Pirate"
		C.TEAM_MERIDIAN:
			return "Meridian"
		C.TEAM_VAEL:
			return "Vael"
		C.TEAM_KORRUN:
			return "Korrun"
		C.TEAM_SWARM:
			return "Swarm"
		_:
			return "Neutral"

func _vessel_label(v: Vessel) -> String:
	if v == null or not is_instance_valid(v) or v.design == null:
		return "Unknown"
	if str(v.design.name) != "":
		return str(v.design.name)
	return str(v.name)

## Order label for the UI: point orders show map-relative coordinates (relative to the map
## focus) instead of huge absolute system coordinates; other orders use DroneOrders.describe().
func _order_text_for(order: Dictionary) -> String:
	var t: String = DroneOrders.type_of(order)
	if t == "":
		return "NO ORDER"
	if t == DroneOrders.MOVE or t == DroneOrders.GUARD or t == DroneOrders.MINE or t == DroneOrders.SALVAGE:
		var tv: Variant = order.get("target", null)
		if tv is Vector2:
			var rel: Vector2 = (tv as Vector2) - view_focus
			return "%s  %+d, %+d" % [DroneOrders.label_of(t), roundi(rel.x), roundi(rel.y)]
	return DroneOrders.describe(order)

func _draw_pickups(mr: Rect2) -> void:
	var salv := _salvage_node()
	if salv == null:
		return
	var arr_v: Variant = salv.get("pickups")
	if not (arr_v is Array):
		return
	for pk_v: Variant in (arr_v as Array):
		if not (pk_v is Dictionary):
			continue
		var pk: Dictionary = pk_v as Dictionary
		var pv: Variant = pk.get("pos", null)
		if not (pv is Vector2):
			continue
		var scr := to_screen(pv as Vector2)
		if not mr.grow(-8.0).has_point(scr):
			continue
		var dl := 4.5 + (1.2 if pk == _hover_pickup else 0.0)
		var pts := PackedVector2Array([scr + Vector2(0.0, -dl), scr + Vector2(dl, 0.0), scr + Vector2(0.0, dl), scr + Vector2(-dl, 0.0)])
		draw_colored_polygon(pts, Color(1.0, 0.78, 0.34, 0.85))
		draw_polyline(PackedVector2Array([pts[0], pts[1], pts[2], pts[3], pts[0]]), Color(1.0, 0.94, 0.70, 0.95), 1.0, true)

func _draw_vessels(mr: Rect2) -> void:
	if not is_inside_tree():
		return
	var font := UiTheme.font()
	var scale := _fit_scale()
	var inmap := mr.grow(-4.0)
	var edge_rect := _edge_rect(mr)
	var hovered: Vessel = _hover_vessel
	var sel := selected_vessel()
	var all: Array[Vessel] = []
	for n_v: Node in get_tree().get_nodes_in_group("vessels"):
		if n_v is Vessel:
			var vv: Vessel = n_v as Vessel
			if is_instance_valid(vv) and not vv.is_queued_for_deletion() and vv.design != null and vv.is_inside_tree():
				all.append(vv)
	# Non-owned first, owned on top so the player's fleet stays readable.
	for pass_i in 2:
		for v in all:
			var owned := _is_owned(v)
			if (pass_i == 0 and owned) or (pass_i == 1 and not owned):
				continue
			var c := to_screen(Targeting.center(v))
			var edge := false
			if not inmap.has_point(c):
				# System stations and wrecks stay visible as clamped edge markers.
				if Inventory.is_station(v) or v.has_meta("wreck") or v.has_meta("station"):
					c = _clamp_to_rect(c, edge_rect, 0.0)
					edge = true
				else:
					continue
			_draw_vessel_marker(font, v, c, owned, sel, hovered, scale, edge)

func _draw_vessel_marker(font: Font, v: Vessel, c: Vector2, owned: bool, sel: Vessel, hovered: Vessel, scale: float, edge_marker: bool = false) -> void:
	var mr := _map_rect()
	var col := _team_color(v.team)
	if owned:
		col = Color(1.0, 0.70, 0.28, 1.0)
	var is_station: bool = Inventory.is_station(v)
	var is_wreck: bool = bool(v.has_meta("wreck"))
	var base_r := clampf(Targeting.radius(v) * scale, 4.0, 24.0)
	var size := clampf(base_r * 0.58, 6.0, 13.0)
	if v.kind == "drone" or v.design.kind == "drone":
		size = maxf(size * 0.72, 5.0)
	if is_station or is_wreck:
		size = 8.5 if is_station else 7.0
	var fwd := Vector2.RIGHT.rotated(v.global_rotation)
	var right := Vector2(-fwd.y, fwd.x)
	var derelict: bool = v.is_derelict
	var fill := Color(col.r, col.g, col.b, 0.55 if derelict else 0.95)
	var dim := Color(col.r, col.g, col.b, 0.45) if derelict else col
	if derelict:
		dim = Color(0.62, 0.66, 0.72, 0.78)
		fill = Color(0.42, 0.46, 0.52, 0.30)
	if is_station:
		# Stations: a rounded square with an inner docking diamond, in the faction/team colour.
		var sr := Rect2(c - Vector2(size, size), Vector2(size * 2.0, size * 2.0))
		draw_rect(sr, Color(col.r, col.g, col.b, 0.86), true)
		draw_rect(sr, Color(col.r * 0.4, col.g * 0.4, col.b * 0.4, 0.95), false, 1.4)
		var dp := PackedVector2Array([c + Vector2(0.0, -size * 0.55), c + Vector2(size * 0.55, 0.0), c + Vector2(0.0, size * 0.55), c + Vector2(-size * 0.55, 0.0)])
		draw_colored_polygon(dp, Color(0.106, 0.080, 0.058, 0.9))
		draw_polyline(PackedVector2Array([dp[0], dp[1], dp[2], dp[3], dp[0]]), Color(col.r, col.g, col.b, 0.95), 1.0, true)
	elif derelict or is_wreck:
		# Wrecks / derelicts: hollow grey diamond with a cross, no heading arrow.
		var dp2 := PackedVector2Array([c + Vector2(0.0, -size), c + Vector2(size, 0.0), c + Vector2(0.0, size), c + Vector2(-size, 0.0)])
		draw_colored_polygon(dp2, fill)
		draw_polyline(PackedVector2Array([dp2[0], dp2[1], dp2[2], dp2[3], dp2[0]]), dim, 1.3, true)
		draw_line(c + Vector2(-size * 0.5, -size * 0.5), c + Vector2(size * 0.5, size * 0.5), dim, 1.0, true)
		draw_line(c + Vector2(size * 0.5, -size * 0.5), c + Vector2(-size * 0.5, size * 0.5), dim, 1.0, true)
	else:
		var tip := c + fwd * size * 1.45
		var left_p := c - fwd * size * 0.95 + right * size * 0.95
		var right_p := c - fwd * size * 0.95 - right * size * 0.95
		var notch := c - fwd * size * 0.45
		var pts := PackedVector2Array([tip, left_p, notch, right_p])
		draw_colored_polygon(pts, fill)
		draw_polyline(PackedVector2Array([tip, left_p, notch, right_p, tip]), dim, 1.3, true)
	if owned:
		# Owned AI units get a teal ring; the active player vessel gets a double ring.
		if _active_owned(v):
			draw_arc(c, size * 2.0 + 4.0, 0.0, TAU, 26, Color(1.0, 0.70, 0.28, 0.85), 1.6, true)
			draw_arc(c, size * 2.0 + 7.5, 0.0, TAU, 26, Color(1.0, 0.70, 0.28, 0.28), 1.2, true)
		else:
			draw_arc(c, size * 1.55 + 2.6, 0.0, TAU, 18, Color(1.0, 0.70, 0.28, 0.55), 1.2, true)
	if v == hovered and v != sel:
		draw_arc(c, size * 2.1 + 6.0, 0.0, TAU, 24, Color(1.0, 1.0, 1.0, 0.75), 1.3, true)
	if v == sel:
		var pulse := 0.75 + 0.25 * sin(_time * 5.0)
		var sr2 := size * 2.3 + 8.0
		draw_arc(c, sr2, 0.0, TAU, 30, Color(UiTheme.FOCUS_RING.r, UiTheme.FOCUS_RING.g, UiTheme.FOCUS_RING.b, pulse), 2.0, true)
		for k in 4:
			var ang: float = TAU * float(k) / 4.0 + PI * 0.25
			var d := Vector2(cos(ang), sin(ang))
			draw_line(c + d * (sr2 + 2.0), c + d * (sr2 + 7.0), UiTheme.FOCUS_RING, 1.8, true)
	# Labels: active ship, owned AI units, stations, wrecks (edge markers/hover/selection), carriers.
	var show_label := false
	var label := ""
	var label_col := Color(0.86, 0.93, 0.96, 0.92)
	if _active_owned(v) and not is_station:
		show_label = true
		label = "YOU · %s" % _short_name(v.design.name)
		label_col = Color(0.72, 1.0, 0.97, 0.98)
	elif owned and not is_station:
		show_label = true
		label = _short_name(v.design.name)
		label_col = Color(0.62, 0.92, 0.90, 0.88)
	elif is_station:
		show_label = edge_marker or v == sel or v == hovered
		label = _short_name(_vessel_label(v)) if show_label else ""
		label_col = col.lightened(0.22)
	elif is_wreck or (derelict and edge_marker):
		show_label = edge_marker or v == sel or v == hovered
		label = _short_name(_vessel_label(v)) if (v == sel or v == hovered) else "WRECK"
		label_col = Color(0.74, 0.78, 0.84, 0.88)
	elif v.kind == "carrier" or (v.design != null and str(v.design.meta.get("role", "")) == "carrier"):
		show_label = true
		label = "CARRIER"
		label_col = Color(1.0, 0.55, 0.48, 0.95)
	elif v == sel or v == hovered:
		show_label = true
		label = _vessel_label(v)
	if show_label and label != "":
		var fs := 12
		var tw := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		var above := true
		if not _active_owned(v) and v != sel:
			above = (v.get_instance_id() % 2) == 0
		if edge_marker:
			above = c.y > mr.position.y + 46.0
		var ly: float = c.y - size * 2.3 - 9.0 if above else c.y + size * 2.3 + 17.0
		var lx: float = c.x - tw * 0.5
		if edge_marker:
			lx = clampf(lx, mr.position.x + 6.0, maxf(mr.position.x + 6.0, mr.end.x - tw - 6.0))
			ly = clampf(ly, mr.position.y + 18.0, mr.end.y - 44.0)
		draw_string(font, Vector2(lx, ly), label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, label_col)

func _short_name(nm: String) -> String:
	var n := nm.strip_edges()
	if n.length() > 16:
		n = n.substr(0, 15) + "…"
	return n

func _kind_tag(v: Vessel) -> String:
	if v == null:
		return "UNIT"
	if v.kind == "drone" or (v.design != null and v.design.kind == "drone"):
		return "DRONE"
	if v.kind == "mothership" or (v.design != null and v.design.kind == "mothership"):
		return "FLAG"
	return "SHIP"

func _draw_orders(mr: Rect2) -> void:
	var fleet := _get_fleet()
	if fleet == null:
		return
	var sel := selected_vessel()
	var font := UiTheme.font()
	var inner := mr.grow(-10.0)
	for v in fleet.owned_list():
		if _active_owned(v):
			continue
		var order := fleet.order_of(v)
		var t := DroneOrders.type_of(order)
		if t == "" or t == DroneOrders.AUTO:
			continue
		var start := to_screen(Targeting.center(v))
		if not mr.has_point(start):
			continue
		var end := Vector2.INF
		if t == DroneOrders.RETURN:
			var car := fleet.carrier_of(v)
			if car == null or not is_instance_valid(car):
				car = _player_vessel()
			if car != null and is_instance_valid(car):
				end = to_screen(Targeting.center(car))
		else:
			end = to_screen(DroneOrders.target_point(order))
		if not is_finite(end.x) or not is_finite(end.y):
			continue
		var strong: bool = v == sel
		var col := Color(0.24, 0.86, 0.80, 0.85 if strong else 0.38)
		if t == DroneOrders.ATTACK:
			col = Color(0.98, 0.38, 0.32, 0.88 if strong else 0.42)
		elif t == DroneOrders.GUARD:
			col = Color(0.38, 0.76, 0.98, 0.82 if strong else 0.38)
		elif t == DroneOrders.MINE:
			col = Color(1.0, 0.70, 0.24, 0.88 if strong else 0.40)
		elif t == DroneOrders.SALVAGE:
			col = Color(0.72, 0.90, 0.95, 0.86 if strong else 0.40)
		# Clamp end point to the map edge so long-range orders stay visible.
		var e := end
		if not inner.has_point(e):
			var dir: Vector2 = e - start
			if dir.length_squared() > 0.001:
				e = _clamp_to_rect(e, inner, 6.0)
				var shift: Vector2 = e - end
				start = _clamp_to_rect(start + shift, inner, 6.0)
		# Dashed line.
		var delta := e - start
		var length := delta.length()
		if length > 4.0:
			var dirn := delta / length
			var dash := 9.0
			var gap := 6.0
			var pos := 0.0
			while pos < length:
				var p0 := start + dirn * pos
				var p1 := start + dirn * minf(pos + dash, length)
				draw_line(p0, p1, col, 1.8 if strong else 1.1, true)
				pos += dash + gap
		# Target marker.
		var tr := 7.0
		if t == DroneOrders.ATTACK:
			draw_arc(e, tr, 0.0, TAU, 18, col, 1.8, true)
			draw_line(e + Vector2(-tr - 3.0, 0.0), e + Vector2(-tr + 1.0, 0.0), col, 1.6, true)
			draw_line(e + Vector2(tr - 1.0, 0.0), e + Vector2(tr + 3.0, 0.0), col, 1.6, true)
			draw_line(e + Vector2(0.0, -tr - 3.0), e + Vector2(0.0, -tr + 1.0), col, 1.6, true)
			draw_line(e + Vector2(0.0, tr - 1.0), e + Vector2(0.0, tr + 3.0), col, 1.6, true)
		elif t == DroneOrders.GUARD:
			draw_arc(e, tr + 3.0, 0.0, TAU, 18, col, 1.5, true)
			draw_circle(e, 2.5, col)
		elif t == DroneOrders.MINE or t == DroneOrders.SALVAGE:
			var dp := PackedVector2Array([e + Vector2(0.0, -tr), e + Vector2(tr, 0.0), e + Vector2(0.0, tr), e + Vector2(-tr, 0.0)])
			draw_polyline(PackedVector2Array([dp[0], dp[1], dp[2], dp[3], dp[0]]), col, 1.6, true)
		else:
			draw_circle(e, 4.0, col)
			draw_arc(e, tr, 0.0, TAU, 16, col, 1.3, true)
		if strong:
			var label := DroneOrders.label_of(t)
			var lw := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, 10).x
			draw_string(font, Vector2(e.x - lw * 0.5, e.y - 13.0), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, col)

func _draw_status_chip(mr: Rect2, font: Font) -> void:
	if _status == "":
		return
	var col := UiTheme.TEXT_DIM
	if _status_kind == "warn":
		col = UiTheme.AMBER
	elif _status_kind == "good":
		col = UiTheme.TEAL
	var text: String = _status
	if text.length() > 136:
		text = text.substr(0, 135) + "…"
	var tw := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 14).x
	var r := Rect2(mr.position.x + 12.0, mr.end.y - 38.0, minf(tw + 24.0, mr.size.x - 24.0), 26.0)
	draw_style_box(_sb_chip, r)
	draw_string(font, Vector2(r.position.x + 12.0, r.position.y + 19.0), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, col)

func _draw_roster_row(font: Font, row: Dictionary, rect: Rect2, selected: bool) -> void:
	draw_style_box(_sb_row_sel if selected else _sb_row, rect)
	var x := rect.position.x + 10.0
	var y := rect.position.y
	var w := rect.size.x - 20.0
	var nm: String = _short_name(str(row.get("name", ""))).to_upper()
	var kind: String = str(row.get("kind", "SHIP"))
	var active: bool = bool(row.get("active", false))
	var name_col := Color(0.80, 1.0, 0.98, 0.98) if active else UiTheme.TEXT
	draw_string(font, Vector2(x, y + 19.0), nm, HORIZONTAL_ALIGNMENT_LEFT, -1, 16, name_col)
	var tag_col := UiTheme.TEAL if active else Color(0.60, 0.78, 0.84, 0.95)
	var tw := font.get_string_size(kind, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x
	draw_string(font, Vector2(x + w - tw, y + 18.0), kind, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, tag_col)
	# Hull bar.
	var hull: float = float(row.get("hull", 0.0))
	var hull_col := UiTheme.HULL
	if hull <= 0.25:
		hull_col = UiTheme.RED
	elif hull <= 0.5:
		hull_col = UiTheme.AMBER
	draw_rect(Rect2(x, y + 26.0, w, 5.0), UiTheme.BG_TRACK, true)
	if hull > 0.0:
		draw_rect(Rect2(x, y + 26.0, w * clampf(hull, 0.0, 1.0), 5.0), hull_col, true)
	# Shield bar (thin) when the hull has a shield; otherwise a faint track.
	var sh: float = float(row.get("shield", 0.0))
	draw_rect(Rect2(x, y + 33.5, w, 2.5), Color(1.0, 1.0, 1.0, 0.05), true)
	if sh > 0.0:
		draw_rect(Rect2(x, y + 33.5, w * clampf(sh, 0.0, 1.0), 2.5), UiTheme.SHIELD, true)
	# Order / status line.
	var order_txt: String = str(row.get("order_text", "NO ORDER"))
	var order_col: Color = UiTheme.TEAL if active else UiTheme.AMBER
	draw_string(font, Vector2(x, y + 49.0), order_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, order_col)
	var meta_txt: String = str(row.get("meta", ""))
	if meta_txt != "":
		var mw := font.get_string_size(meta_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x
		draw_string(font, Vector2(x + w - mw, y + 49.0), meta_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, UiTheme.TEXT_FAINT)

## Counts of system/arena bodies the map is currently drawing (tests / diagnostics).
func layout_summary() -> Dictionary:
	var out: Dictionary = {"star": 0, "planet": 0, "moon": 0, "field": 0, "anomaly": 0, "asteroid": 0, "total": 0}
	for item_v: Variant in _bodies_layout():
		var item: Dictionary = item_v as Dictionary
		var k: String = str(item.get("kind", "planet"))
		out[k] = int(out.get(k, 0)) + 1
		out["total"] = int(out.get("total", 0)) + 1
	return out

## Structured roster for tests / external panels: [{vessel, name, kind, active, hull, shield,
## order_text, meta, crew, capacity}].
func roster_entries() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var fleet := _get_fleet()
	for v in _owned_units():
		var active := _active_owned(v)
		var rec: Dictionary = fleet.record_of(v) if fleet != null else {}
		var order := fleet.order_of(v) if fleet != null else {}
		var order_text := "PILOTED BY YOU" if active else _order_text_for(order)
		var hull := fleet.hull_fraction(v) if fleet != null else 0.0
		var sh_cap := float(v.stats.get("shield_cap", 0.0))
		var shield := clampf(v.shield / sh_cap, 0.0, 1.0) if sh_cap > 0.0 else 0.0
		var crew: Array = _crew_copy(rec)
		var meta := ""
		if crew.size() > 0:
			meta = "CREW %d" % crew.size()
		var caps: Dictionary = fleet.capacity_of(v) if fleet != null else {}
		if int(caps.get("crew_slots", 0)) > 0:
			meta = "%d/%d CREW" % [crew.size(), int(caps.get("crew_slots", 0))]
		out.append({
			"vessel": v,
			"name": _vessel_label(v),
			"kind": "YOU" if active else _kind_tag(v),
			"active": active,
			"hull": hull,
			"shield": shield,
			"order_text": order_text,
			"order": order,
			"meta": meta,
			"crew": crew,
			"capacity": caps,
		})
	return out

func _crew_copy(rec: Dictionary) -> Array:
	var cv: Variant = rec.get("crew", [])
	return (cv as Array).duplicate() if cv is Array else []

func _crew_summary(v: Vessel) -> String:
	var fleet := _get_fleet()
	if fleet == null:
		return ""
	var crew := fleet.crew_roster(v)
	if crew.is_empty():
		return ""
	var counts: Dictionary = {}
	for r_v: Variant in crew:
		var r := str(r_v)
		counts[r] = int(counts.get(r, 0)) + 1
	var parts: Array[String] = []
	for r2 in ["mechanic", "gunner", "marine"]:
		if counts.has(r2):
			parts.append("%s x%d" % [r2.capitalize(), int(counts[r2])])
	return ", ".join(parts)

func _draw_side_panel(sz: Vector2, font: Font) -> void:
	var pr := _panel_rect()
	draw_style_box(_sb_panel, pr)
	var x := pr.position.x + 14.0
	var w := pr.size.x - 28.0
	var y := pr.position.y + 30.0
	_roster_rects.clear()
	# --- fleet roster header ---
	var entries := roster_entries()
	var fleet := _get_fleet()
	draw_string(font, Vector2(x, y), "FLEET ROSTER", HORIZONTAL_ALIGNMENT_LEFT, -1, 19, UiTheme.AMBER)
	var count_txt := "NO FLEET" if fleet == null else "%d UNITS" % entries.size()
	var cw := font.get_string_size(count_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 14).x
	draw_string(font, Vector2(x + w - cw, y), count_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, UiTheme.TEXT_DIM)
	y += 24.0
	var ship_n := 0
	var drone_n := 0
	for row_v: Variant in entries:
		var row: Dictionary = row_v as Dictionary
		var vv: Vessel = _row_vessel(row)
		if vv != null and (vv.kind == "drone" or (vv.design != null and vv.design.kind == "drone")):
			drone_n += 1
		else:
			ship_n += 1
	draw_string(font, Vector2(x, y), "%d ships  ·  %d drones  ·  %s" % [ship_n, drone_n, "Tactical paused"], HORIZONTAL_ALIGNMENT_LEFT, -1, 14, UiTheme.TEXT_FAINT)
	draw_line(Vector2(x, y + 8.0), Vector2(x + w, y + 8.0), Color(1.0, 0.70, 0.28, 0.20), 1.0)
	# --- roster rows ---
	var list_top := pr.position.y + ROSTER_HEADER_H
	var enemy_h := ENEMY_SECTION_H
	var details_h := DETAILS_H
	var rows_space := pr.size.y - ROSTER_HEADER_H - enemy_h - details_h - 12.0
	var max_rows: int = maxi(1, int(floor(rows_space / ROW_H)))
	var shown := 0
	for i in entries.size():
		if shown >= max_rows:
			break
		var row2: Dictionary = entries[i]
		var rr := Rect2(x, list_top + float(shown) * ROW_H + 2.0, w, ROW_H - 6.0)
		var v2: Vessel = _row_vessel(row2)
		_draw_roster_row(font, row2, rr, v2 != null and v2 == selected_vessel())
		_roster_rects.append({"rect": rr, "vessel": v2})
		shown += 1
	if entries.is_empty():
		draw_string(font, Vector2(x + 4.0, list_top + 26.0), "No owned vessels registered.", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, UiTheme.TEXT_FAINT)
	elif entries.size() > max_rows:
		draw_string(font, Vector2(x, list_top + float(max_rows) * ROW_H - 2.0), "+%d more units (Tab cycles)" % (entries.size() - max_rows), HORIZONTAL_ALIGNMENT_LEFT, -1, 12, UiTheme.TEXT_FAINT)
	# --- enemy fleets ---
	var ey := pr.position.y + pr.size.y - enemy_h - details_h - 8.0
	draw_line(Vector2(x, ey), Vector2(x + w, ey), Color(1.0, 0.70, 0.28, 0.20), 1.0)
	ey += 26.0
	draw_string(font, Vector2(x, ey), "ENEMY FLEETS", HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color(1.0, 0.56, 0.50, 0.95))
	var dir := _get_director()
	var fsums: Array[Dictionary] = []
	if dir != null and is_instance_valid(dir):
		for f_v: Variant in dir.fleets:
			if f_v is Dictionary and not bool((f_v as Dictionary).get("_dead", false)):
				fsums.append(dir.fleet_summary(f_v as Dictionary))
	if not fsums.is_empty():
		var tr_txt := "%d TRACKED" % fsums.size()
		var trw := font.get_string_size(tr_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x
		draw_string(font, Vector2(x + w - trw, ey), tr_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, UiTheme.TEXT_FAINT)
	var show_fleets := 0
	var row_start := ey + 8.0
	for si in fsums.size():
		if show_fleets >= 2:
			break
		var fs: Dictionary = fsums[si]
		var fy := row_start + float(show_fleets) * 50.0
		var state: String = str(fs.get("state", "approach")).to_upper()
		var state_col := UiTheme.AMBER if state == "APPROACH" else UiTheme.RED
		if state == "DISPERSED":
			state_col = UiTheme.TEXT_DIM
		var cname: String = _short_name(str(fs.get("carrier_name", ""))).to_upper()
		if cname == "":
			cname = "DISPERSED FLEET"
		draw_string(font, Vector2(x, fy + 13.0), cname, HORIZONTAL_ALIGNMENT_LEFT, -1, 15, Color(1.0, 0.80, 0.76, 0.96))
		var sw := font.get_string_size(state, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x
		draw_string(font, Vector2(x + w - sw, fy + 13.0), state, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, state_col)
		var info := "HULL %d%%  ·  ESCORTS %d  ·  DRONES %d" % [roundi(float(fs.get("carrier_hull", 0.0)) * 100.0), int(fs.get("escorts", 0)), int(fs.get("drones", 0))]
		draw_string(font, Vector2(x, fy + 30.0), info, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, UiTheme.TEXT_DIM)
		draw_rect(Rect2(x, fy + 38.0, w, 4.0), UiTheme.BG_TRACK, true)
		var ch: float = clampf(float(fs.get("carrier_hull", 0.0)), 0.0, 1.0)
		if ch > 0.0:
			draw_rect(Rect2(x, fy + 38.0, w * ch, 4.0), UiTheme.RED, true)
		show_fleets += 1
	if fsums.is_empty():
		draw_string(font, Vector2(x, ey + 24.0), "No hostile fleets in sensor range.", HORIZONTAL_ALIGNMENT_LEFT, -1, 14, UiTheme.TEXT_FAINT)
	# --- selected unit details ---
	var dy := pr.position.y + pr.size.y - details_h + 12.0
	draw_line(Vector2(x, dy - 10.0), Vector2(x + w, dy - 10.0), Color(1.0, 0.70, 0.28, 0.20), 1.0)
	_draw_selected_details(font, x, dy, w, pr.end.y - 6.0)

func _draw_selected_details(font: Font, x: float, y: float, w: float, bottom: float) -> void:
	var sel := selected_vessel()
	var fleet := _get_fleet()
	if sel == null or fleet == null:
		draw_string(font, Vector2(x, y + 2.0), "SELECTED UNIT", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, UiTheme.AMBER)
		draw_string(font, Vector2(x, y + 26.0), "Click a unit or press Tab to select.", HORIZONTAL_ALIGNMENT_LEFT, -1, 14, UiTheme.TEXT_DIM)
		draw_string(font, Vector2(x, y + 48.0), "RMB: move / attack / mine / guard", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, UiTheme.TEXT_FAINT)
		draw_string(font, Vector2(x, y + 68.0), "Keys: G guard  M mine  V salvage", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, UiTheme.TEXT_FAINT)
		draw_string(font, Vector2(x, y + 88.0), "R return  A auto  C take control", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, UiTheme.TEXT_FAINT)
		return
	var rec := fleet.record_of(sel)
	var active := _active_owned(sel)
	var hull := fleet.hull_fraction(sel)
	var sh_cap := float(sel.stats.get("shield_cap", 0.0))
	var sh := "%d / %d" % [roundi(sel.shield), roundi(sh_cap)] if sh_cap > 0.0 else "none"
	draw_string(font, Vector2(x, y + 2.0), "SELECTED UNIT", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, UiTheme.AMBER)
	draw_string(font, Vector2(x, y + 27.0), _short_name(_vessel_label(sel)).to_upper(), HORIZONTAL_ALIGNMENT_LEFT, -1, 18, UiTheme.TEAL)
	var kind_txt := "PILOTING" if active else _kind_tag(sel)
	var kw := font.get_string_size(kind_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x
	draw_string(font, Vector2(x + w - kw, y + 26.0), kind_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, UiTheme.AMBER if active else UiTheme.TEXT_DIM)
	draw_string(font, Vector2(x, y + 50.0), "HULL %d%%   SHIELD %s" % [roundi(hull * 100.0), sh], HORIZONTAL_ALIGNMENT_LEFT, -1, 14, UiTheme.TEXT)
	var order_txt := "PILOTED BY YOU — C switches to another unit" if active else "ORDER  %s" % _order_text_for(fleet.order_of(sel))
	draw_string(font, Vector2(x, y + 71.0), order_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, UiTheme.TEAL if active else UiTheme.AMBER)
	var line4 := ""
	var caps := fleet.capacity_of(sel)
	if int(caps.get("hangar_slots", 0)) > 0 or int(caps.get("drone_slots", 0)) > 0:
		var stored_s := fleet.stored_ships_of(sel).size()
		var stored_d := fleet.stored_drones_of(sel).size()
		line4 = "HANGAR %d/%d  ·  BAY %d/%d  ·  FACTORY %d" % [stored_s, int(caps.get("hangar_slots", 0)), stored_d + fleet._live_drones_for(sel, rec), int(caps.get("drone_slots", 0)), int(caps.get("factory", 0))]
	else:
		var cr := _crew_summary(sel)
		if cr != "":
			line4 = "CREW  " + cr
		else:
			line4 = "CARGO %d / %d" % [sel.cargo_used(), sel.cargo_cap()]
	draw_string(font, Vector2(x, y + 92.0), line4, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, UiTheme.TEXT_DIM)
	var cr2 := _crew_summary(sel)
	if cr2 != "" and int(caps.get("hangar_slots", 0)) > 0:
		draw_string(font, Vector2(x, y + 112.0), "CREW  " + cr2, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, UiTheme.TEXT_DIM)

func _draw_vessel_tooltip(sz: Vector2, font: Font, v: Vessel) -> void:
	var fleet := _get_fleet()
	var lines: Array = []
	var col := _team_color(v.team)
	lines.append({"t": _vessel_label(v), "s": 16, "c": col.lightened(0.2)})
	var team_txt := _team_label(v.team)
	if _is_owned(v):
		team_txt = "Owned · %s" % _kind_tag(v).capitalize()
	lines.append({"t": "%s%s" % [team_txt, "  ·  DERELICT" if v.is_derelict else ""], "s": 13, "c": UiTheme.TEXT_DIM})
	var hull := 0.0
	if v.design != null:
		var mx := 0.0
		var cu := 0.0
		for uid_v: Variant in v.design.parts.keys():
			var uid: int = int(uid_v)
			mx += v.part_hp_max(uid)
			cu += maxf(v.part_hp(uid), 0.0)
		if mx > 0.0:
			hull = clampf(cu / mx, 0.0, 1.0)
	lines.append({"t": "Hull %d%%   Speed %d px/s" % [roundi(hull * 100.0), roundi(v.linear_velocity.length())], "s": 13, "c": UiTheme.TEXT})
	if fleet != null and fleet.is_owned(v):
		var order := fleet.order_of(v)
		var ot := "Piloted by you" if _active_owned(v) else _order_text_for(order)
		lines.append({"t": "Order: " + ot, "s": 13, "c": UiTheme.AMBER})
		lines.append({"t": "Click: select  ·  RMB: order  ·  B: set waypoint", "s": 12, "c": UiTheme.TEXT_FAINT})
	elif not v.is_derelict and C.hostile(C.TEAM_PLAYER, v.team):
		lines.append({"t": "Hostile — select a unit, RMB to attack", "s": 12, "c": Color(1.0, 0.56, 0.50, 0.9)})
	elif v.is_derelict:
		lines.append({"t": "Derelict — RMB to salvage", "s": 12, "c": UiTheme.TEXT_FAINT})
	else:
		lines.append({"t": "Friendly/neutral — RMB to guard", "s": 12, "c": UiTheme.TEXT_FAINT})
	var tw := 170.0
	for ln_v: Variant in lines:
		var ln: Dictionary = ln_v as Dictionary
		var lt := font.get_string_size(str(ln["t"]), HORIZONTAL_ALIGNMENT_LEFT, -1, int(ln["s"])).x
		tw = maxf(tw, lt)
	var box := Rect2(_mouse_pos + Vector2(18.0, 16.0), Vector2(tw + 24.0, float(lines.size()) * 20.0 + 16.0))
	if box.end.x > sz.x - 8.0:
		box.position.x = _mouse_pos.x - box.size.x - 16.0
	if box.end.y > sz.y - 8.0:
		box.position.y = _mouse_pos.y - box.size.y - 12.0
	box.position.x = maxf(box.position.x, 8.0)
	box.position.y = maxf(box.position.y, 8.0)
	draw_style_box(_sb_tip, box)
	var ty := box.position.y + 20.0
	for ln2_v: Variant in lines:
		var ln2: Dictionary = ln2_v as Dictionary
		draw_string(font, Vector2(box.position.x + 12.0, ty), str(ln2["t"]), HORIZONTAL_ALIGNMENT_LEFT, -1, int(ln2["s"]), ln2["c"] as Color)
		ty += 20.0

func _draw_pickup_tooltip(sz: Vector2, font: Font, pk: Dictionary) -> void:
	var items_v: Variant = pk.get("items", {})
	var items: Dictionary = items_v if items_v is Dictionary else {}
	var parts: Array[String] = []
	for k_v: Variant in items.keys():
		parts.append("%s x%d" % [str(k_v), int(items[k_v])])
	var txt := "Salvage: " + (", ".join(parts) if not parts.is_empty() else "empty")
	var hint := "RMB to salvage with the selected unit"
	var tw := maxf(font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 14).x, font.get_string_size(hint, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x)
	var box := Rect2(_mouse_pos + Vector2(16.0, 14.0), Vector2(tw + 24.0, 48.0))
	box.position.x = clampf(box.position.x, 8.0, maxf(8.0, sz.x - box.size.x - 8.0))
	box.position.y = clampf(box.position.y, 8.0, maxf(8.0, sz.y - box.size.y - 8.0))
	draw_style_box(_sb_tip, box)
	draw_string(font, Vector2(box.position.x + 12.0, box.position.y + 20.0), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color(1.0, 0.86, 0.52, 1.0))
	draw_string(font, Vector2(box.position.x + 12.0, box.position.y + 37.0), hint, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, UiTheme.TEXT_FAINT)

func _draw_footer(sz: Vector2, font: Font) -> void:
	var text := "LMB Select  ·  RMB Context Order  ·  Tab Cycle  ·  G Guard  ·  M Mine  ·  V Salvage  ·  R Return  ·  A Auto  ·  C Take Control  ·  Esc/T Close"
	draw_string(font, Vector2(0.0, sz.y - 16.0), text, HORIZONTAL_ALIGNMENT_CENTER, sz.x, 14, Color(0.72, 0.82, 0.88, 0.86))
