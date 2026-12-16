class_name Projectiles
extends Node2D
## Data-oriented projectile system (DESIGN.md 6). Projectiles live in flat arrays; IDs are slot
## indices in a fixed-capacity pool (oldest active slot is recycled when full). One additive
## `_draw` pass renders every projectile at its physics-interpolated position.

const CAPACITY := 6000
const HASH_CELL := 256.0
const INV_CELL := 1.0 / 256.0
const MIN_STEP := 4.0
const PART_PX := 32.0
const GRID_STEP := 16.0
const MAX_HIT_LOOP := 24
const MAX_WELLS := 48                 # live gravity wells are capped (oldest is dropped first)
const MAX_SPEED := 40000.0
const MAX_LIFE := 120.0
const SPLIT_CHILDREN_PER_SHOT := 12

# --- flat projectile storage (indexed by slot id) -------------------------------------------
# Hot simulation state lives in packed arrays (several times faster to read/write from GDScript
# than object members); the per-projectile Ctx holds the effect-facing state and is synced with
# the arrays whenever effects run (on_step / on_hit / on_end / fire).
var _pos: PackedVector2Array = PackedVector2Array()
var _vel: PackedVector2Array = PackedVector2Array()
var _life: PackedFloat32Array = PackedFloat32Array()
var _birth: PackedFloat32Array = PackedFloat32Array()  # _time at spawn (age = _time - birth)
var _speed: PackedFloat32Array = PackedFloat32Array()
var _has_step: PackedByteArray = PackedByteArray()
var _team_bit: PackedInt32Array = PackedInt32Array()  # slot -> 1 << team, or 0 for nanite
var _ctx: Array = []                      # slot -> ProjEffect.Ctx (created lazily, reused)
var _prev: PackedVector2Array = PackedVector2Array()   # position at the previous physics tick
var _size: PackedFloat32Array = PackedFloat32Array()
var _color: PackedColorArray = PackedColorArray()
var _effects: Array = []                  # slot -> Array[ProjEffect] (shared between split children)

# --- slot allocation -------------------------------------------------------------------------
var _active: PackedInt32Array = PackedInt32Array()
var _slot_index: PackedInt32Array = PackedInt32Array()  # slot -> index in _active, or -1
var _free: PackedInt32Array = PackedInt32Array()
var _free_n: int = 0
var _next_id: int = 0
# Spawn-order ring of projectile ids (oldest at _order_head) so a full pool can recycle the
# oldest active projectile in amortised O(1).
var _order: PackedInt32Array = PackedInt32Array()
var _order_serial: PackedInt32Array = PackedInt32Array()
var _order_head: int = 0
var _order_count: int = 0
var _serial_next: int = 0
var _time: float = 0.0

# --- gravity wells ---------------------------------------------------------------------------
var _wells: Array = []                    # {pos, radius, dur, pull, team}

# --- hit providers (on-foot characters etc.) -------------------------------------------------
var _hit_providers: Array = []            # Array[Callable]

# --- per-tick spatial hash of vessels -------------------------------------------------------
var _vessels: Array[Vessel] = []
var _v_ids: PackedInt64Array = PackedInt64Array()   # vessel instance id per _vessels index
var _target_cache: Dictionary = {}                   # per-tick cache for find_target_for
var _v_centre: PackedVector2Array = PackedVector2Array()
var _v_radius: PackedFloat32Array = PackedFloat32Array()
var _geo: Dictionary = {}                 # vessel instance id -> Vector3(local centre x, y, radius)
var _hash: Dictionary = {}                # int cell key -> [hostile_mask, vessel_idx, ...]
var _hash_mask: Dictionary = {}           # int cell key -> OR of hostile-team masks in that cell
var _stamp: PackedInt32Array = PackedInt32Array()
var _stamp_val: int = 0
var _cand_ids: PackedInt32Array = PackedInt32Array()
var _hash_count: int = 0
var _well_count: int = 0
var _vb_min: Vector2 = Vector2.ZERO
var _vb_max: Vector2 = Vector2.ZERO
var _hash_hostile_all: int = 0          # OR of every vessel's hostile-team mask (no enemies -> 0)
var _terrain_world: Node = null
var _no_hit: Dictionary = {}
var _headless: bool = false
var _team_hostile: PackedInt32Array = PackedInt32Array()  # team -> bitmask of teams hostile to it

func _init() -> void:
	_headless = DisplayServer.get_name() == "headless"
	_team_hostile.resize(8)
	for tt in 8:
		var hm: int = 0
		for uu in 8:
			if C.hostile(uu, tt):
				hm |= 1 << uu
		_team_hostile[tt] = hm
	_ctx.resize(CAPACITY)
	_effects.resize(CAPACITY)
	_pos.resize(CAPACITY)
	_vel.resize(CAPACITY)
	_life.resize(CAPACITY)
	_birth.resize(CAPACITY)
	_speed.resize(CAPACITY)
	_has_step.resize(CAPACITY)
	_team_bit.resize(CAPACITY)
	_prev.resize(CAPACITY)
	_size.resize(CAPACITY)
	_color.resize(CAPACITY)
	_slot_index.resize(CAPACITY)
	_slot_index.fill(-1)
	_free.resize(CAPACITY)
	_order.resize(CAPACITY)
	_order.fill(0)
	_order_serial.resize(CAPACITY)
	_order_serial.fill(0)
	z_index = 10
	var mat := CanvasItemMaterial.new()
	mat.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	material = mat

func _process(_delta: float) -> void:
	queue_redraw()

# --- public API ------------------------------------------------------------------------------

## Fires one projectile. spec keys: dmg, type, speed, life, size, color (Color), effects
## (Array of ProjEffect), weapon (id), optional gravity_pull (well pull multiplier, default 1).
## Returns the projectile slot id, or -1 on invalid input.
func fire(spec: Dictionary, pos: Vector2, dir: Vector2, shooter: Node = null, team: int = -1, inherit: Vector2 = Vector2.ZERO) -> int:
	if spec.is_empty():
		return -1
	var effs_v: Variant = spec.get("effects", [])
	var effs: Array = effs_v if effs_v is Array else []
	var sv: Vessel = _resolve_shooter_vessel(shooter)
	var tm: int = team
	if tm < 0:
		tm = _infer_team(shooter, sv)
	var dirv: Vector2 = dir
	if dirv.length_squared() < 0.000001 or not (is_finite(dirv.x) and is_finite(dirv.y)):
		dirv = Vector2.RIGHT
	else:
		dirv = dirv.normalized()
	# Malformed / non-finite spec values are sanitised here so no NaN or INF can enter the pools.
	# Negative finite speeds are legal (a backwards-firing shot); magnitude is clamped.
	var speed: float = _num(spec.get("speed", 600.0), 600.0, -MAX_SPEED, MAX_SPEED)
	var inh: Vector2 = inherit if (inherit is Vector2 and is_finite(inherit.x) and is_finite(inherit.y)) else Vector2.ZERO
	var vel: Vector2 = dirv * speed + inh
	var dmg: float = _num(spec.get("dmg", 0.0), 0.0, 0.0, 1.0e9)
	var life: float = _num(spec.get("life", 1.0), 1.0, 0.01, MAX_LIFE)
	var size: float = _num(spec.get("size", 3.0), 3.0, 0.5, 48.0)
	var col: Color = _spec_color(spec.get("color", Color.WHITE))
	var type: String = str(spec.get("type", "kinetic"))
	var weapon: String = str(spec.get("weapon", ""))
	var grav: float = _num(spec.get("gravity_pull", 1.0), 1.0, -10.0, 10.0)
	var id: int = _alloc_slot()
	if id < 0:
		return -1
	var ctx: ProjEffect.Ctx = _init_ctx(id, spec, pos, vel, dmg, life, tm, shooter, sv, effs, size, col, type, weapon, grav, SPLIT_CHILDREN_PER_SHOT, [SPLIT_CHILDREN_PER_SHOT])
	for i in effs.size():
		ctx.effect_idx = i
		(effs[i] as ProjEffect).on_fire(ctx)
	return id

