extends RefCounted
## Surface survival integration: land on a real planet, step outside, walk with WASD against
## terrain / ship / disc edge, mine ore/rock/crystal/sand with the RMB beam into the Inventory,
## harvest flora (with the harvest_gauntlet bonus), kill and loot a creature, re-enter the ship
## with F, take off (L), remote take-off while outside, suit oxygen drain/refill on real Planet
## setups, surface death/respawn into a fresh pod, and the Inventory screen (0, 400 entries,
## tabs, transfer, use, open/close via Player I action and Esc).

const MAIN_SCENE := "res://src/main.tscn"

var _main: Node = null
var _toasts: Array[String] = []
var _closed_count: int = 0

func run(t: TestCtx) -> void:
	await t.step(1)
	Ev.on("toast", _on_toast)
	_main = (load(MAIN_SCENE) as PackedScene).instantiate()
	_main.set("forced_mode", "galaxy")
	t.tree.root.add_child(_main)
	await t.step(6)
	t.ok(Game.world is StarSystem, "galaxy main boots a StarSystem")
	var sys := Game.world as StarSystem
	var player := Game.player as Player
	t.ok(sys != null and player != null, "StarSystem and Player exist")
	var main_inv: Variant = _main.get("inventory")
	t.ok(main_inv is Inventory, "main creates Game.inventory")
	t.ok((Game.ui as ScreenManager).has_screen("inventory"), "inventory screen is registered")
	if sys == null or player == null or not (main_inv is Inventory):
		await _cleanup(t)
		return
	var inv := main_inv as Inventory
	inv.bank.clear()
	inv.credits = 0
	# Main wires Discoveries rewards into the Inventory wallet and station docking into cargo transfer.
	var disc := _main.get("discoveries") as Discoveries
	t.ok(disc != null and disc.credits_provider.is_valid(), "main wires Discoveries first-scan rewards to Inventory credits")
	if disc != null and disc.credits_provider.is_valid():
		var before_cr := inv.credits
		var scan_res := disc.register_scan({"id": "surface_test:station", "kind": "station", "base_name": "Reward Test", "reward": 60})
		t.ok(bool(scan_res.get("new", false)), "main Discoveries registers a fresh scan")
		t.eq(inv.credits, before_cr + 60, "main wired first-scan reward lands in Inventory.credits")
		inv.credits = 0
	if not sys.station_list.is_empty() and player.vessel != null and is_instance_valid(player.vessel):
		var st := sys.station_list[0] as Vessel
		var pv0: Vessel = player.vessel
		pv0.cargo.clear()
		pv0.cargo["ferrite_ore"] = 5
		Ev.emit("docked", {"vessel": pv0, "target": st})
		t.eq(inv.count("ferrite_ore"), 5, "main auto-transfers ship cargo into the bank when docking at a station")
		t.eq(pv0.cargo_used(), 0, "ship cargo is emptied by the station dock hook")
		inv.bank.clear()
		pv0.cargo.clear()

	# --- land on the homeworld -----------------------------------------------------------------
	var entry := _pick_planet(sys)
	t.ok(not entry.is_empty(), "found a planet to land on")
	if entry.is_empty():
		await _cleanup(t)
		return
	entry["orbit_period"] = 1.0e9
	var planet := entry["node"] as Planet
	t.ok(planet != null, "homeworld uses the real Planet script")
	if planet == null:
		await _cleanup(t)
		return
	var landed := await _land_on(t, player, sys, entry)
	t.ok(landed, "ships lands on the planet through the real landing check")
	if not landed:
		await _cleanup(t)
		return
	t.eq(player.state, Player.State.LANDED, "state is LANDED after landing")
	t.eq(sys.current_planet, planet, "StarSystem.current_planet is the landed planet")

	# --- leave the cockpit onto the surface ---------------------------------------------------
	var ship: Vessel = player.vessel
	var ok_leave := player.enter_on_foot()
	await t.step(3)
	t.eq(ok_leave, true, "F/enter_on_foot leaves the cockpit onto the surface")
	t.eq(player.state, Player.State.ON_FOOT, "state is ON_FOOT after stepping out")
	var ch: Character = player.character
	t.ok(ch != null and is_instance_valid(ch), "on-foot Character exists")
	if ch == null:
		await _cleanup(t)
		return
	var ofp := player.onfoot
	t.ok(ofp != null and ofp.is_surface_outside(), "OnFootPlayer reports surface mode")
	t.eq(ch.vessel, null, "Character.vessel is null while outside on the surface")
	t.eq(ch.get_parent(), Game.world, "Character is parented to the world node")
	var spawn_p := ch.world_pos()
	t.ok(planet.is_walkable_at(spawn_p), "Character spawns on a walkable surface tile")
	t.ok(SurfaceWalk.dist_to_ship(ship, spawn_p) <= OnFootPlayer.BOARD_REACH + 12.0, "spawn is next to the landed ship (%.1f px)" % SurfaceWalk.dist_to_ship(ship, spawn_p))
	t.ok(ship != null and not ship.interior_visible, "landed ship interior view stays hidden on the surface")
	var cam := Game.camera as CameraRig
	t.ok(cam != null and cam.get_target() == ch, "camera follows the surface Character")
	t.approx(cam.zoom_goal(), CameraRig.SURFACE_ZOOM, 0.001, "surface camera zoom goal is ~3.2")
	await t.step(25)
	t.ok(cam != null and cam.zoom.x > 2.2, "camera actually zooms in toward the surface zoom (%.2f)" % (cam.zoom.x if cam != null else 0.0))

	# --- WASD movement in world directions ----------------------------------------------------
	await _test_surface_walk(t, player, ofp, ch, planet, ship)

	# --- mining beam ---------------------------------------------------------------------------
	var patch_tc := await _test_mining(t, player, ofp, ch, planet, ship, inv)

	# --- harvest a real plant ------------------------------------------------------------------
	await _test_harvest(t, player, ofp, ch, planet, ship, inv)

	# --- kill a creature and loot it -----------------------------------------------------------
	await _test_creature_loot(t, player, ofp, ch, planet, inv, patch_tc)

	# --- rock wall + ship footprint + disc edge ------------------------------------------------
	await _test_collision(t, player, ofp, ch, planet, ship, patch_tc)

	# --- consume a medkit from the inventory screen while on foot ------------------------------
	await _test_surface_consumable(t, player, ch, inv)
	ofp.oxygen = 100.0
	for k_v: Variant in ofp.hazard_meters:
		ofp.hazard_meters[k_v] = ofp.hazard_capacity()

	# --- suit oxygen on real Planet setups (vacuum vs breathable) ------------------------------
	await _test_suit_oxygen(t, ofp, ch)

	# --- re-enter the ship with F, then take off with L ---------------------------------------
	var spawn_pt := SurfaceWalk.find_spawn(planet, ship, ch.radius)
	t.ok(spawn_pt.is_finite(), "found a side spawn tile next to the landed ship")
	_place_char(player, spawn_pt)
	ch.vel = Vector2.ZERO
	await t.step(2)
	t.ok(SurfaceWalk.within_board_reach(ship, ch.world_pos(), OnFootPlayer.BOARD_REACH), "Character is within boarding reach of the ship")
	t.ok(player.prompt_text().find("Board ship") >= 0, "prompt offers boarding near the ship ('%s')" % player.prompt_text())
	await t.tap("interact", 2)
	await t.step(2)
	t.eq(player.state, Player.State.LANDED, "F near the ship re-enters it (seated landed state)")
	t.eq(player.seated, true, "re-entering seats the player")
	t.ok(ch.vessel == ship, "Character is back inside the ship")
	t.ok(ofp.is_surface_outside() == false, "surface mode ends after re-entering")
	await t.tap("land", 2)
	await t.step(95)
	t.eq(player.state, Player.State.PILOT, "L takes off from the landed ship back to PILOT")
	t.ok(player.vessel != null and not player.vessel.freeze, "ship is unfrozen in orbit after the guided take-off")

	# --- remote take-off with L while outside --------------------------------------------------
	var landed2 := await _land_on(t, player, sys, entry)
	t.ok(landed2, "ships lands again for the remote take-off check")
	if landed2:
		player.enter_on_foot()
		await t.step(3)
		t.ok(player.onfoot.is_surface_outside(), "outside on the surface again")
		await t.tap("land", 2)
		await t.step(95)
		t.eq(player.state, Player.State.PILOT, "L while outside remote-seats and lifts off to PILOT")
		t.ok(player.vessel != null and not player.vessel.freeze, "ship is flying in orbit after remote take-off")

	# --- death on the surface -> respawn in a new pod ------------------------------------------
	var landed3 := await _land_on(t, player, sys, entry)
	t.ok(landed3, "ships lands a third time for the surface death check")
	if landed3:
		player.enter_on_foot()
		await t.step(3)
		var old_ship_id: int = player.vessel.get_instance_id() if player.vessel != null else 0
		var dead_ch: Character = player.character
		t.ok(dead_ch != null and dead_ch.vessel == null, "Character is outside before dying")
		if dead_ch != null:
			dead_ch.take_damage(999.0, "fall")
			await t.step(2)
		t.eq(player.state, Player.State.DEAD, "surface death puts the player in DEAD")
		t.eq(t.tree.paused, true, "death screen pauses the world")
		t.ok(player.death_screen != null and is_instance_valid(player.death_screen), "death screen is shown for a surface death")
		player.respawn()
		await t.step(4)
		t.eq(player.state, Player.State.PILOT, "respawn after a surface death returns to PILOT")
		t.eq(t.tree.paused, false, "world unpauses after respawn")
		t.ok(player.vessel != null and is_instance_valid(player.vessel), "respawn gives a fresh vessel")
		if player.vessel != null:
			t.ne(player.vessel.get_instance_id(), old_ship_id, "respawned vessel is a new pod/hull")
		t.ok(player.character == null or not is_instance_valid(player.character), "old surface Character is gone after respawn")
		t.ok(not player.is_landed(), "player is no longer landed after respawn")
		t.ok(not Game.has_meta("planet"), "planet meta is cleared after surface death/respawn")

	# --- Builder economy adapter wiring (normal + creative) ------------------------------------
	await _test_builder_economy(t, player, inv)

	# --- Inventory screen: 0 entries, 400 entries, tabs, timing --------------------------------
	await _test_inventory_screen(t, player, inv)

	await _cleanup(t)

