extends RefCounted
## Breaker (builder): BuilderScreen driven headless through its public methods (attack 6).

const U := preload("res://tests/breaker/builder/util.gd")

class FalseEconomy extends RefCounted:
	var available_calls: int = 0
	var can_afford_calls: Array = []
	var spent: Array = []
	var refunded: Array = []
	var reason: Variant = ""
	func can_afford(cost: Dictionary) -> bool:
		can_afford_calls.append(cost.duplicate(true))
		return false
	func spend(cost: Dictionary) -> bool:
		spent.append(cost.duplicate(true))
		return false
	func refund(cost: Dictionary) -> bool:
		refunded.append(cost.duplicate(true))
		return false
	func available(_def_id: String) -> bool:
		available_calls += 1
		return false
	func unavailable_reason(_def_id: String) -> Variant:
		return reason

class MinimalEconomy extends RefCounted:
	var afford: bool = true
	var avail: bool = true
	var calls: Array = []
	func can_afford(cost: Dictionary) -> bool:
		calls.append(["can_afford", cost.duplicate(true)])
		return afford
	func available(def_id: String) -> bool:
		calls.append(["available", def_id])
		return avail

class NullEconomy extends RefCounted:
	func can_afford(_cost: Dictionary) -> Variant:
		return null
	func spend(_cost: Dictionary) -> Variant:
		return null
	func refund(_cost: Dictionary) -> Variant:
		return null
	func available(_def_id: String) -> Variant:
		return null
	func unavailable_reason(_def_id: String) -> Variant:
		return null

class RichEconomy extends RefCounted:
	var stock: Dictionary = {}
	var spent: Array = []
	var refunded: Array = []
	func can_afford(cost: Dictionary) -> bool:
		for k: Variant in cost:
			if int(stock.get(str(k), 0)) < int(cost[k]):
				return false
		return true
	func spend(cost: Dictionary) -> void:
		spent.append(cost.duplicate(true))
		for k: Variant in cost:
			stock[str(k)] = int(stock.get(str(k), 0)) - int(cost[k])
	func refund(cost: Dictionary) -> void:
		refunded.append(cost.duplicate(true))
		for k: Variant in cost:
			stock[str(k)] = int(stock.get(str(k), 0)) + int(cost[k])
	func available(_def_id: String) -> bool:
		return true

func _attached_free_cell(d: ShipDesign) -> Vector2i:
	for uid_v: Variant in d.parts:
		var cells: Array[Vector2i] = d.part_cells(int(uid_v))
		for c: Vector2i in cells:
			for dir: Vector2i in ShipDesign.DIRS4:
				var n: Vector2i = c + dir
				if d.part_at(n) == 0:
					return n
	return Vector2i(100, 100)

func _open(t: TestCtx, args: Dictionary, before_add: bool = false) -> Array:
	# Returns [screen, closed_results_array].
	var scr := BuilderScreen.new()
	var got: Array = []
	scr.closed.connect(func(res: Dictionary) -> void: got.append(res))
	if before_add:
		scr.setup(args)
		t.tree.root.add_child(scr)
	else:
		t.tree.root.add_child(scr)
		scr.setup(args)
	await t.step(1)
	return [scr, got]

func _close(t: TestCtx, scr: BuilderScreen) -> void:
	if scr != null and is_instance_valid(scr):
		scr.queue_free()
	await t.step(1)

func run(t: TestCtx) -> void:
	await t.step(1)
	await _test_starter_apply_and_cancel(t)
	await _test_allow_apply_and_live(t)
	await _test_validation_blocks_apply(t)
	await _test_economies(t)
	await _test_hostile_economy_returns(t)
	await _test_large_open(t)
	await _test_hostile_args(t)