## Finite number clamped to [lo, hi], or `fallback` when the input is missing / NaN / INF.
static func _num(v: Variant, fallback: float, lo: float, hi: float) -> float:
	if not (v is float or v is int):
		return fallback
	var f: float = float(v)
	if not is_finite(f):
		return fallback
	return clampf(f, lo, hi)

## Spawns a child of an active projectile (used by split). `overrides` replace child spec keys
## (dmg, effects, speed, life, size, color, ...); optional "pos" sets the spawn position.
func spawn_child(parent_id: int, dir: Vector2, overrides: Dictionary = {}) -> int:
	if parent_id < 0 or parent_id >= CAPACITY or _slot_index[parent_id] < 0:
		return -1
	var pctx: ProjEffect.Ctx = _ctx[parent_id]
	# Every spawned descendant (split child or explicit spawn_child) consumes one unit of the
	# shot family's shared 12-descendant budget; no descendants are created once it is spent.
	if pctx.split_shared.is_empty():
		pctx.split_shared = [pctx.split_budget]
	var shared: Array = pctx.split_shared
	if int(shared[0]) <= 0:
		return -1
	var pos_v: Variant = overrides.get("pos", pctx.pos)
	var cpos: Vector2 = pos_v if pos_v is Vector2 else pctx.pos
	var effs: Array = _effects[parent_id]
	if overrides.has("effects"):
		var effs_v: Variant = overrides["effects"]
		effs = effs_v if effs_v is Array else []
	var dirv: Vector2 = dir
	if dirv.length_squared() < 0.000001:
		dirv = pctx.vel
		if dirv.length_squared() < 0.000001:
			dirv = Vector2.RIGHT
	dirv = dirv.normalized()
	var pspec: Dictionary = pctx.spec
	var speed: float = _num(pspec.get("speed", 600.0), 600.0, -MAX_SPEED, MAX_SPEED)
	if overrides.has("speed"):
		speed = _num(overrides["speed"], speed, -MAX_SPEED, MAX_SPEED)
	var vel: Vector2 = dirv * speed
	if overrides.has("vel"):
		var vel_v: Variant = overrides["vel"]
		if vel_v is Vector2 and is_finite((vel_v as Vector2).x) and is_finite((vel_v as Vector2).y):
			vel = vel_v
	var dmg: float = pctx.dmg
	if overrides.has("dmg"):
		dmg = _num(overrides["dmg"], dmg, 0.0, 1.0e9)
	var life: float = pctx.life
	if overrides.has("life"):
		life = _num(overrides["life"], life, 0.01, MAX_LIFE)
	var size: float = pctx.size
	if overrides.has("size"):
		size = _num(overrides["size"], size, 0.5, 48.0)
	var col: Color = pctx.color
	if overrides.has("color"):
		col = _spec_color(overrides["color"])
	var type: String = pctx.type
	if overrides.has("type"):
		type = str(overrides["type"])
	var weapon: String = pctx.weapon
	if overrides.has("weapon"):
		weapon = str(overrides["weapon"])
	var grav: float = pctx.gravity_pull
	if overrides.has("gravity_pull"):
		grav = _num(overrides["gravity_pull"], grav, -10.0, 10.0)
	var id: int = _alloc_slot()
	if id < 0:
		return -1
	var ctx: ProjEffect.Ctx = _init_ctx(id, pspec, cpos, vel, dmg, life, pctx.team, pctx.shooter, pctx.shooter_vessel, effs, size, col, type, weapon, grav, pctx.split_budget, shared)
	shared[0] = int(shared[0]) - 1
	ctx.split_budget = int(shared[0])
	for i in effs.size():
		ctx.effect_idx = i
		(effs[i] as ProjEffect).on_fire(ctx)
	return id

## Adds a gravity well that pulls projectiles and vessels inside it toward its centre.
## Live wells are capped at MAX_WELLS; adding beyond the cap drops the oldest well.
func add_well(pos: Vector2, radius: float, dur: float, pull: float, team: int = -1) -> void:
	if radius <= 0.0 or dur <= 0.0 or pull <= 0.0 or not is_finite(radius) or not is_finite(dur) or not is_finite(pull):
		return
	while _wells.size() >= MAX_WELLS:
		_wells.pop_front()
	_wells.append({"pos": pos, "radius": radius, "dur": dur, "pull": pull, "team": team})
	_well_count = _wells.size()

## Active gravity wells: Array of {pos, radius, dur (seconds left), pull, team}.
func wells() -> Array:
	return _wells

## Registers a hit provider: cb(pos, radius, team) -> Array of {kind: "character", node, pos}.
func register_hit_provider(cb: Callable) -> void:
	if cb.is_valid() and not _hit_providers.has(cb):
		_hit_providers.append(cb)

func unregister_hit_provider(cb: Callable) -> void:
	_hit_providers.erase(cb)

## Removes every live projectile and gravity well.
func clear() -> void:
	while _active.size() > 0:
		_deactivate(_active[_active.size() - 1])
	_order_head = 0
	_order_count = 0
	_wells.clear()
	_well_count = 0
	_cand_ids.clear()

func active_count() -> int:
	return _active.size()

func is_alive(id: int) -> bool:
	return id >= 0 and id < CAPACITY and _slot_index[id] >= 0

## Debug helper: the active projectile ids.
func active_ids() -> PackedInt32Array:
	return _active

func projectile_pos(id: int) -> Vector2:
	if id < 0 or id >= CAPACITY or _slot_index[id] < 0:
		return Vector2.ZERO
	return _pos[id]

func projectile_prev(id: int) -> Vector2:
	if id < 0 or id >= CAPACITY:
		return Vector2.ZERO
	return _prev[id]

func projectile_vel(id: int) -> Vector2:
	if id < 0 or id >= CAPACITY or _slot_index[id] < 0:
		return Vector2.ZERO
	return _vel[id]

func projectile_info(id: int) -> Dictionary:
	if id < 0 or id >= CAPACITY or _slot_index[id] < 0:
		return {}
	var c: ProjEffect.Ctx = _ctx[id]
	return {
		"id": id, "pos": _pos[id], "prev": _prev[id], "vel": _vel[id], "dmg": c.dmg, "life": _life[id],
		"age": _time - _birth[id], "team": c.team, "type": c.type, "size": c.size, "color": c.color,
		"weapon": c.weapon, "gravity_pull": c.gravity_pull, "is_nanite": c.is_nanite,
		"effects": _effects[id],
	}

# --- slot bookkeeping ------------------------------------------------------------------------

