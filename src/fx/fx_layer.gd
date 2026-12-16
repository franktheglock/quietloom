class_name FxLayer
extends Node2D
## Draws one blend layer of the shared FxPool in a single _draw() pass (no node per particle).
## The smoke/debris layer and the additive (fire, sparks, flashes, rings) layer are two instances
## of this class; the additive one also draws the lightning arcs through `extra_target`.

const _NO_TEX := -1

var pool: FxPool = null
var textures: Array[Texture2D] = []
var aspects: PackedFloat32Array = PackedFloat32Array()
var draw_layer_id: int = FxPool.LAYER_ADD
var extra_target: Object = null
var extra_method: StringName = &""

func _init() -> void:
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	# Particles are self-lit: dynamic 2D lights must not re-light them.
	light_mask = 0

func _draw() -> void:
	if pool == null:
		return
	var n: int = pool.active_n
	if n > 0:
		var f: float = clampf(Engine.get_physics_interpolation_fraction(), 0.0, 1.0)
		var inv: float = 1.0 - f
		var act: PackedInt32Array = pool._active
		var lay: PackedByteArray = pool.layer
		var tex_l: PackedByteArray = pool.tex
		var px_l: PackedFloat32Array = pool.px
		var py_l: PackedFloat32Array = pool.py
		var ppx_l: PackedFloat32Array = pool.ppx
		var ppy_l: PackedFloat32Array = pool.ppy
		var age_l: PackedFloat32Array = pool.age
		var life_l: PackedFloat32Array = pool.life
		var s0_l: PackedFloat32Array = pool.s0
		var s1_l: PackedFloat32Array = pool.s1
		var r0_l: PackedFloat32Array = pool.r0
		var g0_l: PackedFloat32Array = pool.g0
		var b0_l: PackedFloat32Array = pool.b0
		var a0_l: PackedFloat32Array = pool.a0
		var r1_l: PackedFloat32Array = pool.r1
		var g1_l: PackedFloat32Array = pool.g1
		var b1_l: PackedFloat32Array = pool.b1
		var a1_l: PackedFloat32Array = pool.a1
		var rot_l: PackedFloat32Array = pool.rot
		var spin_l: PackedFloat32Array = pool.spin
		var ae_l: PackedFloat32Array = pool.alpha_ease
		var want: int = draw_layer_id
		var my_tex: Array[Texture2D] = textures
		var my_asp: PackedFloat32Array = aspects
		var tcount: int = my_tex.size()
		for i in n:
			var s: int = act[i]
			if lay[s] != want:
				continue
			var ti: int = tex_l[s]
			if ti < 0 or ti >= tcount:
				continue
			var txt: Texture2D = my_tex[ti]
			if txt == null:
				continue
			var lt: float = life_l[s]
			var t: float = age_l[s] / lt
			if t > 1.0:
				t = 1.0
			var ae: float = ae_l[s]
			var tk: float = t if ae == 1.0 else pow(t, ae)
			var inv_t: float = 1.0 - t
			var ts: float = 1.0 - inv_t * inv_t
			var sz: float = s0_l[s] + (s1_l[s] - s0_l[s]) * ts
			if sz <= 0.05:
				continue
			var cr: float = r0_l[s] + (r1_l[s] - r0_l[s]) * tk
			var cg: float = g0_l[s] + (g1_l[s] - g0_l[s]) * tk
			var cb: float = b0_l[s] + (b1_l[s] - b0_l[s]) * tk
			var ca: float = a0_l[s] + (a1_l[s] - a0_l[s]) * tk
			var x: float = ppx_l[s] * inv + px_l[s] * f
			var y: float = ppy_l[s] * inv + py_l[s] * f
			var half: float = sz * 0.5
			var hh: float = half * my_asp[ti]
			draw_set_transform(Vector2(x, y), rot_l[s] + spin_l[s] * age_l[s], Vector2.ONE)
			draw_texture_rect(txt, Rect2(-half, -hh, sz, hh * 2.0), false, Color(cr, cg, cb, ca))
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	if extra_target != null:
		extra_target.call(extra_method, self)
