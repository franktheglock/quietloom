extends RefCounted
## Breaker (builder): BuilderModel consistency soak (attack 5).
## Random operation sequences with a shadow undo/redo history; invariants checked after every op.

const U := preload("res://tests/breaker/builder/util.gd")
const VALID_CHANNELS := ["", "ch1", "ch2", "enemy_near", "A_z09", "abcdefghijklmnop"]
var BAD_CHANNELS: Array = ["bad channel", "has-dash", "abcdefghijklmnopq", "café", "a.b", "a b", "x".repeat(40), "\u0000", "ch1 ", " ch1"]
const VALID_KEYS := ["", "part_1", "part_2", "part_9", "part_10", "part_12"]
const BAD_KEYS := ["part_0", "part_13", "part_01", "part_+1", "PART_1", "part_99", "part_1 ", "part_-1", "1", "part_"]
var NAMES: Array = ["Wren", "Kestrel", "A", "Ünïcødé ✦", "name with spaces", "tab\tname", "x".repeat(64)]
var BAD_NAMES: Array = ["", "   ", "\t\n", "x".repeat(65), "é".repeat(65)]
const KINDS := ["ship", "drone", "mothership", "station"]
const BAD_KINDS := ["carrier", "", "Ship", "SHIP", "fighter", "station "]

var _ops_total := 0
var _commits := 0
var _refusals := 0
var _undos := 0
var _redos := 0
var _groups := 0
var _replaces := 0
var _recent_ops: Array[String] = []
var _group_pre: String = ""
var _group_pre_depth: int = 0

func _log_op(m: BuilderModel, op: String, res: Variant, pre_depth: int) -> void:
	var r := "void"
	if res is bool:
		r = str(res)
	elif res is Dictionary:
		r = "dict"
	_recent_ops.append("%s res=%s depth %d->%d" % [op, r, pre_depth, m.undo_depth()])
	if _recent_ops.size() > 14:
		_recent_ops.pop_front()

func _recent_text() -> String:
	return " | ".join(_recent_ops)

func _top_ref(m: BuilderModel) -> Variant:
	if m._undo_stack.is_empty():
		return null
	return m._undo_stack.back()

## True when the operation pushed a history entry (works at the MAX_UNDO cap, where the depth
## stays the same but the top entry is replaced).
func _pushed(m: BuilderModel, top_before: Variant, pre_depth: int, pre_redo: int) -> bool:
	if m.undo_depth() > pre_depth:
		return true
	if m.undo_depth() < pre_depth:
		return false
	if pre_depth == 0:
		return false
	var top_after: Variant = _top_ref(m)
	if top_before == null or top_after == null:
		return top_before != null or top_after != null
	if not is_same(top_before, top_after):
		return true
	# Same top entry: a push could only have happened at the cap if the stack was popped and a
	# brand new entry was appended, which replaces the reference; content stays the same only
	# if nothing was pushed.
	return false

func _snap_diff(m: BuilderModel, expected: String) -> String:
	var parsed: Variant = JSON.parse_string(expected)
	if parsed is Dictionary:
		return U.dict_diff(U.dict_without_next_uid(m.design), parsed)
	return "snapshot not parseable"

func run(t: TestCtx) -> void:
	_test_api_surface(t)
	_test_mirror_deterministic(t)
	_test_illegal_ops_explicit(t)
	_test_next_uid_strict(t)
	_test_undo_redo_all_small(t)
	_soak(t, 0x50AC0001, "ship", 3000, 70)
	_soak(t, 0x50AC0002, "drone", 300, 20)
	_soak(t, 0x50AC0003, "station", 300, 30)
	_soak(t, 0x50AC0004, "mothership", 300, 40)
	print("   [model_soak] total ops %d: commits %d, refusals %d, undos %d, redos %d, groups %d, replaces %d" % [
		_ops_total, _commits, _refusals, _undos, _redos, _groups, _replaces])

func _test_api_surface(t: TestCtx) -> void:
	var m := BuilderModel.new(ShipDesign.new())
	for meth: String in ["place", "remove_at", "move", "rotate_at", "pick_at", "set_key", "set_toggle",
			"set_channel", "set_paint", "add_mod", "set_mod_stacks", "remove_mod", "move_mod", "set_logic",
			"set_name", "set_kind", "mirror_x", "clear", "undo", "redo", "can_undo", "can_redo",
			"cost_diff", "validate", "stats"]:
		t.ok(m.has_method(meth), "BuilderModel has method %s" % meth)
	t.ok(m.has_signal("changed"), "BuilderModel has changed signal")
	t.eq(BuilderModel.MAX_UNDO >= 200, true, "undo depth constant at least 200 (got %d)" % BuilderModel.MAX_UNDO)

