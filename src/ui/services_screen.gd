class_name ServicesScreen
extends Control
## Station hub screen (ScreenManager name "services"). Shows station identity, faction standing
## and credits; buttons jump to the Market and Mission Board screens; tabs for Shipyard (repair +
## blueprint unlocks), Hangar (store/retrieve ships), Crew Office (hire crew) and Bar (rumours +
## local phrase). Esc or Close leaves; pauses the world while open.

signal closed(data: Dictionary)

const SERVICE_LABELS: Dictionary = {
	"shipyard": "Shipyard", "hangar": "Hangar", "crew": "Crew Office", "bar": "Bar",
	"market": "Market", "missions": "Mission Board",
}
const TABS: Array[String] = ["shipyard", "hangar", "crew", "bar"]

var pause_world: bool = true
var station: Variant = null
var services: StationServices = null
var market: MarketManager = null
var missions: MissionManager = null
var language: LanguageManager = null
var inventory: Inventory = null
var tab: String = "shipyard"
var status_text: String = ""
var status_kind: String = "info"

var _opened_frame: int = -1
var _built: bool = false
var _title_lbl: Label = null
var _sub_lbl: Label = null
var _credits_lbl: Label = null
var _status_lbl: Label = null
var _content_box: VBoxContainer = null
var _tab_buttons: Dictionary = {}
var _close_btn: Button = null
var _market_btn: Button = null
var _missions_btn: Button = null

func setup(args: Dictionary) -> void:
	station = args.get("station", null)
	var sv: Variant = args.get("services", null)
	if sv is StationServices:
		services = sv as StationServices
	var mv: Variant = args.get("market", null)
	if mv is MarketManager:
		market = mv as MarketManager
	var miv: Variant = args.get("missions", null)
	if miv is MissionManager:
		missions = miv as MissionManager
	var lv: Variant = args.get("language", null)
	if lv is LanguageManager:
		language = lv as LanguageManager
	if args.has("tab"):
		var t := str(args["tab"])
		if TABS.has(t):
			tab = t

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	theme = UiTheme.make_theme()
	_opened_frame = Engine.get_process_frames()
	if services == null:
		services = _resolve_manager("services") as StationServices
	if market == null:
		market = _resolve_manager("market") as MarketManager
	if missions == null:
		missions = _resolve_manager("missions") as MissionManager
	if language == null:
		language = _resolve_manager("language") as LanguageManager
	if inventory == null:
		inventory = Inventory.current()
	if station == null:
		station = _default_station()
	_choose_default_tab()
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

func _choose_default_tab() -> void:
	if services == null:
		return
	if services.has_service(station, tab):
		return
	for t: String in TABS:
		if services.has_service(station, t):
			tab = t
			return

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
	panel.custom_minimum_size = Vector2(1180, 780)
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
	_title_lbl = UiTheme.make_label("STATION SERVICES", 30, UiTheme.AMBER)
	title_col.add_child(_title_lbl)
	_sub_lbl = UiTheme.make_label("", 14, UiTheme.TEXT_DIM)
	title_col.add_child(_sub_lbl)
	_credits_lbl = UiTheme.make_label("CREDITS 0 cr", 20, UiTheme.AMBER)
	_credits_lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(_credits_lbl)
	_close_btn = UiTheme.make_button("Leave  (Esc)", false)
	_close_btn.custom_minimum_size = Vector2(160, 44)
	_close_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_close_btn.pressed.connect(_close)
	head.add_child(_close_btn)
	# Navigation row: Market / Mission Board + service tabs.
	var nav := HBoxContainer.new()
	nav.add_theme_constant_override("separation", 8)
	col.add_child(nav)
	var market_btn := UiTheme.make_button("Market", true)
	market_btn.name = "OpenMarketButton"
	market_btn.custom_minimum_size = Vector2(150, 38)
	market_btn.add_theme_font_size_override("font_size", 15)
	market_btn.pressed.connect(_on_open_market)
	nav.add_child(market_btn)
	_market_btn = market_btn
	var missions_btn := UiTheme.make_button("Mission Board", true)
	missions_btn.name = "OpenMissionsButton"
	missions_btn.custom_minimum_size = Vector2(170, 38)
	missions_btn.add_theme_font_size_override("font_size", 15)
	missions_btn.pressed.connect(_on_open_missions)
	nav.add_child(missions_btn)
	_missions_btn = missions_btn
	var sep := Control.new()
	sep.custom_minimum_size = Vector2(16, 1)
	nav.add_child(sep)
	for t: String in TABS:
		var b := UiTheme.make_button(str(SERVICE_LABELS.get(t, t)), false)
		b.custom_minimum_size = Vector2(132, 38)
		b.add_theme_font_size_override("font_size", 14)
		b.alignment = HORIZONTAL_ALIGNMENT_CENTER
		b.pressed.connect(_on_tab_pressed.bind(t))
		nav.add_child(b)
		_tab_buttons[t] = b
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	col.add_child(scroll)
	_content_box = VBoxContainer.new()
	_content_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content_box.add_theme_constant_override("separation", 8)
	scroll.add_child(_content_box)
	_status_lbl = UiTheme.make_label("", 14, UiTheme.TEXT_DIM)
	col.add_child(_status_lbl)

