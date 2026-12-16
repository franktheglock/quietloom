class_name BasePanel
extends Control
## Base management / build palette screen, registered with ScreenManager as "base" (pause_world).
## Opened on foot with U (near a base or in build mode) or from the build-mode prompt.
## Shows: renameable base name, power bar (generation / draw + battery), shield, storage grid
## with bank <-> base transfer buttons and per-module buffers, module list with enable toggle,
## recipe selector for refiners/fabricators and optional Remove, plus (in build mode) the module
## palette from data/base_parts.json with costs. Selecting a palette module hands it to the
## on-foot build mode and closes the panel so the ghost can be placed. U / Esc close.

signal closed()
signal part_selected(part_id: String)

const PALETTE_W := 340.0
const MANAGER_W := 440.0
const STORAGE_W := 380.0

var pause_world: bool = true
var manager: BaseManager = null
var inventory: Inventory = null
var base_id: String = ""
var build_mode: bool = false
var selected_part: String = "outpost_core"
var planet: Node2D = null
var onfoot: OnFootPlayer = null

var _args: Dictionary = {}
var _opened_frame: int = -1
var _closing: bool = false
var _refreshing: bool = false
var _name_edit: LineEdit = null
var _title_label: Label = null
var _palette_panel: VBoxContainer = null
var _palette_box: VBoxContainer = null
var _palette_buttons: Dictionary = {}
var _power_label: Label = null
var _power_bar: ProgressBar = null
var _shield_label: Label = null
var _storage_label: Label = null
var _module_box: VBoxContainer = null
var _storage_box: VBoxContainer = null
var _no_base_label: Label = null
var _rename_btn: Button = null

func setup(args: Dictionary) -> void:
	_args = args
	var mv: Variant = args.get("manager", null)
	if mv is BaseManager:
		manager = mv as BaseManager
	var iv: Variant = args.get("inventory", null)
	if iv is Inventory:
		inventory = iv as Inventory
	base_id = str(args.get("base_id", "")) if args.get("base_id", "") is String else ""
	build_mode = bool(args.get("build_mode", false))
	var sp := str(args.get("selected_part", "")) if args.get("selected_part", "") is String else ""
	if sp != "":
		selected_part = sp
	var pv: Variant = args.get("planet", null)
	if pv is Node2D:
		planet = pv as Node2D
	var ofv: Variant = args.get("onfoot", null)
	if ofv is OnFootPlayer:
		onfoot = ofv as OnFootPlayer

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_ALL
	clip_contents = true
	theme = UiTheme.make_theme()
	_opened_frame = Engine.get_process_frames()
	if DisplayServer.get_name() != "headless" and Input.get_mouse_mode() != Input.MOUSE_MODE_VISIBLE:
		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	_resolve_context()
	_build_ui()
	refresh()
	focus.call_deferred()

func _resolve_context() -> void:
	if manager == null:
		var mv: Variant = null
		if Game.has_meta("bases"):
			mv = Game.get_meta("bases")
		if not (mv is BaseManager) and Game.main != null and is_instance_valid(Game.main):
			var mm: Variant = Game.main.get("bases")
			if mm is BaseManager:
				mv = mm
		if mv is BaseManager:
			manager = mv as BaseManager
	if inventory == null:
		inventory = Inventory.current()
	if planet == null and manager != null and base_id != "":
		var b := manager.base_by_id(base_id)
		if b != null and b.planet_node != null and is_instance_valid(b.planet_node):
			planet = b.planet_node

func focus() -> void:
	if is_inside_tree():
		grab_focus()

func _exit_tree() -> void:
	pass

func close() -> void:
	if _closing:
		return
	_closing = true
	Sfx.play("cancel", 0.4)
	closed.emit()

# --- public API ---------------------------------------------------------------------------------

func get_base() -> PlayerBase:
	if manager == null or base_id == "":
		return null
	return manager.base_by_id(base_id)

