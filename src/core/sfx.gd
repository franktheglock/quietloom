extends Node
## Sound and music. Owned by the audio worker. Contract (other modules may rely on it):
##   Sfx.play(name, volume := 1.0, pitch := 1.0)                 non-positional (UI, own ship)
##   Sfx.play_at(name, world_pos, volume := 1.0, pitch := 1.0)   positional; inaudible far from the camera
##   Sfx.loop(name, on, volume := 1.0)                           named loops: "thruster", "amb_space", ...
##   Sfx.music(track)                                            "menu" | "space" | "planet" | "combat" | ""
## Unknown names are ignored with one warning. All calls are safe in headless mode.
##
## Behaviour details:
##  - WAVs are loaded lazily from res://assets/audio/<name>.wav on first use (start-up is cheap).
##    A missing file behaves like an unknown name: one warning, no error, no sound.
##  - One-shots share 28 voice slots on the "SFX" bus (AudioStreamPlayer for play(), a positional
##    AudioStreamPlayer2D for play_at() with attenuation and panning computed here). When all slots
##    are busy a new sound is dropped if it would be quieter than every sound playing; otherwise it
##    takes over the quietest slot. Each sound name may start at most 2 times per frame.
##  - Gameplay one-shots get +-6% random pitch variation (UI sounds +-1.5%) on top of the pitch argument.
##  - play_at(): audible range is 2600 px / camera zoom about Game.camera.get_screen_center_position(),
##    so it grows when the camera is zoomed out (and shrinks on foot). Volume falls off with
##    (1 - d / range)^1.4 and the sound is panned by its horizontal offset. If Game.camera is null
##    (or freed) play_at() behaves like play().
##  - loop(): accepts thruster, boost, alarm, cruise, amb_space, amb_planet_wind, amb_rain, amb_station.
##    Fades 0.25 s in / 0.35 s out; calling loop(name, true) again only updates the target volume.
##  - music(): crossfades layers over 2.0 s on the "Music" bus. "space"/"planet" pick the base layer,
##    "combat" keeps the current base and fades the combat layer in on top (starting "space" if no base
##    is set), "menu" is a standalone theme, "" fades everything out.

const AUDIO_DIR := "res://assets/audio"
const SFX_BUS := "SFX"
const MUSIC_BUS := "Music"
const VOICE_COUNT := 28
const MAX_SAME_PER_FRAME := 2
const BASE_RANGE_PX := 2600.0
const PITCH_JITTER := 0.06
const UI_PITCH_JITTER := 0.015
const LOOP_FADE_IN := 0.25
const LOOP_FADE_OUT := 0.35
const MUSIC_FADE := 2.0
const MIN_GAIN := 0.0001
const MAX_LINEAR_VOLUME := 6.0

const LOOP_NAMES := {
	"thruster": true, "boost": true, "alarm": true, "cruise": true,
	"amb_space": true, "amb_planet_wind": true, "amb_rain": true, "amb_station": true,
}
const MUSIC_LAYERS := ["menu", "space", "planet", "combat"]
## Short interface sounds: pitch variation is kept tiny so UI blips stay consistent.
const UI_SOUNDS := {
	"click": true, "hover": true, "confirm": true, "cancel": true, "error": true, "toast": true,
	"scan": true, "craft": true, "place": true, "remove": true, "build": true, "credits": true,
	"levelup": true, "save": true, "hack_ok": true, "hack_fail": true, "pickup": true,
}

var _warned: Dictionary = {}
var _streams: Dictionary = {}          # sound name -> AudioStream (or null when missing)

# One-shot voice pool: each slot owns a 1D player (play) and a 2D player (play_at).
var _pool: Array[AudioStreamPlayer] = []
var _pool2d: Array[AudioStreamPlayer2D] = []
var _pool_is2d: PackedByteArray = PackedByteArray()
var _pool_vol: PackedFloat32Array = PackedFloat32Array()
var _frame_id: int = -1
var _frame_counts: Dictionary = {}

