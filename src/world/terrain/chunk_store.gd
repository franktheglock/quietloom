class_name ChunkStore
extends RefCounted
## Streams terrain chunks around the view: loads/unloads TileWorld chunks, keeps mined-tile
## edits in a separate dictionary so reloaded chunks keep them, and owns the per-chunk
## Sprite2D nodes + ImageTextures.

const CHUNK_TILES := 32
const CHUNK_PX := 512
const MARGIN_LOAD := 1
const MARGIN_UNLOAD := 3
## Cap synchronous 512x512 chunk builds per frame during live windowed panning so chunk
## streaming never causes 20+ ms frame spikes (initial load & headless tests stay immediate).
const MAX_LIVE_CHUNKS_PER_FRAME := 1

var world: TileWorld = null
var gen: TerrainGen = null
var root: Node2D = null
var origin: Vector2 = Vector2.ZERO      # world px of tile (0,0) corner
var radius: float = 9000.0
var seed_value: int = 1

var _loaded: Dictionary = {}            # Vector2i -> {sprite: Sprite2D, texture: ImageTexture, mask: ImageTexture}
var _edits: Dictionary = {}             # Vector2i -> Dictionary(local idx -> tile id)
var _center_offset: Vector2 = Vector2.ZERO   # (radius, radius): local pos of planet centre relative to origin

# Last stream() stats (for tests / budget checks).
var last_stream_ms: float = 0.0
var last_generated: int = 0
var last_unloaded: int = 0
var last_render_ms: float = 0.0
var stream_calls: int = 0
var stream_skips: int = 0
var _last_bounds: Rect2i = Rect2i()
var _bounds_valid: bool = false

func setup(p_root: Node2D, p_world: TileWorld, p_gen: TerrainGen, p_origin: Vector2, p_radius: float, p_seed: int) -> void:
	root = p_root
	world = p_world
	gen = p_gen
	origin = p_origin
	radius = p_radius
	seed_value = p_seed
	_center_offset = Vector2(radius, radius)
	_loaded.clear()
	_edits.clear()
	_bounds_valid = false
	stream_calls = 0
	stream_skips = 0

# --- queries (works even for chunks that are not loaded/rendered) ---------------------------

func tile_at(tx: int, ty: int) -> int:
	var cc := world.chunk_of(tx, ty)
	if world.has_chunk(cc):
		return world.get_tile(tx, ty)
	var e_v: Variant = _edits.get(cc)
	if e_v != null:
		var e: Dictionary = e_v
		var idx: int = world._local_index(tx, ty)
		if e.has(idx):
			return int(e[idx])
	if gen == null:
		return 0
	return gen.tile_id(tx, ty)

func record_edit(tx: int, ty: int, id: int) -> void:
	var cc := world.chunk_of(tx, ty)
	var e: Dictionary
	if _edits.has(cc):
		e = _edits[cc]
	else:
		e = {}
		_edits[cc] = e
	e[world._local_index(tx, ty)] = id

func edit_count() -> int:
	var n := 0
	for cc_v: Variant in _edits:
		var e: Dictionary = _edits[cc_v]
		n += e.size()
	return n

# --- chunk lifecycle ------------------------------------------------------------------------

func loaded_count() -> int:
	return _loaded.size()

func rendered_count() -> int:
	var n := 0
	for cc_v: Variant in _loaded:
		var e: Dictionary = _loaded[cc_v]
		if e.get("sprite", null) != null:
			n += 1
	return n

func loaded_chunks() -> Array:
	return _loaded.keys()

func has_chunk(cc: Vector2i) -> bool:
	return _loaded.has(cc)

func _chunk_intersects_disc(cc: Vector2i) -> bool:
	# chunk rect relative to the planet centre
	var x0 := float(cc.x * CHUNK_PX) - radius
	var y0 := float(cc.y * CHUNK_PX) - radius
	var nx := clampf(0.0, x0, x0 + float(CHUNK_PX))
	var ny := clampf(0.0, y0, y0 + float(CHUNK_PX))
	return nx * nx + ny * ny <= radius * radius

