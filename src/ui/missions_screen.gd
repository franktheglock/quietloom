class_name MissionsScreen
extends Control
## Station mission board screen (ScreenManager name "missions"). Left: deterministic contracts
## offered by this station (deliver / hunt / mine / survey / salvage / escort, bounties tagged).
## Right: active contracts (up to 4) with progress, deadline, Turn In and Abandon. Accept / turn in
## / abandon go through MissionManager. Esc or Close leaves; pauses the world while open.

signal closed(data: Dictionary)

var pause_world: bool = true
var station: Variant = null
var missions: MissionManager = null
var inventory: Inventory = null
var status_text: String = ""
var status_kind: String = "info"

var _opened_frame: int = -1
var _built: bool = false
var _title_lbl: Label = null
var _sub_lbl: Label = null
var _credits_lbl: Label = null
var _offers_box: VBoxContainer = null
var _active_box: VBoxContainer = null
var _active_head: Label = null
var _status_lbl: Label = null
var _close_btn: Button = null
var _offers: Array = []
var _active_list: Array = []

func setup(args: Dictionary) -> void:
	station = args.get("station", null)
	var mv: Variant = args.get("missions", null)
	if mv is MissionManager:
		missions = mv as MissionManager
	var iv: Variant = args.get("inventory", null)
	if iv is Inventory:
		inventory = iv as Inventory

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	theme = UiTheme.make_theme()
	_opened_frame = Engine.get_process_frames()
	if missions == null:
		missions = _resolve_manager("missions") as MissionManager
	if inventory == null:
		inventory = Inventory.current()
	if station == null:
		station = _default_station()
	_build()
	refresh()
	focus.call_deferred()

func _resolve_manager(prop: String) -> Variant:
	if Game.main != null and is_instance_valid(Game.main):
		return (Game.main as Object).get(prop)
	return null

func _default_station() -> Variant:
	var sys := Game.system as StarSystem
	if sys != null and not sys.station_list.is_empty() and sys.station_list[0] is Vessel:
		return sys.station_list[0]
	return null

func focus() -> void:
	if _close_btn != null and is_instance_valid(_close_btn) and _close_btn.is_inside_tree():
		_close_btn.grab_focus()

func _input(event: InputEvent) -> void:
	if Engine.get_process_frames() <= _opened_frame:
		return
	if event.is_action_pressed("pause") or event.is_action_pressed("ui_cancel"):
		get_viewport().set_input_as_handled()
		_close()

func _unhandled_input(event: InputEvent) -> void:
	if Engine.get_process_frames() <= _opened_frame:
		return
	if event.is_action_pressed("pause") or event.is_action_pressed("ui_cancel"):
		get_viewport().set_input_as_handled()
		_close()

func _close() -> void:
	closed.emit({"action": "back"})

# --- build ------------------------------------------------------------------------------------

