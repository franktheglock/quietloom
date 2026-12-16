class_name MarketScreen
extends Control
## Station market screen (ScreenManager name "market"). Buy/sell resources, ammo, consumables,
## fuel and refined parts at the station; shows credits, stock, prices, trend and reputation
## standing. Trades go through MarketManager -> shared Inventory wallet/bank; reputation shifts
## slightly. Esc or Close leaves. Pauses the world while open.

signal closed(data: Dictionary)

const CAT_FILTERS: Array[String] = ["all", "raw", "refined", "ammo", "consumable", "artifact"]
const CAT_LABELS: Dictionary = {
	"all": "All Goods", "raw": "Raw", "refined": "Refined", "ammo": "Ammo",
	"consumable": "Consumables", "artifact": "Artifacts",
}

var pause_world: bool = true
var station: Variant = null
var market: MarketManager = null
var inventory: Inventory = null
var category: String = "all"
var status_text: String = ""
var status_kind: String = "info"

var _opened_frame: int = -1
var _built: bool = false
var _title_lbl: Label = null
var _sub_lbl: Label = null
var _standing_lbl: Label = null
var _credits_lbl: Label = null
var _access_lbl: Label = null
var _status_lbl: Label = null
var _rows_box: VBoxContainer = null
var _cat_buttons: Dictionary = {}
var _row_records: Array = []
var _close_btn: Button = null

func setup(args: Dictionary) -> void:
	station = args.get("station", null)
	var mv: Variant = args.get("market", null)
	if mv is MarketManager:
		market = mv as MarketManager
	var iv: Variant = args.get("inventory", null)
	if iv is Inventory:
		inventory = iv as Inventory
	if args.has("category"):
		var c := str(args["category"])
		if CAT_FILTERS.has(c):
			category = c

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	theme = UiTheme.make_theme()
	_opened_frame = Engine.get_process_frames()
	if market == null:
		market = _resolve_manager("market") as MarketManager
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
	panel.custom_minimum_size = Vector2(1220, 780)
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.add_theme_stylebox_override("panel", UiTheme.panel_style(UiTheme.BG_PANEL_SOLID, UiTheme.BORDER, 14, 1))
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
	# Header
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 14)
	col.add_child(head)
	var title_col := VBoxContainer.new()
	title_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_col.add_theme_constant_override("separation", 2)
	head.add_child(title_col)
	_title_lbl = UiTheme.make_label("STATION MARKET", 30, UiTheme.TEAL)
	title_col.add_child(_title_lbl)
	_sub_lbl = UiTheme.make_label("", 14, UiTheme.TEXT_DIM)
	title_col.add_child(_sub_lbl)
	var right_col := VBoxContainer.new()
	right_col.add_theme_constant_override("separation", 4)
	head.add_child(right_col)
	_credits_lbl = UiTheme.make_label("CREDITS 0 cr", 20, UiTheme.FOCUS_RING)
	_credits_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	right_col.add_child(_credits_lbl)
	_standing_lbl = UiTheme.make_label("", 13, UiTheme.TEXT_DIM)
	_standing_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	right_col.add_child(_standing_lbl)
	_close_btn = UiTheme.make_button("Close  (Esc)", false)
	_close_btn.custom_minimum_size = Vector2(150, 44)
	_close_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_close_btn.pressed.connect(_close)
	head.add_child(_close_btn)
	# Economy / access line
	var info_row := HBoxContainer.new()
	info_row.add_theme_constant_override("separation", 10)
	col.add_child(info_row)
	_access_lbl = UiTheme.make_label("", 13, UiTheme.TEXT_DIM)
	_access_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info_row.add_child(_access_lbl)
	# Category filters
	var cats := HBoxContainer.new()
	cats.add_theme_constant_override("separation", 8)
	col.add_child(cats)
	for c: String in CAT_FILTERS:
		var b := UiTheme.make_button(str(CAT_LABELS.get(c, c)), false)
		b.custom_minimum_size = Vector2(112, 36)
		b.add_theme_font_size_override("font_size", 14)
		b.alignment = HORIZONTAL_ALIGNMENT_CENTER
		b.pressed.connect(_on_cat_pressed.bind(c))
		cats.add_child(b)
		_cat_buttons[c] = b
	# Column header
	var hdr := HBoxContainer.new()
	hdr.add_theme_constant_override("separation", 8)
	col.add_child(hdr)
	_col_header(hdr, "GOOD", 330)
	_col_header(hdr, "STOCK", 76)
	_col_header(hdr, "TREND", 88)
	_col_header(hdr, "BUY", 92)
	_col_header(hdr, "SELL", 92)
	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(236, 1)
	hdr.add_child(spacer)
	# Scroll list
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	col.add_child(scroll)
	_rows_box = VBoxContainer.new()
	_rows_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_rows_box.add_theme_constant_override("separation", 6)
	scroll.add_child(_rows_box)
	_status_lbl = UiTheme.make_label("", 14, UiTheme.TEXT_DIM)
	col.add_child(_status_lbl)

