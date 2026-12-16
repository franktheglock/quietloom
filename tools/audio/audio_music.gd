class_name AudioMusicBake
extends RefCounted
## Adaptive music loops. Every track is 32 s, 22050 Hz, 90 BPM, 12 bars of 4/4 (128 beats:
## 3 phrases of 4 bars), in D minor, sharing one 12-bar chord cycle:
##   Dm(add9) | Bbmaj7 | Fmaj7 | Cadd9 | Gm7 | Am7        (two bars each)
## The tracks are built to layer:
##   menu   - slow theme: soft pad, sub, half-time melody with gentle echoes
##   space  - sparse pad + sub drone + occasional pentatonic plucks with dotted-eighth echo
##   planet - warmer pad + gentle mallet pulse + warm bass
##   combat - driving eighth-note bass, stabs, kick / snare / hats (sits on top of space's harmony)
## All events are written with wrap-around mixing, so every loop is mathematically seamless.

const DSP := preload("res://tools/audio/audio_dsp.gd")
const RNG := preload("res://tools/audio/audio_rng.gd")

const SR := 22050
const BPM := 90.0
const BEAT_SAMPLES := 14700          # 22050 * 60 / 90, exact
const BAR_BEATS := 4
const BARS := 12
const SEG_BEATS := 8                 # two bars per chord
const SEGMENTS := 6
const TOTAL_SAMPLES := BEAT_SAMPLES * BAR_BEATS * BARS   # 705600 = 32 s
const BEAT_S := 60.0 / BPM

const ROOTS := [38, 34, 41, 36, 43, 45]                  # D2 Bb1 F2 C2 G2 A2
const PAD_VOICINGS := [
	[50, 57, 65, 76],   # Dm(add9): D3 A3 F4 E5
	[46, 53, 62, 69],   # Bbmaj7:   Bb2 F3 D4 A4
	[53, 60, 64, 69],   # Fmaj7:    F3 C4 E4 A4
	[48, 55, 64, 74],   # Cadd9:    C3 G3 E4 D5
	[43, 50, 58, 65],   # Gm7:      G2 D3 Bb3 F4
	[45, 52, 60, 67],   # Am7:      A2 E3 C4 G4
]
const ARP_POOLS := [
	[62, 65, 69, 72, 76, 79, 81, 84],
	[58, 62, 65, 69, 70, 74, 77, 81],
	[60, 64, 65, 69, 72, 76, 77, 81],
	[60, 62, 64, 67, 69, 72, 74, 76],
	[55, 58, 62, 65, 67, 70, 74, 77],
	[57, 60, 64, 67, 69, 72, 76, 79],
]

static func generate_all() -> Dictionary:
	var out: Dictionary = {}
	out["music_menu"] = music_menu()
	out["music_space"] = music_space()
	out["music_planet"] = music_planet()
	out["music_combat"] = music_combat()
	return out

static func _hz(midi: float) -> float:
	return 440.0 * pow(2.0, (midi - 69.0) / 12.0)

## Beat position -> sample index (rounded).
static func _bs(beat: float) -> int:
	return int(round(beat * float(BEAT_SAMPLES)))

static func _table(harmonics: Array) -> PackedFloat32Array:
	var h: PackedFloat32Array = PackedFloat32Array()
	for v: float in harmonics:
		h.append(v)
	return DSP.make_table(h, 2048)

static func _add_pad_chords(dst: PackedFloat32Array, table: PackedFloat32Array, amp: float, attack: float, release: float, detune: float) -> void:
	var dur_s: float = float(SEG_BEATS) * BEAT_S
	for seg in SEGMENTS:
		var start: int = _bs(float(seg * SEG_BEATS))
		var voicing: Array = PAD_VOICINGS[seg]
		for m: int in voicing:
			DSP.add_pad_wrap(dst, table, _hz(float(m)), start, dur_s, release, amp, attack, detune, SR)

# ===========================================================================
# Space: sparse pad, sub drone, occasional plucks with dotted-eighth echo
# ===========================================================================

