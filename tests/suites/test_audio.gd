extends RefCounted
## Audio suite: every baked WAV exists, loads as a 16-bit mono AudioStreamWAV, is normalised
## (peak 0.3..1.0, no clipping, no DC, not silent), loops are flagged and seamless, spectral
## sanity holds, and the Sfx autoload contract works headless (pool, rate limit, positional
## range/zoom, loop fades, adaptive music crossfades, unknown names, lazy loading).

const SR := 22050
const DIR := "res://assets/audio"

const WEAPONS := ["laser", "cannon", "shotgun", "rail", "missile", "plasma", "arc", "beam", "mine", "torpedo"]
const IMPACTS := ["hit_hull", "hit_shield", "hit_rock", "hit_flesh"]
const EXPLOSIONS := ["explode_s", "explode_m", "explode_l"]
const SHIP := ["thruster", "boost", "alarm", "shield_down", "shield_up", "dock", "undock", "land",
	"takeoff", "warp", "cruise", "overheat", "part_break"]
const ON_FOOT := ["step", "gunshot", "silenced", "melee", "hurt", "death", "grenade", "hack_ok",
	"hack_fail", "door", "breach", "pickup"]
const UI := ["click", "hover", "confirm", "cancel", "error", "toast", "scan", "craft", "place",
	"remove", "build", "credits", "levelup", "save"]
const AMBIENCE := ["amb_space", "amb_planet_wind", "amb_rain", "amb_station"]
const CREATURES := ["creature_a", "creature_b", "creature_c"]
const MUSIC_TRACKS := ["menu", "space", "planet", "combat"]
const SFX_LOOPS := ["thruster", "boost", "alarm", "cruise", "amb_space", "amb_planet_wind",
	"amb_rain", "amb_station"]

func _sfx_names() -> Array[String]:
	var out: Array[String] = []
	for group: Array in [WEAPONS, IMPACTS, EXPLOSIONS, SHIP, ON_FOOT, UI, AMBIENCE, CREATURES]:
		for n: String in group:
			out.append(n)
	return out

