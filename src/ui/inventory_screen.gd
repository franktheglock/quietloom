class_name InventoryScreen
extends Control
## Shared Inventory screen, registered with ScreenManager as "inventory" (pause_world).
## Tabs: Resources (owned resources grouped by category, consumable Use buttons), Craft (recipes
## by category with have/need colouring, Craft x1 / x5 / All), Upgrades (gear levels, pips, costs,
## Buy) and Blueprints (parts locked/unlocked with sprite icons and Unlock cost). Header shows
## credits, bank total, ship cargo and a Transfer ship cargo button; search box filters the tab.
## Custom-drawn and node-light: rows are rebuilt on interaction only and only visible rows are
## drawn, so 400 bank entries open in a few milliseconds. I / Esc close.

signal closed()

const TABS: Array[String] = ["resources", "craft", "upgrades", "blueprints"]
const TAB_LABELS: Dictionary = {
	"resources": "Resources", "craft": "Craft", "upgrades": "Upgrades", "blueprints": "Blueprints",
}
const CAT_ORDER: Array[String] = ["raw", "refined", "component", "ammo", "consumable", "artifact"]
const CAT_LABELS: Dictionary = {
	"raw": "RAW MATERIALS", "refined": "REFINED", "component": "COMPONENTS",
	"ammo": "AMMUNITION", "consumable": "CONSUMABLES", "artifact": "ARTIFACTS", "other": "OTHER",
}
const CRAFT_FILTERS: Array[String] = ["all", "refine", "component", "ammo", "consumable"]
const CRAFT_FILTER_LABELS: Dictionary = {
	"all": "All", "refine": "Refine", "component": "Components", "ammo": "Ammo", "consumable": "Consumables",
}
const USABLE: Array[String] = ["medkit", "oxygen_can", "hazard_cell"]
const ROW_CRAFT_H := 90.0
const ROW_UPGRADE_H := 96.0
const ROW_PART_H := 58.0
const CARD_H := 66.0
const CARD_GAP := 10.0
const CHIP_H := 34.0

## Content area child so rows are clipped cleanly under the header / tabs / footer.
class ContentCanvas extends Control:
	var host: Control = null
	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		clip_contents = true
	func _draw() -> void:
		if host != null:
			host.call("draw_content", self)

var pause_world: bool = true
var inventory: Inventory = null
var tab: String = "resources"
var craft_cat: String = "all"
var query: String = ""
var scroll: float = 0.0

var _args: Dictionary = {}
var _opened_frame: int = -1
var _closing: bool = false
var _syncing_search: bool = false
var _font: Font = null
var _search: LineEdit = null
var _content: ContentCanvas = null
var _sb_panel: StyleBoxFlat = null
var _sb_header: StyleBoxFlat = null
var _sb_row: StyleBoxFlat = null
var _sb_row_hover: StyleBoxFlat = null
var _sb_tab: StyleBoxFlat = null
var _sb_tab_sel: StyleBoxFlat = null
var _sb_btn: StyleBoxFlat = null
var _sb_btn_disabled: StyleBoxFlat = null
var _sb_btn_primary: StyleBoxFlat = null
var _sb_chip: StyleBoxFlat = null
var _sb_chip_sel: StyleBoxFlat = null
var _sb_card: StyleBoxFlat = null
var _sb_thumb: StyleBoxFlat = null

# Layout geometry in root canvas coords.
var _w: float = 1280.0
var _h: float = 720.0
var _header_rect: Rect2 = Rect2()
var _tabs_rect: Rect2 = Rect2()
var _content_rect: Rect2 = Rect2()
var _rows_offset: float = 0.0
var _max_scroll: float = 0.0
var _tab_rects: Array[Dictionary] = []
var _transfer_rect: Rect2 = Rect2()
var _chip_rects: Array[Dictionary] = []
var _rows: Array[Dictionary] = []
var _entry_count: int = 0
var _total_h: float = 0.0
var _visible_rows: Array[Dictionary] = []
var _hits: Array[Dictionary] = []
var _cd: CanvasItem = null              # content canvas currently drawing (rows draw on it)

# --- lifecycle ---------------------------------------------------------------------------------

func setup(args: Dictionary) -> void:
	_args = args
	var iv: Variant = args.get("inventory", null)
	if iv is Inventory:
		inventory = iv as Inventory
	if args.has("tab"):
		var t := str(args["tab"])
		if TABS.has(t):
			tab = t

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_ALL
	clip_contents = true
	theme = UiTheme.make_theme()
	_opened_frame = Engine.get_process_frames()
	_font = ThemeDB.fallback_font
	if DisplayServer.get_name() != "headless" and Input.get_mouse_mode() != Input.MOUSE_MODE_VISIBLE:
		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	_ensure_styles()
	if inventory == null:
		inventory = Inventory.current()
	if inventory == null:
		inventory = Inventory.new(false)
	_search = LineEdit.new()
	_search.name = "SearchField"
	_search.placeholder_text = "Search bank, recipes, gear, parts..."
	_search.max_length = 48
	_search.clear_button_enabled = true
	_search.add_theme_font_size_override("font_size", 14)
	_search.add_theme_color_override("font_color", UiTheme.TEXT)
	_search.add_theme_color_override("font_placeholder_color", UiTheme.TEXT_FAINT)
	_search.add_theme_stylebox_override("normal", UiTheme.button_style(Color(0.018, 0.032, 0.050, 0.96), Color(UiTheme.BORDER.r, UiTheme.BORDER.g, UiTheme.BORDER.b, 0.50), 1, 12.0, 6.0))
	_search.add_theme_stylebox_override("focus", UiTheme.button_style(Color(0.024, 0.045, 0.062, 0.98), UiTheme.TEAL, 2, 12.0, 6.0))
	_search.text_changed.connect(_on_search_changed)
	add_child(_search)
	_content = ContentCanvas.new()
	_content.name = "Content"
	_content.host = self
	add_child(_content)
	resized.connect(_on_resized)
	_layout()
	rebuild()
	focus.call_deferred()

func focus() -> void:
	if is_inside_tree():
		grab_focus()