func _test_mirror_deterministic(t: TestCtx) -> void:
	# 7-wide design: bounds x 0..6, mirror axis at x = 3.5.
	var base := func() -> ShipDesign:
		var d := ShipDesign.new()
		d.add_part("cockpit", Vector2i(3, 1), 0)
		for x in [0, 1, 2, 4, 5, 6]:
			d.add_part("hull", Vector2i(x, 1), 0)
		return d
	# (a) mirrored place, axis placement, mirrored remove, axis remove.
	var m := BuilderModel.new(base.call())
	m.mirror_x(true)
	var n0 := m.design.part_count()
	t.ok(m.place("hull", Vector2i(7, 0), 0), "mirror: place primary at (7,0)")
	t.eq(m.design.part_count(), n0 + 2, "mirror: two parts added")
	var u1 := m.design.part_at(Vector2i(7, 0))
	var u2 := m.design.part_at(Vector2i(-1, 0))
	t.ok(u1 > 0 and u2 > 0 and u1 != u2, "mirror: primary at (7,0), partner at (-1,0)")
	t.eq(U.geometry_problem(m.design), "", "mirror: geometry after mirrored place")
	t.ok(m.place("hull", Vector2i(3, 0), 0), "mirror: place on axis (3,0)")
	t.eq(m.design.part_count(), n0 + 3, "mirror: axis placement adds a single part")
	var before_remove := m.design.to_dict()
	t.ok(m.remove_at(Vector2i(-1, 0)), "mirror: remove partner cell")
	t.eq(m.design.part_at(Vector2i(7, 0)), 0, "mirror: primary removed with partner")
	t.eq(m.design.part_at(Vector2i(-1, 0)), 0, "mirror: partner removed")
	t.eq(m.design.part_count(), n0 + 1, "mirror: mirrored removal removes two parts")
	t.ok(m.undo(), "mirror: undo mirrored removal")
	t.eq(U.dict_without_next_uid(m.design), _strip_nuid(before_remove), "mirror: undo restores both parts and order")
	t.ok(m.remove_at(Vector2i(3, 0)), "mirror: remove axis part")
	t.eq(m.design.part_count(), n0 + 2, "mirror: axis removal removes one part only")
	# (b) rotation mirroring and footprints.
	var m2 := BuilderModel.new(base.call())
	m2.mirror_x(true)
	t.ok(m2.place("wpn_railgun", Vector2i(5, 5), 0), "mirror: place 1x2 railgun rot0")
	var p1 := m2.design.part_at(Vector2i(5, 5))
	var p2 := m2.design.part_at(Vector2i(1, 5))
	t.ok(p1 > 0 and p2 > 0 and p1 != p2, "mirror: railgun pair placed (5,5)/(1,5)")
	t.eq(int(m2.design.parts[p2]["rot"]), 2, "mirror: partner rot 0 -> 2")
	t.eq(m2.design.part_cells(p2), m2.design.footprint("wpn_railgun", Vector2i(1, 5), 2), "mirror: partner footprint matches rotated")
	t.ok(m2.place("thruster_s", Vector2i(5, 7), 1), "mirror: place thruster rot1")
	var t1 := m2.design.part_at(Vector2i(5, 7))
	var t2 := m2.design.part_at(Vector2i(1, 7))
	t.ok(t1 > 0 and t2 > 0 and t1 != t2, "mirror: thruster pair placed")
	t.eq(int(m2.design.parts[t2]["rot"]), 1, "mirror: partner rot 1 -> 1")
	t.ok(m2.place("thruster_s", Vector2i(5, 8), 3), "mirror: place thruster rot3")
	t.eq(int(m2.design.parts[m2.design.part_at(Vector2i(1, 8))]["rot"]), 3, "mirror: partner rot 3 -> 3")
	t.eq(U.geometry_problem(m2.design), "", "mirror: geometry after rotation pairs")
	# (c) mirror target blocked -> primary still placed, mirror skipped.
	var m3 := BuilderModel.new(base.call())
	m3.mirror_x(true)
	var n3 := m3.design.part_count()
	m3.place("hull", Vector2i(0, 0), 0)  # partner would be (6,0); already free? (6,1) occupied, (6,0) free
	# put a blocker at (6,2) by placing at mirror pair, then try mirroring (0,2).
	m3.place("hull", Vector2i(0, 2), 0)  # pair at (6,2)
	# Now (0,2) and (6,2) exist; place something at (6,3) directly with mirror off then mirror-on place at (0,3).
	m3.mirror_x(false)
	m3.place("hull", Vector2i(6, 3), 0)
	m3.mirror_x(true)
	var nb := m3.design.part_count()
	t.ok(m3.place("hull", Vector2i(0, 3), 0), "mirror: blocked partner still places primary")
	t.eq(m3.design.part_count(), nb + 1, "mirror: only primary added when mirror target blocked")
	t.eq(str(m3.design.get_part(m3.design.part_at(Vector2i(6, 3))).get("def", "")), "hull", "mirror: blocker untouched")
	# (d) overlapping mirror footprint (2x1 tank straddling the axis) -> mirror skipped.
	var m4 := BuilderModel.new(base.call())
	m4.mirror_x(true)
	var n4 := m4.design.part_count()
	t.ok(m4.place("fuel_tank_l", Vector2i(2, 5), 0), "mirror: 2x1 tank at (2,5) straddles axis")
	t.eq(m4.design.part_count(), n4 + 1, "mirror: overlapping mirror copy skipped")
	t.eq(U.geometry_problem(m4.design), "", "mirror: straddle geometry")
	# (e) mirrored move and rotate, and refusal when the partner's target is blocked.
	var m5 := BuilderModel.new(base.call())
	m5.mirror_x(true)
	m5.place("thruster_s", Vector2i(5, 3), 0)
	var mv1 := m5.design.part_at(Vector2i(5, 3))
	var mv2 := m5.design.part_at(Vector2i(1, 3))
	t.ok(m5.move(mv1, Vector2i(5, 4), 0), "mirror: move pair down")
	t.ok(m5.design.part_at(Vector2i(5, 4)) == mv1 and m5.design.part_at(Vector2i(1, 4)) == mv2, "mirror: both moved")
	t.ok(m5.design.part_at(Vector2i(5, 3)) == 0 and m5.design.part_at(Vector2i(1, 3)) == 0, "mirror: old cells free")
	t.ok(m5.rotate_at(Vector2i(5, 4)), "mirror: rotate_at pair")
	t.ok(int(m5.design.parts[mv1]["rot"]) == 1 and int(m5.design.parts[mv2]["rot"]) == 1, "mirror: both rotated")
	# Block partner's target: (1,6) occupied by a direct hull, try moving pair to row 6.
	m5.mirror_x(false)
	m5.place("hull", Vector2i(1, 6), 0)
	m5.mirror_x(true)
	var snap5 := m5.design.to_dict()
	var depth5 := m5.undo_depth()
	t.ok(not m5.move(mv1, Vector2i(5, 6), 1), "mirror: move refused when partner target blocked")
	t.eq(m5.design.to_dict(), snap5, "mirror: refused mirrored move changes nothing")
	t.eq(m5.undo_depth(), depth5, "mirror: refused mirrored move adds no history")
	# Moving a part onto its own partner's cell is refused and changes nothing.
	var snap5b := m5.design.to_dict()
	t.ok(not m5.move(mv1, Vector2i(1, 4), 1), "mirror: swapping onto partner cell refused")
	t.eq(m5.design.to_dict(), snap5b, "mirror: swap attempt changes nothing")
	# (f) mirrored place at the 6000 cap only places the primary.
	var full := ShipDesign.new()
	var filled := 0
	for y in 60:
		for x in 100:
			if full.add_part("hull", Vector2i(x, y), 0) > 0:
				filled += 1
	t.eq(filled, 6000, "mirror cap: filled 6000 parts")
	var m6 := BuilderModel.new(full)
	m6.mirror_x(true)
	t.ok(not m6.can_place("hull", Vector2i(0, 60), 0), "mirror cap: placement not allowed when cap reached")
	m6.mirror_x(false)
	t.ok(m6.remove_at(Vector2i(99, 59)), "mirror cap: remove a corner part (6000 -> 5999)")
	m6.mirror_x(true)
	t.ok(m6.place("hull", Vector2i(0, 60), 0), "mirror cap: place at 5999 -> 6000")
	t.eq(m6.design.part_count(), 6000, "mirror cap: cap respected")
	t.eq(m6.design.part_at(Vector2i(99, 60)), 0, "mirror cap: mirror copy over the cap skipped")
	t.eq(U.geometry_problem(m6.design), "", "mirror cap: geometry")
	# (g) no-op mirror move on a symmetrically placed pair records a spurious undo step (BUG, minor).
	var m7 := BuilderModel.new(base.call())
	m7.mirror_x(true)
	t.ok(m7.place("thruster_s", Vector2i(5, 3), 0), "mirror no-op: place pair")
	var a7 := m7.design.part_at(Vector2i(5, 3))
	var mirror7 := m7.design.part_at(Vector2i(1, 3))
	var snap7 := m7.design.to_dict()
	var depth7 := m7.undo_depth()
	var r7 := m7.move(a7, Vector2i(5, 3), 0)
	t.ok(r7, "mirror no-op move returns true")
	t.eq(U.geometry_problem(m7.design), "", "mirror no-op move geometry")
	t.eq(m7.design.to_dict(), snap7, "mirror no-op move leaves state unchanged")
	t.eq(m7.undo_depth(), depth7, "BUG: mirror no-op move adds no undo step (depth %d -> %d)" % [depth7, m7.undo_depth()])
	# Once the no-op move records no step, the next undo undoes the mirrored placement itself.
	if m7.can_undo():
		t.ok(m7.undo(), "undo after the no-op move works")
		t.eq(m7.design.part_at(Vector2i(5, 3)), 0, "undo after the no-op move reverts the primary (no spurious step)")
		t.eq(m7.design.part_at(Vector2i(1, 3)), 0, "undo after the no-op move reverts the partner (no spurious step)")
		t.eq(m7.design.part_at(Vector2i(5, 3)), 0 if a7 != 0 else 0, "primary placement was the undone step")

func _strip_nuid(d: Dictionary) -> Dictionary:
	var x := d.duplicate(true)
	x.erase("next_uid")
	return x

