class_name DecipherScreen
extends Control
## Decipher / language panel (ScreenManager name "decipher", opened with K or from studying a ruin).
## Shows learned words per species (Meridian, Vael, Korrun, Lanternkeepers) and every recorded
## ruin inscription translated word-by-word as vocabulary grows, plus the mystery progress and an
## "Open Epilogue" button once the final signal is complete. Esc/Close leaves; pauses the world.

signal closed(data: Dictionary)

const TABS: Array[String] = ["lanternkeepers", "meridian", "vael", "korrun", "inscriptions"]

var pause_world: bool = true
var language: LanguageManager = null
var discoveries: Discoveries = null
var species: String = "lanternkeepers"
var tab: String = "words"          # "words" | "inscriptions"
var focus_inscription_id: String = ""
var status_text: String = ""

var _opened_frame: int = -1
var _built: bool = false
var _title_lbl: Label = null
var _progress_lbl: Label = null
var _tab_buttons: Dictionary = {}
var _words_box: VBoxContainer = null
var _ins_box: VBoxContainer = null
var _words_scroll: ScrollContainer = null
var _ins_scroll: ScrollContainer = null
var _mystery_lbl: Label = null
var _epilogue_btn: Button = null
var _close_btn: Button = null
var _word_rows: Array = []
var _ins_rows: Array = []

func setup(args: Dictionary) -> void:
	var lv: Variant = args.get("language", null)
	if lv is LanguageManager:
		language = lv as LanguageManager
	var dv: Variant = args.get("discoveries", null)
	if dv is Discoveries:
		discoveries = dv as Discoveries
	if args.has("species"):
		var sp := str(args["species"])
		if TABS.has(sp) and sp != "inscriptions":
			species = sp
			tab = "words"
	if args.has("tab"):
		var t := str(args["tab"])
		if t == "inscriptions":
			tab = "inscriptions"
		elif TABS.has(t):
			species = t
			tab = "words"
	if args.has("focus_inscription"):
		focus_inscription_id = str(args["focus_inscription"])
		if focus_inscription_id != "":
			tab = "inscriptions"

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	theme = UiTheme.make_theme()
	_opened_frame = Engine.get_process_frames()
	if language == null and Game.main != null and is_instance_valid(Game.main):
		var lv: Variant = (Game.main as Object).get("language")
		if lv is LanguageManager:
			language = lv as LanguageManager
	if discoveries == null and Game.main != null and is_instance_valid(Game.main):
		var dv: Variant = (Game.main as Object).get("discoveries")
		if dv is Discoveries:
			discoveries = dv as Discoveries
	if language == null:
		language = LanguageManager.new(false)
	_build()
	refresh()
	focus.call_deferred()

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
	panel.custom_minimum_size = Vector2(1240, 790)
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
	_title_lbl = UiTheme.make_label("DECIPHER  ·  LANGUAGES & RUINS", 30, UiTheme.AMBER)
	title_col.add_child(_title_lbl)
	_progress_lbl = UiTheme.make_label("", 14, UiTheme.TEXT_DIM)
	title_col.add_child(_progress_lbl)
	_epilogue_btn = UiTheme.make_button("Epilogue", true)
	_epilogue_btn.name = "EpilogueButton"
	_epilogue_btn.custom_minimum_size = Vector2(138, 42)
	_epilogue_btn.add_theme_font_size_override("font_size", 15)
	_epilogue_btn.pressed.connect(_on_epilogue_pressed)
	head.add_child(_epilogue_btn)
	_close_btn = UiTheme.make_button("Close  (Esc)", false)
	_close_btn.custom_minimum_size = Vector2(150, 42)
	_close_btn.pressed.connect(_close)
	head.add_child(_close_btn)
	# Tabs
	var tabs := HBoxContainer.new()
	tabs.add_theme_constant_override("separation", 8)
	col.add_child(tabs)
	for sp: String in ["lanternkeepers", "meridian", "vael", "korrun", "inscriptions"]:
		var label := "Inscriptions" if sp == "inscriptions" else ("Lanternkeepers" if sp == "lanternkeepers" else sp.capitalize())
		var b := UiTheme.make_button(label, false)
		b.custom_minimum_size = Vector2(176, 38)
		b.add_theme_font_size_override("font_size", 15)
		b.alignment = HORIZONTAL_ALIGNMENT_CENTER
		b.pressed.connect(_on_tab_pressed.bind(sp))
		tabs.add_child(b)
		_tab_buttons[sp] = b
	# Two-column content: words on the left, inscriptions on the right.
	var split := HBoxContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.add_theme_constant_override("separation", 16)
	col.add_child(split)
	var left := VBoxContainer.new()
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.add_theme_constant_override("separation", 6)
	split.add_child(left)
	left.add_child(UiTheme.make_section_label("VOCABULARY", 13, UiTheme.AMBER))
	_words_scroll = ScrollContainer.new()
	_words_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_words_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	left.add_child(_words_scroll)
	_words_box = VBoxContainer.new()
	_words_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_words_box.add_theme_constant_override("separation", 5)
	_words_scroll.add_child(_words_box)
	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.add_theme_constant_override("separation", 6)
	split.add_child(right)
	right.add_child(UiTheme.make_section_label("RUIN INSCRIPTIONS  ·  TRANSLATION AS WORDS ARE LEARNED", 13, UiTheme.AMBER))
	_ins_scroll = ScrollContainer.new()
	_ins_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_ins_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	right.add_child(_ins_scroll)
	_ins_box = VBoxContainer.new()
	_ins_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_ins_box.add_theme_constant_override("separation", 6)
	_ins_scroll.add_child(_ins_box)
	_mystery_lbl = UiTheme.make_label("", 14, UiTheme.TEXT_DIM)
	_mystery_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	col.add_child(_mystery_lbl)
	var hint := UiTheme.make_label("K opens Decipher  ·  Scan ruin POIs / glyph stones or study ruins on a planet surface to record inscriptions.", 12, UiTheme.TEXT_FAINT)
	col.add_child(hint)