static func music_space() -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer_samples(TOTAL_SAMPLES)
	var pad: PackedFloat32Array = _table([1.0, 0.35, 0.12, 0.05])
	var sub: PackedFloat32Array = _table([1.0, 0.15])
	var pluck: PackedFloat32Array = _table([1.0, 0.45, 0.2, 0.1, 0.04])
	_add_pad_chords(b, pad, 0.15, 1.4, 2.0, 5.0)
	for seg in SEGMENTS:
		DSP.add_pad_wrap(b, sub, _hz(float(ROOTS[seg])), _bs(float(seg * SEG_BEATS)), float(SEG_BEATS) * BEAT_S, 1.5, 0.2, 0.9, 0.0, SR)
	var rng: RNG = RNG.new(1201)
	# two plucks per chord segment: [beat inside the 8-beat segment, index into the chord pool]
	var pattern: Array = [
		[0.5, 4], [3.0, 2],
		[1.5, 3], [4.0, 5],
		[1.3, 2], [4.5, 6],
		[1.0, 4], [4.5, 7],
		[0.5, 1], [3.5, 5],
		[1.0, 3], [4.0, 6],
	]
	for k in pattern.size():
		var seg: int = k >> 1
		var beat_in_seg: float = float(pattern[k][0]) + rng.range_f(-0.08, 0.08)
		var pool: Array = ARP_POOLS[seg]
		var m: int = int(pool[int(pattern[k][1]) % pool.size()])
		var start: int = _bs(float(seg * SEG_BEATS) + beat_in_seg)
		var amp: float = rng.range_f(0.16, 0.22)
		var f: float = _hz(float(m))
		DSP.add_wt_wrap(b, pluck, f, start, 2.2, amp, 0.004, 0.55, 0.5, SR)
		DSP.add_wt_wrap(b, pluck, f, start + _bs(0.75), 2.0, amp * 0.38, 0.004, 0.5, 0.4, SR)
		DSP.add_wt_wrap(b, pluck, f, start + _bs(1.5), 1.8, amp * 0.14, 0.004, 0.45, 0.4, SR)
	return DSP.finalize(b, 0.62, SR, 0.0, 0.0)

# ===========================================================================
# Planet: warmer pad, gentle mallet pulse, warm bass
# ===========================================================================

static func music_planet() -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer_samples(TOTAL_SAMPLES)
	var pad: PackedFloat32Array = _table([1.0, 0.5, 0.25, 0.12, 0.05, 0.02])
	var bass: PackedFloat32Array = _table([1.0, 0.45, 0.15])
	var mallet: PackedFloat32Array = _table([1.0, 0.22, 0.06])
	var sub: PackedFloat32Array = _table([1.0, 0.15])
	_add_pad_chords(b, pad, 0.115, 0.9, 1.5, 7.0)
	var rng: RNG = RNG.new(1301)
	# warm bass: root on beats 1 and 3 of each bar, soft pickup on beat 4-and-a-half
	for seg in SEGMENTS:
		var root_m: int = int(ROOTS[seg])
		var root_f: float = _hz(float(root_m))
		var seg_beat: float = float(seg * SEG_BEATS)
		for beat_i in 4:
			var bb: float = float(beat_i * 2)
			var start: int = _bs(seg_beat + bb)
			var amp: float = 0.26 if beat_i % 2 == 0 else 0.2
			DSP.add_wt_wrap(b, bass, root_f, start, 1.7, amp, 0.006, 0.55, 0.5, SR)
			DSP.add_wt_wrap(b, sub, root_f * 0.5, start, 1.7, amp * 0.34, 0.01, 0.6, 0.5, SR)
		DSP.add_wt_wrap(b, bass, root_f * 1.5, _bs(seg_beat + 7.0), 0.8, 0.13, 0.006, 0.3, 0.3, SR)
	# gentle pulse: soft mallet arpeggio in eighths with rests, plus a quiet eighth echo
	var arp_pattern: Array = [0, -1, 2, 1, -1, 3, 2, -1, 0, 2, -1, 4, 3, -1, 2, 1]
	for seg in SEGMENTS:
		var pool: Array = ARP_POOLS[seg]
		for step in 16:
			var idx: int = int(arp_pattern[step])
			if idx < 0:
				continue
			var m: int = int(pool[idx % pool.size()]) + 12
			if m > 84:
				m -= 12
			var start: int = _bs(float(seg * SEG_BEATS) + float(step) * 0.5 + rng.range_f(-0.02, 0.02))
			var amp: float = (0.145 if step % 4 == 0 else 0.1) * rng.range_f(0.9, 1.08)
			var f: float = _hz(float(m))
			DSP.add_wt_wrap(b, mallet, f, start, 0.9, amp, 0.003, 0.22, 0.3, SR)
			DSP.add_wt_wrap(b, mallet, f, start + _bs(0.5), 0.8, amp * 0.3, 0.003, 0.2, 0.3, SR)
	# soft brushed tick on beats 2 and 4
	var tick: PackedFloat32Array = DSP.filter_biquad(DSP.noise_burst(0.06, rng, 0.001, 0.014, SR), "bp", 5200.0, 1.0, SR)
	DSP.norm_peak(tick, 1.0)
	for beat in range(1, BARS * BAR_BEATS, 2):
		DSP.add_wrapped(b, tick, _bs(float(beat)), 0.1)
	return DSP.finalize(b, 0.68, SR, 0.0, 0.0)