func palette_entries() -> Array[String]:
	return BaseBuild.ids()

func recipe_options(module_id: String) -> Array[String]:
	return BaseBuild.recipes_for_module(module_id)

func row_count() -> int:
	if _module_box == null:
		return 0
	return _module_box.get_child_count()

func storage_row_count() -> int:
	if _storage_box == null:
		return 0
	return _storage_box.get_child_count()

func select_part(part_id: String) -> bool:
	if not BaseBuild.has_part(part_id):
		return false
	if not build_mode:
		return false
	selected_part = part_id
	if onfoot != null and is_instance_valid(onfoot):
		onfoot.set_build_part(part_id)
	part_selected.emit(part_id)
	Sfx.play("click", 0.4)
	close()
	return true

func rename_to(new_name: String) -> bool:
	if manager == null or base_id == "":
		return false
	var ok := manager.rename_base(base_id, new_name)
	if ok:
		refresh()
	return ok

func toggle_module(origin: Vector2i) -> bool:
	if manager == null or base_id == "":
		return false
	var ok := manager.toggle_part(base_id, origin)
	if ok:
		refresh()
	return ok

func set_module_recipe(origin: Vector2i, recipe_id: String) -> bool:
	if manager == null or base_id == "":
		return false
	var b := manager.base_by_id(base_id)
	if b == null:
		return false
	var ok := manager.set_recipe(b, origin, recipe_id)
	if ok:
		refresh()
	return ok

func transfer_resource(res_id: String, delta: int) -> int:
	if manager == null or base_id == "":
		return 0
	var b := manager.base_by_id(base_id)
	if b == null or inventory == null:
		return 0
	var moved := manager.transfer(inventory, b, res_id, delta)
	if moved != 0:
		refresh()
	return moved

func remove_module(origin: Vector2i) -> bool:
	if manager == null or base_id == "":
		return false
	var b := manager.base_by_id(base_id)
	if b == null:
		return false
	var was_core := false
	var mv: Variant = b.modules.get(origin, null)
	if mv is Dictionary:
		was_core = str((mv as Dictionary).get("id", "")) == "outpost_core"
	var ok := manager.remove_part(base_id, origin)
	if ok:
		if was_core:
			base_id = ""
		refresh()
	return ok

func refresh() -> void:
	if _refreshing:
		return
	if _module_box == null:
		return
	_refreshing = true
	_resolve_context()
	var base := get_base()
	if _name_edit != null:
		_name_edit.text = base.name if base != null else ""
		_name_edit.editable = base != null
	if _rename_btn != null:
		_rename_btn.disabled = base == null
	_refresh_palette()
	_refresh_info(base)
	_refresh_modules(base)
	_refresh_storage(base)
	_refreshing = false

# --- UI construction ----------------------------------------------------------------------------

func _mk_button(text: String, font_size: int = 14) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(0, 32)
	b.add_theme_font_size_override("font_size", font_size)
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	return b

func _mk_label(text: String, font_size: int = 14, color: Color = UiTheme.TEXT) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_color", color)
	return l

