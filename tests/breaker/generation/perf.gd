extends RefCounted
## Breaker (generation): performance measurements.
##   Galaxy.generate timing over 100 seeds; StarSystem setup for 5 systems; streaming 10 chunks
##   (generation and generation+texture); 600 frames on a planet surface with flora, creatures
##   and forced storm weather at High settings (particles = 1.0), reporting ms/frame and node counts.
##
##   powershell -ExecutionPolicy Bypass -File tools\test.ps1 -Suite breaker/generation/perf -TimeoutSec 240

const GALAXY_SEED := 20261215
const GALAXY_TIMED := 100
const SURFACE_FRAMES := 600

func run(t: TestCtx) -> void:
	await t.step(1)
	var host := Node2D.new()
	host.name = "PerfHost"
	t.tree.root.add_child(host)
	var prev_world: Variant = Game.world
	var prev_system: Variant = Game.system
	var prev_camera: Variant = Game.camera
	var prev_particles: Variant = Settings.data.get("particles", 1.0)

	# --- 1. Galaxy.generate timing ---
	Galaxy.generate(GALAXY_SEED)
	var gal_total := 0.0
	var gal_worst := 0.0
	var gal_worst_seed := 0
	var grng := RandomNumberGenerator.new()
	grng.seed = 0x9E3779B9
	for i in GALAXY_TIMED:
		var sd := GALAXY_SEED + i * 7919 if i > 0 else GALAXY_SEED
		if i > 5:
			sd = ((grng.randi() & 0xffffffff) << 32) | (grng.randi() & 0xffffffff)
		var t0 := Time.get_ticks_usec()
		var g := Galaxy.generate(sd)
		var ms := float(Time.get_ticks_usec() - t0) / 1000.0
		gal_total += ms
		if ms > gal_worst:
			gal_worst = ms
			gal_worst_seed = sd
		if g.systems.size() != Galaxy.SYSTEM_COUNT:
			t.ok(false, "galaxy seed %d produced %d systems" % [sd, g.systems.size()])
	var gal_avg := gal_total / float(GALAXY_TIMED)
	print("   Galaxy.generate: %d seeds, avg %.2f ms, worst %.2f ms (seed %d)" % [GALAXY_TIMED, gal_avg, gal_worst, gal_worst_seed])
	t.lt(gal_worst, 80.0, "Galaxy.generate worst %.2f ms < 80 ms" % gal_worst)

	# --- 2. StarSystem setup for 5 systems ---
	var galaxy := Galaxy.generate(GALAXY_SEED)
	var cam := Camera2D.new()
	cam.name = "PerfCamera"
	cam.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	host.add_child(cam)
	cam.position = Vector2(0.0, 480000.0)
	cam.zoom = Vector2(0.75, 0.75)
	var sys := StarSystem.new()
	sys.name = "PerfSystem"
	host.add_child(sys)
	Game.world = sys
	Game.system = sys
	Game.camera = cam
	await t.step(1)
	var sids: Array[int] = [0]
	for sid in galaxy.systems.size():
		if sids.size() >= 5:
			break
		if sid == 0 or sids.has(sid):
			continue
		var det := galaxy.system_details(sid)
		if (det.get("planets", []) as Array).is_empty():
			continue
		var s := galaxy.system(sid)
		var wanted_region := sids.size() - 1
		match wanted_region:
			1:
				if str(s.get("faction", "")) != "meridian":
					continue
			2:
				if str(s.get("faction", "")) == "meridian":
					continue
			3:
				if str(s.get("faction", "")) != "rust" and str(s.get("faction", "")) != "none":
					continue
			4:
				if str(s.get("faction", "")) != "swarm" and str(s.get("faction", "")) != "vael" and str(s.get("faction", "")) != "korrun":
					continue
		sids.append(sid)
	for extra in galaxy.systems.size():
		if sids.size() >= 5:
			break
		if not sids.has(extra):
			sids.append(extra)
	var setup_total := 0.0
	var setup_worst := 0.0
	var setup_worst_sid := -1
	var setup_parts: Array[String] = []
	for sid_v: int in sids.slice(0, 5):
		var t1 := Time.get_ticks_usec()
		sys.setup(galaxy, sid_v)
		var ms1 := float(Time.get_ticks_usec() - t1) / 1000.0
		setup_total += ms1
		if ms1 > setup_worst:
			setup_worst = ms1
			setup_worst_sid = sid_v
		setup_parts.append("sid %d: %.1f ms (%d bodies, %d stations)" % [sid_v, ms1, sys.planet_nodes.size(), sys.station_list.size()])
		await t.step(1)
		sys.clear()
		await t.step(2)
	var setup_avg := setup_total / 5.0
	print("   StarSystem.setup (5 systems): avg %.2f ms, worst %.2f ms (sid %d) [%s]" % [setup_avg, setup_worst, setup_worst_sid, ", ".join(setup_parts)])
	t.lt(setup_worst, 1000.0, "StarSystem.setup worst %.2f ms < 1000 ms" % setup_worst)
	sys.queue_free()
	cam.queue_free()
	await t.step(2)

	# --- 3. Streaming 10 chunks: generation and generation+texture ---
	var cp := Planet.new()
	cp.setup(0xC4A2, "verdant", 16000.0, Vector2.ZERO)
	host.add_child(cp)
	await t.step(1)
	var ct := floori(16000.0 / 16.0 / 32.0)
	var chunk_coords: Array[Vector2i] = []
	for i in 10:
		chunk_coords.append(Vector2i(ct - 3 + (i % 5), ct - 1 + i / 5))
	# warm-up one chunk gen + one render
	cp.gen.generate_chunk(chunk_coords[0])
	cp.store.load_chunk(Vector2i(ct + 6, ct + 6))
	cp.store.unload_chunk(Vector2i(ct + 6, ct + 6))
	var gen_total_ms := 0.0
	var gen_worst_ms := 0.0
	for cc: Vector2i in chunk_coords:
		var tg := Time.get_ticks_usec()
		var data := cp.gen.generate_chunk(cc)
		var gms := float(Time.get_ticks_usec() - tg) / 1000.0
		gen_total_ms += gms
		gen_worst_ms = maxf(gen_worst_ms, gms)
		if data.size() != 1024:
			t.ok(false, "generate_chunk returned %d bytes" % data.size())
	var load_total_ms := 0.0
	var load_worst_ms := 0.0
	for cc2: Vector2i in chunk_coords:
		var tl := Time.get_ticks_usec()
		cp.store.load_chunk(cc2)
		var lms := float(Time.get_ticks_usec() - tl) / 1000.0
		load_total_ms += lms
		load_worst_ms = maxf(load_worst_ms, lms)
	var gen_avg := gen_total_ms / 10.0
	var load_avg := load_total_ms / 10.0
	print("   streaming 10 chunks: generate_chunk avg %.3f ms worst %.3f ms; load_chunk (gen+texture+sprite) avg %.3f ms worst %.3f ms" % [gen_avg, gen_worst_ms, load_avg, load_worst_ms])
	t.lt(load_avg, 12.0, "load_chunk avg %.3f ms < 12 ms (headless)" % load_avg)
	cp.queue_free()
	await t.step(2)

	# --- 4. 600 frames on a planet surface (flora + creatures + storm weather, High defaults) ---
	Settings.data["particles"] = 1.0
	var p := Planet.new()
	p.name = "PerfSurface"
	p.setup(0xF00D, "verdant", 16000.0, Vector2.ZERO)
	host.add_child(p)
	await t.step(1)
	p.set_view_mode("surface")
	var view := Vector2(1600.0, 900.0) / 0.8
	var cam_pos := p.center + Vector2(-2200.0, -1200.0)
	var cam_dir := Vector2(0.85, 0.53).normalized()
	var half := 8000.0
	p.weather.force_weather("storm", 900.0)
	# let the weather ramp reach full intensity and warm streaming
	for i in 10:
		p.update_streaming(cam_pos, view, 0.8)
		await t.step(1)
	var nodes_before := int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))
	var orphans_before := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	var frame_total_us := 0
	var frame_worst_us := 0
	var update_total_us := 0
	var update_worst_us := 0
	var peak_chunks := 0
	var peak_creatures := 0
	var peak_plants := 0
	var peak_weather_int := 0.0
	var bound := int(ceilf(view.x / 512.0) + 2.0 + 6.0) * int(ceilf(view.y / 512.0) + 2.0 + 6.0)
	for f in SURFACE_FRAMES:
		cam_pos += cam_dir * 12.0
		if absf(cam_pos.x - p.center.x) > half:
			cam_dir.x = -cam_dir.x
			cam_pos.x = p.center.x + signf(cam_pos.x - p.center.x) * half
		if absf(cam_pos.y - p.center.y) > half:
			cam_dir.y = -cam_dir.y
			cam_pos.y = p.center.y + signf(cam_pos.y - p.center.y) * half
		var t_iter0 := Time.get_ticks_usec()
		p.update_streaming(cam_pos, view, 0.8)
		var upd_us := Time.get_ticks_usec() - t_iter0
		update_total_us += upd_us
		update_worst_us = maxi(update_worst_us, upd_us)
		await t.step(1)
		var frame_us := Time.get_ticks_usec() - t_iter0
		frame_total_us += frame_us
		frame_worst_us = maxi(frame_worst_us, frame_us)
		peak_chunks = maxi(peak_chunks, p.store.loaded_count())
		peak_creatures = maxi(peak_creatures, p.creatures.size())
		peak_plants = maxi(peak_plants, p.flora.plant_count())
		peak_weather_int = maxf(peak_weather_int, p.weather.intensity)
		if p.store.loaded_count() > bound:
			t.ok(false, "perf surface frame %d: chunks %d over bound %d" % [f, p.store.loaded_count(), bound])
		if p.chunks_root.get_child_count() != p.store.rendered_count():
			t.ok(false, "perf surface frame %d: sprite count %d != rendered %d" % [f, p.chunks_root.get_child_count(), p.store.rendered_count()])
		if f % 120 == 0:
			var tint := p.current_tint()
			if not (is_finite(tint.r) and is_finite(tint.g) and is_finite(tint.b) and is_finite(p.weather.intensity)):
				t.ok(false, "perf surface frame %d: non-finite weather/tint" % f)
	var frame_avg_ms := float(frame_total_us) / 1000.0 / float(SURFACE_FRAMES)
	var frame_worst_ms := float(frame_worst_us) / 1000.0
	var update_avg_ms := float(update_total_us) / 1000.0 / float(SURFACE_FRAMES)
	var update_worst_ms := float(update_worst_us) / 1000.0
	var nodes_after := int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))
	var orphans_after := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	var total_children := _count_descendants(p)
	print("   surface 600f (verdant r=16000, storm, particles=%.2f gfx=%s): full-frame avg %.3f ms, worst %.3f ms (update_streaming avg %.3f ms worst %.3f ms)" % [float(Settings.get_value("particles")), str(Settings.get_value("gfx_preset")), frame_avg_ms, frame_worst_ms, update_avg_ms, update_worst_ms])
	print("   surface nodes: total %.0f -> %.0f (delta %d), planet subtree %d, chunks %d (peak %d), flora plants peak %d (cells %d), creatures peak %d, weather intensity peak %.2f, orphans %d -> %d, bound %d" % [float(nodes_before), float(nodes_after), nodes_after - nodes_before, total_children, p.store.loaded_count(), peak_chunks, peak_plants, p.flora.cell_count(), peak_creatures, peak_weather_int, orphans_before, orphans_after, bound])
	t.lt(frame_avg_ms, 8.0, "surface 600-frame avg %.3f ms/frame < 8 ms (headless)" % frame_avg_ms)
	t.gt(float(peak_plants), 0.0, "flora active during perf surface run (peak %d plants)" % peak_plants)
	t.gt(float(peak_creatures), 0.0, "creatures active during perf surface run (peak %d)" % peak_creatures)
	t.gt(peak_weather_int, 0.9, "storm weather reached full intensity (%.2f)" % peak_weather_int)
	t.ok(orphans_after <= orphans_before + 2, "orphan nodes did not grow during surface run (%d -> %d)" % [orphans_before, orphans_after])

	# cleanup
	p.queue_free()
	await t.step(2)
	Settings.data["particles"] = prev_particles
	Sfx.stop_all()
	OS.delay_msec(80)
	if is_instance_valid(host):
		host.queue_free()
	await t.step(2)
	Game.world = prev_world
	Game.system = prev_system
	Game.camera = prev_camera

func _count_descendants(n: Node) -> int:
	var c := 1
	for ch: Node in n.get_children():
		c += _count_descendants(ch)
	return c
