class_name AudioSfxBake
extends RefCounted
## Procedural synthesis of every sound effect (mono, 22050 Hz).
## Each function returns a normalised PackedFloat32Array. Loops are built from periodic
## components and circularly filtered noise, so they loop without any click or crossfade dip.

const SR := 22050
const TAU := 6.283185307179586
const DSP := preload("res://tools/audio/audio_dsp.gd")
const RNG := preload("res://tools/audio/audio_rng.gd")

static func _add(dst: PackedFloat32Array, src: PackedFloat32Array, t_sec: float, gain: float = 1.0) -> void:
	DSP.add_at(dst, src, int(round(t_sec * float(SR))), gain)

static func _add_wrap(dst: PackedFloat32Array, src: PackedFloat32Array, t_sec: float, gain: float = 1.0) -> void:
	DSP.add_wrapped(dst, src, int(round(t_sec * float(SR))), gain)

static func _burst(dur: float, seed_value: int, attack: float, decay_tau: float, kind: String = "white", fc: float = 1000.0, q: float = 0.7) -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.noise_burst(dur, RNG.new(seed_value), attack, decay_tau, SR)
	if kind != "white":
		b = DSP.filter_biquad(b, kind, fc, q, SR)
	return b

static func generate_all() -> Dictionary:
	var out: Dictionary = {}
	# Weapons
	out["laser"] = laser()
	out["cannon"] = cannon()
	out["shotgun"] = shotgun()
	out["rail"] = rail()
	out["missile"] = missile()
	out["plasma"] = plasma()
	out["arc"] = arc()
	out["beam"] = beam()
	out["mine"] = mine()
	out["torpedo"] = torpedo()
	# Impacts
	out["hit_hull"] = hit_hull()
	out["hit_shield"] = hit_shield()
	out["hit_rock"] = hit_rock()
	out["hit_flesh"] = hit_flesh()
	# Explosions
	out["explode_s"] = explode_s()
	out["explode_m"] = explode_m()
	out["explode_l"] = explode_l()
	# Ship
	out["thruster"] = thruster()
	out["boost"] = boost()
	out["alarm"] = alarm()
	out["shield_down"] = shield_down()
	out["shield_up"] = shield_up()
	out["dock"] = dock()
	out["undock"] = undock()
	out["land"] = land()
	out["takeoff"] = takeoff()
	out["warp"] = warp()
	out["cruise"] = cruise()
	out["overheat"] = overheat()
	out["part_break"] = part_break()
	# On foot
	out["step"] = step()
	out["gunshot"] = gunshot()
	out["silenced"] = silenced()
	out["melee"] = melee()
	out["hurt"] = hurt()
	out["death"] = death()
	out["grenade"] = grenade()
	out["hack_ok"] = hack_ok()
	out["hack_fail"] = hack_fail()
	out["door"] = door()
	out["breach"] = breach()
	out["pickup"] = pickup()
	# UI
	out["click"] = click()
	out["hover"] = hover()
	out["confirm"] = confirm()
	out["cancel"] = cancel()
	out["error"] = error()
	out["toast"] = toast()
	out["scan"] = scan()
	out["craft"] = craft()
	out["place"] = place()
	out["remove"] = remove()
	out["build"] = build()
	out["credits"] = credits()
	out["levelup"] = levelup()
	out["save"] = save()
	# Ambience
	out["amb_space"] = amb_space()
	out["amb_planet_wind"] = amb_planet_wind()
	out["amb_rain"] = amb_rain()
	out["amb_station"] = amb_station()
	# Creatures
	out["creature_a"] = creature_a()
	out["creature_b"] = creature_b()
	out["creature_c"] = creature_c()
	return out

# ===========================================================================
# Weapons
# ===========================================================================

static func laser() -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer(0.24)
	_add(b, DSP.make_tone(0.22, 2900.0, 780.0, 0.002, 0.07, SR, 0.35, 0.18, 0.5, 1.2), 0.0, 0.9)
	_add(b, DSP.make_tone(0.2, 1500.0, 430.0, 0.003, 0.09, SR, 0.5, 0.0, 1.0, 0.6), 0.004, 0.4)
	_add(b, _burst(0.1, 101, 0.001, 0.025, "hp", 2500.0), 0.0, 0.35)
	DSP.soft_clip(b, 1.4)
	return DSP.finalize(b, 0.88, SR, 0.001, 0.03)

static func cannon() -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer(0.38)
	_add(b, DSP.make_tone(0.36, 200.0, 46.0, 0.002, 0.085, SR, 0.3), 0.0, 1.0)
	_add(b, _burst(0.3, 201, 0.001, 0.05, "bp", 430.0, 0.7), 0.0, 0.9)
	_add(b, _burst(0.18, 202, 0.001, 0.03, "lp", 1600.0, 0.7), 0.0, 0.55)
	_add(b, _burst(0.05, 203, 0.0005, 0.006, "hp", 2200.0), 0.0, 0.35)
	DSP.soft_clip(b, 1.9)
	return DSP.finalize(b, 0.92, SR, 0.001, 0.04)

static func shotgun() -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer(0.52)
	var nz: PackedFloat32Array = DSP.white(int(round(0.45 * SR)), RNG.new(211))
	DSP.env_ad(nz, 0.001, 0.075, SR)
	_add(b, DSP.svf_sweep(nz, 2600.0, 260.0, 0.7, "lp", SR), 0.0, 1.0)
	_add(b, _burst(0.3, 212, 0.001, 0.07, "bp", 240.0, 0.6), 0.0, 0.8)
	_add(b, DSP.make_tone(0.35, 150.0, 42.0, 0.002, 0.1, SR, 0.3), 0.0, 0.85)
	for i in 5:
		var r: RNG = RNG.new(220 + i)
		_add(b, _burst(0.03, 230 + i, 0.001, 0.008, "bp", r.range_f(900.0, 2600.0), 1.0), 0.03 + float(i) * 0.012, 0.35)
	DSP.soft_clip(b, 1.8)
	return DSP.finalize(b, 0.92, SR, 0.001, 0.05)

static func rail() -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer(0.62)
	_add(b, _burst(0.08, 241, 0.0005, 0.008, "hp", 2800.0), 0.0, 1.0)
	_add(b, DSP.make_tone(0.5, 4200.0, 260.0, 0.002, 0.11, SR, 0.4, 0.2, 2.7, 1.6), 0.0, 0.75)
	_add(b, DSP.make_tone(0.55, 920.0, 900.0, 0.002, 0.16, SR, 0.3, 0.0, 1.4, 0.5), 0.0, 0.35)
	_add(b, DSP.make_tone(0.4, 120.0, 40.0, 0.002, 0.11, SR, 0.2), 0.0, 0.8)
	_add(b, _burst(0.5, 242, 0.004, 0.12, "bp", 1800.0, 0.9), 0.02, 0.22)
	DSP.soft_clip(b, 1.6)
	return DSP.finalize(b, 0.92, SR, 0.001, 0.05)

static func missile() -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer(0.66)
	var nz: PackedFloat32Array = DSP.white(int(round(0.56 * SR)), RNG.new(251))
	DSP.env_ad(nz, 0.03, 0.22, SR)
	_add(b, DSP.svf_sweep(nz, 350.0, 1900.0, 1.1, "bp", SR), 0.0, 1.0)
	_add(b, _burst(0.5, 252, 0.006, 0.2, "lp", 160.0, 0.7), 0.0, 0.8)
	_add(b, DSP.make_tone(0.5, 130.0, 280.0, 0.02, 0.3, SR, 0.4, 0.15), 0.0, 0.3)
	_add(b, DSP.make_tone(0.25, 140.0, 55.0, 0.002, 0.06, SR, 0.3), 0.0, 0.6)
	DSP.soft_clip(b, 1.3)
	return DSP.finalize(b, 0.88, SR, 0.004, 0.06)

static func plasma() -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer(0.38)
	_add(b, DSP.make_tone(0.36, 520.0, 125.0, 0.004, 0.1, SR, 0.3, 0.1, 1.35, 2.6), 0.0, 0.9)
	_add(b, DSP.make_tone(0.34, 260.0, 70.0, 0.006, 0.12, SR, 0.5), 0.0, 0.5)
	var nz: PackedFloat32Array = DSP.white(int(round(0.28 * SR)), RNG.new(261))
	DSP.env_ad(nz, 0.004, 0.08, SR)
	_add(b, DSP.svf_sweep(nz, 420.0, 1500.0, 1.6, "bp", SR), 0.0, 0.5)
	DSP.soft_clip(b, 1.5)
	return DSP.finalize(b, 0.86, SR, 0.002, 0.04)