func _alloc_slot() -> int:
	if _free_n > 0:
		_free_n -= 1
		return _free[_free_n]
	if _next_id < CAPACITY:
		var id: int = _next_id
		_next_id += 1
		return id
	# Pool is full: recycle the oldest active projectile. The spawn-order ring holds ids from
	# oldest to newest; dead entries are skipped (amortised O(1) per spawn).
	while _order_count > 0:
		var oid: int = _order[_order_head]
		var oser: int = _order_serial[_order_head]
		_order_head += 1
		if _order_head >= CAPACITY:
			_order_head = 0
		_order_count -= 1
		if _slot_index[oid] >= 0 and (_ctx[oid] as ProjEffect.Ctx).serial == oser:
			_deactivate(oid)
			_free_n -= 1
			return oid
	# Fallback (empty ring): scan for the oldest active projectile.
	var best_id: int = -1
	var best_age: float = -1.0
	for i in _active.size():
		var aid: int = _active[i]
		var ag: float = _time - _birth[aid]
		if ag > best_age:
			best_age = ag
			best_id = aid
	if best_id < 0:
		return -1
	_deactivate(best_id)
	_free_n -= 1
	return _free[_free_n]

func _deactivate(id: int) -> void:
	var idx: int = _slot_index[id]
	if idx < 0:
		return
	var last_idx: int = _active.size() - 1
	if idx != last_idx:
		var last_id: int = _active[last_idx]
		_active[idx] = last_id
		_slot_index[last_id] = idx
	_active.resize(last_idx)
	_slot_index[id] = -1
	_free[_free_n] = id
	_free_n += 1

func _init_ctx(id: int, spec: Dictionary, pos: Vector2, vel: Vector2, dmg: float, life: float, team: int, shooter: Node, sv: Vessel, effs: Array, size: float, col: Color, type: String, weapon: String, grav: float, split_budget: int, split_shared: Array = []) -> ProjEffect.Ctx:
	var ctx: ProjEffect.Ctx = _ctx[id]
	if ctx == null:
		ctx = ProjEffect.Ctx.new()
		_ctx[id] = ctx
	if not is_instance_valid(ctx.shooter):
		ctx.shooter = null
	if not is_instance_valid(ctx.shooter_vessel):
		ctx.shooter_vessel = null
	if shooter != null and not is_instance_valid(shooter):
		shooter = null
	if sv != null and not is_instance_valid(sv):
		sv = null
	dmg = dmg if is_finite(dmg) else 0.0
	life = clampf(life if is_finite(life) else 1.0, 0.01, MAX_LIFE)
	pos = pos if (is_finite(pos.x) and is_finite(pos.y)) else Vector2.ZERO
	vel = vel if (is_finite(vel.x) and is_finite(vel.y)) else Vector2.ZERO
	grav = grav if is_finite(grav) else 0.0
	ctx.pid = id
	ctx.pos = pos
	ctx.vel = vel
	ctx.dmg = dmg
	ctx.life = life
	ctx.age = 0.0
	ctx.team = team
	ctx.shooter = shooter
	ctx.shooter_vessel = sv
	ctx.spec = spec
	ctx.projectiles = self
	ctx.hit_set.clear()
	ctx.type = type
	ctx.size = size
	ctx.color = col
	ctx.weapon = weapon
	ctx.gravity_pull = grav
	ctx.effect_idx = -1
	ctx.dead = false
	if split_shared.is_empty():
		ctx.split_shared = [split_budget]
	elif not is_same(split_shared, ctx.split_shared):
		ctx.split_shared = split_shared
	ctx.split_budget = int(ctx.split_shared[0])
	var n: int = effs.size()
	if ctx.pierce_left.size() < n:
		ctx.pierce_left.resize(n)
		ctx.bounce_left.resize(n)
		ctx.hit_triggered.resize(n)
	var has_nanite: bool = false
	var has_step: bool = false
	for i in n:
		var e: ProjEffect = effs[i]
		var et: String = e.type
		if et == "pierce":
			ctx.pierce_left[i] = int(e.params.get("count", 2)) * e.stacks
		else:
			ctx.pierce_left[i] = 0
		if et == "bounce":
			ctx.bounce_left[i] = int(e.params.get("count", 2)) * e.stacks
		else:
			ctx.bounce_left[i] = 0
		ctx.hit_triggered[i] = 0
		if et == "nanite":
			has_nanite = true
		elif et == "homing" or et == "proximity":
			has_step = true
	ctx.is_nanite = has_nanite
	ctx.has_step = has_step
	_serial_next += 1
	ctx.serial = _serial_next
	_effects[id] = effs
	_pos[id] = pos
	_vel[id] = vel
	_life[id] = life
	_birth[id] = _time
	_speed[id] = vel.length()
	_has_step[id] = 1 if has_step else 0
	_team_bit[id] = 0 if (has_nanite or team < 0 or team > 30) else (1 << team)
	_prev[id] = pos
	_size[id] = size
	_color[id] = col
	if _slot_index[id] < 0:
		_slot_index[id] = _active.size()
		_active.append(id)
		_record_spawn(id, ctx.serial)
	return ctx

func _record_spawn(id: int, serial: int) -> void:
	while _order_count >= CAPACITY:
		var hid: int = _order[_order_head]
		var hser: int = _order_serial[_order_head]
		if _slot_index[hid] >= 0 and (_ctx[hid] as ProjEffect.Ctx).serial == hser:
			break
		_order_head += 1
		if _order_head >= CAPACITY:
			_order_head = 0
		_order_count -= 1
	if _order_count >= CAPACITY:
		_order_head += 1
		if _order_head >= CAPACITY:
			_order_head = 0
		_order_count -= 1
	var pos: int = _order_head + _order_count
	if pos >= CAPACITY:
		pos -= CAPACITY
	_order[pos] = id
	_order_serial[pos] = serial
	_order_count += 1

func _resolve_shooter_vessel(shooter: Node) -> Vessel:
	if shooter == null or not is_instance_valid(shooter):
		return null
	if shooter is Vessel:
		return shooter as Vessel
	var vv: Variant = shooter.get("vessel")
	if vv is Vessel and is_instance_valid(vv):
		return vv as Vessel
	var par: Node = shooter.get_parent()
	if par is Vessel:
		return par as Vessel
	return null

func _infer_team(shooter: Node, sv: Vessel) -> int:
	if sv != null:
		return sv.team
	if shooter != null and is_instance_valid(shooter):
		var tv: Variant = shooter.get("team")
		if tv is int:
			return tv
		if tv is float:
			return int(tv)
	return C.TEAM_NEUTRAL

func _spec_color(v: Variant) -> Color:
	if v is Color:
		return v
	if v is Array:
		var arr: Array = v
		if arr.size() >= 3:
			return Color(float(arr[0]), float(arr[1]), float(arr[2]), 1.0)
	return Color(1.0, 0.85, 0.5, 1.0)