func _build() -> void:
	if _built:
		return
	_built = true
	var dim := ColorRect.new()
	dim.color = UiTheme.DIM_OVERLAY
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(1280, 800)
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.add_theme_stylebox_override("panel", UiTheme.panel_style(UiTheme.BG_PANEL_SOLID, UiTheme.BORDER, 1, 2))
	center.add_child(panel)
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 28)
	margin.add_theme_constant_override("margin_right", 28)
	margin.add_theme_constant_override("margin_top", 20)
	margin.add_theme_constant_override("margin_bottom", 18)
	panel.add_child(margin)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 10)
	margin.add_child(col)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 14)
	col.add_child(head)
	var title_col := VBoxContainer.new()
	title_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_col.add_theme_constant_override("separation", 2)
	head.add_child(title_col)
	_title_lbl = UiTheme.make_label("MISSION BOARD", 30, UiTheme.AMBER)
	title_col.add_child(_title_lbl)
	_sub_lbl = UiTheme.make_label("", 14, UiTheme.TEXT_DIM)
	title_col.add_child(_sub_lbl)
	_credits_lbl = UiTheme.make_label("CREDITS 0 cr", 20, UiTheme.AMBER)
	_credits_lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(_credits_lbl)
	_close_btn = UiTheme.make_button("Close  (Esc)", false)
	_close_btn.custom_minimum_size = Vector2(150, 44)
	_close_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_close_btn.pressed.connect(_close)
	head.add_child(_close_btn)
	var split := HBoxContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.add_theme_constant_override("separation", 16)
	col.add_child(split)
	# Left offers column
	var left := VBoxContainer.new()
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.size_flags_stretch_ratio = 1.08
	left.add_theme_constant_override("separation", 8)
	split.add_child(left)
	left.add_child(UiTheme.make_section_label("AVAILABLE CONTRACTS", 14, UiTheme.AMBER))
	var oscroll := ScrollContainer.new()
	oscroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	oscroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	left.add_child(oscroll)
	_offers_box = VBoxContainer.new()
	_offers_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_offers_box.add_theme_constant_override("separation", 8)
	oscroll.add_child(_offers_box)
	# Right active column
	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.add_theme_constant_override("separation", 8)
	split.add_child(right)
	_active_head = UiTheme.make_section_label("ACTIVE CONTRACTS  0 / 4", 14, UiTheme.AMBER)
	right.add_child(_active_head)
	var ascroll := ScrollContainer.new()
	ascroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	ascroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	right.add_child(ascroll)
	_active_box = VBoxContainer.new()
	_active_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_active_box.add_theme_constant_override("separation", 8)
	ascroll.add_child(_active_box)
	_status_lbl = UiTheme.make_label("", 14, UiTheme.TEXT_DIM)
	col.add_child(_status_lbl)

func _make_card(bg: Color = Color(0.114, 0.092, 0.067, 0.82)) -> PanelContainer:
	var card := PanelContainer.new()
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.add_theme_stylebox_override("panel", UiTheme.panel_style(bg, Color(UiTheme.BORDER.r, UiTheme.BORDER.g, UiTheme.BORDER.b, 0.28), 1, 1))
	return card

func _clear_box(box: VBoxContainer) -> void:
	for ch: Node in box.get_children():
		box.remove_child(ch)
		ch.queue_free()

# --- refresh ----------------------------------------------------------------------------------

func refresh() -> void:
	if not _built or missions == null:
		return
	var info := Factions.station_info(station)
	var rep_mgr: ReputationManager = null
	if Game.main != null and is_instance_valid(Game.main):
		var rv: Variant = (Game.main as Object).get("reputation")
		if rv is ReputationManager:
			rep_mgr = rv as ReputationManager
	_title_lbl.text = "MISSION BOARD  ·  %s" % str(info.get("name", "Station"))
	var stance_txt := "Neutral"
	var rep_v := 0
	if rep_mgr != null:
		stance_txt = rep_mgr.standing(str(info.get("faction", "none")))
		rep_v = rep_mgr.rep(str(info.get("faction", "none")))
	var access_reason := ""
	var access_ok := true
	if rep_mgr != null:
		var ac := rep_mgr.station_access(info)
		access_ok = bool(ac.get("missions_allowed", false))
		access_reason = str(ac.get("reason", ""))
	_sub_lbl.text = "%s  ·  Standing: %s (%+d)  ·  %s" % [Factions.display_name(str(info.get("faction", "none"))), stance_txt, rep_v, ("contracts available" if access_ok else access_reason)]
	_credits_lbl.text = "CREDITS  %d cr" % (inventory.credits if inventory != null else 0)
	_clear_box(_offers_box)
	_clear_box(_active_box)
	_offers = missions.offers_for_station(station)
	_active_list = missions.active.duplicate()
	_active_head.text = "ACTIVE CONTRACTS  %d / %d" % [_active_list.size(), missions.max_active()]
	if not access_ok:
		var msg := UiTheme.make_label(access_reason if access_reason != "" else "Contracts refused at this station.", 15, UiTheme.AMBER)
		msg.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_offers_box.add_child(msg)
	else:
		var shown_offers := 0
		for i in _offers.size():
			var ov: Variant = _offers[i]
			if ov is Dictionary:
				_add_offer_card(ov as Dictionary, i)
				shown_offers += 1
		if shown_offers == 0:
			var none := UiTheme.make_label("No contracts on the board right now. Check back after a while.", 15, UiTheme.TEXT_FAINT)
			none.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			_offers_box.add_child(none)
	if _active_list.is_empty():
		var an := UiTheme.make_label("No active contracts. Accept one on the left (max %d active)." % missions.max_active(), 15, UiTheme.TEXT_FAINT)
		an.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_active_box.add_child(an)
	else:
		for i in _active_list.size():
			var mv: Variant = _active_list[i]
			if mv is Dictionary:
				_add_active_card(mv as Dictionary, i)
	if status_text != "":
		_status_lbl.text = status_text
		_status_lbl.add_theme_color_override("font_color", UiTheme.kind_color(status_kind))
	else:
		_status_lbl.text = "Accept up to %d contracts. Rewards include credits, reputation, cargo and occasional blueprints." % missions.max_active()