func run(t: TestCtx) -> void:
	var sfx_names: Array[String] = _sfx_names()
	var music_files: Array[String] = []
	for tr: String in MUSIC_TRACKS:
		music_files.append("music_" + tr)
	t.eq(sfx_names.size(), 63, "contract lists 63 SFX names")
	var all_names: Array[String] = sfx_names.duplicate()
	all_names.append_array(music_files)
	t.eq(all_names.size(), 67, "67 audio files in total")

	# ------------------------------------------------------------------
	# 1. Baked files: existence, import format, levels, spectra, seams
	# ------------------------------------------------------------------
	print("   ---- baked audio: duration / peak / rms / band energy ----")
	var seen_hashes: Dictionary = {}
	var stats_by_name: Dictionary = {}
	for nm: String in all_names:
		var is_loop: bool = SFX_LOOPS.has(nm) or nm.begins_with("music_")
		stats_by_name[nm] = _verify_file(t, nm, is_loop, seen_hashes)
	# specific duration requirements
	var st_beam: Dictionary = stats_by_name.get("beam", {})
	if not st_beam.is_empty():
		t.approx(float(st_beam["dur"]), 0.4, 0.01, "beam is about 0.4 s")
	for fn: String in music_files:
		var stm: Dictionary = stats_by_name.get(fn, {})
		if not stm.is_empty():
			t.approx(float(stm["dur"]), 32.0, 0.02, "%s is a 32 s loop" % fn)
	for an: String in AMBIENCE:
		var sta: Dictionary = stats_by_name.get(an, {})
		if not sta.is_empty():
			var da: float = float(sta["dur"])
			t.ok(da >= 6.0 and da <= 10.0, "%s lasts 6-10 s (got %.2f)" % [an, da])
	for en: String in EXPLOSIONS:
		var ste: Dictionary = stats_by_name.get(en, {})
		if not ste.is_empty():
			t.ok(float(ste["dur"]) <= 2.05, "%s is at most 2 s" % en)
	# spectral sanity
	t.gt(float(stats_by_name["laser"]["high"]), 50.0, "laser: most energy above 1 kHz")
	t.gt(float(stats_by_name["explode_l"]["low"]), 50.0, "explode_l: most energy below 200 Hz")
	t.gt(float(stats_by_name["explode_m"]["low"]), 40.0, "explode_m: strong sub energy below 200 Hz")
	t.gt(float(stats_by_name["hit_shield"]["high"]), 50.0, "hit_shield: bright energy above 1 kHz")
	t.gt(float(stats_by_name["arc"]["high"]), 50.0, "arc: crackling energy above 1 kHz")
	t.gt(float(stats_by_name["beam"]["high"]), 40.0, "beam: sustained energy above 1 kHz")
	t.gt(float(stats_by_name["thruster"]["low"]), 50.0, "thruster: low rumble below 200 Hz")
	t.gt(float(stats_by_name["laser"]["high"]), float(stats_by_name["cannon"]["high"]) + 40.0,
		"laser and cannon occupy clearly different spectra")

	# ------------------------------------------------------------------
	# 2. Sfx API: play every name (lazy loading)
	# ------------------------------------------------------------------
	Sfx.stop_all()
	for nm: String in sfx_names:
		Sfx.play(nm, 0.6, 1.0)
	t.eq(Sfx.loaded_sound_count(), 63, "calling play() loaded all 63 SFX streams lazily")
	Sfx.stop_all()

	# ------------------------------------------------------------------
	# 3. Rate limit, pitch jitter, SFX bus
	# ------------------------------------------------------------------
	for i in 50:
		Sfx.play("hit_hull", 1.0, 1.0)
	t.eq(Sfx.voice_count(), 2, "50 identical hits in one frame become 2 sounds")
	Sfx.stop_all()
	Sfx.play("laser", 1.0, 1.0)
	Sfx.play("laser", 1.0, 1.0)
	Sfx.play("laser", 1.0, 1.0)
	var lv: Array = Sfx.debug_voices()
	t.eq(lv.size(), 2, "at most two starts per name per frame")
	if lv.size() == 2:
		t.eq(str(lv[0]["bus"]), "SFX", "one-shots play on the SFX bus")
		t.eq(str(lv[1]["bus"]), "SFX", "one-shots play on the SFX bus")
		var p0: float = float(lv[0]["pitch"])
		var p1: float = float(lv[1]["pitch"])
		t.ok(p0 >= 0.939 and p0 <= 1.061, "pitch jitter stays within +-6%% (got %.4f)" % p0)
		t.ok(p1 >= 0.939 and p1 <= 1.061, "pitch jitter stays within +-6%% (got %.4f)" % p1)
		t.ok(absf(p0 - p1) > 0.0001, "repeated sounds get different pitch jitter")

	# ------------------------------------------------------------------
	# 4. Voice pool cap: drop quiet newcomers, steal the quietest when loud
	# ------------------------------------------------------------------
	Sfx.stop_all()
	var shots: Array[String] = []
	for nm: String in sfx_names:
		if not SFX_LOOPS.has(nm):
			shots.append(nm)
	t.ok(shots.size() >= 40, "enough one-shot sounds for the voice cap test")
	for i in 28:
		Sfx.play(shots[i], 0.6, 1.0)
	t.eq(Sfx.voice_count(), 28, "28 one-shots fill the voice pool")
	t.ok(Sfx.debug_voice_names().has(shots[0]), "first pooled voice is playing")
	Sfx.play(shots[28], 0.1, 1.0)
	t.eq(Sfx.voice_count(), 28, "quiet newcomer is dropped when the pool is full")
	t.ok(not Sfx.debug_voice_names().has(shots[28]), "dropped sound is not playing")
	Sfx.play(shots[29], 1.0, 1.0)
	t.eq(Sfx.voice_count(), 28, "loud newcomer steals a voice when the pool is full")
	t.ok(Sfx.debug_voice_names().has(shots[29]), "loud newcomer is playing")
	t.ok(not Sfx.debug_voice_names().has(shots[0]), "the quietest voice was stolen")

	# ------------------------------------------------------------------
	# 5. play_at: camera-relative range (zoom 1 = 2600 px), zoom scaling, no-camera fallback
	# ------------------------------------------------------------------
	Sfx.stop_all()
	var cam := Camera2D.new()
	cam.position = Vector2(1000.0, 1000.0)
	cam.zoom = Vector2(1.0, 1.0)
	Game.camera = cam
	Sfx.play_at("explode_m", Vector2(1400.0, 1000.0), 1.0, 1.0)
	var pv: Array = Sfx.debug_voices()
	t.eq(pv.size(), 1, "play_at near the camera starts a voice")
	if pv.size() == 1:
		t.ok(bool(pv[0]["positional"]), "play_at uses a positional voice")
		t.eq(str(pv[0]["bus"]), "SFX", "positional one-shots are on the SFX bus")
		t.lt(float(pv[0]["volume_db"]), -0.5, "distance attenuates the sound (400 px)")
		var view_w: float = t.tree.root.get_visible_rect().size.x
		t.gt(float(pv[0]["x"]), view_w * 0.5, "a sound to the right of the camera pans right")
	t.ok(str(pv[0]["stream"]) == "explode_m", "positional voice plays the requested sound")
	Sfx.stop_all()
	Sfx.play_at("explode_m", Vector2(1000.0 + 3000.0, 1000.0), 1.0, 1.0)
	t.eq(Sfx.voice_count(), 0, "play_at beyond 2600 px at zoom 1 is skipped")
	Sfx.play_at("hit_hull", Vector2(1000.0 + 2500.0, 1000.0), 1.0, 1.0)
	t.eq(Sfx.voice_count(), 1, "play_at inside 2600 px is audible (2500 px)")
	var edge_v: Array = Sfx.debug_voices()
	if edge_v.size() == 1:
		t.lt(float(edge_v[0]["volume_db"]), -20.0, "a sound near the edge of the range is heavily attenuated")
	Sfx.stop_all()
	cam.zoom = Vector2(0.3, 0.3)
	Sfx.play_at("explode_m", Vector2(1000.0 + 3000.0, 1000.0), 1.0, 1.0)
	var zv: Array = Sfx.debug_voices()
	t.eq(zv.size(), 1, "zoomed out (zoom 0.3): a 3000 px sound is audible")
	if zv.size() == 1:
		t.lt(float(zv[0]["volume_db"]), -1.0, "zoomed-out far sound is attenuated")
	Sfx.stop_all()
	cam.zoom = Vector2(2.6, 2.6)
	Sfx.play_at("explode_m", Vector2(1000.0 + 1200.0, 1000.0), 1.0, 1.0)
	t.eq(Sfx.voice_count(), 0, "zoomed in on foot (zoom 2.6): a 1200 px sound is skipped")
	Sfx.play_at("explode_m", Vector2(1000.0 + 300.0, 1000.0), 1.0, 1.0)
	t.eq(Sfx.voice_count(), 1, "zoomed in on foot: a 300 px sound is audible")
	Sfx.stop_all()
	Game.camera = null
	Sfx.play_at("explode_m", Vector2(99999.0, -99999.0), 1.0, 1.0)
	var nv: Array = Sfx.debug_voices()
	t.eq(nv.size(), 1, "play_at without a camera behaves like play")
	if nv.size() == 1:
		t.ok(not bool(nv[0]["positional"]), "no-camera fallback uses a non-positional voice")
	cam.free()

	# ------------------------------------------------------------------
	# 6. Loops: fade in/out, duplicate calls, live volume
	# ------------------------------------------------------------------
	Sfx.stop_all()
	await t.step(2)
	Sfx.loop("thruster", true, 1.0)
	Sfx.loop("thruster", true, 1.0)
	t.eq(Sfx.loop_player_count(), 1, "calling loop(name, true) twice does not duplicate it")
	t.ok(Sfx.is_loop_on("thruster"), "thruster loop is marked on")
	t.ok(Sfx.is_loop_playing("thruster"), "thruster loop player is playing")
	await t.step(24)
	t.approx(Sfx.loop_gain("thruster"), 1.0, 0.02, "thruster fades in within ~0.25 s")
	Sfx.loop("thruster", true, 0.4)
	await t.step(30)
	t.approx(Sfx.loop_gain("thruster"), 0.4, 0.03, "volume changes apply live while looping")
	Sfx.loop("thruster", false)
	await t.step(30)
	t.approx(Sfx.loop_gain("thruster"), 0.0, 0.001, "thruster fades out")
	t.ok(not Sfx.is_loop_playing("thruster"), "thruster player stops after the fade out")
	# all loop names together
	for ln: String in SFX_LOOPS:
		Sfx.loop(ln, true, 0.7)
	t.eq(Sfx.loop_player_count(), SFX_LOOPS.size(), "all eight named loops exist")
	await t.step(24)
	for ln: String in SFX_LOOPS:
		t.approx(Sfx.loop_gain(ln), 0.7, 0.03, "%s loop reached target volume" % ln)
		Sfx.loop(ln, false)
	await t.step(32)
	for ln: String in SFX_LOOPS:
		t.ok(not Sfx.is_loop_playing(ln) and Sfx.loop_gain(ln) == 0.0, "%s loop stopped after fade out" % ln)
	Sfx.loop("thruster", false)
	t.ok(not Sfx.is_loop_on("thruster"), "loop off state is recorded")

	# ------------------------------------------------------------------
	# 7. Music layers: 2 s crossfades, combat keeps base, menu, off
	# ------------------------------------------------------------------
	Sfx.stop_all()
	await t.step(2)
	Sfx.music("space")
	t.eq(Sfx.music_base(), "space", "music('space') sets the base layer")
	t.ok(Sfx.is_music_playing("space"), "space layer starts playing")
	t.eq(Sfx.music_bus("space"), "Music", "music plays on the Music bus")
	await t.step(60)
	t.ok(Sfx.music_gain("space") > 0.3 and Sfx.music_gain("space") < 0.7, "space is mid fade-in at ~1 s")
	await t.step(70)
	t.approx(Sfx.music_gain("space"), 1.0, 0.02, "space finishes its 2 s fade-in")
	Sfx.music("combat")
	t.eq(Sfx.music_base(), "space", "music('combat') keeps the current base layer")
	t.eq(Sfx.music_gain("combat"), 0.0, "combat layer starts silent")
	await t.step(60)
	t.ok(Sfx.music_gain("combat") > 0.3 and Sfx.music_gain("combat") < 0.7, "combat is mid fade-in at ~1 s")
	t.approx(Sfx.music_gain("space"), 1.0, 0.02, "space stays at full level under combat")
	await t.step(70)
	t.approx(Sfx.music_gain("combat"), 1.0, 0.02, "combat reaches full level")
	t.eq(Sfx.music_bus("combat"), "Music", "combat layer is on the Music bus")
	Sfx.music("planet")
	t.eq(Sfx.music_base(), "planet", "music('planet') switches the base layer")
	t.approx(Sfx.music_gain("planet"), 0.0, 0.001, "planet layer starts silent")
	await t.step(60)
	t.ok(Sfx.music_gain("space") > 0.3 and Sfx.music_gain("space") < 0.7, "space fades out mid crossfade")
	t.ok(Sfx.music_gain("planet") > 0.3 and Sfx.music_gain("planet") < 0.7, "planet fades in mid crossfade")
	t.approx(Sfx.music_gain("combat"), 1.0, 0.02, "combat layer stays on during a base change")
	await t.step(70)
	t.approx(Sfx.music_gain("planet"), 1.0, 0.02, "planet reaches full level")
	t.eq(Sfx.music_gain("space"), 0.0, "space fully faded out")
	t.ok(not Sfx.is_music_playing("space"), "space player stopped after crossfade")
	Sfx.music("")
	t.eq(Sfx.music_base(), "", "music('') clears the base")
	await t.step(130)
	t.eq(Sfx.music_gain("planet"), 0.0, "music('') fades the base out")
	t.eq(Sfx.music_gain("combat"), 0.0, "music('') fades combat out")
	t.ok(not Sfx.is_music_playing("planet") and not Sfx.is_music_playing("combat"), "all music layers stopped")
	Sfx.music("menu")
	t.ok(Sfx.is_music_playing("menu"), "menu theme starts")
	await t.step(130)
	t.approx(Sfx.music_gain("menu"), 1.0, 0.02, "menu theme fades in")
	t.eq(Sfx.music_bus("menu"), "Music", "menu theme is on the Music bus")
	Sfx.music("combat")
	t.eq(Sfx.music_base(), "space", "music('combat') with no base (from menu) starts the space base")
	await t.step(130)
	t.eq(Sfx.music_gain("menu"), 0.0, "menu theme fades out when combat starts")
	t.approx(Sfx.music_gain("space"), 1.0, 0.02, "space base fades in under combat")
	t.approx(Sfx.music_gain("combat"), 1.0, 0.02, "combat layer fades in")
	Sfx.music("")
	await t.step(130)

	# ------------------------------------------------------------------
	# 8. Unknown names, invalid loop/music calls: one warning each, never an error
	# ------------------------------------------------------------------
	Sfx.stop_all()
	var w0: int = Sfx.warning_count()
	Sfx.play("definitely_not_a_sound")
	Sfx.play("definitely_not_a_sound")
	Sfx.play_at("definitely_not_a_sound", Vector2.ZERO)
	Sfx.loop("definitely_not_a_sound", true)
	Sfx.loop("definitely_not_a_sound", false)
	Sfx.music("space_unknown")
	t.eq(Sfx.warning_count(), w0 + 2, "unknown sound and unknown music track warn exactly once each")
	t.eq(Sfx.voice_count(), 0, "unknown sound names start no voice")
	t.eq(Sfx.loop_player_count(), SFX_LOOPS.size(), "unknown loop names create no loop")
	t.eq(Sfx.music_base(), "", "unknown music track is ignored")
	Sfx.loop("laser", true)
	Sfx.loop("laser", true)
	t.eq(Sfx.loop_player_count(), SFX_LOOPS.size(), "a one-shot name is rejected by loop()")
	Sfx.music("space_unknown")
	t.eq(Sfx.warning_count(), w0 + 2, "repeated unknown music track does not warn again")
	Sfx.play("definitely_not_a_sound")
	t.eq(Sfx.warning_count(), w0 + 2, "repeated unknown sound does not warn again")
	# music("combat") with nothing loaded yet starts from a clean state and fades in
	Sfx.music("")
	Sfx.music("menu")
	Sfx.music("")
	await t.step(130)
	t.ok(not Sfx.is_music_playing("menu"), "music('') also fades out a menu layer")

	# ------------------------------------------------------------------
	# 9. Fresh instance: cheap start-up, no eager WAV loading, still safe
	# ------------------------------------------------------------------
	var sfx_script: GDScript = load("res://src/core/sfx.gd")
	var t0: int = Time.get_ticks_msec()
	var fresh: Node = sfx_script.new()
	fresh.name = "SfxProbe"
	t.tree.root.add_child(fresh)
	var startup_ms: int = Time.get_ticks_msec() - t0
	t.ok(startup_ms < 200, "fresh Sfx _ready costs under 200 ms (took %d ms)" % startup_ms)
	t.eq(fresh.loaded_sound_count(), 0, "start-up does not load any WAV")
	fresh.play("click")
	t.eq(fresh.loaded_sound_count(), 1, "first play() loads only that sound")
	fresh.play_at("click", Vector2.ZERO)
	fresh.loop("thruster", true, 0.5)
	fresh.loop("thruster", false)
	fresh.music("menu")
	fresh.music("combat")
	fresh.music("planet")
	fresh.music("")
	fresh.play("missing_probe_sound")
	t.ok(fresh.loaded_sound_count() >= 4, "fresh instance works for every API call in headless mode")
	fresh.stop_all()
	fresh.queue_free()
	await t.step(2)
	t.ok(not is_instance_valid(fresh), "fresh probe instance was freed")
	Sfx.stop_all()
	# Give the audio server thread one mix cycle to release stopped playbacks before the
	# runner quits, so the headless exit is clean (no leaked playback warnings).
	OS.delay_msec(120)
	t.ok(true, "audio suite finished without errors")