func _test_starter_apply_and_cancel(t: TestCtx) -> void:
	var src := ExampleDesigns.starter_ship()
	var src_snapshot := src.to_dict()
	var n_src := src.part_count()
	var t0 := Time.get_ticks_msec()
	var opened: Array = await _open(t, {"design": src, "title": "Shipyard"})
	var open_ms := Time.get_ticks_msec() - t0
	var scr: BuilderScreen = opened[0]
	var got: Array = opened[1]
	t.lt(float(open_ms), 2000.0, "starter screen opens under 2 s (%d ms)" % open_ms)
	t.ok(scr.model != null, "starter: model created")
	t.eq(scr.model.design.part_count(), n_src, "starter: working copy has all parts")
	t.ok(scr.apply_btn != null and not scr.apply_btn.disabled, "starter: Apply enabled for a valid design")
	t.eq(bool(scr._last_validation.get("ok", false)), true, "starter: validation ok")
	t.eq(int(scr._last_stats.get("part_count", -1)), n_src, "starter: stats computed on open")
	t.ok(not scr.is_dialog_open(), "starter: no dialog open")
	# Edit the working copy, refresh, then Apply.
	var cell := _attached_free_cell(scr.model.design)
	t.ok(scr.model.place("hull", cell, 0), "starter: place hull through model")
	t.ok(not scr.model.place("hull", cell, 0), "starter: overlapping place refused")
	scr.refresh_now()
	t.eq(int(scr._last_stats.get("part_count", -1)), n_src + 1, "starter: stats refresh after edit")
	t.eq(scr.model.cost_diff(), {"ferrite_plate": 3}, "starter: cost diff after adding hull")
	var ap := scr.apply()
	t.eq(ap, true, "starter: apply returns true")
	t.eq(got.size(), 1, "starter: closed emitted once")
	if got.size() == 1:
		var res: Dictionary = got[0]
		t.eq(res.get("saved", false), true, "starter: closed saved=true")
		t.ok(res.get("design") is ShipDesign, "starter: closed carries a ShipDesign")
		if res.get("design") is ShipDesign:
			var out_d: ShipDesign = res["design"]
			t.eq(out_d.part_count(), n_src + 1, "starter: applied design carries the edit")
			t.ok(out_d.part_at(cell) != 0, "starter: added hull in applied design")
		t.ok(not res.has("test_fly"), "starter: no test_fly flag on plain apply")
	t.eq(src.to_dict(), src_snapshot, "starter: original source design untouched by editing/applying")
	# After close, further actions are inert.
	t.ok(not scr.apply(), "starter: second apply after close returns false")
	scr.cancel()
	scr.model.place("hull", _attached_free_cell(scr.model.design), 0)
	scr.refresh_now()
	t.eq(got.size(), 1, "starter: no extra closed signals after close")
	await _close(t, scr)

	# Cancel flow.
	var src2 := ExampleDesigns.starter_ship()
	var src2_snapshot := src2.to_dict()
	var o2: Array = await _open(t, {"design": src2})
	var scr2: BuilderScreen = o2[0]
	var got2: Array = o2[1]
	t.ok(scr2.model.place("hull", _attached_free_cell(scr2.model.design), 0), "cancel: edit before cancel")
	t.eq(scr2.model.design.part_count(), n_src + 1, "cancel: working copy edited")
	scr2.cancel()
	t.eq(got2.size(), 1, "cancel: closed emitted once")
	if got2.size() == 1:
		var r: Dictionary = got2[0]
		t.eq(r.get("saved", true), false, "cancel: saved=false")
		t.ok(r.get("design") is ShipDesign, "cancel: carries a ShipDesign")
		if r.get("design") is ShipDesign:
			t.eq((r.get("design") as ShipDesign).to_dict(), src2_snapshot, "cancel: returns the unedited original")
			t.eq((r.get("design") as ShipDesign).part_count(), n_src, "cancel: original part count")
	scr2.cancel()
	t.ok(not scr2.apply(), "cancel: apply after cancel returns false")
	t.eq(got2.size(), 1, "cancel: no duplicate closed signals")
	await _close(t, scr2)

	# setup() before add_child also works.
	var src3 := ExampleDesigns.starter_ship()
	var o3: Array = await _open(t, {"design": src3}, true)
	var scr3: BuilderScreen = o3[0]
	var got3: Array = o3[1]
	t.ok(scr3.model != null and scr3.model.design.part_count() == n_src, "setup-before-add_child works")
	t.ok(scr3.apply(), "setup-before-add_child: apply works")
	t.eq(got3.size(), 1, "setup-before-add_child: closed emitted")
	await _close(t, scr3)