func _on_toast(d: Dictionary) -> void:
	var text := str(d.get("text", ""))
	if text != "":
		_toasts.append(text)
		while _toasts.size() > 80:
			_toasts.remove_at(0)

func _on_closed() -> void:
	_closed_count += 1

func _pick_planet(sys: StarSystem) -> Dictionary:
	for entry: Dictionary in sys.body_entries:
		if str(entry.get("kind", "")) == "planet" and str(entry.get("biome", "")) == "verdant":
			return entry
	for entry2: Dictionary in sys.body_entries:
		if str(entry2.get("kind", "")) == "planet":
			return entry2
	return {}

func _land_on(t: TestCtx, player: Player, sys: StarSystem, entry: Dictionary) -> bool:
	var planet := entry["node"] as Planet
	if planet == null or player.vessel == null:
		return false
	var v: Vessel = player.vessel
	var pcenter: Vector2 = planet.center
	var pradius := float(planet.radius)
	var footprint := float(player._landing_footprint(v))
	var com_v: Variant = v.stats.get("com", Vector2.ZERO)
	var com: Vector2 = com_v if com_v is Vector2 else Vector2.ZERO
	var rot := 0.0
	var com_off := com.rotated(rot)
	var ok_pos := Vector2.INF
	for ring_i in 9:
		var frac := 0.82 - 0.08 * float(ring_i)
		for a_i in 24:
			var ang := TAU * float(a_i) / 24.0
			var cand := pcenter + Vector2(cos(ang), sin(ang)) * pradius * frac
			var chk_v: Variant = planet.call("landing_check", cand, footprint)
			if chk_v is Dictionary and bool((chk_v as Dictionary).get("ok", false)):
				ok_pos = cand + com_off
				break
		if ok_pos.is_finite():
			break
	if not ok_pos.is_finite():
		return false
	player.place_ship(ok_pos, rot)
	await t.step(2)
	var ok := player.request_land()
	await t.step(2)
	return ok

