class_name TileWorld
extends RefCounted
## Sparse infinite tile grid shared by planets, moons, asteroid interiors and (a later
## milestone) ship interiors. Coordinates are integer tile coordinates and unbounded; chunks
## are `chunk_tiles x chunk_tiles` byte arrays stored sparsely. Tile ids and flags come from
## `data/tiles.json` via `DB.tile(id)`. Tile id 0 is empty space.

const FLAG_SCAN := 0x7fffffff

var tile_size: int = 16
var chunk_tiles: int = 32

var _chunks: Dictionary = {}        # Vector2i -> PackedByteArray
var _dirty: Dictionary = {}         # Vector2i -> true (insertion ordered)
var _progress: Dictionary = {}      # Vector2i -> float mining progress
var _revision: int = 0              # bumped on any chunk/tile mutation (cheap cache invalidation)
static var _flag_cache: PackedInt32Array = PackedInt32Array()

func _init(p_tile_size: int = 16, p_chunk_tiles: int = 32) -> void:
	tile_size = maxi(1, p_tile_size)
	chunk_tiles = maxi(1, p_chunk_tiles)
	_ensure_flags()

static func _ensure_flags() -> void:
	if _flag_cache.size() >= 256:
		return
	rebuild_flags()

## Rebuilds the cached flag masks from DB.tiles (call after patching/reloading the tile table).
static func rebuild_flags() -> void:
	var cache := PackedInt32Array()
	cache.resize(256)
	cache.fill(0)
	for id in 256:
		var d := DB.tile(id)
		if not d.is_empty():
			cache[id] = int(d.get("flags_mask", 0))
	_flag_cache = cache

## Tile id of a built-in flag word (never negative, 0 for tile 0).
static func flags_of(id: int) -> int:
	_ensure_flags()
	if id <= 0 or id >= 256:
		return 0
	return _flag_cache[id]

# --- coordinate helpers ---------------------------------------------------------------------

func _chunk_coord(x: int, y: int) -> Vector2i:
	var n := chunk_tiles
	var lx := posmod(x, n)
	var ly := posmod(y, n)
	return Vector2i((x - lx) / n, (y - ly) / n)

func _local_index(x: int, y: int) -> int:
	var n := chunk_tiles
	return posmod(y, n) * n + posmod(x, n)

func chunk_of(x: int, y: int) -> Vector2i:
	return _chunk_coord(x, y)

func chunk_origin(cc: Vector2i) -> Vector2i:
	return Vector2i(cc.x * chunk_tiles, cc.y * chunk_tiles)

func world_to_tile(p: Vector2) -> Vector2i:
	var ts := float(tile_size)
	return Vector2i(floori(p.x / ts), floori(p.y / ts))

func tile_center(x: int, y: int) -> Vector2:
	var ts := float(tile_size)
	return Vector2((float(x) + 0.5) * ts, (float(y) + 0.5) * ts)

# --- tile access ----------------------------------------------------------------------------

func get_tile(x: int, y: int) -> int:
	# Inlined chunk coord + local index (one posmod pair instead of two); hot in terrain queries.
	var n := chunk_tiles
	var lx := posmod(x, n)
	var ly := posmod(y, n)
	var data_v: Variant = _chunks.get(Vector2i((x - lx) / n, (y - ly) / n))
	if data_v == null:
		return 0
	var data: PackedByteArray = data_v
	return data[ly * n + lx]

func set_tile(x: int, y: int, id: int) -> void:
	var tid: int = clampi(id, 0, 255)
	var n := chunk_tiles
	var lx := posmod(x, n)
	var ly := posmod(y, n)
	var cc := Vector2i((x - lx) / n, (y - ly) / n)
	var idx := ly * n + lx
	var arr: PackedByteArray
	if _chunks.has(cc):
		arr = _chunks[cc]
	else:
		arr = PackedByteArray()
		arr.resize(n * n)
		arr.fill(0)
	arr[idx] = tid
	_chunks[cc] = arr
	_dirty[cc] = true
	_progress.erase(Vector2i(x, y))
	_revision += 1

# --- chunk access (terrain streaming) -------------------------------------------------------

func has_chunk(cc: Vector2i) -> bool:
	return _chunks.has(cc)

func chunk_count() -> int:
	return _chunks.size()

func chunk_data(cc: Vector2i) -> PackedByteArray:
	if not _chunks.has(cc):
		return PackedByteArray()
	var data: PackedByteArray = _chunks[cc]
	return data

## Replaces a whole chunk without marking it dirty (terrain streaming writes freshly generated
## data this way, then clears the dirty flag).
func set_chunk_data(cc: Vector2i, data: PackedByteArray) -> void:
	var n := chunk_tiles * chunk_tiles
	var arr: PackedByteArray = data
	if arr.size() != n:
		arr.resize(n)
	_chunks[cc] = arr
	_dirty.erase(cc)
	_revision += 1