func _test_allow_apply_and_live(t: TestCtx) -> void:
	var src := ExampleDesigns.starter_ship()
	var o: Array = await _open(t, {"design": src, "allow_apply": false})
	var scr: BuilderScreen = o[0]
	var got: Array = o[1]
	t.eq(scr.apply_btn.visible, false, "allow_apply=false hides Apply")
	t.eq(scr.test_fly_btn.visible, false, "allow_apply=false hides Test fly")
	t.ok(not scr.apply(), "allow_apply=false: apply() returns false")
	scr.cancel()
	t.eq(got.size(), 1, "allow_apply=false: cancel still closes")
	if got.size() == 1:
		t.eq(got[0].get("saved", true), false, "allow_apply=false: cancel saved=false")
	await _close(t, scr)

	var o2: Array = await _open(t, {"design": ExampleDesigns.starter_ship(), "live": true})
	var scr2: BuilderScreen = o2[0]
	var got2: Array = o2[1]
	t.ok(scr2.test_fly_btn.visible, "live=true shows Test fly")
	t.ok(not scr2.test_fly_btn.disabled, "live=true Test fly enabled for valid ship")
	var ap2 := scr2.apply(true)
	t.eq(ap2, true, "live=true apply(true) returns true")
	t.eq(got2.size(), 1, "live=true closed emitted once")
	if got2.size() == 1:
		t.eq(got2[0].get("saved", false), true, "live=true saved=true")
		t.eq(got2[0].get("test_fly", false), true, "live=true sets test_fly=true")
		t.ok(got2[0].get("design") is ShipDesign, "live=true carries design")
	await _close(t, scr2)

	var o3: Array = await _open(t, {"design": ExampleDesigns.starter_ship(), "allow_apply": false, "live": true})
	var scr3: BuilderScreen = o3[0]
	t.eq(scr3.test_fly_btn.visible, false, "allow_apply=false + live=true hides Test fly")
	t.eq(scr3.apply_btn.visible, false, "allow_apply=false + live=true hides Apply")
	await _close(t, scr3)

func _test_validation_blocks_apply(t: TestCtx) -> void:
	# Invalid design on open: the wreck has no core.
	var wreck := ExampleDesigns.wreck()
	var o: Array = await _open(t, {"design": wreck})
	var scr: BuilderScreen = o[0]
	var got: Array = o[1]
	t.eq(bool(scr._last_validation.get("ok", true)), false, "wreck: validation reports errors")
	t.ok((scr._last_validation.get("errors", []) as Array).size() > 0, "wreck: errors list non-empty")
	t.eq(scr.apply_btn.disabled, true, "wreck: Apply disabled")
	t.ok(not scr.apply(), "wreck: apply() refused")
	t.ok(not scr.apply(true), "wreck: apply(true) refused")
	t.eq(got.size(), 0, "wreck: no closed signal when Apply is refused")
	# Fixing the design (adding a cockpit) enables Apply.
	var cockpit_cell := Vector2i(10, 10)
	t.ok(scr.model.place("cockpit", cockpit_cell, 0), "wreck: add cockpit")
	scr.refresh_now()
	t.ok(not scr.apply_btn.disabled or (scr._last_validation.get("errors", []) as Array).size() > 0, "wreck: Apply state mirrors validation (errors=%s)" % str(scr._last_validation.get("errors", [])))
	# The wreck's disconnected parts still block Apply even with a cockpit.
	if (scr._last_validation.get("errors", []) as Array).size() > 0:
		t.eq(scr.apply_btn.disabled, true, "wreck + separate cockpit: still disabled")
		t.ok(not scr.apply(), "wreck + separate cockpit: still refused")
	else:
		t.eq(scr.apply_btn.disabled, false, "wreck + cockpit: enabled when validation ok")
	await _close(t, scr)

	# Valid on open, becomes invalid after removing the core, valid again after undo.
	var o2: Array = await _open(t, {"design": ExampleDesigns.starter_ship()})
	var scr2: BuilderScreen = o2[0]
	var got2: Array = o2[1]
	t.ok(not scr2.apply_btn.disabled, "valid ship: Apply enabled initially")
	t.ok(scr2.model.remove_at(Vector2i(3, 1)), "valid ship: remove cockpit")
	scr2.refresh_now()
	t.eq(bool(scr2._last_validation.get("ok", true)), false, "no-core: validation fails")
	t.eq(scr2.apply_btn.disabled, true, "no-core: Apply disabled")
	t.ok(not scr2.apply(), "no-core: apply() refused")
	t.eq(got2.size(), 0, "no-core: no closed signal")
	t.ok(scr2.model.undo(), "no-core: undo removes the removal")
	scr2.refresh_now()
	t.eq(bool(scr2._last_validation.get("ok", false)), true, "undo: validation ok again")
	t.eq(scr2.apply_btn.disabled, false, "undo: Apply re-enabled")
	t.ok(scr2.apply(), "undo: apply succeeds")
	t.eq(got2.size(), 1, "undo: closed emitted after valid apply")
	await _close(t, scr2)

	# A drone with 25 parts is invalid and cannot be applied.
	var drone := ShipDesign.new()
	drone.name = "Too Big Drone"
	drone.kind = "drone"
	drone.add_part("drone_core", Vector2i(0, 0), 0)
	for x in range(1, 25):
		drone.add_part("hull", Vector2i(x, 0), 0)
	var o3: Array = await _open(t, {"design": drone})
	var scr3: BuilderScreen = o3[0]
	t.eq(scr3.apply_btn.disabled, true, "25-part drone: Apply disabled")
	t.ok(not scr3.apply(), "25-part drone: apply refused")
	await _close(t, scr3)

