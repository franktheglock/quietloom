extends SceneTree
## Developer helper: renders log-frequency spectrogram PNGs of baked sounds into tests/out/audio/.
## Not part of the bake; used to visually sanity-check the procedural audio (time axis left->right,
## frequency axis bottom 40 Hz -> top 10 kHz, brighter = louder).
##
##   tools\godot.cmd --headless --path . -s tools/audio/audio_spectrogram.gd -- laser explode_l music_space

const SR := 22050
const W := 640
const H := 320
const NFFT := 1024
const F_MIN := 40.0
const F_MAX := 10000.0
const TAU_F := 6.283185307179586

func _init() -> void:
	var wanted: Array[String] = []
	for a: String in OS.get_cmdline_user_args():
		wanted.append(a)
	if wanted.is_empty():
		wanted = ["laser", "explode_l", "music_space", "music_combat"]
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://tests/out/audio"))
	for nm: String in wanted:
		var path: String = "res://assets/audio/%s.wav" % nm
		if not ResourceLoader.exists(path):
			print("spectrogram: missing ", nm)
			continue
		var w: AudioStreamWAV = load(path) as AudioStreamWAV
		var s: PackedFloat32Array = _decode(w)
		var img: Image = _render(s)
		img.save_png("res://tests/out/audio/%s.png" % nm)
		print("spectrogram: wrote tests/out/audio/%s.png (%d samples)" % [nm, s.size()])
	quit(0)

func _decode(w: AudioStreamWAV) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	if w == null:
		return out
	var n: int = w.data.size() / 2
	out.resize(n)
	var sp := StreamPeerBuffer.new()
	sp.data_array = w.data
	sp.big_endian = false
	for i in n:
		out[i] = float(sp.get_16()) / 32768.0
	return out

func _render(s: PackedFloat32Array) -> Image:
	var n: int = s.size()
	var half: int = NFFT >> 1
	var hann := PackedFloat32Array()
	hann.resize(NFFT)
	for i in NFFT:
		hann[i] = 0.5 - 0.5 * cos(TAU_F * float(i) / float(NFFT - 1))
	var cols: Array[PackedFloat32Array] = []
	var max_mag: float = 0.000001
	for x in W:
		var center: int = int(round((float(x) + 0.5) / float(W) * float(n)))
		var start: int = center - half
		var re := PackedFloat32Array()
		var im := PackedFloat32Array()
		re.resize(NFFT)
		im.resize(NFFT)
		im.fill(0.0)
		for i in NFFT:
			var idx: int = start + i
			re[i] = s[idx] * hann[i] if idx >= 0 and idx < n else 0.0
		_fft(re, im)
		var mag := PackedFloat32Array()
		mag.resize(half + 1)
		for k in half + 1:
			mag[k] = sqrt(re[k] * re[k] + im[k] * im[k])
			if mag[k] > max_mag:
				max_mag = mag[k]
		cols.append(mag)
	var img: Image = Image.create(W, H, false, Image.FORMAT_RGB8)
	var max_db: float = 20.0 * log(max_mag + 1e-9) / log(10.0)
	var log_span: float = log(F_MAX / F_MIN) / log(10.0) * 20.0
	for x in W:
		var mag: PackedFloat32Array = cols[x]
		for y in H:
			# y = 0 is the top (high frequency)
			var frac: float = 1.0 - float(y) / float(H - 1)
			var f: float = F_MIN * pow(F_MAX / F_MIN, frac)
			var bin_f: float = f * float(NFFT) / float(SR)
			var b0: int = int(bin_f)
			if b0 >= half:
				b0 = half - 1
			var bf: float = bin_f - float(b0)
			var m: float = mag[b0] + (mag[b0 + 1] - mag[b0]) * bf
			var db: float = 20.0 * log(m + 1e-9) / log(10.0)
			var v: float = clampf(1.0 - (max_db - db) / log_span, 0.0, 1.0)
			v = pow(v, 1.4)
			img.set_pixel(x, y, _heat(v))
	# frequency guide lines: 100 Hz, 200 Hz, 1 kHz, 5 kHz
	for f_mark: float in [100.0, 200.0, 1000.0, 5000.0]:
		var frac: float = log(f_mark / F_MIN) / log(F_MAX / F_MIN)
		var yy: int = H - 1 - int(round(frac * float(H - 1)))
		if yy >= 0 and yy < H:
			for x in range(0, W, 4):
				var c: Color = img.get_pixel(x, yy)
				img.set_pixel(x, yy, Color(minf(c.r + 0.18, 1.0), minf(c.g + 0.18, 1.0), minf(c.b + 0.18, 1.0)))
	return img

func _heat(v: float) -> Color:
	if v < 0.25:
		var u: float = v / 0.25
		return Color(0.02 + 0.02 * u, 0.02 + 0.06 * u, 0.08 + 0.3 * u)
	if v < 0.55:
		var u: float = (v - 0.25) / 0.3
		return Color(0.04 + 0.05 * u, 0.08 + 0.5 * u, 0.38 + 0.3 * u)
	if v < 0.8:
		var u: float = (v - 0.55) / 0.25
		return Color(0.09 + 0.85 * u, 0.58 + 0.26 * u, 0.68 - 0.5 * u)
	var u2: float = (v - 0.8) / 0.2
	return Color(0.94 + 0.06 * u2, 0.84 + 0.16 * u2, 0.18 + 0.82 * u2)

func _fft(re: PackedFloat32Array, im: PackedFloat32Array) -> void:
	var n: int = re.size()
	var j: int = 0
	for i in range(1, n):
		var bit: int = n >> 1
		while (j & bit) != 0:
			j ^= bit
			bit >>= 1
		j ^= bit
		if i < j:
			var tr: float = re[i]
			re[i] = re[j]
			re[j] = tr
			var ti: float = im[i]
			im[i] = im[j]
			im[j] = ti
	var length: int = 2
	while length <= n:
		var ang: float = -TAU_F / float(length)
		var wr: float = cos(ang)
		var wi: float = sin(ang)
		var half_len: int = length >> 1
		for i in range(0, n, length):
			var cr: float = 1.0
			var ci: float = 0.0
			for k in half_len:
				var ur: float = re[i + k]
				var ui: float = im[i + k]
				var vr: float = re[i + k + half_len] * cr - im[i + k + half_len] * ci
				var vi: float = re[i + k + half_len] * ci + im[i + k + half_len] * cr
				re[i + k] = ur + vr
				im[i + k] = ui + vi
				re[i + k + half_len] = ur - vr
				im[i + k + half_len] = ui - vi
				var ncr: float = cr * wr - ci * wi
				ci = cr * wi + ci * wr
				cr = ncr
		length <<= 1
