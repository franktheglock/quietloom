extends RefCounted
## TileWorld: sparse storage, flags, DDA raycast, circle resolution, sight, dirty tracking, mining.

const WALL := 16     # wall_metal (solid)
const GLASS := 18    # wall_glass (solid + glass)
const ROCK := 44     # rock (hard 3)
const WATER := 60    # water (liquid, not mineable)
const GRASS := 32    # grass (floor, 1 hit)

func run(t: TestCtx) -> void:
	_test_storage(t)
	_test_raycast(t)
	_test_sight(t)
	_test_resolve(t)
	_test_dirty(t)
	_test_mining(t)
	_test_chunk_fill(t)

func _test_storage(t: TestCtx) -> void:
	var w := TileWorld.new(16, 32)
	t.eq(w.tile_size, 16, "tile_size 16")
	t.eq(w.chunk_tiles, 32, "chunk_tiles 32")
	t.eq(w.get_tile(0, 0), 0, "empty world returns 0")
	t.eq(w.get_tile(-999, 12345), 0, "far empty tile returns 0")
	var pts := [Vector2i(0, 0), Vector2i(-1, -1), Vector2i(-33, -1), Vector2i(31, 31), Vector2i(32, 0), Vector2i(0, 32), Vector2i(-1025, 4097), Vector2i(100000, -200000), Vector2i(-50000, -60000)]
	for i in pts.size():
		w.set_tile(pts[i].x, pts[i].y, 32 + (i % 8))
	for i in pts.size():
		t.eq(w.get_tile(pts[i].x, pts[i].y), 32 + (i % 8), "set/get tile at %s" % str(pts[i]))
	# chunk boundary neighbours do not bleed into each other
	w.set_tile(0, 0, WALL)
	w.set_tile(31, 0, GRASS)
	w.set_tile(32, 0, ROCK)
	w.set_tile(0, 31, WATER)
	t.eq(w.get_tile(31, 0), GRASS, "tile at chunk edge x=31")
	t.eq(w.get_tile(32, 0), ROCK, "tile at next chunk x=32")
	t.eq(w.get_tile(0, 31), WATER, "tile at chunk edge y=31")
	t.eq(w.get_tile(1, 32), 0, "tile past chunk edge y=32 is untouched")
	# negative coordinates map to the right chunk
	w.set_tile(-1, -1, ROCK)
	t.eq(w.get_tile(-1, -1), ROCK, "negative corner tile")
	t.eq(w.get_tile(-32, -32), 0, "tile adjacent to -1,-1 chunk untouched")
	t.eq(w.world_to_tile(Vector2(31.9, 15.9)), Vector2i(1, 0), "world_to_tile floors")
	t.eq(w.world_to_tile(Vector2(-0.1, -16.1)), Vector2i(-1, -2), "world_to_tile negative floors")
	t.eq(w.tile_center(0, 0), Vector2(8.0, 8.0), "tile_center (0,0)")
	t.eq(w.tile_center(-2, 3), Vector2(-24.0, 56.0), "tile_center (-2,3)")
	# flags
	t.ok(w.is_solid(0, 0), "wall tile is solid")
	t.ok(not w.is_solid(31, 0), "grass is not solid")
	t.ok(not w.is_solid(0, 31), "water is not solid")
	t.ok((w.tile_flags(0, 31) & C.T_LIQUID) != 0, "water has liquid flag")
	t.eq(w.tile_flags(5, 5), 0, "empty tile has no flags")
	t.gt(w.chunk_count(), 4, "chunks were created sparsely")
	# removal
	var cc := w.chunk_of(31, 0)
	t.ok(w.has_chunk(cc), "chunk exists")
	w.remove_chunk(cc)
	t.ok(not w.has_chunk(cc), "removed chunk is gone")
	t.eq(w.get_tile(31, 0), 0, "removed chunk reads as empty")
	t.eq(w.chunk_count(), 7, "chunk count after removal")