# ===========================================================================
# Combat: driving bass, stabs, kick / snare / hats (layered over the space pad)
# ===========================================================================

static func _make_kick() -> PackedFloat32Array:
	var k: PackedFloat32Array = DSP.buffer(0.34)
	DSP.add_at(k, DSP.make_tone(0.32, 155.0, 46.0, 0.002, 0.095, SR, 0.12), 0, 1.0)
	var click: PackedFloat32Array = DSP.filter_biquad(DSP.noise_burst(0.02, RNG.new(1402), 0.0005, 0.003, SR), "lp", 2500.0, 0.7, SR)
	DSP.add_at(k, click, 0, 0.3)
	DSP.soft_clip(k, 1.4)
	return DSP.norm_peak(k, 1.0)

static func _make_snare(rng: RNG) -> PackedFloat32Array:
	var s: PackedFloat32Array = DSP.buffer(0.28)
	var nz: PackedFloat32Array = DSP.filter_biquad(DSP.noise_burst(0.26, rng, 0.001, 0.065, SR), "bp", 1800.0, 0.7, SR)
	DSP.add_at(s, nz, 0, 1.0)
	DSP.add_at(s, DSP.make_tone(0.18, 200.0, 150.0, 0.001, 0.045, SR, 0.2), 0, 0.5)
	return DSP.norm_peak(s, 1.0)

static func _make_hat(rng: RNG) -> PackedFloat32Array:
	var h: PackedFloat32Array = DSP.filter_biquad(DSP.noise_burst(0.08, rng, 0.0008, 0.013, SR), "hp", 6500.0, 0.7, SR)
	return DSP.norm_peak(h, 1.0)

static func music_combat() -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer_samples(TOTAL_SAMPLES)
	var bass: PackedFloat32Array = _table([1.0, 0.72, 0.5, 0.34, 0.22, 0.14, 0.09, 0.05])
	var sub: PackedFloat32Array = _table([1.0, 0.2])
	var stab: PackedFloat32Array = _table([1.0, 0.5, 0.3, 0.15, 0.08])
	var ost: PackedFloat32Array = _table([1.0, 0.55, 0.3, 0.16, 0.08])
	var rng: RNG = RNG.new(1401)
	# driving eighth-note bass: root, octave, fifth and flat-seven movement in the chord's key
	var bass_pat: Array = [0, 0, 12, 0, 0, 12, 7, 10, 0, 0, 12, 0, 0, 12, 7, 12]
	var ost_pat: Array = [0, 2, 1, -1, 3, 2, 4, -1, 0, 2, 1, 3, 4, -1, 3, 2]
	var eighth_s: float = 0.5 * BEAT_S
	for seg in SEGMENTS:
		var root_m: int = int(ROOTS[seg])
		var base_beat: float = float(seg * SEG_BEATS)
		var pool: Array = ARP_POOLS[seg]
		for step in 16:
			var semi: int = int(bass_pat[step])
			var f: float = _hz(float(root_m + semi))
			var start: int = _bs(base_beat + float(step) * 0.5)
			var accent: float = 0.24 if step % 4 == 0 else (0.19 if step % 2 == 0 else 0.15)
			DSP.add_wt_wrap(b, bass, f, start, eighth_s * 0.96, accent, 0.003, 0.11, 0.05, SR)
			if step % 4 == 0:
				DSP.add_wt_wrap(b, sub, _hz(float(root_m)), start, eighth_s * 1.6, accent * 0.3, 0.006, 0.18, 0.08, SR)
			# mid-range ostinato pluck (gives the layer its forward motion)
			var oi: int = int(ost_pat[step])
			if oi >= 0:
				var om: int = int(pool[oi % pool.size()]) + 12
				if om > 88:
					om -= 12
				var oamp: float = 0.085 if step % 4 == 0 else 0.06
				DSP.add_wt_wrap(b, ost, _hz(float(om)), start, 0.36, oamp, 0.002, 0.09, 0.08, SR)
		# short chord stabs on off-beats (chord fifth + octave above the bass root)
		var stab_steps: Array = [2, 7, 10, 13] if seg % 2 == 0 else [0, 5, 9, 14]
		for st: int in stab_steps:
			var sf: float = _hz(float(root_m + 24))
			var sstart: int = _bs(base_beat + float(st) * 0.5)
			DSP.add_wt_wrap(b, stab, sf, sstart, 0.42, 0.1, 0.002, 0.1, 0.08, SR)
			DSP.add_wt_wrap(b, stab, sf * 1.4983, sstart, 0.42, 0.065, 0.002, 0.1, 0.08, SR)
	# percussion
	var kick: PackedFloat32Array = _make_kick()
	var snare: PackedFloat32Array = _make_snare(rng)
	var hat: PackedFloat32Array = _make_hat(rng)
	for bar in BARS:
		var bar_beat: float = float(bar * BAR_BEATS)
		DSP.add_wrapped(b, kick, _bs(bar_beat), 0.42)
		DSP.add_wrapped(b, kick, _bs(bar_beat + 2.0), 0.37)
		if bar % 2 == 1:
			DSP.add_wrapped(b, kick, _bs(bar_beat + 3.5), 0.28)
		DSP.add_wrapped(b, snare, _bs(bar_beat + 1.0), 0.36)
		DSP.add_wrapped(b, snare, _bs(bar_beat + 3.0), 0.36)
		for s16 in 16:
			var pos: int = _bs(bar_beat + float(s16) * 0.25)
			var hg: float = 0.13 if s16 % 4 == 2 else (0.08 if s16 % 2 == 0 else 0.055)
			DSP.add_wrapped(b, hat, pos, hg * rng.range_f(0.85, 1.1))
	DSP.soft_clip(b, 1.3)
	return DSP.finalize(b, 0.82, SR, 0.0, 0.0)