# Named loops: name -> {player: AudioStreamPlayer, gain: float, target: float, on: bool}
var _loops: Dictionary = {}
# Music layers: layer -> {player: AudioStreamPlayer, gain: float, target: float}
var _music: Dictionary = {}
var _music_base: String = ""
var _music_combat: bool = false
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_rng.randomize()
	_ensure_bus(SFX_BUS)
	_ensure_bus(MUSIC_BUS)
	_pool_is2d.resize(VOICE_COUNT)
	_pool_vol.resize(VOICE_COUNT)
	_pool_is2d.fill(0)
	_pool_vol.fill(0.0)
	for i in VOICE_COUNT:
		var p: AudioStreamPlayer = AudioStreamPlayer.new()
		p.name = "Voice%d" % i
		p.bus = SFX_BUS
		add_child(p)
		_pool.append(p)
		var p2: AudioStreamPlayer2D = AudioStreamPlayer2D.new()
		p2.name = "Voice2D%d" % i
		p2.bus = SFX_BUS
		# Attenuation and range are computed in script; the 2D player only supplies panning.
		p2.attenuation = 0.0
		p2.max_distance = 1000000.0
		p2.panning_strength = 2.0
		p2.position = Vector2.ZERO
		add_child(p2)
		_pool2d.append(p2)

# ---------------------------------------------------------------------------
# Public contract
# ---------------------------------------------------------------------------

func play(sound: String, volume: float = 1.0, pitch: float = 1.0) -> void:
	var stream: AudioStream = _get_stream(sound, false)
	if stream == null:
		return
	_start_voice(sound, stream, volume, pitch, 0.0, false)

func play_at(sound: String, world_pos: Vector2, volume: float = 1.0, pitch: float = 1.0) -> void:
	var stream: AudioStream = _get_stream(sound, false)
	if stream == null:
		return
	var cam: Camera2D = Game.camera
	if not is_instance_valid(cam):
		_start_voice(sound, stream, volume, pitch, 0.0, false)
		return
	var center: Vector2 = cam.get_screen_center_position() if cam.is_inside_tree() else cam.global_position
	var zoom_v: Vector2 = cam.zoom
	var zoom: float = minf(absf(zoom_v.x), absf(zoom_v.y))
	if zoom < 0.05:
		zoom = 1.0 if zoom <= 0.0001 else 0.05
	if zoom > 8.0:
		zoom = 8.0
	var audible: float = BASE_RANGE_PX / zoom
	var offset: Vector2 = world_pos - center
	var dist: float = offset.length()
	if dist >= audible:
		return
	var atten: float = pow(1.0 - dist / audible, 1.4)
	var pan: float = clampf(offset.x / (audible * 0.65), -1.0, 1.0) * 0.8
	_start_voice(sound, stream, volume * atten, pitch, pan, true)

func loop(sound: String, on: bool, volume: float = 1.0) -> void:
	if not LOOP_NAMES.has(sound):
		if _warned.has(sound):
			return
		# Distinguish "this is a one-shot, not a loop" from a truly unknown name (still one warning).
		var known_shot: bool = ResourceLoader.exists("%s/%s.wav" % [AUDIO_DIR, sound])
		if known_shot:
			_warned["not_loop:" + sound] = true
			if not _warned.has("not_loop_announced:" + sound):
				_warned["not_loop_announced:" + sound] = true
				push_warning("Sfx: '%s' is not a looping sound" % sound)
		else:
			_warn(sound)
		return
	if not on:
		if _loops.has(sound):
			var e: Dictionary = _loops[sound]
			e["on"] = false
			e["target"] = 0.0
		return
	var stream: AudioStream = _get_stream(sound, true)
	if stream == null:
		return
	var entry: Dictionary
	if _loops.has(sound):
		entry = _loops[sound]
	else:
		var p: AudioStreamPlayer = AudioStreamPlayer.new()
		p.name = "Loop_" + sound
		p.bus = SFX_BUS
		p.stream = stream
		p.volume_db = -80.0
		add_child(p)
		entry = {"player": p, "gain": 0.0, "target": 0.0, "on": false}
		_loops[sound] = entry
	entry["on"] = true
	entry["target"] = clampf(volume, 0.0, 2.0)
	var pl: AudioStreamPlayer = entry["player"]
	if not pl.playing:
		pl.volume_db = linear_to_db(maxf(float(entry["gain"]), MIN_GAIN))
		pl.play()