func _ensure_styles() -> void:
	_sb_panel = UiTheme.panel_style(Color(0.024, 0.043, 0.062, 0.90), Color(UiTheme.BORDER.r, UiTheme.BORDER.g, UiTheme.BORDER.b, 0.55), 10, 1)
	_sb_header = UiTheme.panel_style(Color(0.030, 0.054, 0.076, 0.94), Color(UiTheme.BORDER.r, UiTheme.BORDER.g, UiTheme.BORDER.b, 0.6), 10, 1)
	_sb_row = UiTheme.panel_style(Color(0.035, 0.060, 0.080, 0.86), Color(UiTheme.BORDER.r, UiTheme.BORDER.g, UiTheme.BORDER.b, 0.24), 7, 1)
	_sb_row_hover = UiTheme.panel_style(Color(0.05, 0.10, 0.12, 0.78), Color(UiTheme.TEAL.r, UiTheme.TEAL.g, UiTheme.TEAL.b, 0.35), 7, 1)
	_sb_tab = UiTheme.panel_style(Color(0.035, 0.062, 0.085, 0.82), Color(UiTheme.BORDER.r, UiTheme.BORDER.g, UiTheme.BORDER.b, 0.30), 7, 1)
	_sb_tab_sel = UiTheme.panel_style(Color(0.065, 0.22, 0.215, 0.92), UiTheme.TEAL, 7, 2)
	_sb_btn = UiTheme.button_style(Color(0.06, 0.14, 0.16, 0.95), Color(UiTheme.TEAL.r, UiTheme.TEAL.g, UiTheme.TEAL.b, 0.65), 1, 8.0, 4.0)
	_sb_btn_disabled = UiTheme.button_style(Color(0.05, 0.07, 0.09, 0.7), Color(1, 1, 1, 0.08), 1, 8.0, 4.0)
	_sb_btn_primary = UiTheme.button_style(Color(0.07, 0.22, 0.215, 0.96), UiTheme.TEAL, 1, 8.0, 4.0)
	_sb_chip = UiTheme.panel_style(Color(0.035, 0.062, 0.085, 0.82), Color(UiTheme.BORDER.r, UiTheme.BORDER.g, UiTheme.BORDER.b, 0.30), 6, 1)
	_sb_chip_sel = UiTheme.panel_style(Color(0.065, 0.22, 0.215, 0.92), UiTheme.TEAL, 6, 1)
	_sb_card = UiTheme.panel_style(Color(0.040, 0.068, 0.090, 0.90), Color(UiTheme.BORDER.r, UiTheme.BORDER.g, UiTheme.BORDER.b, 0.30), 7, 1)
	_sb_thumb = UiTheme.panel_style(Color(UiTheme.TEAL.r, UiTheme.TEAL.g, UiTheme.TEAL.b, 0.55), Color(0, 0, 0, 0), 3, 0)

func _on_resized() -> void:
	_layout()
	rebuild()

func _on_search_changed(text: String) -> void:
	if _syncing_search:
		return
	query = text
	scroll = 0.0
	rebuild()

# --- public API --------------------------------------------------------------------------------

func open_tab(tab_name: String) -> void:
	if not TABS.has(tab_name):
		return
	tab = tab_name
	scroll = 0.0
	rebuild()

func set_query(text: String) -> void:
	query = text
	scroll = 0.0
	if _search != null and _search.text != text:
		_syncing_search = true
		_search.text = text
		_syncing_search = false
	rebuild()

func refresh() -> void:
	rebuild()

func row_count() -> int:
	return _entry_count

func close() -> void:
	if _closing:
		return
	_closing = true
	Sfx.play("cancel", 0.4)
	closed.emit()

# --- layout ------------------------------------------------------------------------------------

func _layout() -> void:
	_w = maxf(size.x, 640.0)
	_h = maxf(size.y, 480.0)
	var mx := clampf(_w * 0.026, 14.0, 38.0)
	var top := clampf(_h * 0.026, 12.0, 30.0)
	_header_rect = Rect2(mx, top, _w - mx * 2.0, 86.0)
	var tabs_y := _header_rect.end.y + 8.0
	_tabs_rect = Rect2(mx, tabs_y, _w - mx * 2.0, 42.0)
	var search_w := clampf(_w * 0.20, 220.0, 320.0)
	if _search != null:
		_search.size = Vector2(search_w, 32.0)
		_search.position = Vector2(_tabs_rect.end.x - search_w, tabs_y + 5.0)
	var tabs_avail: float = _tabs_rect.size.x - search_w - 14.0
	_tab_rects.clear()
	var tx := _tabs_rect.position.x
	for t: String in TABS:
		var label := str(TAB_LABELS[t])
		var tw := clampf(_font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 15).x + 38.0, 96.0, 160.0)
		if tx + tw > _tabs_rect.position.x + tabs_avail:
			tw = maxf(60.0, _tabs_rect.position.x + tabs_avail - tx)
		_tab_rects.append({"tab": t, "rect": Rect2(tx, _tabs_rect.position.y, tw, _tabs_rect.size.y)})
		tx += tw + 6.0
	var content_y := _tabs_rect.end.y + 10.0
	var content_bot := _h - 24.0 - mx * 0.5
	_content_rect = Rect2(mx, content_y, _w - mx * 2.0, maxf(content_bot - content_y, 80.0))
	if _content != null:
		_content.position = _content_rect.position
		_content.size = _content_rect.size
	# Transfer button in the header's second row (right side).
	_transfer_rect = Rect2(_header_rect.end.x - 16.0 - 190.0, _header_rect.position.y + 48.0, 190.0, 28.0)
	# Craft filter chips.
	_chip_rects.clear()
	var cx := _content_rect.position.x + 2.0
	var chip_y := _content_rect.position.y + 4.0
	for c: String in CRAFT_FILTERS:
		var clabel := str(CRAFT_FILTER_LABELS[c])
		var cw := _font.get_string_size(clabel, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 13).x + 26.0
		_chip_rects.append({"cat": c, "rect": Rect2(cx, chip_y, cw, CHIP_H - 4.0)})
		cx += cw + 6.0
	_rows_offset = CHIP_H + 6.0 if tab == "craft" else 0.0

# --- data --------------------------------------------------------------------------------------

func _matches_query(text: String) -> bool:
	var q := query.strip_edges().to_lower()
	return q == "" or text.to_lower().find(q) >= 0

func _parts_sorted() -> Array[String]:
	var ids: Array[String] = []
	for id_v: Variant in DB.parts:
		ids.append(str(id_v))
	ids.sort_custom(func(a: String, b: String) -> bool:
		var da: Dictionary = DB.parts.get(a, {})
		var db: Dictionary = DB.parts.get(b, {})
		var ta := int(da.get("tier", 1))
		var tb := int(db.get("tier", 1))
		if ta != tb:
			return ta < tb
		return str(da.get("name", a)).to_lower() < str(db.get("name", b)).to_lower()
	)
	return ids