func _clear(box: VBoxContainer) -> void:
	for ch: Node in box.get_children():
		box.remove_child(ch)
		ch.queue_free()

# --- refresh ----------------------------------------------------------------------------------

func refresh() -> void:
	if not _built or language == null:
		return
	_clear(_words_box)
	_clear(_ins_box)
	_word_rows.clear()
	_ins_rows.clear()
	var progress := language.mystery_progress()
	_progress_lbl.text = "Mystery: %s  ·  Signal trail %d / %d  ·  Choice: %s" % [
		"The Loom and the Quiet" if not bool(progress.get("is_complete", false)) else "Complete",
		int(progress.get("completed", 0)), int(progress.get("total", 7)), str(progress.get("choice_label", "Undecided")),
	]
	for sp_v: Variant in _tab_buttons:
		var sp := str(sp_v)
		var b: Button = _tab_buttons[sp_v] as Button
		if b == null:
			continue
		var active := (sp == "inscriptions" and tab == "inscriptions") or (sp != "inscriptions" and tab == "words" and sp == species)
		b.add_theme_color_override("font_color", UiTheme.AMBER if active else UiTheme.TEXT)
		b.add_theme_stylebox_override("normal", UiTheme.button_style(UiTheme.AMBER_DIM if active else Color(0.095, 0.077, 0.058, 0.92), UiTheme.AMBER if active else Color(UiTheme.BORDER.r, UiTheme.BORDER.g, UiTheme.BORDER.b, 0.42), 2 if active else 1, 14.0, 8.0))
	# Words pane always shows the selected species; inscriptions pane always shows all.
	_build_words()
	_build_inscriptions()
	var comp := bool(progress.get("is_complete", false))
	_epilogue_btn.visible = comp
	var choice := str(progress.get("choice", ""))
	var ep_txt := language.epilogue_text(choice)
	if str(progress.get("choice", "")) != "":
		ep_txt = "Choice made: %s. %s" % [str(progress.get("choice_label", choice)), ep_txt]
	_mystery_lbl.text = ep_txt
	_mystery_lbl.add_theme_color_override("font_color", UiTheme.AMBER if comp else UiTheme.TEXT_DIM)
	if focus_inscription_id != "":
		_highlight_inscription(focus_inscription_id)