func music(track: String) -> void:
	match track:
		"":
			_music_base = ""
			_music_combat = false
		"menu":
			_music_base = "menu"
			_music_combat = false
		"space":
			_music_base = "space"
		"planet":
			_music_base = "planet"
		"combat":
			if _music_base == "" or _music_base == "menu":
				_music_base = "space"
			_music_combat = true
		_:
			if not _warned.has("track:" + track):
				_warned["track:" + track] = true
				push_warning("Sfx: unknown music track '%s'" % track)
			return
	_apply_music_targets()

# ---------------------------------------------------------------------------
# Playback internals
# ---------------------------------------------------------------------------

func _start_voice(sound: String, stream: AudioStream, volume: float, pitch: float, pan: float, positional: bool) -> void:
	if volume <= 0.0005:
		return
	# Per-name rate limit (one frame = one Engine.get_process_frames() value).
	var frame: int = Engine.get_process_frames()
	if frame != _frame_id:
		_frame_id = frame
		_frame_counts.clear()
	var started: int = int(_frame_counts.get(sound, 0))
	if started >= MAX_SAME_PER_FRAME:
		return
	_frame_counts[sound] = started + 1
	# Pick a free slot, or find the quietest active one.
	var idx: int = -1
	for i in VOICE_COUNT:
		if not _slot_active(i):
			idx = i
			break
	if idx < 0:
		var quietest: float = INF
		var q_idx: int = 0
		for i in VOICE_COUNT:
			if _pool_vol[i] < quietest:
				quietest = _pool_vol[i]
				q_idx = i
		if volume <= quietest:
			return
		idx = q_idx
	var jitter: float = UI_PITCH_JITTER if UI_SOUNDS.has(sound) else PITCH_JITTER
	var p: float = clampf(pitch, 0.25, 4.0) * (1.0 + _rng.randf_range(-jitter, jitter))
	var vol_db: float = linear_to_db(clampf(volume, MIN_GAIN, MAX_LINEAR_VOLUME))
	if positional:
		var p1: AudioStreamPlayer = _pool[idx]
		if p1.playing:
			p1.stop()
		var p2: AudioStreamPlayer2D = _pool2d[idx]
		p2.stop()
		p2.stream = stream
		p2.volume_db = vol_db
		p2.pitch_scale = p
		p2.position = _pan_position(pan)
		_pool_is2d[idx] = 1
		_pool_vol[idx] = volume
		p2.play()
	else:
		var p2b: AudioStreamPlayer2D = _pool2d[idx]
		if p2b.playing:
			p2b.stop()
		var p1b: AudioStreamPlayer = _pool[idx]
		p1b.stop()
		p1b.stream = stream
		p1b.volume_db = vol_db
		p1b.pitch_scale = p
		_pool_is2d[idx] = 0
		_pool_vol[idx] = volume
		p1b.play()

func _slot_active(i: int) -> bool:
	if _pool_is2d[i] == 1:
		return _pool2d[i].playing
	return _pool[i].playing

## Root-viewport canvas position that makes the 2D player pan to -1..1 (0 = centre).
## Godot's 2D panning uses (player.x - listener.x) / viewport_width; listener is the viewport centre.
func _pan_position(pan: float) -> Vector2:
	var vp: Viewport = get_viewport()
	if vp == null:
		return Vector2.ZERO
	var rect: Rect2 = vp.get_visible_rect()
	var center: Vector2 = rect.position + rect.size * 0.5
	return Vector2(center.x + pan * rect.size.x, center.y)