func _test_raycast(t: TestCtx) -> void:
	var w := TileWorld.new(16, 32)
	# vertical wall at tile x=10, y=-5..5
	for y in range(-5, 6):
		w.set_tile(10, y, WALL)
	# horizontal wall at tile y=10, x=-5..5
	for x in range(-5, 6):
		w.set_tile(x, 10, WALL)
	# single glass tile
	w.set_tile(5, -3, GLASS)
	var cases := [
		[Vector2(0.0, 8.0), Vector2(400.0, 8.0), Vector2(160.0, 8.0), Vector2(-1.0, 0.0), Vector2i(10, 0)],
		[Vector2(400.0, 8.0), Vector2(0.0, 8.0), Vector2(176.0, 8.0), Vector2(1.0, 0.0), Vector2i(10, 0)],
		[Vector2(8.0, 0.0), Vector2(8.0, 300.0), Vector2(8.0, 160.0), Vector2(0.0, -1.0), Vector2i(0, 10)],
		[Vector2(8.0, 300.0), Vector2(8.0, 0.0), Vector2(8.0, 176.0), Vector2(0.0, 1.0), Vector2i(0, 10)],
	]
	for cs: Array in cases:
		var r := w.raycast(cs[0], cs[1])
		t.ok(bool(r["hit"]), "raycast hits wall from %s" % str(cs[0]))
		t.eq(r["tile"], cs[4], "hit tile %s" % str(cs[4]))
		t.eq(r["id"], WALL, "hit tile id is wall")
		t.ok((r["normal"] as Vector2).is_equal_approx(cs[3]), "normal %s (got %s)" % [str(cs[3]), str(r["normal"])])
		t.ok((r["pos"] as Vector2).distance_to(cs[2]) < 0.01, "hit pos %s (got %s)" % [str(cs[2]), str(r["pos"])])
	# diagonal ray hits the horizontal wall at tile y=10 (x within -5..5)
	var r2 := w.raycast(Vector2(0.0, 0.0), Vector2(100.0, 300.0))
	t.ok(bool(r2["hit"]), "diagonal ray hits wall")
	t.eq(r2["tile"], Vector2i(3, 10), "diagonal hits tile (3,10)")
	t.ok((r2["normal"] as Vector2).is_equal_approx(Vector2(0.0, -1.0)), "diagonal hit normal is the crossed edge")
	# ray that ends before the wall does not hit
	var r3 := w.raycast(Vector2(0.0, 8.0), Vector2(150.0, 8.0))
	t.ok(not bool(r3["hit"]), "short ray misses")
	t.eq(r3["pos"], Vector2(150.0, 8.0), "miss returns the end point")
	# no tunneling: very long fast segments through a one-tile-thick wall
	for i in 30:
		var from := Vector2(-600.0, 8.0 + float(i) * 1.4)
		var to := from + Vector2(1600.0, 0.0)
		var rr := w.raycast(from, to)
		t.ok(bool(rr["hit"]), "long ray %d hits the one-tile wall" % i)
		t.ok(absf((rr["pos"] as Vector2).x - 160.0) < 25.0, "long ray %d stops at the wall surface" % i)
		t.eq(rr["tile"], Vector2i(10, i * 0 + int(floori((8.0 + float(i) * 1.4) / 16.0))), "long ray %d tile" % i)
	# glass tile hit by raycast
	var rg := w.raycast(Vector2(40.0, -40.0), Vector2(120.0, -40.0))
	t.ok(bool(rg["hit"]) and int(rg["id"]) == GLASS, "raycast hits glass (solid)")
	t.eq(rg["tile"], Vector2i(5, -3), "glass tile coords")
	# inside a solid tile: immediate hit
	var ri := w.raycast(Vector2(168.0, 8.0), Vector2(300.0, 8.0))
	t.ok(bool(ri["hit"]) and (ri["tile"] as Vector2i) == Vector2i(10, 0), "ray starting inside wall hits immediately")
	# zero-length ray in open space misses
	var rz := w.raycast(Vector2(4.0, 4.0), Vector2(4.0, 4.0))
	t.ok(not bool(rz["hit"]), "zero-length ray misses")