# --- simulation ------------------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	_time += delta
	_target_cache.clear()
	var wv: Variant = Game.world
	if wv != null and is_instance_valid(wv) and wv.has_method("terrain_ray"):
		_terrain_world = wv as Node
	else:
		_terrain_world = null
	_rebuild_vessel_hash()
	if _well_count > 0:
		_update_wells(delta)
	var i: int = _active.size() - 1
	while i >= 0:
		var pid: int = _active[i]
		i -= 1
		var p: Vector2 = _pos[pid]
		_prev[pid] = p
		var life0: float = _life[pid]
		var life: float = life0 - delta
		_life[pid] = life
		if _has_step[pid] != 0 or _well_count > 0:
			if not _apply_hooks_wells(pid, delta):
				continue
		var sp: float = _speed[pid]
		if sp > 0.0001:
			var vel: Vector2 = _vel[pid]
			var move_dt: float = life0 if life0 < delta else delta
			if move_dt > 0.0001:
				var end: Vector2 = p + vel * move_dt
				var hit: Dictionary = _no_hit
				if _terrain_world != null or not _hit_providers.is_empty():
					hit = _find_hit(_ctx[pid], p, end, Vector2(vel.x / sp, vel.y / sp))
				elif _hash_count != 0:
					# Inlined fast reject: skip the vessel test completely when the world has no
					# vessel this projectile's team can hit; otherwise only call _find_hit when the
					# step's hash bucket may contain a hittable team (or crosses into another cell).
					var tbit: int = _team_bit[pid]
					if tbit == 0 or (_hash_hostile_all & tbit) != 0:
						if not ((p.x < _vb_min.x and end.x < _vb_min.x) or (p.x > _vb_max.x and end.x > _vb_max.x) or (p.y < _vb_min.y and end.y < _vb_min.y) or (p.y > _vb_max.y and end.y > _vb_max.y)):
							var s_cx: int = floori(p.x * INV_CELL)
							var s_cy: int = floori(p.y * INV_CELL)
							var bx0: float = float(s_cx) * HASH_CELL
							var by0: float = float(s_cy) * HASH_CELL
							if end.x >= bx0 and end.x < bx0 + HASH_CELL and end.y >= by0 and end.y < by0 + HASH_CELL:
								var cell_mask: int = int(_hash_mask.get((s_cx << 16) + (s_cy & 0xFFFF), 0))
								if cell_mask != 0 and (tbit == 0 or (cell_mask & tbit) != 0):
									hit = _find_hit(_ctx[pid], p, end, Vector2(vel.x / sp, vel.y / sp))
							else:
								hit = _find_hit(_ctx[pid], p, end, Vector2(vel.x / sp, vel.y / sp))
				if hit.is_empty():
					_pos[pid] = end
				else:
					if not _resolve_motion(pid, hit, sp * move_dt):
						continue
		if life <= 0.0:
			_sync_ctx(pid)
			_end_projectile(pid, _no_hit)

## Copies the hot packed-array state into the effect context (before effects run).
func _sync_ctx(pid: int) -> ProjEffect.Ctx:
	var ctx: ProjEffect.Ctx = _ctx[pid]
	ctx.pos = _pos[pid]
	ctx.vel = _vel[pid]
	ctx.life = _life[pid]
	ctx.age = _time - _birth[pid]
	return ctx

## Gravity-well bending and on_step hooks (homing, proximity). Returns false when the projectile
## was killed and ended.
func _apply_hooks_wells(pid: int, delta: float) -> bool:
	var ctx: ProjEffect.Ctx = _ctx[pid]
	var pos: Vector2 = _pos[pid]
	var vel: Vector2 = _vel[pid]
	ctx.pos = pos
	ctx.vel = vel
	ctx.life = _life[pid]
	ctx.age = _time - _birth[pid]
	if _well_count > 0 and ctx.gravity_pull != 0.0:
		var wn: int = _wells.size()
		for wi in wn:
			var w: Dictionary = _wells[wi]
			var wp: Vector2 = w["pos"]
			var wr: float = float(w["radius"])
			var dx: float = wp.x - pos.x
			var dy: float = wp.y - pos.y
			if dx * dx + dy * dy <= wr * wr:
				var dl: float = sqrt(dx * dx + dy * dy)
				if dl > 0.0001:
					var acc: float = float(w["pull"]) * ctx.gravity_pull * delta / dl
					vel.x += dx * acc
					vel.y += dy * acc
		ctx.vel = vel
	if ctx.has_step:
		var effs: Array = _effects[pid]
		for j in effs.size():
			ctx.effect_idx = j
			(effs[j] as ProjEffect).on_step(ctx, delta)
		if ctx.dead:
			_end_projectile(pid, _no_hit)
			return false
	_pos[pid] = ctx.pos
	_vel[pid] = ctx.vel
	_speed[pid] = ctx.vel.length()
	return true

## Resolves a hit and keeps travelling through the remaining distance if the projectile survives
## (pierce / bounce). Returns false when the projectile ended.
func _resolve_motion(pid: int, first_hit: Dictionary, remaining: float) -> bool:
	var ctx: ProjEffect.Ctx = _ctx[pid]
	var pos: Vector2 = _pos[pid]
	var vel: Vector2 = _vel[pid]
	var sp: float = _speed[pid]
	ctx.life = _life[pid]
	ctx.age = _time - _birth[pid]
	var hit: Dictionary = first_hit
	var guard: int = 0
	while true:
		guard += 1
		if guard > MAX_HIT_LOOP:
			break
		var hp: Vector2 = hit["pos"]
		var travelled: float = pos.distance_to(hp)
		if travelled > remaining:
			travelled = remaining
		pos = hp
		remaining -= travelled
		ctx.pos = hp
		ctx.vel = vel
		if not _resolve_hit(ctx, hit):
			return false
		pos = ctx.pos
		vel = ctx.vel
		if remaining <= 0.0001:
			break
		var sp2: float = vel.x * vel.x + vel.y * vel.y
		if sp2 <= 0.00000001:
			sp = 0.0
			break
		sp = sqrt(sp2)
		var dirv := Vector2(vel.x / sp, vel.y / sp)
		hit = _find_hit(ctx, pos, pos + dirv * remaining, dirv)
		if hit.is_empty():
			pos += dirv * remaining
			break
	_pos[pid] = pos
	_vel[pid] = vel
	_speed[pid] = sp
	return true

func _update_wells(delta: float) -> void:
	for wi in range(_wells.size() - 1, -1, -1):
		var w: Dictionary = _wells[wi]
		var dur: float = float(w["dur"]) - delta
		w["dur"] = dur
		if dur <= 0.0:
			_wells.remove_at(wi)
			continue
		var wp: Vector2 = w["pos"]
		var wr: float = float(w["radius"])
		var pull: float = float(w["pull"])
		var wr2: float = wr * wr
		for vi in _vessels.size():
			var v: Vessel = _vessels[vi]
			if not is_instance_valid(v):
				continue
			var c: Vector2 = _v_centre[vi]
			var dx: float = wp.x - c.x
			var dy: float = wp.y - c.y
			if dx * dx + dy * dy > wr2 or dx * dx + dy * dy < 0.0001:
				continue
			var fscale: float = clampf(200.0 / maxf(v.mass, 0.001), 0.02, 1.0)
			v.apply_central_force(Vector2(dx, dy).normalized() * pull * fscale)
	_well_count = _wells.size()

# --- spatial hash of vessels -----------------------------------------------------------------

func _on_vessel_structure_changed(vid: int) -> void:
	_geo.erase(vid)

