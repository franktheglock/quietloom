class_name LogbookScreen
extends Control
## Full-rect Discovery Logbook screen, registered with ScreenManager as "logbook" (pause_world).
## Left column: categories with counts + search field. Middle: virtualised list of entries
## (a pool of 14 reusable row controls, so 500 entries cost the same as 14). Right: the selected
## entry's full record (title, kind, system, description, facts, first-scanned time, reward,
## Rename button -> NamePrompt). Top: totals, signal trail hint card and close button.
## Keyboard: Up/Down select, Tab / Shift+Tab switch category, Enter opens Rename, J / Esc closes.

signal closed()

const ROW_H := 60.0
const ROW_POOL := 16
const KIND_LABEL: Dictionary = {
	"planet": "Planet", "moon": "Moon", "star": "Star", "station": "Station", "wreck": "Wreck",
	"ship": "Ship", "anomaly": "Anomaly", "flora": "Flora", "creature": "Creature",
	"mineral": "Mineral", "asteroid": "Asteroid Field", "poi": "Point of Interest",
	"species": "Species", "signal": "Signal", "story": "Story",
}
const KIND_ICON: Dictionary = {
	"planet": "planet", "moon": "moon", "star": "star", "station": "station", "wreck": "wreck",
	"ship": "ship", "anomaly": "anomaly", "flora": "biomass", "creature": "heart",
	"mineral": "ferrite_ore", "asteroid": "asteroid", "poi": "key", "species": "crew",
	"signal": "scan", "story": "book",
}
const CATEGORIES: Array[Dictionary] = [
	{"id": "all", "label": "All"},
	{"id": "planets", "label": "Planets", "kinds": ["planet", "moon", "poi"]},
	{"id": "stars", "label": "Stars", "kinds": ["star"]},
	{"id": "stations", "label": "Stations", "kinds": ["station"]},
	{"id": "wrecks", "label": "Wrecks", "kinds": ["wreck"]},
	{"id": "ships", "label": "Ships", "kinds": ["ship"]},
	{"id": "anomalies", "label": "Anomalies", "kinds": ["anomaly"]},
	{"id": "flora", "label": "Flora", "kinds": ["flora"]},
	{"id": "creatures", "label": "Creatures", "kinds": ["creature"]},
	{"id": "minerals", "label": "Minerals", "kinds": ["mineral", "asteroid"]},
	{"id": "species", "label": "Species", "virtual": "species"},
	{"id": "signals", "label": "Signals", "virtual": "signals"},
	{"id": "story", "label": "Story", "virtual": "story"},
]

var pause_world: bool = true
var discoveries: Discoveries = null
var category: String = "all"
var query: String = ""
var records: Array[Dictionary] = []
var selected: int = -1

var _args: Dictionary = {}
var _opened_frame: int = -1
var _closing: bool = false
var _font: Font = null
var _sb_panel: StyleBoxFlat = null
var _sb_card: StyleBoxFlat = null
var _sb_row_sel: StyleBoxFlat = null
var _sb_row_hover: StyleBoxFlat = null
var _sb_cat_sel: StyleBoxFlat = null

var _search: LineEdit = null
var _scroll: ScrollContainer = null
var _vbox: VBoxContainer = null
var _top_spacer: Control = null
var _bottom_spacer: Control = null
var _rows: Array[Control] = []
var _rename_btn: Button = null
var _close_btn: Button = null
var _prompt: NamePrompt = null

# Layout geometry (canvas units), computed in _layout().
var _w: float = 1600.0
var _h: float = 900.0
var _margin: float = 28.0
var _header_h: float = 124.0
var _left_rect: Rect2 = Rect2()
var _mid_rect: Rect2 = Rect2()
var _right_rect: Rect2 = Rect2()
var _signal_rect: Rect2 = Rect2()
var _cat_rects: Array[Rect2] = []
var _cat_y: float = 0.0
var _cat_row_h: float = 32.0
var _hover_cat: int = -1
var _scroll_rect: Rect2 = Rect2()

## Row control: draws through its host LogbookScreen and reports clicks.
class EntryRow extends Control:
	var host: Control = null
	var index: int = -1
	var record: Dictionary = {}
	var hovered: bool = false

	func _init() -> void:
		custom_minimum_size = Vector2(0.0, ROW_H)
		mouse_filter = Control.MOUSE_FILTER_STOP
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		focus_mode = Control.FOCUS_NONE

	func _gui_input(event: InputEvent) -> void:
		if event is InputEventMouseButton:
			var mb := event as InputEventMouseButton
			if mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT and host != null and index >= 0:
				accept_event()
				host.call("_row_clicked", index)

	func _notification(what: int) -> void:
		if what == NOTIFICATION_MOUSE_ENTER:
			hovered = true
			queue_redraw()
		elif what == NOTIFICATION_MOUSE_EXIT:
			hovered = false
			queue_redraw()

	func _draw() -> void:
		if host == null:
			return
		var rec: Dictionary = record
		if rec.is_empty() or index < 0:
			return
		var hs := host as LogbookScreen
		if hs == null:
			return
		var font: Font = hs._font if hs._font != null else ThemeDB.fallback_font
		var sz := size
		var rect := Rect2(2.0, 2.0, maxf(sz.x - 4.0, 10.0), ROW_H - 4.0)
		var is_sel := index == hs.selected
		var sb_sel: StyleBoxFlat = hs._sb_row_sel
		var sb_hover: StyleBoxFlat = hs._sb_row_hover
		if is_sel and sb_sel != null:
			draw_style_box(sb_sel, rect)
		elif hovered and sb_hover != null:
			draw_style_box(sb_hover, rect)
		else:
			draw_line(Vector2(8.0, ROW_H - 1.0), Vector2(maxf(sz.x - 8.0, 8.0), ROW_H - 1.0), Color(1, 1, 1, 0.055), 1.0)
		# Icon (with vector diamond fallback).
		var kind := str(rec.get("kind", ""))
		var ic_name := str(KIND_ICON.get(kind, "scan"))
		var ic: Texture2D = Art.icon(ic_name)
		var icon_rect := Rect2(12.0, (ROW_H - 18.0) * 0.5, 18.0, 18.0)
		var ic_col: Color = hs._kind_color(kind, is_sel)
		if ic != null:
			draw_texture_rect(ic, icon_rect, false, ic_col)
		else:
			var c0 := icon_rect.position + Vector2(9.0, 9.0)
			draw_colored_polygon(PackedVector2Array([c0 + Vector2(0, -7), c0 + Vector2(7, 0), c0 + Vector2(0, 7), c0 + Vector2(-7, 0)]), ic_col)
		# Name + subtitle.
		var icon_r := 40.0
		var is_new := bool(rec.get("is_new", false))
		var scanned := bool(rec.get("scanned", false))
		var badge_w := 62.0 if is_new else (18.0 if scanned else 0.0)
		var text_w := maxf(sz.x - icon_r - 14.0 - badge_w, 40.0)
		var name_col := Color(0.95, 1.0, 0.99, 1.0) if is_sel else UiTheme.TEXT
		var nm := hs._fit_text(str(rec.get("name", "")), 16, text_w)
		draw_string(font, Vector2(icon_r, 25.0), nm, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 16, name_col)
		var sub := str(KIND_LABEL.get(kind, kind.capitalize())).to_upper()
		var where := str(rec.get("where", ""))
		if where != "":
			sub += "  ·  " + where
		var sub_fit := hs._fit_text(sub, 12, maxf(sz.x - icon_r - 16.0, 40.0))
		draw_string(font, Vector2(icon_r, 46.0), sub_fit, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 12, UiTheme.TEXT_DIM if not is_sel else Color(0.72, 0.92, 0.90, 1.0))
		# NEW badge / scanned tick.
		if is_new:
			var bw := 40.0
			var br := Rect2(sz.x - bw - 12.0, (ROW_H - 18.0) * 0.5, bw, 18.0)
			var badge_style: StyleBoxFlat = hs._badge_style()
			if badge_style != null:
				draw_style_box(badge_style, br)
			draw_string(font, Vector2(br.position.x + 7.0, br.position.y + 13.0), "NEW", HORIZONTAL_ALIGNMENT_LEFT, -1.0, 11, Color(0.06, 0.06, 0.04, 1.0))
		elif scanned:
			var tx := sz.x - 26.0
			var ty2 := ROW_H * 0.5
			draw_polyline(PackedVector2Array([Vector2(tx - 5.0, ty2), Vector2(tx - 1.0, ty2 + 4.0), Vector2(tx + 6.0, ty2 - 5.0)]), Color(UiTheme.TEAL.r, UiTheme.TEAL.g, UiTheme.TEAL.b, 0.85), 2.0, true)