func _build_ui() -> void:
	var backdrop := ColorRect.new()
	backdrop.color = Color(0.008, 0.014, 0.026, 0.78)
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(backdrop)
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 32)
	margin.add_theme_constant_override("margin_right", 32)
	margin.add_theme_constant_override("margin_top", 26)
	margin.add_theme_constant_override("margin_bottom", 26)
	add_child(margin)
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", UiTheme.panel_style(Color(0.024, 0.043, 0.062, 0.95), Color(UiTheme.BORDER.r, UiTheme.BORDER.g, UiTheme.BORDER.b, 0.6), 12, 1))
	margin.add_child(panel)
	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 10)
	panel.add_child(root)
	# Header.
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 12)
	root.add_child(header)
	_title_label = _mk_label("OUTPOST MANAGEMENT", 24, UiTheme.TEAL)
	header.add_child(_title_label)
	_name_edit = LineEdit.new()
	_name_edit.name = "NameEdit"
	_name_edit.placeholder_text = "Outpost name"
	_name_edit.max_length = 40
	_name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_name_edit.add_theme_font_size_override("font_size", 16)
	_name_edit.add_theme_color_override("font_color", UiTheme.TEXT)
	_name_edit.add_theme_color_override("font_placeholder_color", UiTheme.TEXT_FAINT)
	_name_edit.add_theme_stylebox_override("normal", UiTheme.button_style(Color(0.018, 0.032, 0.050, 0.96), Color(UiTheme.BORDER.r, UiTheme.BORDER.g, UiTheme.BORDER.b, 0.50), 1, 12.0, 6.0))
	_name_edit.add_theme_stylebox_override("focus", UiTheme.button_style(Color(0.024, 0.045, 0.062, 0.98), UiTheme.TEAL, 2, 12.0, 6.0))
	header.add_child(_name_edit)
	_rename_btn = _mk_button("Rename")
	_rename_btn.pressed.connect(_on_rename_pressed)
	header.add_child(_rename_btn)
	var close_btn := _mk_button("Close  (U / Esc)")
	close_btn.pressed.connect(close)
	header.add_child(close_btn)
	# Body columns.
	var body := HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 14)
	root.add_child(body)
	# Build palette column.
	_palette_panel = VBoxContainer.new()
	_palette_panel.custom_minimum_size = Vector2(PALETTE_W, 0)
	_palette_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_palette_panel.add_theme_constant_override("separation", 8)
	body.add_child(_palette_panel)
	var pal_title := _mk_label("BUILD PALETTE", 16, UiTheme.TEAL)
	_palette_panel.add_child(pal_title)
	var pal_hint := _mk_label("Pick a module, then click the ground to place it.  RMB picks a module up.  B / Esc leaves build mode.", 12, UiTheme.TEXT_DIM)
	pal_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_palette_panel.add_child(pal_hint)
	var pal_scroll := ScrollContainer.new()
	pal_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	pal_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_palette_panel.add_child(pal_scroll)
	_palette_box = VBoxContainer.new()
	_palette_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_palette_box.add_theme_constant_override("separation", 4)
	pal_scroll.add_child(_palette_box)
	_palette_panel.visible = build_mode
	# Management column.
	var mgmt := VBoxContainer.new()
	mgmt.custom_minimum_size = Vector2(MANAGER_W, 0)
	mgmt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mgmt.size_flags_vertical = Control.SIZE_EXPAND_FILL
	mgmt.add_theme_constant_override("separation", 6)
	body.add_child(mgmt)
	mgmt.add_child(_mk_label("POWER", 16, UiTheme.TEAL))
	_power_label = _mk_label("No outpost", 14, UiTheme.TEXT)
	mgmt.add_child(_power_label)
	_power_bar = ProgressBar.new()
	_power_bar.custom_minimum_size = Vector2(0, 12)
	_power_bar.show_percentage = false
	_power_bar.max_value = 1.0
	_power_bar.step = 0.001
	_power_bar.add_theme_stylebox_override("background", UiTheme.panel_style(UiTheme.BG_TRACK, Color(1, 1, 1, 0.06), 3, 1))
	_power_bar.add_theme_stylebox_override("fill", UiTheme.panel_style(UiTheme.TEAL, Color(0, 0, 0, 0), 3, 0))
	mgmt.add_child(_power_bar)
	_shield_label = _mk_label("Shield: none", 13, UiTheme.TEXT_DIM)
	mgmt.add_child(_shield_label)
	_storage_label = _mk_label("Storage: 0 / 0", 13, UiTheme.TEXT_DIM)
	mgmt.add_child(_storage_label)
	mgmt.add_child(_mk_label("MODULES", 16, UiTheme.TEAL))
	var mod_scroll := ScrollContainer.new()
	mod_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	mod_scroll.custom_minimum_size = Vector2(0, 170)
	mod_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	mgmt.add_child(mod_scroll)
	_module_box = VBoxContainer.new()
	_module_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_module_box.add_theme_constant_override("separation", 5)
	mod_scroll.add_child(_module_box)
	_no_base_label = _mk_label("No outpost here yet.  Choose Outpost Core in the palette and place it on walkable ground.", 14, UiTheme.AMBER)
	_no_base_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	mgmt.add_child(_no_base_label)
	# Storage column.
	var stor := VBoxContainer.new()
	stor.custom_minimum_size = Vector2(STORAGE_W, 0)
	stor.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	stor.size_flags_vertical = Control.SIZE_EXPAND_FILL
	stor.add_theme_constant_override("separation", 6)
	body.add_child(stor)
	stor.add_child(_mk_label("STORAGE  ·  BANK ↔ BASE", 16, UiTheme.TEAL))
	var stor_hint := _mk_label("Use + buttons to move resources from your Inventory bank into the base; - withdraws them.", 12, UiTheme.TEXT_DIM)
	stor_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	stor.add_child(stor_hint)
	var stor_scroll := ScrollContainer.new()
	stor_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	stor_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	stor.add_child(stor_scroll)
	_storage_box = VBoxContainer.new()
	_storage_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_storage_box.add_theme_constant_override("separation", 4)
	stor_scroll.add_child(_storage_box)
	# Footer.
	var footer := _mk_label("Toggle modules, pick recipes and move resources here while the world is paused.  U / Esc closes.", 12, UiTheme.TEXT_FAINT)
	root.add_child(footer)