func _rebuild_vessel_hash() -> void:
	_hash.clear()
	_hash_mask.clear()
	_vessels.clear()
	_v_ids.clear()
	_v_centre.clear()
	_v_radius.clear()
	_hash_hostile_all = 0
	if not is_inside_tree():
		_hash_count = 0
		return
	var tree := get_tree()
	if tree == null:
		_hash_count = 0
		return
	var group: Array[Node] = tree.get_nodes_in_group("vessels")
	var part_px: float = float(C.PART)
	var bmin := Vector2(INF, INF)
	var bmax := Vector2(-INF, -INF)
	for n: Node in group:
		if not (n is Vessel):
			continue
		var v: Vessel = n
		if v.design == null or not v.is_inside_tree() or v.is_queued_for_deletion():
			continue
		var vid: int = v.get_instance_id()
		var geo_v: Variant = _geo.get(vid)
		var geo: Vector3
		if geo_v is Vector3:
			geo = geo_v
		else:
			var bounds: Rect2i = v.design.bounds()
			if bounds.size.x <= 0 or bounds.size.y <= 0:
				continue
			var lcx: float = (float(bounds.position.x) + float(bounds.size.x) * 0.5) * part_px
			var lcy: float = (float(bounds.position.y) + float(bounds.size.y) * 0.5) * part_px
			var rr: float = sqrt(float(bounds.size.x * bounds.size.x + bounds.size.y * bounds.size.y)) * part_px * 0.5
			geo = Vector3(lcx, lcy, rr)
			_geo[vid] = geo
			var cb := Callable(self, "_on_vessel_structure_changed").bind(vid)
			if not v.structure_changed.is_connected(cb):
				v.structure_changed.connect(cb)
		var xf: Transform2D = v.global_transform
		var wc: Vector2 = xf * Vector2(geo.x, geo.y)
		var r: float = geo.z
		if wc.x - r < bmin.x:
			bmin.x = wc.x - r
		if wc.y - r < bmin.y:
			bmin.y = wc.y - r
		if wc.x + r > bmax.x:
			bmax.x = wc.x + r
		if wc.y + r > bmax.y:
			bmax.y = wc.y + r
		var idx: int = _vessels.size()
		_vessels.append(v)
		_v_ids.append(vid)
		_v_centre.append(wc)
		_v_radius.append(r)
		var x0: int = floori((wc.x - r) * INV_CELL)
		var x1: int = floori((wc.x + r) * INV_CELL)
		var y0: int = floori((wc.y - r) * INV_CELL)
		var y1: int = floori((wc.y + r) * INV_CELL)
		var vteam: int = v.team
		var hmask: int = _team_hostile[vteam] if (vteam >= 0 and vteam < 8) else 0xFF
		_hash_hostile_all |= hmask
		for cy in range(y0, y1 + 1):
			for cx in range(x0, x1 + 1):
				var key: int = (cx << 16) + (cy & 0xFFFF)
				var arr_v: Variant = _hash.get(key)
				if arr_v == null:
					_hash[key] = [hmask, idx]
					_hash_mask[key] = hmask
				else:
					var bucket: Array = arr_v
					bucket[0] = int(bucket[0]) | hmask
					bucket.append(idx)
					_hash_mask[key] = int(_hash_mask[key]) | hmask
	var nv: int = _vessels.size()
	if nv > 0:
		_vb_min = bmin
		_vb_max = bmax
	if _stamp.size() < nv:
		var old_n: int = _stamp.size()
		_stamp.resize(nv)
		for si in range(old_n, nv):
			_stamp[si] = 0
	_hash_count = _hash.size()
	if _geo.size() > 512:
		for k_v: Variant in _geo.keys():
			if not is_instance_id_valid(int(k_v)):
				_geo.erase(k_v)

## Adds vessels from one hash bucket whose bounding circle overlaps the segment and that the
## projectile is allowed to hit (hostility / shooter / nanite rules). `exclude_id` is the
## shooter vessel's instance id (-1 when none / freed) so a freed shooter is just "not excluded".
func _gather_candidates(arr: Array, start: Vector2, seg2x: float, seg2y: float, l2b: float, is_nanite: bool, pteam: int, exclude_id: int) -> void:
	_stamp_val += 1
	var stamp: int = _stamp_val
	# arr[0] is the hostile-team bitmask of the bucket; vessel indices start at 1.
	for k in range(1, arr.size()):
		var vi: int = int(arr[k])
		if _stamp[vi] == stamp:
			continue
		_stamp[vi] = stamp
		var v: Vessel = _vessels[vi]
		if is_nanite:
			if v.team != pteam:
				if pteam == C.TEAM_NEUTRAL or v.team == C.TEAM_NEUTRAL or C.hostile(pteam, v.team):
					continue
		else:
			if (exclude_id >= 0 and _v_ids[vi] == exclude_id) or v.team == pteam or not C.hostile(pteam, v.team):
				continue
		var vc: Vector2 = _v_centre[vi]
		var vr: float = _v_radius[vi]
		var tc: float = 0.0
		if l2b > 0.0001:
			tc = clampf(((vc.x - start.x) * seg2x + (vc.y - start.y) * seg2y) / l2b, 0.0, 1.0)
		var cpx: float = start.x + seg2x * tc
		var cpy: float = start.y + seg2y * tc
		var ddx: float = cpx - vc.x
		var ddy: float = cpy - vc.y
		var reach: float = vr + 2.0
		if ddx * ddx + ddy * ddy <= reach * reach:
			_cand_ids.append(vi)