# --- lifecycle --------------------------------------------------------------------------------

func setup(args: Dictionary) -> void:
	_args = args

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_ALL
	clip_contents = true
	theme = UiTheme.make_theme()
	_opened_frame = Engine.get_process_frames()
	_font = ThemeDB.fallback_font
	_sb_panel = UiTheme.panel_style(Color(0.024, 0.043, 0.062, 0.90), Color(UiTheme.BORDER.r, UiTheme.BORDER.g, UiTheme.BORDER.b, 0.55), 10, 1)
	_sb_card = UiTheme.panel_style(Color(0.035, 0.062, 0.082, 0.92), Color(UiTheme.AMBER.r, UiTheme.AMBER.g, UiTheme.AMBER.b, 0.35), 8, 1)
	_sb_row_sel = UiTheme.panel_style(Color(0.065, 0.22, 0.215, 0.85), Color(UiTheme.TEAL.r, UiTheme.TEAL.g, UiTheme.TEAL.b, 0.75), 7, 1)
	_sb_row_hover = UiTheme.panel_style(Color(0.05, 0.10, 0.12, 0.65), Color(UiTheme.TEAL.r, UiTheme.TEAL.g, UiTheme.TEAL.b, 0.25), 7, 1)
	_sb_cat_sel = UiTheme.panel_style(Color(UiTheme.TEAL.r * 0.14, UiTheme.TEAL.g * 0.24, UiTheme.TEAL.b * 0.24, 0.92), Color(UiTheme.TEAL.r, UiTheme.TEAL.g, UiTheme.TEAL.b, 0.55), 6, 1)
	_resolve_discoveries()
	if _args.has("category"):
		category = str(_args["category"])
	if _args.has("search"):
		query = str(_args["search"])
	_build_children()
	resized.connect(_on_resized)
	_layout()
	_refresh("")
	focus.call_deferred()

func focus() -> void:
	if is_inside_tree():
		grab_focus()

func _exit_tree() -> void:
	if _prompt != null and is_instance_valid(_prompt):
		_prompt.keep()

func _resolve_discoveries() -> void:
	var dv: Variant = _args.get("discoveries", null)
	if dv is Discoveries:
		discoveries = dv as Discoveries
		return
	if discoveries != null:
		return
	var mv: Variant = Game.main
	if mv != null and is_instance_valid(mv):
		var gv: Variant = (mv as Object).get("discoveries")
		if gv is Discoveries:
			discoveries = gv as Discoveries
			return
	for k_v: Variant in Save.providers.keys():
		var pv: Variant = Save.providers[k_v]
		if pv is Discoveries and is_instance_valid(pv):
			discoveries = pv as Discoveries
			return

func _build_children() -> void:
	_search = LineEdit.new()
	_search.name = "SearchField"
	_search.placeholder_text = "Search logbook..."
	_search.max_length = 48
	_search.clear_button_enabled = true
	_search.add_theme_font_size_override("font_size", 16)
	_search.add_theme_color_override("font_color", UiTheme.TEXT)
	_search.add_theme_color_override("font_placeholder_color", UiTheme.TEXT_FAINT)
	_search.add_theme_stylebox_override("normal", UiTheme.button_style(Color(0.018, 0.032, 0.050, 0.96), Color(UiTheme.BORDER.r, UiTheme.BORDER.g, UiTheme.BORDER.b, 0.50), 1, 12.0, 6.0))
	_search.add_theme_stylebox_override("focus", UiTheme.button_style(Color(0.024, 0.045, 0.062, 0.98), UiTheme.TEAL, 2, 12.0, 6.0))
	_search.text_changed.connect(_on_search_changed)
	_search.text_submitted.connect(_on_search_submitted)
	add_child(_search)
	_scroll = ScrollContainer.new()
	_scroll.name = "EntryScroll"
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_scroll.clip_contents = true
	_scroll.focus_mode = Control.FOCUS_NONE
	_scroll.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	add_child(_scroll)
	_vbox = VBoxContainer.new()
	_vbox.name = "Rows"
	_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_vbox.add_theme_constant_override("separation", 0)
	_scroll.add_child(_vbox)
	_top_spacer = Control.new()
	_top_spacer.custom_minimum_size = Vector2(0, 0)
	_top_spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_vbox.add_child(_top_spacer)
	for i in ROW_POOL:
		var row := EntryRow.new()
		row.host = self
		row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_vbox.add_child(row)
		_rows.append(row)
	_bottom_spacer = Control.new()
	_bottom_spacer.custom_minimum_size = Vector2(0, 0)
	_bottom_spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_vbox.add_child(_bottom_spacer)
	var vs := _scroll.get_v_scroll_bar()
	if vs != null:
		vs.value_changed.connect(_on_scroll_changed)
	_rename_btn = UiTheme.make_button("Rename", true)
	_rename_btn.name = "RenameButton"
	_rename_btn.alignment = HORIZONTAL_ALIGNMENT_CENTER
	_rename_btn.custom_minimum_size = Vector2(148, 42)
	_rename_btn.add_theme_font_size_override("font_size", 18)
	_rename_btn.focus_mode = Control.FOCUS_NONE
	_rename_btn.pressed.connect(_on_rename_pressed)
	add_child(_rename_btn)
	_close_btn = UiTheme.make_button("Close  (J / Esc)")
	_close_btn.name = "CloseButton"
	_close_btn.alignment = HORIZONTAL_ALIGNMENT_CENTER
	_close_btn.custom_minimum_size = Vector2(156, 36)
	_close_btn.add_theme_font_size_override("font_size", 15)
	_close_btn.focus_mode = Control.FOCUS_NONE
	_close_btn.pressed.connect(_close)
	add_child(_close_btn)
	if _search != null and query != "":
		_search.text = query

func _on_resized() -> void:
	_layout()
	queue_redraw()