func _test_sight(t: TestCtx) -> void:
	var w := TileWorld.new(16, 32)
	for y in range(-4, 5):
		w.set_tile(8, y, WALL)
		w.set_tile(12, y, GLASS)
	t.ok(not w.line_of_sight(Vector2(0.0, 8.0), Vector2(300.0, 8.0)), "solid wall blocks line of sight")
	t.ok(w.line_of_sight(Vector2(0.0, 8.0), Vector2(120.0, 8.0)), "sight over open floor is clear")
	t.ok(w.line_of_sight(Vector2(184.0, 8.0), Vector2(260.0, 8.0)), "glass does not block line of sight")
	t.ok(not w.line_of_sight(Vector2(0.0, 8.0), Vector2(400.0, 8.0)), "wall at x=8 blocks long sight line")
	# temporary T_VISION tile: blocks sight only, never movement or bullets
	var saved: Variant = DB.tiles[100]
	DB.tiles[100] = {"id": 100, "key": "test_vision", "flags_mask": C.T_VISION}
	TileWorld.rebuild_flags()
	w.set_tile(2, 2, 100)
	t.ok(not w.is_solid(2, 2), "vision-only tile is not solid")
	var rr := w.raycast(Vector2(24.0, 40.0), Vector2(70.0, 40.0))
	t.ok(not bool(rr["hit"]), "vision-only tile does not stop bullets")
	t.ok(not w.line_of_sight(Vector2(24.0, 40.0), Vector2(70.0, 40.0)), "vision-only tile blocks sight")
	DB.tiles[100] = saved
	if saved == null:
		DB.tiles[100] = {"flags_mask": 0}
	TileWorld.rebuild_flags()

func _check_clear(t: TestCtx, w: TileWorld, p: Vector2, r: float, label: String) -> void:
	var ts := float(w.tile_size)
	var min_tx := floori((p.x - r) / ts)
	var max_tx := floori((p.x + r) / ts)
	var min_ty := floori((p.y - r) / ts)
	var max_ty := floori((p.y + r) / ts)
	var bad := false
	for ty in range(min_ty, max_ty + 1):
		for tx in range(min_tx, max_tx + 1):
			if not w.is_solid(tx, ty):
				continue
			var rx := float(tx) * ts
			var ry := float(ty) * ts
			var cx := clampf(p.x, rx, rx + ts)
			var cy := clampf(p.y, ry, ry + ts)
			if (p.x - cx) * (p.x - cx) + (p.y - cy) * (p.y - cy) < r * r - 0.01:
				bad = true
	t.ok(not bad, "circle clear of solids: %s (pos %s r %.1f)" % [label, str(p), r])

func _test_resolve(t: TestCtx) -> void:
	var w := TileWorld.new(16, 32)
	# open space: exact identity
	var open := Vector2(123.456, 78.9)
	t.eq(w.resolve_circle(open, 5.0), open, "open space position unchanged")
	# a wall block 3x3 tiles at (4..6, 4..6)
	for ty in range(4, 7):
		for tx in range(4, 7):
			w.set_tile(tx, ty, WALL)
	var angles := [0.0, 0.7, 1.5708, 2.4, 3.14159, 3.9, 4.712, 5.5]
	for ang_v: float in angles:
		var dir := Vector2(cos(ang_v), sin(ang_v))
		# distance from the block centre to its square boundary along dir
		var bdist := 24.0 / maxf(absf(dir.x), absf(dir.y))
		for off_v: float in [-2.0, 1.0, 4.5]:
			var c := Vector2(88.0, 88.0) + dir * (bdist + off_v)
			var r := 6.0
			var out := w.resolve_circle(c, r)
			_check_clear(t, w, out, r, "ang %.1f off %.1f" % [ang_v, off_v])
	# corner push from outside the corner
	var oc := w.resolve_circle(Vector2(60.0, 60.0), 5.0)
	_check_clear(t, w, oc, 5.0, "corner")
	# single solid tile: centre starting inside the tile is pushed out
	w.set_tile(20, 20, WALL)
	var inside := w.resolve_circle(Vector2(20.0 * 16.0 + 8.0, 20.0 * 16.0 + 8.0), 4.0)
	_check_clear(t, w, inside, 4.0, "centre inside single wall tile")
	t.ok(not w.is_solid(floori(inside.x / 16.0), floori(inside.y / 16.0)), "centre outside solid tile after push")
	# deep overlap inside a thick block still leaves the circle clear after one call
	var deep := w.resolve_circle(Vector2(70.0, 70.0), 4.0)
	_check_clear(t, w, deep, 4.0, "deep overlap inside wall block")
	# corridor: two walls with a 32 px gap, circle r=6 fits and slides freely
	w.clear_chunks()
	for x in range(0, 20):
		w.set_tile(x, 5, WALL)
		w.set_tile(x, 7, WALL)
	var p := Vector2(40.0, 104.0)
	for i in 10:
		p = w.resolve_circle(p + Vector2(5.0, 0.0), 6.0)
	t.ok(p.distance_to(Vector2(90.0, 104.0)) < 0.5, "circle slides down a corridor unimpeded")