func rebuild() -> void:
	if _font == null:
		_font = ThemeDB.fallback_font
	_rows.clear()
	_entry_count = 0
	_total_h = 0.0
	_rows_offset = CHIP_H + 6.0 if tab == "craft" else 0.0
	match tab:
		"resources":
			_build_resources()
		"craft":
			_build_craft()
		"upgrades":
			_build_upgrades()
		"blueprints":
			_build_blueprints()
	for r: Dictionary in _rows:
		_total_h += float(r.get("h", 0.0))
	_update_scroll_bounds()
	_update_visible()
	_redraw_all()

func _redraw_all() -> void:
	queue_redraw()
	if _content != null:
		_content.queue_redraw()

func _empty_row(text: String) -> void:
	_rows.append({"type": "empty", "h": 84.0, "text": text})

func _build_resources() -> void:
	if inventory == null:
		_empty_row("No inventory available.")
		return
	var by_cat: Dictionary = {}
	for k_v: Variant in inventory.bank:
		var id := str(k_v)
		var qty := inventory.count(id)
		if qty <= 0:
			continue
		if not DB.resources.has(id):
			continue
		var def: Dictionary = DB.res(id)
		if def.is_empty():
			continue
		var nm := str(def.get("name", id))
		if not _matches_query(nm + " " + str(def.get("desc", "")) + " " + id):
			continue
		var cat := str(def.get("cat", "other"))
		if not by_cat.has(cat):
			by_cat[cat] = []
		(by_cat[cat] as Array).append({"id": id, "name": nm, "count": qty, "value": int(def.get("value", 0)), "color": _color_of(def.get("color", null), Color(0.6, 0.7, 0.8)), "cat": cat})
	if by_cat.is_empty():
		_empty_row("No resources matched. Mine ore, harvest flora or transfer ship cargo to fill the bank." if query != "" else "Your bank is empty. Mine ore, harvest flora or transfer ship cargo to fill it.")
		return
	var cats: Array = []
	for c: String in CAT_ORDER:
		if by_cat.has(c):
			cats.append(c)
	for c2_v: Variant in by_cat:
		var c2 := str(c2_v)
		if not CAT_ORDER.has(c2):
			cats.append(c2)
	var inner_w := _content_rect.size.x - 16.0
	var cols := maxi(1, int((inner_w + CARD_GAP) / (258.0 + CARD_GAP)))
	var card_w := (inner_w - CARD_GAP * float(cols - 1)) / float(cols)
	for cat_v: Variant in cats:
		var cat := str(cat_v)
		var items: Array = by_cat.get(cat, [])
		items.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a["name"]) < str(b["name"]))
		_rows.append({"type": "cat", "h": 30.0, "label": str(CAT_LABELS.get(cat, cat.to_upper()))})
		var i := 0
		while i < items.size():
			var chunk: Array = []
			for j in cols:
				if i + j < items.size():
					chunk.append(items[i + j])
			_rows.append({"type": "res_line", "h": CARD_H + CARD_GAP, "items": chunk, "card_w": card_w})
			_entry_count += chunk.size()
			i += cols

func _color_of(v: Variant, fallback: Color) -> Color:
	if v is Array and (v as Array).size() >= 3:
		var a: Array = v as Array
		return Color(float(a[0]), float(a[1]), float(a[2]))
	return fallback

func _build_craft() -> void:
	if inventory == null:
		_empty_row("No inventory available.")
		return
	var list: Array = Crafting.recipes_by_cat(inventory, craft_cat)
	var shown := 0
	for r_v: Variant in list:
		var rec: Dictionary = r_v
		if not _matches_query(str(rec.get("name", "")) + " " + str(rec.get("desc", "")) + " " + str(rec.get("id", ""))):
			continue
		var inputs_info: Array = []
		var inputs: Dictionary = rec.get("inputs", {})
		for k_v: Variant in inputs:
			var key := str(k_v)
			var need := int(inputs[k_v])
			var have := inventory.credits if key == "credits" else inventory.count(key)
			var nm := "Credits" if key == "credits" else str(DB.res(key).get("name", key))
			var col := _color_of(DB.res(key).get("color", null), UiTheme.AMBER) if key != "credits" else UiTheme.AMBER
			inputs_info.append({"id": key, "name": nm, "have": have, "need": need, "ok": have >= need, "color": col})
		var outputs_info: Array = []
		var output: Dictionary = rec.get("output", {})
		for k2_v: Variant in output:
			var oid := str(k2_v)
			outputs_info.append({"id": oid, "name": str(DB.res(oid).get("name", oid)), "qty": int(output[k2_v]), "color": _color_of(DB.res(oid).get("color", null), UiTheme.TEAL)})
		var row := {
			"type": "craft_row", "h": ROW_CRAFT_H, "id": str(rec.get("id", "")),
			"name": str(rec.get("name", "")), "desc": str(rec.get("desc", "")),
			"cat": str(rec.get("cat", "")), "inputs_info": inputs_info, "outputs_info": outputs_info,
			"craftable": bool(rec.get("craftable", false)), "max_times": int(rec.get("max_times", 0)),
			"upgrade": str(rec.get("upgrade", "")),
		}
		_rows.append(row)
		_entry_count += 1
		shown += 1
	if shown == 0:
		_empty_row("No recipes matched this filter." if query != "" else "No recipes in this category.")

func _build_upgrades() -> void:
	if inventory == null:
		_empty_row("No inventory available.")
		return
	var tbl := Crafting.upgrades()
	var shown := 0
	for id_v: Variant in tbl:
		var uid := str(id_v)
		var info: Dictionary = tbl[id_v]
		if not _matches_query(str(info.get("name", uid)) + " " + str(info.get("desc", ""))):
			continue
		var lv := inventory.gear_level(uid)
		var max_lv := int(info.get("max_level", 0))
		var is_max := lv >= max_lv
		var next_cost: Dictionary = {} if is_max else Crafting.upgrade_cost(uid, lv + 1)
		var cost_info: Array = []
		for k_v: Variant in next_cost:
			var key := str(k_v)
			var need := int(next_cost[k_v])
			var have := inventory.credits if key == "credits" else inventory.count(key)
			var nm := "Credits" if key == "credits" else str(DB.res(key).get("name", key))
			cost_info.append({"id": key, "name": nm, "have": have, "need": need, "ok": have >= need})
		var can_buy := not is_max and (Game.is_creative() or (not next_cost.is_empty() and inventory.can_afford(next_cost)))
		var effect := str(info.get("effect", ""))
		var per := float(info.get("per_level", 0.0))
		var total := inventory.effect_total(effect)
		_rows.append({
			"type": "upgrade_row", "h": ROW_UPGRADE_H, "id": uid,
			"name": str(info.get("name", uid)), "desc": str(info.get("desc", "")),
			"effect": effect, "per_level": per, "level": lv, "max_level": max_lv,
			"is_max": is_max, "cost_info": cost_info, "can_buy": can_buy,
			"effect_now": _effect_summary(effect, total, lv),
			"effect_next": _effect_summary(effect, total + per, lv + 1),
		})
		_entry_count += 1
		shown += 1
	if shown == 0:
		_empty_row("No upgrades matched." if query != "" else "No upgrades available.")

