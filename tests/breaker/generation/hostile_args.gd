extends RefCounted
## Breaker (generation): hostile seeds / arguments for Galaxy, system_details and main boot.
##
## Default run (no extra args) exercises extreme seeds, out-of-range ids, invalid names and boots
## the real main in galaxy mode with the default settings.
## Extra args are forwarded to main's parser and verified against what the booted main selected:
##   tools\godot.cmd --headless --path . --fixed-fps 60 --quit-after 200000 res://tests/run.tscn -- --suite=breaker/generation/hostile_args --seed=<x> --system=<y>

const MAIN_SCENE := "res://src/main.tscn"
const EXTREME_SEEDS: Array[int] = [
	0, 1, -1, 2, 2147483647, -2147483648, 4294967296, 9223372036854775807,
	-9223372036854775807, -9223372036854775807 - 1,
]

var _main: Node = null
var _tree_ref: SceneTree = null

func run(t: TestCtx) -> void:
	await t.step(1)
	_tree_ref = t.tree
	var biomes: Dictionary = DB.table("biomes")
	var first_biome := str((biomes.keys() as Array)[0]) if not biomes.is_empty() else "verdant"
	# --- extreme seeds: Galaxy.generate + details + planet creation ---------------------------
	for sd: int in EXTREME_SEEDS:
		var g1 := Galaxy.generate(sd)
		if g1.systems.size() != Galaxy.SYSTEM_COUNT or g1.seed_value != sd:
			t.ok(false, "seed %d: Galaxy.generate produced count %d seed_value %d" % [sd, g1.systems.size(), g1.seed_value])
		else:
			t.ok(true, "extreme seed %d generates 500 systems" % sd)
		var g2 := Galaxy.generate(sd)
		t.eq(_digest(g1), _digest(g2), "seed %d deterministic digest" % sd)
		var h0 := g1.system_details(0)
		var hlast := g1.system_details(499)
		t.ok(not h0.is_empty() and not hlast.is_empty(), "seed %d details first/last non-empty" % sd)
		t.eq(int(hlast.get("id", -1)), 499, "seed %d last details id 499" % sd)
		# Planet creation with the extreme planet seeds (orb painter, terrain, weather, flora).
		var pdet: Dictionary = (h0.get("planets", []) as Array)[0] if not (h0.get("planets", []) as Array).is_empty() else {}
		var pseed := int(pdet.get("seed_value", sd)) if not pdet.is_empty() else sd
		var bid := str(pdet.get("biome", first_biome)) if not pdet.is_empty() else first_biome
		var planet := Planet.new()
		planet.setup(pseed, bid, 9000.0, Vector2.ZERO)
		t.ok(planet.gen != null and planet.gen.tile_id(floori(9000.0 / 16.0), floori(9000.0 / 16.0)) > 0, "seed %d planet setup builds terrain (%s)" % [sd, bid])
		var tg := TerrainGen.new(pseed, biomes.get(bid, {}) if biomes.has(bid) else {}, 9000.0)
		t.ok(tg.tile_id(floori(9000.0 / 16.0), floori(9000.0 / 16.0)) > 0 or tg.tile_id(0, 0) >= 0, "seed %d TerrainGen direct works" % sd)
		planet.free()

	# Explicit Planet seeds: -1, huge, min int.
	var g := Galaxy.generate(Galaxy.DEFAULT_SEED)
	for ps: int in [0, -1, 9223372036854775807, -9223372036854775807 - 1]:
		var p2 := Planet.new()
		p2.setup(ps, "verdant", 9000.0, Vector2(100.0, -200.0))
		t.ok(p2.gen != null and is_finite(p2.time_of_day) and p2.tile_at_tile(562, 562) > 0, "Planet.setup with seed %d works" % ps)
		p2.free()

	# --- out-of-range system ids and bad arguments --------------------------------------------
	t.eq(int(g.system(-1).get("id", -1)), 0, "system(-1) clamps to 0")
	t.eq(int(g.system(-99999).get("id", -1)), 0, "system(-99999) clamps to 0")
	t.eq(int(g.system(500).get("id", -1)), 499, "system(500) clamps to 499")
	t.eq(int(g.system(99999).get("id", -1)), 499, "system(99999) clamps to 499")
	var d0 := g.system_details(0)
	t.eq(g.system_details(-1), d0, "system_details(-1) equals system_details(0)")
	t.eq(g.system_details(-99999), d0, "system_details(-99999) equals system_details(0)")
	var dlast := g.system_details(499)
	t.eq(g.system_details(500), dlast, "system_details(500) equals system_details(499)")
	t.eq(g.system_details(99999), dlast, "system_details(99999) equals system_details(499)")
	t.eq(g.system_details(2147483647), dlast, "system_details(INT_MAX) equals system_details(499)")
	t.ok(not g.system_details(99999).is_empty(), "system_details(99999) non-empty")
	# invalid ids on queries
	t.ok(not is_finite(g.distance_ly(-1, 0)), "distance_ly(-1,0) is INF")
	t.ok(not is_finite(g.distance_ly(0, 500)), "distance_ly(0,500) is INF")
	t.ok(g.fuel_cost(-1, 0) >= 1 and g.fuel_cost(0, 500) >= 1, "fuel_cost defined for invalid ids (%d, %d)" % [g.fuel_cost(-1, 0), g.fuel_cost(0, 500)])
	t.eq(g.fuel_cost(0, 0), 1, "fuel_cost(a,a) is 1")
	t.eq(g.within_range(-1, 1).size(), 0, "within_range(-1,1) empty")
	t.eq(g.within_range(500, 1).size(), 0, "within_range(500,1) empty")
	t.eq(g.within_range(0, 0).size(), 0, "within_range(0,0) empty")
	t.eq(g.within_range(0, -1).size(), 0, "within_range(0,-1) empty")
	t.eq(g.within_range(0, -999).size(), 0, "within_range(0,-999) empty")
	t.eq(g.within_range(0, 999).size(), g.systems.size() - 1, "within_range(0,999) lists all other systems")
	t.eq(g.within_range(0, 1000000).size(), g.systems.size() - 1, "within_range(0,1000000) lists all other systems")
	t.eq(g.find_by_name(""), -1, "find_by_name('') is -1")
	t.eq(g.find_by_name("   "), -1, "find_by_name(whitespace) is -1")
	t.eq(g.find_by_name("zzzz-no-such-system"), -1, "find_by_name(unknown) is -1")
	var long_name := "x".repeat(10000)
	t.eq(g.find_by_name(long_name), -1, "find_by_name(10k chars) is -1")
	var nid := g.nearest_id(Vector2(NAN, NAN))
	t.ok(nid >= 0 and nid < g.systems.size(), "nearest_id(NaN) returns a valid id (%d)" % nid)
	var nid2 := g.nearest_id(Vector2(INF, -INF))
	t.ok(nid2 >= 0 and nid2 < g.systems.size(), "nearest_id(INF) returns a valid id (%d)" % nid2)
	g.mark_visited(-1)
	g.mark_visited(500)
	t.ok(not g.is_visited(-1) and not g.is_visited(500), "mark_visited ignores out-of-range ids")
	g.record_known_stations(0, {}, true)
	t.ok(true, "record_known_stations with empty details does not crash")
	var ei := g.economy_info("nope")
	t.ok(str(ei.get("id", "")) == "nope" and ei.has("price_modifiers"), "economy_info fallback for unknown id")
	t.eq(Galaxy.biome_display("nope"), "Nope", "biome_display fallback")
	t.eq(int(Galaxy.warp_range_ly(0)), 0, "warp_range_ly(0) == 0")
	t.eq(int(Galaxy.warp_range_ly(-3)), 0, "warp_range_ly(-3) == 0")
	t.approx(Galaxy.warp_range_ly(1), 28.0, 0.001, "warp_range_ly(1) == 28")
	t.approx(Galaxy.warp_range_ly(2), 56.0, 0.001, "warp_range_ly(2) == 56")

	# --- boot the real main in galaxy mode with whatever args this process was given ----------
	var raw_args := OS.get_cmdline_user_args()
	var arg_seed := ""
	var arg_system := ""
	var has_seed_arg := false
	var has_system_arg := false
	for a: String in raw_args:
		if a.begins_with("--seed="):
			has_seed_arg = true
			arg_seed = a.substr(7).strip_edges()
		elif a.begins_with("--system="):
			has_system_arg = true
			arg_system = a.substr(9).strip_edges()
	_main = (load(MAIN_SCENE) as PackedScene).instantiate()
	_main.set("forced_mode", "galaxy")
	t.tree.root.add_child(_main)
	await t.step(6)
	var main := _main
	var galaxy: Galaxy = main.get("galaxy") as Galaxy
	var sys := Game.world as StarSystem
	var player := Game.player as Player
	t.ok(galaxy != null, "main booted a galaxy (args: %s)" % str(raw_args))
	t.ok(sys != null and sys == Game.system, "Game.world is a StarSystem")
	t.ok(player != null and player.state == Player.State.PILOT, "player starts in PILOT")
	t.ok(player != null and player._vessel_valid(), "player has a valid starter vessel")
	if galaxy == null or sys == null or player == null:
		_cleanup()
		await t.step(2)
		return
	# Expected galaxy seed per main._parse_seed_arg.
	var base_seed := int(Game.galaxy_seed)
	var want_seed := 0
	if has_seed_arg and arg_seed.is_valid_int():
		want_seed = arg_seed.to_int()
	if want_seed == 0:
		want_seed = base_seed
	if want_seed == 0:
		want_seed = Galaxy.DEFAULT_SEED
	t.eq(galaxy.seed_value, want_seed, "booted galaxy seed matches --seed=%s (raw '%s')" % [str(want_seed), arg_seed])
	# Expected system per main._parse_system_arg.
	var want_sid := -1
	if has_system_arg and arg_system != "":
		if arg_system.is_valid_int():
			want_sid = arg_system.to_int()
		else:
			want_sid = galaxy.find_by_name(arg_system)
	if want_sid < 0:
		want_sid = Galaxy.HOME_ID
	want_sid = clampi(want_sid, 0, galaxy.systems.size() - 1)
	t.eq(sys.sid, want_sid, "booted system id matches --system=%s (raw '%s')" % [str(want_sid), arg_system])
	t.eq(player.system_id, want_sid, "player.system_id matches the booted system")
	if not has_seed_arg and not has_system_arg:
		t.eq(galaxy.seed_value, Galaxy.DEFAULT_SEED, "default boot uses DEFAULT_SEED")
		t.eq(sys.sid, Galaxy.HOME_ID, "default boot starts in home system 0")
	t.ok(sys.station_list.size() == (sys.details.get("stations", []) as Array).size(), "system built its stations")
	t.ok(sys.planet_nodes.size() > 0 or (sys.details.get("planets", []) as Array).is_empty(), "system built its bodies")
	var v := player.vessel
	t.ok(v != null and is_instance_valid(v) and v.global_position.is_finite() and v.linear_velocity.is_finite(), "starter vessel has finite transform/velocity")
	t.ok(Save.providers.has("galaxy"), "galaxy save provider registered")
	# main.new_game with extreme seeds also boots cleanly.
	main.call("new_game", -1, 99999)
	await t.step(3)
	t.ok(int(Game.galaxy_seed) == -1 and sys.sid == 499 and player.system_id == 499, "new_game(-1, 99999) clamps and boots (seed %d sid %d)" % [int(Game.galaxy_seed), sys.sid])
	t.ok(player._vessel_valid(), "vessel valid after new_game with extreme args")
	main.call("new_game", 9223372036854775807, -5)
	await t.step(3)
	t.ok(int(Game.galaxy_seed) == 9223372036854775807 and sys.sid == 0, "new_game(INT64_MAX, -5) clamps to home (seed %d sid %d)" % [int(Game.galaxy_seed), sys.sid])
	_cleanup()
	await t.step(3)

func _cleanup() -> void:
	t_release_all()
	Sfx.stop_all()
	OS.delay_msec(80)
	if Game.ui != null and is_instance_valid(Game.ui):
		(Game.ui as ScreenManager).close_all()
	if _tree_ref != null:
		_tree_ref.paused = false
	if _main != null and is_instance_valid(_main):
		_main.queue_free()
	_main = null

func t_release_all() -> void:
	for a: String in InputMap.get_actions():
		if not a.begins_with("ui_"):
			Input.action_release(a)

func _digest(g: Galaxy) -> String:
	var acc: int = 0x811C9DC5
	for s: Dictionary in g.systems:
		for key: String in ["name", "star_type", "economy", "faction", "twist", "planet_count", "seed"]:
			var txt := str(s.get(key, ""))
			for i in txt.length():
				acc = ((acc ^ txt.unicode_at(i)) * 16777619) & 0x7fffffff
		var p: Vector2 = s["pos"]
		acc = ((acc ^ int(round(p.x * 1000.0))) * 16777619) & 0x7fffffff
		acc = ((acc ^ int(round(p.y * 1000.0))) * 16777619) & 0x7fffffff
	return str(acc)
