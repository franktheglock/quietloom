class_name AudioDSP
extends RefCounted
## Reusable synthesis helpers for the procedural audio bake pipeline:
## oscillators, wavetables, noise, envelopes, filters, mixing, normalisation and WAV writing.
## Everything works on mono PackedFloat32Array buffers at `sr` Hz (default 22050).

const SR := 22050
const TAU := 6.283185307179586
const RNG := preload("res://tools/audio/audio_rng.gd")

# ---------------------------------------------------------------------------
# Buffers
# ---------------------------------------------------------------------------

static func buffer(sec: float, sr: int = SR) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(maxi(1, int(round(sec * float(sr)))))
	out.fill(0.0)
	return out

static func buffer_samples(n: int) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(maxi(1, n))
	out.fill(0.0)
	return out

static func silence(buf: PackedFloat32Array) -> void:
	for i in buf.size():
		buf[i] = 0.0

# ---------------------------------------------------------------------------
# Noise
# ---------------------------------------------------------------------------

## White noise in [-1, 1). Inlines the RNG for speed; advances rng.state.
static func white(n: int, rng: RNG) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(n)
	var s: int = rng.state
	for i in n:
		s ^= (s << 13) & 0xFFFFFFFF
		s ^= s >> 17
		s ^= (s << 5) & 0xFFFFFFFF
		s &= 0xFFFFFFFF
		out[i] = float(s & 0xFFFFFF) / 8388607.5 - 1.0
	rng.state = s
	return out

## White noise burst with a smooth attack and exponential decay.
static func noise_burst(dur: float, rng: RNG, attack: float, decay_tau: float, sr: int = SR) -> PackedFloat32Array:
	var n: int = maxi(1, int(round(dur * float(sr))))
	var out: PackedFloat32Array = white(n, rng)
	return env_ad(out, attack, decay_tau, sr)

# ---------------------------------------------------------------------------
# Envelopes
# ---------------------------------------------------------------------------

## Multiplies `buf` in place by a smooth attack ramp followed by an exponential decay.
## decay_tau <= 0 keeps the level flat after the attack.
static func env_ad(buf: PackedFloat32Array, attack_s: float, decay_tau: float, sr: int = SR) -> PackedFloat32Array:
	var n: int = buf.size()
	var atk: float = maxf(attack_s * float(sr), 1.0)
	var dk: float = 1.0 if decay_tau <= 0.0 else exp(-1.0 / (decay_tau * float(sr)))
	var env: float = 1.0
	for i in n:
		var a: float = 1.0
		if i < atk:
			var u: float = float(i) / atk
			a = u * u * (3.0 - 2.0 * u)
		buf[i] *= env * a
		env *= dk
	return buf

## Raised-cosine fade in / out at the buffer edges (seconds).
static func fade_edges(buf: PackedFloat32Array, sr: int = SR, fade_in: float = 0.0, fade_out: float = 0.0) -> PackedFloat32Array:
	var n: int = buf.size()
	if fade_in > 0.0:
		var ni: int = mini(int(round(fade_in * float(sr))), n)
		for i in ni:
			var u: float = float(i) / float(ni)
			buf[i] *= 0.5 - 0.5 * cos(PI * u)
	if fade_out > 0.0:
		var no: int = mini(int(round(fade_out * float(sr))), n)
		for i in no:
			var u: float = float(i) / float(no)
			buf[n - 1 - i] *= 0.5 - 0.5 * cos(PI * u)
	return buf

## Amplitude modulation in place: gain * (1 - depth + depth * (0.5 + 0.5 * sin(TAU * rate * t + phase))).
static func tremolo(buf: PackedFloat32Array, rate: float, depth: float, phase: float = 0.0, sr: int = SR) -> PackedFloat32Array:
	var n: int = buf.size()
	var w: float = TAU * rate / float(sr)
	for i in n:
		var m: float = 0.5 + 0.5 * sin(w * float(i) + phase)
		buf[i] *= (1.0 - depth) + depth * m
	return buf

# ---------------------------------------------------------------------------
# Simple oscillators (standalone buffers)
# ---------------------------------------------------------------------------

