extends SceneTree
## Procedural audio bake. Synthesises every sound effect and adaptive music loop in code and
## writes 16-bit mono PCM WAV files to assets/audio/<name>.wav.
##
##   tools\godot.cmd --headless --path . -s tools/bake_audio.gd
##   tools\godot.cmd --headless --path . --import
##
## The output is deterministic (seeded xorshift noise, no wall-clock or system randomness).
## Looping files carry a RIFF `smpl` forward-loop chunk so Godot's WAV importer detects the loop
## automatically. The script also keeps each .import file on uncompressed PCM (compress/mode=0)
## with loop detection enabled; run --import afterwards to (re)import the WAVs.

const MANIFEST := preload("res://tools/audio/audio_manifest.gd")
const DSP := preload("res://tools/audio/audio_dsp.gd")
const SFX_GEN := preload("res://tools/audio/audio_sfx.gd")
const MUSIC_GEN := preload("res://tools/audio/audio_music.gd")

const OUT_DIR := "res://assets/audio"
const SR := 22050

func _init() -> void:
	var t0: int = Time.get_ticks_msec()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	var all: Dictionary = {}
	all.merge(SFX_GEN.generate_all())
	all.merge(MUSIC_GEN.generate_all())
	var names: Array[String] = MANIFEST.all_file_names()
	var problems: int = 0
	var total_samples: int = 0
	var total_bytes: int = 0
	print("Baking %d audio files to %s ..." % [names.size(), OUT_DIR])
	for nm: String in names:
		if not all.has(nm):
			push_error("bake_audio: no generator for '%s'" % nm)
			problems += 1
			continue
		var samples: PackedFloat32Array = all[nm]
		var is_loop: bool = MANIFEST.is_loop_file(nm)
		var path: String = "%s/%s.wav" % [OUT_DIR, nm]
		var n: int = DSP.write_wav(path, samples, SR, is_loop)
		if n <= 0:
			push_error("bake_audio: failed to write %s" % path)
			problems += 1
			continue
		_ensure_import(path)
		total_samples += n
		total_bytes += n * 2
		print("  %-16s %6.2fs  %s  peak=%.2f  rms=%.3f" % [nm, float(n) / float(SR), "loop" if is_loop else "once", DSP.peak(samples), DSP.rms(samples)])
	for nm: String in all:
		if not names.has(nm):
			push_error("bake_audio: generator '%s' is not listed in MANIFEST" % nm)
			problems += 1
	var ms: int = Time.get_ticks_msec() - t0
	print("Baked %d files, %.1f s of audio, %.2f MB PCM, in %.1f s" % [names.size(), float(total_samples) / float(SR), float(total_bytes) / 1048576.0, float(ms) / 1000.0])
	if problems > 0:
		print("bake_audio: %d problem(s)" % problems)
		quit(1)
	else:
		quit(0)

## Keeps the WAV import settings at uncompressed PCM with loop detection from the WAV.
## Writes a minimal .import stub when none exists yet (Godot fills in uid/path on --import).
func _ensure_import(wav_path: String) -> void:
	var imp_path: String = wav_path + ".import"
	if FileAccess.file_exists(imp_path):
		var txt: String = FileAccess.get_file_as_string(imp_path)
		if txt.contains("compress/mode=0") and txt.contains("edit/loop_mode=0"):
			return
		var lines: PackedStringArray = txt.split("\n")
		var out := PackedStringArray()
		var has_compress: bool = false
		var has_loop: bool = false
		for line: String in lines:
			var s: String = line.strip_edges()
			if s.begins_with("compress/mode="):
				out.append("compress/mode=0")
				has_compress = true
			elif s.begins_with("edit/loop_mode="):
				out.append("edit/loop_mode=0")
				has_loop = true
			else:
				out.append(line)
		if not has_compress:
			out.append("compress/mode=0")
		if not has_loop:
			out.append("edit/loop_mode=0")
		var f := FileAccess.open(imp_path, FileAccess.WRITE)
		if f != null:
			f.store_string("\n".join(out))
			f.close()
		return
	var stub := "[remap]\n\nimporter=\"wav\"\ntype=\"AudioStreamWAV\"\n\n[params]\n\ncompress/mode=0\nedit/loop_mode=0\n"
	var f2 := FileAccess.open(imp_path, FileAccess.WRITE)
	if f2 != null:
		f2.store_string(stub)
		f2.close()