func _apply_music_targets() -> void:
	for layer: String in MUSIC_LAYERS:
		var want: float = 0.0
		if layer == _music_base:
			want = 1.0
		elif layer == "combat" and _music_combat:
			want = 1.0
		if want > 0.0 and not _music.has(layer):
			if not _create_music_layer(layer):
				want = 0.0
		if _music.has(layer):
			var e: Dictionary = _music[layer]
			e["target"] = want
			var pl: AudioStreamPlayer = e["player"]
			if want > 0.0 and not pl.playing:
				pl.volume_db = linear_to_db(maxf(float(e["gain"]), MIN_GAIN))
				pl.play()

func _create_music_layer(layer: String) -> bool:
	var stream: AudioStream = _get_stream("music_" + layer, true)
	if stream == null:
		return false
	var p: AudioStreamPlayer = AudioStreamPlayer.new()
	p.name = "Music_" + layer
	p.bus = MUSIC_BUS
	p.stream = stream
	p.volume_db = -80.0
	add_child(p)
	_music[layer] = {"player": p, "gain": 0.0, "target": 0.0}
	return true

func _process(delta: float) -> void:
	if delta <= 0.0:
		return
	if not _loops.is_empty():
		for sound: String in _loops:
			var e: Dictionary = _loops[sound]
			_step_player(e, delta, LOOP_FADE_IN, LOOP_FADE_OUT)
	if not _music.is_empty():
		for layer: String in _music:
			var e: Dictionary = _music[layer]
			_step_player(e, delta, MUSIC_FADE, MUSIC_FADE)

## Moves a loop/music entry's gain toward its target and updates the player.
func _step_player(e: Dictionary, delta: float, fade_in: float, fade_out: float) -> void:
	var gain: float = float(e["gain"])
	var target: float = float(e["target"])
	var pl: AudioStreamPlayer = e["player"]
	if gain == target:
		if target <= 0.0 and pl.playing:
			pl.stop()
			pl.volume_db = -80.0
		return
	if target > gain:
		gain = minf(target, gain + delta / fade_in)
	else:
		gain = maxf(target, gain - delta / fade_out)
	if gain <= MIN_GAIN and target <= 0.0:
		e["gain"] = 0.0
		if pl.playing:
			pl.stop()
		pl.volume_db = -80.0
	else:
		e["gain"] = gain
		pl.volume_db = linear_to_db(clampf(gain, MIN_GAIN, 2.0))

# ---------------------------------------------------------------------------
# Loading / warnings
# ---------------------------------------------------------------------------

func _get_stream(sound: String, as_loop: bool = false) -> AudioStream:
	if _streams.has(sound):
		var cached: AudioStream = _streams[sound]
		if as_loop:
			_force_loop(cached)
		return cached
	var path: String = "%s/%s.wav" % [AUDIO_DIR, sound]
	var stream: AudioStream = null
	if ResourceLoader.exists(path):
		var res: Resource = load(path)
		if res is AudioStream:
			stream = res as AudioStream
	if stream == null:
		_streams[sound] = null
		_warn(sound)
		return null
	if as_loop:
		_force_loop(stream)
	_streams[sound] = stream
	return stream

## Defensive: makes sure a loop stream really loops even if an import lost its loop flag.
func _force_loop(stream: AudioStream) -> void:
	if stream is AudioStreamWAV:
		var w: AudioStreamWAV = stream as AudioStreamWAV
		if w.loop_mode == AudioStreamWAV.LOOP_DISABLED:
			w.loop_mode = AudioStreamWAV.LOOP_FORWARD
			w.loop_begin = 0
			var frames: int = int(round(w.get_length() * float(w.mix_rate)))
			w.loop_end = maxi(frames, 1)

func _ensure_bus(bus_name: String) -> void:
	if AudioServer.get_bus_index(bus_name) != -1:
		return
	AudioServer.add_bus()
	var idx: int = AudioServer.bus_count - 1
	AudioServer.set_bus_name(idx, bus_name)
	AudioServer.set_bus_send(idx, "Master")

func _warn(sound: String) -> void:
	if not _warned.has(sound):
		_warned[sound] = true
		push_warning("Sfx: unknown sound '%s'" % sound)