func remove_chunk(cc: Vector2i) -> void:
	if _chunks.erase(cc):
		_revision += 1
	_dirty.erase(cc)
	var lo := chunk_origin(cc)
	var hi := lo + Vector2i(chunk_tiles, chunk_tiles)
	if not _progress.is_empty():
		var stale: Array = []
		for k_v: Variant in _progress:
			var k: Vector2i = k_v
			if k.x >= lo.x and k.x < hi.x and k.y >= lo.y and k.y < hi.y:
				stale.append(k)
		for k_v: Variant in stale:
			_progress.erase(k_v)

func clear_chunks() -> void:
	_chunks.clear()
	_dirty.clear()
	_progress.clear()
	_revision += 1

## Monotonic counter bumped on every tile/chunk mutation; lets caches skip rebuilds when the
## world has not changed.
func get_revision() -> int:
	return _revision

## True when any chunk has un-rendered tile edits (cheaper than allocating dirty_chunks()).
func has_dirty() -> bool:
	return not _dirty.is_empty()

## Fills every chunk within Chebyshev distance `radius_chunks` of `center_chunk` with tile `id`.
func set_chunk_solid(center_chunk: Vector2i, radius_chunks: int, id: int) -> void:
	var tid: int = clampi(id, 0, 255)
	var n := chunk_tiles * chunk_tiles
	var arr := PackedByteArray()
	arr.resize(n)
	arr.fill(tid)
	for cy in range(center_chunk.y - radius_chunks, center_chunk.y + radius_chunks + 1):
		for cx in range(center_chunk.x - radius_chunks, center_chunk.x + radius_chunks + 1):
			var cc := Vector2i(cx, cy)
			_chunks[cc] = arr.duplicate()
			_dirty[cc] = true
			_progress.clear()
			_revision += 1

# --- flags ----------------------------------------------------------------------------------

func tile_flags(x: int, y: int) -> int:
	return flags_of(get_tile(x, y))

func is_solid(x: int, y: int) -> bool:
	return (tile_flags(x, y) & C.T_SOLID) != 0

# --- ray tracing ----------------------------------------------------------------------------

func _blocks(id: int, sight: bool) -> bool:
	if id <= 0:
		return false
	var f := flags_of(id)
	if sight:
		if (f & C.T_VISION) != 0:
			return true
		return (f & C.T_SOLID) != 0 and (f & C.T_GLASS) == 0
	return (f & C.T_SOLID) != 0

func _trace(from: Vector2, to: Vector2, sight: bool) -> Dictionary:
	var ts := float(tile_size)
	var tx := floori(from.x / ts)
	var ty := floori(from.y / ts)
	var miss := {"hit": false, "pos": to, "normal": Vector2.ZERO, "tile": Vector2i(tx, ty), "id": 0}
	var d := to - from
	var start_id := get_tile(tx, ty)
	if _blocks(start_id, sight):
		var n := -d.normalized() if d.length_squared() > 1e-12 else Vector2.ZERO
		return {"hit": true, "pos": from, "normal": n, "tile": Vector2i(tx, ty), "id": start_id}
	if d.x == 0.0 and d.y == 0.0:
		return miss
	var step_x := 0
	var step_y := 0
	var t_delta_x := INF
	var t_delta_y := INF
	var t_max_x := INF
	var t_max_y := INF
	if d.x > 0.0:
		step_x = 1
		t_delta_x = ts / d.x
		t_max_x = (float(tx + 1) * ts - from.x) / d.x
	elif d.x < 0.0:
		step_x = -1
		t_delta_x = ts / -d.x
		t_max_x = (float(tx) * ts - from.x) / d.x
	if d.y > 0.0:
		step_y = 1
		t_delta_y = ts / d.y
		t_max_y = (float(ty + 1) * ts - from.y) / d.y
	elif d.y < 0.0:
		step_y = -1
		t_delta_y = ts / -d.y
		t_max_y = (float(ty) * ts - from.y) / d.y
	var max_steps := absi(floori(to.x / ts) - tx) + absi(floori(to.y / ts) - ty) + 4
	var steps := 0
	while steps < max_steps:
		steps += 1
		var normal: Vector2
		var t := 0.0
		if t_max_x < t_max_y:
			t = t_max_x
			if t > 1.0:
				break
			tx += step_x
			t_max_x += t_delta_x
			normal = Vector2(-float(step_x), 0.0)
		else:
			t = t_max_y
			if t > 1.0:
				break
			ty += step_y
			t_max_y += t_delta_y
			normal = Vector2(0.0, -float(step_y))
		var id := get_tile(tx, ty)
		if _blocks(id, sight):
			return {"hit": true, "pos": from + d * t, "normal": normal, "tile": Vector2i(tx, ty), "id": id}
	return miss

## DDA grid traverse from world px `from` to `to`. Returns {hit, pos, normal, tile, id};
## solids (including glass) stop it. `normal` points back toward the ray origin.
func raycast(from: Vector2, to: Vector2) -> Dictionary:
	return _trace(from, to, false)