# --- walking ------------------------------------------------------------------------------------

func _test_surface_walk(t: TestCtx, player: Player, ofp: OnFootPlayer, ch: Character, planet: Planet, ship: Vessel) -> void:
	print("   -- surface walking --")
	var start := ch.world_pos()
	t.ok(planet.is_walkable_at(start), "start position is walkable")
	# Try WASD-equivalent world directions until one has open ground ahead.
	var options: Array = [
		["move_right", Vector2(1.0, 0.0)], ["move_left", Vector2(-1.0, 0.0)],
		["move_down", Vector2(0.0, 1.0)], ["move_up", Vector2(0.0, -1.0)],
	]
	var chosen: Array = []
	for opt_v: Variant in options:
		var opt: Array = opt_v
		var dir: Vector2 = opt[1]
		var ahead := start + dir * 24.0
		if planet.is_walkable_at(ahead) and not SurfaceWalk.overlaps_ship(ship, ahead, ch.radius + 2.0) and planet.contains_world(ahead):
			chosen = opt
			break
	t.ok(not chosen.is_empty(), "found an open world direction around the spawn point")
	if chosen.is_empty():
		return
	var action := str(chosen[0])
	var dir2: Vector2 = chosen[1]
	Input.action_press(action)
	await t.step(18)
	Input.action_release(action)
	await t.step(2)
	var moved := ch.world_pos() - start
	t.ok(moved.length() > 2.0, "holding %s moves the Character on terrain (%.2f px)" % [action, moved.length()])
	t.gt(moved.dot(dir2), 0.5, "movement follows the world direction for %s" % action)
	t.ok(planet.is_walkable_at(ch.world_pos()) or planet.is_liquid_at(ch.world_pos()), "Character stays on walkable/liquid ground after moving")
	# Sprint moves further per tick than walk (sanity on the same open direction, if clear).
	var p1 := ch.world_pos()
	Input.action_press(action)
	await t.step(10)
	Input.action_release(action)
	await t.step(1)
	t.ok(ch.world_pos().distance_to(p1) > 1.0, "Character keeps walking on subsequent input")

# --- tiles / mining -----------------------------------------------------------------------------

func _set_tiles(planet: Planet, tiles: Array) -> void:
	# tiles: Array of Vector3i(tx, ty, tile_id)
	for tv: Variant in tiles:
		var tt: Vector3i = tv
		planet._ensure_tile_loaded(tt.x, tt.y)
		planet.world.set_tile(tt.x, tt.y, tt.z)
		planet.store.record_edit(tt.x, tt.y, tt.z)
	planet.store.consume_dirty()

func _flatten_patch(planet: Planet, center: Vector2i, half_w: int, half_h: int) -> void:
	var ground_id := int(planet.gen.dirt_id)
	if planet.gen.ground_ids.size() > 0:
		ground_id = int(planet.gen.ground_ids[0])
	var batch: Array = []
	for ty in range(center.y - half_h, center.y + half_h + 1):
		for tx in range(center.x - half_w, center.x + half_w + 1):
			batch.append(Vector3i(tx, ty, ground_id))
	_set_tiles(planet, batch)