func _make_sprite(cc: Vector2i, tex: ImageTexture, mask: ImageTexture, has_liquid: bool) -> Sprite2D:
	var sprite := Sprite2D.new()
	sprite.name = "Chunk_%d_%d" % [cc.x, cc.y]
	sprite.centered = true
	sprite.texture = tex
	sprite.position = Vector2(float(cc.x * CHUNK_PX) + float(CHUNK_PX) * 0.5 - radius, float(cc.y * CHUNK_PX) + float(CHUNK_PX) * 0.5 - radius)
	if has_liquid:
		sprite.material = TerrainPainter.make_material(mask, true)
	root.add_child(sprite)
	return sprite

func _free_entry(e: Dictionary) -> void:
	var sprite_v: Variant = e.get("sprite", null)
	if sprite_v != null:
		var sprite: Sprite2D = sprite_v
		sprite.texture = null
		sprite.material = null
		if sprite.get_parent() != null:
			sprite.get_parent().remove_child(sprite)
		sprite.free()
	e["sprite"] = null
	e["texture"] = null
	e["mask"] = null

func _render_data(cc: Vector2i, data: PackedByteArray, entry: Dictionary) -> void:
	var existing_sprite: Variant = entry.get("sprite", null)
	if existing_sprite == null and not _chunk_intersects_disc(cc):
		# Chunk lies entirely outside the planet disc: skip the 512x512 texture blit entirely.
		entry["texture"] = null
		entry["mask"] = null
		entry["has_liquid"] = false
		return
	# neighbours for edge shading continuity across chunk borders
	var right_col := PackedByteArray()
	var bottom_row := PackedByteArray()
	var ox := cc.x * CHUNK_TILES
	var oy := cc.y * CHUNK_TILES
	right_col.resize(CHUNK_TILES)
	bottom_row.resize(CHUNK_TILES)
	for i in CHUNK_TILES:
		right_col[i] = tile_at(ox + CHUNK_TILES, oy + i)
		bottom_row[i] = tile_at(ox + i, oy + CHUNK_TILES)
	var res := TerrainPainter.build_chunk_textures(data, cc, seed_value, right_col, bottom_row)
	var tex: ImageTexture = res["texture"]
	var mask: ImageTexture = res["mask"]
	var has_liquid: bool = bool(res["has_liquid"])
	var sprite: Sprite2D = entry.get("sprite", null)
	if sprite == null:
		if not _chunk_intersects_disc(cc):
			entry["texture"] = null
			entry["mask"] = null
			return
		sprite = _make_sprite(cc, tex, mask, has_liquid)
		entry["sprite"] = sprite
	else:
		sprite.texture = tex
		if has_liquid:
			sprite.material = TerrainPainter.make_material(mask, true)
		else:
			sprite.material = null
	entry["texture"] = tex
	entry["mask"] = mask
	entry["has_liquid"] = has_liquid

func load_chunk(cc: Vector2i) -> bool:
	if _loaded.has(cc):
		return false
	_bounds_valid = false
	var data := gen.generate_chunk(cc)
	if _edits.has(cc):
		var e: Dictionary = _edits[cc]
		for idx_v: Variant in e:
			var idx := int(idx_v)
			if idx >= 0 and idx < data.size():
				data[idx] = int(e[idx_v])
	world.set_chunk_data(cc, data)
	var entry := {"sprite": null, "texture": null, "mask": null, "has_liquid": false}
	_loaded[cc] = entry
	_render_data(cc, data, entry)
	return true

func unload_chunk(cc: Vector2i) -> bool:
	if not _loaded.has(cc):
		return false
	_bounds_valid = false
	var entry: Dictionary = _loaded[cc]
	_free_entry(entry)
	_loaded.erase(cc)
	world.remove_chunk(cc)
	return true

func unload_all() -> void:
	_bounds_valid = false
	for cc_v: Variant in _loaded.keys():
		var entry: Dictionary = _loaded[cc_v]
		_free_entry(entry)
		world.remove_chunk(cc_v)
	_loaded.clear()