## True when nothing sight-blocking lies between `a` and `b`. Solid non-glass tiles and
## tiles with C.T_VISION block sight; glass does not.
func line_of_sight(a: Vector2, b: Vector2) -> bool:
	return not bool(_trace(a, b, true).get("hit", false))

# --- collision helpers ----------------------------------------------------------------------

## Pushes a circle out of solid tiles. Open space returns `pos` unchanged. Iterates until no
## overlap remains (bounded), so the result is never left inside a solid tile when a free
## position exists nearby.
func resolve_circle(pos: Vector2, radius: float) -> Vector2:
	if radius <= 0.0:
		return pos
	var ts := float(tile_size)
	var p := pos
	var r2 := radius * radius
	for pass_i in 6:
		var pushed := false
		var min_tx := floori((p.x - radius) / ts)
		var max_tx := floori((p.x + radius) / ts)
		var min_ty := floori((p.y - radius) / ts)
		var max_ty := floori((p.y + radius) / ts)
		for ty in range(min_ty, max_ty + 1):
			for tx in range(min_tx, max_tx + 1):
				if not is_solid(tx, ty):
					continue
				var rx := float(tx) * ts
				var ry := float(ty) * ts
				var cx := clampf(p.x, rx, rx + ts)
				var cy := clampf(p.y, ry, ry + ts)
				var dx := p.x - cx
				var dy := p.y - cy
				var d2 := dx * dx + dy * dy
				if d2 >= r2:
					continue
				pushed = true
				if d2 > 1e-10:
					var dist := sqrt(d2)
					var push := radius - dist
					p.x += dx / dist * push
					p.y += dy / dist * push
				else:
					var left := p.x - rx
					var right := rx + ts - p.x
					var top := p.y - ry
					var bottom := ry + ts - p.y
					var m := minf(minf(left, right), minf(top, bottom))
					if m == left:
						p.x = rx - radius
					elif m == right:
						p.x = rx + ts + radius
					elif m == top:
						p.y = ry - radius
					else:
						p.y = ry + ts + radius
		if not pushed:
			return pos if pass_i == 0 else p
	# Still overlapping (for example a centre buried deep inside a thick wall): escape to the
	# nearest tile centre with full clearance so the result is never inside a solid tile.
	var t0x := floori(p.x / ts)
	var t0y := floori(p.y / ts)
	for ring in range(1, 12):
		for dy in range(-ring, ring + 1):
			for dx in range(-ring, ring + 1):
				if maxi(absi(dx), absi(dy)) != ring:
					continue
				var cand := Vector2((float(t0x + dx) + 0.5) * ts, (float(t0y + dy) + 0.5) * ts)
				if not _overlaps_solid(cand, radius):
					return cand
	return p

func _overlaps_solid(p: Vector2, radius: float) -> bool:
	var ts := float(tile_size)
	var r2 := radius * radius
	var min_tx := floori((p.x - radius) / ts)
	var max_tx := floori((p.x + radius) / ts)
	var min_ty := floori((p.y - radius) / ts)
	var max_ty := floori((p.y + radius) / ts)
	for ty in range(min_ty, max_ty + 1):
		for tx in range(min_tx, max_tx + 1):
			if not is_solid(tx, ty):
				continue
			var rx := float(tx) * ts
			var ry := float(ty) * ts
			var cx := clampf(p.x, rx, rx + ts)
			var cy := clampf(p.y, ry, ry + ts)
			var dx := p.x - cx
			var dy := p.y - cy
			if dx * dx + dy * dy < r2 - 0.0001:
				return true
	return false

# --- dirty tracking -------------------------------------------------------------------------

func dirty_chunks() -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for cc_v: Variant in _dirty:
		out.append(cc_v)
	return out

func clear_dirty() -> void:
	_dirty.clear()

# --- mining ---------------------------------------------------------------------------------

func mine_progress(x: int, y: int) -> float:
	return float(_progress.get(Vector2i(x, y), 0.0))

## Adds mining progress to a tile. When progress reaches the tile's `hard` value the tile is
## set to 0 (mined/empty) and 0 is returned; otherwise the unchanged tile id is returned.
## Liquids, empty tiles and tiles without a positive `hard` value are not mineable.
func damage(x: int, y: int, amount: float = 1.0) -> int:
	var id := get_tile(x, y)
	if id == 0 or amount <= 0.0:
		return id
	var def := DB.tile(id)
	if (flags_of(id) & C.T_LIQUID) != 0:
		return id
	var hard: int = int(def.get("hard", 1))
	if hard <= 0:
		return id
	var key := Vector2i(x, y)
	var prog := float(_progress.get(key, 0.0)) + amount
	if prog >= float(hard):
		_progress.erase(key)
		set_tile(x, y, 0)
		return 0
	_progress[key] = prog
	return id