## Sine (plus optional 2nd/3rd harmonics and 2-op FM) with an exponential pitch glide
## from f0 to f1 over the buffer and an AD envelope. decay_tau <= 0 sustains after attack.
static func make_tone(dur: float, f0: float, f1: float, attack: float, decay_tau: float, sr: int = SR,
		h2: float = 0.0, h3: float = 0.0, fm_ratio: float = 0.0, fm_depth: float = 0.0) -> PackedFloat32Array:
	var n: int = maxi(1, int(round(dur * float(sr))))
	var out := PackedFloat32Array()
	out.resize(n)
	var phase: float = 0.0
	var mphase: float = 0.0
	var k: float = 1.0
	if f0 > 0.0 and f1 > 0.0 and absf(f1 - f0) > 0.0001:
		k = pow(f1 / f0, 1.0 / float(n))
	var f: float = f0
	var w: float = TAU / float(sr)
	var atk_n: float = maxf(attack * float(sr), 1.0)
	var dk: float = 1.0 if decay_tau <= 0.0 else exp(-1.0 / (decay_tau * float(sr)))
	var env: float = 1.0
	var use_fm: bool = fm_depth != 0.0 and fm_ratio != 0.0
	for i in n:
		var s: float = 0.0
		if use_fm:
			mphase += w * f * fm_ratio
			s = sin(phase + fm_depth * sin(mphase))
		else:
			s = sin(phase)
		if h2 != 0.0:
			s += h2 * sin(phase * 2.0)
		if h3 != 0.0:
			s += h3 * sin(phase * 3.0)
		var a: float = 1.0
		if i < atk_n:
			var u: float = float(i) / atk_n
			a = u * u * (3.0 - 2.0 * u)
		out[i] = s * env * a
		env *= dk
		phase += w * f
		f *= k
	return out

# ---------------------------------------------------------------------------
# Band-limited wavetables (fast, alias-free oscillators for music)
# ---------------------------------------------------------------------------

## Builds one cycle of a band-limited waveform from harmonic amplitudes (index 0 = fundamental).
static func make_table(harmonics: PackedFloat32Array, table_size: int = 2048) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(table_size)
	out.fill(0.0)
	var peak: float = 0.0
	for k in table_size:
		var x: float = TAU * float(k) / float(table_size)
		var acc: float = 0.0
		for h in harmonics.size():
			if harmonics[h] != 0.0:
				acc += harmonics[h] * sin(x * float(h + 1))
		out[k] = acc
		peak = maxf(peak, absf(acc))
	if peak > 0.0:
		var inv: float = 1.0 / peak
		for k in table_size:
			out[k] *= inv
	return out

## Adds a decaying wavetable note at a whole-buffer-offset, wrapping around the end of `dst`
## (so the destination is a seamless loop). Envelope: smooth attack, exponential decay, release.
static func add_wt_wrap(dst: PackedFloat32Array, table: PackedFloat32Array, freq: float, start: int,
		dur: float, amp: float, attack: float, decay_tau: float, release: float, sr: int = SR, phase0: float = 0.0) -> void:
	var n: int = dst.size()
	if n <= 0 or freq <= 0.0:
		return
	var ts: int = table.size()
	var tsize: float = float(ts)
	var total: int = maxi(1, int(round(dur * float(sr))))
	var atk_n: int = maxi(1, int(round(attack * float(sr))))
	var rel_n: int = mini(maxi(1, int(round(release * float(sr)))), total)
	var dk: float = 1.0 if decay_tau <= 0.0 else exp(-1.0 / (decay_tau * float(sr)))
	var inc: float = freq * tsize / float(sr)
	var ph: float = phase0 * tsize
	var env: float = 1.0
	var idx: int = posmod(start, n)
	for i in total:
		var a: float = 1.0
		if i < atk_n:
			var u: float = float(i) / float(atk_n)
			a = u * u * (3.0 - 2.0 * u)
		var j: int = total - 1 - i
		if j < rel_n:
			var ur: float = float(j) / float(rel_n)
			a *= 0.5 - 0.5 * cos(PI * ur)
		var i0: int = int(ph)
		var fr: float = ph - float(i0)
		var i1: int = i0 + 1
		if i1 >= ts:
			i1 = 0
		dst[idx] += (table[i0] + (table[i1] - table[i0]) * fr) * env * a * amp
		env *= dk
		ph += inc
		if ph >= tsize:
			ph -= tsize
		idx += 1
		if idx >= n:
			idx = 0

