class_name BuilderPalette
extends PanelContainer
## Left palette: category tabs with icons, search box, scrollable list of part buttons.

signal part_selected(def_id: String)
signal part_hovered(def_id: String)
signal part_unhovered()

const CATEGORIES: Array[Dictionary] = [
	{"key": "", "label": "All parts", "code": "ALL"},
	{"key": "structure", "label": "Structure", "code": "STR"},
	{"key": "defense", "label": "Defense", "code": "DEF"},
	{"key": "propulsion", "label": "Propulsion", "code": "PRO"},
	{"key": "power", "label": "Power", "code": "POW"},
	{"key": "control", "label": "Control", "code": "CTL"},
	{"key": "cargo", "label": "Cargo", "code": "CGO"},
	{"key": "weapons", "label": "Weapons", "code": "WPN"},
	{"key": "utility", "label": "Utility", "code": "UTL"},
	{"key": "crew", "label": "Crew", "code": "CRW"},
	{"key": "logic", "label": "Logic", "code": "LOG"},
	{"key": "station", "label": "Station", "code": "STN"},
]

var economy: Object = null
var active_part: String = ""

var _category: String = ""
var _search: String = ""
var _buttons: Dictionary = {}
var _tabs: Dictionary = {}
var _search_edit: LineEdit
var _list: VBoxContainer
var _scroll: ScrollContainer
var _heading: Label
var _count_label: Label
var _empty_label: Label
var _built: bool = false

func _init() -> void:
	custom_minimum_size = Vector2(330, 0)
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_theme_stylebox_override("panel", BuilderTheme.panel_box(BuilderTheme.BG_PANEL, BuilderTheme.BORDER, 6, 12))
	_build()

func _build() -> void:
	if _built:
		return
	_built = true
	var root := VBoxContainer.new()
	root.name = "PaletteRoot"
	root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_theme_constant_override("separation", 8)
	add_child(root)

	var header := HBoxContainer.new()
	header.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.add_child(header)
	var title := Label.new()
	title.text = "PARTS"
	title.add_theme_color_override("font_color", BuilderTheme.ACCENT)
	title.add_theme_font_size_override("font_size", 14)
	header.add_child(title)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(spacer)
	_count_label = Label.new()
	_count_label.name = "PaletteCount"
	_count_label.add_theme_color_override("font_color", BuilderTheme.TEXT_FAINT)
	_count_label.add_theme_font_size_override("font_size", 12)
	header.add_child(_count_label)

	_search_edit = LineEdit.new()
	_search_edit.name = "PaletteSearch"
	_search_edit.placeholder_text = "Search parts…"
	_search_edit.clear_button_enabled = true
	_search_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_search_edit.text_changed.connect(_on_search_changed)
	root.add_child(_search_edit)

	var grid := GridContainer.new()
	grid.name = "PaletteTabs"
	grid.columns = 6
	grid.add_theme_constant_override("h_separation", 4)
	grid.add_theme_constant_override("v_separation", 4)
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.add_child(grid)
	for cat_v: Variant in CATEGORIES:
		var cat: Dictionary = cat_v
		var btn := BuilderTabButton.new()
		btn.name = "Tab_" + (str(cat["key"]) if str(cat["key"]) != "" else "all")
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		btn.configure(str(cat["key"]), str(cat["label"]), str(cat["code"]))
		btn.pressed.connect(_on_tab_pressed.bind(str(cat["key"])))
		grid.add_child(btn)
		_tabs[str(cat["key"])] = btn
	(_tabs[""] as BuilderTabButton).set_active(true)

	_heading = Label.new()
	_heading.name = "PaletteHeading"
	_heading.add_theme_color_override("font_color", BuilderTheme.TEXT_DIM)
	_heading.add_theme_font_size_override("font_size", 12)
	root.add_child(_heading)

	_scroll = ScrollContainer.new()
	_scroll.name = "PaletteScroll"
	_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	root.add_child(_scroll)

	_list = VBoxContainer.new()
	_list.name = "PaletteList"
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override("separation", 4)
	_scroll.add_child(_list)

	_empty_label = Label.new()
	_empty_label.text = "No parts match your search."
	_empty_label.add_theme_color_override("font_color", BuilderTheme.TEXT_FAINT)
	_empty_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_empty_label.visible = false
	_list.add_child(_empty_label)

	_populate()
	_list.move_child(_empty_label, -1)
	_apply_filter()