func _test_illegal_ops_explicit(t: TestCtx) -> void:
	var src := ExampleDesigns.gunship()
	var m := BuilderModel.new(src)
	# Add a known non-weapon, a weapon at max mods, and a logic part for coverage.
	m.place("hull", Vector2i(20, 20), 0)
	var hull_uid := m.design.part_at(Vector2i(20, 20))
	m.place("wpn_pulse", Vector2i(21, 20), 0)
	var wpn_uid := m.design.part_at(Vector2i(21, 20))
	m.place("logic_sensor", Vector2i(22, 20), 0)
	var sensor_uid := m.design.part_at(Vector2i(22, 20))
	m.place("logic_timer", Vector2i(23, 20), 0)
	var timer_uid := m.design.part_at(Vector2i(23, 20))
	m.place("logic_gate", Vector2i(24, 20), 0)
	var gate_uid := m.design.part_at(Vector2i(24, 20))
	for i in 3:
		m.add_mod(wpn_uid, "overcharge")
	m.mirror_x(false)
	m.clear_history()
	var bad_uid := 987654
	var calls: Array = [
		["place unknown def", func() -> bool: return m.place("ghost", Vector2i(30, 30), 0)],
		["place occupied", func() -> bool: return m.place("hull", Vector2i(20, 20), 0)],
		["place out of range x", func() -> bool: return m.place("hull", Vector2i(ShipDesign.MAX_CELL_COORD + 1, 0), 0)],
		["place out of range y", func() -> bool: return m.place("hull", Vector2i(0, -ShipDesign.MAX_CELL_COORD - 1), 0)],
		["place multi-cell overlap", func() -> bool: return m.place("hangar", Vector2i(20, 20), 0)],
		["remove empty cell", func() -> bool: return m.remove_at(Vector2i(30, 30))],
		["remove far cell", func() -> bool: return m.remove_at(Vector2i(9999, 9999))],
		["move unknown uid", func() -> bool: return m.move(bad_uid, Vector2i(30, 30), 0)],
		["move onto occupied", func() -> bool: return m.move(hull_uid, Vector2i(21, 20), 0)],
		["move out of range", func() -> bool: return m.move(hull_uid, Vector2i(0, ShipDesign.MAX_CELL_COORD + 1), 0)],
		["rotate empty cell", func() -> bool: return m.rotate_at(Vector2i(30, 30))],
		["set_key bad slot part_0", func() -> bool: return m.set_key(hull_uid, "part_0")],
		["set_key bad slot part_13", func() -> bool: return m.set_key(hull_uid, "part_13")],
		["set_key bad slot part_01", func() -> bool: return m.set_key(hull_uid, "part_01")],
		["set_key bad slot PART_1", func() -> bool: return m.set_key(hull_uid, "PART_1")],
		["set_key bad slot part_+1", func() -> bool: return m.set_key(hull_uid, "part_+1")],
		["set_key missing uid", func() -> bool: return m.set_key(bad_uid, "part_1")],
		["set_toggle missing uid", func() -> bool: return m.set_toggle(bad_uid, true)],
		["set_channel space", func() -> bool: return m.set_channel(hull_uid, "bad channel")],
		["set_channel dash", func() -> bool: return m.set_channel(hull_uid, "has-dash")],
		["set_channel too long", func() -> bool: return m.set_channel(hull_uid, "abcdefghijklmnopq")],
		["set_channel unicode", func() -> bool: return m.set_channel(hull_uid, "café")],
		["set_channel missing uid", func() -> bool: return m.set_channel(bad_uid, "ch1")],
		["set_paint -1", func() -> bool: return m.set_paint(hull_uid, -1)],
		["set_paint 16", func() -> bool: return m.set_paint(hull_uid, 16)],
		["set_paint missing uid", func() -> bool: return m.set_paint(bad_uid, 1)],
		["set_name empty", func() -> bool: return m.set_name("")],
		["set_name spaces", func() -> bool: return m.set_name("   \t ")],
		["set_name 65 chars", func() -> bool: return m.set_name("x".repeat(65))],
		["set_name 65 unicode", func() -> bool: return m.set_name("é".repeat(65))],
		["set_kind carrier", func() -> bool: return m.set_kind("carrier")],
		["set_kind empty", func() -> bool: return m.set_kind("")],
		["set_kind wrong case", func() -> bool: return m.set_kind("Ship")],
		["add_mod unknown mod", func() -> bool: return m.add_mod(wpn_uid, "nope")],
		["add_mod on non-weapon", func() -> bool: return m.add_mod(hull_uid, "overcharge")],
		["add_mod on missing uid", func() -> bool: return m.add_mod(bad_uid, "overcharge")],
		["add_mod past max", func() -> bool: return m.add_mod(wpn_uid, "overcharge")],
		["set_mod_stacks index -1", func() -> bool: return m.set_mod_stacks(wpn_uid, -1, 1)],
		["set_mod_stacks index 1", func() -> bool: return m.set_mod_stacks(wpn_uid, 1, 1)],
		["set_mod_stacks n 0", func() -> bool: return m.set_mod_stacks(wpn_uid, 0, 0)],
		["set_mod_stacks n 4", func() -> bool: return m.set_mod_stacks(wpn_uid, 0, 4)],
		["set_mod_stacks n -3", func() -> bool: return m.set_mod_stacks(wpn_uid, 0, -3)],
		["set_mod_stacks on non-weapon", func() -> bool: return m.set_mod_stacks(hull_uid, 0, 1)],
		["remove_mod index -1", func() -> bool: return m.remove_mod(wpn_uid, -1)],
		["remove_mod index 1", func() -> bool: return m.remove_mod(wpn_uid, 1)],
		["remove_mod on non-weapon", func() -> bool: return m.remove_mod(hull_uid, 0)],
		["move_mod index -1", func() -> bool: return m.move_mod(wpn_uid, -1, 1)],
		["move_mod index 1", func() -> bool: return m.move_mod(wpn_uid, 1, -1)],
		["move_mod delta 0", func() -> bool: return m.move_mod(wpn_uid, 0, 0)],
		["move_mod on non-weapon", func() -> bool: return m.move_mod(hull_uid, 0, 1)],
		["set_logic on non-logic part", func() -> bool: return m.set_logic(hull_uid, {"type": "always", "value": 1, "channel": "ch1"})],
		["set_logic missing uid", func() -> bool: return m.set_logic(bad_uid, {"type": "always", "value": 1, "channel": "ch1"})],
		["set_logic sensor bad type", func() -> bool: return m.set_logic(sensor_uid, {"type": "bogus", "op": ">", "value": 1, "channel": "ch1"})],
		["set_logic sensor bad op", func() -> bool: return m.set_logic(sensor_uid, {"type": "hull_pct", "op": "==", "value": 1, "channel": "ch1"})],
		["set_logic sensor NaN value", func() -> bool: return m.set_logic(sensor_uid, {"type": "hull_pct", "op": ">", "value": NAN, "channel": "ch1"})],
		["set_logic sensor string value", func() -> bool: return m.set_logic(sensor_uid, {"type": "hull_pct", "op": ">", "value": "5", "channel": "ch1"})],
		["set_logic sensor bool value", func() -> bool: return m.set_logic(sensor_uid, {"type": "hull_pct", "op": ">", "value": true, "channel": "ch1"})],
		["set_logic sensor bad channel", func() -> bool: return m.set_logic(sensor_uid, {"type": "hull_pct", "op": ">", "value": 5, "channel": "bad channel"})],
		["set_logic sensor empty channel", func() -> bool: return m.set_logic(sensor_uid, {"type": "hull_pct", "op": ">", "value": 5, "channel": ""})],
		["set_logic timer zero interval", func() -> bool: return m.set_logic(timer_uid, {"interval": 0.0, "duty": 0.5, "channel": "ch1"})],
		["set_logic timer negative interval", func() -> bool: return m.set_logic(timer_uid, {"interval": -1.0, "duty": 0.5, "channel": "ch1"})],
		["set_logic timer INF interval", func() -> bool: return m.set_logic(timer_uid, {"interval": INF, "duty": 0.5, "channel": "ch1"})],
		["set_logic timer duty 0", func() -> bool: return m.set_logic(timer_uid, {"interval": 1.0, "duty": 0.0, "channel": "ch1"})],
		["set_logic timer duty 1.1", func() -> bool: return m.set_logic(timer_uid, {"interval": 1.0, "duty": 1.1, "channel": "ch1"})],
		["set_logic timer duty NaN", func() -> bool: return m.set_logic(timer_uid, {"interval": 1.0, "duty": NAN, "channel": "ch1"})],
		["set_logic timer bad channel", func() -> bool: return m.set_logic(timer_uid, {"interval": 1.0, "duty": 0.5, "channel": "bad!"})],
		["set_logic gate bad gate", func() -> bool: return m.set_logic(gate_uid, {"gate": "nand", "in_a": "ch1", "in_b": "ch2", "channel": "ch3"})],
		["set_logic gate bad in_a", func() -> bool: return m.set_logic(gate_uid, {"gate": "and", "in_a": "", "in_b": "ch2", "channel": "ch3"})],
		["set_logic gate bad in_b", func() -> bool: return m.set_logic(gate_uid, {"gate": "or", "in_a": "ch1", "in_b": "bad in", "channel": "ch3"})],
		["set_logic gate non-string in_a", func() -> bool: return m.set_logic(gate_uid, {"gate": "and", "in_a": 5, "in_b": "ch2", "channel": "ch3"})],
		["set_logic gate bad out", func() -> bool: return m.set_logic(gate_uid, {"gate": "xor", "in_a": "ch1", "in_b": "ch2", "channel": ""})],
		["replace_design null", func() -> bool: return m.replace_design(null)],
		["replace_design identical", func() -> bool: return m.replace_design(m.design.clone())],
	]
	var fails_before := t.failures
	for c_v: Variant in calls:
		var c: Array = c_v
		var snap := m.design.to_dict()
		var ud := m.undo_depth()
		var rd := m.redo_depth()
		var res: Variant = (c[1] as Callable).call()
		var unchanged: bool = m.design.to_dict() == snap and m.undo_depth() == ud and m.redo_depth() == rd
		t.eq(res, false, "illegal op '%s' returns false (got %s)" % [str(c[0]), str(res)])
		t.ok(unchanged, "illegal op '%s' changes nothing (geo=%s)" % [str(c[0]), U.geometry_problem(m.design)])
		if t.failures - fails_before > 8:
			break
	# Blocked rotation of a 2x1 tank is refused.
	var m2 := BuilderModel.new(base_ship_7())
	m2.place("fuel_tank_l", Vector2i(0, 3), 0)
	m2.place("hull", Vector2i(0, 4), 0)
	m2.clear_history()
	var tank_uid := m2.design.part_at(Vector2i(0, 3))
	var snap2 := m2.design.to_dict()
	t.ok(not m2.move(tank_uid, Vector2i(0, 3), 1), "blocked in-place rotation refused")
	t.eq(m2.design.to_dict(), snap2, "blocked rotation leaves design unchanged")
	t.eq(m2.undo_depth(), 0, "blocked rotation adds no history")
	# Fresh model undo/redo/clear return false and change nothing.
	var m3 := BuilderModel.new(ShipDesign.new())
	t.ok(not m3.undo(), "fresh undo false")
	t.ok(not m3.redo(), "fresh redo false")
	t.ok(not m3.clear(), "clear on empty false")
	t.ok(not m3.rotate_at(Vector2i.ZERO), "rotate_at on empty false")
	# Undo/redo during a group are refused and change nothing.
	t.ok(m2.place("hull", Vector2i(60, 60), 0), "pre-group placement recorded")
	t.eq(m2.undo_depth(), 1, "pre-group history depth 1")
	m2.begin_group()
	m2.place("hull", Vector2i(50, 50), 0)
	var snap3 := m2.design.to_dict()
	t.ok(not m2.undo(), "undo during group refused")
	t.ok(not m2.redo(), "redo during group refused")
	t.eq(m2.can_undo(), false, "BUG: can_undo() false while a group is open (undo() is refused but can_undo() says true)")
	t.eq(m2.design.to_dict(), snap3, "refused undo/redo during group change nothing")
	m2.end_group()
	t.eq(m2.undo_depth(), 2, "group of one placement is one undo step")
	t.ok(m2.undo(), "undo group works after end_group")
	t.eq(m2.design.part_at(Vector2i(50, 50)), 0, "undo group removed grouped part")
	t.eq(m2.design.part_at(Vector2i(60, 60)) > 0, true, "pre-group part untouched by group undo")
	t.ok(m2.redo(), "redo group works")
	t.eq(m2.design.part_at(Vector2i(50, 50)) > 0, true, "redo group restored grouped part")
	# end_group without begin_group is ignored.
	m2.end_group()
	t.ok(m2.undo(), "extra end_group did not corrupt grouping")