func _effect_summary(effect: String, total: float, level: int) -> String:
	match effect:
		"mining_power":
			return "Mining power +%d%%" % roundi(total * 100.0)
		"harvest_bonus":
			return "Harvest yield +%d" % roundi(total)
		"o2_cap":
			return "Suit oxygen %d" % roundi(100.0 + total)
		"hazard_cap":
			return "Hazard protection %d" % roundi(100.0 + total)
		"weapon_damage":
			return "Weapon damage +%d%%" % roundi(total * 100.0)
		"melee_power":
			return "Melee damage +%d%%" % roundi(total * 100.0)
		"cargo_cap":
			return "Ship cargo +%d" % roundi(total)
		"suit_armor":
			return "Damage taken -%d%%" % roundi(clampf(total, 0.0, 0.75) * 100.0)
		_:
			return "Level %d" % level

func _build_blueprints() -> void:
	if inventory == null:
		_empty_row("No inventory available.")
		return
	var shown := 0
	for pid: String in _parts_sorted():
		var def: Dictionary = DB.part(pid)
		var nm := str(def.get("name", pid))
		if not _matches_query(nm + " " + pid + " " + str(def.get("cat", ""))):
			continue
		var unlocked := inventory.available(pid)
		var cost := inventory.unlock_cost(pid)
		var tier := int(def.get("tier", 1))
		var can_unlock := not unlocked and (Game.is_creative() or inventory.can_afford_credits(cost))
		_rows.append({
			"type": "part_row", "h": ROW_PART_H, "id": pid, "name": nm,
			"cat": str(def.get("cat", "")), "tier": tier, "unlocked": unlocked,
			"cost": cost, "can_unlock": can_unlock,
		})
		_entry_count += 1
		shown += 1
	if shown == 0:
		_empty_row("No parts matched." if query != "" else "No parts available.")

# --- scrolling / hit testing -------------------------------------------------------------------

func _update_scroll_bounds() -> void:
	var view_h := _content_rect.size.y - _rows_offset
	_max_scroll = maxf(0.0, _total_h - view_h)
	scroll = clampf(scroll, 0.0, _max_scroll)

func set_scroll(value: float) -> void:
	scroll = clampf(value, 0.0, _max_scroll)
	_update_visible()
	_redraw_all()

func _update_visible() -> void:
	_visible_rows.clear()
	_hits.clear()
	if _font == null:
		_font = ThemeDB.fallback_font
	# Fixed hits: tabs, transfer, craft chips.
	for tr: Dictionary in _tab_rects:
		_hits.append({"rect": tr["rect"] as Rect2, "action": "tab", "payload": str(tr["tab"]), "enabled": true})
	_hits.append({"rect": _transfer_rect, "action": "transfer", "payload": "", "enabled": _can_transfer()})
	if tab == "craft":
		for cr: Dictionary in _chip_rects:
			_hits.append({"rect": cr["rect"] as Rect2, "action": "chip", "payload": str(cr["cat"]), "enabled": true})
	if _content_rect.size.y <= 10.0:
		return
	var rows_x := _content_rect.position.x + 2.0
	var rows_w := _content_rect.size.x - 16.0
	var view_top := _content_rect.position.y + _rows_offset
	var view_bot := _content_rect.end.y
	var y := view_top - scroll
	for row_v: Variant in _rows:
		var row: Dictionary = row_v
		var rh := float(row.get("h", 0.0))
		if y + rh >= view_top - 0.5 and y <= view_bot + 0.5:
			_visible_rows.append({"row": row, "y": y, "x": rows_x, "w": rows_w})
			var typ := str(row.get("type", ""))
			if typ == "craft_row":
				var btn_w := 84.0
				var btn_h := 30.0
				var gap := 6.0
				var bx := rows_x + rows_w - 10.0 - (btn_w * 3.0 + gap * 2.0)
				var by := y + rh * 0.5 - btn_h * 0.5
				var enabled := bool(row.get("craftable", false)) and int(row.get("max_times", 0)) > 0
				var rid := str(row.get("id", ""))
				_hits.append({"rect": Rect2(bx, by, btn_w, btn_h), "action": "craft", "payload": {"id": rid, "mode": 1}, "enabled": enabled})
				_hits.append({"rect": Rect2(bx + btn_w + gap, by, btn_w, btn_h), "action": "craft", "payload": {"id": rid, "mode": 5}, "enabled": enabled})
				_hits.append({"rect": Rect2(bx + (btn_w + gap) * 2.0, by, btn_w, btn_h), "action": "craft", "payload": {"id": rid, "mode": 0}, "enabled": enabled})
			elif typ == "res_line":
				var items: Array = row.get("items", [])
				var card_w := float(row.get("card_w", 260.0))
				var i := 0
				for item_v: Variant in items:
					var item: Dictionary = item_v
					var cid := str(item.get("id", ""))
					if USABLE.has(cid):
						var cx := rows_x + float(i) * (card_w + CARD_GAP)
						var ur := Rect2(cx + card_w - 52.0, y + CARD_H - 26.0, 44.0, 20.0)
						_hits.append({"rect": ur, "action": "use", "payload": cid, "enabled": true})
					i += 1
			elif typ == "upgrade_row":
				var br := Rect2(rows_x + rows_w - 106.0, y + rh * 0.5 - 17.0, 96.0, 34.0)
				_hits.append({"rect": br, "action": "buy", "payload": str(row.get("id", "")), "enabled": bool(row.get("can_buy", false))})
			elif typ == "part_row":
				if not bool(row.get("unlocked", false)):
					var ur2 := Rect2(rows_x + rows_w - 102.0, y + rh * 0.5 - 15.0, 92.0, 30.0)
					_hits.append({"rect": ur2, "action": "unlock", "payload": str(row.get("id", "")), "enabled": bool(row.get("can_unlock", false))})
		y += rh
		if y > view_bot:
			break

func _can_transfer() -> bool:
	var v := _ship_vessel()
	if v == null:
		return false
	return not v.cargo.is_empty()

func _ship_vessel() -> Vessel:
	if Game.player == null or not is_instance_valid(Game.player):
		return null
	var pv: Variant = (Game.player as Object).get("vessel")
	if pv is Vessel and is_instance_valid(pv) and not (pv as Vessel).is_queued_for_deletion():
		return pv as Vessel
	return null