## Finds the first hit along start..end. Returns _no_hit or a hit dictionary
## {kind: "vessel" | "tile" | "character", vessel, uid, pos, normal, ...}.
func _find_hit(ctx: ProjEffect.Ctx, start: Vector2, end: Vector2, dirv: Vector2) -> Dictionary:
	var t_limit: float = 1.0
	var alt_hit: Dictionary = _no_hit
	# Shooter vessel id (-1 when it has been freed since firing): only ids are compared, so a
	# freed shooter never reaches a typed Vessel parameter.
	var exclude_id: int = -1
	if is_instance_valid(ctx.shooter_vessel):
		exclude_id = ctx.shooter_vessel.get_instance_id()

	# registered targets (on-foot characters)
	if not _hit_providers.is_empty():
		var seg_half: float = start.distance_to(end) * 0.5 + ctx.size + 32.0
		var mid: Vector2 = (start + end) * 0.5
		var seg: Vector2 = end - start
		var l2: float = seg.length_squared()
		for cb_v: Variant in _hit_providers:
			var cb: Callable = cb_v
			if not cb.is_valid():
				continue
			var res_v: Variant = cb.call(mid, seg_half, ctx.team)
			if not (res_v is Array):
				continue
			for tv: Variant in (res_v as Array):
				if not (tv is Dictionary):
					continue
				var td: Dictionary = tv
				var node_v: Variant = td.get("node", null)
				if node_v != null and node_v == ctx.shooter:
					continue
				var tp_v: Variant = td.get("pos", mid)
				if not (tp_v is Vector2):
					continue
				var tp: Vector2 = tp_v
				var trad: float = float(td.get("radius", 12.0)) + ctx.size * 0.5
				var tt: float = 0.0
				if l2 > 0.0001:
					tt = clampf((tp - start).dot(seg) / l2, 0.0, 1.0)
				var cp: Vector2 = start + seg * tt
				if cp.distance_to(tp) <= trad:
					if alt_hit.is_empty() or tt < t_limit:
						t_limit = tt
						var nrm: Vector2 = cp - tp
						if nrm.length_squared() < 0.0001:
							nrm = -dirv
						nrm = nrm.normalized()
						alt_hit = {"kind": "character", "vessel": null, "uid": 0, "node": node_v, "pos": cp, "normal": nrm}

	# terrain (TileWorld.raycast via the world's terrain_ray helper)
	if _terrain_world != null:
		var tr_v: Variant = _terrain_world.terrain_ray(start, end)
		if tr_v is Dictionary and bool((tr_v as Dictionary).get("hit", false)):
			var tr: Dictionary = tr_v
			var tp2_v: Variant = tr.get("pos", end)
			var tp2: Vector2 = tp2_v if tp2_v is Vector2 else end
			var seg_len: float = maxf(start.distance_to(end), 0.0001)
			var t_t: float = clampf(start.distance_to(tp2) / seg_len, 0.0, 1.0)
			if alt_hit.is_empty() or t_t <= t_limit:
				t_limit = t_t
				var tn_v: Variant = tr.get("normal", -dirv)
				var tn: Vector2 = tn_v if tn_v is Vector2 else -dirv
				if tn.length_squared() < 0.0001:
					tn = -dirv
				alt_hit = {"kind": "tile", "vessel": null, "uid": 0, "pos": tp2, "normal": tn.normalized(), "tile": tr.get("tile", null)}

	# vessels: gather candidates from the spatial hash near the segment
	if _hash_count == 0:
		return alt_hit
	if (start.x < _vb_min.x and end.x < _vb_min.x) or (start.x > _vb_max.x and end.x > _vb_max.x) or (start.y < _vb_min.y and end.y < _vb_min.y) or (start.y > _vb_max.y and end.y > _vb_max.y):
		return alt_hit
	_cand_ids.clear()
	var seg2x: float = end.x - start.x
	var seg2y: float = end.y - start.y
	var l2b: float = seg2x * seg2x + seg2y * seg2y
	var s_cx: int = floori(start.x * INV_CELL)
	var s_cy: int = floori(start.y * INV_CELL)
	var e_cx: int = floori(end.x * INV_CELL)
	var e_cy: int = floori(end.y * INV_CELL)
	if s_cx == e_cx and s_cy == e_cy:
		# Common case: the whole step stays inside one hash cell.
		var arr_s: Variant = _hash.get((s_cx << 16) + (s_cy & 0xFFFF))
		if arr_s == null:
			return alt_hit
		var bucket_s: Array = arr_s
		if not ctx.is_nanite and (int(bucket_s[0]) & (1 << ctx.team)) == 0:
			return alt_hit
		_gather_candidates(bucket_s, start, seg2x, seg2y, l2b, ctx.is_nanite, ctx.team, exclude_id)
	else:
		var min_x: float = minf(start.x, end.x) - 2.0
		var max_x: float = maxf(start.x, end.x) + 2.0
		var min_y: float = minf(start.y, end.y) - 2.0
		var max_y: float = maxf(start.y, end.y) + 2.0
		var cx0: int = floori(min_x * INV_CELL)
		var cx1: int = floori(max_x * INV_CELL)
		var cy0: int = floori(min_y * INV_CELL)
		var cy1: int = floori(max_y * INV_CELL)
		var is_nanite: bool = ctx.is_nanite
		var pteam: int = ctx.team
		for cy in range(cy0, cy1 + 1):
			for cx in range(cx0, cx1 + 1):
				var arr_v2: Variant = _hash.get((cx << 16) + (cy & 0xFFFF))
				if arr_v2 == null:
					continue
				var bucket_m: Array = arr_v2
				if not is_nanite and (int(bucket_m[0]) & (1 << pteam)) == 0:
					continue
				_gather_candidates(bucket_m, start, seg2x, seg2y, l2b, is_nanite, pteam, exclude_id)

	# Exact cell walk (2D DDA in each candidate's local grid): every hull cell the centre line
	# passes through is found, including grazing corners and one-tick hits at 30,000 px/s.
	if not _cand_ids.is_empty():
		var best_hit: Dictionary = {}
		var best_t: float = t_limit
		for ci in _cand_ids.size():
			var vi2: int = _cand_ids[ci]
			var v2: Vessel = _vessels[vi2]
			if v2 == null or not is_instance_valid(v2) or v2.design == null:
				continue
			var vh: Dictionary = _vessel_segment_hit(ctx, v2, start, end)
			if vh.is_empty():
				continue
			var tt: float = float(vh["t"])
			if tt <= best_t + 0.000001 and (best_hit.is_empty() or tt < float(best_hit["t"])):
				best_t = tt
				best_hit = vh
		if not best_hit.is_empty():
			return {"kind": "vessel", "vessel": best_hit["vessel"], "uid": int(best_hit["uid"]), "pos": best_hit["pos"], "normal": best_hit["normal"]}

	return alt_hit

## Walks the grid cells crossed by start..end in the vessel's local frame and returns the first
## alive, not-yet-hit part cell: {vessel, uid, t (0..1 along start..end), pos (world), normal}.
func _vessel_segment_hit(ctx: ProjEffect.Ctx, v: Vessel, start: Vector2, end: Vector2) -> Dictionary:
	var xf: Transform2D = v.global_transform
	var inv: Transform2D = xf.affine_inverse()
	var lp0: Vector2 = inv * start
	var lp1: Vector2 = inv * end
	var d: Vector2 = lp1 - lp0
	var cx: int = floori(lp0.x / PART_PX)
	var cy: int = floori(lp0.y / PART_PX)
	var ex: int = floori(lp1.x / PART_PX)
	var ey: int = floori(lp1.y / PART_PX)
	if absi(ex - cx) > 8000 or absi(ey - cy) > 8000:
		return {}
	var step_x: int = 0
	var step_y: int = 0
	var t_max_x: float = INF
	var t_max_y: float = INF
	var t_delta_x: float = INF
	var t_delta_y: float = INF
	if d.x > 0.0000001:
		step_x = 1
		t_delta_x = PART_PX / d.x
		t_max_x = (float(cx + 1) * PART_PX - lp0.x) / d.x
	elif d.x < -0.0000001:
		step_x = -1
		t_delta_x = -PART_PX / d.x
		t_max_x = (float(cx) * PART_PX - lp0.x) / d.x
	if d.y > 0.0000001:
		step_y = 1
		t_delta_y = PART_PX / d.y
		t_max_y = (float(cy + 1) * PART_PX - lp0.y) / d.y
	elif d.y < -0.0000001:
		step_y = -1
		t_delta_y = -PART_PX / d.y
		t_max_y = (float(cy) * PART_PX - lp0.y) / d.y
	var t_enter: float = 0.0
	var nlx: float = 0.0
	var nly: float = 0.0
	var ld: Vector2 = d
	if ld.length_squared() > 0.0000001:
		ld = ld.normalized()
		nlx = -ld.x
		nly = -ld.y
	var guard: int = 0
	while guard < 4096:
		guard += 1
		var uid: int = v.design.part_at(Vector2i(cx, cy))
		if uid != 0 and float(v.hp.get(uid, 0.0)) > 0.0 and not ctx.was_hit(v, uid):
			var tt: float = clampf(t_enter, 0.0, 1.0)
			var lpos: Vector2 = lp0 + d * tt
			var nl := Vector2(nlx, nly)
			if nl.length_squared() > 0.0001:
				nl = nl.normalized()
			else:
				nl = Vector2.LEFT
			var wn: Vector2 = xf.basis_xform(nl).normalized()
			return {"vessel": v, "uid": uid, "t": tt, "pos": xf * lpos, "normal": wn}
		if cx == ex and cy == ey:
			break
		if t_max_x < t_max_y:
			t_enter = t_max_x
			t_max_x += t_delta_x
			cx += step_x
			nlx = -float(step_x)
			nly = 0.0
		else:
			t_enter = t_max_y
			t_max_y += t_delta_y
			cy += step_y
			nlx = 0.0
			nly = -float(step_y)
		if t_enter > 1.0:
			break
	return {}