static func arc() -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer(0.38)
	var rng: RNG = RNG.new(271)
	var nz: PackedFloat32Array = DSP.noise_burst(0.34, rng, 0.002, 0.13, SR)
	nz = DSP.filter_biquad(nz, "bp", 2600.0, 0.8, SR)
	var n: int = nz.size()
	for i in n:
		var t: float = float(i) / float(SR)
		var gate: float = 0.2 + 0.8 * pow(0.5 + 0.5 * sin(TAU * 72.0 * t + 0.4 * sin(TAU * 13.0 * t)), 3.0)
		gate *= 0.75 + 0.25 * sin(TAU * 190.0 * t + 0.9 * sin(TAU * 31.0 * t))
		nz[i] *= gate
	_add(b, nz, 0.0, 0.9)
	_add(b, DSP.make_tone(0.3, 1400.0, 620.0, 0.002, 0.07, SR, 0.5, 0.3, 2.1, 2.0), 0.0, 0.35)
	for i in 3:
		var t0: float = 0.03 + rng.range_f(0.0, 0.22)
		_add(b, _burst(0.022, 272 + i, 0.0005, 0.005, "hp", 3200.0), t0, 0.85)
	DSP.soft_clip(b, 1.5)
	return DSP.finalize(b, 0.86, SR, 0.001, 0.03)

static func beam() -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer(0.4)
	_add(b, DSP.make_tone(0.4, 1240.0, 1240.0, 0.012, 0.0, SR, 0.3, 0.15), 0.0, 0.5)
	_add(b, DSP.make_tone(0.4, 1868.0, 1868.0, 0.015, 0.0, SR, 0.2), 0.0, 0.22)
	_add(b, DSP.make_tone(0.4, 620.0, 640.0, 0.01, 0.0, SR, 0.4, 0.2), 0.0, 0.3)
	_add(b, DSP.make_tone(0.4, 311.0, 311.0, 0.01, 0.0, SR, 0.2), 0.0, 0.22)
	_add(b, _burst(0.4, 281, 0.015, 0.0, "bp", 2800.0, 1.2), 0.0, 0.16)
	for i in b.size():
		var t: float = float(i) / float(SR)
		var am: float = 0.82 + 0.18 * sin(TAU * 28.0 * t)
		var swell: float = clampf(t / 0.025, 0.0, 1.0) * clampf((0.4 - t) / 0.05, 0.0, 1.0)
		b[i] *= am * swell
	DSP.soft_clip(b, 1.3)
	return DSP.finalize(b, 0.82, SR, 0.0, 0.004)

static func mine() -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer(0.38)
	_add(b, DSP.make_tone(0.05, 125.0, 70.0, 0.001, 0.015, SR, 0.2), 0.0, 0.6)
	var partials: Array = [[870.0, 0.05, 0.45], [1340.0, 0.04, 0.35], [2130.0, 0.03, 0.3], [3320.0, 0.02, 0.2]]
	for p: Array in partials:
		_add(b, DSP.make_tone(0.12, float(p[0]), float(p[0]) * 0.99, 0.001, float(p[1]), SR), 0.0, float(p[2]))
	_add(b, DSP.make_tone(0.2, 1480.0, 1440.0, 0.003, 0.07, SR, 0.15), 0.03, 0.75)
	_add(b, DSP.make_tone(0.16, 1480.0, 1440.0, 0.003, 0.06, SR), 0.12, 0.28)
	_add(b, _burst(0.03, 291, 0.0005, 0.005, "hp", 3000.0), 0.0, 0.4)
	return DSP.finalize(b, 0.86, SR, 0.001, 0.04)

static func torpedo() -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer(0.95)
	_add(b, DSP.make_tone(0.8, 150.0, 42.0, 0.004, 0.26, SR, 0.3), 0.0, 1.0)
	var nz: PackedFloat32Array = DSP.white(int(round(0.85 * SR)), RNG.new(301))
	DSP.env_ad(nz, 0.02, 0.32, SR)
	_add(b, DSP.svf_sweep(nz, 280.0, 1500.0, 0.9, "bp", SR), 0.0, 0.85)
	_add(b, _burst(0.9, 302, 0.04, 0.45, "lp", 130.0, 0.7), 0.0, 0.7)
	_add(b, DSP.make_tone(0.7, 68.0, 92.0, 0.03, 0.4, SR, 0.5, 0.3), 0.0, 0.35)
	for i in 6:
		var rr: RNG = RNG.new(310 + i)
		_add(b, _burst(0.05, 320 + i, 0.001, 0.012, "bp", rr.range_f(500.0, 1800.0), 1.2), rr.range_f(0.05, 0.55), 0.3)
	DSP.soft_clip(b, 1.4)
	return DSP.finalize(b, 0.92, SR, 0.004, 0.08)

# ===========================================================================
# Impacts
# ===========================================================================

static func hit_hull() -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer(0.3)
	_add(b, _burst(0.04, 401, 0.0005, 0.006, "hp", 1500.0), 0.0, 0.7)
	_add(b, DSP.make_tone(0.1, 160.0, 90.0, 0.001, 0.025, SR, 0.2), 0.0, 0.6)
	var parts: Array = [[520.0, 0.09, 0.5], [873.0, 0.08, 0.42], [1410.0, 0.06, 0.34], [2240.0, 0.045, 0.26], [3110.0, 0.03, 0.18]]
	for p: Array in parts:
		_add(b, DSP.make_tone(0.24, float(p[0]), float(p[0]) * 0.985, 0.001, float(p[1]), SR, 0.0, 0.0, 1.5, 0.4), 0.0, float(p[2]))
	DSP.soft_clip(b, 1.4)
	return DSP.finalize(b, 0.84, SR, 0.001, 0.04)

static func hit_shield() -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer(0.34)
	_add(b, DSP.make_tone(0.3, 2200.0, 1250.0, 0.006, 0.085, SR, 0.2, 0.1, 1.5, 2.0), 0.0, 0.8)
	_add(b, DSP.make_tone(0.26, 3300.0, 1900.0, 0.005, 0.06, SR, 0.15), 0.0, 0.35)
	_add(b, _burst(0.18, 411, 0.004, 0.045, "hp", 3200.0), 0.0, 0.3)
	_add(b, DSP.make_tone(0.2, 640.0, 900.0, 0.01, 0.06, SR, 0.2), 0.0, 0.25)
	return DSP.finalize(b, 0.82, SR, 0.003, 0.05)

static func hit_rock() -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer(0.3)
	_add(b, _burst(0.22, 421, 0.001, 0.05, "bp", 520.0, 0.6), 0.0, 0.9)
	_add(b, _burst(0.2, 422, 0.001, 0.07, "lp", 900.0, 0.7), 0.0, 0.7)
	_add(b, DSP.make_tone(0.2, 115.0, 58.0, 0.002, 0.05, SR, 0.2), 0.0, 0.75)
	for i in 4:
		var rr: RNG = RNG.new(430 + i)
		_add(b, _burst(0.025, 440 + i, 0.0008, 0.008, "bp", rr.range_f(600.0, 1400.0), 0.9), rr.range_f(0.01, 0.09), 0.5)
	DSP.soft_clip(b, 1.5)
	return DSP.finalize(b, 0.84, SR, 0.001, 0.04)

static func hit_flesh() -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer(0.26)
	_add(b, _burst(0.2, 451, 0.002, 0.045, "lp", 420.0, 0.7), 0.0, 1.0)
	_add(b, _burst(0.14, 452, 0.002, 0.03, "bp", 850.0, 0.9), 0.0, 0.5)
	_add(b, DSP.make_tone(0.2, 250.0, 82.0, 0.004, 0.05, SR, 0.25, 0.0, 1.7, 1.0), 0.0, 0.65)
	_add(b, _burst(0.08, 453, 0.002, 0.02, "hp", 1800.0), 0.01, 0.18)
	DSP.soft_clip(b, 1.3)
	return DSP.finalize(b, 0.82, SR, 0.002, 0.04)