func _layout() -> void:
	_w = size.x if size.x > 100.0 else 1600.0
	_h = size.y if size.y > 100.0 else 900.0
	_margin = 28.0 if _w >= 1400.0 else 20.0
	_header_h = 112.0 if _h < 800.0 else 122.0
	var content_top := _header_h
	var content_h := maxf(_h - content_top - _margin, 200.0)
	var left_w := clampf(_w * 0.17, 208.0, 276.0)
	var mid_w := clampf(_w * 0.27, 320.0, 450.0)
	var gap := 14.0
	var mid_x := _margin + left_w + gap
	var right_x := mid_x + mid_w + gap
	var right_w := maxf(_w - _margin - right_x, 260.0)
	_left_rect = Rect2(_margin, content_top, left_w, content_h)
	_mid_rect = Rect2(mid_x, content_top, mid_w, content_h)
	_right_rect = Rect2(right_x, content_top, right_w, content_h)
	if _close_btn != null:
		_close_btn.position = Vector2(_w - _margin - 156.0, 18.0)
		_close_btn.size = Vector2(156.0, 36.0)
	if _search != null:
		_search.position = Vector2(_left_rect.position.x + 8.0, _left_rect.position.y + 10.0)
		_search.size = Vector2(left_w - 16.0, 38.0)
	_cat_y = _left_rect.position.y + 58.0
	var cats_h := content_h - 64.0
	_cat_row_h = clampf(cats_h / float(CATEGORIES.size()), 25.0, 37.0)
	_cat_rects.clear()
	for i in CATEGORIES.size():
		_cat_rects.append(Rect2(_left_rect.position.x + 5.0, _cat_y + float(i) * _cat_row_h, left_w - 10.0, _cat_row_h - 2.0))
	_scroll_rect = Rect2(mid_x + 6.0, content_top + 8.0, mid_w - 12.0, content_h - 16.0)
	if _scroll != null:
		_scroll.position = _scroll_rect.position
		_scroll.size = _scroll_rect.size
	if _rename_btn != null:
		_rename_btn.position = Vector2(_right_rect.position.x + right_w - 16.0 - 148.0, _right_rect.position.y + content_h - 14.0 - 42.0)
		_rename_btn.size = Vector2(148.0, 42.0)

# --- data -------------------------------------------------------------------------------------

func _category_def(cat_id: String) -> Dictionary:
	for c: Dictionary in CATEGORIES:
		if str(c.get("id", "")) == cat_id:
			return c
	return CATEGORIES[0]

func _entry_matches(e: Dictionary, q: String) -> bool:
	if q == "":
		return true
	if str(e.get("name", "")).to_lower().find(q) >= 0:
		return true
	if str(e.get("desc", "")).to_lower().find(q) >= 0:
		return true
	if str(e.get("where", "")).to_lower().find(q) >= 0:
		return true
	var facts_v: Variant = e.get("facts", [])
	if facts_v is Array:
		for f_v: Variant in (facts_v as Array):
			if str(f_v).to_lower().find(q) >= 0:
				return true
	return false