# --- refresh sections ---------------------------------------------------------------------------

func _refresh_palette() -> void:
	if _palette_panel == null:
		return
	_palette_panel.visible = build_mode
	if not build_mode:
		return
	if _palette_box == null:
		return
	var creative := Game.is_creative()
	if _palette_buttons.size() != BaseBuild.ids().size():
		_clear_children(_palette_box)
		_palette_buttons.clear()
		for pid: String in BaseBuild.ids():
			var d := BaseBuild.def(pid)
			var cost := BaseBuild.cost_of(pid, creative)
			var b := _mk_button("", 14)
			b.alignment = HORIZONTAL_ALIGNMENT_LEFT
			b.custom_minimum_size = Vector2(0, 44)
			b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			b.tooltip_text = str(d.get("desc", ""))
			b.pressed.connect(_on_palette_pressed.bind(pid))
			_palette_box.add_child(b)
			_palette_buttons[pid] = b
	for pid2: String in _palette_buttons.keys():
		var btn: Button = _palette_buttons[pid2] as Button
		var name := BaseBuild.part_name(pid2)
		var cost_txt := BaseBuild.cost_text(BaseBuild.cost_of(pid2, creative))
		var prefix := "▶ " if pid2 == selected_part else "   "
		btn.text = "%s%s   [%s]" % [prefix, name, cost_txt]
		if pid2 == selected_part:
			btn.add_theme_stylebox_override("normal", UiTheme.button_style(Color(0.065, 0.22, 0.215, 0.96), UiTheme.TEAL, 2, 12.0, 6.0))
			btn.add_theme_color_override("font_color", Color(0.94, 1.0, 0.99, 1.0))
		else:
			btn.remove_theme_stylebox_override("normal")
			btn.add_theme_color_override("font_color", UiTheme.TEXT)