func _add_offer_card(offer: Dictionary, index: int) -> void:
	var card := _make_card()
	_offers_box.add_child(card)
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 14)
	margin.add_theme_constant_override("margin_right", 14)
	margin.add_theme_constant_override("margin_top", 10)
	margin.add_theme_constant_override("margin_bottom", 10)
	card.add_child(margin)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 4)
	margin.add_child(v)
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 8)
	v.add_child(top)
	var mtype := str(offer.get("type", ""))
	var type_lbl := UiTheme.make_label(mtype.to_upper(), 11, UiTheme.AMBER_DEEP)
	type_lbl.custom_minimum_size = Vector2(74, 20)
	top.add_child(type_lbl)
	var title := UiTheme.make_label(str(offer.get("title", "Contract")), 18, UiTheme.TEXT)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.clip_text = true
	top.add_child(title)
	if bool(offer.get("bounty", false)):
		top.add_child(UiTheme.make_label("BOUNTY", 11, UiTheme.AMBER))
	top.add_child(UiTheme.make_label("%d cr" % int(offer.get("reward_credits", 0)), 17, UiTheme.AMBER))
	var obj := UiTheme.make_label(str(offer.get("objective", "")), 13, UiTheme.TEXT_DIM)
	obj.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(obj)
	var desc := UiTheme.make_label(str(offer.get("desc", "")), 12, UiTheme.TEXT_FAINT)
	desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(desc)
	var bottom := HBoxContainer.new()
	bottom.add_theme_constant_override("separation", 8)
	v.add_child(bottom)
	var meta_txt := "Difficulty %d  ·  Rep +%d  ·  Limit %d s" % [int(offer.get("difficulty", 1)), int(offer.get("reward_rep", 0)), int(offer.get("time_limit", 0))]
	var ritems: Variant = offer.get("reward_items", {})
	if ritems is Dictionary and not (ritems as Dictionary).is_empty():
		for k_v: Variant in (ritems as Dictionary):
			meta_txt += "  ·  +%s x%d" % [str(DB.res(str(k_v)).get("name", str(k_v))), int((ritems as Dictionary)[k_v])]
			break
	var bp := str(offer.get("reward_blueprint", ""))
	if bp != "":
		meta_txt += "  ·  Blueprint: %s" % str(DB.part(bp).get("name", bp))
	var meta_l := UiTheme.make_label(meta_txt, 11, UiTheme.TEXT_FAINT)
	meta_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bottom.add_child(meta_l)
	var accept := _action_btn("Accept", "AcceptButton")
	accept.disabled = missions.active_count() >= missions.max_active()
	accept.pressed.connect(_on_accept_pressed.bind(index))
	bottom.add_child(accept)

