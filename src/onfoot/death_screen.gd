class_name DeathScreen
extends Control
## Full-screen death overlay shown when the player's Character dies: "YOU DIED", the cause of
## death, and a Respawn button. Player adds it to the UI layer and pauses the tree while it is
## open; pressing Respawn calls Player.respawn() (fresh starter ship at the arena spawn).

signal respawn_requested

var player: Player = null
var cause: String = ""
var _respawn_btn: Button = null
var _built: bool = false
var _opened_frame: int = -1

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	theme = UiTheme.make_theme()
	_opened_frame = Engine.get_process_frames()
	_build()
	focus.call_deferred()

func focus() -> void:
	if not is_inside_tree():
		return
	if _respawn_btn != null and is_instance_valid(_respawn_btn) and _respawn_btn.is_inside_tree():
		_respawn_btn.grab_focus()

func _unhandled_input(event: InputEvent) -> void:
	if Engine.get_process_frames() <= _opened_frame:
		return
	if event.is_action_pressed("ui_accept"):
		if get_viewport() != null:
			get_viewport().set_input_as_handled()
		press_respawn()

func _build() -> void:
	if _built:
		return
	_built = true
	var dim := ColorRect.new()
	dim.name = "Dim"
	dim.color = Color(0.055, 0.012, 0.016, 0.74)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(dim)

	var center := CenterContainer.new()
	center.name = "Center"
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)

	var panel := PanelContainer.new()
	panel.name = "Panel"
	panel.custom_minimum_size = Vector2(560.0, 0.0)
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.add_theme_stylebox_override("panel", UiTheme.panel_style(Color(0.045, 0.035, 0.026, 0.94), Color(UiTheme.RED.r, UiTheme.RED.g, UiTheme.RED.b, 0.55), 0, 1))
	UiTheme.decorate(panel, Color(UiTheme.RED.r, UiTheme.RED.g, UiTheme.RED.b, 0.9), true, 14.0)
	center.add_child(panel)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 40)
	margin.add_theme_constant_override("margin_right", 40)
	margin.add_theme_constant_override("margin_top", 32)
	margin.add_theme_constant_override("margin_bottom", 30)
	panel.add_child(margin)

	var col := VBoxContainer.new()
	col.name = "Column"
	col.add_theme_constant_override("separation", 12)
	margin.add_child(col)

	var tag := UiTheme.make_label("QUIETLOOM  //  ON FOOT", 13, UiTheme.TEAL_SOFT)
	col.add_child(tag)

	var title := UiTheme.make_title("YOU DIED", 77, UiTheme.RED)
	title.name = "Title"
	col.add_child(title)

	var cause_lbl := UiTheme.make_label("Cause of death: %s" % cause_label(cause), 19, UiTheme.TEXT)
	cause_lbl.name = "Cause"
	col.add_child(cause_lbl)

	var sub := UiTheme.make_label(_respawn_summary(), 15, UiTheme.TEXT_DIM)
	sub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sub.custom_minimum_size = Vector2(480.0, 0.0)
	col.add_child(sub)

	var next_obj := _next_objective()
	if next_obj != "":
		var next_lbl := UiTheme.make_label("NEXT: " + next_obj, 15, UiTheme.AMBER)
		next_lbl.name = "NextObjective"
		next_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		next_lbl.custom_minimum_size = Vector2(480.0, 0.0)
		col.add_child(next_lbl)

	var rule := ColorRect.new()
	rule.custom_minimum_size = Vector2(0.0, 2.0)
	rule.color = Color(UiTheme.RED.r, UiTheme.RED.g, UiTheme.RED.b, 0.3)
	col.add_child(rule)

	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0.0, 4.0)
	col.add_child(gap)

	_respawn_btn = UiTheme.make_button("Respawn", true)
	_respawn_btn.name = "RespawnButton"
	_respawn_btn.pressed.connect(press_respawn)
	col.add_child(_respawn_btn)

	var hint := UiTheme.make_label("Enter  respawn", 13, UiTheme.TEXT_FAINT)
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	col.add_child(hint)

## Clear, calm explanation of where the player wakes up and what is kept/lost.
func _respawn_summary() -> String:
	if Game.world is StarSystem:
		var where := "Meridian Station"
		var main_n := Game.main
		if main_n != null and is_instance_valid(main_n):
			var svc_v: Variant = (main_n as Object).get("services")
			if svc_v != null and is_instance_valid(svc_v) and svc_v.has_method("last_safe_station"):
				var info_v: Variant = (svc_v as Object).call("last_safe_station")
				if info_v is Dictionary and str((info_v as Dictionary).get("name", "")) != "":
					where = str((info_v as Dictionary).get("name", ""))
		return "A loaner Wren-class is waiting at %s. Your cargo is lost; credits, blueprints and upgrades are kept." % where
	return "Your suit went dark and the quiet took you. A loaner Wren-class waits at the spawn; credits, blueprints and upgrades are kept."

func _next_objective() -> String:
	if not Game.has_meta("tutorial"):
		return ""
	var t_v: Variant = Game.get_meta("tutorial")
	if t_v == null or not is_instance_valid(t_v) or not (t_v as Object).has_method("objective_title"):
		return ""
	return str((t_v as Object).call("objective_title"))

## Same as pressing the Respawn button (also used by tests and scenarios).
func press_respawn() -> void:
	respawn_requested.emit()
	if player != null and is_instance_valid(player) and player.has_method("respawn"):
		player.respawn()
		return
	var ui: Variant = Game.ui
	if ui != null and is_instance_valid(ui) and ui.has_method("close"):
		ui.call("close", self)
	else:
		queue_free()

static func cause_label(raw: String) -> String:
	match raw.to_lower():
		"kinetic":
			return "Shot"
		"explosive":
			return "Explosion"
		"melee":
			return "Beaten to death"
		"vacuum":
			return "Suffocated in vacuum"
		"thermal", "fire":
			return "Burned alive"
		"emp":
			return "Electrocuted"
		"collision":
			return "Crushed"
		"radiation":
			return "Radiation poisoning"
		"acid":
			return "Dissolved in acid"
		"fall":
			return "Fatal fall"
		"ship destroyed", "ship_destroyed":
			return "Ship destroyed"
		_:
			return raw.capitalize() if raw != "" else "Unknown"