func _clear_content() -> void:
	for ch: Node in _content_box.get_children():
		_content_box.remove_child(ch)
		ch.queue_free()

func _card() -> PanelContainer:
	var card := PanelContainer.new()
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.add_theme_stylebox_override("panel", UiTheme.panel_style(Color(0.114, 0.092, 0.067, 0.82), Color(UiTheme.BORDER.r, UiTheme.BORDER.g, UiTheme.BORDER.b, 0.28), 1, 1))
	return card

func _pad(parent: Control, m: int = 12) -> MarginContainer:
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", m)
	margin.add_theme_constant_override("margin_right", m)
	margin.add_theme_constant_override("margin_top", m - 2)
	margin.add_theme_constant_override("margin_bottom", m - 2)
	parent.add_child(margin)
	return margin

func _action_btn(text: String, node_name: String) -> Button:
	var b := Button.new()
	b.name = node_name
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(118, 32)
	b.add_theme_font_size_override("font_size", 14)
	b.add_theme_stylebox_override("normal", UiTheme.button_style(Color(0.095, 0.077, 0.058, 0.94), Color(UiTheme.BORDER.r, UiTheme.BORDER.g, UiTheme.BORDER.b, 0.50), 1, 10.0, 4.0))
	b.add_theme_stylebox_override("hover", UiTheme.button_style(Color(0.22, 0.16, 0.085, 0.98), UiTheme.AMBER, 1, 10.0, 4.0))
	b.add_theme_stylebox_override("disabled", UiTheme.button_style(Color(0.065, 0.053, 0.042, 0.70), Color(0.95, 0.86, 0.70, 0.09), 1, 10.0, 4.0))
	return b

# --- refresh ----------------------------------------------------------------------------------

func refresh() -> void:
	if not _built or services == null:
		return
	var info := Factions.station_info(station)
	var rep_mgr: ReputationManager = services._rep()
	_title_lbl.text = "STATION SERVICES  ·  %s" % str(info.get("name", "Station"))
	var stance := "Neutral"
	var rep_v := 0
	if rep_mgr != null:
		stance = rep_mgr.standing(str(info.get("faction", "none")))
		rep_v = rep_mgr.rep(str(info.get("faction", "none")))
	var svc_list: Array = info.get("services", [])
	var svc_names: Array[String] = []
	for s_v: Variant in svc_list:
		svc_names.append(str(SERVICE_LABELS.get(str(s_v), str(s_v).capitalize())))
	_sub_lbl.text = "%s  ·  %s  ·  Standing: %s (%+d)  ·  Services: %s" % [
		Factions.display_name(str(info.get("faction", "none"))),
		str((DB.table("economies") as Dictionary).get(str(info.get("economy", "frontier")), {}).get("name", str(info.get("economy", "frontier")).capitalize())) if DB.table("economies") is Dictionary else str(info.get("economy", "frontier")),
		stance, rep_v, ", ".join(svc_names) if not svc_names.is_empty() else "none",
	]
	_credits_lbl.text = "CREDITS  %d cr" % (inventory.credits if inventory != null else 0)
	if _market_btn != null:
		_market_btn.visible = services.has_service(station, "market")
	if _missions_btn != null:
		_missions_btn.visible = services.has_service(station, "missions")
	for t_v: Variant in _tab_buttons:
		var tb: Button = _tab_buttons[t_v] as Button
		if tb == null:
			continue
		var t := str(t_v)
		tb.visible = services.has_service(station, t)
		tb.add_theme_color_override("font_color", UiTheme.AMBER if t == tab else UiTheme.TEXT)
	_clear_content()
	match tab:
		"shipyard":
			_build_shipyard()
		"hangar":
			_build_hangar()
		"crew":
			_build_crew()
		"bar":
			_build_bar()
		_:
			_content_box.add_child(UiTheme.make_label("This station offers the Market and Mission Board above.", 15, UiTheme.TEXT_DIM))
	if status_text != "":
		_status_lbl.text = status_text
		_status_lbl.add_theme_color_override("font_color", UiTheme.kind_color(status_kind))
	else:
		_status_lbl.text = "Market and contracts open in their own screens. Services here use your shared credits."