func _col_header(parent: HBoxContainer, text: String, width: float) -> void:
	var l := UiTheme.make_label(text, 12, UiTheme.TEXT_FAINT)
	l.custom_minimum_size = Vector2(width, 20)
	parent.add_child(l)

# --- refresh / actions ------------------------------------------------------------------------

func refresh() -> void:
	if _rows_box == null or market == null:
		return
	var info := Factions.station_info(station)
	var view := market.market_view(station)
	var info2: Dictionary = view.get("station", info)
	_title_lbl.text = "STATION MARKET  ·  %s" % str(info2.get("name", "Station"))
	_sub_lbl.text = "%s  ·  %s  ·  %s" % [
		str(view.get("faction_name", "Unclaimed")),
		str(view.get("economy_name", "Frontier")),
		str(view.get("economy_desc", "")),
	]
	var stance := str(view.get("standing", "Neutral"))
	var rv := int(view.get("rep", 0))
	_standing_lbl.text = "%s standing: %s (%+d)" % [str(view.get("faction_name", "Faction")), stance, rv]
	if inventory == null:
		inventory = Inventory.current()
	_credits_lbl.text = "CREDITS  %d cr" % (inventory.credits if inventory != null else 0)
	var access: Dictionary = view.get("access", {})
	var can_trade := bool(access.get("trade_allowed", true))
	if not can_trade:
		_access_lbl.text = str(access.get("reason", "Trade refused."))
		_access_lbl.add_theme_color_override("font_color", UiTheme.AMBER)
	else:
		_access_lbl.text = "Economy prices apply; standing shifts buy/sell rates. Trades shift stock, demand and reputation slightly."
		_access_lbl.add_theme_color_override("font_color", UiTheme.TEXT_DIM)
	for c_v: Variant in _cat_buttons:
		var b: Button = _cat_buttons[c_v] as Button
		if b != null:
			b.add_theme_color_override("font_color", UiTheme.TEAL if str(c_v) == category else UiTheme.TEXT)
	for ch: Node in _rows_box.get_children():
		ch.queue_free()
	_row_records.clear()
	var items: Array = view.get("items", [])
	var shown := 0
	for item_v: Variant in items:
		if not (item_v is Dictionary):
			continue
		var rec: Dictionary = item_v
		if category != "all" and str(rec.get("cat", "")) != category:
			continue
		_add_row(rec, can_trade)
		shown += 1
	if shown == 0:
		var none := UiTheme.make_label("No goods in this category at this station.", 15, UiTheme.TEXT_FAINT)
		none.custom_minimum_size = Vector2(0, 46)
		_rows_box.add_child(none)
	if status_text != "":
		_status_lbl.text = status_text
		_status_lbl.add_theme_color_override("font_color", UiTheme.kind_color(status_kind))
	else:
		_status_lbl.text = "Buy with credits or sell from your Inventory bank.  %d goods listed." % shown

