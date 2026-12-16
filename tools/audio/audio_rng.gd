class_name AudioRng
extends RefCounted
## Small deterministic xorshift32 generator so every procedural audio bake is reproducible.
## Not cryptographic; only used for noise and jitter during baking.

var state: int = 0x13579BDF

func _init(seed_value: int = 1) -> void:
	reseed(seed_value)

func reseed(seed_value: int) -> void:
	var s: int = (seed_value * 2654435761 + 0x9E3779B9) & 0xFFFFFFFF
	if s == 0:
		s = 0x6D2B79F5
	state = s

func next_u32() -> int:
	var x: int = state
	x ^= (x << 13) & 0xFFFFFFFF
	x ^= x >> 17
	x ^= (x << 5) & 0xFFFFFFFF
	state = x & 0xFFFFFFFF
	return state

## Uniform in [-1, 1).
func bi() -> float:
	return float(next_u32() & 0xFFFFFF) / 8388607.5 - 1.0

## Uniform in [0, 1].
func uni() -> float:
	return float(next_u32() & 0xFFFFFF) / 16777215.0

func range_f(a: float, b: float) -> float:
	return a + (b - a) * uni()