## Adds a sustained, slowly swelling pad note (two detuned oscillators) with raised-cosine
## attack and release, wrapping around the end of `dst`.
static func add_pad_wrap(dst: PackedFloat32Array, table: PackedFloat32Array, freq: float, start: int,
		dur: float, release: float, amp: float, attack: float, detune_cents: float = 5.0, sr: int = SR) -> void:
	var n: int = dst.size()
	if n <= 0 or freq <= 0.0:
		return
	var ts: int = table.size()
	var tsize: float = float(ts)
	var rel_n: int = maxi(1, int(round(release * float(sr))))
	var atk_n: int = maxi(1, int(round(attack * float(sr))))
	var total: int = maxi(1, int(round(dur * float(sr)))) + rel_n
	var atk_fade: int = mini(atk_n, total)
	var d1: float = freq * (1.0 - detune_cents * 0.0005776)
	var d2: float = freq * (1.0 + detune_cents * 0.0005776)
	var inc1: float = d1 * tsize / float(sr)
	var inc2: float = d2 * tsize / float(sr)
	var ph1: float = 0.0
	var ph2: float = tsize * 0.37
	var inv_atk: float = 1.0 / float(maxi(atk_n, 1))
	var inv_rel: float = 1.0 / float(rel_n)
	var idx: int = posmod(start, n)
	for i in total:
		var a: float = 1.0
		if i < atk_fade:
			var u: float = float(i) * inv_atk
			a = 0.5 - 0.5 * cos(PI * u)
		var j: int = total - 1 - i
		if j < rel_n:
			var ur: float = clampf(float(j) * inv_rel, 0.0, 1.0)
			a *= 0.5 - 0.5 * cos(PI * ur)
		var a0: int = int(ph1)
		var f0: float = ph1 - float(a0)
		var b0: int = a0 + 1
		if b0 >= ts:
			b0 = 0
		var a1: int = int(ph2)
		var f1: float = ph2 - float(a1)
		var b1: int = a1 + 1
		if b1 >= ts:
			b1 = 0
		var s: float = (table[a0] + (table[b0] - table[a0]) * f0) + (table[a1] + (table[b1] - table[a1]) * f1)
		dst[idx] += s * 0.5 * a * amp
		ph1 += inc1
		if ph1 >= tsize:
			ph1 -= tsize
		ph2 += inc2
		if ph2 >= tsize:
			ph2 -= tsize
		idx += 1
		if idx >= n:
			idx = 0

# ---------------------------------------------------------------------------
# Filters
# ---------------------------------------------------------------------------

## RBJ biquad coefficients normalised by a0: [b0, b1, b2, a1, a2]. kind: "lp" | "hp" | "bp" | "notch".
static func biquad(kind: String, fc: float, q: float, sr: int = SR) -> PackedFloat64Array:
	var f: float = clampf(fc, 10.0, float(sr) * 0.45)
	var w0: float = TAU * f / float(sr)
	var cw: float = cos(w0)
	var sw: float = sin(w0)
	var alpha: float = sw / (2.0 * maxf(q, 0.05))
	var a0: float = 1.0 + alpha
	var b0: float = 1.0
	var b1: float = 0.0
	var b2: float = 0.0
	match kind:
		"lp":
			b0 = (1.0 - cw) * 0.5
			b1 = 1.0 - cw
			b2 = (1.0 - cw) * 0.5
		"hp":
			b0 = (1.0 + cw) * 0.5
			b1 = -(1.0 + cw)
			b2 = (1.0 + cw) * 0.5
		"bp":
			b0 = alpha
			b1 = 0.0
			b2 = -alpha
		"notch":
			b0 = 1.0
			b1 = -2.0 * cw
			b2 = 1.0
	var out := PackedFloat64Array()
	out.resize(5)
	out[0] = b0 / a0
	out[1] = b1 / a0
	out[2] = b2 / a0
	out[3] = (-2.0 * cw) / a0
	out[4] = (1.0 - alpha) / a0
	return out

## Non-circular biquad (returns a new buffer). Good for one-shot bursts.
static func filter_biquad(src: PackedFloat32Array, kind: String, fc: float, q: float, sr: int = SR) -> PackedFloat32Array:
	var c: PackedFloat64Array = biquad(kind, fc, q, sr)
	return run_biquad(src, c)

static func run_biquad(src: PackedFloat32Array, c: PackedFloat64Array) -> PackedFloat32Array:
	var b0: float = c[0]
	var b1: float = c[1]
	var b2: float = c[2]
	var a1: float = c[3]
	var a2: float = c[4]
	var n: int = src.size()
	var out := PackedFloat32Array()
	out.resize(n)
	var x1: float = 0.0
	var x2: float = 0.0
	var y1: float = 0.0
	var y2: float = 0.0
	for i in n:
		var x: float = src[i]
		var y: float = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
		out[i] = y
		x2 = x1
		x1 = x
		y2 = y1
		y1 = y
	return out