# ------------------------------------------------------------------
# Helpers
# ------------------------------------------------------------------

func _verify_file(t: TestCtx, nm: String, is_loop: bool, seen_hashes: Dictionary) -> Dictionary:
	var stats: Dictionary = {}
	var wav_path: String = "%s/%s.wav" % [DIR, nm]
	var exists: bool = FileAccess.file_exists(wav_path)
	t.ok(exists, "%s.wav exists" % nm)
	if not exists:
		return stats
	t.ok(ResourceLoader.exists(wav_path), "%s.wav is importable" % nm)
	var res: Resource = load(wav_path)
	if not (res is AudioStreamWAV):
		t.ok(false, "%s loads as AudioStreamWAV (got %s)" % [nm, str(res)])
		return stats
	var w: AudioStreamWAV = res as AudioStreamWAV
	t.ok(w.data.size() > 0, "%s has non-empty PCM data" % nm)
	t.eq(w.mix_rate, SR, "%s is 22050 Hz" % nm)
	t.ok(not w.stereo, "%s is mono" % nm)
	t.eq(w.format, AudioStreamWAV.FORMAT_16_BITS, "%s is 16-bit PCM" % nm)
	var samples: PackedFloat32Array = _decode(w)
	var n: int = samples.size()
	t.ok(n > 0, "%s decodes to samples" % nm)
	if n <= 0:
		return stats
	var dur: float = float(n) / float(w.mix_rate)
	var peak: float = 0.0
	var sum: float = 0.0
	var sum2: float = 0.0
	var clipped: int = 0
	for i in n:
		var v: float = samples[i]
		var a: float = absf(v)
		if a > peak:
			peak = a
		if a >= 0.999:
			clipped += 1
		sum += v
		sum2 += v * v
	var mean: float = sum / float(n)
	var rms: float = sqrt(sum2 / float(n))
	var e_low: float = _energy(_biquad(samples, true, 200.0, 0.707))
	var e_high: float = _energy(_biquad(samples, false, 1000.0, 0.707))
	var e_all: float = sum2
	var low_pct: float = 100.0 * e_low / maxf(e_all, 0.000001)
	var high_pct: float = 100.0 * e_high / maxf(e_all, 0.000001)
	stats["dur"] = dur
	stats["peak"] = peak
	stats["rms"] = rms
	stats["low"] = low_pct
	stats["high"] = high_pct
	# levels / sanity
	t.ok(peak >= 0.3 and peak <= 1.0, "%s peak %.3f is within 0.3..1.0" % [nm, peak])
	t.ok(rms > 0.03, "%s is not silent (rms %.3f)" % [nm, rms])
	t.eq(clipped, 0, "%s has no clipped samples" % nm)
	t.ok(absf(mean) < 0.01, "%s has no DC offset (%.4f)" % [nm, mean])
	t.ok(dur >= 0.04 and dur <= 32.02, "%s duration %.2f s is sane" % [nm, dur])
	# loop flags / edges
	if is_loop:
		t.eq(w.loop_mode, AudioStreamWAV.LOOP_FORWARD, "%s is marked as a forward loop" % nm)
		t.eq(w.loop_begin, 0, "%s loop starts at 0" % nm)
		t.eq(w.loop_end, n, "%s loop covers the whole file" % nm)
		var seam: float = absf(samples[0] - samples[n - 1])
		var local_sq: float = 0.0
		var local_n: int = 0
		var edge: int = mini(128, n - 1)
		for i in edge:
			var d1: float = samples[i + 1] - samples[i]
			local_sq += d1 * d1
			var j: int = n - 1 - i
			var d2: float = samples[j] - samples[j - 1]
			local_sq += d2 * d2
			local_n += 2
		var local_step: float = sqrt(local_sq / float(maxi(local_n, 1)))
		t.ok(seam <= local_step * 3.0 + 0.03, "%s loop seam is click-free (jump %.4f vs local step %.4f)" % [nm, seam, local_step])
	else:
		t.eq(w.loop_mode, AudioStreamWAV.LOOP_DISABLED, "%s is a one-shot (not looping)" % nm)
		t.ok(absf(samples[0]) < 0.02 and absf(samples[n - 1]) < 0.02, "%s one-shot starts and ends at silence" % nm)
	# no duplicate audio between different names
	var h: int = hash(w.data)
	t.ok(not seen_hashes.has(h), "%s is unique audio (not a copy of %s)" % [nm, str(seen_hashes.get(h, ""))])
	seen_hashes[h] = nm
	print("   %-16s %6.2fs  %-4s  peak %.3f  rms %.3f  dc %+.4f  low %5.1f%%  high %5.1f%%" % [
		nm, dur, "loop" if is_loop else "once", peak, rms, mean, low_pct, high_pct])
	return stats