func _find_patch_tile(planet: Planet, ship: Vessel, from: Vector2) -> Vector2i:
	var tc := planet.world_to_tile(from)
	for ring in range(6, 26):
		for dy in range(-ring, ring + 1):
			for dx in range(-ring, ring + 1):
				if maxi(absi(dx), absi(dy)) != ring:
					continue
				var tx := tc.x + dx
				var ty := tc.y + dy
				var wp := planet.tile_to_world(tx, ty)
				if wp.distance_to(planet.center) > planet.radius - 160.0:
					continue
				if SurfaceWalk.dist_to_ship(ship, wp) < 70.0:
					continue
				return Vector2i(tx, ty)
	return tc

func _place_char(player: Player, pos: Vector2) -> void:
	var ch := player.character
	if ch == null or not is_instance_valid(ch):
		return
	ch.interior_pos = pos
	player._place_character_world(pos)
	ch.vel = Vector2.ZERO

func _test_mining(t: TestCtx, player: Player, ofp: OnFootPlayer, ch: Character, planet: Planet, ship: Vessel, inv: Inventory) -> Vector2i:
	print("   -- surface mining --")
	var patch_tc := _find_patch_tile(planet, ship, ch.world_pos())
	_flatten_patch(planet, patch_tc, 4, 2)
	var center_w := planet.tile_to_world(patch_tc.x, patch_tc.y)
	_place_char(player, center_w)
	await t.step(2)
	t.ok(planet.is_walkable_at(ch.world_pos()), "controlled surface patch is walkable")
	var tiles := [
		["ore_ferrite", Vector2i(1, 0), true],
		["rock", Vector2i(-1, 0), true],
		["crystal_wall", Vector2i(0, 1), false],
		["sand_wall", Vector2i(0, 2), false],
	]
	for item_v: Variant in tiles:
		var item: Array = item_v
		var key := str(item[0])
		var off: Vector2i = item[1]
		var check_drop := bool(item[2])
		var tx := patch_tc.x + off.x
		var ty := patch_tc.y + off.y
		var tile_world := planet.tile_to_world(tx, ty)
		var tid := DB.tile_id(key)
		_set_tiles(planet, [Vector3i(tx, ty, tid)])
		await t.step(1)
		if key == "crystal_wall":
			inv.set_gear_level("mining_laser", 2)
		ofp.set_aim_override_world(tile_world)
		await t.step(1)
		t.eq(planet.tile_at(tile_world), tid, "%s tile is placed in reach" % key)
		var before: Dictionary = {}
		for rid: String in (DB.tile(tid).get("drop", {}) as Dictionary):
			before[rid] = inv.count(rid)
		Input.action_press("aim")
		var broke := false
		var saw_active := false
		var frames_used := 0
		for i in 130:
			await t.step(1)
			frames_used += 1
			if bool(ofp.mining_state().get("active", false)):
				saw_active = true
			if planet.tile_at(tile_world) != tid:
				broke = true
				break
		Input.action_release("aim")
		await t.step(1)
		t.ok(saw_active, "holding RMB activates the mining beam on %s" % key)
		t.ok(broke, "mining beam breaks the %s tile" % key)
		t.ne(planet.tile_at(tile_world), tid, "%s tile changed after mining" % key)
		if key == "crystal_wall":
			t.lt(float(frames_used), 36.0, "mining_laser level 2 speeds up breaking hard crystal (%d frames, base would need ~42)" % frames_used)
			inv.set_gear_level("mining_laser", 0)
		ofp.clear_aim_override()
		if check_drop:
			var gained := 0
			for rid2: String in before:
				gained += inv.count(rid2) - int(before[rid2])
			t.gt(float(gained), 0.0, "%s drops resources into the Inventory bank (gained %d)" % [key, gained])
			var has_toast := false
			for tst: String in _toasts:
				if tst.begins_with("+") and (tst.find("Ore") >= 0 or tst.find("Ferrite") >= 0 or tst.find("Silicate") >= 0):
					has_toast = true
					break
			t.ok(has_toast, "mining a pickup toast is shown")
		# Clear the controlled tile back to ground so the patch stays walkable.
		_flatten_patch(planet, patch_tc, 4, 2)
		_place_char(player, center_w)
		await t.step(1)
	ofp.set_aim_override_world(center_w + Vector2(1.0, 0.0))
	ofp.clear_aim_override()
	return patch_tc

# --- harvest ------------------------------------------------------------------------------------