func _add_active_card(m: Dictionary, index: int) -> void:
	var card := _make_card(Color(0.16, 0.125, 0.085, 0.88))
	_active_box.add_child(card)
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 14)
	margin.add_theme_constant_override("margin_right", 14)
	margin.add_theme_constant_override("margin_top", 10)
	margin.add_theme_constant_override("margin_bottom", 10)
	card.add_child(margin)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 4)
	margin.add_child(v)
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 8)
	v.add_child(top)
	var state := str(m.get("state", "active"))
	var state_col := UiTheme.TEAL_SOFT if state == "active" else UiTheme.GREEN
	var state_lbl := UiTheme.make_label(state.to_upper(), 11, state_col)
	state_lbl.custom_minimum_size = Vector2(60, 20)
	top.add_child(state_lbl)
	var title := UiTheme.make_label(str(m.get("title", "Contract")), 17, UiTheme.TEXT)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.clip_text = true
	top.add_child(title)
	top.add_child(UiTheme.make_label("%d cr" % int(m.get("reward_credits", 0)), 15, UiTheme.AMBER))
	var obj := UiTheme.make_label(str(m.get("objective", "")), 13, UiTheme.TEXT_DIM)
	obj.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(obj)
	var prog := missions.progress_text(m)
	var goal := maxi(1, int(m.get("goal", 1)))
	var frac := clampf(float(m.get("progress", 0)) / float(goal), 0.0, 1.0)
	var prow := HBoxContainer.new()
	prow.add_theme_constant_override("separation", 8)
	v.add_child(prow)
	var pl := UiTheme.make_label("PROGRESS  %s" % prog, 13, UiTheme.TEXT)
	pl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	prow.add_child(pl)
	var deadline := float(m.get("deadline", 0.0))
	var time_txt := "No deadline"
	if deadline > 0.0:
		var left := maxf(0.0, deadline - float(Game.time))
		time_txt = "%d s left" % int(round(left))
		prow.add_child(UiTheme.make_label(time_txt, 12, UiTheme.AMBER if left < 120.0 else UiTheme.TEXT_DIM))
	var bar_bg := ColorRect.new()
	bar_bg.custom_minimum_size = Vector2(460, 6)
	bar_bg.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	bar_bg.color = UiTheme.BG_TRACK
	v.add_child(bar_bg)
	var bar := ColorRect.new()
	bar.color = UiTheme.GREEN if frac >= 1.0 else UiTheme.TEAL
	bar.position = Vector2.ZERO
	bar.size = Vector2(460.0 * frac, 6.0)
	bar.custom_minimum_size = Vector2(460.0 * frac, 6.0)
	bar_bg.add_child(bar)
	# Simpler progress bar: ColorRect with fixed width sizing via HBox ratio is avoided; show text bar.
	var bottom := HBoxContainer.new()
	bottom.add_theme_constant_override("separation", 8)
	v.add_child(bottom)
	var hint_txt := _turn_in_hint(m)
	var hint_l := UiTheme.make_label(hint_txt, 12, UiTheme.GREEN if hint_txt.find("Turn in") >= 0 else UiTheme.TEXT_FAINT)
	hint_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bottom.add_child(hint_l)
	var turn := _action_btn("Turn In", "TurnInButton")
	var chk := missions.can_turn_in(str(m.get("id", "")), station)
	turn.disabled = not bool(chk.get("ok", false))
	if not bool(chk.get("ok", false)):
		turn.tooltip_text = str(chk.get("reason", ""))
	turn.pressed.connect(_on_turn_in_pressed.bind(index))
	bottom.add_child(turn)
	var ab := _action_btn("Abandon", "AbandonButton")
	ab.pressed.connect(_on_abandon_pressed.bind(index))
	bottom.add_child(ab)

func _turn_in_hint(m: Dictionary) -> String:
	if str(m.get("state", "active")) == "ready":
		return "Complete — turn in at the board."
	if str(m.get("type", "")) == "deliver":
		var tv: Variant = m.get("target", {})
		var target: Dictionary = tv if tv is Dictionary else {}
		if int(m.get("progress", 0)) >= int(m.get("goal", 1)):
			return "Cargo ready at %s — dock there to turn in." % str(target.get("dest_station_name", "destination"))
		return "Haul the cargo to %s." % str(target.get("dest_station_name", "destination"))
	return "In progress."