# ===========================================================================
# Explosions
# ===========================================================================

static func _explosion(dur: float, sub_f0: float, sub_f1: float, sub_tau: float, roar0: float, roar1: float,
		roar_tau: float, crackles: int, seed_value: int, peak: float, second_boom: bool = false) -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer(dur)
	var rng: RNG = RNG.new(seed_value)
	_add(b, DSP.make_tone(dur * 0.9, sub_f0, sub_f1, 0.004, sub_tau, SR, 0.18), 0.0, 1.0)
	if second_boom:
		_add(b, DSP.make_tone(dur * 0.6, sub_f0 * 0.9, sub_f1, 0.01, sub_tau * 0.8, SR, 0.2), 0.16, 0.5)
	var rn: int = int(round((dur - 0.02) * SR))
	var nz: PackedFloat32Array = DSP.white(rn, rng)
	DSP.env_ad(nz, 0.004, roar_tau, SR)
	_add(b, DSP.svf_sweep(nz, roar0, roar1, 0.8, "lp", SR), 0.0, 1.1)
	var body: PackedFloat32Array = DSP.white(rn, rng)
	DSP.env_ad(body, 0.002, roar_tau * 0.6, SR)
	body = DSP.filter_biquad(body, "lp", 420.0, 0.7, SR)
	_add(b, body, 0.0, 0.8)
	var rum: PackedFloat32Array = DSP.white(rn, rng)
	DSP.env_ad(rum, 0.02, roar_tau * 1.25, SR)
	rum = DSP.filter_biquad(rum, "lp", 110.0, 0.7, SR)
	_add(b, rum, 0.0, 1.2)
	for i in crackles:
		var t: float = dur * 0.88 * pow(rng.uni(), 1.35)
		var cd: float = rng.range_f(0.008, 0.03)
		var fc: float = rng.range_f(1100.0, 4200.0)
		var amp: float = rng.range_f(0.35, 0.95) * (1.0 - 0.55 * t / dur)
		var pop: PackedFloat32Array = DSP.filter_biquad(DSP.noise_burst(cd, rng, 0.0006, cd * 0.3, SR), "bp", fc, 1.3, SR)
		_add(b, pop, t, amp)
	DSP.soft_clip(b, 1.5)
	return DSP.finalize(b, peak, SR, 0.002, 0.06)

static func explode_s() -> PackedFloat32Array:
	return _explosion(0.66, 145.0, 58.0, 0.12, 1900.0, 260.0, 0.15, 8, 501, 0.9)

static func explode_m() -> PackedFloat32Array:
	return _explosion(1.15, 110.0, 40.0, 0.22, 1500.0, 160.0, 0.3, 16, 511, 0.93)

static func explode_l() -> PackedFloat32Array:
	return _explosion(2.0, 82.0, 27.0, 0.42, 1200.0, 90.0, 0.52, 30, 521, 0.95, true)

# ===========================================================================
# Ship
# ===========================================================================

static func thruster() -> PackedFloat32Array:
	var dur: float = 1.5
	var n: int = int(round(dur * SR))
	var b: PackedFloat32Array = DSP.buffer_samples(n)
	var rng: RNG = RNG.new(901)
	var low: PackedFloat32Array = DSP.filter_biquad_circular(DSP.white(n, rng), "lp", 380.0, 0.7, SR)
	var mid: PackedFloat32Array = DSP.filter_biquad_circular(DSP.white(n, rng), "bp", 950.0, 0.9, SR)
	var high: PackedFloat32Array = DSP.filter_biquad_circular(DSP.white(n, rng), "bp", 2100.0, 1.2, SR)
	for i in n:
		var t: float = float(i) / float(SR)
		var rough: float = 1.0 + 0.1 * sin(TAU * 30.0 * t) + 0.08 * sin(TAU * 2.0 * t + 0.5)
		var s: float = low[i] * 1.6 * rough + mid[i] * 0.35
		s += 0.34 * sin(TAU * 60.0 * t + 0.3) + 0.18 * sin(TAU * 90.0 * t + 1.1) + 0.13 * sin(TAU * 120.0 * t + 2.0) + 0.06 * sin(TAU * 180.0 * t)
		s += high[i] * 0.06 * (1.0 + 0.3 * sin(TAU * 6.0 * t))
		b[i] = s
	return DSP.finalize(b, 0.72, SR, 0.0, 0.0)

static func boost() -> PackedFloat32Array:
	var dur: float = 1.2
	var n: int = int(round(dur * SR))
	var b: PackedFloat32Array = DSP.buffer_samples(n)
	var rng: RNG = RNG.new(911)
	var jet: PackedFloat32Array = DSP.filter_biquad_circular(DSP.white(n, rng), "bp", 1500.0, 0.7, SR)
	var air: PackedFloat32Array = DSP.filter_biquad_circular(DSP.white(n, rng), "hp", 3000.0, 0.7, SR)
	var low: PackedFloat32Array = DSP.filter_biquad_circular(DSP.white(n, rng), "lp", 280.0, 0.7, SR)
	for i in n:
		var t: float = float(i) / float(SR)
		var flut: float = 1.0 + 0.18 * sin(TAU * 5.0 * t) + 0.08 * sin(TAU * 20.0 * t + 0.7)
		var s: float = jet[i] * 0.85 * flut + low[i] * 0.45 + air[i] * 0.16
		s += 0.24 * sin(TAU * 240.0 * t + 0.4) + 0.16 * sin(TAU * 360.0 * t + 1.3) + 0.11 * sin(TAU * 480.0 * t + 2.1) + 0.05 * sin(TAU * 720.0 * t)
		b[i] = s * flut
	return DSP.finalize(b, 0.82, SR, 0.0, 0.0)

static func alarm() -> PackedFloat32Array:
	var dur: float = 1.0
	var n: int = int(round(dur * SR))
	var b: PackedFloat32Array = DSP.buffer_samples(n)
	for i in n:
		var t: float = float(i) / float(SR)
		var x: float = 0.5 - 0.5 * cos(TAU * t)
		var gb: float = clampf((x - 0.4) / 0.2, 0.0, 1.0)
		gb = gb * gb * (3.0 - 2.0 * gb)
		var ga: float = 1.0 - gb
		var sa: float = sin(TAU * 466.0 * t) + 0.38 * sin(TAU * 932.0 * t + 0.3) + 0.2 * sin(TAU * 1398.0 * t + 0.8)
		var sb: float = sin(TAU * 622.0 * t + 0.4) + 0.38 * sin(TAU * 1244.0 * t + 0.9) + 0.2 * sin(TAU * 1866.0 * t + 1.2)
		b[i] = sa * ga + sb * gb
	return DSP.finalize(b, 0.82, SR, 0.0, 0.0)

static func shield_down() -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer(0.62)
	_add(b, DSP.make_tone(0.5, 1150.0, 130.0, 0.006, 0.22, SR, 0.3, 0.15, 0.5, 2.0), 0.0, 0.85)
	_add(b, DSP.make_tone(0.4, 1700.0, 240.0, 0.006, 0.14, SR, 0.4), 0.0, 0.35)
	_add(b, _burst(0.3, 601, 0.004, 0.1, "hp", 2200.0), 0.0, 0.3)
	_add(b, DSP.make_tone(0.2, 110.0, 48.0, 0.004, 0.08, SR, 0.25), 0.3, 0.55)
	return DSP.finalize(b, 0.84, SR, 0.004, 0.06)

static func shield_up() -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer(0.66)
	_add(b, DSP.make_tone(0.55, 210.0, 1080.0, 0.03, 0.34, SR, 0.35, 0.12, 2.0, 1.2), 0.0, 0.8)
	_add(b, DSP.make_tone(0.5, 420.0, 2160.0, 0.04, 0.28, SR, 0.2), 0.0, 0.28)
	var nz: PackedFloat32Array = DSP.white(int(round(0.5 * SR)), RNG.new(611))
	DSP.env_ad(nz, 0.14, 0.2, SR)
	_add(b, DSP.svf_sweep(nz, 600.0, 3600.0, 1.4, "bp", SR), 0.0, 0.35)
	_add(b, DSP.make_tone(0.3, 1760.0, 1760.0, 0.004, 0.09, SR, 0.2), 0.31, 0.4)
	_add(b, DSP.make_tone(0.3, 2637.0, 2637.0, 0.004, 0.07, SR), 0.31, 0.18)
	return DSP.finalize(b, 0.84, SR, 0.01, 0.06)