func _test_dirty(t: TestCtx) -> void:
	var w := TileWorld.new(16, 32)
	t.eq(w.dirty_chunks().size(), 0, "fresh world has no dirty chunks")
	w.set_tile(0, 0, ROCK)
	w.set_tile(5, 5, ROCK)
	w.set_tile(-1, -1, ROCK)
	var d := w.dirty_chunks()
	t.eq(d.size(), 2, "two dirty chunks for three tiles")
	t.ok(d.has(Vector2i(0, 0)), "chunk (0,0) dirty")
	t.ok(d.has(Vector2i(-1, -1)), "chunk (-1,-1) dirty")
	w.clear_dirty()
	t.eq(w.dirty_chunks().size(), 0, "clear_dirty empties the list")
	w.set_tile(40, 40, WALL)
	w.set_tile(40, 41, WALL)
	w.remove_chunk(Vector2i(1, 1))
	t.eq(w.dirty_chunks().size(), 0, "removed chunk is not reported dirty")
	w.set_tile(40, 40, WALL)
	t.eq(w.dirty_chunks().size(), 1, "setting again marks dirty")

func _test_mining(t: TestCtx) -> void:
	var w := TileWorld.new(16, 32)
	w.set_tile(2, 2, ROCK)
	t.eq(w.damage(2, 2, 1.0), ROCK, "rock survives hit 1")
	t.approx(w.mine_progress(2, 2), 1.0, 0.001, "progress 1")
	t.eq(w.damage(2, 2, 1.0), ROCK, "rock survives hit 2")
	t.eq(w.damage(2, 2, 1.0), 0, "rock breaks on hit 3")
	t.eq(w.get_tile(2, 2), 0, "broken tile is empty")
	t.approx(w.mine_progress(2, 2), 0.0, 0.001, "progress reset after break")
	# big hit breaks in one call
	w.set_tile(3, 2, ROCK)
	t.eq(w.damage(3, 2, 10.0), 0, "big hit breaks rock at once")
	# floor tile: 1 hit
	w.set_tile(4, 2, GRASS)
	t.eq(w.damage(4, 2, 1.0), 0, "ground tile breaks in one hit")
	# liquid never mined
	w.set_tile(5, 2, WATER)
	t.eq(w.damage(5, 2, 50.0), WATER, "liquid is not mineable")
	t.eq(w.get_tile(5, 2), WATER, "liquid stays")
	# empty / unbreakable
	t.eq(w.damage(9, 9, 1.0), 0, "damage on empty tile returns 0")
	w.set_tile(6, 2, 16)  # wall_metal: hard 0
	t.eq(w.damage(6, 2, 50.0), 16, "hard 0 tile is unbreakable")
	t.eq(w.get_tile(6, 2), 16, "unbreakable tile stays")
	# zero amount does nothing
	w.set_tile(7, 2, ROCK)
	t.eq(w.damage(7, 2, 0.0), ROCK, "zero damage does nothing")
	t.eq(w.get_tile(7, 2), ROCK, "tile unchanged after zero damage")

func _test_chunk_fill(t: TestCtx) -> void:
	var w := TileWorld.new(16, 32)
	w.set_chunk_solid(Vector2i(2, -1), 1, ROCK)
	t.eq(w.chunk_count(), 9, "3x3 chunks filled")
	t.eq(w.dirty_chunks().size(), 9, "filled chunks marked dirty")
	t.eq(w.get_tile(2 * 32 + 5, -1 * 32 + 7), ROCK, "tile inside filled chunk")
	t.eq(w.get_tile(2 * 32 + 10, -1 * 32 + 20), ROCK, "tile inside filled chunk (2)")
	t.eq(w.get_tile(3 * 32 + 0, 0), ROCK, "neighbouring filled chunk edge")
	t.eq(w.get_tile(1 * 32, -2 * 32), ROCK, "corner filled chunk edge")
	t.eq(w.get_tile(1 * 32 - 1, 0), 0, "outside filled chunks is empty")
	t.eq(w.get_tile(4 * 32, 0), 0, "just past filled chunks is empty")
	t.eq(w.get_tile(3 * 32 + 5, 1 * 32 + 5), 0, "chunk past the filled column is empty")
	t.ok(w.is_solid(2 * 32 + 5, -1 * 32 + 7), "filled chunk is solid")