func _test_economies(t: TestCtx) -> void:
	# Null / missing / non-object economy: building is free.
	for variant: Variant in [null, "not an object", 42, {"can_afford": "nope"}]:
		var args: Dictionary = {"design": ExampleDesigns.starter_ship(), "economy": variant}
		var o: Array = await _open(t, args)
		var scr: BuilderScreen = o[0]
		var got: Array = o[1]
		t.ok(scr.model != null, "economy=%s: model created" % str(variant))
		if scr.model != null:
			var cell := _attached_free_cell(scr.model.design)
			t.ok(scr.model.place("hull", cell, 0), "economy=%s: place hull" % str(variant))
			scr.refresh_now()
			t.eq(scr.apply_btn.disabled, false, "economy=%s: Apply enabled (free building)" % str(variant))
			t.ok(scr.apply(), "economy=%s: apply succeeds" % str(variant))
			t.eq(got.size(), 1, "economy=%s: closed emitted" % str(variant))
		await _close(t, scr)
	# Truly missing economy key.
	var o_missing: Array = await _open(t, {"design": ExampleDesigns.starter_ship()})
	var scr_m: BuilderScreen = o_missing[0]
	t.ok(scr_m.model.place("hull", _attached_free_cell(scr_m.model.design), 0), "missing economy: place hull")
	scr_m.refresh_now()
	t.ok(not scr_m.apply_btn.disabled, "missing economy: Apply enabled")
	t.ok(scr_m.apply(), "missing economy: apply succeeds")
	await _close(t, scr_m)

	# Rich economy: charges for added parts, refunds removed ones.
	var eco := RichEconomy.new()
	eco.stock = {"ferrite_plate": 100, "copper_wire": 100, "circuits": 100}
	var o2: Array = await _open(t, {"design": ExampleDesigns.starter_ship(), "economy": eco})
	var scr2: BuilderScreen = o2[0]
	var got2: Array = o2[1]
	t.ok(scr2.model.place("hull", _attached_free_cell(scr2.model.design), 0), "rich economy: add hull")
	scr2.refresh_now()
	t.eq(scr2.apply_btn.disabled, false, "rich economy: can afford enabled")
	t.ok(scr2.apply(), "rich economy: apply succeeds")
	t.eq(got2.size(), 1, "rich economy: closed emitted")
	t.eq(eco.spent, [{"ferrite_plate": 3}], "rich economy: spend called with hull cost")
	t.eq(eco.refunded.size(), 0, "rich economy: no refund on pure add")
	t.eq(int(eco.stock.get("ferrite_plate", 0)), 97, "rich economy: stock decremented")
	await _close(t, scr2)

	# Can't afford: Apply stays enabled in validation terms? (afford state disables it.)
	var eco_broke := RichEconomy.new()
	eco_broke.stock = {}
	var o3: Array = await _open(t, {"design": ExampleDesigns.starter_ship(), "economy": eco_broke})
	var scr3: BuilderScreen = o3[0]
	var got3: Array = o3[1]
	t.ok(scr3.model.place("hull", _attached_free_cell(scr3.model.design), 0), "broke economy: add hull")
	scr3.refresh_now()
	t.eq(scr3.apply_btn.disabled, true, "broke economy: Apply disabled when unaffordable")
	t.ok(not scr3.apply(), "broke economy: apply refused")
	t.eq(eco_broke.spent.size(), 0, "broke economy: spend not called")
	t.eq(got3.size(), 0, "broke economy: no closed signal")
	# Removing a part gives a refund and needs no funds.
	t.ok(scr3.model.undo(), "broke economy: undo add")
	t.ok(scr3.model.remove_at(Vector2i(0, 1)), "broke economy: remove thruster_m")
	scr3.refresh_now()
	t.eq(scr3.apply_btn.disabled, false, "broke economy: refund-only change is allowed")
	t.ok(scr3.apply(), "broke economy: refund-only apply succeeds")
	t.eq(eco_broke.refunded.size(), 1, "broke economy: refund called once")
	if eco_broke.refunded.size() == 1:
		var ref: Dictionary = eco_broke.refunded[0]
		t.eq(int(ref.get("ferrite_plate", 0)), 6, "broke economy: refunded ferrite_plate 6")
		t.eq(int(ref.get("copper_wire", 0)), 4, "broke economy: refunded copper_wire 4")
		t.eq(int(ref.get("circuits", 0)), 1, "broke economy: refunded circuits 1")
	t.eq(eco_broke.spent.size(), 0, "broke economy: no spend on refund-only apply")
	await _close(t, scr3)

	# Minimal economy object (only can_afford + available) must not error.
	var mini := MinimalEconomy.new()
	var o4: Array = await _open(t, {"design": ExampleDesigns.starter_ship(), "economy": mini})
	var scr4: BuilderScreen = o4[0]
	var got4: Array = o4[1]
	t.ok(scr4.model.place("hull", _attached_free_cell(scr4.model.design), 0), "minimal economy: add hull")
	scr4.refresh_now()
	t.eq(scr4.apply_btn.disabled, false, "minimal economy: afford true enables Apply")
	t.ok(scr4.apply(), "minimal economy: apply succeeds")
	t.eq(got4.size(), 1, "minimal economy: closed emitted")
	await _close(t, scr4)

