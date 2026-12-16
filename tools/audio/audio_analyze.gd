extends SceneTree
## Audio analysis helper (not part of the bake). Loads every imported WAV, prints duration,
## peak, RMS, DC offset, band energies (below 200 Hz / above 1 kHz) and loop-seam continuity.
##
##   tools\godot.cmd --headless --path . -s tools/audio/audio_analyze.gd            (all files)
##   tools\godot.cmd --headless --path . -s tools/audio/audio_analyze.gd -- laser    (subset)

const MANIFEST := preload("res://tools/audio/audio_manifest.gd")
const DSP := preload("res://tools/audio/audio_dsp.gd")
const EXPECTED_SR := 22050

func _init() -> void:
	var wanted: Array[String] = []
	for a: String in OS.get_cmdline_user_args():
		wanted.append(a)
	var names: Array[String] = MANIFEST.all_file_names()
	var bad: int = 0
	print("%-16s %6s %6s %6s %7s %6s %6s %6s %8s %s" % ["name", "dur", "peak", "rms", "dc", "low%", "mid%", "high%", "seam", "notes"])
	for nm: String in names:
		if not wanted.is_empty() and not wanted.has(nm):
			continue
		var path: String = "res://assets/audio/%s.wav" % nm
		if not ResourceLoader.exists(path):
			print("%-16s MISSING" % nm)
			bad += 1
			continue
		var res: Resource = load(path)
		if not (res is AudioStreamWAV):
			print("%-16s not AudioStreamWAV" % nm)
			bad += 1
			continue
		var w: AudioStreamWAV = res as AudioStreamWAV
		var is_loop: bool = MANIFEST.is_loop_file(nm)
		var notes: PackedStringArray = PackedStringArray()
		if w.format != AudioStreamWAV.FORMAT_16_BITS:
			notes.append("format=%d" % w.format)
		if w.mix_rate != EXPECTED_SR:
			notes.append("rate=%d" % w.mix_rate)
		if w.stereo:
			notes.append("stereo")
		if is_loop and w.loop_mode != AudioStreamWAV.LOOP_FORWARD:
			notes.append("not-looping")
		if not is_loop and w.loop_mode != AudioStreamWAV.LOOP_DISABLED:
			notes.append("loop-flag-on-oneshot")
		var samples: PackedFloat32Array = _decode(w)
		var n: int = samples.size()
		if n == 0:
			print("%-16s EMPTY" % nm)
			bad += 1
			continue
		var peak: float = DSP.peak(samples)
		var rms: float = DSP.rms(samples)
		var mean: float = 0.0
		for i in n:
			mean += samples[i]
		mean /= float(n)
		var total_e: float = 0.0
		for i in n:
			total_e += samples[i] * samples[i]
		var low: PackedFloat32Array = DSP.filter_biquad(samples, "lp", 200.0, 0.707, EXPECTED_SR)
		var high: PackedFloat32Array = DSP.filter_biquad(samples, "hp", 1000.0, 0.707, EXPECTED_SR)
		var e_low: float = _energy(low)
		var e_high: float = _energy(high)
		var low_pct: float = 100.0 * e_low / maxf(total_e, 0.000001)
		var high_pct: float = 100.0 * e_high / maxf(total_e, 0.000001)
		var mid_pct: float = 100.0 - low_pct - high_pct
		var seam: float = 0.0
		if is_loop:
			seam = absf(samples[0] - samples[n - 1])
			# typical adjacent-sample step inside the loop
			var steps: float = 0.0
			var step_n: int = mini(n - 1, 4000)
			for i in step_n:
				steps += absf(samples[i + 1] - samples[i])
			var typical: float = steps / float(maxi(step_n, 1))
			if seam > typical * 12.0 + 0.01:
				notes.append("seam %.4f vs typ %.4f" % [seam, typical])
		else:
			seam = maxf(absf(samples[0]), absf(samples[n - 1]))
			if seam > 0.02:
				notes.append("edge-click %.3f" % seam)
		if peak < 0.3 or peak > 0.995:
			notes.append("peak-out-of-range")
		if absf(mean) > 0.01:
			notes.append("dc")
		if notes.size() > 0:
			bad += 1
		print("%-16s %6.2f %6.3f %6.3f %7.4f %5.1f%% %5.1f%% %5.1f%% %8.4f %s" % [
			nm, float(n) / float(w.mix_rate), peak, rms, mean, low_pct, mid_pct, high_pct, seam, ", ".join(notes)])
	print("analyze: %d flagged of %d" % [bad, names.size() if wanted.is_empty() else wanted.size()])
	quit(0)

func _energy(buf: PackedFloat32Array) -> float:
	var e: float = 0.0
	for i in buf.size():
		e += buf[i] * buf[i]
	return e

func _decode(w: AudioStreamWAV) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	if w.format == AudioStreamWAV.FORMAT_16_BITS:
		var n: int = w.data.size() / 2
		out.resize(n)
		var sp := StreamPeerBuffer.new()
		sp.data_array = w.data
		sp.big_endian = false
		for i in n:
			out[i] = float(sp.get_16()) / 32768.0
	elif w.format == AudioStreamWAV.FORMAT_8_BITS:
		var n8: int = w.data.size()
		out.resize(n8)
		for i in n8:
			out[i] = float(w.data.decode_u8(i) - 128) / 128.0
	return out
