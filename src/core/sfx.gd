extends Node
## Sound and music. Owned by the audio worker. Contract (other modules may rely on it):
##   Sfx.play(name, volume := 1.0, pitch := 1.0)                 non-positional (UI, own ship)
##   Sfx.play_at(name, world_pos, volume := 1.0, pitch := 1.0)  positional; inaudible far from the camera
##   Sfx.loop(name, on, volume := 1.0)                           named loops: "thruster", "amb_space", ...
##   Sfx.music(track)                                            "menu" | "space" | "planet" | "combat" | ""
## Unknown names are ignored with one warning. All calls are safe in headless mode.

var _warned: Dictionary = {}

func play(_sound: String, _volume: float = 1.0, _pitch: float = 1.0) -> void:
	pass

func play_at(_sound: String, _world_pos: Vector2, _volume: float = 1.0, _pitch: float = 1.0) -> void:
	pass

func loop(_sound: String, _on: bool, _volume: float = 1.0) -> void:
	pass

func music(_track: String) -> void:
	pass

func _warn(sound: String) -> void:
	if not _warned.has(sound):
		_warned[sound] = true
		push_warning("Sfx: unknown sound '%s'" % sound)