func _test_hostile_economy_returns(t: TestCtx) -> void:
	# Economy that returns false for everything (available=false, can_afford=false).
	var eco := FalseEconomy.new()
	var o: Array = await _open(t, {"design": ExampleDesigns.starter_ship(), "economy": eco})
	var scr: BuilderScreen = o[0]
	var got: Array = o[1]
	t.ok(scr.model != null, "false economy: screen opens")
	t.ok(eco.available_calls > 0, "false economy: palette asked available() on open")
	# Unchanged starter ship: nothing new to unlock or pay for.
	t.eq(bool(scr._last_validation.get("ok", true)), true, "false economy: unchanged ship still validates (original parts already owned)")
	t.ok(scr.model.place("hull", _attached_free_cell(scr.model.design), 0), "false economy: add a new hull")
	scr.refresh_now()
	var v: Dictionary = scr._last_validation
	t.eq(bool(v.get("ok", true)), false, "false economy: new locked part fails validation")
	var locked_msg := false
	for e_v: Variant in v.get("errors", []):
		if str(e_v).to_lower().contains("locked"):
			locked_msg = true
	t.ok(locked_msg, "false economy: errors mention locked part (%s)" % str(v.get("errors", [])))
	t.eq(scr.apply_btn.disabled, true, "false economy: Apply disabled")
	t.ok(not scr.apply(), "false economy: apply refused")
	t.eq(got.size(), 0, "false economy: no closed signal")
	t.eq(eco.spent.size(), 0, "false economy: spend not called")
	# Undo the locked hull, then remove a part: refund-only change should be allowed.
	t.ok(scr.model.undo(), "false economy: undo hull")
	t.ok(scr.model.remove_at(Vector2i(0, 1)), "false economy: remove thruster")
	scr.refresh_now()
	t.eq(bool(scr._last_validation.get("ok", false)), true, "false economy: refund-only design validates")
	t.eq(scr.apply_btn.disabled, false, "false economy: refund-only change enables Apply")
	t.ok(scr.apply(), "false economy: refund-only apply succeeds")
	t.eq(got.size(), 1, "false economy: closed emitted for refund-only apply")
	t.eq(eco.spent.size(), 0, "false economy: no spend on refund-only apply")
	t.eq(eco.refunded.size(), 1, "false economy: refund called once")
	await _close(t, scr)

	# Reason strings that are not strings must not crash validation messages.
	for reason_v: Variant in [null, 5, ["x"], "", "Blueprint not researched"]:
		var eco2 := FalseEconomy.new()
		eco2.reason = reason_v
		var o2: Array = await _open(t, {"design": ExampleDesigns.starter_ship(), "economy": eco2})
		var scr2: BuilderScreen = o2[0]
		t.ok(scr2.model.place("hull", _attached_free_cell(scr2.model.design), 0), "reason=%s: add hull" % str(reason_v))
		scr2.refresh_now()
		t.eq(scr2.apply_btn.disabled, true, "reason=%s: Apply disabled" % str(reason_v))
		var has_locked := false
		for e_v: Variant in scr2._last_validation.get("errors", []):
			if str(e_v).contains("locked"):
				has_locked = true
		t.ok(has_locked, "reason=%s: locked error present" % str(reason_v))
		await _close(t, scr2)

	# BUG: economy returning null (not false) triggers GDScript errors in bool(null).
	var null_eco := NullEconomy.new()
	var o3: Array = await _open(t, {"design": ExampleDesigns.starter_ship(), "economy": null_eco})
	var scr3: BuilderScreen = o3[0]
	t.ok(scr3.model != null, "null-returning economy: screen still opens")
	if scr3.model != null and scr3.apply_btn != null:
		t.ok(scr3.model.place("hull", _attached_free_cell(scr3.model.design), 0), "null-returning economy: add hull")
		scr3.refresh_now()
		t.eq(scr3.apply_btn.disabled, true, "BUG: null-returning economy treated as unavailable/unaffordable without script errors (Apply disabled=%s)" % str(not scr3.apply_btn.disabled))
		var got3: Array = o3[1]
		t.ok(not scr3.apply(), "BUG: null-returning economy apply refused")
		t.eq(got3.size(), 0, "BUG: null-returning economy emits no closed signal")
	await _close(t, scr3)