func _resolve_hit(ctx: ProjEffect.Ctx, hit: Dictionary) -> bool:
	var kind: String = str(hit.get("kind", ""))
	if kind == "vessel":
		var v: Vessel = hit["vessel"]
		var uid: int = int(hit.get("uid", 0))
		if uid != 0 and v != null and is_instance_valid(v) and not ctx.was_hit(v, uid):
			ctx.mark_hit(v, uid)
			# "emp" damage has no hit-point component: EMP effects disable parts for their own
			# duration (the damage number of an EMP weapon is not a duration in seconds).
			if not ctx.is_nanite and ctx.type != "emp" and v.design != null and v.design.parts.has(uid):
				var hp: Vector2 = hit["pos"]
				v.damage_part(uid, ctx.dmg, ctx.type, hp, Vector2.ZERO, _src_node(ctx))
	elif kind == "character":
		var node_v: Variant = hit.get("node", null)
		if not ctx.is_nanite and node_v != null and is_instance_valid(node_v) and node_v.has_method("take_damage"):
			node_v.take_damage(ctx.dmg, ctx.type, ctx)
	var hpos: Vector2 = hit["pos"]
	var hnorm: Vector2 = hit["normal"]
	Ev.emit("fx_hit", {"pos": hpos, "normal": hnorm, "type": ctx.type, "color": ctx.color})
	var effs: Array = _effects[ctx.pid]
	var survived: bool = false
	for i in effs.size():
		ctx.effect_idx = i
		var eff: ProjEffect = effs[i]
		if ctx.is_nanite and eff.type != "nanite":
			# A nanite projectile repairs and nothing else: no burns, shred, EMP, drain or blasts.
			continue
		if eff.on_hit(ctx, hit):
			survived = true
	if ctx.is_nanite or ctx.dead:
		survived = false
	if survived:
		return true
	_end_projectile(ctx.pid, hit)
	return false

func _end_projectile(pid: int, hit: Dictionary) -> void:
	var ctx: ProjEffect.Ctx = _ctx[pid]
	var effs: Array = _effects[pid]
	if effs != null:
		for i in effs.size():
			ctx.effect_idx = i
			(effs[i] as ProjEffect).on_end(ctx, hit)
	_deactivate(pid)

# --- effect services -------------------------------------------------------------------------

## The shooter node if it still exists (freed shooters become a null damage source).
func _src_node(ctx: ProjEffect.Ctx) -> Node:
	if is_instance_valid(ctx.shooter):
		return ctx.shooter
	return null

## Explosion helper for ctx.explode: damages hostile parts in radius (exact cell overlap, falloff
## 1.0 centre -> 0.4 edge), pushes vessels away, hurts registered characters.
func explode_at(ctx: ProjEffect.Ctx, pos: Vector2, radius: float, dmg: float, dmg_type: String) -> void:
	if ctx.is_nanite or radius <= 0.0 or dmg <= 0.0 or not is_finite(radius) or not is_finite(dmg):
		return
	radius = minf(radius, 2000.0)
	var ex_id: int = -1
	if is_instance_valid(ctx.shooter_vessel):
		ex_id = ctx.shooter_vessel.get_instance_id()
	Ev.emit("fx_explosion", {"pos": pos, "size": radius})
	var parts: Array = collect_parts_near(pos, radius)
	var vessel_fall: Dictionary = {}      # Vessel -> max falloff
	var vessel_dir: Dictionary = {}       # Vessel -> summed push direction
	var src: Node = _src_node(ctx)
	for entry_v: Variant in parts:
		var e: Dictionary = entry_v
		var vv: Variant = e.get("vessel", null)
		if not is_instance_valid(vv) or not (vv is Vessel):
			continue
		var v: Vessel = vv
		if v.get_instance_id() == ex_id or v.design == null:
			continue
		if not C.hostile(ctx.team, v.team):
			continue
		var uid: int = int(e.get("uid", 0))
		if uid == 0 or not v.design.parts.has(uid):
			continue
		var cpos: Vector2 = v.part_world_pos(uid)
		var dist: float = cpos.distance_to(pos)
		var fall: float = 1.0 - 0.6 * clampf(dist / radius, 0.0, 1.0)
		v.damage_part(uid, dmg * fall, dmg_type, cpos, Vector2.ZERO, src)
		var push: Vector2 = cpos - pos
		if push.length_squared() < 0.0001:
			push = v.global_position - pos
		if push.length_squared() < 0.0001:
			push = Vector2.RIGHT
		push = push.normalized()
		var prev_fall: float = float(vessel_fall.get(v, 0.0))
		if fall > prev_fall:
			vessel_fall[v] = fall
		var prev_dir: Vector2 = vessel_dir.get(v, Vector2.ZERO)
		vessel_dir[v] = prev_dir + push * fall
	for vv2: Variant in vessel_fall.keys():
		if not is_instance_valid(vv2) or not (vv2 is Vessel):
			continue
		var v2: Vessel = vv2
		if not v2.is_inside_tree():
			continue
		var dvec: Vector2 = vessel_dir.get(v2, Vector2.RIGHT)
		if dvec.length_squared() < 0.0001:
			dvec = Vector2.RIGHT
		dvec = dvec.normalized()
		var mass: float = maxf(v2.mass, 0.001)
		var fscale: float = clampf(200.0 / mass, 0.02, 1.0)
		v2.apply_central_impulse(dvec * 140.0 * float(vessel_fall[v2]) * fscale * mass)
	if not _hit_providers.is_empty():
		var seen_chars: Dictionary = {}
		for cb_v: Variant in _hit_providers:
			var cb: Callable = cb_v
			if not cb.is_valid():
				continue
			var res_v: Variant = cb.call(pos, radius, ctx.team)
			if not (res_v is Array):
				continue
			for tv: Variant in (res_v as Array):
				if not (tv is Dictionary):
					continue
				var td: Dictionary = tv
				var node_v: Variant = td.get("node", null)
				if node_v == null or not is_instance_valid(node_v) or seen_chars.has(node_v):
					continue
				seen_chars[node_v] = true
				var tp_v: Variant = td.get("pos", pos)
				var tp: Vector2 = tp_v if tp_v is Vector2 else pos
				var dd: float = tp.distance_to(pos)
				if dd > radius:
					continue
				if node_v.has_method("take_damage"):
					var fall3: float = 1.0 - 0.6 * clampf(dd / radius, 0.0, 1.0)
					node_v.take_damage(dmg * fall3, dmg_type, ctx)

## Arc helper for ctx.arc: emits fx_lightning and damages the target dictionary (vessel part
## and/or character node). A plain Vector2 `to` only draws the arc.
func arc_at(ctx: ProjEffect.Ctx, from: Vector2, to: Variant, dmg: float, dmg_type: String) -> void:
	var to_pos: Vector2 = from
	var td: Dictionary = {}
	if to is Vector2:
		to_pos = to
	elif to is Dictionary:
		td = to
		var tv: Variant = td.get("pos", from)
		if tv is Vector2:
			to_pos = tv
	Ev.emit("fx_lightning", {"from": from, "to": to_pos})
	if ctx.is_nanite or dmg <= 0.0 or td.is_empty():
		return
	var vv: Variant = td.get("vessel", null)
	if vv is Vessel and is_instance_valid(vv):
		var v: Vessel = vv
		var uid: int = int(td.get("uid", 0))
		if v.design != null and uid != 0 and v.design.parts.has(uid) and float(v.hp.get(uid, 0.0)) > 0.0:
			v.damage_part(uid, dmg, dmg_type, to_pos, Vector2.ZERO, _src_node(ctx))
	var nv: Variant = td.get("node", null)
	if nv != null and is_instance_valid(nv) and nv.has_method("take_damage"):
		nv.take_damage(dmg, dmg_type, ctx)