func _build_words() -> void:
	var words := language.words_for(species)
	var learned := language.learned_count(species)
	_words_box.add_child(UiTheme.make_label("%s  ·  %s  ·  %d / %d words learned" % [language.species_name(species), language.language_name(species), learned, words.size()], 16, UiTheme.TEXT))
	for w_v: Variant in words:
		var rec: Dictionary = w_v as Dictionary
		var card := PanelContainer.new()
		card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var is_kn := bool(rec.get("learned", false))
		card.add_theme_stylebox_override("panel", UiTheme.panel_style(Color(0.105, 0.095, 0.072, 0.88) if is_kn else Color(0.070, 0.057, 0.044, 0.66), Color(UiTheme.TEAL.r, UiTheme.TEAL.g, UiTheme.TEAL.b, 0.42) if is_kn else Color(0.95, 0.86, 0.70, 0.08), 1, 1))
		_words_box.add_child(card)
		var hb := HBoxContainer.new()
		hb.add_theme_constant_override("separation", 10)
		card.add_child(hb)
		var native_l := UiTheme.make_label(str(rec.get("word", "?")) if is_kn else "— — —", 16, UiTheme.TEAL if is_kn else UiTheme.TEXT_FAINT)
		native_l.custom_minimum_size = Vector2(128, 30)
		hb.add_child(native_l)
		var eng_l := UiTheme.make_label(str(rec.get("english", "")) if is_kn else "— unread —", 15, UiTheme.TEXT if is_kn else UiTheme.TEXT_FAINT)
		eng_l.custom_minimum_size = Vector2(130, 30)
		hb.add_child(eng_l)
		var note_l := UiTheme.make_label(str(rec.get("note", "")) if is_kn else "Learn this word at ruins or a bar.", 12, UiTheme.TEXT_DIM if is_kn else UiTheme.TEXT_FAINT)
		note_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		note_l.clip_text = true
		note_l.tooltip_text = str(rec.get("note", "")) if is_kn else ""
		hb.add_child(note_l)
		_word_rows.append({"species": species, "word": str(rec.get("word", "")), "english": str(rec.get("english", "")), "learned": is_kn})