func _test_harvest(t: TestCtx, player: Player, ofp: OnFootPlayer, ch: Character, planet: Planet, ship: Vessel, inv: Inventory) -> void:
	print("   -- surface harvest --")
	if planet.flora == null or planet.flora.plant_count() == 0:
		await t.step(20)
	var plants: Array = planet.flora.get_plants() if planet.flora != null else []
	t.ok(not plants.is_empty(), "flora is streaming around the surface camera (%d plants)" % plants.size())
	if plants.is_empty():
		return
	var chosen: Dictionary = {}
	var best_d := INF
	var cur := ch.world_pos()
	for p_v: Variant in plants:
		var p: Dictionary = p_v
		if bool(p.get("harvested", false)):
			continue
		var hv: Dictionary = p.get("harvest", {})
		var chance := float(hv.get("chance", 1.0))
		if TerrainGen.hash01(int(p.get("id", 0)), 91, 7) > chance:
			continue
		var pp: Vector2 = p["pos"]
		if SurfaceWalk.dist_to_ship(ship, pp) <= OnFootPlayer.BOARD_REACH + 4.0:
			continue
		var d := pp.distance_squared_to(cur)
		if d < best_d:
			best_d = d
			chosen = p
	t.ok(not chosen.is_empty(), "found a harvestable ripe plant")
	if chosen.is_empty():
		return
	var ppos: Vector2 = chosen["pos"]
	var hv2: Dictionary = chosen.get("harvest", {})
	var res_id := str(hv2.get("resource", ""))
	var base_amount := int(hv2.get("amount", 1))
	inv.set_gear_level("harvest_gauntlet", 1)
	var before := inv.count(res_id)
	_place_char(player, ppos)
	ch.vel = Vector2.ZERO
	await t.step(3)
	t.ok(player.prompt_text().find("Harvest") >= 0, "prompt offers harvest near a plant ('%s')" % player.prompt_text())
	await t.tap("interact", 2)
	await t.step(2)
	t.eq(bool(chosen.get("harvested", false)), true, "F harvests the nearby plant")
	var gained := inv.count(res_id) - before
	t.eq(gained, base_amount + 1, "harvest yields base amount + harvest_gauntlet +1 bonus")
	t.ok(_has_toast_containing(str(DB.res(res_id).get("name", res_id))), "harvest shows a pickup toast")

func _has_toast_containing(needle: String) -> bool:
	for tst: String in _toasts:
		if tst.find(needle) >= 0:
			return true
	return false

# --- creatures / loot ---------------------------------------------------------------------------

func _test_creature_loot(t: TestCtx, player: Player, ofp: OnFootPlayer, ch: Character, planet: Planet, inv: Inventory, patch_tc: Vector2i) -> void:
	print("   -- creature loot --")
	var center_w := planet.tile_to_world(patch_tc.x, patch_tc.y)
	var crate_pos := planet.tile_to_world(patch_tc.x, patch_tc.y + 1)
	_place_char(player, center_w)
	ch.vel = Vector2.ZERO
	await t.step(1)
	var ctable_v: Variant = DB.table("creatures")
	var grazer_def: Dictionary = {}
	if ctable_v is Dictionary:
		var gv: Variant = (ctable_v as Dictionary).get("grazer", {})
		if gv is Dictionary:
			grazer_def = gv as Dictionary
	t.ok(not grazer_def.is_empty(), "grazer creature definition exists")
	if grazer_def.is_empty():
		return
	var c := Creature.new()
	c.name = "SurfaceTestGrazer"
	c.setup(planet, grazer_def, "grazer", "Test Grazer", crate_pos, crate_pos, 424242, 1)
	planet.add_child(c)
	planet.creatures.append(c)
	await t.step(1)
	var biomass_before := inv.count("biomass")
	var drops_before := ofp.surface_drop_count()
	c.take_damage(999.0, "kinetic", ch)
	await t.step(1)
	t.ok(ofp.surface_drop_count() > drops_before, "killing a creature drops loot on the surface")
	t.eq(ofp.surface_drop_count() > drops_before, true, "loot marker/drop is registered")
	if ofp.surface_drop_count() > drops_before:
		var drops := ofp.surface_drops()
		var d := drops[drops.size() - 1]
		var dpos: Vector2 = d.get("pos", crate_pos)
		# Move onto the drop: auto-collect within 14 px.
		_place_char(player, dpos)
		await t.step(3)
		var gained := inv.count("biomass") - biomass_before
		t.gt(float(gained), 0.0, "loot is collected into the Inventory bank (biomass +%d)" % gained)
		t.ok(ofp.surface_drop_count() < drops_before + 1, "collected drop is removed from the surface")
		t.ok(_has_toast_containing("Biomass") or _has_toast_containing("Chitin") or _has_toast_containing("Venom"), "loot shows a pickup toast")

# --- collision: ship, rock wall, disc edge ------------------------------------------------------