func _click_at(pos: Vector2) -> bool:
	for i in range(_hits.size() - 1, -1, -1):
		var h: Dictionary = _hits[i]
		if (h["rect"] as Rect2).has_point(pos):
			if bool(h.get("enabled", true)):
				_activate(str(h["action"]), h["payload"])
			else:
				Sfx.play("error", 0.35)
			return true
	return false

func _activate(action: String, payload: Variant) -> void:
	match action:
		"tab":
			Sfx.play("click", 0.35)
			open_tab(str(payload))
		"chip":
			Sfx.play("click", 0.35)
			craft_cat = str(payload)
			scroll = 0.0
			rebuild()
		"transfer":
			transfer_cargo()
		"use":
			use_item(str(payload))
		"craft":
			var pd: Dictionary = payload
			var rid := str(pd.get("id", ""))
			var mode := int(pd.get("mode", 1))
			var times := mode if mode > 0 else Crafting.max_craftable(inventory, rid, Crafting.MAX_CRAFT_UNITS)
			var done := Crafting.craft(inventory, rid, times)
			if done > 0:
				Sfx.play("craft", 0.6)
				var nm := str(Crafting.recipe(rid).get("name", rid))
				Ev.toast("Crafted %s ×%d" % [nm, done], "good")
				rebuild()
			else:
				Sfx.play("error", 0.4)
		"buy":
			var uid := str(payload)
			if Crafting.buy_upgrade(inventory, uid):
				var nm2 := str(Crafting.upgrade_info(uid).get("name", uid))
				Ev.toast("%s upgraded to level %d" % [nm2, inventory.gear_level(uid)], "good")
				rebuild()
			else:
				Sfx.play("error", 0.4)
		"unlock":
			var pid := str(payload)
			if inventory.unlock_blueprint(pid):
				Sfx.play("confirm", 0.6)
				Ev.toast("Blueprint unlocked: %s" % str(DB.part(pid).get("name", pid)), "good")
				rebuild()
			else:
				Sfx.play("error", 0.4)

### Transfer all cargo of the player's ship into the bank (header button). Returns what moved.
func transfer_cargo() -> Dictionary:
	var v := _ship_vessel()
	if v == null or inventory == null:
		Sfx.play("error", 0.35)
		return {}
	var moved := inventory.transfer_cargo(v)
	if moved.is_empty():
		Ev.toast("Ship cargo is empty.", "info")
		Sfx.play("error", 0.35)
	else:
		var total := 0
		for k_v: Variant in moved:
			total += int(moved[k_v])
		Sfx.play("pickup", 0.5)
		Ev.toast("Stored %d cargo in bank" % total, "good")
	rebuild()
	return moved

## Uses a consumable from the bank on the on-foot player (medkit / oxygen_can / hazard_cell).
func use_item(id: String) -> bool:
	if inventory == null or inventory.count(id) <= 0:
		return false
	var ok := false
	if Game.player != null and is_instance_valid(Game.player):
		var of_v: Variant = (Game.player as Object).get("onfoot")
		if of_v is OnFootPlayer and is_instance_valid(of_v):
			ok = (of_v as OnFootPlayer).use_inventory_item(id)
	if ok:
		Sfx.play("pickup", 0.5)
		Ev.toast("Used %s" % str(DB.res(id).get("name", id)), "good")
		rebuild()
	else:
		Sfx.play("error", 0.4)
		Ev.toast("Can only use %s while on foot and hurt or low." % str(DB.res(id).get("name", id)), "warn")
	return ok

# --- input -------------------------------------------------------------------------------------

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if not mb.pressed:
			return
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			set_scroll(scroll - 64.0)
			accept_event()
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			set_scroll(scroll + 64.0)
			accept_event()
		elif mb.button_index == MOUSE_BUTTON_LEFT:
			if _click_at(mb.position):
				accept_event()

func _unhandled_input(event: InputEvent) -> void:
	if _closing:
		return
	if Engine.get_process_frames() - _opened_frame < 1:
		return
	if event is InputEventKey:
		var ke := event as InputEventKey
		if not ke.pressed or ke.echo:
			return
		if event.is_action_pressed("inventory") or event.is_action_pressed("pause") or ke.physical_keycode == KEY_ESCAPE:
			if get_viewport() != null:
				get_viewport().set_input_as_handled()
			close()

# --- drawing helpers ---------------------------------------------------------------------------

func _fit(text: String, font_size: int, max_w: float) -> String:
	if _font == null or max_w <= 4.0:
		return ""
	if _font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, font_size).x <= max_w:
		return text
	var ell := "…"
	var lo := 0
	var hi := text.length()
	while lo < hi:
		var mid := (lo + hi + 1) / 2
		var s := text.substr(0, mid) + ell
		if _font.get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, -1.0, font_size).x <= max_w:
			lo = mid
		else:
			hi = mid - 1
	return text.substr(0, lo) + ell

func _text_right(right_x: float, baseline: float, text: String, font_size: int, color: Color) -> void:
	var w := _font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, font_size).x
	draw_string(_font, Vector2(right_x - w, baseline), text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, font_size, color)

func _draw_btn(rect: Rect2, label: String, style: StyleBoxFlat, enabled: bool, font_size: int = 13, col_override: Color = Color(0, 0, 0, 0), on_content: bool = false) -> void:
	var ci: CanvasItem = _cd if (on_content and _cd != null) else self
	ci.draw_style_box(style, rect)
	var col := col_override
	if col.a <= 0.0:
		col = Color(0.94, 1.0, 0.99, 1.0) if enabled else UiTheme.TEXT_FAINT
	var w := _font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1.0, font_size).x
	ci.draw_string(_font, Vector2(rect.position.x + (rect.size.x - w) * 0.5, rect.position.y + rect.size.y * 0.5 + float(font_size) * 0.36), label, HORIZONTAL_ALIGNMENT_LEFT, -1.0, font_size, col)