func _refresh_info(base: PlayerBase) -> void:
	if base == null:
		_power_label.text = "No outpost nearby"
		_power_label.add_theme_color_override("font_color", UiTheme.TEXT_DIM)
		_power_bar.value = 0.0
		_shield_label.text = "Shield: —"
		_storage_label.text = "Storage: —"
		return
	var ratio := clampf(base.power_ratio, 0.0, 1.0)
	_power_label.text = "POWER   +%.1f gen  /  %.1f draw   ·   Battery %.0f / %.0f" % [base.power_gen, base.power_demand, base.battery, base.battery_cap]
	if ratio < 0.999:
		_power_label.text += "   ·   BROWNOUT %d%%" % roundi(ratio * 100.0)
		_power_label.add_theme_color_override("font_color", UiTheme.AMBER)
	else:
		_power_label.add_theme_color_override("font_color", UiTheme.TEXT)
	var bar_frac := 0.0
	if base.battery_cap > 0.0:
		bar_frac = clampf(base.battery / base.battery_cap, 0.0, 1.0)
	else:
		bar_frac = clampf(ratio, 0.0, 1.0)
	_power_bar.value = bar_frac
	var fill_col := UiTheme.TEAL if ratio >= 0.999 else UiTheme.AMBER
	_power_bar.add_theme_stylebox_override("fill", UiTheme.panel_style(fill_col, Color(0, 0, 0, 0), 3, 0))
	var has_proj := base.has_module_id("shield_projector")
	if has_proj or base.shield > 0.0:
		_shield_label.text = "SHIELD   %.0f / %.0f" % [base.shield, BaseDefense.SHIELD_CAP]
		_shield_label.add_theme_color_override("font_color", UiTheme.SHIELD if base.shield > 0.0 else UiTheme.TEXT_DIM)
	else:
		_shield_label.text = "SHIELD   none"
		_shield_label.add_theme_color_override("font_color", UiTheme.TEXT_DIM)
	if manager != null:
		_storage_label.text = "STORAGE   pool %d / %d   ·   all modules %d / %d" % [manager.pool_used(base), manager.pool_capacity(base), manager.total_storage_used(base), manager.total_storage_capacity(base)]
	else:
		_storage_label.text = "STORAGE   —"

func _refresh_modules(base: PlayerBase) -> void:
	if _module_box == null:
		return
	_clear_children(_module_box)
	if _no_base_label != null:
		_no_base_label.visible = base == null
	if base == null or manager == null:
		return
	for origin: Vector2i in base.sorted_origins():
		var m: Dictionary = base.modules[origin]
		var id := str(m.get("id", ""))
		var d: Dictionary = BaseBuild.def(id)
		var row := PanelContainer.new()
		row.add_theme_stylebox_override("panel", UiTheme.panel_style(Color(0.035, 0.060, 0.080, 0.86), Color(UiTheme.BORDER.r, UiTheme.BORDER.g, UiTheme.BORDER.b, 0.24), 7, 1))
		_module_box.add_child(row)
		var wrap := VBoxContainer.new()
		wrap.add_theme_constant_override("separation", 4)
		row.add_child(wrap)
		var top := HBoxContainer.new()
		top.add_theme_constant_override("separation", 8)
		wrap.add_child(top)
		var enabled := bool(m.get("enabled", true))
		var powered := manager.module_powered(base, origin)
		var status := "[ON]"
		var status_col := UiTheme.GREEN
		if not enabled:
			status = "[OFF]"
			status_col = UiTheme.RED
		elif float(d.get("power", 0.0)) < 0.0 and not powered:
			status = "[NO POWER]"
			status_col = UiTheme.AMBER
		elif (id == "solar_panel" or id == "reactor") and not powered:
			status = "[IDLE]"
			status_col = UiTheme.AMBER
		var name_lbl := _mk_label("%s   %s" % [status, BaseBuild.part_name(id)], 14, status_col)
		name_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		top.add_child(name_lbl)
		var hp := float(m.get("hp", 0.0))
		var max_hp := BaseBuild.hp_of(id)
		var hp_col := UiTheme.TEXT_DIM
		if hp / maxf(max_hp, 0.001) < 0.35:
			hp_col = UiTheme.RED
		elif hp / maxf(max_hp, 0.001) < 0.7:
			hp_col = UiTheme.AMBER
		top.add_child(_mk_label("HP %d/%d" % [roundi(hp), roundi(max_hp)], 12, hp_col))
		var toggle_btn := _mk_button("Disable" if enabled else "Enable", 12)
		toggle_btn.pressed.connect(_on_toggle_pressed.bind(origin))
		top.add_child(toggle_btn)
		# Recipe selector for production modules.
		var recipes := BaseBuild.recipes_for_module(id)
		if not recipes.is_empty():
			var opt := OptionButton.new()
			opt.focus_mode = Control.FOCUS_NONE
			opt.custom_minimum_size = Vector2(190, 30)
			opt.add_theme_font_size_override("font_size", 12)
			var current_recipe := str(m.get("recipe", ""))
			var sel_idx := 0
			for i in recipes.size():
				var rid := recipes[i]
				var rname := str(Crafting.recipe(rid).get("name", rid))
				opt.add_item(rname, i)
				if rid == current_recipe:
					sel_idx = i
			if recipes.size() > 0:
				opt.select(sel_idx)
			opt.item_selected.connect(_on_recipe_selected.bind(origin))
			wrap.add_child(opt)
		if build_mode:
			var rm := _mk_button("Pick up", 12)
			rm.pressed.connect(_on_remove_pressed.bind(origin))
			top.add_child(rm)