func _test_collision(t: TestCtx, player: Player, ofp: OnFootPlayer, ch: Character, planet: Planet, ship: Vessel, patch_tc: Vector2i) -> void:
	print("   -- collision (ship / rock wall / disc edge) --")
	# Rock wall: build a rock column 3 tiles to the right of the patch centre.
	var wall_tx := patch_tc.x + 3
	var rock_id := DB.tile_id("rock")
	var batch: Array = []
	for dy in range(-2, 3):
		batch.append(Vector3i(wall_tx, patch_tc.y + dy, rock_id))
	_set_tiles(planet, batch)
	var center_w := planet.tile_to_world(patch_tc.x, patch_tc.y)
	_place_char(player, center_w)
	ch.vel = Vector2.ZERO
	await t.step(2)
	var wall_world := planet.tile_to_world(wall_tx, patch_tc.y)
	t.ok(planet.is_solid_at(wall_world), "rock wall tile is solid")
	Input.action_press("move_right")
	await t.step(80)
	Input.action_release("move_right")
	await t.step(2)
	var wall_left_x := wall_world.x - 8.0
	t.ok(ch.world_pos().x > center_w.x + 4.0, "Character walks toward the rock wall before stopping")
	t.ok(ch.world_pos().x <= wall_left_x - ch.radius + 0.35, "rock wall blocks the Character (x %.2f, limit %.2f)" % [ch.world_pos().x, wall_left_x - ch.radius])
	t.ok(not planet.is_solid_at(ch.world_pos()), "Character never ends up inside solid rock")
	# Ship footprint: walk straight at the landed ship from the side spawn and stay outside it.
	var side := SurfaceWalk.find_spawn(planet, ship, ch.radius)
	_place_char(player, side)
	ch.vel = Vector2.ZERO
	await t.step(2)
	var ship_com_v: Variant = ship.stats.get("com", Vector2.ZERO)
	var ship_com: Vector2 = ship_com_v if ship_com_v is Vector2 else Vector2.ZERO
	var ship_center := ship.global_transform * ship_com
	var to_ship := ship_center - ch.world_pos()
	var act := "move_right"
	if absf(to_ship.y) > absf(to_ship.x):
		act = "move_down" if to_ship.y > 0.0 else "move_up"
	else:
		act = "move_right" if to_ship.x > 0.0 else "move_left"
	var before_d := SurfaceWalk.dist_to_ship(ship, ch.world_pos())
	Input.action_press(act)
	await t.step(70)
	Input.action_release(act)
	await t.step(2)
	var after_d := SurfaceWalk.dist_to_ship(ship, ch.world_pos())
	t.ok(after_d >= ch.radius - 0.25, "ship footprint blocks the Character (dist %.2f, radius %.2f)" % [after_d, ch.radius])
	t.ok(before_d >= 0.0 and after_d >= 0.0, "Character stayed outside the ship hull")
	t.ok(planet.is_walkable_at(ch.world_pos()) or planet.is_liquid_at(ch.world_pos()), "Character remains on terrain after hitting the ship")
	# Disc edge: repeated movement steps outward stay inside the planet disc.
	var edge_from := planet.center + Vector2(planet.radius - 40.0, 0.0)
	var p := edge_from
	for i in 20:
		p = SurfaceWalk.move(planet, ship, p, Vector2.RIGHT, 300.0, 0.25, ch.radius)
	var off := p - planet.center
	t.ok(off.length() <= planet.radius - SurfaceWalk.EDGE_MARGIN + 0.5, "movement is clamped inside the planet disc edge (r %.1f <= %.1f)" % [off.length(), planet.radius - SurfaceWalk.EDGE_MARGIN])
	t.ok(planet.contains_world(p), "clamped position is inside planet.contains_world")
	# Restore character to the side spawn for following tests.
	_place_char(player, side)
	ch.vel = Vector2.ZERO
	await t.step(2)

# --- consumable use from Inventory screen ------------------------------------------------------

func _test_surface_consumable(t: TestCtx, player: Player, ch: Character, inv: Inventory) -> void:
	print("   -- consumable use from screen --")
	inv.add("medkit", 2)
	ch.hp = 40.0
	var ui := Game.ui as ScreenManager
	var scr := ui.open("inventory", {"inventory": inv}) as InventoryScreen
	await t.step(1)
	player._pre_menu_state = Player.State.ON_FOOT
	t.eq(scr != null, true, "inventory screen opens while on foot")
	if scr == null:
		return
	var used := scr.use_item("medkit")
	await t.step(1)
	t.eq(used, true, "Use button consumes a medkit on foot")
	t.eq(inv.count("medkit"), 1, "medkit is removed from the bank")
	t.approx(ch.hp, 90.0, 0.01, "medkit heals the on-foot Character (+50 HP)")
	t.eq(t.tree.paused, true, "inventory pauses the world while open")
	scr.close()
	await t.step(2)
	t.ok(not ui.is_open("inventory"), "closing the inventory screen closes it")
	t.eq(t.tree.paused, false, "closing inventory unpauses the world")
	# The I action also opens/closes the inventory while ON_FOOT.
	t.eq(player.state, Player.State.ON_FOOT, "player is still ON_FOOT after closing the screen")
	await t.tap("inventory", 2)
	await t.step(2)
	t.ok(ui.is_open("inventory"), "I opens the inventory screen on foot")
	t.eq(t.tree.paused, true, "inventory pauses the world on foot")
	var live := ui.top() as InventoryScreen
	if live != null:
		live._unhandled_input(_key(KEY_ESCAPE))
		await t.step(2)
	t.ok(not ui.is_open("inventory"), "Esc closes the on-foot inventory screen")
	t.eq(player.state, Player.State.ON_FOOT, "closing inventory returns to ON_FOOT")
	t.eq(t.tree.paused, false, "world unpauses after closing on-foot inventory")

# --- suit oxygen on real Planet setups ---------------------------------------------------------