func _build_shipyard() -> void:
	if not services.has_service(station, "shipyard"):
		_content_box.add_child(UiTheme.make_label("This station has no shipyard.", 15, UiTheme.TEXT_FAINT))
		return
	var player := Game.player as Player
	var vessel: Vessel = null
	if player != null and is_instance_valid(player) and player.vessel != null and is_instance_valid(player.vessel):
		vessel = player.vessel
	var repair_card := _card()
	_content_box.add_child(repair_card)
	var rv := VBoxContainer.new()
	_pad(repair_card).add_child(rv)
	rv.add_child(UiTheme.make_section_label("HULL REPAIR & REFUEL", 13, UiTheme.AMBER))
	var q := services.repair_quote(station, vessel)
	if vessel == null:
		rv.add_child(UiTheme.make_label("No ship docked.", 14, UiTheme.TEXT_DIM))
	else:
		var line := HBoxContainer.new()
		line.add_theme_constant_override("separation", 12)
		rv.add_child(line)
		var qtxt := "Hull missing %.0f hp · fuel missing %.0f · cost %d cr" % [float(q.get("missing_hp", 0.0)), float(q.get("missing_fuel", 0.0)), int(q.get("cost", 0))]
		if int(q.get("cost", 0)) <= 0:
			qtxt = "Hull and fuel tanks are in perfect repair."
		var ql := UiTheme.make_label(qtxt, 14, UiTheme.TEXT)
		ql.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		line.add_child(ql)
		var rbtn := _action_btn("Repair", "RepairButton")
		rbtn.disabled = int(q.get("cost", 0)) <= 0 or not bool(q.get("can_afford", false))
		rbtn.pressed.connect(_do_repair)
		line.add_child(rbtn)
	# Blueprints
	var bps := services.blueprints_for_sale(station)
	var hdr := UiTheme.make_label("SHIPYARD BLUEPRINTS  ·  %d locked" % bps.size(), 13, UiTheme.AMBER)
	_content_box.add_child(hdr)
	if bps.is_empty():
		_content_box.add_child(UiTheme.make_label("Every blueprint is already unlocked.", 14, UiTheme.TEXT_FAINT))
		return
	var shown := 0
	for bp_v: Variant in bps:
		if shown >= 40:
			break
		var bp: Dictionary = bp_v as Dictionary
		var card := _card()
		_content_box.add_child(card)
		var hb := HBoxContainer.new()
		hb.add_theme_constant_override("separation", 10)
		_pad(card, 10).add_child(hb)
		var tier_l := UiTheme.make_label("T%d" % int(bp.get("tier", 1)), 11, UiTheme.TEXT_FAINT)
		tier_l.custom_minimum_size = Vector2(28, 28)
		hb.add_child(tier_l)
		var nm := UiTheme.make_label(str(bp.get("name", bp.get("id", ""))), 15, UiTheme.TEXT)
		nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		hb.add_child(nm)
		var cost := int(bp.get("cost", 0))
		hb.add_child(UiTheme.make_label("%d cr" % cost, 15, UiTheme.AMBER))
		var ub := _action_btn("Unlock", "UnlockButton")
		ub.disabled = inventory == null or inventory.credits < cost
		ub.pressed.connect(_do_buy_blueprint.bind(str(bp.get("id", ""))))
		hb.add_child(ub)
		shown += 1