func _refresh_storage(base: PlayerBase) -> void:
	if _storage_box == null:
		return
	_clear_children(_storage_box)
	if base == null or manager == null:
		var l := _mk_label("No base storage to manage.", 13, UiTheme.TEXT_DIM)
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_storage_box.add_child(l)
		return
	var ids: Dictionary = {}
	if inventory != null:
		for k_v: Variant in inventory.bank.keys():
			var rid := str(k_v)
			if inventory.count(rid) > 0 and DB.resources.has(rid):
				ids[rid] = true
	for o_v: Variant in base.modules.keys():
		var m: Dictionary = base.modules[o_v]
		var sv: Variant = m.get("storage", null)
		if sv is Dictionary:
			for k2_v: Variant in (sv as Dictionary).keys():
				var rid2 := str(k2_v)
				if int((sv as Dictionary).get(k2_v, 0)) > 0 and DB.resources.has(rid2):
					ids[rid2] = true
	var sorted_ids: Array[String] = []
	for id_v: Variant in ids.keys():
		sorted_ids.append(str(id_v))
	sorted_ids.sort_custom(func(a: String, b: String) -> bool:
		return str(DB.res(a).get("name", a)).to_lower() < str(DB.res(b).get("name", b)).to_lower()
	)
	if sorted_ids.is_empty():
		var empty_l := _mk_label("Your bank and this base are both empty. Mine ore or harvest flora, then store it here.", 13, UiTheme.TEXT_DIM)
		empty_l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_storage_box.add_child(empty_l)
		return
	for rid3: String in sorted_ids:
		var bank_n := inventory.count(rid3) if inventory != null else 0
		var base_n := manager.base_count(base, rid3)
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 5)
		_storage_box.add_child(row)
		var name_l := _mk_label(str(DB.res(rid3).get("name", rid3)), 13, UiTheme.TEXT)
		name_l.custom_minimum_size = Vector2(128, 0)
		row.add_child(name_l)
		var count_l := _mk_label("%d  ·  %d" % [bank_n, base_n], 12, UiTheme.TEXT_DIM)
		count_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(count_l)
		var b1 := _mk_button("+1", 12)
		b1.custom_minimum_size = Vector2(38, 28)
		b1.tooltip_text = "Move 1 from bank to base"
		b1.disabled = bank_n <= 0
		b1.pressed.connect(_on_transfer_pressed.bind(rid3, 1))
		row.add_child(b1)
		var b10 := _mk_button("+10", 12)
		b10.custom_minimum_size = Vector2(44, 28)
		b10.tooltip_text = "Move 10 from bank to base"
		b10.disabled = bank_n <= 0
		b10.pressed.connect(_on_transfer_pressed.bind(rid3, 10))
		row.add_child(b10)
		var w1 := _mk_button("-1", 12)
		w1.custom_minimum_size = Vector2(38, 28)
		w1.tooltip_text = "Withdraw 1 from base to bank"
		w1.disabled = base_n <= 0
		w1.pressed.connect(_on_transfer_pressed.bind(rid3, -1))
		row.add_child(w1)
		var w10 := _mk_button("-10", 12)
		w10.custom_minimum_size = Vector2(44, 28)
		w10.tooltip_text = "Withdraw 10 from base to bank"
		w10.disabled = base_n <= 0
		w10.pressed.connect(_on_transfer_pressed.bind(rid3, -10))
		row.add_child(w10)
	# Per-module buffer contents.
	var buffers: Array[String] = []
	for origin2: Vector2i in base.sorted_origins():
		var m2: Dictionary = base.modules[origin2]
		var sv2: Variant = m2.get("storage", null)
		if not (sv2 is Dictionary):
			continue
		var used := BaseBuild.storage_used(sv2 as Dictionary)
		if used <= 0:
			continue
		var cap := BaseBuild.storage_of(str(m2.get("id", "")))
		var parts: Array[String] = []
		for k3_v: Variant in (sv2 as Dictionary).keys():
			var q := int((sv2 as Dictionary).get(k3_v, 0))
			if q > 0:
				parts.append("%dx %s" % [q, str(DB.res(str(k3_v)).get("name", str(k3_v)))])
		parts.sort()
		buffers.append("%s (%d/%d): %s" % [BaseBuild.part_name(str(m2.get("id", ""))), used, cap, ", ".join(parts)])
	if not buffers.is_empty():
		_storage_box.add_child(_mk_label("MODULE BUFFERS", 13, UiTheme.TEAL))
		for line: String in buffers:
			var bl := _mk_label(line, 12, UiTheme.TEXT_DIM)
			bl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			_storage_box.add_child(bl)

