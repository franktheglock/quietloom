class_name SignalTrail
extends Control
## HUD widget for the main-mystery "signal trail": a subtle top-centre panel with an amber
## diamond, a small compass tick pointing toward the target system's map direction, the current
## step title and the hint line ("Follow the signal: a star with a Quiet pocket, 2 jumps
## rimward · 42 ly"). Added to the HUD as a child.
##
## Also provides a map overlay helper for the galaxy map:
##   SignalTrail.draw_map_overlay(self, to_screen, galaxy, current_sid)   (call from _draw())

const PANEL_MAX_W := 660.0
const PANEL_MIN_W := 430.0
const PANEL_H := 56.0
const TOP_Y := 14.0
const REFRESH_INTERVAL := 0.4

var _font: Font = null
var _panel_style: StyleBoxFlat = null
var _info: Dictionary = {}
var _refresh_acc: float = 0.0
var _flash: float = 0.0
var _missing_disc: bool = false

func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_font = UiTheme.font(false)
	_panel_style = UiTheme.panel_style(Color(0.045, 0.035, 0.026, 0.86), Color(1.0, 0.702, 0.278, 0.18), 0, 1)
	Ev.on("story", _on_story)
	Ev.on("discoveries_loaded", _on_changed)
	Ev.on("warp", _on_changed)
	Ev.on("system_renamed", _on_changed)
	_refresh()

func _exit_tree() -> void:
	Ev.off("story", _on_story)
	Ev.off("discoveries_loaded", _on_changed)
	Ev.off("warp", _on_changed)
	Ev.off("system_renamed", _on_changed)

func _on_story(_d: Dictionary) -> void:
	_flash = 8.0
	_refresh()

func _on_changed(_d: Dictionary = {}) -> void:
	_refresh()

func _process(delta: float) -> void:
	_flash = maxf(0.0, _flash - delta)
	_refresh_acc += delta
	if _refresh_acc >= REFRESH_INTERVAL:
		_refresh_acc = 0.0
		_refresh()
	queue_redraw()

## The current signal info dictionary (see Signals.current()), or {} when there is no galaxy.
func signal_info() -> Dictionary:
	return _info

func _refresh() -> void:
	var disc := find_discoveries()
	if disc == null:
		_info = {}
		return
	if disc.signals == null:
		_info = {}
		return
	if not has_galaxy():
		_info = {}
		return
	_info = disc.signals.current()

static func find_discoveries() -> Discoveries:
	var mv: Variant = Game.main
	if mv != null and is_instance_valid(mv):
		var dv: Variant = (mv as Object).get("discoveries")
		if dv is Discoveries and is_instance_valid(dv):
			return dv as Discoveries
	for k_v: Variant in Save.providers.keys():
		var pv: Variant = Save.providers[k_v]
		if pv is Discoveries and is_instance_valid(pv):
			return pv as Discoveries
	return null

static func has_galaxy() -> bool:
	var mv: Variant = Game.main
	if mv != null and is_instance_valid(mv):
		var gv: Variant = (mv as Object).get("galaxy")
		if gv is Galaxy:
			return true
	var pv: Variant = Game.player
	if pv != null and is_instance_valid(pv) and pv.has_method("current_galaxy"):
		var g2: Variant = pv.call("current_galaxy")
		if g2 is Galaxy:
			return true
	return false

static func _current_sid(disc: Discoveries) -> int:
	if disc != null and disc.signals != null:
		return disc.signals.current_system_id()
	var pv: Variant = Game.player
	if pv != null and is_instance_valid(pv):
		var sid_v: Variant = (pv as Object).get("system_id")
		if sid_v is int or sid_v is float:
			return int(sid_v)
	return 0

static func _galaxy_of() -> Galaxy:
	var mv: Variant = Game.main
	if mv != null and is_instance_valid(mv):
		var gv: Variant = (mv as Object).get("galaxy")
		if gv is Galaxy:
			return gv as Galaxy
	var pv: Variant = Game.player
	if pv != null and is_instance_valid(pv) and pv.has_method("current_galaxy"):
		var g2: Variant = pv.call("current_galaxy")
		if g2 is Galaxy:
			return g2 as Galaxy
	return null