func _test_suit_oxygen(t: TestCtx, ofp: OnFootPlayer, ch: Character) -> void:
	print("   -- suit oxygen (vacuum / breathable) --")
	var pos := ch.world_pos()
	# Vacuum / barren setup.
	var vac := Planet.new()
	vac.name = "SuitVacTest"
	vac.setup(111, "barren", 9000.0, pos, {"name": "Suit Vacuum Test"})
	ofp.oxygen = 80.0
	for i in 5:
		ofp._tick_surface_suit(1.0, vac)
	t.approx(ofp.oxygen, 60.0, 0.05, "oxygen drains at 4%/s in a vacuum biome")
	t.ok(ofp.surface_env_label.find("VACUUM") >= 0 and ofp.surface_env_label.find("DRAINING") >= 0, "vacuum shows the O2 draining label ('%s')" % ofp.surface_env_label)
	t.eq(ofp.surface_breathable, false, "vacuum biome is not breathable")
	# Breathable setup.
	var breath := Planet.new()
	breath.name = "SuitBreathTest"
	breath.setup(222, "verdant", 9000.0, pos, {"name": "Suit Breathable Test"})
	ofp.oxygen = 40.0
	for i in 2:
		ofp._tick_surface_suit(1.0, breath)
	t.approx(ofp.oxygen, 64.0, 0.05, "oxygen refills at 12%/s in a breathable biome")
	t.ok(ofp.surface_env_label.find("BREATHABLE") >= 0, "breathable biome shows the breathable label ('%s')" % ofp.surface_env_label)
	t.eq(ofp.surface_breathable, true, "verdant biome is breathable")
	vac.free()
	breath.free()
	ofp.oxygen = ofp.o2_capacity()
	for k_v: Variant in ofp.hazard_meters:
		ofp.hazard_meters[k_v] = ofp.hazard_capacity()

# --- builder economy wiring --------------------------------------------------------------------

func _test_builder_economy(t: TestCtx, player: Player, inv: Inventory) -> void:
	print("   -- builder economy adapter --")
	var ui := Game.ui as ScreenManager
	var prev_mode := Game.mode
	Game.mode = C.GAME_NORMAL
	inv.unlocked["warp_drive"] = false
	var scr := player.open_builder() as BuilderScreen
	await t.step(2)
	t.ok(scr != null, "Player.open_builder opens the builder in normal mode")
	if scr != null:
		var eco_v: Variant = scr.get("_economy")
		t.ok(eco_v is EconomyAdapter, "normal-mode builder gets an EconomyAdapter")
		if eco_v is EconomyAdapter:
			var eco := eco_v as EconomyAdapter
			t.eq(eco.inventory, inv, "EconomyAdapter uses the shared Inventory")
			t.eq(eco.available("hull"), true, "tier-1 hull blueprint is available in the builder economy")
			t.eq(eco.available("warp_drive"), false, "locked tier-2 blueprint is blocked in the builder economy")
			t.ok(eco.unavailable_reason("warp_drive").find("Blueprint locked") >= 0, "builder shows the blueprint-locked reason")
		if scr.palette != null:
			t.eq(scr.palette.is_locked("warp_drive"), true, "builder palette marks the locked blueprint")
			t.eq(scr.palette.is_locked("hull"), false, "builder palette leaves tier-1 parts unlocked")
		ui.close(scr)
		await t.step(2)
		t.eq(t.tree.paused, false, "closing the builder unpauses the world")
	# Creative mode: builder opens free (no economy adapter) and all parts are available.
	Game.mode = C.GAME_CREATIVE
	var cscr := player.open_builder() as BuilderScreen
	await t.step(2)
	t.ok(cscr != null, "Player.open_builder opens in creative mode")
	if cscr != null:
		t.eq(cscr.get("_economy"), null, "creative builder gets no economy adapter (free build)")
		if cscr.palette != null:
			t.eq(cscr.palette.is_locked("warp_drive"), false, "creative palette makes locked blueprints available")
		ui.close(cscr)
		await t.step(2)
	Game.mode = prev_mode
	t.eq(t.tree.paused, false, "world is unpaused after closing the creative builder")

# --- Inventory screen --------------------------------------------------------------------------