func _build_hangar() -> void:
	if not services.has_service(station, "hangar"):
		_content_box.add_child(UiTheme.make_label("This station has no hangar service.", 15, UiTheme.TEXT_FAINT))
		return
	var store_card := _card()
	_content_box.add_child(store_card)
	var sv := VBoxContainer.new()
	_pad(store_card).add_child(sv)
	sv.add_child(UiTheme.make_label("HANGAR  ·  STORE OR RETRIEVE OWNED SHIPS", 13, UiTheme.AMBER))
	var txt := "Store the active ship's hull blueprint in the hangar (cargo transfers to your bank) and fly a Hangar Skiff until you retrieve it."
	var sl := UiTheme.make_label(txt, 14, UiTheme.TEXT_DIM)
	sl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sv.add_child(sl)
	var sbtn := _action_btn("Store Current Ship", "StoreShipButton")
	sbtn.pressed.connect(_do_store_ship)
	sv.add_child(sbtn)
	var ships := services.hangar_ships(station)
	_content_box.add_child(UiTheme.make_label("STORED SHIPS  ·  %d / %d" % [ships.size(), StationServices.HANGAR_MAX], 13, UiTheme.AMBER))
	if ships.is_empty():
		_content_box.add_child(UiTheme.make_label("No ships stored at this station.", 14, UiTheme.TEXT_FAINT))
		return
	for i in ships.size():
		var rec: Dictionary = ships[i]
		var card := _card()
		_content_box.add_child(card)
		var hb := HBoxContainer.new()
		hb.add_theme_constant_override("separation", 10)
		_pad(card, 10).add_child(hb)
		var nm := UiTheme.make_label(str(rec.get("name", "Ship")), 15, UiTheme.TEXT)
		nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		hb.add_child(nm)
		var rb := _action_btn("Retrieve", "RetrieveButton")
		rb.pressed.connect(_do_retrieve.bind(i))
		hb.add_child(rb)

func _ship_crew_mgr() -> ShipCrew:
	if Game.has_meta("ship_crew"):
		var sc_v: Variant = Game.get_meta("ship_crew")
		if sc_v is ShipCrew and is_instance_valid(sc_v):
			return sc_v as ShipCrew
	return null