func _add_row(rec: Dictionary, can_trade: bool) -> void:
	var id := str(rec.get("id", ""))
	var row := PanelContainer.new()
	row.name = "Row_" + id
	row.add_theme_stylebox_override("panel", UiTheme.panel_style(Color(0.035, 0.060, 0.080, 0.78), Color(UiTheme.BORDER.r, UiTheme.BORDER.g, UiTheme.BORDER.b, 0.22), 6, 1))
	_rows_box.add_child(row)
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 8)
	row.add_child(hb)
	var name_l := UiTheme.make_label(str(rec.get("name", id)), 15, UiTheme.TEXT)
	name_l.custom_minimum_size = Vector2(330, 30)
	hb.add_child(name_l)
	var cat := str(rec.get("cat", "other"))
	# Put category + description on the tooltip to keep the columns aligned.
	name_l.tooltip_text = "%s · %s" % [str(rec.get("desc", "")), cat.capitalize()]
	var stock_l := UiTheme.make_label(str(int(rec.get("stock", 0))), 14, UiTheme.TEXT if int(rec.get("stock", 0)) > 0 else UiTheme.RED)
	stock_l.custom_minimum_size = Vector2(76, 30)
	hb.add_child(stock_l)
	var trend := str(rec.get("trend", "flat"))
	var pct := int(rec.get("trend_pct", 0))
	var t_txt := "—  0%"
	var t_col := UiTheme.TEXT_DIM
	if trend == "up":
		t_txt = "▲  +%d%%" % absi(pct)
		t_col = UiTheme.AMBER
	elif trend == "down":
		t_txt = "▼  %d%%" % pct
		t_col = UiTheme.GREEN
	var trend_l := UiTheme.make_label(t_txt, 13, t_col)
	trend_l.custom_minimum_size = Vector2(88, 30)
	hb.add_child(trend_l)
	var buy_l := UiTheme.make_label("%d cr" % int(rec.get("buy_price", 0)), 15, UiTheme.FOCUS_RING)
	buy_l.custom_minimum_size = Vector2(92, 30)
	hb.add_child(buy_l)
	var sell_l := UiTheme.make_label("%d cr" % int(rec.get("sell_price", 0)), 15, UiTheme.GREEN)
	sell_l.custom_minimum_size = Vector2(92, 30)
	hb.add_child(sell_l)
	var btns := HBoxContainer.new()
	btns.add_theme_constant_override("separation", 4)
	hb.add_child(btns)
	var credits := inventory.credits if inventory != null else 0
	var stock := int(rec.get("stock", 0))
	var bp := int(rec.get("buy_price", 0))
	var b1 := _small_btn("Buy 1", "BuyButton")
	b1.disabled = not can_trade or stock < 1 or credits < bp
	b1.pressed.connect(_on_buy.bind(id, 1))
	btns.add_child(b1)
	var b5 := _small_btn("Buy 5", "Buy5Button")
	b5.disabled = not can_trade or stock < 5 or credits < bp * 5
	b5.pressed.connect(_on_buy.bind(id, 5))
	btns.add_child(b5)
	var have := inventory.count(id) if inventory != null else 0
	var s1 := _small_btn("Sell 1", "SellButton")
	s1.disabled = not can_trade or have < 1
	s1.pressed.connect(_on_sell.bind(id, 1))
	btns.add_child(s1)
	var s5 := _small_btn("Sell 5", "Sell5Button")
	s5.disabled = not can_trade or have < 5
	s5.pressed.connect(_on_sell.bind(id, 5))
	btns.add_child(s5)
	_row_records.append(rec)

func _small_btn(text: String, node_name: String) -> Button:
	var b := Button.new()
	b.name = node_name
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(56, 28)
	b.add_theme_font_size_override("font_size", 12)
	b.add_theme_stylebox_override("normal", UiTheme.button_style(Color(0.06, 0.14, 0.16, 0.95), Color(UiTheme.TEAL.r, UiTheme.TEAL.g, UiTheme.TEAL.b, 0.50), 1, 4.0, 2.0))
	b.add_theme_stylebox_override("hover", UiTheme.button_style(Color(0.08, 0.22, 0.24, 0.98), UiTheme.TEAL, 1, 4.0, 2.0))
	b.add_theme_stylebox_override("disabled", UiTheme.button_style(Color(0.05, 0.07, 0.09, 0.6), Color(1, 1, 1, 0.08), 1, 4.0, 2.0))
	return b

func _on_cat_pressed(cat: String) -> void:
	set_category(cat)

func set_category(cat: String) -> void:
	if not CAT_FILTERS.has(cat):
		return
	category = cat
	refresh()

func row_count() -> int:
	return _row_records.size()

func visible_rows() -> Array:
	return _row_records.duplicate(true)

func _on_buy(item_id: String, qty: int) -> void:
	var res := buy_item(item_id, qty)
	refresh()

func _on_sell(item_id: String, qty: int) -> void:
	var res := sell_item(item_id, qty)
	refresh()

## Programmatic trade hooks used by buttons and tests. Return the MarketManager result.
func buy_item(item_id: String, qty: int = 1) -> Dictionary:
	if market == null:
		return {"ok": false, "reason": "No market."}
	var res := market.buy(station, item_id, qty)
	if bool(res.get("ok", false)):
		status_text = "Bought %d × %s for %d cr." % [int(res.get("qty", qty)), str(DB.res(item_id).get("name", item_id)), int(res.get("total", 0))]
		status_kind = "good"
	else:
		status_text = str(res.get("reason", "Trade failed."))
		status_kind = "warn"
	return res

func sell_item(item_id: String, qty: int = 1) -> Dictionary:
	if market == null:
		return {"ok": false, "reason": "No market."}
	var res := market.sell(station, item_id, qty)
	if bool(res.get("ok", false)):
		status_text = "Sold %d × %s for %d cr." % [int(res.get("qty", qty)), str(DB.res(item_id).get("name", item_id)), int(res.get("total", 0))]
		status_kind = "good"
	else:
		status_text = str(res.get("reason", "Trade failed."))
		status_kind = "warn"
	return res