## Nearest hostile vessel (by hull distance) or registered character target within range.
## Returns {pos, vel, vessel, node} or {}. Derelicts are never targeted. Results are cached per
## tick for the same (team, shooter, range, 128 px cell) so large homing salvos do not scan the
## vessel list once per projectile.
func find_target_for(ctx: ProjEffect.Ctx, pos: Vector2, range_px: float) -> Dictionary:
	var sid: int = -1
	if is_instance_valid(ctx.shooter_vessel):
		sid = ctx.shooter_vessel.get_instance_id()
	var key: int = hash([ctx.team, sid, int(range_px), floori(pos.x / 128.0), floori(pos.y / 128.0)])
	if _target_cache.has(key):
		var cached: Variant = _target_cache[key]
		return cached if cached is Dictionary else {}
	var best: Dictionary = {}
	var best_d: float = range_px
	for vi in _vessels.size():
		var v: Vessel = _vessels[vi]
		if v == null or not is_instance_valid(v) or v.design == null or v.is_derelict:
			continue
		if sid >= 0 and _v_ids[vi] == sid:
			continue
		if not C.hostile(ctx.team, v.team):
			continue
		var c: Vector2 = _v_centre[vi]
		var r: float = _v_radius[vi]
		var d: float = c.distance_to(pos) - r
		if d < 0.0:
			d = 0.0
		if d > range_px:
			continue
		if best.is_empty() or d < best_d:
			best_d = d
			best = {"pos": c, "vel": v.linear_velocity, "vessel": v, "node": null}
	for cb_v: Variant in _hit_providers:
		var cb: Callable = cb_v
		if not cb.is_valid():
			continue
		var res_v: Variant = cb.call(pos, range_px, ctx.team)
		if not (res_v is Array):
			continue
		for tv: Variant in (res_v as Array):
			if not (tv is Dictionary):
				continue
			var td: Dictionary = tv
			var node_v: Variant = td.get("node", null)
			if node_v != null and node_v == ctx.shooter:
				continue
			var tp_v: Variant = td.get("pos", pos)
			if not (tp_v is Vector2):
				continue
			var tp: Vector2 = tp_v
			var dd: float = tp.distance_to(pos)
			if dd > range_px:
				continue
			if best.is_empty() or dd < best_d:
				best_d = dd
				best = {"pos": tp, "vel": Vector2.ZERO, "vessel": null, "node": node_v}
	_target_cache[key] = best
	return best

## Hostile vessels whose bounding circle overlaps range around pos (excluding `exclude`).
## Derelicts are skipped (they cannot be targeted by chain lightning and similar effects).
func hostile_vessels_within(pos: Vector2, range_px: float, team: int, exclude: Vessel) -> Array:
	var out: Array = []
	var ex_id: int = -1
	if exclude != null and is_instance_valid(exclude):
		ex_id = exclude.get_instance_id()
	for vi in _vessels.size():
		var v: Vessel = _vessels[vi]
		if v == null or not is_instance_valid(v) or v.design == null or v.is_derelict:
			continue
		if ex_id >= 0 and _v_ids[vi] == ex_id:
			continue
		if not C.hostile(team, v.team):
			continue
		var c: Vector2 = _v_centre[vi]
		var r: float = _v_radius[vi]
		if c.distance_to(pos) <= range_px + r:
			out.append(v)
	return out

## Unique parts of any vessel whose cell rectangle is touched by the circle around pos (exact
## cell-vs-circle overlap, no sampling grid). Returns Array of {vessel, uid}.
func collect_parts_near(pos: Vector2, radius: float) -> Array:
	var out: Array = []
	if radius <= 0.0 or _hash.is_empty():
		return out
	var seen: Dictionary = {}              # Vessel -> {uid: true}
	var r2: float = radius * radius
	var cx0: int = floori((pos.x - radius) * INV_CELL)
	var cx1: int = floori((pos.x + radius) * INV_CELL)
	var cy0: int = floori((pos.y - radius) * INV_CELL)
	var cy1: int = floori((pos.y + radius) * INV_CELL)
	_stamp_val += 1
	var stamp: int = _stamp_val
	for cy in range(cy0, cy1 + 1):
		for cx in range(cx0, cx1 + 1):
			var arr_v: Variant = _hash.get((cx << 16) + (cy & 0xFFFF))
			if arr_v == null:
				continue
			var arr: Array = arr_v
			for k in range(1, arr.size()):
				var vi: int = int(arr[k])
				if _stamp[vi] == stamp:
					continue
				_stamp[vi] = stamp
				var v: Vessel = _vessels[vi]
				if v == null or not is_instance_valid(v) or v.design == null:
					continue
				var vc: Vector2 = _v_centre[vi]
				var vr: float = _v_radius[vi]
				var reach: float = radius + vr
				if vc.distance_squared_to(pos) > reach * reach:
					continue
				var inv: Transform2D = v.global_transform.affine_inverse()
				var lc: Vector2 = inv * pos
				var b: Rect2i = v.design.bounds()
				if b.size.x <= 0 or b.size.y <= 0:
					continue
				var min_cx: int = maxi(floori((lc.x - radius) / PART_PX), b.position.x)
				var max_cx: int = mini(floori((lc.x + radius) / PART_PX), b.position.x + b.size.x - 1)
				var min_cy: int = maxi(floori((lc.y - radius) / PART_PX), b.position.y)
				var max_cy: int = mini(floori((lc.y + radius) / PART_PX), b.position.y + b.size.y - 1)
				for gy in range(min_cy, max_cy + 1):
					for gx in range(min_cx, max_cx + 1):
						var uid: int = v.design.part_at(Vector2i(gx, gy))
						if uid == 0 or float(v.hp.get(uid, 0.0)) <= 0.0:
							continue
						var rx0: float = float(gx) * PART_PX
						var ry0: float = float(gy) * PART_PX
						var nx: float = clampf(lc.x, rx0, rx0 + PART_PX)
						var ny: float = clampf(lc.y, ry0, ry0 + PART_PX)
						var ddx: float = lc.x - nx
						var ddy: float = lc.y - ny
						if ddx * ddx + ddy * ddy > r2:
							continue
						if not seen.has(v):
							seen[v] = {}
						var vk: Dictionary = seen[v]
						if vk.has(uid):
							continue
						vk[uid] = true
						out.append({"vessel": v, "uid": uid})
	return out

# --- drawing ---------------------------------------------------------------------------------

func _draw() -> void:
	if _headless or _active.is_empty():
		return
	var frac: float = 1.0 - Engine.get_physics_interpolation_fraction()
	for i in _active.size():
		var id: int = _active[i]
		var p: Vector2 = _pos[id].lerp(_prev[id], frac)
		var col: Color = _color[id]
		var size: float = _size[id]
		var v: Vector2 = _vel[id]
		var sp: float = _speed[id]
		if sp > 1.0:
			var tail: Vector2 = p - v * (size * 3.2 / sp)
			draw_line(tail, p, Color(col.r * 1.9 + 0.25, col.g * 1.9 + 0.25, col.b * 1.9 + 0.25, 0.55), size * 0.9, true)
		draw_circle(p, size * 0.72, Color(col.r * 1.7 + 0.4, col.g * 1.7 + 0.4, col.b * 1.7 + 0.4, 1.0))