# ===========================================================================
# Menu: slow half-time theme - pad, sub, melody with echoes, sparse high bells
# ===========================================================================

static func music_menu() -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer_samples(TOTAL_SAMPLES)
	var pad: PackedFloat32Array = _table([1.0, 0.42, 0.18, 0.07, 0.025])
	var lead: PackedFloat32Array = _table([1.0, 0.28, 0.1, 0.04, 0.015])
	var sub: PackedFloat32Array = _table([1.0, 0.15])
	var pluck: PackedFloat32Array = _table([1.0, 0.4, 0.15, 0.05])
	_add_pad_chords(b, pad, 0.14, 1.3, 2.0, 5.5)
	for seg in SEGMENTS:
		DSP.add_pad_wrap(b, sub, _hz(float(ROOTS[seg])), _bs(float(seg * SEG_BEATS)), float(SEG_BEATS) * BEAT_S, 1.6, 0.19, 0.8, 0.0, SR)
	# melody: [start beat, length in beats, MIDI note]
	var melody: Array = [
		[0.0, 2.0, 69], [2.0, 1.0, 72], [3.0, 1.0, 74], [4.0, 2.5, 76], [6.5, 1.5, 74],
		[8.0, 2.0, 70], [10.0, 1.0, 69], [11.0, 1.0, 65], [12.0, 3.0, 67], [15.0, 1.0, 69],
		[16.0, 2.0, 72], [18.0, 1.0, 76], [19.0, 1.0, 77], [20.0, 2.0, 79], [22.0, 2.0, 76],
		[24.0, 1.5, 74], [25.5, 1.5, 72], [27.0, 1.0, 67], [28.0, 3.0, 69], [31.0, 1.0, 67],
		[32.0, 2.0, 74], [34.0, 1.0, 70], [35.0, 1.0, 74], [36.0, 2.0, 77], [38.0, 2.0, 74],
		[40.0, 2.0, 76], [42.0, 1.0, 72], [43.0, 1.0, 69], [44.0, 2.0, 76], [46.0, 2.0, 74],
	]
	var lead_gain: float = 0.22
	for nt: Array in melody:
		var beat: float = float(nt[0])
		var len_b: float = float(nt[1])
		var f: float = _hz(float(nt[2]))
		var dur_s: float = len_b * BEAT_S
		var tau: float = dur_s * 0.75 + 0.15
		DSP.add_wt_wrap(b, lead, f, _bs(beat), dur_s + 0.55, lead_gain, 0.08, tau, 0.5, SR)
		DSP.add_wt_wrap(b, lead, f, _bs(beat + len_b), dur_s * 0.8 + 0.55, lead_gain * 0.24, 0.08, tau, 0.5, SR)
		DSP.add_wt_wrap(b, lead, f, _bs(beat + len_b * 2.0), dur_s * 0.6 + 0.55, lead_gain * 0.09, 0.08, tau, 0.5, SR)
	# sparse high bell sparkles across the phrases
	var bell_beats: Array = [2.5, 5.0, 1.5, 4.5, 2.0, 5.5]
	for k in SEGMENTS:
		var pool: Array = ARP_POOLS[k]
		var m: int = int(pool[(k * 3) % pool.size()]) + 12
		if m > 86:
			m -= 12
		var beat: float = float(k * SEG_BEATS) + float(bell_beats[k])
		var f: float = _hz(float(m))
		DSP.add_wt_wrap(b, pluck, f, _bs(beat), 1.8, 0.075, 0.004, 0.5, 0.5, SR)
		DSP.add_wt_wrap(b, pluck, f, _bs(beat + 0.75), 1.6, 0.03, 0.004, 0.45, 0.4, SR)
	return DSP.finalize(b, 0.66, SR, 0.0, 0.0)