static func dock() -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer(0.9)
	_add(b, DSP.make_tone(0.22, 130.0, 58.0, 0.002, 0.06, SR, 0.3), 0.0, 0.9)
	_add(b, _burst(0.12, 621, 0.001, 0.03, "bp", 820.0, 0.9), 0.0, 0.6)
	_add(b, _burst(0.03, 622, 0.0005, 0.006, "hp", 2500.0), 0.03, 0.5)
	_add(b, _burst(0.03, 623, 0.0005, 0.006, "hp", 2000.0), 0.1, 0.45)
	var nz: PackedFloat32Array = DSP.noise_burst(0.3, RNG.new(624), 0.02, 0.11, SR)
	nz = DSP.filter_biquad(nz, "bp", 2900.0, 0.8, SR)
	_add(b, nz, 0.12, 0.55)
	_add(b, DSP.make_tone(0.4, 523.25, 523.25, 0.004, 0.12, SR, 0.25), 0.42, 0.45)
	_add(b, DSP.make_tone(0.42, 783.99, 783.99, 0.004, 0.16, SR, 0.25), 0.5, 0.42)
	_add(b, DSP.make_tone(0.35, 110.0, 110.0, 0.02, 0.15, SR, 0.2), 0.42, 0.25)
	return DSP.finalize(b, 0.82, SR, 0.002, 0.06)

static func undock() -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer(0.78)
	_add(b, DSP.make_tone(0.22, 120.0, 55.0, 0.002, 0.055, SR, 0.3), 0.0, 0.9)
	_add(b, _burst(0.12, 631, 0.001, 0.03, "bp", 700.0, 0.9), 0.0, 0.6)
	var nz: PackedFloat32Array = DSP.noise_burst(0.42, RNG.new(632), 0.02, 0.14, SR)
	nz = DSP.filter_biquad(nz, "bp", 3100.0, 0.8, SR)
	_add(b, nz, 0.03, 0.65)
	_add(b, DSP.make_tone(0.35, 150.0, 330.0, 0.03, 0.24, SR, 0.35, 0.15), 0.14, 0.45)
	_add(b, _burst(0.03, 633, 0.0005, 0.006, "hp", 2200.0), 0.42, 0.5)
	_add(b, DSP.make_tone(0.2, 95.0, 60.0, 0.002, 0.06, SR, 0.2), 0.42, 0.45)
	return DSP.finalize(b, 0.82, SR, 0.002, 0.06)

static func land() -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer(1.0)
	_add(b, DSP.make_tone(0.7, 330.0, 85.0, 0.02, 0.3, SR, 0.4, 0.2), 0.0, 0.65)
	var nz: PackedFloat32Array = DSP.white(int(round(0.6 * SR)), RNG.new(641))
	DSP.env_ad(nz, 0.03, 0.3, SR)
	_add(b, DSP.svf_sweep(nz, 1300.0, 180.0, 0.9, "lp", SR), 0.0, 0.6)
	_add(b, DSP.make_tone(0.35, 95.0, 40.0, 0.004, 0.1, SR, 0.3), 0.45, 0.95)
	_add(b, _burst(0.18, 642, 0.002, 0.05, "bp", 600.0, 0.8), 0.45, 0.5)
	_add(b, _burst(0.03, 643, 0.0005, 0.006, "hp", 2400.0), 0.58, 0.35)
	var hz: PackedFloat32Array = DSP.noise_burst(0.3, RNG.new(644), 0.02, 0.1, SR)
	hz = DSP.filter_biquad(hz, "hp", 2500.0, 0.7, SR)
	_add(b, hz, 0.6, 0.28)
	DSP.soft_clip(b, 1.2)
	return DSP.finalize(b, 0.82, SR, 0.004, 0.07)

static func takeoff() -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer(1.0)
	_add(b, DSP.make_tone(0.85, 68.0, 310.0, 0.12, 0.0, SR, 0.45, 0.25), 0.0, 0.55)
	var nz: PackedFloat32Array = DSP.white(int(round(0.85 * SR)), RNG.new(651))
	DSP.env_ad(nz, 0.22, 0.38, SR)
	_add(b, DSP.svf_sweep(nz, 280.0, 1700.0, 1.0, "bp", SR), 0.0, 0.85)
	_add(b, DSP.make_tone(0.3, 150.0, 50.0, 0.003, 0.08, SR, 0.3), 0.03, 0.8)
	_add(b, _burst(0.5, 652, 0.05, 0.3, "lp", 150.0, 0.7), 0.1, 0.6)
	DSP.soft_clip(b, 1.3)
	return DSP.finalize(b, 0.86, SR, 0.006, 0.08)

static func warp() -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer(1.75)
	var rise: PackedFloat32Array = DSP.make_tone(0.58, 70.0, 1000.0, 0.08, 0.0, SR, 0.4, 0.2, 1.5, 1.8)
	DSP.fade_edges(rise, SR, 0.0, 0.08)
	_add(b, rise, 0.0, 0.55)
	var n1: PackedFloat32Array = DSP.white(int(round(1.3 * SR)), RNG.new(661))
	DSP.env_ad(n1, 0.45, 0.2, SR)
	_add(b, DSP.svf_sweep(n1, 180.0, 3800.0, 1.3, "bp", SR), 0.0, 0.8)
	_add(b, DSP.make_tone(0.9, 95.0, 28.0, 0.004, 0.3, SR, 0.25), 0.5, 0.95)
	_add(b, DSP.make_tone(0.6, 1760.0, 1760.0, 0.004, 0.22, SR, 0.2), 0.52, 0.35)
	_add(b, DSP.make_tone(0.6, 2637.0, 2637.0, 0.004, 0.2, SR), 0.56, 0.2)
	_add(b, DSP.make_tone(0.6, 3520.0, 3520.0, 0.006, 0.16, SR), 0.62, 0.12)
	var tail: PackedFloat32Array = DSP.noise_burst(1.1, RNG.new(662), 0.02, 0.3, SR)
	tail = DSP.filter_biquad(tail, "hp", 3200.0, 0.7, SR)
	_add(b, tail, 0.55, 0.22)
	DSP.soft_clip(b, 1.3)
	return DSP.finalize(b, 0.9, SR, 0.01, 0.12)

static func cruise() -> PackedFloat32Array:
	var dur: float = 1.2
	var n: int = int(round(dur * SR))
	var b: PackedFloat32Array = DSP.buffer_samples(n)
	var rng: RNG = RNG.new(921)
	var whine: PackedFloat32Array = DSP.filter_biquad_circular(DSP.white(n, rng), "bp", 1100.0, 1.0, SR)
	var low: PackedFloat32Array = DSP.filter_biquad_circular(DSP.white(n, rng), "lp", 250.0, 0.7, SR)
	for i in n:
		var t: float = float(i) / float(SR)
		var am: float = 1.0 + 0.09 * sin(TAU * 5.0 * t) + 0.04 * sin(TAU * 10.0 * t + 0.6)
		var s: float = 0.3 * sin(TAU * 120.0 * t) + 0.22 * sin(TAU * 180.0 * t + 0.7) + 0.16 * sin(TAU * 240.0 * t + 1.4) + 0.1 * sin(TAU * 360.0 * t + 0.2) + 0.05 * sin(TAU * 600.0 * t + 2.2)
		s = s * am + whine[i] * 0.4 * (1.0 + 0.15 * sin(TAU * 5.0 * t + 1.0)) + low[i] * 0.25
		b[i] = s
	return DSP.finalize(b, 0.78, SR, 0.0, 0.0)