func base_ship_7() -> ShipDesign:
	var d := ShipDesign.new()
	d.add_part("cockpit", Vector2i(3, 1), 0)
	for x in [0, 1, 2, 4, 5, 6]:
		d.add_part("hull", Vector2i(x, 1), 0)
	return d

func _test_next_uid_strict(t: TestCtx) -> void:
	# BUG: undoing an add does not restore next_uid, so to_dict() differs from the original.
	var blank := ShipDesign.new()
	var m := BuilderModel.new(blank)
	var orig := m.design.to_dict()
	t.ok(m.place("hull", Vector2i(0, 0), 0), "strict: place hull on blank design")
	t.ok(m.undo(), "strict: undo place")
	var nu_ok1: bool = U.dict_without_next_uid(m.design) == _strip_nuid(orig)
	t.ok(nu_ok1, "strict: undo place restores parts/name/kind/meta")
	var strict1: bool = m.design.to_dict() == orig
	t.ok(strict1, "BUG: undo of an add restores the original to_dict incl. next_uid (orig next_uid=%d got %d)" % [int(orig["next_uid"]), m.design.next_uid])
	# Full undo/redo with mixed ops.
	var src := ExampleDesigns.starter_ship()
	var m2 := BuilderModel.new(src)
	var original_dict := m2.design.to_dict()
	m2.place("hull", Vector2i(10, 0), 0)
	var added_uid := m2.design.part_at(Vector2i(10, 0))
	m2.set_key(added_uid, "part_3")
	m2.set_paint(added_uid, 4)
	m2.set_channel(added_uid, "enemy_near")
	m2.rotate_at(Vector2i(3, 1))
	m2.set_name("Renamed")
	m2.set_kind("mothership")
	m2.move(added_uid, Vector2i(11, 2), 0)
	m2.place("wpn_pulse", Vector2i(12, 2), 0)
	var w_uid := m2.design.part_at(Vector2i(12, 2))
	m2.add_mod(w_uid, "overcharge")
	m2.add_mod(w_uid, "homing")
	m2.move_mod(w_uid, 1, -1)
	m2.set_mod_stacks(w_uid, 0, 2)
	m2.remove_at(Vector2i(0, 0))
	m2.clear()
	t.ok(m2.undo(), "strict: undo clear")
	m2.place("logic_sensor", Vector2i(13, 2), 0)
	var s_uid := m2.design.part_at(Vector2i(13, 2))
	t.ok(m2.set_logic(s_uid, {"type": "enemy_in_range", "op": "<", "value": 600, "channel": "enemy_near"}), "strict: set logic")
	var final_dict := m2.design.to_dict()
	var steps := 0
	while m2.undo():
		steps += 1
		if steps > 500:
			break
	t.gt(float(steps), 10.0, "strict: undid every step (%d)" % steps)
	var nu_ok2: bool = U.dict_without_next_uid(m2.design) == _strip_nuid(original_dict)
	t.ok(nu_ok2, "strict: undo all matches original except next_uid (%s)" % U.dict_diff(m2.design.to_dict(), original_dict))
	var strict2: bool = m2.design.to_dict() == original_dict
	t.ok(strict2, "BUG: undo all restores exact original to_dict incl. next_uid (orig next_uid=%d got %d)" % [int(original_dict["next_uid"]), m2.design.next_uid])
	var redone := 0
	while m2.redo():
		redone += 1
		if redone > 500:
			break
	t.eq(redone, steps, "strict: redid every step")
	var redo_ok2: bool = m2.design.to_dict() == final_dict
	t.ok(redo_ok2, "strict: redo all equals the final state exactly (%s)" % U.dict_diff(m2.design.to_dict(), final_dict))
	# Original passed design untouched.
	var src_ok: bool = src.to_dict() == ExampleDesigns.starter_ship().to_dict()
	t.ok(src_ok, "strict: source design not mutated by model (%s)" % U.dict_diff(src.to_dict(), ExampleDesigns.starter_ship().to_dict()))