func _build_inscriptions() -> void:
	var all := language.all_inscriptions()
	if all.is_empty():
		var none := UiTheme.make_label("No inscriptions recorded yet. Scan a Lanternkeeper ruin POI or glyph stone from the surface scanner, or walk up to a ruin and press Interact.", 15, UiTheme.TEXT_FAINT)
		none.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_ins_box.add_child(none)
		return
	for i in range(all.size() - 1, -1, -1):
		var ins: Dictionary = all[i] as Dictionary
		var tr := language.translation_for(ins)
		var card := PanelContainer.new()
		card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		card.name = "Ins_" + str(ins.get("id", ""))
		var focused := str(ins.get("id", "")) == focus_inscription_id
		card.add_theme_stylebox_override("panel", UiTheme.panel_style(Color(0.118, 0.094, 0.069, 0.92), UiTheme.FOCUS_RING if focused else Color(UiTheme.BORDER.r, UiTheme.BORDER.g, UiTheme.BORDER.b, 0.32), 1, 2 if focused else 1))
		_ins_box.add_child(card)
		var margin := MarginContainer.new()
		margin.add_theme_constant_override("margin_left", 12)
		margin.add_theme_constant_override("margin_right", 12)
		margin.add_theme_constant_override("margin_top", 8)
		margin.add_theme_constant_override("margin_bottom", 8)
		card.add_child(margin)
		var v := VBoxContainer.new()
		v.add_theme_constant_override("separation", 4)
		margin.add_child(v)
		var head := HBoxContainer.new()
		v.add_child(head)
		var src := str(ins.get("planet", ""))
		if src == "":
			src = "Unknown site"
		var hl := UiTheme.make_label("%s  ·  %s" % [src, language.language_name(str(ins.get("species", "lanternkeepers")))], 12, UiTheme.TEXT_FAINT)
		hl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		head.add_child(hl)
		var pct := int(tr.get("percent", 0))
		head.add_child(UiTheme.make_label("%d%%  (%d/%d words)" % [pct, int(tr.get("known_count", 0)), int(tr.get("total_count", 0))], 12, UiTheme.GREEN if pct >= 100 else UiTheme.AMBER))
		var src_l := UiTheme.make_label("GLYPHS   " + str(tr.get("source_text", "")), 14, UiTheme.AMBER_DEEP)
		src_l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		v.add_child(src_l)
		var tr_l := UiTheme.make_label("READING   " + str(tr.get("translation_text", "")), 15, UiTheme.TEXT)
		tr_l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		v.add_child(tr_l)
		var concepts_v: Variant = tr.get("concepts", [])
		if concepts_v is Array and not (concepts_v as Array).is_empty():
			var chips: Array[String] = []
			for c_v: Variant in (concepts_v as Array):
				var c: Dictionary = c_v as Dictionary
				if bool(c.get("learned", false)):
					chips.append("%s = %s" % [str(c.get("native", "")), str(c.get("concept", ""))])
				else:
					chips.append("? (unread)")
			var cl := UiTheme.make_label("WORDS   " + "   ·   ".join(chips), 12, UiTheme.TEXT_DIM)
			cl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			v.add_child(cl)
		_ins_rows.append({"id": str(ins.get("id", "")), "translation": tr.duplicate(true)})

func _highlight_inscription(id: String) -> void:
	# Mark the focused card; ScrollContainer scroll is optional (keeps tests deterministic).
	for ch: Node in _ins_box.get_children():
		if ch is Control and str(ch.name) == "Ins_" + id:
			(ch as Control).queue_redraw()

# --- actions ----------------------------------------------------------------------------------

func _on_tab_pressed(sp: String) -> void:
	if sp == "inscriptions":
		tab = "inscriptions"
	else:
		species = sp
		tab = "words"
	refresh()

func set_tab(t: String) -> void:
	if t == "inscriptions":
		tab = "inscriptions"
	elif TABS.has(t):
		species = t
		tab = "words"
	refresh()

func set_species(sp: String) -> void:
	if TABS.has(sp) and sp != "inscriptions":
		species = sp
		tab = "words"
		refresh()

func visible_words() -> Array:
	return _word_rows.duplicate(true)

func visible_inscriptions() -> Array:
	return _ins_rows.duplicate(true)

func selected_translation(inscription_id: String) -> Dictionary:
	for r_v: Variant in _ins_rows:
		var r: Dictionary = r_v as Dictionary
		if str(r.get("id", "")) == inscription_id:
			return (r.get("translation", {}) as Dictionary).duplicate(true)
	if language != null:
		for ins_v: Variant in language.all_inscriptions():
			if ins_v is Dictionary and str((ins_v as Dictionary).get("id", "")) == inscription_id:
				return language.translation_for(ins_v as Dictionary)
	return {}

func _on_epilogue_pressed() -> void:
	if Game.main != null and is_instance_valid(Game.main) and (Game.main as Object).has_method("open_epilogue"):
		(Game.main as Object).call("open_epilogue", {})
	else:
		if Game.ui != null and is_instance_valid(Game.ui) and Game.ui is ScreenManager:
			(Game.ui as ScreenManager).open("epilogue", {"language": language})