func _build_crew() -> void:
	# Ship Specialists: named crew who live aboard YOUR ship and grant perks (Pilot autopilot,
	# Gunner auto-fire, Engineer repairs, Medic healing, Scavenger salvage). Available at every
	# station so the onboarding crew lesson never depends on a station's service roll.
	var sc := _ship_crew_mgr()
	if sc != null:
		var hired_n := sc.assigned_list().size()
		_content_box.add_child(UiTheme.make_label("SHIP SPECIALISTS  ·  %d / %d aboard" % [hired_n, sc.role_ids().size()], 13, UiTheme.AMBER))
		var blurb := UiTheme.make_label("Specialists live inside your ship, stand at their posts and grant perks. Hire one of each role for the full crew.", 13, UiTheme.TEXT_DIM)
		blurb.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_content_box.add_child(blurb)
		for rid: String in sc.role_ids():
			var info := sc.role_info(rid)
			var has := sc.has_role(rid)
			var card := _card()
			_content_box.add_child(card)
			var hb := HBoxContainer.new()
			hb.add_theme_constant_override("separation", 10)
			_pad(card, 10).add_child(hb)
			var col := VBoxContainer.new()
			col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			col.add_theme_constant_override("separation", 2)
			hb.add_child(col)
			var title_txt := str(info.get("title", rid.capitalize()))
			var nm_txt := str(sc.member(rid).get("name", "")) if has else ""
			var head := "%s  —  %s" % [title_txt, nm_txt] if has else title_txt
			col.add_child(UiTheme.make_label(head, 15, UiTheme.TEXT))
			var sum_lbl := UiTheme.make_label(str(info.get("summary", "")), 12, UiTheme.TEXT_DIM)
			sum_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			col.add_child(sum_lbl)
			var cost := sc.role_cost(rid)
			hb.add_child(UiTheme.make_label("Aboard" if has else "%d cr" % cost, 15, UiTheme.TEAL if has else UiTheme.AMBER))
			if not has:
				var btn := _action_btn("Hire", "HireSpecialist_" + rid)
				btn.disabled = inventory == null or (inventory.credits < cost and not Game.is_creative())
				btn.pressed.connect(_do_hire_specialist.bind(rid))
				hb.add_child(btn)
		_content_box.add_child(UiTheme.make_label("STATION CREW OFFICE  ·  FLEET DECKHANDS", 13, UiTheme.AMBER))
	if not services.has_service(station, "crew"):
		_content_box.add_child(UiTheme.make_label("This station has no crew office.", 15, UiTheme.TEXT_FAINT))
		return
	var roster := services.crew_roster()
	var head_txt := "CREW ROSTER  ·  %d / %d hired" % [roster.size(), StationServices.CREW_MAX]
	_content_box.add_child(UiTheme.make_label(head_txt, 13, UiTheme.AMBER))
	if not roster.is_empty():
		var names: Array[String] = []
		for c_v: Variant in roster:
			if c_v is Dictionary:
				names.append("%s (%s)" % [str((c_v as Dictionary).get("name", "Crew")), str((c_v as Dictionary).get("role", "Crew"))])
		var rl := UiTheme.make_label(", ".join(names), 13, UiTheme.TEXT_DIM)
		rl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_content_box.add_child(rl)
	_content_box.add_child(UiTheme.make_label("APPLICANTS", 13, UiTheme.AMBER))
	var apps := services.crew_applicants(station)
	for a_v: Variant in apps:
		var app: Dictionary = a_v as Dictionary
		var card := _card()
		_content_box.add_child(card)
		var hb := HBoxContainer.new()
		hb.add_theme_constant_override("separation", 10)
		_pad(card, 10).add_child(hb)
		var nm := UiTheme.make_label("%s  ·  %s" % [str(app.get("name", "Crew")), str(app.get("role", "Deckhand"))], 15, UiTheme.TEXT)
		nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		hb.add_child(nm)
		var cost := int(app.get("cost", 100))
		hb.add_child(UiTheme.make_label("%d cr" % cost, 15, UiTheme.AMBER))
		var hb_btn := _action_btn("Hire", "HireButton")
		hb_btn.disabled = inventory == null or inventory.credits < cost or roster.size() >= StationServices.CREW_MAX
		hb_btn.pressed.connect(_do_hire.bind(int(app.get("index", 0))))
		hb.add_child(hb_btn)

func _build_bar() -> void:
	if not services.has_service(station, "bar"):
		_content_box.add_child(UiTheme.make_label("This station has no bar.", 15, UiTheme.TEXT_FAINT))
		return
	_content_box.add_child(UiTheme.make_label("BAR  ·  RUMOURS & PHRASES", 13, UiTheme.AMBER))
	for rumor: String in services.bar_rumors(station):
		var card := _card()
		_content_box.add_child(card)
		var l := UiTheme.make_label("“%s”" % rumor, 15, UiTheme.TEXT)
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_pad(card, 10).add_child(l)
	var phrase_card := _card()
	_content_box.add_child(phrase_card)
	var pv := VBoxContainer.new()
	_pad(phrase_card).add_child(pv)
	pv.add_child(UiTheme.make_label("LANGUAGE LESSON", 12, UiTheme.TEAL))
	var faction := str(Factions.station_info(station).get("faction", "none"))
	var species := Factions.species_for(faction)
	if species == "":
		species = "meridian"
	var lang_name := species.capitalize()
	if language != null:
		lang_name = language.language_name(species)
		pv.add_child(UiTheme.make_label("A dock linguist will teach one %s word for %d cr." % [lang_name, StationServices.PHRASE_COST], 14, UiTheme.TEXT_DIM))
	else:
		pv.add_child(UiTheme.make_label("No linguist is available.", 14, UiTheme.TEXT_DIM))
	var pb := _action_btn("Buy Phrase  (%d cr)" % StationServices.PHRASE_COST, "BuyPhraseButton")
	pb.disabled = inventory == null or inventory.credits < StationServices.PHRASE_COST
	pb.pressed.connect(_do_buy_phrase)
	pv.add_child(pb)