func _draw() -> void:
	if _font == null:
		_font = ThemeDB.fallback_font
	# Backdrop.
	draw_rect(Rect2(0, 0, size.x, size.y), Color(0.008, 0.014, 0.026, 0.86), true)
	# Header panel.
	draw_style_box(_sb_header, _header_rect)
	var hx := _header_rect.position.x + 20.0
	draw_string(_font, Vector2(hx, _header_rect.position.y + 36.0), "INVENTORY", HORIZONTAL_ALIGNMENT_LEFT, -1.0, 25, UiTheme.TEAL)
	draw_string(_font, Vector2(hx, _header_rect.position.y + 58.0), "SHARED BANK  ·  FABRICATION  ·  GEAR", HORIZONTAL_ALIGNMENT_LEFT, -1.0, 11, UiTheme.TEXT_DIM)
	var inv := inventory
	var credits := inv.credits if inv != null else 0
	var bank_val := inv.total_value() if inv != null else 0
	var ship := _ship_vessel()
	var cargo_txt := "No ship"
	if ship != null:
		cargo_txt = "SHIP CARGO  %d / %d" % [ship.cargo_used(), ship.cargo_cap()]
	var hr := _header_rect
	var right := hr.end.x - 16.0
	_text_right(right, hr.position.y + 28.0, cargo_txt, 13, UiTheme.TEXT_DIM)
	right -= 160.0
	_text_right(right, hr.position.y + 28.0, "BANK VALUE  %d cr" % bank_val, 14, UiTheme.TEXT)
	right -= 190.0
	_text_right(right, hr.position.y + 28.0, "CREDITS  %d cr" % credits, 15, UiTheme.AMBER)
	var tr_enabled := _can_transfer()
	_draw_btn(_transfer_rect, "Transfer ship cargo" if ship != null else "No ship cargo", _sb_btn if tr_enabled else _sb_btn_disabled, tr_enabled, 13)
	# Tabs.
	for tr_v: Dictionary in _tab_rects:
		var t := str(tr_v["tab"])
		var r: Rect2 = tr_v["rect"]
		var sel := t == tab
		draw_style_box(_sb_tab_sel if sel else _sb_tab, r)
		draw_string(_font, Vector2(r.position.x + 16.0, r.position.y + r.size.y * 0.5 + 5.0), str(TAB_LABELS[t]), HORIZONTAL_ALIGNMENT_LEFT, -1.0, 15, Color(0.95, 1.0, 0.99, 1.0) if sel else UiTheme.TEXT_DIM)
	# Footer hint.
	draw_string(_font, Vector2(_header_rect.position.x + 4.0, _h - 14.0), "%s / Esc close   ·   %s transfer ship cargo   ·   mouse wheel scroll   ·   %s craft / use / unlock" % [Keys.label("inventory"), Keys.label("interact"), Keys.label("fire")], HORIZONTAL_ALIGNMENT_LEFT, -1.0, 11, UiTheme.TEXT_FAINT)
	if tab == "resources" and _entry_count > 0 and inv != null:
		_text_right(_header_rect.end.x - 4.0, _h - 14.0, "%d resource stacks  ·  bank %d cr" % [_entry_count, bank_val], 11, UiTheme.TEXT_FAINT)

# --- content drawing (inside clipped ContentCanvas) --------------------------------------------

func draw_content(canvas: Control) -> void:
	if _font == null:
		_font = ThemeDB.fallback_font
	_cd = canvas
	var origin := _content_rect.position
	if tab == "craft":
		for cr_v: Dictionary in _chip_rects:
			var cat := str(cr_v["cat"])
			var rr: Rect2 = (cr_v["rect"] as Rect2)
			var local := Rect2(rr.position - origin, rr.size)
			var sel := cat == craft_cat
			canvas.draw_style_box(_sb_chip_sel if sel else _sb_chip, local)
			var label := str(CRAFT_FILTER_LABELS[cat])
			var lw := _font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 13).x
			canvas.draw_string(_font, Vector2(local.position.x + (local.size.x - lw) * 0.5, local.position.y + local.size.y * 0.5 + 4.5), label, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 13, Color(0.95, 1.0, 0.99, 1.0) if sel else UiTheme.TEXT_DIM)
	for vr_v: Variant in _visible_rows:
		var vr: Dictionary = vr_v
		var row: Dictionary = vr["row"]
		var rect := Rect2(float(vr["x"]) - origin.x, float(vr["y"]) - origin.y, float(vr["w"]), float(row.get("h", 0.0)))
		_draw_row(row, rect)
	# Scrollbar.
	if _max_scroll > 0.001:
		var bar_x := _content_rect.size.x - 8.0
		var bar_y := _rows_offset
		var bar_h := maxf(_content_rect.size.y - _rows_offset - 4.0, 10.0)
		canvas.draw_rect(Rect2(bar_x, bar_y, 5.0, bar_h), Color(1, 1, 1, 0.06), true)
		var thumb_h := maxf(bar_h * bar_h / maxf(_total_h, 1.0), 22.0)
		var travel := maxf(bar_h - thumb_h, 1.0)
		var thumb_y := bar_y + travel * clampf(scroll / _max_scroll, 0.0, 1.0)
		canvas.draw_style_box(_sb_thumb, Rect2(bar_x, thumb_y, 5.0, thumb_h))
	_cd = null

func _draw_row(row: Dictionary, rect: Rect2) -> void:
	var ci := _cd
	if ci == null:
		return
	match str(row.get("type", "")):
		"cat":
			ci.draw_string(_font, Vector2(rect.position.x + 4.0, rect.position.y + 20.0), str(row.get("label", "")), HORIZONTAL_ALIGNMENT_LEFT, -1.0, 11, UiTheme.TEAL_SOFT)
			var lw := _font.get_string_size(str(row.get("label", "")), HORIZONTAL_ALIGNMENT_LEFT, -1.0, 11).x
			ci.draw_line(Vector2(rect.position.x + lw + 16.0, rect.position.y + 16.0), Vector2(rect.position.x + rect.size.x - 8.0, rect.position.y + 16.0), Color(UiTheme.TEAL.r, UiTheme.TEAL.g, UiTheme.TEAL.b, 0.16), 1.0)
		"empty":
			ci.draw_style_box(_sb_row, rect)
			var t := str(row.get("text", ""))
			var tw := _font.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 14).x
			ci.draw_string(_font, Vector2(rect.position.x + maxf((rect.size.x - tw) * 0.5, 12.0), rect.position.y + 44.0), _fit(t, 14, rect.size.x - 24.0), HORIZONTAL_ALIGNMENT_LEFT, -1.0, 14, UiTheme.TEXT_DIM)
		"res_line":
			_draw_res_line(row, rect)
		"craft_row":
			_draw_craft_row(row, rect)
		"upgrade_row":
			_draw_upgrade_row(row, rect)
		"part_row":
			_draw_part_row(row, rect)