static func overheat() -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer(0.9)
	_add(b, DSP.make_tone(0.11, 980.0, 980.0, 0.004, 0.0, SR, 0.3, 0.15), 0.0, 0.55)
	_add(b, DSP.make_tone(0.11, 980.0, 980.0, 0.004, 0.0, SR, 0.3, 0.15), 0.16, 0.55)
	var st: PackedFloat32Array = DSP.noise_burst(0.68, RNG.new(671), 0.04, 0.26, SR)
	st = DSP.filter_biquad(st, "hp", 2400.0, 0.7, SR)
	for i in st.size():
		var t: float = float(i) / float(SR)
		st[i] *= 0.72 + 0.28 * sin(TAU * 34.0 * t + 1.5 * sin(TAU * 7.0 * t))
	_add(b, st, 0.2, 0.75)
	_add(b, DSP.make_tone(0.45, 620.0, 190.0, 0.03, 0.2, SR, 0.3), 0.14, 0.3)
	for i in 4:
		var rr: RNG = RNG.new(672 + i)
		_add(b, _burst(0.02, 680 + i, 0.0005, 0.004, "bp", rr.range_f(1800.0, 4200.0), 1.5), rr.range_f(0.25, 0.7), 0.5)
	return DSP.finalize(b, 0.84, SR, 0.002, 0.09)

static func part_break() -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer(0.52)
	_add(b, _burst(0.05, 691, 0.0005, 0.006, "hp", 2000.0), 0.0, 0.9)
	var parts: Array = [[310.0, 0.1, 0.55], [540.0, 0.09, 0.5], [890.0, 0.07, 0.42], [1520.0, 0.055, 0.35], [2350.0, 0.04, 0.28], [3600.0, 0.025, 0.18]]
	for p: Array in parts:
		var f: float = float(p[0])
		_add(b, DSP.make_tone(0.3, f, f * 0.97, 0.001, float(p[1]), SR, 0.0, 0.0, 1.6, 0.6), 0.0, float(p[2]))
	_add(b, DSP.make_tone(0.2, 145.0, 58.0, 0.002, 0.05, SR, 0.25), 0.0, 0.7)
	var rng: RNG = RNG.new(692)
	for i in 6:
		var t: float = rng.range_f(0.06, 0.34)
		var cd: float = rng.range_f(0.01, 0.03)
		var pop: PackedFloat32Array = DSP.filter_biquad(DSP.noise_burst(cd, rng, 0.0008, cd * 0.3, SR), "bp", rng.range_f(900.0, 2800.0), 1.2, SR)
		_add(b, pop, t, rng.range_f(0.3, 0.6))
	DSP.soft_clip(b, 1.5)
	return DSP.finalize(b, 0.88, SR, 0.001, 0.05)

# ===========================================================================
# On foot
# ===========================================================================

static func step() -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer(0.15)
	_add(b, DSP.make_tone(0.1, 115.0, 62.0, 0.002, 0.03, SR, 0.2), 0.0, 0.85)
	_add(b, _burst(0.09, 701, 0.002, 0.025, "lp", 520.0, 0.7), 0.0, 0.8)
	_add(b, _burst(0.04, 702, 0.001, 0.008, "bp", 1400.0, 1.0), 0.0, 0.25)
	return DSP.finalize(b, 0.58, SR, 0.002, 0.03)

static func gunshot() -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer(0.38)
	_add(b, _burst(0.1, 711, 0.0005, 0.008, "hp", 1800.0), 0.0, 1.0)
	_add(b, _burst(0.25, 712, 0.001, 0.045, "bp", 720.0, 0.7), 0.0, 0.95)
	_add(b, DSP.make_tone(0.26, 190.0, 52.0, 0.002, 0.06, SR, 0.3), 0.0, 0.9)
	_add(b, _burst(0.2, 713, 0.004, 0.06, "lp", 1300.0, 0.7), 0.055, 0.3)
	DSP.soft_clip(b, 2.0)
	return DSP.finalize(b, 0.92, SR, 0.001, 0.05)

static func silenced() -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer(0.18)
	_add(b, _burst(0.14, 721, 0.003, 0.024, "bp", 1900.0, 1.3), 0.0, 0.9)
	_add(b, DSP.make_tone(0.08, 260.0, 120.0, 0.002, 0.014, SR, 0.2), 0.0, 0.6)
	_add(b, _burst(0.03, 722, 0.0005, 0.004, "bp", 3600.0, 1.5), 0.012, 0.3)
	return DSP.finalize(b, 0.55, SR, 0.002, 0.03)

static func melee() -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer(0.24)
	var nz: PackedFloat32Array = DSP.white(int(round(0.15 * SR)), RNG.new(731))
	DSP.env_ad(nz, 0.025, 0.035, SR)
	_add(b, DSP.svf_sweep(nz, 950.0, 380.0, 1.2, "bp", SR), 0.0, 0.6)
	_add(b, _burst(0.12, 732, 0.001, 0.03, "lp", 720.0, 0.7), 0.045, 0.9)
	_add(b, DSP.make_tone(0.12, 165.0, 62.0, 0.002, 0.035, SR, 0.25), 0.045, 0.9)
	_add(b, _burst(0.05, 733, 0.001, 0.01, "bp", 1500.0, 1.0), 0.045, 0.35)
	DSP.soft_clip(b, 1.4)
	return DSP.finalize(b, 0.82, SR, 0.004, 0.04)

static func hurt() -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer(0.34)
	var voice: PackedFloat32Array = DSP.make_tone(0.3, 195.0, 118.0, 0.012, 0.1, SR, 0.6, 0.4, 1.02, 1.6)
	DSP.tremolo(voice, 11.0, 0.25, 0.0, SR)
	var form: PackedFloat32Array = DSP.filter_biquad(voice, "bp", 680.0, 1.3, SR)
	DSP.mix_into(form, voice, 0.35)
	_add(b, form, 0.0, 0.9)
	_add(b, _burst(0.16, 741, 0.012, 0.05, "bp", 1250.0, 1.1), 0.0, 0.35)
	DSP.soft_clip(b, 1.3)
	return DSP.finalize(b, 0.78, SR, 0.006, 0.05)

static func death() -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer(0.9)
	var voice: PackedFloat32Array = DSP.make_tone(0.6, 175.0, 68.0, 0.02, 0.3, SR, 0.6, 0.45, 1.02, 1.8)
	DSP.tremolo(voice, 8.0, 0.3, 0.0, SR)
	var form: PackedFloat32Array = DSP.filter_biquad(voice, "bp", 560.0, 1.2, SR)
	DSP.mix_into(form, voice, 0.4)
	_add(b, form, 0.0, 0.85)
	_add(b, _burst(0.4, 751, 0.02, 0.12, "bp", 900.0, 1.0), 0.0, 0.3)
	_add(b, DSP.make_tone(0.3, 95.0, 38.0, 0.004, 0.09, SR, 0.3), 0.44, 0.95)
	_add(b, _burst(0.25, 752, 0.003, 0.06, "lp", 360.0, 0.7), 0.44, 0.7)
	_add(b, _burst(0.1, 753, 0.002, 0.02, "bp", 900.0, 0.9), 0.44, 0.3)
	DSP.soft_clip(b, 1.3)
	return DSP.finalize(b, 0.82, SR, 0.006, 0.08)

static func grenade() -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer(0.44)
	var parts: Array = [[2380.0, 0.035, 0.55], [3720.0, 0.028, 0.4], [5200.0, 0.018, 0.2]]
	for p: Array in parts:
		_add(b, DSP.make_tone(0.12, float(p[0]), float(p[0]) * 0.99, 0.001, float(p[1]), SR), 0.0, float(p[2]))
	_add(b, _burst(0.02, 761, 0.0005, 0.004, "hp", 3500.0), 0.0, 0.4)
	_add(b, DSP.make_tone(0.08, 1500.0, 1460.0, 0.001, 0.022, SR, 0.2), 0.075, 0.4)
	var nz: PackedFloat32Array = DSP.white(int(round(0.22 * SR)), RNG.new(762))
	DSP.env_ad(nz, 0.05, 0.07, SR)
	_add(b, DSP.svf_sweep(nz, 500.0, 1500.0, 1.2, "bp", SR), 0.11, 0.55)
	return DSP.finalize(b, 0.8, SR, 0.002, 0.05)