## Circular biquad: runs the filter around the loop `passes` times so the state at the loop
## point is the steady-state state of the periodic signal. Result is exactly periodic.
static func filter_biquad_circular(src: PackedFloat32Array, kind: String, fc: float, q: float, sr: int = SR, passes: int = 2) -> PackedFloat32Array:
	var c: PackedFloat64Array = biquad(kind, fc, q, sr)
	var b0: float = c[0]
	var b1: float = c[1]
	var b2: float = c[2]
	var a1: float = c[3]
	var a2: float = c[4]
	var n: int = src.size()
	var out := PackedFloat32Array()
	out.resize(n)
	var x1: float = 0.0
	var x2: float = 0.0
	var y1: float = 0.0
	var y2: float = 0.0
	for _p in maxi(1, passes):
		for i in n:
			var x: float = src[i]
			var y: float = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
			out[i] = y
			x2 = x1
			x1 = x
			y2 = y1
			y1 = y
	return out

## Chamberlin state-variable filter with an exponential cutoff sweep (fc0 -> fc1).
## Returns a new buffer. mode: "lp" | "bp" | "hp". Keeps cutoff <= 0.2 * sr for stability.
static func svf_sweep(src: PackedFloat32Array, fc0: float, fc1: float, q: float, mode: String = "bp", sr: int = SR) -> PackedFloat32Array:
	var n: int = src.size()
	var out := PackedFloat32Array()
	out.resize(n)
	var damp: float = 1.0 / maxf(q, 0.5)
	var f_lo: float = clampf(fc0, 20.0, float(sr) * 0.2)
	var f_hi: float = clampf(fc1, 20.0, float(sr) * 0.2)
	var k: float = 1.0
	if absf(f_hi - f_lo) > 0.001:
		k = pow(f_hi / f_lo, 1.0 / float(maxi(n, 1)))
	var f: float = f_lo
	var lp: float = 0.0
	var bp: float = 0.0
	var two_pi_sr: float = PI / float(sr)
	for i in n:
		var g: float = 2.0 * sin(f * two_pi_sr)
		var x: float = src[i]
		var hp: float = x - lp - damp * bp
		bp += g * hp
		lp += g * bp
		match mode:
			"lp":
				out[i] = lp
			"hp":
				out[i] = hp
			_:
				out[i] = bp
		f *= k
	return out

## One-pole low-pass, in place (used to darken noise / remove fizz).
static func lowpass_1p(buf: PackedFloat32Array, cutoff: float, sr: int = SR) -> PackedFloat32Array:
	var a: float = exp(-TAU * cutoff / float(sr))
	var y: float = buf[0] if buf.size() > 0 else 0.0
	for i in buf.size():
		y = buf[i] * (1.0 - a) + y * a
		buf[i] = y
	return buf

# ---------------------------------------------------------------------------
# Mixing / dynamics
# ---------------------------------------------------------------------------

## Adds `src` into `dst` starting at sample `start` (non-wrapping; clipped at the end).
static func add_at(dst: PackedFloat32Array, src: PackedFloat32Array, start: int, gain: float = 1.0) -> void:
	var n: int = dst.size()
	var m: int = src.size()
	var j: int = start
	if j < 0:
		return
	var count: int = mini(m, n - j)
	for i in count:
		dst[j + i] += src[i] * gain

## Adds `src` into `dst` starting at sample `start`, wrapping around the end (seamless loops).
static func add_wrapped(dst: PackedFloat32Array, src: PackedFloat32Array, start: int, gain: float = 1.0) -> void:
	var n: int = dst.size()
	if n <= 0:
		return
	var j: int = posmod(start, n)
	for i in src.size():
		dst[j] += src[i] * gain
		j += 1
		if j >= n:
			j = 0

## Element-wise add: dst[i] += src[i] * gain (up to the shorter buffer).
static func mix_into(dst: PackedFloat32Array, src: PackedFloat32Array, gain: float = 1.0) -> void:
	var count: int = mini(dst.size(), src.size())
	for i in count:
		dst[i] += src[i] * gain

## Feedback echo in place: dst[i] += feedback * dst[i - delay]. Leaves a tail if the buffer is long enough.
static func echo_in_place(buf: PackedFloat32Array, delay_samples: int, feedback: float = 0.4) -> void:
	var n: int = buf.size()
	if delay_samples <= 0 or delay_samples >= n:
		return
	for i in range(delay_samples, n):
		buf[i] += buf[i - delay_samples] * feedback