func _test_large_open(t: TestCtx) -> void:
	var big := ShipDesign.new()
	big.name = "Leviathan"
	big.kind = "ship"
	big.add_part("cockpit", Vector2i(0, 0), 0)
	for y in 50:
		for x in 100:
			if x == 0 and y == 0:
				continue
			big.add_part("hull", Vector2i(x, y), 0)
	t.eq(big.part_count(), 5000, "built 5000-part design")
	var t0 := Time.get_ticks_msec()
	var o: Array = await _open(t, {"design": big})
	var open_ms := Time.get_ticks_msec() - t0
	var scr: BuilderScreen = o[0]
	var got: Array = o[1]
	print("   [screen] 5000-part screen ready in %d ms (setup+add_child+frame)" % open_ms)
	t.lt(float(open_ms), 2000.0, "5000-part design opens under 2 s (%d ms)" % open_ms)
	t.eq(scr.model.design.part_count(), 5000, "5000-part: model has 5000 parts")
	t.eq(int(scr._last_stats.get("part_count", -1)), 5000, "5000-part: stats computed on open")
	t.eq(bool(scr._last_validation.get("ok", false)), true, "5000-part: validation ok")
	t.eq(scr.apply_btn.disabled, false, "5000-part: Apply enabled")
	# Another frame lets the deferred _post_setup/fit run.
	await t.step(2)
	t.ok(scr.model.design.part_count() == 5000 and scr.canvas != null, "5000-part: canvas ready after deferred setup")
	# Edit + refresh + apply on the large design.
	var t1 := Time.get_ticks_msec()
	t.ok(scr.model.place("hull", Vector2i(0, 50), 0), "5000-part: place one more hull")
	scr.refresh_now()
	var edit_ms := Time.get_ticks_msec() - t1
	t.lt(float(edit_ms), 1000.0, "5000-part: edit + refresh under 1 s (%d ms)" % edit_ms)
	t.eq(int(scr._last_stats.get("part_count", -1)), 5001, "5000-part: stats refreshed to 5001")
	t.ok(scr.apply(), "5000-part: apply succeeds")
	t.eq(got.size(), 1, "5000-part: closed emitted once")
	if got.size() == 1 and got[0].get("design") is ShipDesign:
		t.eq((got[0]["design"] as ShipDesign).part_count(), 5001, "5000-part: applied design has 5001 parts")
	await _close(t, scr)

	# Opening the same design with setup() before add_child().
	var big2 := big.clone()
	var t2 := Time.get_ticks_msec()
	var o2: Array = await _open(t, {"design": big2}, true)
	var open_ms2 := Time.get_ticks_msec() - t2
	print("   [screen] 5000-part screen (setup before add_child) ready in %d ms" % open_ms2)
	t.lt(float(open_ms2), 2000.0, "5000-part design (setup first) opens under 2 s (%d ms)" % open_ms2)
	t.eq(int((o2[0] as BuilderScreen)._last_stats.get("part_count", -1)), 5000, "5000-part (setup first): stats computed")
	await _close(t, o2[0])