# --- actions ----------------------------------------------------------------------------------

func _feature_locked(feature: String, label: String) -> bool:
	if not Game.has_meta("tutorial"):
		return false
	var tv: Variant = Game.get_meta("tutorial")
	if tv == null or not is_instance_valid(tv) or not (tv as Object).has_method("feature_unlocked"):
		return false
	if bool((tv as Object).call("feature_unlocked", feature)):
		return false
	status_text = "%s unlocks later in the Guild onboarding." % label
	status_kind = "warn"
	refresh()
	return true

func _on_open_market() -> void:
	if _feature_locked("market", "The market"):
		return
	if Game.ui == null or not is_instance_valid(Game.ui) or not (Game.ui is ScreenManager):
		return
	(Game.ui as ScreenManager).open("market", {"station": station, "market": market, "inventory": inventory})

func _on_open_missions() -> void:
	if _feature_locked("missions", "The mission board"):
		return
	if Game.ui == null or not is_instance_valid(Game.ui) or not (Game.ui is ScreenManager):
		return
	(Game.ui as ScreenManager).open("missions", {"station": station, "missions": missions, "inventory": inventory})

func _on_tab_pressed(t: String) -> void:
	open_tab(t)

func open_tab(t: String) -> void:
	if not TABS.has(t):
		return
	tab = t
	refresh()

func _do_repair() -> void:
	if services == null:
		return
	var player := Game.player as Player
	var vessel: Vessel = player.vessel if (player != null and is_instance_valid(player) and player.vessel != null and is_instance_valid(player.vessel)) else null
	var res := services.repair_ship(station, vessel)
	_set_result(res, "Ship repaired and refuelled.", "Repair failed.")
	refresh()

func _do_buy_blueprint(part_id: String) -> void:
	if services == null:
		return
	var res := services.buy_blueprint(station, part_id)
	_set_result(res, "Blueprint unlocked.", "Unlock failed.")
	refresh()

func _do_store_ship() -> void:
	if services == null:
		return
	var res := services.store_current_ship(station)
	_set_result(res, "Ship stored.", "Could not store ship.")
	refresh()

func _do_retrieve(index: int) -> void:
	if services == null:
		return
	var res := services.retrieve_ship(station, index)
	_set_result(res, "Ship retrieved.", "Could not retrieve ship.")
	refresh()

func _do_hire(index: int) -> void:
	if services == null:
		return
	var res := services.hire_crew(station, index)
	_set_result(res, "Crew hired.", "Could not hire crew.")
	refresh()

func _do_hire_specialist(role_id: String) -> void:
	var sc := _ship_crew_mgr()
	if sc == null:
		return
	var cost := sc.role_cost(role_id)
	if sc.hire_role(role_id, inventory):
		status_text = "Hired %s — %s" % [sc.role_title(role_id), str(sc.role_info(role_id).get("perk", ""))]
		status_kind = "good"
	else:
		status_text = "Need %d credits to hire a %s." % [cost, sc.role_title(role_id)]
		status_kind = "warn"
	refresh()

func _do_buy_phrase() -> void:
	if services == null:
		return
	var res := services.buy_phrase(station)
	_set_result(res, "Phrase learned.", "Could not buy a phrase.")
	if bool(res.get("ok", false)):
		status_text = "Learned %s: %s = %s" % [str(res.get("species", "")).capitalize(), str(res.get("word", "")), str(res.get("english", ""))]
		status_kind = "good"
	refresh()

func _set_result(res: Dictionary, ok_text: String, fail_text: String) -> void:
	if bool(res.get("ok", false)):
		status_text = ok_text if str(res.get("reason", "")) == "" else str(res.get("reason", ok_text))
		status_kind = "good"
	else:
		status_text = str(res.get("reason", fail_text))
		status_kind = "warn"