static func hack_ok() -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer(0.52)
	var notes: Array = [[660.0, 0.0, 0.07, 0.5], [880.0, 0.1, 0.07, 0.5], [1320.0, 0.2, 0.28, 0.6]]
	for nt: Array in notes:
		var f: float = float(nt[0])
		var d: float = float(nt[2])
		var dk: float = 0.06 if d < 0.1 else 0.12
		_add(b, DSP.make_tone(d, f, f, 0.004, dk, SR, 0.25, 0.1), float(nt[1]), float(nt[3]))
	_add(b, _burst(0.015, 771, 0.0005, 0.003, "hp", 4000.0), 0.2, 0.2)
	DSP.echo_in_place(b, int(round(0.075 * SR)), 0.22)
	return DSP.finalize(b, 0.72, SR, 0.002, 0.06)

static func hack_fail() -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer(0.52)
	for i in 2:
		var f0: float = 190.0 - 30.0 * float(i)
		var f1: float = 140.0 - 30.0 * float(i)
		var tone: PackedFloat32Array = DSP.make_tone(0.12, f0, f1, 0.005, 0.0, SR, 0.55, 0.42)
		tone = DSP.filter_biquad(tone, "lp", 1500.0, 0.8, SR)
		DSP.fade_edges(tone, SR, 0.0, 0.012)
		_add(b, tone, float(i) * 0.17, 0.7)
	DSP.soft_clip(b, 1.6)
	return DSP.finalize(b, 0.74, SR, 0.003, 0.04)

static func door() -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer(0.58)
	var hz: PackedFloat32Array = DSP.noise_burst(0.22, RNG.new(781), 0.012, 0.07, SR)
	hz = DSP.filter_biquad(hz, "bp", 2600.0, 0.9, SR)
	_add(b, hz, 0.0, 0.6)
	var servo: PackedFloat32Array = DSP.make_tone(0.3, 220.0, 330.0, 0.03, 0.0, SR, 0.3, 0.12)
	DSP.fade_edges(servo, SR, 0.0, 0.04)
	_add(b, servo, 0.06, 0.42)
	_add(b, DSP.make_tone(0.28, 120.0, 58.0, 0.003, 0.06, SR, 0.3), 0.4, 0.9)
	_add(b, _burst(0.1, 782, 0.001, 0.025, "bp", 800.0, 0.9), 0.4, 0.55)
	_add(b, _burst(0.025, 783, 0.0005, 0.005, "hp", 2400.0), 0.4, 0.4)
	return DSP.finalize(b, 0.78, SR, 0.003, 0.05)

static func breach() -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer(1.3)
	var hiss: PackedFloat32Array = DSP.noise_burst(1.25, RNG.new(791), 0.03, 0.42, SR)
	hiss = DSP.filter_biquad(hiss, "hp", 1400.0, 0.7, SR)
	hiss = DSP.filter_biquad(hiss, "bp", 2600.0, 0.6, SR)
	for i in hiss.size():
		var t: float = float(i) / float(SR)
		var am: float = 1.0 - 0.28 * exp(-t / 0.25) * (0.5 + 0.5 * sin(TAU * 15.0 * t))
		hiss[i] *= am
	_add(b, hiss, 0.0, 1.0)
	var nz: PackedFloat32Array = DSP.white(int(round(0.9 * SR)), RNG.new(792))
	DSP.env_ad(nz, 0.04, 0.3, SR)
	_add(b, DSP.svf_sweep(nz, 2400.0, 620.0, 3.2, "bp", SR), 0.0, 0.75)
	_add(b, _burst(0.8, 793, 0.03, 0.25, "lp", 480.0, 0.7), 0.0, 0.7)
	return DSP.finalize(b, 0.86, SR, 0.004, 0.12)

static func pickup() -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer(0.3)
	_add(b, DSP.make_tone(0.14, 880.0, 880.0, 0.003, 0.055, SR, 0.22, 0.08), 0.0, 0.7)
	_add(b, DSP.make_tone(0.22, 1318.5, 1318.5, 0.003, 0.085, SR, 0.22, 0.08), 0.07, 0.75)
	_add(b, DSP.make_tone(0.18, 2637.0, 2637.0, 0.004, 0.05, SR), 0.12, 0.16)
	return DSP.finalize(b, 0.78, SR, 0.002, 0.05)

# ===========================================================================
# UI
# ===========================================================================

static func click() -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer(0.075)
	_add(b, DSP.make_tone(0.06, 1350.0, 1050.0, 0.001, 0.011, SR, 0.2), 0.0, 0.85)
	_add(b, _burst(0.012, 801, 0.0004, 0.002, "hp", 3000.0), 0.0, 0.4)
	return DSP.finalize(b, 0.62, SR, 0.001, 0.012)

static func hover() -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer(0.06)
	_add(b, DSP.make_tone(0.05, 1950.0, 1860.0, 0.002, 0.011, SR, 0.1), 0.0, 0.9)
	_add(b, _burst(0.01, 803, 0.0005, 0.002, "hp", 4000.0), 0.0, 0.2)
	return DSP.finalize(b, 0.36, SR, 0.002, 0.012)

static func confirm() -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer(0.3)
	_add(b, DSP.make_tone(0.22, 659.25, 659.25, 0.003, 0.07, SR, 0.25, 0.08), 0.0, 0.72)
	_add(b, DSP.make_tone(0.26, 987.77, 987.77, 0.003, 0.1, SR, 0.22, 0.06), 0.085, 0.78)
	_add(b, DSP.make_tone(0.2, 1975.5, 1975.5, 0.004, 0.05, SR), 0.085, 0.12)
	return DSP.finalize(b, 0.68, SR, 0.002, 0.06)

static func cancel() -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer(0.3)
	_add(b, DSP.make_tone(0.22, 587.33, 587.33, 0.003, 0.065, SR, 0.22, 0.06), 0.0, 0.72)
	_add(b, DSP.make_tone(0.28, 392.0, 392.0, 0.004, 0.1, SR, 0.22, 0.06), 0.08, 0.78)
	return DSP.finalize(b, 0.65, SR, 0.002, 0.06)

static func error() -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer(0.36)
	for i in 2:
		var tone: PackedFloat32Array = DSP.make_tone(0.11, 165.0 - 10.0 * float(i), 150.0 - 10.0 * float(i), 0.005, 0.0, SR, 0.55, 0.4)
		tone = DSP.filter_biquad(tone, "lp", 1300.0, 0.8, SR)
		DSP.fade_edges(tone, SR, 0.0, 0.012)
		_add(b, tone, float(i) * 0.16, 0.75)
	DSP.soft_clip(b, 1.6)
	return DSP.finalize(b, 0.72, SR, 0.003, 0.04)

static func toast() -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer(0.34)
	_add(b, DSP.make_tone(0.32, 880.0, 880.0, 0.005, 0.1, SR, 0.2, 0.05), 0.0, 0.75)
	_add(b, DSP.make_tone(0.3, 1318.5, 1318.5, 0.006, 0.08, SR, 0.15), 0.02, 0.4)
	return DSP.finalize(b, 0.64, SR, 0.003, 0.07)

static func scan() -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer(0.7)
	_add(b, DSP.make_tone(0.62, 420.0, 1500.0, 0.03, 0.3, SR, 0.3, 0.1, 2.0, 0.8), 0.0, 0.65)
	var nz: PackedFloat32Array = DSP.white(int(round(0.6 * SR)), RNG.new(811))
	DSP.env_ad(nz, 0.2, 0.16, SR)
	_add(b, DSP.svf_sweep(nz, 800.0, 3200.0, 2.0, "bp", SR), 0.0, 0.3)
	for i in b.size():
		var t: float = float(i) / float(SR)
		b[i] *= 0.88 + 0.12 * sin(TAU * 14.0 * t)
	_add(b, DSP.make_tone(0.3, 1680.0, 1680.0, 0.01, 0.1, SR), 0.34, 0.28)
	return DSP.finalize(b, 0.72, SR, 0.004, 0.08)

static func craft() -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer(0.58)
	_add(b, _burst(0.03, 821, 0.0005, 0.005, "hp", 2600.0), 0.0, 0.6)
	var parts: Array = [620.0, 1130.0, 1890.0, 2960.0]
	for pf: float in parts:
		_add(b, DSP.make_tone(0.16, pf, pf * 0.985, 0.001, 0.035, SR, 0.0, 0.0, 1.4, 0.5), 0.0, 0.4 / (1.0 + pf / 3000.0))
	_add(b, _burst(0.03, 822, 0.0005, 0.005, "hp", 2600.0), 0.11, 0.55)
	for pf: float in parts:
		_add(b, DSP.make_tone(0.16, pf * 1.02, pf, 0.001, 0.035, SR, 0.0, 0.0, 1.4, 0.5), 0.11, 0.36 / (1.0 + pf / 3000.0))
	_add(b, DSP.make_tone(0.32, 783.99, 783.99, 0.004, 0.1, SR, 0.25), 0.23, 0.6)
	_add(b, DSP.make_tone(0.34, 1046.5, 1046.5, 0.004, 0.12, SR, 0.25), 0.29, 0.6)
	return DSP.finalize(b, 0.8, SR, 0.001, 0.06)