func _draw_res_line(row: Dictionary, rect: Rect2) -> void:
	var ci := _cd
	var items: Array = row.get("items", [])
	var card_w := float(row.get("card_w", 260.0))
	var i := 0
	for item_v: Variant in items:
		var item: Dictionary = item_v
		var cr := Rect2(rect.position.x + float(i) * (card_w + CARD_GAP), rect.position.y, card_w, CARD_H)
		ci.draw_style_box(_sb_card, cr)
		var cid := str(item.get("id", ""))
		var col: Color = item.get("color", Color(0.6, 0.7, 0.8))
		ci.draw_rect(Rect2(cr.position.x + 1.5, cr.position.y + 8.0, 3.0, cr.size.y - 16.0), Color(col.r, col.g, col.b, 0.85), true)
		var icon_rect := Rect2(cr.position.x + 12.0, cr.position.y + 10.0, 26.0, 26.0)
		if Art.has("icon:" + cid):
			var ic: Texture2D = Art.icon(cid)
			if ic != null:
				ci.draw_texture_rect(ic, icon_rect, false, Color(1, 1, 1, 0.95))
			else:
				ci.draw_circle(icon_rect.position + icon_rect.size * 0.5, 8.0, col)
		else:
			ci.draw_circle(icon_rect.position + icon_rect.size * 0.5, 8.0, col)
		var count_txt := "×%d" % int(item.get("count", 0))
		var cw := _font.get_string_size(count_txt, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 15).x
		ci.draw_string(_font, Vector2(cr.end.x - 10.0 - cw, cr.position.y + 26.0), count_txt, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 15, UiTheme.TEAL)
		var name_w := card_w - 46.0 - cw - 16.0
		ci.draw_string(_font, Vector2(cr.position.x + 46.0, cr.position.y + 25.0), _fit(str(item.get("name", cid)), 14, name_w), HORIZONTAL_ALIGNMENT_LEFT, -1.0, 14, UiTheme.TEXT)
		var usable := USABLE.has(cid)
		var sub_w := card_w - 48.0 - (54.0 if usable else 8.0)
		var sub := "value %d cr  ·  stack %d cr" % [int(item.get("value", 0)), int(item.get("value", 0)) * int(item.get("count", 0))]
		ci.draw_string(_font, Vector2(cr.position.x + 46.0, cr.position.y + 46.0), _fit(sub, 11, sub_w), HORIZONTAL_ALIGNMENT_LEFT, -1.0, 11, UiTheme.TEXT_DIM)
		if usable:
			var ur := Rect2(cr.end.x - 52.0, cr.position.y + CARD_H - 26.0, 44.0, 20.0)
			_draw_btn(ur, "Use", _sb_btn, true, 11, Color(0, 0, 0, 0), true)
		i += 1

func _draw_craft_row(row: Dictionary, rect: Rect2) -> void:
	var ci := _cd
	ci.draw_style_box(_sb_row, rect)
	var craftable := bool(row.get("craftable", false)) and int(row.get("max_times", 0)) > 0
	var text_w := rect.size.x - 294.0
	var x := rect.position.x + 14.0
	var y := rect.position.y
	var name_col := UiTheme.TEXT if craftable else UiTheme.TEXT_DIM
	ci.draw_string(_font, Vector2(x, y + 23.0), _fit(str(row.get("name", "")), 16, text_w - 150.0), HORIZONTAL_ALIGNMENT_LEFT, -1.0, 16, name_col)
	# Category chip.
	var cat := str(row.get("cat", ""))
	var cat_label := cat.to_upper()
	var chip_w := _font.get_string_size(cat_label, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 10).x + 14.0
	var chip_r := Rect2(x + minf(text_w - 150.0, _font.get_string_size(_fit(str(row.get("name", "")), 16, text_w - 150.0), HORIZONTAL_ALIGNMENT_LEFT, -1.0, 16).x) + 12.0, y + 9.0, chip_w, 18.0)
	ci.draw_style_box(_sb_chip, chip_r)
	ci.draw_string(_font, Vector2(chip_r.position.x + 7.0, chip_r.position.y + 13.0), cat_label, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 10, UiTheme.TEAL_SOFT)
	# Output hint (line 1 right side).
	var outs: Array = row.get("outputs_info", [])
	if not outs.is_empty():
		var otext := ""
		for ov_v: Variant in outs:
			var ov: Dictionary = ov_v
			if otext != "":
				otext += "  "
			otext += "→ %d %s" % [int(ov.get("qty", 1)), str(ov.get("name", ""))]
		var ow := _font.get_string_size(otext, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 12).x
		ci.draw_string(_font, Vector2(x + text_w - ow, y + 23.0), otext, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 12, UiTheme.TEAL if craftable else UiTheme.TEXT_FAINT)
	ci.draw_string(_font, Vector2(x, y + 43.0), _fit(str(row.get("desc", "")), 12, text_w), HORIZONTAL_ALIGNMENT_LEFT, -1.0, 12, UiTheme.TEXT_DIM)
	# Inputs have/need.
	var ix := x
	var baseline := y + 71.0
	var max_x := x + text_w
	var inputs: Array = row.get("inputs_info", [])
	for iv_v: Variant in inputs:
		var iv: Dictionary = iv_v
		var ok := bool(iv.get("ok", false))
		var label := str(iv.get("name", ""))
		ci.draw_circle(Vector2(ix + 4.0, baseline - 4.0), 3.0, iv.get("color", UiTheme.TEAL) if ok else Color(0.8, 0.3, 0.3))
		ix += 12.0
		var lw := _font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 12).x
		if ix + lw > max_x:
			break
		ci.draw_string(_font, Vector2(ix, baseline), label, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 12, UiTheme.TEXT_DIM)
		ix += lw + 4.0
		var qty_txt := "%d/%d" % [int(iv.get("have", 0)), int(iv.get("need", 0))]
		var qw := _font.get_string_size(qty_txt, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 12).x
		if ix + qw > max_x:
			break
		ci.draw_string(_font, Vector2(ix, baseline), qty_txt, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 12, UiTheme.GREEN if ok else UiTheme.RED)
		ix += qw + 16.0
	# Buttons.
	var btn_w := 84.0
	var btn_h := 30.0
	var gap := 6.0
	var bx := rect.end.x - 10.0 - (btn_w * 3.0 + gap * 2.0)
	var by := y + rect.size.y * 0.5 - btn_h * 0.5
	_draw_btn(Rect2(bx, by, btn_w, btn_h), "Craft ×1", _sb_btn_primary if craftable else _sb_btn_disabled, craftable, 12, Color(0, 0, 0, 0), true)
	_draw_btn(Rect2(bx + btn_w + gap, by, btn_w, btn_h), "Craft ×5", _sb_btn if craftable else _sb_btn_disabled, craftable, 12, Color(0, 0, 0, 0), true)
	_draw_btn(Rect2(bx + (btn_w + gap) * 2.0, by, btn_w, btn_h), "Craft All", _sb_btn if craftable else _sb_btn_disabled, craftable, 12, Color(0, 0, 0, 0), true)