func _decode(w: AudioStreamWAV) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	if w.format != AudioStreamWAV.FORMAT_16_BITS:
		return out
	var n: int = w.data.size() / 2
	out.resize(n)
	var sp := StreamPeerBuffer.new()
	sp.data_array = w.data
	sp.big_endian = false
	for i in n:
		out[i] = float(sp.get_16()) / 32768.0
	return out

func _energy(buf: PackedFloat32Array) -> float:
	var e: float = 0.0
	for i in buf.size():
		e += buf[i] * buf[i]
	return e

## RBJ biquad (low-pass when is_low, high-pass otherwise), Q = 0.707.
func _biquad(src: PackedFloat32Array, is_low: bool, fc: float, q: float) -> PackedFloat32Array:
	var w0: float = TAU * fc / float(SR)
	var cw: float = cos(w0)
	var alpha: float = sin(w0) / (2.0 * maxf(q, 0.05))
	var a0: float = 1.0 + alpha
	var b0: float = (1.0 - cw) * 0.5
	var b1: float = 1.0 - cw
	var b2: float = (1.0 - cw) * 0.5
	if not is_low:
		b0 = (1.0 + cw) * 0.5
		b1 = -(1.0 + cw)
		b2 = (1.0 + cw) * 0.5
	b0 /= a0
	b1 /= a0
	b2 /= a0
	var a1: float = (-2.0 * cw) / a0
	var a2: float = (1.0 - alpha) / a0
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