static func place() -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer(0.2)
	_add(b, DSP.make_tone(0.16, 210.0, 92.0, 0.002, 0.03, SR, 0.2), 0.0, 0.9)
	_add(b, _burst(0.05, 831, 0.0006, 0.01, "bp", 1500.0, 1.1), 0.0, 0.6)
	_add(b, DSP.make_tone(0.1, 523.25, 523.25, 0.003, 0.025, SR, 0.15), 0.01, 0.3)
	return DSP.finalize(b, 0.68, SR, 0.001, 0.04)

static func remove() -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer(0.2)
	_add(b, DSP.make_tone(0.16, 720.0, 330.0, 0.003, 0.04, SR, 0.2), 0.0, 0.75)
	_add(b, _burst(0.06, 841, 0.001, 0.012, "bp", 1200.0, 1.1), 0.0, 0.45)
	return DSP.finalize(b, 0.66, SR, 0.002, 0.04)

static func build() -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer(0.66)
	var parts: Array = [420.0, 780.0, 1320.0, 2100.0]
	for pf: float in parts:
		_add(b, DSP.make_tone(0.22, pf, pf * 0.98, 0.001, 0.05, SR, 0.0, 0.0, 1.5, 0.5), 0.0, 0.42 / (1.0 + pf / 4000.0))
	_add(b, _burst(0.04, 851, 0.0005, 0.006, "hp", 2200.0), 0.0, 0.55)
	for i in 3:
		_add(b, _burst(0.02, 852 + i, 0.0004, 0.004, "hp", 3400.0), 0.08 + 0.06 * float(i), 0.42)
	var notes: Array = [523.25, 659.25, 783.99]
	for i in 3:
		_add(b, DSP.make_tone(0.3, float(notes[i]), float(notes[i]), 0.004, 0.085, SR, 0.25, 0.08), 0.28 + 0.075 * float(i), 0.5)
	DSP.echo_in_place(b, int(round(0.09 * SR)), 0.16)
	return DSP.finalize(b, 0.82, SR, 0.001, 0.06)

static func credits() -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer(0.44)
	_add(b, DSP.make_tone(0.2, 1568.0, 1568.0, 0.002, 0.045, SR, 0.35, 0.15), 0.0, 0.55)
	_add(b, _burst(0.02, 861, 0.0005, 0.003, "hp", 4000.0), 0.0, 0.3)
	_add(b, DSP.make_tone(0.38, 2093.0, 2093.0, 0.002, 0.11, SR, 0.3, 0.15), 0.075, 0.75)
	_add(b, DSP.make_tone(0.36, 3136.0, 3136.0, 0.002, 0.08, SR, 0.15), 0.075, 0.28)
	_add(b, DSP.make_tone(0.3, 1046.5, 1046.5, 0.004, 0.08, SR, 0.2), 0.075, 0.2)
	return DSP.finalize(b, 0.8, SR, 0.001, 0.07)

static func levelup() -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer(1.1)
	var notes: Array = [587.33, 698.46, 880.0, 1174.66]
	for i in notes.size():
		var f: float = float(notes[i])
		_add(b, DSP.make_tone(0.5, f, f, 0.004, 0.12 + 0.03 * float(i), SR, 0.28, 0.1, 1.0, 0.3), 0.09 * float(i), 0.62)
	_add(b, DSP.make_tone(0.5, 2349.33, 2349.33, 0.006, 0.16, SR, 0.1), 0.3, 0.28)
	_add(b, DSP.make_tone(0.8, 293.66, 293.66, 0.12, 0.4, SR, 0.3), 0.0, 0.28)
	DSP.echo_in_place(b, int(round(0.14 * SR)), 0.2)
	return DSP.finalize(b, 0.86, SR, 0.003, 0.1)

static func save() -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer(0.5)
	_add(b, DSP.make_tone(0.25, 659.25, 659.25, 0.004, 0.075, SR, 0.22, 0.06), 0.0, 0.7)
	_add(b, DSP.make_tone(0.3, 880.0, 880.0, 0.004, 0.11, SR, 0.22, 0.06), 0.1, 0.72)
	var whirr: PackedFloat32Array = DSP.noise_burst(0.2, RNG.new(871), 0.02, 0.08, SR)
	whirr = DSP.filter_biquad(whirr, "bp", 1900.0, 1.5, SR)
	DSP.tremolo(whirr, 34.0, 0.7, 0.0, SR)
	_add(b, whirr, 0.02, 0.22)
	return DSP.finalize(b, 0.66, SR, 0.003, 0.07)

# ===========================================================================
# Ambience loops (seamless: periodic tones + circular noise filtering + wrapped drops)
# ===========================================================================

static func amb_space() -> PackedFloat32Array:
	var dur: float = 8.0
	var n: int = int(round(dur * SR))
	var b: PackedFloat32Array = DSP.buffer_samples(n)
	var rng: RNG = RNG.new(931)
	var air1: PackedFloat32Array = DSP.filter_biquad_circular(DSP.white(n, rng), "bp", 2200.0, 2.2, SR)
	var air2: PackedFloat32Array = DSP.filter_biquad_circular(DSP.white(n, rng), "bp", 4300.0, 2.6, SR)
	var rum: PackedFloat32Array = DSP.filter_biquad_circular(DSP.white(n, rng), "lp", 90.0, 0.7, SR)
	for i in n:
		var t: float = float(i) / float(SR)
		var l1: float = 0.5 + 0.5 * sin(TAU * 0.125 * t)
		var l2: float = 0.5 + 0.5 * sin(TAU * 0.25 * t + 1.0)
		var l3: float = 0.5 + 0.5 * sin(TAU * 0.375 * t + 2.0)
		var drone: float = 0.42 * sin(TAU * 55.0 * t) + 0.3 * sin(TAU * 55.375 * t + 0.5) + 0.2 * sin(TAU * 82.5 * t + 1.2) * (0.6 + 0.4 * l1) + 0.12 * sin(TAU * 110.25 * t + 2.1) * (0.5 + 0.5 * l2) + 0.07 * sin(TAU * 165.0 * t + 0.9) * (0.4 + 0.6 * l3)
		b[i] = drone * (0.8 + 0.2 * l2) + rum[i] * 1.8 + air1[i] * 0.16 * (0.4 + 0.6 * l1) + air2[i] * 0.07 * (0.3 + 0.7 * l3)
	return DSP.finalize(b, 0.56, SR, 0.0, 0.0)

static func amb_planet_wind() -> PackedFloat32Array:
	var dur: float = 8.0
	var n: int = int(round(dur * SR))
	var b: PackedFloat32Array = DSP.buffer_samples(n)
	var rng: RNG = RNG.new(941)
	var base: PackedFloat32Array = DSP.white(n, rng)
	var low: PackedFloat32Array = DSP.filter_biquad_circular(base, "lp", 380.0, 0.7, SR)
	var rum: PackedFloat32Array = DSP.filter_biquad_circular(DSP.white(n, rng), "lp", 130.0, 0.7, SR)
	var hi: PackedFloat32Array = DSP.filter_biquad_circular(DSP.white(n, rng), "bp", 1700.0, 3.6, SR)
	# Circular Chamberlin band-pass with a slowly moving centre frequency (gusts).
	var band: PackedFloat32Array = DSP.buffer_samples(n)
	var damp: float = 1.0 / 1.6
	var lp: float = 0.0
	var bp: float = 0.0
	for _p in 2:
		for i in n:
			var t: float = float(i) / float(SR)
			var fc: float = 480.0 + 210.0 * sin(TAU * 0.125 * t + 0.4) + 90.0 * sin(TAU * 0.375 * t + 1.3)
			var g: float = 2.0 * sin(PI * fc / float(SR))
			var x: float = base[i]
			var hp: float = x - lp - damp * bp
			bp += g * hp
			lp += g * bp
			band[i] = bp
	for i in n:
		var t: float = float(i) / float(SR)
		var gust: float = 0.5 + 0.5 * sin(TAU * 0.25 * t + 1.1)
		var gust2: float = 0.5 + 0.5 * sin(TAU * 0.5 * t + 0.3)
		var env: float = 0.35 + 0.65 * (0.6 * gust + 0.4 * gust2)
		b[i] = band[i] * 0.8 * env + low[i] * 1.5 * (0.5 + 0.5 * env) + rum[i] * 1.2 + hi[i] * 0.12 * gust * gust * (0.4 + 0.6 * gust2)
	return DSP.finalize(b, 0.56, SR, 0.0, 0.0)