func _draw() -> void:
	if _font == null:
		_font = UiTheme.font(false)
	if _panel_style == null:
		_panel_style = UiTheme.panel_style(Color(0.045, 0.035, 0.026, 0.86), Color(1.0, 0.702, 0.278, 0.18), 0, 1)
	if Game.player != null and is_instance_valid(Game.player) and Game.player is Player:
		var st := (Game.player as Player).state
		if st == Player.State.DEAD or st == Player.State.WARPING:
			return
	if _info.is_empty():
		return
	var total := int(_info.get("total", 0))
	var done := int(_info.get("completed_count", 0))
	var completed := bool(_info.get("completed", false))
	if total <= 0:
		return
	var w := clampf(size.x * 0.36, PANEL_MIN_W, PANEL_MAX_W)
	if size.x < 900.0:
		w = maxf(320.0, size.x - 40.0)
	var panel := Rect2((size.x - w) * 0.5, TOP_Y, w, PANEL_H)
	if completed:
		if _flash <= 0.0:
			return
		var a := clampf(_flash / 1.5, 0.0, 1.0)
		draw_style_box(_panel_style, panel)
		_diamond(panel.position + Vector2(24.0, PANEL_H * 0.5), 7.0, Color(UiTheme.AMBER.r, UiTheme.AMBER.g, UiTheme.AMBER.b, a))
		draw_string(_font, panel.position + Vector2(44.0, 23.0), "SIGNAL TRAIL  ·  ALL SIGNALS RESOLVED", HORIZONTAL_ALIGNMENT_LEFT, w - 60.0, 12, Color(UiTheme.AMBER.r, UiTheme.AMBER.g, UiTheme.AMBER.b, a))
		draw_string(_font, panel.position + Vector2(44.0, 42.0), "The Loom and the Quiet - free play continues", HORIZONTAL_ALIGNMENT_LEFT, w - 60.0, 14, Color(UiTheme.TEXT.r, UiTheme.TEXT.g, UiTheme.TEXT.b, a))
		return
	var step: Dictionary = _info.get("step", {}) if _info.get("step", {}) is Dictionary else {}
	var title := str(step.get("title", "Signal"))
	var hint_line := str(_info.get("hint_line", ""))
	if hint_line == "":
		hint_line = "Follow the signal: " + str(_info.get("hint_text", ""))
	var dist := float(_info.get("distance_ly", 0.0))
	draw_style_box(_panel_style, panel)
	UiTheme.draw_plate_deco(self, panel, UiTheme.BRACKET, true, 8.0)
	var cy := panel.position.y + PANEL_H * 0.5
	# Compass tick pointing in the target's map direction from the current system.
	var dir_ang := 0.0
	var galaxy := _galaxy_of()
	var cur_sid := int(_info.get("current_sid", -1))
	if cur_sid < 0:
		var d := find_discoveries()
		cur_sid = _current_sid(d)
	if galaxy != null and cur_sid >= 0 and cur_sid < galaxy.systems.size():
		var cp: Vector2 = galaxy.systems[cur_sid].get("pos", Vector2.ZERO)
		var tp: Vector2 = _info.get("target_pos", Vector2.ZERO)
		var rel := tp - cp
		if rel.length_squared() > 0.0001:
			dir_ang = rel.angle()
	var dc := Vector2(panel.position.x + 26.0, cy)
	_diamond(dc, 7.0, UiTheme.AMBER)
	if galaxy != null:
		var dv := Vector2.RIGHT.rotated(dir_ang)
		var pv2 := Vector2(-dv.y, dv.x)
		draw_line(dc + dv * 12.0, dc + dv * 19.0, Color(UiTheme.AMBER.r, UiTheme.AMBER.g, UiTheme.AMBER.b, 0.85), 2.0, true)
		draw_line(dc + dv * 19.0, dc + dv * 15.0 + pv2 * 4.0, Color(UiTheme.AMBER.r, UiTheme.AMBER.g, UiTheme.AMBER.b, 0.85), 2.0, true)
		draw_line(dc + dv * 19.0, dc + dv * 15.0 - pv2 * 4.0, Color(UiTheme.AMBER.r, UiTheme.AMBER.g, UiTheme.AMBER.b, 0.85), 2.0, true)
	var tx := panel.position.x + 48.0
	var tw := w - 62.0
	var head := "SIGNAL %d/%d" % [(done if completed else mini(done + 1, total)), total]
	var head_w := _font.get_string_size(head, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 11).x
	draw_string(_font, Vector2(tx, panel.position.y + 22.0), head, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 11, UiTheme.AMBER)
	draw_string(_font, Vector2(tx + head_w + 10.0, panel.position.y + 22.0), "·  " + title, HORIZONTAL_ALIGNMENT_LEFT, tw - head_w - 14.0, 14, UiTheme.TEXT)
	var line2 := hint_line + "  ·  %.1f ly" % dist
	draw_string(_font, Vector2(tx, panel.position.y + 42.0), line2, HORIZONTAL_ALIGNMENT_LEFT, tw, 13, UiTheme.TEXT_DIM)