func _action_btn(text: String, node_name: String) -> Button:
	var b := Button.new()
	b.name = node_name
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(84, 30)
	b.add_theme_font_size_override("font_size", 13)
	b.add_theme_stylebox_override("normal", UiTheme.button_style(Color(0.095, 0.077, 0.058, 0.94), Color(UiTheme.BORDER.r, UiTheme.BORDER.g, UiTheme.BORDER.b, 0.50), 1, 8.0, 3.0))
	b.add_theme_stylebox_override("hover", UiTheme.button_style(Color(0.22, 0.16, 0.085, 0.98), UiTheme.AMBER, 1, 8.0, 3.0))
	b.add_theme_stylebox_override("disabled", UiTheme.button_style(Color(0.065, 0.053, 0.042, 0.70), Color(0.95, 0.86, 0.70, 0.09), 1, 8.0, 3.0))
	return b

# --- actions ----------------------------------------------------------------------------------

func _on_accept_pressed(index: int) -> void:
	accept_index(index)

func _on_turn_in_pressed(index: int) -> void:
	turn_in_index(index)

func _on_abandon_pressed(index: int) -> void:
	abandon_index(index)

func accept_index(index: int) -> Dictionary:
	if missions == null:
		return {"ok": false, "reason": "No mission manager."}
	_offers = missions.offers_for_station(station)
	if index < 0 or index >= _offers.size():
		status_text = "That contract is no longer on the board."
		status_kind = "warn"
		refresh()
		return {"ok": false, "reason": status_text}
	var offer: Dictionary = _offers[index]
	var res := missions.accept_offer(offer, station)
	if bool(res.get("ok", false)):
		status_text = "Accepted: %s" % str(offer.get("title", "Contract"))
		status_kind = "good"
	else:
		status_text = str(res.get("reason", "Could not accept."))
		status_kind = "warn"
	refresh()
	return res

func turn_in_index(index: int) -> Dictionary:
	if missions == null:
		return {"ok": false, "reason": "No mission manager."}
	_active_list = missions.active.duplicate()
	if index < 0 or index >= _active_list.size():
		status_text = "That contract is no longer active."
		status_kind = "warn"
		refresh()
		return {"ok": false, "reason": status_text}
	var m: Dictionary = _active_list[index]
	var res := missions.turn_in(str(m.get("id", "")), station)
	if bool(res.get("ok", false)):
		status_text = "Contract turned in: +%d cr" % int(res.get("reward", 0))
		status_kind = "good"
	else:
		status_text = str(res.get("reason", "Cannot turn in."))
		status_kind = "warn"
	refresh()
	return res

func abandon_index(index: int) -> Dictionary:
	if missions == null:
		return {"ok": false, "reason": "No mission manager."}
	_active_list = missions.active.duplicate()
	if index < 0 or index >= _active_list.size():
		status_text = "That contract is no longer active."
		status_kind = "warn"
		refresh()
		return {"ok": false, "reason": status_text}
	var m: Dictionary = _active_list[index]
	var res := missions.abandon_mission(str(m.get("id", "")))
	if bool(res.get("ok", false)):
		status_text = "Abandoned: %s" % str(m.get("title", "Contract"))
		status_kind = "warn"
	else:
		status_text = str(res.get("reason", "Could not abandon."))
		status_kind = "warn"
	refresh()
	return res

func offers() -> Array:
	return missions.offers_for_station(station) if missions != null else []

func active_contracts() -> Array:
	return missions.active.duplicate() if missions != null else []

func set_status(text: String, kind: String = "info") -> void:
	status_text = text
	status_kind = kind
	if _status_lbl != null:
		_status_lbl.text = text
		_status_lbl.add_theme_color_override("font_color", UiTheme.kind_color(kind))