func _draw_upgrade_row(row: Dictionary, rect: Rect2) -> void:
	var ci := _cd
	ci.draw_style_box(_sb_row, rect)
	var x := rect.position.x + 14.0
	var y := rect.position.y
	var text_w := rect.size.x - 140.0
	var lv := int(row.get("level", 0))
	var max_lv := int(row.get("max_level", 0))
	var is_max := bool(row.get("is_max", false))
	var can_buy := bool(row.get("can_buy", false))
	ci.draw_string(_font, Vector2(x, y + 22.0), _fit(str(row.get("name", "")), 16, text_w - 120.0), HORIZONTAL_ALIGNMENT_LEFT, -1.0, 16, UiTheme.TEXT)
	# Level pips.
	var pip_x := x + minf(text_w - 100.0, _font.get_string_size(_fit(str(row.get("name", "")), 16, text_w - 120.0), HORIZONTAL_ALIGNMENT_LEFT, -1.0, 16).x) + 14.0
	for i in max_lv:
		var c := Vector2(pip_x + float(i) * 14.0, y + 17.0)
		if i < lv:
			ci.draw_circle(c, 5.0, UiTheme.TEAL)
		else:
			ci.draw_arc(c, 4.5, 0.0, TAU, 16, Color(UiTheme.TEAL.r, UiTheme.TEAL.g, UiTheme.TEAL.b, 0.45), 1.4, true)
	ci.draw_string(_font, Vector2(pip_x + float(max_lv) * 14.0 + 4.0, y + 21.0), "Lv %d/%d" % [lv, max_lv], HORIZONTAL_ALIGNMENT_LEFT, -1.0, 11, UiTheme.TEXT_DIM)
	ci.draw_string(_font, Vector2(x, y + 42.0), _fit(str(row.get("desc", "")), 12, text_w), HORIZONTAL_ALIGNMENT_LEFT, -1.0, 12, UiTheme.TEXT_DIM)
	ci.draw_string(_font, Vector2(x, y + 60.0), "Now: %s%s" % [str(row.get("effect_now", "")), ("  →  " + str(row.get("effect_next", ""))) if not is_max else ""], HORIZONTAL_ALIGNMENT_LEFT, -1.0, 12, UiTheme.TEAL_SOFT if lv > 0 else UiTheme.TEXT_FAINT)
	if is_max:
		ci.draw_string(_font, Vector2(x, y + 80.0), "MAX LEVEL", HORIZONTAL_ALIGNMENT_LEFT, -1.0, 12, UiTheme.AMBER)
	else:
		var cx := x
		ci.draw_string(_font, Vector2(cx, y + 80.0), "Next:", HORIZONTAL_ALIGNMENT_LEFT, -1.0, 12, UiTheme.TEXT_DIM)
		cx += _font.get_string_size("Next: ", HORIZONTAL_ALIGNMENT_LEFT, -1.0, 12).x + 4.0
		var cost_info: Array = row.get("cost_info", [])
		for ci_v: Variant in cost_info:
			var c2: Dictionary = ci_v
			var ok := bool(c2.get("ok", false)) or Game.is_creative()
			var label := "%s %d/%d" % [str(c2.get("name", "")), int(c2.get("have", 0)), int(c2.get("need", 0))]
			var lw := _font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 12).x
			if cx + lw > x + text_w:
				break
			ci.draw_string(_font, Vector2(cx, y + 80.0), label, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 12, UiTheme.GREEN if ok else UiTheme.RED)
			cx += lw + 14.0
	var br := Rect2(rect.end.x - 106.0, y + rect.size.y * 0.5 - 17.0, 96.0, 34.0)
	_draw_btn(br, "MAX" if is_max else "Buy", _sb_btn_primary if can_buy else _sb_btn_disabled, can_buy, 14, Color(0, 0, 0, 0), true)

func _draw_part_row(row: Dictionary, rect: Rect2) -> void:
	var ci := _cd
	ci.draw_style_box(_sb_row, rect)
	var x := rect.position.x + 12.0
	var y := rect.position.y
	var pid := str(row.get("id", ""))
	var unlocked := bool(row.get("unlocked", false))
	var icon_rect := Rect2(x, y + 12.0, 34.0, 34.0)
	var tex: Texture2D = Art.part_tex(pid, 0)
	if tex != null:
		ci.draw_texture_rect_region(tex, icon_rect, Art.part_rect(pid, 0), Color(1, 1, 1, 0.95) if unlocked else Color(0.48, 0.52, 0.60, 0.55))
	ci.draw_rect(icon_rect, Color(0.1, 0.14, 0.2, 0.7), false, 1.0)
	# Fallback icon badge when the atlas has no sprite for the part.
	if Art.has("icon:" + pid) and not unlocked:
		var ic: Texture2D = Art.icon("lock")
		if ic != null:
			ci.draw_texture_rect(ic, Rect2(x + 22.0, y + 32.0, 14.0, 14.0), false, Color(1.0, 0.8, 0.45, 0.95))
	var text_x := x + 46.0
	var right_reserved := 116.0
	var text_w := rect.size.x - 46.0 - right_reserved
	var tier := int(row.get("tier", 1))
	ci.draw_string(_font, Vector2(text_x, y + 23.0), _fit(str(row.get("name", "")), 15, text_w), HORIZONTAL_ALIGNMENT_LEFT, -1.0, 15, UiTheme.TEXT if unlocked else UiTheme.TEXT_DIM)
	var sub := "Tier %d  ·  %s" % [tier, str(row.get("cat", "")).capitalize()]
	if not unlocked:
		sub += "  ·  unlock %d cr" % int(row.get("cost", 0))
	ci.draw_string(_font, Vector2(text_x, y + 42.0), _fit(sub, 11, text_w), HORIZONTAL_ALIGNMENT_LEFT, -1.0, 11, UiTheme.TEXT_DIM)
	if unlocked:
		var ul_txt := "UNLOCKED"
		var ul_w := _font.get_string_size(ul_txt, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 12).x
		ci.draw_string(_font, Vector2(rect.end.x - 12.0 - ul_w, y + 33.0), ul_txt, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 12, UiTheme.TEAL)
	else:
		var can_unlock := bool(row.get("can_unlock", false))
		var ur := Rect2(rect.end.x - 102.0, y + rect.size.y * 0.5 - 15.0, 92.0, 30.0)
		_draw_btn(ur, "Unlock", _sb_btn_primary if can_unlock else _sb_btn_disabled, can_unlock, 13, Color(0, 0, 0, 0), true)