func _diamond(c: Vector2, r: float, col: Color) -> void:
	var pts := PackedVector2Array([c + Vector2(0.0, -r), c + Vector2(r, 0.0), c + Vector2(0.0, r), c + Vector2(-r, 0.0), c + Vector2(0.0, -r)])
	draw_polyline(pts, col, 2.0, true)
	draw_circle(c, maxf(1.6, r * 0.28), col)

## Map overlay for the galaxy map: a ring + amber diamond + "SIGNAL" tag around the trail target
## system. `to_screen` maps map coordinates (ly) to canvas pixels; `current_sid` is the player's
## current system (for the source marker). Call from a CanvasItem's _draw().
static func draw_map_overlay(canvas: CanvasItem, to_screen: Callable, galaxy: Galaxy, current_sid: int) -> void:
	if canvas == null or galaxy == null or not to_screen.is_valid():
		return
	var disc := find_discoveries()
	if disc == null or disc.signals == null:
		return
	var info := disc.signals.current()
	if info.is_empty() or bool(info.get("completed", false)):
		return
	var tid := int(info.get("target_system_id", -1))
	if tid < 0 or tid >= galaxy.systems.size():
		return
	var tp: Vector2 = info.get("target_pos", Vector2.ZERO)
	var sp_v: Variant = to_screen.call(tp)
	if not (sp_v is Vector2):
		return
	var sp: Vector2 = sp_v
	var col := UiTheme.AMBER
	var r := 22.0
	canvas.draw_arc(sp, r, 0.0, TAU, 40, Color(col.r, col.g, col.b, 0.85), 2.0, true)
	canvas.draw_arc(sp, r + 5.0, 0.0, TAU, 40, Color(col.r, col.g, col.b, 0.22), 1.2, true)
	var pts := PackedVector2Array([sp + Vector2(0.0, -r - 10.0), sp + Vector2(10.0, -r), sp + Vector2(0.0, -r + 10.0), sp + Vector2(-10.0, -r), sp + Vector2(0.0, -r - 10.0)])
	canvas.draw_polyline(pts, col, 2.0, true)
	# Connector from the current system to the target.
	if current_sid >= 0 and current_sid < galaxy.systems.size() and current_sid != tid:
		var from_v: Variant = to_screen.call(galaxy.systems[current_sid].get("pos", Vector2.ZERO))
		if from_v is Vector2:
			canvas.draw_dashed_line(from_v as Vector2, sp, Color(col.r, col.g, col.b, 0.30), 1.4, 7.0)
	var font := UiTheme.font(false)
	if font != null:
		canvas.draw_string(font, sp + Vector2(-48.0, -r - 18.0), "SIGNAL", HORIZONTAL_ALIGNMENT_CENTER, 96.0, 12, Color(col.r, col.g, col.b, 0.95))