# ---------------------------------------------------------------------------
# Introspection helpers (used by tests and debugging; safe to ignore by callers)
# ---------------------------------------------------------------------------

## Number of one-shot voices currently playing.
func voice_count() -> int:
	var n: int = 0
	for i in VOICE_COUNT:
		if _slot_active(i):
			n += 1
	return n

## Snapshot of the active one-shot voices (name, positional flag, bus, volume_db, pitch, x offset).
func debug_voices() -> Array:
	var out: Array = []
	for i in VOICE_COUNT:
		if not _slot_active(i):
			continue
		var d: Dictionary = {"positional": _pool_is2d[i] == 1, "volume_linear": _pool_vol[i], "x": 0.0}
		if _pool_is2d[i] == 1:
			var p2: AudioStreamPlayer2D = _pool2d[i]
			d["volume_db"] = p2.volume_db
			d["pitch"] = p2.pitch_scale
			d["bus"] = p2.bus
			d["x"] = p2.position.x
			d["stream"] = p2.stream.resource_path.get_file().get_basename() if p2.stream != null else ""
		else:
			var p1: AudioStreamPlayer = _pool[i]
			d["volume_db"] = p1.volume_db
			d["pitch"] = p1.pitch_scale
			d["bus"] = p1.bus
			d["stream"] = p1.stream.resource_path.get_file().get_basename() if p1.stream != null else ""
		out.append(d)
	return out

## Basenames of the streams currently held by active one-shot voices.
func debug_voice_names() -> PackedStringArray:
	var out := PackedStringArray()
	for i in VOICE_COUNT:
		var st: AudioStream = null
		if _pool_is2d[i] == 1:
			if _pool2d[i].playing:
				st = _pool2d[i].stream
		elif _pool[i].playing:
			st = _pool[i].stream
		if st != null:
			out.append(st.resource_path.get_file().get_basename())
	return out

func loop_gain(sound: String) -> float:
	if _loops.has(sound):
		return float(_loops[sound]["gain"])
	return 0.0

func is_loop_on(sound: String) -> bool:
	if _loops.has(sound):
		return bool(_loops[sound]["on"])
	return false

func is_loop_playing(sound: String) -> bool:
	if _loops.has(sound):
		var pl: AudioStreamPlayer = _loops[sound]["player"]
		return pl.playing
	return false

func loop_player_count() -> int:
	return _loops.size()

func music_base() -> String:
	return _music_base

func music_gain(layer: String) -> float:
	if _music.has(layer):
		return float(_music[layer]["gain"])
	return 0.0

func is_music_playing(layer: String) -> bool:
	if _music.has(layer):
		var pl: AudioStreamPlayer = _music[layer]["player"]
		return pl.playing
	return false

func music_bus(layer: String) -> String:
	if _music.has(layer):
		var pl: AudioStreamPlayer = _music[layer]["player"]
		return pl.bus
	return ""

func loaded_sound_count() -> int:
	return _streams.size()

func warning_count() -> int:
	var n: int = 0
	for k: String in _warned:
		if not k.begins_with("not_loop"):
			n += 1
	return n

## Stops every voice, loop and music layer and clears the playback state (streams stay cached).
func stop_all() -> void:
	for i in VOICE_COUNT:
		if _pool[i].playing:
			_pool[i].stop()
		if _pool2d[i].playing:
			_pool2d[i].stop()
		_pool_is2d[i] = 0
		_pool_vol[i] = 0.0
	_frame_counts.clear()
	for sound: String in _loops:
		var e: Dictionary = _loops[sound]
		var pl: AudioStreamPlayer = e["player"]
		if pl.playing:
			pl.stop()
		e["gain"] = 0.0
		e["target"] = 0.0
		e["on"] = false
		pl.volume_db = -80.0
	for layer: String in _music:
		var e: Dictionary = _music[layer]
		var pl: AudioStreamPlayer = e["player"]
		if pl.playing:
			pl.stop()
		e["gain"] = 0.0
		e["target"] = 0.0
		pl.volume_db = -80.0
	_music_base = ""
	_music_combat = false