func _test_undo_redo_all_small(t: TestCtx) -> void:
	for trial in 20:
		var seed_i := 0xAB000 + trial
		var rng := RandomNumberGenerator.new()
		rng.seed = seed_i
		var src := U.random_connected_design(rng, 25, KINDS[trial % KINDS.size()], true)
		var m := BuilderModel.new(src)
		_shadow_undo.clear()
		_shadow_redo.clear()
		_group_pre = ""
		_original_dict = m.original.to_dict().duplicate(true)
		_original_snapshot = U.snapshot(m.original)
		var original := m.design.to_dict()
		var depth_target := rng.randi_range(5, 200)
		var commits := 0
		var guard := 0
		while commits < depth_target and guard < depth_target * 30:
			guard += 1
			var d0 := m.undo_depth()
			_step_random(t, m, rng, false)
			if m.undo_depth() > d0:
				commits += 1
		if m.is_grouping():
			var dg := m.undo_depth()
			var top_dg: Variant = _top_ref(m)
			m.end_group()
			if _pushed(m, top_dg, dg, m.redo_depth()):
				_shadow_push(_group_pre, m, t, true)
			_group_pre = ""
		var tag := "small[%d] seed=%d" % [trial, seed_i]
		# With a pending redo (the last ops undid something), redoing everything returns to the
		# state at the first pending undo, which is the bottom of the redo stack.
		var redo_tip := U.snapshot_no_nuid(m.design)
		var pending_redos := _shadow_redo.size()
		if pending_redos > 0:
			redo_tip = _shadow_redo[0]
		var depth := m.undo_depth()
		var undone := _walk_undo(t, m, tag)
		t.eq(undone, depth, "%s: undo count equals depth" % tag)
		var nu_ok: bool = U.dict_without_next_uid(m.design) == _strip_nuid(original)
		t.ok(nu_ok, "%s: undo-all matches original except next_uid (%s)" % [tag, U.dict_diff(m.design.to_dict(), original)])
		var redone := _walk_redo(t, m, tag)
		t.eq(redone, undone + pending_redos, "%s: redo count equals undo count plus pending redos" % tag)
		var redo_ok: bool = U.snapshot_no_nuid(m.design) == redo_tip
		t.ok(redo_ok, "%s: redo-all reaches the redo tip state (%s)" % [tag, U.dict_diff(U.dict_without_next_uid(m.design), JSON.parse_string(redo_tip) as Dictionary)])
		t.eq(U.geometry_problem(m.design), "", "%s: geometry after redo-all" % tag)

# --- random operation step shared by the small and big soaks --------------------------------

func _find_free_near(d: ShipDesign, def_id: String, rot: int, rng: RandomNumberGenerator, span: int) -> Variant:
	if not DB.parts.has(def_id):
		return null
	var cells: Array[Vector2i] = d.footprint(def_id, Vector2i.ZERO, rot)
	var b := d.bounds()
	var cx := b.position.x + rng.randi_range(-2, maxi(0, b.size.x) + 1)
	var cy := b.position.y + rng.randi_range(-2, maxi(0, b.size.y) + 1)
	if d.parts.is_empty():
		cx = rng.randi_range(-2, 2)
		cy = rng.randi_range(-2, 2)
	for attempt in 40:
		var cell := Vector2i(cx, cy) if attempt == 0 else Vector2i(cx + rng.randi_range(-span, span), cy + rng.randi_range(-span, span))
		if absi(cell.x) > ShipDesign.MAX_CELL_COORD or absi(cell.y) > ShipDesign.MAX_CELL_COORD:
			continue
		var ok := true
		for c: Vector2i in cells:
			if d.part_at(cell + c) != 0:
				ok = false
				break
		if ok:
			return cell
	return null

func _pick_uid(d: ShipDesign, rng: RandomNumberGenerator) -> int:
	if d.parts.is_empty() or rng.randf() < 0.05:
		return 999983
	var keys: Array = d.parts.keys()
	return int(keys[rng.randi_range(0, keys.size() - 1)])

func _valid_logic_config(rng: RandomNumberGenerator, logic_type: String) -> Dictionary:
	match logic_type:
		"sensor":
			return {
				"type": U.SENSOR_TYPES_REF[rng.randi_range(0, U.SENSOR_TYPES_REF.size() - 1)],
				"op": U.SENSOR_OPS_REF[rng.randi_range(0, U.SENSOR_OPS_REF.size() - 1)],
				"value": rng.randf_range(-100.0, 1000.0) if rng.randf() < 0.5 else rng.randi_range(-10, 500),
				"channel": VALID_CHANNELS[rng.randi_range(1, VALID_CHANNELS.size() - 1)],
			}
		"timer":
			return {"interval": rng.randf_range(0.1, 10.0), "duty": rng.randf_range(0.05, 1.0), "channel": VALID_CHANNELS[rng.randi_range(1, VALID_CHANNELS.size() - 1)]}
		"gate":
			var gate: String = U.GATE_TYPES_REF[rng.randi_range(0, U.GATE_TYPES_REF.size() - 1)]
			return {
				"gate": gate,
				"in_a": VALID_CHANNELS[rng.randi_range(1, VALID_CHANNELS.size() - 1)],
				"in_b": "" if gate == "not" else VALID_CHANNELS[rng.randi_range(1, VALID_CHANNELS.size() - 1)],
				"channel": VALID_CHANNELS[rng.randi_range(1, VALID_CHANNELS.size() - 1)],
			}
	return {}

func _invalid_logic_config(rng: RandomNumberGenerator, logic_type: String) -> Dictionary:
	match logic_type:
		"sensor":
			match rng.randi_range(0, 4):
				0: return {"type": "bogus", "op": ">", "value": 1, "channel": "ch1"}
				1: return {"type": "hull_pct", "op": "==", "value": 1, "channel": "ch1"}
				2: return {"type": "hull_pct", "op": ">", "value": "x", "channel": "ch1"}
				3: return {"type": "hull_pct", "op": ">", "value": 1, "channel": "bad channel"}
				_: return {"type": "hull_pct", "op": ">", "value": NAN, "channel": "ch1"}
		"timer":
			match rng.randi_range(0, 3):
				0: return {"interval": 0.0, "duty": 0.5, "channel": "ch1"}
				1: return {"interval": 1.0, "duty": 0.0, "channel": "ch1"}
				2: return {"interval": 1.0, "duty": 1.5, "channel": "ch1"}
				_: return {"interval": 1.0, "duty": 0.5, "channel": "no good"}
		"gate":
			match rng.randi_range(0, 3):
				0: return {"gate": "nand", "in_a": "ch1", "in_b": "ch2", "channel": "ch3"}
				1: return {"gate": "and", "in_a": "", "in_b": "ch2", "channel": "ch3"}
				2: return {"gate": "or", "in_a": "ch1", "in_b": 7, "channel": "ch3"}
				_: return {"gate": "xor", "in_a": "ch1", "in_b": "ch2", "channel": ""}
	return {}