## Re-renders loaded chunks flagged dirty in the TileWorld.
func consume_dirty() -> int:
	if not world.has_dirty():
		return 0
	var dirty := world.dirty_chunks()
	if dirty.is_empty():
		return 0
	var n := 0
	for cc: Vector2i in dirty:
		if _loaded.has(cc):
			var data := world.chunk_data(cc)
			var entry: Dictionary = _loaded[cc]
			_render_data(cc, data, entry)
			n += 1
	world.clear_dirty()
	return n

# --- streaming ------------------------------------------------------------------------------

func stream(view_center: Vector2, view_size: Vector2) -> void:
	var t0 := Time.get_ticks_usec()
	stream_calls += 1
	last_generated = 0
	last_unloaded = 0
	var half := view_size * 0.5
	var rx0 := view_center.x - half.x - origin.x
	var ry0 := view_center.y - half.y - origin.y
	var rx1 := view_center.x + half.x - origin.x
	var ry1 := view_center.y + half.y - origin.y
	var c0x := floori(rx0 / float(CHUNK_PX))
	var c0y := floori(ry0 / float(CHUNK_PX))
	var c1x := floori((rx1 - 0.001) / float(CHUNK_PX))
	var c1y := floori((ry1 - 0.001) / float(CHUNK_PX))
	var bounds := Rect2i(c0x, c0y, c1x - c0x, c1y - c0y)
	# Fast path: same view bounds and nothing was loaded/unloaded since the last stream pass,
	# so the loaded set is already complete.
	if _bounds_valid and bounds == _last_bounds:
		stream_skips += 1
		last_stream_ms = float(Time.get_ticks_usec() - t0) / 1000.0
		return
	# unload chunks beyond view + MARGIN_UNLOAD
	var to_unload: Array = []
	for cc_v: Variant in _loaded:
		var cc: Vector2i = cc_v
		if cc.x < c0x - MARGIN_UNLOAD or cc.x > c1x + MARGIN_UNLOAD or cc.y < c0y - MARGIN_UNLOAD or cc.y > c1y + MARGIN_UNLOAD:
			to_unload.append(cc)
	for cc_v: Variant in to_unload:
		unload_chunk(cc_v)
		last_unloaded += 1
	# load needed chunks nearest first
	var need: Array = []
	for cy in range(c0y - MARGIN_LOAD, c1y + MARGIN_LOAD + 1):
		for cx in range(c0x - MARGIN_LOAD, c1x + MARGIN_LOAD + 1):
			var cc2 := Vector2i(cx, cy)
			if _loaded.has(cc2):
				continue
			var d := Vector2(float(cx) * float(CHUNK_PX) + float(CHUNK_PX) * 0.5 - radius, float(cy) * float(CHUNK_PX) + float(CHUNK_PX) * 0.5 - radius)
			need.append([d.length_squared(), cc2])
	if need.size() > 1:
		need.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
	var had_loaded := not _loaded.is_empty()
	var budget: int = MAX_LIVE_CHUNKS_PER_FRAME if (had_loaded and DisplayServer.get_name() != "headless") else 1000000
	var remaining := need.size()
	for item: Array in need:
		if last_generated >= budget:
			break
		var cc3: Vector2i = item[1]
		if load_chunk(cc3):
			last_generated += 1
			remaining -= 1
	# Hide loaded chunks that sit outside the visible + 1-chunk margin so off-screen sprites
	# do not incur draw calls or PointLight2D passes while remaining cached in memory.
	for cc_v2: Variant in _loaded:
		var cc_vis: Vector2i = cc_v2
		var e_vis: Dictionary = _loaded[cc_v2]
		var sp_v: Variant = e_vis.get("sprite", null)
		if sp_v is Sprite2D:
			var sp := sp_v as Sprite2D
			var vis := cc_vis.x >= c0x - MARGIN_LOAD and cc_vis.x <= c1x + MARGIN_LOAD and cc_vis.y >= c0y - MARGIN_LOAD and cc_vis.y <= c1y + MARGIN_LOAD
			if sp.visible != vis:
				sp.visible = vis
	_last_bounds = bounds
	_bounds_valid = remaining <= 0
	var t1 := Time.get_ticks_usec()
	last_stream_ms = float(t1 - t0) / 1000.0
	if last_generated > 0:
		last_render_ms = last_stream_ms / float(last_generated)