func _test_hostile_args(t: TestCtx) -> void:
	# Empty args and wrong-typed design fall back to an empty design without errors.
	var o: Array = await _open(t, {})
	var scr: BuilderScreen = o[0]
	var got: Array = o[1]
	t.ok(scr.model != null, "empty args: model created")
	t.eq(scr.model.design.part_count(), 0, "empty args: empty working design")
	t.ok(not scr.apply(), "empty args: invalid empty design cannot be applied")
	t.eq(scr.apply_btn.disabled, true, "empty args: Apply disabled")
	scr.cancel()
	t.eq(got.size(), 1, "empty args: cancel closes")
	if got.size() == 1:
		t.eq(got[0].get("saved", true), false, "empty args: cancel saved=false")
	await _close(t, scr)

	var o2: Array = await _open(t, {"design": {"not": "a design"}, "economy": "nope", "title": 42, "live": 1, "allow_apply": 1})
	var scr2: BuilderScreen = o2[0]
	t.ok(scr2.model != null, "wrong-typed design: falls back without error")
	if scr2.model != null:
		t.eq(scr2.model.design.part_count(), 0, "wrong-typed design: empty working design")
		t.ok(not scr2.apply(), "wrong-typed design: apply refused (no core)")
	await _close(t, scr2)

	# BUG: non-bool allow_apply / live values make setup() abort with a GDScript error
	# ("Nonexistent 'bool' constructor") leaving model == null and no UI.
	for bad_v: Variant in ["yes", "no", null, [], {}]:
		var scr3 := BuilderScreen.new()
		t.tree.root.add_child(scr3)
		scr3.setup({"design": ExampleDesigns.starter_ship(), "allow_apply": bad_v})
		await t.step(1)
		t.ok(scr3.model != null and scr3.apply_btn != null, "BUG: setup tolerates allow_apply=%s (model=%s)" % [str(bad_v), str(scr3.model != null)])
		scr3.queue_free()
		await t.step(1)
	for bad_live: Variant in ["no", null, []]:
		var scr4 := BuilderScreen.new()
		t.tree.root.add_child(scr4)
		scr4.setup({"design": ExampleDesigns.starter_ship(), "live": bad_live})
		await t.step(1)
		t.ok(scr4.model != null and scr4.apply_btn != null, "BUG: setup tolerates live=%s (model=%s)" % [str(bad_live), str(scr4.model != null)])
		scr4.queue_free()
		await t.step(1)