## Gentle tanh saturation, in place. Drive 1.0 is nearly transparent for |x| <= 1.
static func soft_clip(buf: PackedFloat32Array, drive: float = 1.5) -> PackedFloat32Array:
	var norm: float = tanh(drive)
	var inv: float = 1.0 / maxf(norm, 0.0001)
	for i in buf.size():
		buf[i] = tanh(buf[i] * drive) * inv
	return buf

static func remove_dc(buf: PackedFloat32Array) -> PackedFloat32Array:
	var n: int = buf.size()
	if n <= 0:
		return buf
	var sum: float = 0.0
	for i in n:
		sum += buf[i]
	var mean: float = sum / float(n)
	if absf(mean) > 0.000001:
		for i in n:
			buf[i] -= mean
	return buf

static func peak(buf: PackedFloat32Array) -> float:
	var p: float = 0.0
	for i in buf.size():
		var a: float = absf(buf[i])
		if a > p:
			p = a
	return p

static func rms(buf: PackedFloat32Array) -> float:
	var n: int = buf.size()
	if n <= 0:
		return 0.0
	var sum: float = 0.0
	for i in n:
		sum += buf[i] * buf[i]
	return sqrt(sum / float(n))

static func norm_peak(buf: PackedFloat32Array, target: float) -> PackedFloat32Array:
	var p: float = peak(buf)
	if p > 0.000001:
		var g: float = target / p
		for i in buf.size():
			buf[i] *= g
	return buf

## Removes DC, fades the edges (for one-shots) and normalises to `target_peak`.
## Loops should pass fade_in = 0 and fade_out = 0 so the loop stays seamless.
static func finalize(buf: PackedFloat32Array, target_peak: float, sr: int = SR, fade_in: float = 0.002, fade_out: float = 0.015) -> PackedFloat32Array:
	if fade_in > 0.0 or fade_out > 0.0:
		fade_edges(buf, sr, fade_in, fade_out)
	remove_dc(buf)
	return norm_peak(buf, target_peak)

# ---------------------------------------------------------------------------
# WAV writing (16-bit mono PCM, with a `smpl` loop chunk for seamless loops)
# ---------------------------------------------------------------------------

static func write_wav(path: String, samples: PackedFloat32Array, sr: int = SR, loop: bool = false) -> int:
	var n: int = samples.size()
	if n <= 0:
		return 0
	var data := PackedByteArray()
	data.resize(n * 2)
	for i in n:
		var v: float = clampf(samples[i], -1.0, 1.0)
		data.encode_s16(i * 2, int(roundf(v * 32767.0)))
	var smpl_bytes: int = 60 if loop else 0   # "smpl" + size + 52-byte body (36 header + 1 loop of 16)
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		push_error("AudioDSP: cannot write " + path)
		return 0
	f.store_buffer("RIFF".to_ascii_buffer())
	f.store_32(36 + smpl_bytes + data.size())   # file size - 8
	f.store_buffer("WAVE".to_ascii_buffer())
	f.store_buffer("fmt ".to_ascii_buffer())
	f.store_32(16)
	f.store_16(1)                    # PCM
	f.store_16(1)                    # mono
	f.store_32(sr)
	f.store_32(sr * 2)               # byte rate
	f.store_16(2)                    # block align
	f.store_16(16)                   # bits per sample
	f.store_buffer("data".to_ascii_buffer())
	f.store_32(data.size())
	f.store_buffer(data)
	if loop:
		f.store_buffer("smpl".to_ascii_buffer())
		f.store_32(52)
		f.store_32(0)                                  # manufacturer
		f.store_32(0)                                  # product
		f.store_32(int(round(1000000000.0 / float(sr)))) # sample period (ns)
		f.store_32(60)                                 # MIDI unity note
		f.store_32(0)                                  # MIDI pitch fraction
		f.store_32(0)                                  # SMPTE format
		f.store_32(0)                                  # SMPTE offset
		f.store_32(1)                                  # number of loops
		f.store_32(0)                                  # sampler data
		f.store_32(0)                                  # cue point id
		f.store_32(0)                                  # loop type: forward
		f.store_32(0)                                  # loop start (frames)
		f.store_32(n)                                  # loop end (frames, exclusive)
	f.close()
	return n
