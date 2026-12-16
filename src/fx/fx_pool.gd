class_name FxPool
extends RefCounted
## Flat-array particle pool shared by the Fx drawing layers. One slot per particle (structure of
## arrays): position, previous position, velocity, age, lifetime, start/end size, start/end colour,
## texture id, layer, base rotation, spin, drag and alpha ease. Simulated in physics ticks and drawn
## by the layers at the interpolated position. When the pool is full the oldest slots are recycled
## in ring order (no allocation happens in add() or update()).

const LAYER_SMOKE := 0
const LAYER_ADD := 1

var capacity: int = 0
var active_n: int = 0

# Active slot list (swap-remove) + slot -> index map, and the free-slot stack.
var _active: PackedInt32Array = PackedInt32Array()
var _active_pos: PackedInt32Array = PackedInt32Array()
var _free: PackedInt32Array = PackedInt32Array()
var _free_n: int = 0
var _cursor: int = 0

# Particle data, indexed by slot (0 .. capacity-1).
var px: PackedFloat32Array = PackedFloat32Array()
var py: PackedFloat32Array = PackedFloat32Array()
var ppx: PackedFloat32Array = PackedFloat32Array()
var ppy: PackedFloat32Array = PackedFloat32Array()
var vx: PackedFloat32Array = PackedFloat32Array()
var vy: PackedFloat32Array = PackedFloat32Array()
var age: PackedFloat32Array = PackedFloat32Array()
var life: PackedFloat32Array = PackedFloat32Array()
var s0: PackedFloat32Array = PackedFloat32Array()
var s1: PackedFloat32Array = PackedFloat32Array()
var r0: PackedFloat32Array = PackedFloat32Array()
var g0: PackedFloat32Array = PackedFloat32Array()
var b0: PackedFloat32Array = PackedFloat32Array()
var a0: PackedFloat32Array = PackedFloat32Array()
var r1: PackedFloat32Array = PackedFloat32Array()
var g1: PackedFloat32Array = PackedFloat32Array()
var b1: PackedFloat32Array = PackedFloat32Array()
var a1: PackedFloat32Array = PackedFloat32Array()
var rot: PackedFloat32Array = PackedFloat32Array()
var spin: PackedFloat32Array = PackedFloat32Array()
var drag: PackedFloat32Array = PackedFloat32Array()
var alpha_ease: PackedFloat32Array = PackedFloat32Array()
var tex: PackedByteArray = PackedByteArray()
var layer: PackedByteArray = PackedByteArray()

func _init(cap: int = 0) -> void:
	if cap > 0:
		resize(cap)

## Changes the pool capacity. Live particles are dropped (only happens when the quality preset or
## particle density changes).
func resize(new_cap: int) -> void:
	new_cap = maxi(new_cap, 0)
	if new_cap == capacity:
		return
	capacity = new_cap
	_active.resize(new_cap)
	_active_pos.resize(new_cap)
	_free.resize(new_cap)
	px.resize(new_cap)
	py.resize(new_cap)
	ppx.resize(new_cap)
	ppy.resize(new_cap)
	vx.resize(new_cap)
	vy.resize(new_cap)
	age.resize(new_cap)
	life.resize(new_cap)
	s0.resize(new_cap)
	s1.resize(new_cap)
	r0.resize(new_cap)
	g0.resize(new_cap)
	b0.resize(new_cap)
	a0.resize(new_cap)
	r1.resize(new_cap)
	g1.resize(new_cap)
	b1.resize(new_cap)
	a1.resize(new_cap)
	rot.resize(new_cap)
	spin.resize(new_cap)
	drag.resize(new_cap)
	alpha_ease.resize(new_cap)
	tex.resize(new_cap)
	layer.resize(new_cap)
	clear()

## Kills every live particle. Slots are kept, so the next add() reuses them.
func clear() -> void:
	active_n = 0
	_free_n = capacity
	_cursor = 0
	for i in capacity:
		_free[i] = capacity - 1 - i
		_active_pos[i] = -1
		_active[i] = 0

## Adds one particle and returns its slot (or -1 when the pool has zero capacity).
## `size0`/`size1` are full sprite sizes in px (the texture's longer side); `c0`/`c1` are the
## colours at birth and death. `alpha_ease` > 1 keeps the particle bright longer, < 1 fades early.
func add(layer_id: int, tex_id: int, x: float, y: float, nvx: float, nvy: float, life_s: float, size0: float, size1: float, c0: Color, c1: Color, rot_: float = 0.0, spin_: float = 0.0, drag_: float = 0.0, alpha_ease_: float = 1.0) -> int:
	if capacity <= 0:
		return -1
	if life_s <= 0.0:
		life_s = 0.001
	var s: int
	if _free_n > 0:
		_free_n -= 1
		s = _free[_free_n]
		_active[active_n] = s
		_active_pos[s] = active_n
		active_n += 1
	else:
		# Full: overwrite the next slot in ring order (the oldest allocation).
		s = _cursor
		_cursor += 1
		if _cursor >= capacity:
			_cursor = 0
	px[s] = x
	py[s] = y
	ppx[s] = x
	ppy[s] = y
	vx[s] = nvx
	vy[s] = nvy
	age[s] = 0.0
	life[s] = life_s
	s0[s] = size0
	s1[s] = size1
	r0[s] = c0.r
	g0[s] = c0.g
	b0[s] = c0.b
	a0[s] = c0.a
	r1[s] = c1.r
	g1[s] = c1.g
	b1[s] = c1.b
	a1[s] = c1.a
	rot[s] = rot_
	spin[s] = spin_
	drag[s] = drag_
	alpha_ease[s] = alpha_ease_
	tex[s] = tex_id
	layer[s] = layer_id
	return s

## Advances every live particle by `dt` seconds (drag damped, linear motion, previous position saved
## for draw interpolation) and recycles particles whose lifetime has elapsed.
func update(dt: float) -> void:
	if active_n <= 0 or dt <= 0.0:
		return
	var act: PackedInt32Array = _active
	var apos: PackedInt32Array = _active_pos
	var free_l: PackedInt32Array = _free
	var px_l: PackedFloat32Array = px
	var py_l: PackedFloat32Array = py
	var ppx_l: PackedFloat32Array = ppx
	var ppy_l: PackedFloat32Array = ppy
	var vx_l: PackedFloat32Array = vx
	var vy_l: PackedFloat32Array = vy
	var age_l: PackedFloat32Array = age
	var life_l: PackedFloat32Array = life
	var drag_l: PackedFloat32Array = drag
	var last: int = active_n - 1
	var fn: int = _free_n
	var i: int = last
	while i >= 0:
		var s: int = act[i]
		var a: float = age_l[s] + dt
		if a >= life_l[s]:
			var moved: int = act[last]
			act[i] = moved
			apos[moved] = i
			apos[s] = -1
			last -= 1
			free_l[fn] = s
			fn += 1
		else:
			age_l[s] = a
			var x: float = px_l[s]
			var y: float = py_l[s]
			ppx_l[s] = x
			ppy_l[s] = y
			var d: float = 1.0 - drag_l[s] * dt
			if d < 0.0:
				d = 0.0
			var nvx: float = vx_l[s] * d
			var nvy: float = vy_l[s] * d
			vx_l[s] = nvx
			vy_l[s] = nvy
			px_l[s] = x + nvx * dt
			py_l[s] = y + nvy * dt
		i -= 1
	active_n = last + 1
	_free_n = fn

func live_count() -> int:
	return active_n

## Slot index of the i-th live particle (0 <= i < active_n).
func active_slot(i: int) -> int:
	return _active[i]