func _step_random(t: TestCtx, m: BuilderModel, rng: RandomNumberGenerator, verbose_fail: bool) -> void:
	_ops_total += 1
	var ids := U.part_ids()
	var mid := U.mod_ids()
	var pre: String = U.snapshot_no_nuid(m.design)
	var pre_depth := m.undo_depth()
	var pre_redo := m.redo_depth()
	var top_before: Variant = _top_ref(m)
	var was_mirror := m.mirror_enabled
	var in_group := m.is_grouping()
	var op := ""
	var res: Variant = null
	var kind := rng.randi_range(0, 99)
	# Inside a group only edits are allowed (undo/redo would be refused), and end_group fires often.
	if in_group and rng.randi_range(0, 3) == 0:
		op = "end_group"
		m.end_group()
		if _pushed(m, top_before, pre_depth, pre_redo):
			_groups += 1
			_shadow_push(_group_pre, m, t, true)
		elif m.undo_depth() != pre_depth:
			t.ok(false, "group push changed depth by %d" % (m.undo_depth() - pre_depth))
		_group_pre = ""
		_log_op(m, "end_group", res, pre_depth)
		_post_checks(t, m, pre, pre_depth, pre_redo, false, "end_group", res)
		return
	if kind < 20:
		op = "place"
		var def_id: String = ids[rng.randi_range(0, ids.size() - 1)]
		if rng.randf() < 0.06:
			def_id = "ghost"
		var rot := rng.randi_range(-2, 5)
		var cell: Vector2i
		if rng.randf() < 0.08:
			cell = Vector2i(rng.randi_range(9995, 10003), rng.randi_range(9995, 10003))
		elif rng.randf() < 0.15:
			cell = Vector2i(rng.randi_range(-15, 15), rng.randi_range(-15, 15))
		else:
			var cv: Variant = _find_free_near(m.design, def_id, posmod(rot, 4), rng, 3)
			cell = cv if cv != null else Vector2i(rng.randi_range(-5, 20), rng.randi_range(-5, 20))
		var paint := rng.randi_range(-1, 17)
		res = m.place(def_id, cell, rot, paint)
	elif kind < 32:
		op = "remove_at"
		var cell_r: Vector2i
		if not m.design.parts.is_empty() and rng.randf() < 0.8:
			var u := _pick_uid(m.design, rng)
			if m.design.parts.has(u):
				var cells: Array[Vector2i] = m.design.part_cells(u)
				cell_r = cells[rng.randi_range(0, cells.size() - 1)]
			else:
				cell_r = Vector2i(rng.randi_range(-5, 15), rng.randi_range(-5, 15))
		else:
			cell_r = Vector2i(rng.randi_range(-5, 15), rng.randi_range(-5, 15))
		res = m.remove_at(cell_r)
	elif kind < 44:
		op = "move"
		var uid := _pick_uid(m.design, rng)
		var rot := rng.randi_range(-1, 4)
		var cell_m: Vector2i
		if m.design.parts.has(uid) and rng.randf() < 0.4:
			var p: Dictionary = m.design.parts[uid]
			var old: Vector2i = p.get("cell", Vector2i.ZERO)
			var base: Variant = _find_free_near(m.design, str(p.get("def", "")), posmod(rot, 4), rng, 3)
			cell_m = base if base != null else old + Vector2i(rng.randi_range(-2, 2), rng.randi_range(-2, 2))
		else:
			cell_m = Vector2i(rng.randi_range(-5, 18), rng.randi_range(-5, 18))
		res = m.move(uid, cell_m, rot)
	elif kind < 49:
		op = "rotate_at"
		var cell_ro := Vector2i(rng.randi_range(-5, 18), rng.randi_range(-5, 18))
		if not m.design.parts.is_empty() and rng.randf() < 0.8:
			var u2 := _pick_uid(m.design, rng)
			if m.design.parts.has(u2):
				var cs: Array[Vector2i] = m.design.part_cells(u2)
				cell_ro = cs[rng.randi_range(0, cs.size() - 1)]
		res = m.rotate_at(cell_ro)
	elif kind < 52:
		op = "pick_at"
		var pick_cell := Vector2i(rng.randi_range(-5, 15), rng.randi_range(-5, 15))
		if not m.design.parts.is_empty() and rng.randf() < 0.8:
			var u3 := _pick_uid(m.design, rng)
			if m.design.parts.has(u3):
				var cs3: Array[Vector2i] = m.design.part_cells(u3)
				pick_cell = cs3[rng.randi_range(0, cs3.size() - 1)]
		var info: Dictionary = m.pick_at(pick_cell)
		var at_uid := m.design.part_at(pick_cell)
		res = true
		if at_uid == 0:
			if not info.is_empty():
				t.ok(false, "pick_at empty cell returned %s" % str(info))
		else:
			if int(info.get("uid", 0)) != at_uid:
				t.ok(false, "pick_at uid mismatch got %s want %d" % [str(info.get("uid")), at_uid])
			else:
				var lp: Dictionary = m.design.parts[at_uid]
				for f: String in ["def", "cell", "rot", "key", "toggle", "channel", "mods", "paint", "custom"]:
					if info.get(f) != lp.get(f):
						t.ok(false, "pick_at field %s mismatch: %s vs %s" % [f, str(info.get(f)), str(lp.get(f))])
				# pick_at returns a copy: mutating it must not touch the design.
				if info.get("custom") is Dictionary:
					(info["custom"] as Dictionary)["__probe__"] = true
				if info.get("mods") is Array and not (info["mods"] as Array).is_empty():
					((info["mods"] as Array)[0] as Dictionary)["n"] = 999
				if m.design.parts[at_uid].get("custom", {}) != lp.get("custom"):
					t.ok(false, "pick_at custom copy shares memory with the design")
				if m.design.parts[at_uid].get("mods", []) != lp.get("mods"):
					t.ok(false, "pick_at mods copy shares memory with the design")
	elif kind < 56:
		op = "set_key"
		var uid := _pick_uid(m.design, rng)
		var slot: String = VALID_KEYS[rng.randi_range(0, VALID_KEYS.size() - 1)] if rng.randf() < 0.6 else BAD_KEYS[rng.randi_range(0, BAD_KEYS.size() - 1)]
		res = m.set_key(uid, slot)
	elif kind < 59:
		op = "set_toggle"
		res = m.set_toggle(_pick_uid(m.design, rng), rng.randf() < 0.5)
	elif kind < 63:
		op = "set_channel"
		var ch: String = VALID_CHANNELS[rng.randi_range(0, VALID_CHANNELS.size() - 1)] if rng.randf() < 0.6 else BAD_CHANNELS[rng.randi_range(0, BAD_CHANNELS.size() - 1)]
		res = m.set_channel(_pick_uid(m.design, rng), ch)
	elif kind < 66:
		op = "set_paint"
		res = m.set_paint(_pick_uid(m.design, rng), rng.randi_range(-2, 17))
	elif kind < 70:
		op = "add_mod"
		var uid_m := _pick_uid(m.design, rng)
		var mod: String = mid[rng.randi_range(0, mid.size() - 1)] if rng.randf() < 0.9 else "nope"
		res = m.add_mod(uid_m, mod)
	elif kind < 73:
		op = "set_mod_stacks"
		var uid_s := _pick_uid(m.design, rng)
		var mods_sz := 0
		if m.design.parts.has(uid_s):
			mods_sz = (m.design.parts[uid_s].get("mods", []) as Array).size()
		res = m.set_mod_stacks(uid_s, rng.randi_range(-1, mods_sz), rng.randi_range(-2, 5))
	elif kind < 76:
		op = "remove_mod"
		var uid_rm := _pick_uid(m.design, rng)
		var sz := 0
		if m.design.parts.has(uid_rm):
			sz = (m.design.parts[uid_rm].get("mods", []) as Array).size()
		res = m.remove_mod(uid_rm, rng.randi_range(-1, maxi(0, sz)))
	elif kind < 79:
		op = "move_mod"
		var uid_mm := _pick_uid(m.design, rng)
		var sz2 := 0
		if m.design.parts.has(uid_mm):
			sz2 = (m.design.parts[uid_mm].get("mods", []) as Array).size()
		res = m.move_mod(uid_mm, rng.randi_range(-1, maxi(0, sz2)), rng.randi_range(-2, 2))
	elif kind < 85:
		op = "set_logic"
		var uid_l := _pick_uid(m.design, rng)
		var lt := ""
		if m.design.parts.has(uid_l):
			var def: Dictionary = DB.parts.get(str((m.design.parts[uid_l] as Dictionary).get("def", "")), {})
			lt = str(def.get("logic", ""))
		if lt == "":
			res = m.set_logic(uid_l, {"type": "always", "op": ">", "value": 1, "channel": "ch1"})
		elif rng.randf() < 0.65:
			res = m.set_logic(uid_l, _valid_logic_config(rng, lt))
		else:
			res = m.set_logic(uid_l, _invalid_logic_config(rng, lt))
	elif kind < 88:
		op = "set_name"
		var nm: String = NAMES[rng.randi_range(0, NAMES.size() - 1)] if rng.randf() < 0.65 else BAD_NAMES[rng.randi_range(0, BAD_NAMES.size() - 1)]
		res = m.set_name(nm)
	elif kind < 91:
		op = "set_kind"
		var kd: String = KINDS[rng.randi_range(0, KINDS.size() - 1)] if rng.randf() < 0.7 else BAD_KINDS[rng.randi_range(0, BAD_KINDS.size() - 1)]
		res = m.set_kind(kd)
	elif kind < 94:
		op = "mirror"
		m.mirror_x(not m.mirror_enabled)
		res = true
		op = "mirror"
	elif kind < 95:
		op = "clear"
		res = m.clear()
	elif kind < 96:
		op = "replace_design"
		if rng.randf() < 0.3:
			res = m.replace_design(m.design.clone())
		else:
			var other := U.random_connected_design(rng, 20, KINDS[rng.randi_range(0, KINDS.size() - 1)], true)
			if rng.randf() < 0.2:
				# A design identical to the current one must be refused.
				other = ShipDesign.from_dict(m.design.to_dict())
			res = m.replace_design(other)
		if res:
			_replaces += 1
	elif kind < 99:
		op = "redo" if rng.randf() < 0.5 else "undo"
		if op == "undo":
			res = m.undo()
			if res:
				_undos += 1
				_log_op(m, op, res, pre_depth)
				_shadow_do_undo(pre, m, t)
				_post_checks(t, m, pre, pre_depth, pre_redo, true, op, res)
				return
		else:
			res = m.redo()
			if res:
				_redos += 1
				_log_op(m, op, res, pre_depth)
				_shadow_do_redo(pre, m, t)
				_post_checks(t, m, pre, pre_depth, pre_redo, true, op, res)
				return
	else:
		if in_group:
			op = "end_group"
			m.end_group()
			if _pushed(m, top_before, pre_depth, pre_redo):
				_groups += 1
				_shadow_push(_group_pre, m, t, true)
			elif m.undo_depth() != pre_depth:
				t.ok(false, "group push changed depth by %d" % (m.undo_depth() - pre_depth))
			_group_pre = ""
			_log_op(m, op, res, pre_depth)
			_post_checks(t, m, pre, pre_depth, pre_redo, false, op, res)
			return
		else:
			op = "begin_group"
			m.begin_group()
			res = true
			_group_pre = pre
			_group_pre_depth = pre_depth
			# begin_group changes no design state.
	# --- normal op post-processing
	if op == "mirror":
		if m.mirror_enabled == was_mirror:
			t.ok(false, "mirror toggle did not flip")
		# mirror mode is not part of the design dictionary.
	elif in_group and m.is_grouping():
		# Part of an open group: no history push yet, design may have changed.
		pass
	elif _pushed(m, top_before, pre_depth, pre_redo):
		_commits += 1
		_shadow_push(pre, m, t, false)
	elif m.undo_depth() != pre_depth:
		t.ok(false, "op %s changed undo depth from %d to %d" % [op, pre_depth, m.undo_depth()])
	else:
		# No history entry was pushed: state must be identical (or op is group begin).
		if op != "begin_group":
			var post: String = U.snapshot_no_nuid(m.design)
			if post != pre:
				t.ok(false, "op %s changed the design without pushing history (pre_depth=%d)" % [op, pre_depth])
			if m.redo_depth() != pre_redo:
				t.ok(false, "op %s changed redo depth without pushing history" % op)
	if res is bool and not (res as bool):
		_refusals += 1
	_log_op(m, op, res, pre_depth)
	_post_checks(t, m, pre, pre_depth, pre_redo, false, op, res)

