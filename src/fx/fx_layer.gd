class_name FxLayer
extends Node2D
## Draws one blend layer of the shared FxPool in a single _draw() pass (no node per particle).
## Batches all particles sharing the same texture into ONE GPU draw call via
## RenderingServer.canvas_item_add_triangle_array (zero draw_set_transform batch breaks).

const _NO_TEX := -1

var pool: FxPool = null
var textures: Array[Texture2D] = []
var aspects: PackedFloat32Array = PackedFloat32Array()
var draw_layer_id: int = FxPool.LAYER_ADD
var extra_target: Object = null
var extra_method: StringName = &""

# Reusable per-texture batch buffers (allocated lazily once, grown as needed).
var _buckets: Array[Array] = []   # Array of PackedInt32Array? No, slot indices per texture
var _pts: PackedVector2Array = PackedVector2Array()
var _cols: PackedColorArray = PackedColorArray()
var _uvs: PackedVector2Array = PackedVector2Array()
var _idx: PackedInt32Array = PackedInt32Array()

func _init() -> void:
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	# Particles are self-lit: dynamic 2D lights must not re-light them.
	light_mask = 0

func _draw() -> void:
	if pool == null:
		return
	var n: int = pool.active_n
	if n > 0:
		var tcount: int = textures.size()
		if _buckets.size() != tcount:
			_buckets.resize(tcount)
			for k in tcount:
				_buckets[k] = []
		else:
			for k in tcount:
				(_buckets[k] as Array).clear()

		var act: PackedInt32Array = pool._active
		var lay: PackedByteArray = pool.layer
		var tex_l: PackedByteArray = pool.tex
		var want: int = draw_layer_id

		# Group active particles of this layer by texture index so every texture is 1 draw call.
		for i in n:
			var s: int = act[i]
			if lay[s] != want:
				continue
			var ti: int = tex_l[s]
			if ti >= 0 and ti < tcount:
				(_buckets[ti] as Array).append(s)

		var f: float = clampf(Engine.get_physics_interpolation_fraction(), 0.0, 1.0)
		var inv: float = 1.0 - f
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
		var my_tex: Array[Texture2D] = textures
		var my_asp: PackedFloat32Array = aspects
		var ci: RID = get_canvas_item()
		var empty_bones := PackedInt32Array()
		var empty_weights := PackedFloat32Array()

		for ti in tcount:
			var bucket: Array = _buckets[ti]
			var bcount: int = bucket.size()
			if bcount == 0:
				continue
			var txt: Texture2D = my_tex[ti]
			if txt == null:
				continue
			var asp: float = my_asp[ti]
			var vcap: int = bcount * 4
			var icap: int = bcount * 6
			if _pts.size() < vcap:
				_pts.resize(vcap)
				_cols.resize(vcap)
				_uvs.resize(vcap)
			if _idx.size() < icap:
				var old_q := _idx.size() / 6
				_idx.resize(icap)
				for q in range(old_q, bcount):
					var v0 := q * 4
					var i0 := q * 6
					_idx[i0] = v0
					_idx[i0 + 1] = v0 + 1
					_idx[i0 + 2] = v0 + 2
					_idx[i0 + 3] = v0
					_idx[i0 + 4] = v0 + 2
					_idx[i0 + 5] = v0 + 3

			var qn: int = 0
			for bi in bcount:
				var s: int = bucket[bi]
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
				var col := Color(
					r0_l[s] + (r1_l[s] - r0_l[s]) * tk,
					g0_l[s] + (g1_l[s] - g0_l[s]) * tk,
					b0_l[s] + (b1_l[s] - b0_l[s]) * tk,
					a0_l[s] + (a1_l[s] - a0_l[s]) * tk
				)
				var x: float = ppx_l[s] * inv + px_l[s] * f
				var y: float = ppy_l[s] * inv + py_l[s] * f
				var hw: float = sz * 0.5
				var hh: float = hw * asp
				var ang: float = rot_l[s] + spin_l[s] * age_l[s]
				var v0: int = qn * 4
				if absf(ang) < 0.0005:
					_pts[v0] = Vector2(x - hw, y - hh)
					_pts[v0 + 1] = Vector2(x + hw, y - hh)
					_pts[v0 + 2] = Vector2(x + hw, y + hh)
					_pts[v0 + 3] = Vector2(x - hw, y + hh)
				else:
					var ca := cos(ang)
					var sa := sin(ang)
					var rx_x := hw * ca
					var rx_y := hw * sa
					var ry_x := -hh * sa
					var ry_y := hh * ca
					_pts[v0] = Vector2(x - rx_x - ry_x, y - rx_y - ry_y)
					_pts[v0 + 1] = Vector2(x + rx_x - ry_x, y + rx_y - ry_y)
					_pts[v0 + 2] = Vector2(x + rx_x + ry_x, y + rx_y + ry_y)
					_pts[v0 + 3] = Vector2(x - rx_x + ry_x, y - rx_y + ry_y)
				_cols[v0] = col
				_cols[v0 + 1] = col
				_cols[v0 + 2] = col
				_cols[v0 + 3] = col
				_uvs[v0] = Vector2(0.0, 0.0)
				_uvs[v0 + 1] = Vector2(1.0, 0.0)
				_uvs[v0 + 2] = Vector2(1.0, 1.0)
				_uvs[v0 + 3] = Vector2(0.0, 1.0)
				qn += 1

			if qn > 0:
				var used_v := qn * 4
				var used_i := qn * 6
				RenderingServer.canvas_item_add_triangle_array(
					ci,
					_idx.slice(0, used_i),
					_pts.slice(0, used_v),
					_cols.slice(0, used_v),
					_uvs.slice(0, used_v),
					empty_bones,
					empty_weights,
					txt.get_rid()
				)
	if extra_target != null:
		extra_target.call(extra_method, self)