func _clear_children(node: Node) -> void:
	if node == null:
		return
	for c: Node in node.get_children():
		node.remove_child(c)
		c.queue_free()

# --- callbacks ----------------------------------------------------------------------------------

func _on_rename_pressed() -> void:
	if _name_edit == null:
		return
	var txt := _name_edit.text.strip_edges()
	if txt == "":
		return
	if rename_to(txt):
		Sfx.play("confirm", 0.4)

func _on_palette_pressed(part_id: String) -> void:
	select_part(part_id)

func _on_toggle_pressed(origin: Vector2i) -> void:
	toggle_module(origin)
	Sfx.play("click", 0.35)

func _on_recipe_selected(index: int, origin: Vector2i) -> void:
	if _refreshing:
		return
	var base := get_base()
	if base == null or not base.modules.has(origin):
		return
	var m: Dictionary = base.modules[origin]
	var recipes := BaseBuild.recipes_for_module(str(m.get("id", "")))
	if index < 0 or index >= recipes.size():
		return
	set_module_recipe(origin, recipes[index])
	Sfx.play("click", 0.35)

func _on_remove_pressed(origin: Vector2i) -> void:
	remove_module(origin)

func _on_transfer_pressed(res_id: String, delta: int) -> void:
	var moved := transfer_resource(res_id, delta)
	if moved != 0:
		Sfx.play("click", 0.3)

func _unhandled_input(event: InputEvent) -> void:
	if _closing:
		return
	if Engine.get_process_frames() - _opened_frame < 1:
		return
	if event is InputEventKey:
		var ke := event as InputEventKey
		if not ke.pressed or ke.echo:
			return
		var is_u := ke.physical_keycode == KEY_U or ke.keycode == KEY_U
		if is_u or event.is_action_pressed("pause") or ke.physical_keycode == KEY_ESCAPE or ke.keycode == KEY_ESCAPE:
			if get_viewport() != null:
				get_viewport().set_input_as_handled()
			close()