func _shadow_push(pre: String, m: BuilderModel, t: TestCtx, grouped: bool) -> void:
	_shadow_undo.append(pre)
	while _shadow_undo.size() > BuilderModel.MAX_UNDO:
		_shadow_undo.pop_front()
	_shadow_redo.clear()
	if m.redo_depth() != 0:
		t.ok(false, "push history did not clear model redo stack (redo_depth=%d, grouped=%s)" % [m.redo_depth(), str(grouped)])

var _shadow_undo: Array[String] = []
var _shadow_redo: Array[String] = []

func _shadow_do_undo(pre: String, m: BuilderModel, t: TestCtx) -> void:
	if _shadow_undo.is_empty():
		t.ok(false, "model undo succeeded but shadow undo stack is empty")
		return
	var expected: String = _shadow_undo.pop_back()
	_shadow_redo.append(pre)
	var got: String = U.snapshot_no_nuid(m.design)
	if got != expected:
		t.ok(false, "undo diverged from shadow history (model depth=%d, shadow undo=%d; diff %s; recent: %s)" % [m.undo_depth(), _shadow_undo.size(), _snap_diff(m, expected), _recent_text()])
	if m.redo_depth() != _shadow_redo.size():
		t.ok(false, "model redo_depth %d != shadow %d after undo" % [m.redo_depth(), _shadow_redo.size()])

func _shadow_do_redo(pre: String, m: BuilderModel, t: TestCtx) -> void:
	if _shadow_redo.is_empty():
		t.ok(false, "model redo succeeded but shadow redo stack is empty")
		return
	var expected: String = _shadow_redo.pop_back()
	_shadow_undo.append(pre)
	while _shadow_undo.size() > BuilderModel.MAX_UNDO:
		_shadow_undo.pop_front()
	var got: String = U.snapshot_no_nuid(m.design)
	if got != expected:
		t.ok(false, "redo diverged from shadow history (model undo_depth=%d, shadow undo=%d; diff %s; recent: %s)" % [m.undo_depth(), _shadow_undo.size(), _snap_diff(m, expected), _recent_text()])
	if m.redo_depth() != _shadow_redo.size():
		t.ok(false, "model redo_depth %d != shadow %d after redo" % [m.redo_depth(), _shadow_redo.size()])

func _post_checks(t: TestCtx, m: BuilderModel, pre: String, pre_depth: int, pre_redo: int, is_history_op: bool, op: String, res: Variant) -> void:
	# 1) Illegal / refused operations must change nothing.
	if res is bool and not (res as bool):
		var now: String = U.snapshot_no_nuid(m.design)
		if now != pre or m.undo_depth() != pre_depth or m.redo_depth() != pre_redo:
			t.ok(false, "refused op %s changed state (design_changed=%s depth %d->%d redo %d->%d)" % [op, str(now != pre), pre_depth, m.undo_depth(), pre_redo, m.redo_depth()])
	# 2) Geometry / index invariants.
	var gp := U.geometry_problem(m.design)
	if gp != "":
		t.ok(false, "op %s left inconsistent design: %s" % [op, gp])
	# 3) Cost diff equals design cost minus original cost.
	var exp_diff := U.cost_delta(U.calc_cost(m.design), U.calc_cost(m.original))
	var got_diff := m.cost_diff()
	if got_diff != exp_diff:
		t.ok(false, "op %s cost_diff mismatch got %s want %s" % [op, str(got_diff), str(exp_diff)])
	# 4) Original is immutable.
	if U.snapshot(m.original) != _original_snapshot:
		t.ok(false, "op %s mutated model.original" % op)
	# 5) Periodic heavier checks.
	if _ops_total % 25 == 0:
		var st := m.stats_now()
		var exp_stats := U.expected_stats(m.design)
		for k: String in U.STAT_KEYS:
			if k == "cost":
				continue
			if st.get(k) != exp_stats.get(k):
				if not (typeof(st.get(k)) in [TYPE_FLOAT, TYPE_INT] and typeof(exp_stats.get(k)) in [TYPE_FLOAT, TYPE_INT] and absf(float(st.get(k)) - float(exp_stats.get(k))) <= 1e-6 * maxf(1.0, absf(float(exp_stats.get(k))))):
					t.ok(false, "op %s stats_now[%s] mismatch got %s want %s" % [op, k, str(st.get(k)), str(exp_stats.get(k))])
		var exp_cost := U.calc_cost(m.design)
		if st.get("cost") != exp_cost or st.get("total_cost") != exp_cost:
			t.ok(false, "op %s stats_now cost mismatch got %s/%s want %s" % [op, str(st.get("cost")), str(st.get("total_cost")), str(exp_cost)])
		if str(st.get("name", "")) != m.design.name or str(st.get("kind", "")) != m.design.kind:
			t.ok(false, "op %s stats_now name/kind mismatch" % op)
		var v := m.validate()
		var dv := m.design.validate()
		if bool(v.get("ok", true)) != bool(dv.get("ok", false)):
			t.ok(false, "op %s model.validate ok %s != design.validate ok %s" % [op, str(v.get("ok")), str(dv.get("ok"))])
		if (v.get("errors", []) as Array).size() != (dv.get("errors", []) as Array).size():
			t.ok(false, "op %s model.validate error count mismatch" % op)
		if (v.get("warnings", []) as Array).size() < (dv.get("warnings", []) as Array).size():
			t.ok(false, "op %s model.validate dropped warnings" % op)
		for it_v: Variant in v.get("items", []):
			var it: Dictionary = it_v
			var cell_it: Variant = it.get("cell")
			if cell_it != null and cell_it is Vector2i:
				var c: Vector2i = cell_it
				if int(it.get("uid", 0)) != m.design.part_at(c):
					# Power-deficit items name a cell only when a part sits there.
					if str(it.get("severity", "")) == "error":
						t.ok(false, "op %s validation item uid %s does not match part at %s" % [op, str(it.get("uid")), str(c)])