func _cat_order(cat: String) -> int:
	for i in CATEGORIES.size():
		if str(CATEGORIES[i]["key"]) == cat:
			return i
	return CATEGORIES.size()

func _populate() -> void:
	var ids: Array[String] = []
	for id_v: Variant in DB.parts:
		ids.append(str(id_v))
	ids.sort_custom(func(a: String, b: String) -> bool:
		var da: Dictionary = DB.parts[a]
		var db: Dictionary = DB.parts[b]
		var oa := _cat_order(str(da.get("cat", "")))
		var ob := _cat_order(str(db.get("cat", "")))
		if oa != ob:
			return oa < ob
		var ta := int(da.get("tier", 1))
		var tb := int(db.get("tier", 1))
		if ta != tb:
			return ta < tb
		return str(da.get("name", a)) < str(db.get("name", b))
	)
	for def_id: String in ids:
		var def: Dictionary = DB.parts[def_id]
		var btn := BuilderPartButton.new()
		btn.name = "Part_" + def_id
		btn.configure(def_id, def)
		btn.pressed.connect(_on_part_pressed.bind(def_id))
		btn.mouse_entered.connect(_on_btn_hover.bind(def_id))
		btn.mouse_exited.connect(_on_btn_unhover.bind(def_id))
		_list.add_child(btn)
		_buttons[def_id] = btn

func set_economy(eco: Object) -> void:
	economy = eco
	refresh_locks()

func refresh_locks() -> void:
	for def_id_v: Variant in _buttons:
		var def_id := str(def_id_v)
		var btn: BuilderPartButton = _buttons[def_id]
		var locked := false
		var reason := ""
		if economy != null and economy.has_method("available"):
			var av: Variant = economy.call("available", def_id)
			locked = not BuilderModel.as_bool(av)
			if locked:
				reason = "Locked — not unlocked yet"
				if economy.has_method("unavailable_reason"):
					var r: Variant = economy.call("unavailable_reason", def_id)
					if r != null and str(r) != "":
						reason = str(r)
		btn.set_locked(locked, reason)
	if active_part != "" and is_locked(active_part):
		active_part = ""
		part_selected.emit("")

func is_locked(def_id: String) -> bool:
	if not _buttons.has(def_id):
		return false
	return (_buttons[def_id] as BuilderPartButton).locked

func set_active(def_id: String) -> void:
	if active_part == def_id:
		return
	active_part = def_id
	for id_v: Variant in _buttons:
		var btn: BuilderPartButton = _buttons[id_v]
		btn.set_selected(str(id_v) == def_id)

func _on_search_changed(text: String) -> void:
	_search = text.strip_edges().to_lower()
	_apply_filter()

func _on_tab_pressed(key: String) -> void:
	if _category == key:
		return
	_category = key
	for k_v: Variant in _tabs:
		(_tabs[k_v] as BuilderTabButton).set_active(str(k_v) == key)
	_apply_filter()

func _on_part_pressed(def_id: String) -> void:
	if is_locked(def_id):
		return
	if active_part == def_id:
		part_selected.emit("")
	else:
		part_selected.emit(def_id)

func _on_btn_hover(def_id: String) -> void:
	part_hovered.emit(def_id)

func _on_btn_unhover(_def_id: String) -> void:
	part_unhovered.emit()

func _matches(def_id: String, def: Dictionary) -> bool:
	if _category != "" and str(def.get("cat", "")) != _category:
		return false
	if _search != "":
		var hay := (str(def.get("name", def_id)) + " " + def_id + " " + str(def.get("cat", "")) + " " + str(def.get("desc", ""))).to_lower()
		if not hay.contains(_search):
			return false
	return true

func _apply_filter() -> void:
	var shown := 0
	var total := 0
	for def_id_v: Variant in _buttons:
		var def_id := str(def_id_v)
		var btn: BuilderPartButton = _buttons[def_id]
		total += 1
		var ok := _matches(def_id, DB.parts.get(def_id, {}))
		btn.visible = ok
		if ok:
			shown += 1
	_empty_label.visible = shown == 0
	_count_label.text = "%d / %d" % [shown, total]
	var cat_label := "All parts"
	for cat_v: Variant in CATEGORIES:
		if str((cat_v as Dictionary)["key"]) == _category:
			cat_label = str((cat_v as Dictionary)["label"])
			break
	_heading.text = cat_label if _search == "" else "%s · “%s”" % [cat_label, _search]
	if _scroll != null and _scroll.get_v_scroll_bar() != null:
		_scroll.scroll_vertical = 0