func _species_records(q: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var tab: Variant = DB.table("species")
	if not (tab is Dictionary):
		return out
	for sid_v: Variant in (tab as Dictionary):
		var sid := str(sid_v)
		var sv: Variant = (tab as Dictionary)[sid_v]
		if not (sv is Dictionary):
			continue
		var sp: Dictionary = sv
		var name := str(sp.get("name", sid.capitalize()))
		var lang: Dictionary = sp.get("language", {}) if sp.get("language", {}) is Dictionary else {}
		var lang_name := str(lang.get("name", "Unknown"))
		if q != "":
			var hay := (name + " " + sid + " " + str(sp.get("notes", "")) + " " + lang_name).to_lower()
			if hay.find(q) < 0:
				var words_v: Variant = sp.get("words", [])
				var hit := false
				if words_v is Array:
					for w_v: Variant in (words_v as Array):
						if w_v is Dictionary:
							var eng := str((w_v as Dictionary).get("english", ""))
							var wrd := str((w_v as Dictionary).get("word", ""))
							if eng.to_lower().find(q) >= 0 or wrd.to_lower().find(q) >= 0:
								hit = true
								break
				if not hit:
					continue
		out.append({"type": "species", "id": "species:" + sid, "kind": "species", "species_id": sid, "name": name, "where": lang_name, "scanned": true, "is_new": false})
	return out

func _signal_records(q: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if discoveries == null or discoveries.signals == null:
		return out
	var steps: Array = discoveries.signals.steps()
	var done := discoveries.story_step
	for i in steps.size():
		var sv: Variant = steps[i]
		if not (sv is Dictionary):
			continue
		var step: Dictionary = sv
		var status := "locked"
		if i < done:
			status = "completed"
		elif i == done:
			status = "current"
		var title := str(step.get("title", "Signal"))
		var name := title if status != "locked" else "Unresolved Signal %d" % (i + 1)
		if q != "":
			var hay := (name + " " + str(step.get("objective", "")) + " " + str(step.get("hint_text", "")) + " " + str(step.get("clue", "")) + " " + status).to_lower()
			if status == "locked":
				hay = (name + " " + status).to_lower()
			if hay.find(q) < 0:
				continue
		out.append({"type": "signal", "id": "signal:%d" % i, "kind": "signal", "step_index": i, "name": name, "where": status.capitalize(), "status": status, "scanned": true, "is_new": false})
	return out

func _story_records(q: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if discoveries == null or discoveries.signals == null:
		return out
	var steps: Array = discoveries.signals.steps()
	var done := discoveries.story_step
	for i in mini(done, steps.size()):
		var sv: Variant = steps[i]
		if not (sv is Dictionary):
			continue
		var step: Dictionary = sv
		var title := str(step.get("title", "Signal"))
		var clue := str(step.get("clue", ""))
		if q != "" and (title + " " + clue).to_lower().find(q) < 0:
			continue
		out.append({"type": "story", "id": "story:%d" % i, "kind": "story", "step_index": i, "name": title + " — Clue", "where": "Recovered clue", "scanned": true, "is_new": false})
	return out

func _rebuild_records() -> void:
	records.clear()
	if discoveries == null:
		return
	var q := query.strip_edges().to_lower()
	var cat := _category_def(category)
	if cat.has("virtual"):
		var vk := str(cat["virtual"])
		if vk == "species":
			records = _species_records(q)
		elif vk == "signals":
			records = _signal_records(q)
		else:
			records = _story_records(q)
		return
	var kinds: Array = cat.get("kinds", [])
	for id_v: Variant in discoveries.entries:
		var e_v: Variant = discoveries.entries[id_v]
		if not (e_v is Dictionary):
			continue
		var e: Dictionary = e_v
		var k := str(e.get("kind", ""))
		if not kinds.is_empty() and not kinds.has(k):
			continue
		if not _entry_matches(e, q):
			continue
		var id := str(e.get("id", id_v))
		records.append({
			"type": "entry",
			"id": id,
			"kind": k,
			"name": str(e.get("name", "")),
			"where": str(e.get("where", "")),
			"scanned": bool(e.get("scanned", true)),
			"is_new": discoveries.is_new(id),
		})

## Rebuilds the filtered list. keep_id keeps the same entry selected when possible.
func _refresh(keep_id: String = "") -> void:
	var want_id := keep_id
	if want_id == "" and selected >= 0 and selected < records.size():
		want_id = str(records[selected].get("id", ""))
	_rebuild_records()
	selected = -1
	if want_id != "":
		for i in records.size():
			if str(records[i].get("id", "")) == want_id:
				selected = i
				break
	if selected < 0 and not records.is_empty():
		selected = 0
	if _scroll != null:
		_scroll.scroll_vertical = 0
	_update_rows()
	_update_buttons()
	queue_redraw()

func _update_rows() -> void:
	if _scroll == null or _top_spacer == null:
		return
	var total := records.size()
	var first := 0
	if total > 0:
		first = clampi(int(floor(float(_scroll.scroll_vertical) / ROW_H)), 0, maxi(total - 1, 0))
	_top_spacer.custom_minimum_size = Vector2(0.0, float(first) * ROW_H)
	var shown_end := mini(first + ROW_POOL, total)
	_bottom_spacer.custom_minimum_size = Vector2(0.0, float(maxi(total - shown_end, 0)) * ROW_H)
	for i in _rows.size():
		var row := _rows[i]
		var ridx := first + i
		row.set("index", ridx if ridx < total else -1)
		row.set("record", records[ridx] if ridx < total else {})
		row.visible = ridx < total
		row.queue_redraw()

func _update_buttons() -> void:
	if _rename_btn == null:
		return
	var rec := selected_record()
	var can_rename := not rec.is_empty() and str(rec.get("type", "")) == "entry"
	_rename_btn.visible = can_rename
	_rename_btn.disabled = not can_rename

func _on_scroll_changed(_v: float) -> void:
	_update_rows()

func _on_search_changed(text: String) -> void:
	query = text
	_refresh()
	_update_rows()

func _on_search_submitted(_text: String) -> void:
	if is_inside_tree():
		grab_focus()

## Programmatic search (tests / tools): sets the search field text and filters the list.
func set_search(text: String) -> void:
	query = text
	if _search != null and _search.text != text:
		_search.text = text
	_refresh()

func visible_row_count() -> int:
	var n := 0
	for row: Control in _rows:
		if row.visible and int(row.get("index")) >= 0:
			n += 1
	return n

## Number of records currently listed (after category + search filtering).
func record_count() -> int:
	return records.size()

## Number of reusable row controls in the pool (always 14).
func row_pool_size() -> int:
	return _rows.size()

## Plain data view of the selected record (tests / tools): title, kind, desc, facts, etc.
func selected_detail() -> Dictionary:
	var rec := selected_record()
	if rec.is_empty():
		return {}
	var type := str(rec.get("type", "entry"))
	var out := {
		"type": type,
		"id": str(rec.get("id", "")),
		"kind": str(rec.get("kind", "")),
		"title": str(rec.get("name", "")),
		"where": str(rec.get("where", "")),
		"desc": "",
		"facts": [],
	}
	match type:
		"entry":
			if discoveries != null:
				var e := discoveries.entry(str(rec.get("id", "")))
				out["kind"] = str(e.get("kind", ""))
				out["title"] = str(e.get("name", ""))
				out["where"] = str(e.get("where", ""))
				out["desc"] = str(e.get("desc", ""))
				out["facts"] = e.get("facts", [])
				out["reward_paid"] = int(e.get("reward_paid", 0))
				out["first_seen_time"] = float(e.get("first_seen_time", 0.0))
				out["named_by_player"] = bool(e.get("named_by_player", false))
		"species":
			var tab: Variant = DB.table("species")
			var sid := str(rec.get("species_id", ""))
			if tab is Dictionary and (tab as Dictionary).has(sid):
				var sp: Dictionary = (tab as Dictionary)[sid]
				out["title"] = str(sp.get("name", sid))
				out["desc"] = str(sp.get("notes", ""))
				out["facts"] = sp.get("traits", [])
		"signal":
			if discoveries != null and discoveries.signals != null:
				var step := discoveries.signals.step_at(int(rec.get("step_index", 0)))
				out["title"] = str(rec.get("name", ""))
				out["desc"] = str(step.get("objective", ""))
				out["status"] = str(rec.get("status", ""))
				out["facts"] = [str(step.get("hint_text", "")), "reward %d cr" % int(step.get("reward_credits", 0))]
				if str(rec.get("status", "")) == "completed":
					out["clue"] = str(step.get("clue", ""))
		"story":
			if discoveries != null and discoveries.signals != null:
				var step2 := discoveries.signals.step_at(int(rec.get("step_index", 0)))
				out["title"] = str(step2.get("title", ""))
				out["desc"] = str(step2.get("clue", ""))
				out["facts"] = [str(step2.get("hint_text", ""))]
	return out

# --- selection / categories -------------------------------------------------------------------

## Selects the record at list index `idx`; scrolls it into view if needed.
func select_index(idx: int, scroll_to: bool = true) -> void:
	if idx < 0 or idx >= records.size():
		return
	selected = idx
	if scroll_to and _scroll != null:
		var sv := float(_scroll.scroll_vertical)
		var top := float(idx) * ROW_H
		var h := _scroll.size.y if _scroll.size.y > 10.0 else _scroll_rect.size.y
		if top < sv or top + ROW_H > sv + h:
			# Put the selected row at the top of the view; the ScrollContainer clamps near the end.
			_scroll.scroll_vertical = int(top)
		_update_rows()
		_update_rows.call_deferred()
	_update_buttons()
	for row: Control in _rows:
		row.queue_redraw()
	queue_redraw()

func select_id(id: String) -> bool:
	for i in records.size():
		if str(records[i].get("id", "")) == id:
			select_index(i)
			return true
	return false

func selected_record() -> Dictionary:
	if selected < 0 or selected >= records.size():
		return {}
	return records[selected]

func selected_id() -> String:
	var rec := selected_record()
	return str(rec.get("id", "")) if not rec.is_empty() else ""

func _row_clicked(idx: int) -> void:
	if _search != null and _search.has_focus():
		_search.release_focus()
	if is_inside_tree():
		grab_focus()
	select_index(idx)

func _move_selection(delta: int) -> void:
	if records.is_empty():
		return
	var nxt := selected + delta
	if selected < 0:
		nxt = 0
	select_index(clampi(nxt, 0, records.size() - 1))

func set_category(cat_id: String) -> bool:
	for c: Dictionary in CATEGORIES:
		if str(c.get("id", "")) == cat_id:
			category = cat_id
			_refresh()
			return true
	return false

func _cycle_category(dir: int) -> void:
	var idx := 0
	for i in CATEGORIES.size():
		if str(CATEGORIES[i].get("id", "")) == category:
			idx = i
			break
	var n := CATEGORIES.size()
	idx = (idx + dir + n) % n
	category = str(CATEGORIES[idx].get("id", "all"))
	_refresh()

func category_counts() -> Dictionary:
	var out: Dictionary = {}
	if discoveries == null:
		for c_v: Dictionary in CATEGORIES:
			out[str(c_v.get("id", ""))] = 0
		return out
	var total := discoveries.entries.size()
	out["all"] = total
	for c: Dictionary in CATEGORIES:
		var cid := str(c.get("id", ""))
		if cid == "all":
			continue
		if c.has("virtual"):
			var vk := str(c["virtual"])
			if vk == "species":
				var tab: Variant = DB.table("species")
				out[cid] = (tab as Dictionary).size() if tab is Dictionary else 0
			elif vk == "signals":
				out[cid] = discoveries.signals.total() if discoveries.signals != null else 0
			else:
				out[cid] = discoveries.story_step
			continue
		var kinds: Array = c.get("kinds", [])
		var n := 0
		for id_v: Variant in discoveries.entries:
			var e_v: Variant = discoveries.entries[id_v]
			if e_v is Dictionary and kinds.has(str((e_v as Dictionary).get("kind", ""))):
				n += 1
		out[cid] = n
	return out

# --- rename -----------------------------------------------------------------------------------

func _on_rename_pressed() -> void:
	begin_rename()

## Opens the NamePrompt modal for the selected entry and returns it (null for virtual rows).
func begin_rename() -> NamePrompt:
	var rec := selected_record()
	if rec.is_empty() or str(rec.get("type", "")) != "entry" or discoveries == null:
		return null
	if _prompt != null and is_instance_valid(_prompt):
		return _prompt
	var id := str(rec.get("id", ""))
	var e := discoveries.entry(id)
	if e.is_empty():
		return null
	var np := NamePrompt.new()
	np.name = "NamePrompt"
	np.configure(id, str(e.get("name", "")), discoveries)
	np.confirmed.connect(_on_rename_confirmed)
	np.closed.connect(_on_prompt_closed)
	_prompt = np
	add_child(np)
	np.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	return np

func active_prompt() -> NamePrompt:
	if _prompt != null and is_instance_valid(_prompt):
		return _prompt
	return null

func _on_rename_confirmed(_new_name: String) -> void:
	var rec := selected_record()
	var keep := str(rec.get("id", "")) if not rec.is_empty() else ""
	_refresh(keep)

func _on_prompt_closed() -> void:
	_prompt = null
	if is_inside_tree():
		grab_focus()
	queue_redraw()

## Convenience for tests / tools: renames the selected entry through the prompt path.
func rename_selected(new_name: String) -> bool:
	var id := selected_id()
	if id == "" or discoveries == null:
		return false
	var np := begin_rename()
	if np == null:
		return false
	np.confirm_with(new_name)
	return true

# --- input ------------------------------------------------------------------------------------

func _input(event: InputEvent) -> void:
	if Engine.get_process_frames() <= _opened_frame:
		return
	if _closing:
		return
	if _prompt != null and is_instance_valid(_prompt):
		return
	if not (event is InputEventKey):
		return
	var k := event as InputEventKey
	if not k.pressed or k.echo:
		return
	var key := k.keycode if k.keycode != 0 else k.physical_keycode
	if _search != null and _search.has_focus():
		if key == KEY_ESCAPE:
			accept_event()
			_close()
		elif key == KEY_TAB:
			accept_event()
			_search.release_focus()
			grab_focus()
			_cycle_category(-1 if k.shift_pressed else 1)
		elif key == KEY_DOWN or key == KEY_UP:
			accept_event()
			_search.release_focus()
			grab_focus()
			if key == KEY_DOWN:
				_move_selection(1)
			else:
				_move_selection(-1)
		return
	match key:
		KEY_ESCAPE, KEY_J:
			accept_event()
			_close()
		KEY_TAB:
			accept_event()
			_cycle_category(-1 if k.shift_pressed else 1)
		KEY_UP:
			accept_event()
			_move_selection(-1)
		KEY_DOWN:
			accept_event()
			_move_selection(1)
		KEY_PAGEUP:
			accept_event()
			_move_selection(-ROW_POOL)
		KEY_PAGEDOWN:
			accept_event()
			_move_selection(ROW_POOL)
		KEY_HOME:
			accept_event()
			select_index(0)
		KEY_END:
			accept_event()
			if not records.is_empty():
				select_index(records.size() - 1)
		KEY_ENTER, KEY_KP_ENTER:
			accept_event()
			begin_rename()

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		var hc := -1
		for i in _cat_rects.size():
			if _cat_rects[i].has_point(mm.position):
				hc = i
				break
		if hc != _hover_cat:
			_hover_cat = hc
			queue_redraw()
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
			for i in _cat_rects.size():
				if _cat_rects[i].has_point(mb.position):
					if _search != null:
						_search.release_focus()
					grab_focus()
					set_category(str(CATEGORIES[i].get("id", "all")))
					accept_event()
					return

func _close() -> void:
	if _closing:
		return
	_closing = true
	if _prompt != null and is_instance_valid(_prompt):
		_prompt.keep()
	closed.emit()

# --- drawing ----------------------------------------------------------------------------------

func _fmt_int(n: int) -> String:
	var s := str(maxi(n, 0))
	var out := ""
	while s.length() > 3:
		out = " " + s.substr(s.length() - 3) + out
		s = s.substr(0, s.length() - 3)
	return s + out

func _fmt_time(sec: float) -> String:
	var t := maxi(0, int(sec))
	var m := t / 60
	var s := t % 60
	var hrs := m / 60
	return "%02d:%02d:%02d" % [hrs, m % 60, s]

func _fit_text(text: String, font_size: int, max_w: float) -> String:
	if _font == null:
		return text
	if max_w <= 4.0:
		return ""
	if _font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, font_size).x <= max_w:
		return text
	var cut := text
	while cut.length() > 1 and _font.get_string_size(cut + "...", HORIZONTAL_ALIGNMENT_LEFT, -1.0, font_size).x > max_w:
		cut = cut.substr(0, cut.length() - 1)
	return cut.strip_edges() + "..."

func _sig_line() -> Dictionary:
	if discoveries == null or discoveries.signals == null:
		return {}
	var info := discoveries.signals.current()
	if info.is_empty():
		return {}
	if not bool(info.get("completed", false)) and int(info.get("target_system_id", -1)) < 0:
		return {}
	return info

func _draw() -> void:
	if _font == null:
		_font = ThemeDB.fallback_font
	# Backdrop.
	draw_rect(Rect2(0, 0, _w, _h), Color(0.010, 0.018, 0.030, 0.985), true)
	draw_rect(Rect2(0, 0, _w, 3.0), Color(UiTheme.TEAL.r, UiTheme.TEAL.g, UiTheme.TEAL.b, 0.55), true)
	# Column panels.
	draw_style_box(_sb_panel, _left_rect)
	draw_style_box(_sb_panel, _mid_rect)
	draw_style_box(_sb_panel, _right_rect)
	_draw_header()
	_draw_categories()
	_draw_detail()
	if records.is_empty():
		var msg := "No entries yet - scan something with R."
		if query.strip_edges() != "":
			msg = "Nothing in this category matches your search."
		elif _category_def(category).has("virtual") and category == "story":
			msg = "No clues recovered yet. Follow the signal trail."
		elif _category_def(category).has("virtual") and category == "signals":
			msg = "No signals available."
		var my := _mid_rect.position.y + _mid_rect.size.y * 0.45
		var mw := _font.get_string_size(msg, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 16).x
		draw_string(_font, Vector2(_mid_rect.position.x + (_mid_rect.size.x - mw) * 0.5, my), msg, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 16, UiTheme.TEXT_DIM)

func _draw_header() -> void:
	draw_string(_font, Vector2(_margin + 4.0, 48.0), "DISCOVERY LOGBOOK", HORIZONTAL_ALIGNMENT_LEFT, -1.0, 28, UiTheme.TEAL)
	var n_entries := discoveries.count() if discoveries != null else 0
	var earned := discoveries.credits_earned if discoveries != null else 0
	var totals := "Discovery Log — %d entries  ·  %s cr earned in first-scan rewards" % [n_entries, _fmt_int(earned)]
	var ty := 86.0 if _h >= 800.0 else 80.0
	draw_string(_font, Vector2(_margin + 4.0, ty), totals, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 16, UiTheme.TEXT_DIM)
	var tot_w := _font.get_string_size(totals, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 16).x
	var avail_x := _margin + 4.0 + tot_w + 26.0
	var avail_w := _w - _margin - avail_x
	if avail_w < 300.0:
		return
	var card_w := minf(760.0, avail_w)
	var card_x := _w - _margin - card_w
	var card_y := 58.0 if _h >= 800.0 else 54.0
	_signal_rect = Rect2(card_x, card_y, card_w, 54.0)
	draw_style_box(_sb_card, _signal_rect)
	# Diamond + compass tick.
	var dc := Vector2(card_x + 24.0, card_y + 27.0)
	var amber := UiTheme.AMBER
	var dpts := PackedVector2Array([dc + Vector2(0, -7), dc + Vector2(7, 0), dc + Vector2(0, 7), dc + Vector2(-7, 0), dc + Vector2(0, -7)])
	draw_polyline(dpts, amber, 2.0, true)
	draw_circle(dc, 2.0, amber)
	var info := _sig_line()
	if info.is_empty():
		draw_string(_font, Vector2(card_x + 44.0, card_y + 24.0), "SIGNAL TRAIL", HORIZONTAL_ALIGNMENT_LEFT, -1.0, 11, amber)
		draw_string(_font, Vector2(card_x + 44.0, card_y + 43.0), "No signal in range.", HORIZONTAL_ALIGNMENT_LEFT, card_w - 60.0, 14, UiTheme.TEXT_DIM)
		return
	var total_steps := int(info.get("total", 0))
	var done := int(info.get("completed_count", 0))
	if bool(info.get("completed", false)):
		draw_string(_font, Vector2(card_x + 44.0, card_y + 24.0), "SIGNAL TRAIL  ·  %d / %d" % [done, total_steps], HORIZONTAL_ALIGNMENT_LEFT, -1.0, 11, amber)
		draw_string(_font, Vector2(card_x + 44.0, card_y + 43.0), "All signals resolved - the mystery is yours. Free play continues.", HORIZONTAL_ALIGNMENT_LEFT, card_w - 60.0, 14, UiTheme.TEXT)
		return
	var step: Dictionary = info.get("step", {}) if info.get("step", {}) is Dictionary else {}
	var title := str(step.get("title", "Signal"))
	var hint_line := str(info.get("hint_line", ""))
	var dist := float(info.get("distance_ly", 0.0))
	var head := "SIGNAL TRAIL  ·  %d / %d" % [mini(done + 1, total_steps), total_steps]
	var hw := _font.get_string_size(head, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 11).x
	draw_string(_font, Vector2(card_x + 44.0, card_y + 22.0), head, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 11, amber)
	draw_string(_font, Vector2(card_x + 44.0 + hw + 12.0, card_y + 22.0), "·  " + title, HORIZONTAL_ALIGNMENT_LEFT, card_w - 40.0 - hw - 160.0, 15, Color(0.92, 0.98, 0.99, 1.0))
	var note := "MARKED ON GALAXY MAP"
	var nw := _font.get_string_size(note, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 10).x
	draw_string(_font, Vector2(card_x + card_w - 16.0 - nw, card_y + 22.0), note, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 10, Color(amber.r, amber.g, amber.b, 0.85))
	var line2 := hint_line + "  ·  %.1f ly" % dist
	draw_string(_font, Vector2(card_x + 44.0, card_y + 42.0), _fit_text(line2, 14, card_w - 58.0), HORIZONTAL_ALIGNMENT_LEFT, -1.0, 14, UiTheme.TEXT_DIM)

func _draw_categories() -> void:
	if _search != null:
		draw_string(_font, Vector2(_left_rect.position.x + 12.0, _left_rect.position.y + 38.0), "", HORIZONTAL_ALIGNMENT_LEFT, -1.0, 12, UiTheme.TEXT_FAINT)
	var counts := category_counts()
	for i in CATEGORIES.size():
		var c: Dictionary = CATEGORIES[i]
		var cid := str(c.get("id", ""))
		var rect := _cat_rects[i]
		var is_sel := cid == category
		if is_sel:
			draw_style_box(_sb_cat_sel, rect)
			draw_rect(Rect2(rect.position.x, rect.position.y + 5.0, 3.0, rect.size.y - 10.0), UiTheme.TEAL, true)
		elif i == _hover_cat:
			draw_rect(rect, Color(1, 1, 1, 0.045), true)
		var ty := rect.position.y + rect.size.y * 0.5 + 5.0
		var lab_col := Color(0.94, 1.0, 0.99, 1.0) if is_sel else UiTheme.TEXT_DIM
		draw_string(_font, Vector2(rect.position.x + 16.0, ty), str(c.get("label", cid)), HORIZONTAL_ALIGNMENT_LEFT, rect.size.x - 70.0, 16, lab_col)
		var cnt := int(counts.get(cid, 0))
		var cnt_txt := str(cnt)
		var cw := _font.get_string_size(cnt_txt, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 14).x
		var cnt_col := UiTheme.AMBER if is_sel else UiTheme.TEXT_FAINT
		draw_string(_font, Vector2(rect.position.x + rect.size.x - 12.0 - cw, ty), cnt_txt, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 14, cnt_col)
	# Small footer hint inside the left panel.
	var fy := _left_rect.position.y + _left_rect.size.y - 14.0
	draw_string(_font, Vector2(_left_rect.position.x + 14.0, fy), "Tab category  ·  ↑↓ select  ·  Enter rename", HORIZONTAL_ALIGNMENT_LEFT, _left_rect.size.x - 24.0, 11, UiTheme.TEXT_FAINT)

var _badge_style_cache: StyleBoxFlat = null
func _badge_style() -> StyleBoxFlat:
	if _badge_style_cache == null:
		_badge_style_cache = UiTheme.panel_style(UiTheme.AMBER, UiTheme.AMBER, 4, 0)
	return _badge_style_cache

func _kind_color(kind: String, is_sel: bool) -> Color:
	var c := UiTheme.TEAL
	match kind:
		"planet", "moon":
			c = UiTheme.GREEN
		"star":
			c = UiTheme.AMBER
		"anomaly", "ship":
			c = Color(0.72, 0.60, 1.0, 1.0)
		"wreck":
			c = Color(0.84, 0.62, 0.46, 1.0)
		"flora", "creature", "species":
			c = Color(0.55, 0.90, 0.60, 1.0)
		"mineral", "asteroid":
			c = Color(0.62, 0.82, 1.0, 1.0)
		"signal", "story":
			c = UiTheme.AMBER
		_:
			c = UiTheme.TEAL
	return Color(c.r, c.g, c.b, 1.0 if is_sel else 0.85)

# --- detail panel -----------------------------------------------------------------------------

func _draw_detail() -> void:
	var x := _right_rect.position.x + 24.0
	var y := _right_rect.position.y + 14.0
	var w := _right_rect.size.x - 48.0
	if w < 60.0:
		return
	var rec := selected_record()
	if rec.is_empty():
		draw_string(_font, Vector2(x, y + 60.0), "Select an entry to read it.", HORIZONTAL_ALIGNMENT_LEFT, -1.0, 17, UiTheme.TEXT_FAINT)
		return
	var type := str(rec.get("type", "entry"))
	match type:
		"species":
			_draw_species_detail(rec, x, y, w)
		"signal":
			_draw_signal_detail(rec, x, y, w)
		"story":
			_draw_story_detail(rec, x, y, w)
		_:
			_draw_entry_detail(rec, x, y, w)

func _draw_kind_tag(kind: String, x: float, y: float) -> float:
	var ic: Texture2D = Art.icon(str(KIND_ICON.get(kind, "scan")))
	if ic != null:
		draw_texture_rect(ic, Rect2(x, y, 16.0, 16.0), false, _kind_color(kind, true))
	draw_string(_font, Vector2(x + 24.0, y + 13.0), str(KIND_LABEL.get(kind, kind.capitalize())).to_upper(), HORIZONTAL_ALIGNMENT_LEFT, -1.0, 12, UiTheme.AMBER)
	return y + 24.0

func _draw_wrapped(text: String, x: float, y: float, w: float, font_size: int, color: Color, max_h: float = 10000.0) -> float:
	if text == "":
		return y
	var h := _font.get_multiline_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, w, font_size).y
	if h > max_h:
		h = max_h
	draw_multiline_string(_font, Vector2(x, y + font_size), text, HORIZONTAL_ALIGNMENT_LEFT, w, font_size, -1, color)
	return y + h

func _draw_facts(facts_v: Variant, x: float, y: float, w: float, max_items: int, max_h: float) -> float:
	if not (facts_v is Array):
		return y
	var facts: Array = facts_v
	var n := mini(max_items, facts.size())
	var start_y := y
	for i in n:
		if y + 26.0 > start_y + max_h:
			break
		draw_string(_font, Vector2(x + 16.0, y + 16.0), str(facts[i]), HORIZONTAL_ALIGNMENT_LEFT, w - 18.0, 15, UiTheme.TEXT)
		var dc := Vector2(x + 6.0, y + 11.0)
		draw_colored_polygon(PackedVector2Array([dc + Vector2(0, -4.5), dc + Vector2(4.5, 0), dc + Vector2(0, 4.5), dc + Vector2(-4.5, 0)]), UiTheme.AMBER)
		y += 26.0
	return y

func _draw_entry_detail(rec: Dictionary, x: float, y: float, w: float) -> void:
	if discoveries == null:
		return
	var e := discoveries.entry(str(rec.get("id", "")))
	if e.is_empty():
		return
	var kind := str(e.get("kind", "generic"))
	var bottom_limit := _right_rect.position.y + _right_rect.size.y - 76.0
	y = _draw_kind_tag(kind, x, y)
	var title := str(e.get("name", "Unknown"))
	draw_string(_font, Vector2(x, y + 30.0), _fit_text(title, 28, w), HORIZONTAL_ALIGNMENT_LEFT, -1.0, 28, Color(0.92, 0.99, 0.98, 1.0))
	y += 40.0
	var sub := str(e.get("where", "Unknown space"))
	if bool(e.get("named_by_player", false)):
		sub = "Named by you  ·  " + sub
	draw_string(_font, Vector2(x, y + 14.0), _fit_text(sub, 15, w), HORIZONTAL_ALIGNMENT_LEFT, -1.0, 15, UiTheme.TEAL)
	y += 28.0
	draw_line(Vector2(x, y), Vector2(x + w, y), Color(1, 1, 1, 0.09), 1.0)
	y += 16.0
	y = _draw_wrapped(str(e.get("desc", "")), x, y, w, 17, UiTheme.TEXT, maxf(bottom_limit - y - 150.0, 40.0))
	y += 16.0
	draw_string(_font, Vector2(x, y + 12.0), "SURVEY FACTS", HORIZONTAL_ALIGNMENT_LEFT, -1.0, 11, UiTheme.AMBER)
	y += 20.0
	y = _draw_facts(e.get("facts", []), x, y, w, 4, maxf(bottom_limit - y - 70.0, 40.0))
	# Footer metadata.
	var foot_y := _right_rect.position.y + _right_rect.size.y - 34.0
	var foot_x := x
	var t1 := "First scanned: %s" % _fmt_time(float(e.get("first_seen_time", 0.0)))
	draw_string(_font, Vector2(foot_x, foot_y), t1, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 13, UiTheme.TEXT_FAINT)
	var t1w := _font.get_string_size(t1, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 13).x
	var t2 := "Reward: +%s cr" % _fmt_int(int(e.get("reward_paid", 0)))
	draw_string(_font, Vector2(foot_x + t1w + 24.0, foot_y), t2, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 13, UiTheme.AMBER)

func _draw_species_detail(rec: Dictionary, x: float, y: float, w: float) -> void:
	var tab: Variant = DB.table("species")
	if not (tab is Dictionary):
		return
	var sid := str(rec.get("species_id", ""))
	var sv: Variant = (tab as Dictionary).get(sid, {})
	if not (sv is Dictionary):
		return
	var sp: Dictionary = sv
	var lang: Dictionary = sp.get("language", {}) if sp.get("language", {}) is Dictionary else {}
	y = _draw_kind_tag("species", x, y)
	draw_string(_font, Vector2(x, y + 30.0), _fit_text(str(sp.get("name", sid.capitalize())), 28, w), HORIZONTAL_ALIGNMENT_LEFT, -1.0, 28, Color(0.92, 0.99, 0.98, 1.0))
	y += 42.0
	draw_string(_font, Vector2(x, y + 14.0), "Intelligent species  ·  Language: %s" % str(lang.get("name", "Unknown")), HORIZONTAL_ALIGNMENT_LEFT, w, 15, UiTheme.TEAL)
	y += 30.0
	# Colour swatches.
	var cols_v: Variant = sp.get("colors", [])
	if cols_v is Array and (cols_v as Array).size() >= 3:
		var carr: Array = cols_v
		for s in 2:
			var r := clampf(float(carr[s * 3]), 0.0, 1.0)
			var g := clampf(float(carr[s * 3 + 1]), 0.0, 1.0)
			var b := clampf(float(carr[s * 3 + 2]), 0.0, 1.0)
			draw_rect(Rect2(x + float(s) * 34.0, y, 26.0, 10.0), Color(r, g, b, 1.0), true)
	y += 20.0
	y = _draw_wrapped(str(sp.get("notes", "")), x, y, w, 16, UiTheme.TEXT, 110.0)
	y += 12.0
	var traits: Array = sp.get("traits", []) if sp.get("traits", []) is Array else []
	var biome: Array = sp.get("biome_affinity", []) if sp.get("biome_affinity", []) is Array else []
	var f1 := "Traits: " + ", ".join(traits)
	var f2 := "Biome affinity: " + ", ".join(biome)
	draw_string(_font, Vector2(x, y + 14.0), _fit_text(f1, 14, w), HORIZONTAL_ALIGNMENT_LEFT, -1.0, 14, UiTheme.TEXT_DIM)
	y += 22.0
	draw_string(_font, Vector2(x, y + 14.0), _fit_text(f2, 14, w), HORIZONTAL_ALIGNMENT_LEFT, -1.0, 14, UiTheme.TEXT_DIM)
	y += 28.0
	var greetings: Array = sp.get("greetings", []) if sp.get("greetings", []) is Array else []
	if not greetings.is_empty():
		y = _draw_wrapped("\"" + str(greetings[0]) + "\"", x, y, w, 15, Color(0.95, 0.85, 0.60, 1.0), 70.0)
		y += 14.0
	var words: Array = sp.get("words", []) if sp.get("words", []) is Array else []
	if words.is_empty():
		return
	draw_string(_font, Vector2(x, y + 12.0), "VOCABULARY  ·  %d words" % words.size(), HORIZONTAL_ALIGNMENT_LEFT, -1.0, 11, UiTheme.AMBER)
	y += 20.0
	var bottom_limit := _right_rect.position.y + _right_rect.size.y - 38.0
	var col_w := (w - 20.0) * 0.5
	var rows_fit := int(floor(maxf(bottom_limit - y, 20.0) / 21.0))
	var max_show := clampi(rows_fit * 2, 4, words.size())
	var shown := 0
	var per_col := int(ceil(float(mini(max_show, words.size())) * 0.5))
	for i in mini(max_show, words.size()):
		var wv: Variant = words[i]
		if not (wv is Dictionary):
			continue
		var wd: Dictionary = wv
		var col := i / maxi(per_col, 1)
		var row := i % maxi(per_col, 1)
		var px := x + float(col) * (col_w + 20.0)
		var py := y + float(row) * 21.0
		var eng := str(wd.get("english", ""))
		var word := str(wd.get("word", ""))
		draw_string(_font, Vector2(px, py + 14.0), _fit_text(eng, 13, col_w * 0.42), HORIZONTAL_ALIGNMENT_LEFT, -1.0, 13, UiTheme.TEXT_DIM)
		draw_string(_font, Vector2(px + col_w * 0.42 + 6.0, py + 14.0), _fit_text(word, 14, col_w * 0.58 - 6.0), HORIZONTAL_ALIGNMENT_LEFT, -1.0, 14, Color(0.92, 0.98, 0.99, 1.0))
		shown += 1
	if shown < words.size() and rows_fit > 0:
		# Note that more words exist when the vocabulary list is cut short.
		var last_row := int(floor(float(max_show - 1) / maxi(per_col, 1)))
		var py2 := y + float(last_row + 1) * 21.0
		if py2 + 14.0 <= bottom_limit:
			draw_string(_font, Vector2(x, py2 + 12.0), "+ %d more words in the full lexicon" % (words.size() - shown), HORIZONTAL_ALIGNMENT_LEFT, -1.0, 12, UiTheme.TEXT_FAINT)

func _draw_signal_detail(rec: Dictionary, x: float, y: float, w: float) -> void:
	if discoveries == null or discoveries.signals == null:
		return
	var idx := int(rec.get("step_index", 0))
	var step := discoveries.signals.step_at(idx)
	if step.is_empty():
		return
	var status := str(rec.get("status", "locked"))
	var chip_col := UiTheme.TEXT_DIM
	match status:
		"current":
			chip_col = UiTheme.AMBER
		"completed":
			chip_col = UiTheme.TEAL
	y = _draw_kind_tag("signal", x, y)
	var title := str(step.get("title", "Signal"))
	draw_string(_font, Vector2(x, y + 30.0), _fit_text(title, 28, w), HORIZONTAL_ALIGNMENT_LEFT, -1.0, 28, Color(0.92, 0.99, 0.98, 1.0))
	y += 40.0
	var chip := "STEP %d / %d  ·  %s" % [idx + 1, discoveries.signals.total(), status.to_upper()]
	draw_string(_font, Vector2(x, y + 14.0), chip, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 12, chip_col)
	y += 30.0
	draw_line(Vector2(x, y), Vector2(x + w, y), Color(1, 1, 1, 0.09), 1.0)
	y += 16.0
	if status == "locked":
		draw_string(_font, Vector2(x, y + 16.0), "Complete the previous signal to reveal this objective.", HORIZONTAL_ALIGNMENT_LEFT, w, 16, UiTheme.TEXT_DIM)
		y += 30.0
		y = _draw_wrapped("The trail continues beyond the horizon of what you know so far.", x, y, w, 16, UiTheme.TEXT_FAINT, 80.0)
		return
	draw_string(_font, Vector2(x, y + 12.0), "OBJECTIVE", HORIZONTAL_ALIGNMENT_LEFT, -1.0, 11, UiTheme.AMBER)
	y += 20.0
	y = _draw_wrapped(str(step.get("objective", "")), x, y, w, 17, UiTheme.TEXT, 120.0)
	y += 14.0
	var info := discoveries.signals.current()
	if idx == discoveries.story_step and not info.is_empty():
		var hl := str(info.get("hint_line", ""))
		if hl != "":
			draw_string(_font, Vector2(x, y + 12.0), "SIGNAL TRAIL", HORIZONTAL_ALIGNMENT_LEFT, -1.0, 11, UiTheme.AMBER)
			y += 20.0
			y = _draw_wrapped("%s  ·  %.1f ly  ·  reward %s cr" % [hl, float(info.get("distance_ly", 0.0)), _fmt_int(int(step.get("reward_credits", 0)))], x, y, w, 15, UiTheme.TEAL, 90.0)
			y += 16.0
	draw_string(_font, Vector2(x, y + 12.0), "CLUE", HORIZONTAL_ALIGNMENT_LEFT, -1.0, 11, UiTheme.AMBER)
	y += 20.0
	if status == "completed":
		_draw_wrapped(str(step.get("clue", "")), x, y, w, 16, Color(0.95, 0.88, 0.72, 1.0), maxf(_right_rect.position.y + _right_rect.size.y - 30.0 - y, 40.0))
	else:
		draw_string(_font, Vector2(x, y + 16.0), "Locked - complete the objective to recover the clue.", HORIZONTAL_ALIGNMENT_LEFT, w, 15, UiTheme.TEXT_FAINT)

func _draw_story_detail(rec: Dictionary, x: float, y: float, w: float) -> void:
	if discoveries == null or discoveries.signals == null:
		return
	var idx := int(rec.get("step_index", 0))
	var step := discoveries.signals.step_at(idx)
	if step.is_empty():
		return
	y = _draw_kind_tag("story", x, y)
	draw_string(_font, Vector2(x, y + 30.0), _fit_text(str(step.get("title", "Clue")), 28, w), HORIZONTAL_ALIGNMENT_LEFT, -1.0, 28, Color(0.95, 0.88, 0.72, 1.0))
	y += 42.0
	draw_string(_font, Vector2(x, y + 14.0), "Recovered clue  ·  Step %d of %d" % [idx + 1, discoveries.signals.total()], HORIZONTAL_ALIGNMENT_LEFT, -1.0, 15, UiTheme.TEAL)
	y += 30.0
	draw_line(Vector2(x, y), Vector2(x + w, y), Color(1, 1, 1, 0.09), 1.0)
	y += 18.0
	y = _draw_wrapped(str(step.get("clue", "")), x, y, w, 18, Color(0.96, 0.93, 0.84, 1.0), maxf(_right_rect.position.y + _right_rect.size.y - 80.0 - y, 40.0))
	y += 18.0
	var hint := "Signal: " + str(step.get("hint_text", ""))
	if y + 20.0 < _right_rect.position.y + _right_rect.size.y - 20.0:
		draw_string(_font, Vector2(x, y + 14.0), _fit_text(hint, 14, w), HORIZONTAL_ALIGNMENT_LEFT, -1.0, 14, UiTheme.TEXT_DIM)