var _original_snapshot := ""
var _original_dict: Dictionary = {}

func _soak(t: TestCtx, seed_v: int, kind: String, n_ops: int, max_parts: int) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_v
	var src := U.random_connected_design(rng, max_parts, kind, true)
	var m := BuilderModel.new(src)
	_shadow_undo.clear()
	_shadow_redo.clear()
	_group_pre = ""
	_original_snapshot = U.snapshot(m.original)
	_original_dict = m.original.to_dict().duplicate(true)
	if m.design.to_dict() != m.original.to_dict():
		t.ok(false, "soak seed=%d: working copy differs from original at start" % seed_v)
	var fails_before := t.failures
	var start_ops := _ops_total
	var commits_at_start := _commits
	for i in n_ops:
		# Leave the group closed occasionally and keep undo/redo reachable.
		if m.is_grouping() and rng.randf() < 0.25:
			var d_g := m.undo_depth()
			var top_g: Variant = _top_ref(m)
			m.end_group()
			if _pushed(m, top_g, d_g, m.redo_depth()):
				_groups += 1
				_shadow_push(_group_pre, m, t, true)
			_group_pre = ""
		_step_random(t, m, rng, false)
		if _ops_total - start_ops > n_ops:
			break
		if t.failures - fails_before > 25:
			t.ok(false, "soak seed=%d kind=%s stopped early at op %d after 25 failures" % [seed_v, kind, i])
			break
	if m.is_grouping():
		var d_e := m.undo_depth()
		var top_e: Variant = _top_ref(m)
		m.end_group()
		if _pushed(m, top_e, d_e, m.redo_depth()):
			_groups += 1
			_shadow_push(_group_pre, m, t, true)
		_group_pre = ""
	t.eq(U.geometry_problem(m.design), "", "soak seed=%d kind=%s: final geometry" % [seed_v, kind])
	var orig_ok: bool = m.original.to_dict() == _original_dict
	t.ok(orig_ok, "soak seed=%d kind=%s: original unchanged at end (%s)" % [seed_v, kind, U.dict_diff(m.original.to_dict(), _original_dict)])
	# Walk the whole available history back and forward again, checking every step.
	var redo_tip := U.snapshot_no_nuid(m.design)
	var pending_redos := _shadow_redo.size()
	if pending_redos > 0:
		redo_tip = _shadow_redo[0]
	var depth := m.undo_depth()
	var tag := "soak seed=%d kind=%s" % [seed_v, kind]
	var undone := _walk_undo(t, m, tag)
	t.eq(undone, depth, "%s: undone count equals depth" % tag)
	t.eq(m.undo_depth(), 0, "%s: undo_depth 0 after undoing everything" % tag)
	t.ok(not m.can_undo(), "%s: can_undo false after undo-all" % tag)
	var redone := _walk_redo(t, m, tag)
	t.eq(redone, undone + pending_redos, "%s: redo count equals undo count plus pending redos" % tag)
	t.ok(not m.can_redo(), "%s: can_redo false after redo-all" % tag)
	var redo_final_ok: bool = U.snapshot_no_nuid(m.design) == redo_tip
	t.ok(redo_final_ok, "%s: redo everything reaches the redo tip state (%s; recent: %s)" % [tag, U.dict_diff(U.dict_without_next_uid(m.design), JSON.parse_string(redo_tip) as Dictionary), _recent_text()])
	t.eq(U.geometry_problem(m.design), "", "%s: geometry after redo-all" % tag)
	print("   [model_soak] %s: %d ops (%d commits) on %d-part design, history %d deep, failures %d" % [
		tag, _ops_total - start_ops, _commits - commits_at_start, m.original.part_count(), undone, t.failures - fails_before])

func _walk_undo(t: TestCtx, m: BuilderModel, tag: String) -> int:
	var n := 0
	while true:
		if m.can_undo() != not _shadow_undo.is_empty():
			t.ok(false, "%s: can_undo %s but shadow has %d entries" % [tag, str(m.can_undo()), _shadow_undo.size()])
		if m.can_redo() != not _shadow_redo.is_empty():
			t.ok(false, "%s: can_redo %s but shadow has %d entries" % [tag, str(m.can_redo()), _shadow_redo.size()])
		if not m.can_undo():
			break
		var pre := U.snapshot_no_nuid(m.design)
		if not m.undo():
			t.ok(false, "%s: can_undo true but undo() returned false" % tag)
			break
		n += 1
		var expected: String = _shadow_undo.pop_back()
		_shadow_redo.append(pre)
		if U.snapshot_no_nuid(m.design) != expected:
			t.ok(false, "%s: undo step %d diverged from shadow history (diff %s; recent: %s)" % [tag, n, _snap_diff(m, expected), _recent_text()])
			break
		if m.redo_depth() != _shadow_redo.size() or m.undo_depth() != _shadow_undo.size():
			t.ok(false, "%s: stack depths diverged after undo step %d (undo %d/%d redo %d/%d)" % [tag, n, m.undo_depth(), _shadow_undo.size(), m.redo_depth(), _shadow_redo.size()])
			break
		if n > BuilderModel.MAX_UNDO + 5:
			t.ok(false, "%s: undo loop exceeded MAX_UNDO" % tag)
			break
	return n

func _walk_redo(t: TestCtx, m: BuilderModel, tag: String) -> int:
	var n := 0
	while true:
		if m.can_redo() != not _shadow_redo.is_empty():
			t.ok(false, "%s: can_redo %s but shadow has %d entries" % [tag, str(m.can_redo()), _shadow_redo.size()])
			break
		if not m.can_redo():
			break
		var pre := U.snapshot_no_nuid(m.design)
		if not m.redo():
			t.ok(false, "%s: can_redo true but redo() returned false" % tag)
			break
		n += 1
		var expected: String = _shadow_redo.pop_back()
		_shadow_undo.append(pre)
		while _shadow_undo.size() > BuilderModel.MAX_UNDO:
			_shadow_undo.pop_front()
		if U.snapshot_no_nuid(m.design) != expected:
			t.ok(false, "%s: redo step %d diverged from shadow history (diff %s; recent: %s)" % [tag, n, _snap_diff(m, expected), _recent_text()])
			break
		if m.redo_depth() != _shadow_redo.size() or m.undo_depth() != _shadow_undo.size():
			t.ok(false, "%s: stack depths diverged after redo step %d (undo %d/%d redo %d/%d)" % [tag, n, m.undo_depth(), _shadow_undo.size(), m.redo_depth(), _shadow_redo.size()])
			break
		if n > BuilderModel.MAX_UNDO + 5:
			t.ok(false, "%s: redo loop exceeded MAX_UNDO" % tag)
			break
	return n