static func amb_rain() -> PackedFloat32Array:
	var dur: float = 6.0
	var n: int = int(round(dur * SR))
	var b: PackedFloat32Array = DSP.buffer_samples(n)
	var rng: RNG = RNG.new(951)
	var hiss: PackedFloat32Array = DSP.filter_biquad_circular(DSP.white(n, rng), "bp", 3200.0, 0.6, SR)
	var mid: PackedFloat32Array = DSP.filter_biquad_circular(DSP.white(n, rng), "bp", 900.0, 0.8, SR)
	for i in n:
		var t: float = float(i) / float(SR)
		var l1: float = 0.5 + 0.5 * sin(TAU * (1.0 / 6.0) * t)
		var l2: float = 0.5 + 0.5 * sin(TAU * (2.0 / 6.0) * t + 1.0)
		b[i] = hiss[i] * (0.8 + 0.2 * l1) * 0.9 + mid[i] * (0.5 + 0.3 * l2) * 0.45
	for _k in 190:
		var t: float = rng.range_f(0.0, dur)
		var amp: float = rng.range_f(0.08, 0.3)
		var fc: float = rng.range_f(1800.0, 5200.0)
		if rng.uni() < 0.3:
			var f: float = rng.range_f(750.0, 1700.0)
			var d: PackedFloat32Array = DSP.make_tone(rng.range_f(0.02, 0.05), f, f * 0.85, 0.001, rng.range_f(0.006, 0.014), SR, 0.15)
			DSP.add_wrapped(b, d, int(round(t * SR)), amp)
		else:
			var cd: float = rng.range_f(0.008, 0.028)
			var drop: PackedFloat32Array = DSP.noise_burst(cd, rng, 0.0006, cd * 0.28, SR)
			drop = DSP.filter_biquad(drop, "bp", fc, 1.6, SR)
			DSP.add_wrapped(b, drop, int(round(t * SR)), amp)
	return DSP.finalize(b, 0.52, SR, 0.0, 0.0)

static func amb_station() -> PackedFloat32Array:
	var dur: float = 8.0
	var n: int = int(round(dur * SR))
	var b: PackedFloat32Array = DSP.buffer_samples(n)
	var rng: RNG = RNG.new(961)
	var vent: PackedFloat32Array = DSP.filter_biquad_circular(DSP.white(n, rng), "bp", 700.0, 0.8, SR)
	var air: PackedFloat32Array = DSP.filter_biquad_circular(DSP.white(n, rng), "hp", 2600.0, 0.7, SR)
	for i in n:
		var t: float = float(i) / float(SR)
		var l1: float = 0.5 + 0.5 * sin(TAU * 0.25 * t)
		var l2: float = 0.5 + 0.5 * sin(TAU * 0.125 * t + 1.2)
		var hum: float = 0.3 * sin(TAU * 50.0 * t) + 0.18 * sin(TAU * 100.0 * t + 0.4) + 0.1 * sin(TAU * 150.0 * t + 0.9) + 0.05 * sin(TAU * 200.0 * t + 1.7) * (0.5 + 0.5 * l1)
		b[i] = hum * (0.85 + 0.15 * l2) + vent[i] * (0.5 + 0.3 * l1) * 0.8 + air[i] * 0.08 * (0.4 + 0.6 * l2)
	var beep1: PackedFloat32Array = DSP.make_tone(0.09, 880.0, 880.0, 0.006, 0.045, SR, 0.2)
	var beep2: PackedFloat32Array = DSP.make_tone(0.12, 1320.0, 1320.0, 0.006, 0.06, SR, 0.2)
	_add_wrap(b, beep1, 1.7, 0.16)
	_add_wrap(b, beep2, 1.82, 0.14)
	_add_wrap(b, beep2, 1.92, 0.05)
	_add_wrap(b, DSP.make_tone(0.14, 660.0, 660.0, 0.01, 0.07, SR, 0.2), 4.6, 0.14)
	_add_wrap(b, DSP.make_tone(0.14, 990.0, 990.0, 0.01, 0.07, SR, 0.2), 4.74, 0.12)
	_add_wrap(b, DSP.make_tone(0.08, 990.0, 990.0, 0.006, 0.04, SR, 0.15), 6.4, 0.1)
	_add_wrap(b, DSP.make_tone(0.7, 190.0, 150.0, 0.1, 0.25, SR, 0.5, 0.3), 3.15, 0.18)
	_add_wrap(b, DSP.make_tone(0.35, 85.0, 45.0, 0.01, 0.1, SR, 0.2), 5.6, 0.3)
	return DSP.finalize(b, 0.52, SR, 0.0, 0.0)

# ===========================================================================
# Creatures
# ===========================================================================

static func creature_a() -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer(0.78)
	var c1: PackedFloat32Array = DSP.make_tone(0.2, 1050.0, 1850.0, 0.006, 0.09, SR, 0.25, 0.1, 2.0, 1.3)
	DSP.tremolo(c1, 28.0, 0.55, 0.0, SR)
	_add(b, c1, 0.0, 0.75)
	var c2: PackedFloat32Array = DSP.make_tone(0.3, 1550.0, 1000.0, 0.008, 0.12, SR, 0.3, 0.12, 2.0, 1.0)
	DSP.tremolo(c2, 24.0, 0.5, 0.4, SR)
	_add(b, c2, 0.24, 0.8)
	var c3: PackedFloat32Array = DSP.make_tone(0.13, 1200.0, 1500.0, 0.006, 0.05, SR, 0.2, 0.0, 2.0, 0.8)
	DSP.tremolo(c3, 30.0, 0.45, 0.0, SR)
	_add(b, c3, 0.59, 0.45)
	_add(b, _burst(0.5, 971, 0.05, 0.2, "bp", 2400.0, 1.2), 0.0, 0.12)
	DSP.echo_in_place(b, int(round(0.11 * SR)), 0.2)
	return DSP.finalize(b, 0.82, SR, 0.006, 0.07)

static func creature_b() -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer(1.0)
	var growl: PackedFloat32Array = DSP.make_tone(0.9, 96.0, 68.0, 0.06, 0.0, SR, 0.65, 0.45, 1.0, 2.2)
	DSP.tremolo(growl, 21.0, 0.55, 0.0, SR)
	var form: PackedFloat32Array = DSP.filter_biquad(growl, "bp", 430.0, 1.5, SR)
	DSP.mix_into(form, growl, 0.35)
	_add(b, form, 0.0, 0.95)
	_add(b, _burst(0.8, 981, 0.08, 0.35, "lp", 420.0, 0.9), 0.0, 0.35)
	DSP.soft_clip(b, 1.5)
	return DSP.finalize(b, 0.84, SR, 0.03, 0.14)

static func creature_c() -> PackedFloat32Array:
	var b: PackedFloat32Array = DSP.buffer(0.68)
	var rng: RNG = RNG.new(991)
	var t: float = 0.0
	for k in 7:
		var f: float = 520.0 * pow(1.19, float(k)) * rng.range_f(0.96, 1.04)
		var d: float = rng.range_f(0.045, 0.07)
		_add(b, DSP.make_tone(d + 0.04, f, f * 1.18, 0.004, 0.022, SR, 0.18, 0.0, 2.0, 0.5), t, 0.55 + 0.05 * float(k))
		t += rng.range_f(0.07, 0.09)
	DSP.echo_in_place(b, int(round(0.09 * SR)), 0.22)
	return DSP.finalize(b, 0.8, SR, 0.004, 0.06)