func _test_inventory_screen(t: TestCtx, player: Player, inv: Inventory) -> void:
	print("   -- inventory screen --")
	var ui := Game.ui as ScreenManager
	# Empty inventory.
	var empty := Inventory.new(false)
	var t0 := Time.get_ticks_msec()
	var s0 := ui.open("inventory", {"inventory": empty}) as InventoryScreen
	var open_empty_ms := Time.get_ticks_msec() - t0
	await t.step(1)
	t.ok(s0 != null, "inventory screen opens with an empty inventory")
	if s0 == null:
		return
	t.eq(s0.row_count(), 0, "empty bank shows 0 resource rows")
	t.ok(open_empty_ms < 200, "empty inventory opens under 200 ms (%d ms)" % open_empty_ms)
	t.eq(s0.tab, "resources", "opens on Resources tab")
	for tab_name: String in ["craft", "upgrades", "blueprints", "resources"]:
		s0.open_tab(tab_name)
		await t.step(1)
		if tab_name == "resources":
			t.eq(s0.row_count(), 0, "empty resources tab has 0 rows")
		else:
			t.gt(float(s0.row_count()), 0.0, "%s tab lists entries (%d)" % [tab_name, s0.row_count()])
	t.eq(t.tree.paused, true, "inventory screen pauses the world")
	s0.close()
	await t.step(2)
	t.ok(not ui.is_open("inventory"), "empty inventory closes through its closed signal")
	t.eq(t.tree.paused, false, "world unpauses after closing empty inventory")
	# 400 bank entries (all real resources + filler unknown keys) -> opens fast, lists the 34 stacks.
	var big := Inventory.new(false)
	for rid_v: Variant in DB.resources:
		big.bank[str(rid_v)] = 3
	for i in 366:
		big.bank["filler_res_%03d" % i] = 1
	t0 = Time.get_ticks_msec()
	var s1 := ui.open("inventory", {"inventory": big}) as InventoryScreen
	var open_big_ms := Time.get_ticks_msec() - t0
	await t.step(1)
	t.ok(s1 != null, "inventory screen opens with 400 bank entries")
	if s1 == null:
		return
	t.ok(open_big_ms < 200, "400-entry inventory opens under 200 ms (%d ms)" % open_big_ms)
	t.eq(s1.row_count(), DB.resources.size(), "only known resource ids are listed (%d stacks)" % s1.row_count())
	s1.set_query("ferrite")
	var filtered := s1.row_count()
	t.ok(filtered > 0 and filtered < DB.resources.size(), "search filters resource stacks (%d matches)" % filtered)
	s1.set_query("")
	s1.open_tab("craft")
	await t.step(1)
	t.ok(s1.row_count() >= 20, "craft tab lists recipes with the test inventory")
	s1.open_tab("upgrades")
	await t.step(1)
	t.ok(s1.row_count() >= 8, "upgrades tab lists 8+ gear upgrades")
	s1.open_tab("blueprints")
	await t.step(1)
	t.ok(s1.row_count() >= DB.parts.size(), "blueprints tab lists every part")
	s1.close()
	await t.step(2)
	t.ok(not ui.is_open("inventory"), "400-entry inventory closes")
	# Transfer ship cargo through the screen (player's live vessel).
	if player.vessel != null and is_instance_valid(player.vessel):
		var pv: Vessel = player.vessel
		pv.cargo.clear()
		pv.cargo["ferrite_ore"] = 4
		var before := inv.count("ferrite_ore")
		var s2 := ui.open("inventory", {"inventory": inv}) as InventoryScreen
		await t.step(1)
		if s2 != null:
			var moved := s2.transfer_cargo()
			t.eq(int(moved.get("ferrite_ore", 0)), 4, "Transfer ship cargo moves everything into the bank")
			t.eq(inv.count("ferrite_ore"), before + 4, "transferred cargo is added to the shared Inventory")
			t.eq(pv.cargo_used(), 0, "ship cargo is empty after transfer")
			s2.close()
			await t.step(2)
	# Player I action opens/closes the screen in PILOT; Esc closes through the closed signal.
	t.eq(player.state, Player.State.PILOT, "player is in PILOT for the I/Esc screen test")
	_closed_count = 0
	await t.tap("inventory", 2)
	await t.step(3)
	t.ok(ui.is_open("inventory"), "I opens the inventory screen in PILOT")
	t.eq(t.tree.paused, true, "world pauses while inventory is open from PILOT")
	var live_screen := ui.top() as InventoryScreen
	t.ok(live_screen != null, "top screen is an InventoryScreen")
	if live_screen != null:
		live_screen.closed.connect(_on_closed)
		live_screen._unhandled_input(_key(KEY_ESCAPE))
		await t.step(2)
		t.ok(not ui.is_open("inventory"), "Esc closes the inventory screen")
		t.eq(_closed_count, 1, "inventory closed signal fired once")
		t.eq(t.tree.paused, false, "world unpauses after Esc close")
	# Reopen and close with I (the screen handles the key event while the world is paused).
	await t.tap("inventory", 2)
	await t.step(3)
	t.ok(ui.is_open("inventory"), "inventory reopens with I")
	var live2 := ui.top() as InventoryScreen
	if live2 != null:
		live2._unhandled_input(_key(KEY_I))
		await t.step(2)
		t.ok(not ui.is_open("inventory"), "I toggles the inventory screen closed when open")
		t.eq(t.tree.paused, false, "world unpauses after closing with I")

func _key(code: int) -> InputEventKey:
	var ev := InputEventKey.new()
	ev.keycode = code
	ev.physical_keycode = code
	ev.pressed = true
	return ev

func _cleanup(t: TestCtx) -> void:
	t.release_all()
	if t.tree.paused:
		t.tree.paused = false
	if Game.ui != null and is_instance_valid(Game.ui) and Game.ui is ScreenManager:
		(Game.ui as ScreenManager).close_all()
	Ev.off("toast", _on_toast)
	if _main != null and is_instance_valid(_main):
		_main.queue_free()
	_main = null
	await t.step(4)
