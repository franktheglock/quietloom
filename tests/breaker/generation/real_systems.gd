extends RefCounted
## Breaker (generation): 12 real StarSystem builds across all faction regions, ticked 120 frames
## each with the real Planet class, a camera near a planet (surface streaming), terrain_ray
## checks, setup/frame timing and full clear() orphan checks.
##
##   powershell -ExecutionPolicy Bypass -File tools\test.ps1 -Suite breaker/generation/real_systems -TimeoutSec 240

const GALAXY_SEED := 20261215
const HOST_NAME := "GenerationBreakerHost"
const FRAMES_PER_SYSTEM := 120
const NEAR_FRAMES := 60

var _first: Dictionary = {}
var _counts: Dictionary = {}
var _galaxy: Galaxy = null
var _host: Node2D = null
var _cam: Camera2D = null
var _sys: StarSystem = null
var _prev_world: Variant = null
var _prev_system: Variant = null
var _prev_camera: Variant = null

func _bad(key: String, msg: String) -> void:
	_counts[key] = int(_counts.get(key, 0)) + 1
	if not _first.has(key):
		_first[key] = msg
		print("   FAIL[%s]: %s" % [key, msg])

func _clean(t: TestCtx, key: String, ok_msg: String) -> void:
	if _first.has(key):
		t.ok(false, "%s — %d occurrences; first: %s" % [ok_msg, int(_counts.get(key, 0)), str(_first[key])])
	else:
		t.ok(true, ok_msg)

func run(t: TestCtx) -> void:
	await t.step(1)
	_galaxy = Galaxy.generate(GALAXY_SEED)
	_prev_world = Game.world
	_prev_system = Game.system
	_prev_camera = Game.camera
	var prev_override: GDScript = StarSystem.planet_script_override
	StarSystem.planet_script_override = null

	_host = Node2D.new()
	_host.name = HOST_NAME
	t.tree.root.add_child(_host)
	_cam = Camera2D.new()
	_cam.name = "BreakerCamera"
	_host.add_child(_cam)
	_cam.make_current()
	_cam.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_cam.zoom = Vector2(1.1, 1.1)
	_sys = StarSystem.new()
	_sys.name = "BreakerStarSystem"
	_host.add_child(_sys)
	Game.world = _sys
	Game.system = _sys
	Game.camera = _cam
	await t.step(1)

	# --- select 12 systems covering every region ---------------------------------------------
	var picks: Array[Dictionary] = []
	var used: Dictionary = {}
	var all_sids: Array[int] = []
	for i in _galaxy.systems.size():
		all_sids.append(i)
	var details_cache: Dictionary = {}
	for sid0 in all_sids:
		details_cache[sid0] = _galaxy.system_details(sid0)
	var other_sids: Array[int] = []
	for sid1 in all_sids:
		if sid1 != 0:
			other_sids.append(sid1)
	var quiet_c := _galaxy.quiet_center
	var quiet_r := _galaxy.quiet_radius
	var want: Array[Dictionary] = [
		{"region": "home", "n": 1, "pred": func(sid: int, s: Dictionary) -> bool: return sid == 0},
		{"region": "core", "n": 2, "pred": func(sid: int, s: Dictionary) -> bool: return sid != 0 and (s["pos"] as Vector2).length() < 34.0},
		{"region": "mid", "n": 2, "pred": func(sid: int, s: Dictionary) -> bool:
			var p: Vector2 = s["pos"]
			return sid != 0 and p.length() >= 34.0 and p.length() < 150.0 and p.distance_to(quiet_c) >= quiet_r},
		{"region": "rim", "n": 2, "pred": func(sid: int, s: Dictionary) -> bool:
			var p: Vector2 = s["pos"]
			return sid != 0 and p.length() >= 176.0 and p.distance_to(quiet_c) >= quiet_r},
		{"region": "quiet", "n": 2, "pred": func(sid: int, s: Dictionary) -> bool: return sid != 0 and (s["pos"] as Vector2).distance_to(quiet_c) < quiet_r},
		{"region": "swarm", "n": 2, "pred": func(sid: int, s: Dictionary) -> bool: return sid != 0 and str(s["faction"]) == "swarm"},
		{"region": "wreck_twist", "n": 1, "pred": func(sid: int, s: Dictionary) -> bool: return sid != 0 and str(s["twist"]) == "wreck_field"},
	]
	for w: Dictionary in want:
		var got := 0
		var want_n := int(w["n"])
		# prefer systems with planets (needed for the streaming / terrain_ray checks)
		for pass_i in 2:
			for sid2 in all_sids:
				if got >= want_n:
					break
				if used.has(sid2):
					continue
				var s2: Dictionary = _galaxy.systems[sid2]
				if not (w["pred"] as Callable).call(sid2, s2):
					continue
				var has_planet := not ((details_cache[sid2] as Dictionary).get("planets", []) as Array).is_empty()
				if pass_i == 0 and not has_planet:
					continue
				used[sid2] = true
				picks.append({"sid": sid2, "region": str(w["region"])})
				got += 1
			if got >= want_n:
				break
		if got < want_n:
			_bad("selection", "region %s: wanted %d systems, found %d" % [str(w["region"]), want_n, got])
			t.ok(false, "selection: region %s found %d/%d" % [str(w["region"]), got, want_n])
	if used.has(0):
		pass
	else:
		# 0 is in "home" pred already; ensure 0 was added first.
		_bad("selection", "home system 0 not selected")
	t.eq(picks.size(), 12, "selected 12 real systems across regions (%s)" % str(picks.map(func(p: Dictionary) -> String: return "%s:%d" % [p["region"], int(p["sid"])])))
	if picks.size() != 12:
		picks = picks.slice(0, 12)

	# --- build & tick each --------------------------------------------------------------------
	var setup_total_ms := 0.0
	var setup_worst_ms := 0.0
	var setup_worst_sid := -1
	var frame_near_sum_ms := 0.0
	var frame_near_worst_ms := 0.0
	var frame_far_sum_ms := 0.0
	var frame_far_count := 0
	var stream_multi_bodies := 0
	var stream_multi_worst := 0
	var total_frames := 0
	var ok_clear := 0
	var bodies_built := 0
	var planets_real := 0
	var moons_real := 0
	var rays_ok := 0
	var state_summary: Array[String] = []

	for pi in picks.size():
		var sid := int(picks[pi]["sid"])
		var region := str(picks[pi]["region"])
		var tag := "%s sid %d" % [region, sid]
		# --- setup (fresh system state) ---
		var t0 := Time.get_ticks_usec()
		_sys.setup(_galaxy, sid)
		var setup_ms := float(Time.get_ticks_usec() - t0) / 1000.0
		setup_total_ms += setup_ms
		if setup_ms > setup_worst_ms:
			setup_worst_ms = setup_ms
			setup_worst_sid = sid
		if _sys.sid != sid:
			_bad("sid", "%s: sys.sid %d" % [tag, _sys.sid])
		var det: Dictionary = _sys.details
		if det.is_empty():
			_bad("details", "%s: empty details after setup" % tag)
		await t.step(1)
		# counts match details
		var planets: Array = det.get("planets", [])
		var exp_bodies := 0
		for pdet_v: Variant in planets:
			exp_bodies += 1 + ((pdet_v as Dictionary).get("moons", []) as Array).size()
		if _sys.planet_nodes.size() != exp_bodies or _sys.body_entries.size() != exp_bodies:
			_bad("count_bodies", "%s: planet_nodes %d body_entries %d expected %d" % [tag, _sys.planet_nodes.size(), _sys.body_entries.size(), exp_bodies])
		if _sys.station_list.size() != (det.get("stations", []) as Array).size():
			_bad("count_stations", "%s: station_list %d details %d" % [tag, _sys.station_list.size(), (det.get("stations", []) as Array).size()])
		if _sys.wrecks.size() != (det.get("wrecks", []) as Array).size():
			_bad("count_wrecks", "%s: wrecks %d details %d" % [tag, _sys.wrecks.size(), (det.get("wrecks", []) as Array).size()])
		if _sys.fields.size() != (det.get("asteroid_fields", []) as Array).size():
			_bad("count_fields", "%s: fields %d details %d" % [tag, _sys.fields.size(), (det.get("asteroid_fields", []) as Array).size()])
		if _sys.anomaly_nodes.size() != (det.get("anomalies", []) as Array).size():
			_bad("count_anomalies", "%s: anomalies %d details %d" % [tag, _sys.anomaly_nodes.size(), (det.get("anomalies", []) as Array).size()])
		# real Planet class + station/wreck/anomaly state
		var target_planet: Planet = null
		var target_entry: Dictionary = {}
		var sys_moons := 0
		for entry: Dictionary in _sys.body_entries:
			bodies_built += 1
			var node_v: Variant = entry.get("node", null)
			if not (node_v is Planet):
				_bad("not_planet", "%s: body %s node is %s, not Planet" % [tag, str(entry.get("kind", "?")), str(node_v)])
				continue
			var pn := node_v as Planet
			if str(entry.get("kind", "")) == "moon":
				moons_real += 1
				sys_moons += 1
			else:
				planets_real += 1
				if target_planet == null:
					target_planet = pn
					target_entry = entry
			if pn.gen == null or pn.world == null or pn.store == null or pn.flora == null or pn.weather == null:
				_bad("planet_subsystems", "%s: body %s missing subsystems" % [tag, str(entry.get("name", "?"))])
		for sv: Variant in _sys.station_list:
			var st := sv as Vessel
			if st == null or not st.freeze or st.freeze_mode != RigidBody2D.FREEZE_MODE_STATIC or st.linear_velocity.length() > 0.001:
				_bad("station_state", "%s: station not frozen/static/at rest" % tag)
		for wv: Variant in _sys.wrecks:
			var w := wv as Vessel
			if w == null or not w.is_derelict or w.freeze:
				_bad("wreck_state", "%s: wreck not derelict/unfrozen" % tag)
		for av: Variant in _sys.anomaly_nodes:
			var an := av as AsteroidFieldNode.Anomaly
			if an == null or an.kind == "" or an.display_name() == "" or an.radius <= 100.0:
				_bad("anomaly_state", "%s: anomaly node malformed" % tag)

		# --- far camera: nothing streams ---
		_cam.position = _sys.arrival_point + Vector2(0.0, 480000.0)
		_cam.zoom = Vector2(0.75, 0.75)
		await t.step(3)
		if _sys.streaming_count != 0:
			_bad("far_streaming", "%s: streaming_count %d with camera far from every body" % [tag, _sys.streaming_count])
		for entry2: Dictionary in _sys.body_entries:
			var pn2_v: Variant = entry2.get("node", null)
			if pn2_v is Planet and (pn2_v as Planet).store.loaded_count() != 0:
				_bad("far_chunks", "%s: body %s loaded %d chunks while camera is far" % [tag, str(entry2.get("name", "?")), (pn2_v as Planet).store.loaded_count()])

		if target_planet != null:
			var tc: Vector2 = target_entry["center"]
			var trad := float(target_entry["radius"])
			var catmo := float(target_entry.get("atmo_height", trad * 0.18))
			var near_pos := tc + Vector2(trad * 0.32, trad * 0.17)
			_cam.position = near_pos
			_cam.zoom = Vector2(1.1, 1.1)
			await t.step(2)
			var pmode := ""
			for e3: Dictionary in _sys.body_entries:
				if e3.get("node", null) == target_planet:
					pmode = str(e3.get("mode", ""))
			if pmode != "surface":
				_bad("near_mode", "%s: target planet mode '%s' with camera near surface (zoom 1.1)" % [tag, pmode])
			if target_planet.store.loaded_count() <= 0:
				_bad("near_chunks", "%s: target planet loaded 0 chunks with camera near surface" % tag)
			if not target_planet.flora.active and target_planet.view_mode == "surface":
				_bad("near_flora", "%s: flora not active in surface mode" % tag)
			# streaming only near the camera: any body with chunks must be near the camera.
			var view_world := Vector2(1600.0, 900.0) / 1.1
			var half_diag := view_world.length() * 0.5
			var streaming_bodies := 0
			for e4: Dictionary in _sys.body_entries:
				var pn4_v: Variant = e4.get("node", null)
				if not (pn4_v is Planet):
					continue
				var pn4 := pn4_v as Planet
				var lc4 := pn4.store.loaded_count()
				if lc4 > 0:
					streaming_bodies += 1
					var c4: Vector2 = e4["center"]
					var r4 := float(e4["radius"])
					var at4 := float(e4.get("atmo_height", r4 * 0.18))
					var d4 := c4.distance_to(near_pos)
					var near_limit := r4 + at4 + 6000.0 + half_diag
					if d4 > near_limit:
						_bad("stream_far_body", "%s: body %s (%s) loaded %d chunks at distance %.0f (limit %.0f)" % [tag, str(e4.get("name", "?")), str(e4.get("kind", "?")), lc4, d4, near_limit])
				if pn4.chunks_root.get_child_count() != pn4.store.rendered_count():
					_bad("sprite_mismatch", "%s: body %s chunks_root children %d != rendered %d" % [tag, str(e4.get("name", "?")), pn4.chunks_root.get_child_count(), pn4.store.rendered_count()])
			if streaming_bodies > 1:
				stream_multi_bodies += 1
				stream_multi_worst = maxi(stream_multi_worst, streaming_bodies)
				_bad("stream_multi", "%s: camera near planet %s streams %d bodies at once (bodies: %s)" % [tag, str(target_entry.get("name", "?")), streaming_bodies, _streaming_names(near_pos, half_diag)])
			# --- terrain_ray from the camera near the planet ---
			var ray_ok := false
			for k in 28:
				var ang := TAU * float(k) / 28.0
				var dirv := Vector2(cos(ang), sin(ang))
				var to := tc + dirv * (trad * 0.97)
				var ray := _sys.terrain_ray(near_pos, to)
				if bool(ray.get("hit", false)):
					var hp: Vector2 = ray.get("pos", Vector2(NAN, NAN))
					var nrm: Vector2 = ray.get("normal", Vector2.ZERO)
					var rid := int(ray.get("id", 0))
					if hp.is_finite() and nrm.is_finite() and nrm.length() > 0.99 and rid > 0:
						ray_ok = true
						break
					else:
						_bad("ray_values", "%s: terrain_ray hit with pos %s normal %s id %d" % [tag, str(hp), str(nrm), rid])
			if not ray_ok:
				# also try starting from the planet centre side to be sure
				var ray2 := _sys.terrain_ray(tc + Vector2(-trad * 0.9, 0.0), tc + Vector2(trad * 0.9, 0.0))
				if bool(ray2.get("hit", false)):
					var hp2: Vector2 = ray2.get("pos", Vector2(NAN, NAN))
					var nrm2: Vector2 = ray2.get("normal", Vector2.ZERO)
					if hp2.is_finite() and nrm2.is_finite() and nrm2.length() > 0.99 and int(ray2.get("id", 0)) > 0:
						ray_ok = true
			if ray_ok:
				rays_ok += 1
			else:
				_bad("ray_miss", "%s: terrain_ray from camera near planet %s never hit a solid tile with finite normal" % [tag, str(target_entry.get("name", "?"))])
			# --- measure per-frame cost with a planet near the camera (60 frames) ---
			var t_near0 := Time.get_ticks_usec()
			for f in NEAR_FRAMES:
				await t.step(1)
				total_frames += 1
			var near_ms := float(Time.get_ticks_usec() - t_near0) / 1000.0 / float(NEAR_FRAMES)
			frame_near_sum_ms += near_ms
			if near_ms > frame_near_worst_ms:
				frame_near_worst_ms = near_ms
			# after 60 near frames, the loaded chunk count must stay bounded.
			var lc := target_planet.store.loaded_count()
			var bound := int(ceilf(view_world.x / 512.0) + 2.0 + 2.0 * 3.0) * int(ceilf(view_world.y / 512.0) + 2.0 + 2.0 * 3.0) + 16
			if lc > bound:
				_bad("chunk_bound", "%s: loaded chunks %d exceed bound %d" % [tag, lc, bound])
			# --- tick the rest of the 120 frames (far camera frames) ---
			_cam.position = _sys.arrival_point + Vector2(0.0, 480000.0)
			_cam.zoom = Vector2(0.75, 0.75)
			await t.step(2)
			var remain := FRAMES_PER_SYSTEM - NEAR_FRAMES - 8
			var t_far0 := Time.get_ticks_usec()
			for f2 in maxi(remain, 0):
				await t.step(1)
				total_frames += 1
			if remain > 0:
				frame_far_sum_ms += float(Time.get_ticks_usec() - t_far0) / 1000.0 / float(remain)
				frame_far_count += 1
			state_summary.append("%s:%d p=%d/m=%d st=%d wr=%d an=%d fd=%d setup=%.1fms near=%.2fms" % [region, sid, planets.size(), sys_moons, _sys.station_list.size(), _sys.wrecks.size(), _sys.anomaly_nodes.size(), _sys.fields.size(), setup_ms, near_ms])
		else:
			# no planets in this system: still tick 120 frames.
			var t_far1 := Time.get_ticks_usec()
			for f3 in FRAMES_PER_SYSTEM - 4:
				await t.step(1)
				total_frames += 1
			frame_far_sum_ms += float(Time.get_ticks_usec() - t_far1) / 1000.0 / float(FRAMES_PER_SYSTEM - 4)
			frame_far_count += 1
			state_summary.append("%s:%d no-planets setup=%.1fms" % [region, sid, setup_ms])

		# --- clear() frees everything; no orphans left behind ---
		var tracked: Array[Node] = []
		for pv: Variant in _sys.planet_nodes:
			if pv is Node:
				tracked.append(pv as Node)
		for sv2: Variant in _sys.station_list:
			if sv2 is Node:
				tracked.append(sv2 as Node)
		for wv2: Variant in _sys.wrecks:
			if wv2 is Node:
				tracked.append(wv2 as Node)
		for fv: Variant in _sys.fields:
			if fv is Node:
				tracked.append(fv as Node)
		for av2: Variant in _sys.anomaly_nodes:
			if av2 is Node:
				tracked.append(av2 as Node)
		if _sys.star is Node:
			tracked.append(_sys.star as Node)
		if _sys.background is Node:
			tracked.append(_sys.background as Node)
		var orphan_before := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
		_sys.clear()
		await t.step(4)
		var orphans_after := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
		var still_valid := 0
		for n2: Node in tracked:
			if is_instance_valid(n2):
				still_valid += 1
		if still_valid != 0:
			_bad("clear_orphans", "%s: %d/%d tracked nodes still valid after clear()+4 frames (e.g. %s)" % [tag, still_valid, tracked.size(), str(tracked[0].name) if tracked.size() > 0 else "?"])
		if _sys.get_child_count() != 0:
			_bad("clear_children", "%s: StarSystem still has %d children after clear()" % [tag, _sys.get_child_count()])
		if orphans_after > orphan_before:
			_bad("orphan_monitor", "%s: orphan node monitor rose %d -> %d after clear()" % [tag, orphan_before, orphans_after])
		if _sys.planet_nodes.size() != 0 or _sys.station_list.size() != 0 or _sys.wrecks.size() != 0 or _sys.fields.size() != 0 or _sys.anomaly_nodes.size() != 0 or _sys.star != null or _sys.background != null or _sys.sid != -1 or not _sys.details.is_empty():
			_bad("clear_fields", "%s: clear() left lists/fields populated" % tag)
		else:
			ok_clear += 1

	# --- summary ---
	for line: String in state_summary:
		print("   ", line)
	var setup_avg := setup_total_ms / float(maxi(picks.size(), 1))
	var near_avg := frame_near_sum_ms / float(maxi(picks.size(), 1))
	var far_avg := frame_far_sum_ms / float(maxi(frame_far_count, 1))
	print("   timing: setup avg %.2f ms worst %.2f ms (sid %d); near-planet frame avg %.3f ms worst %.3f ms; far frame avg %.3f ms; total frames %d" % [setup_avg, setup_worst_ms, setup_worst_sid, near_avg, frame_near_worst_ms, far_avg, total_frames])
	print("   bodies: %d built (%d planets + %d moons are real Planet nodes), terrain_ray ok %d/%d, clears ok %d/%d, multi-body streaming systems %d (worst bodies %d)" % [bodies_built, planets_real, moons_real, rays_ok, picks.size(), ok_clear, picks.size(), stream_multi_bodies, stream_multi_worst])

	_clean(t, "selection", "12 systems selected across home/core/mid/rim/quiet/swarm/wreck regions")
	_clean(t, "sid", "setup() selects the requested system id")
	_clean(t, "details", "setup() generated non-empty details")
	_clean(t, "count_bodies", "planet_nodes/body_entries match details (planets + moons)")
	_clean(t, "count_stations", "station_list matches details")
	_clean(t, "count_wrecks", "wrecks match details")
	_clean(t, "count_fields", "fields match details")
	_clean(t, "count_anomalies", "anomaly_nodes match details")
	_clean(t, "not_planet", "every planet/moon node is a real Planet instance")
	_clean(t, "planet_subsystems", "every body has gen/world/store/flora/weather")
	_clean(t, "station_state", "every station is frozen (static) and at rest")
	_clean(t, "wreck_state", "every wreck is derelict and unfrozen")
	_clean(t, "anomaly_state", "every anomaly node has kind/name/radius")
	_clean(t, "far_streaming", "far camera: no system streaming")
	_clean(t, "far_chunks", "far camera: no body has loaded chunks")
	_clean(t, "near_mode", "near camera: target planet is in surface mode")
	_clean(t, "near_chunks", "near camera: target planet streams chunks")
	_clean(t, "near_flora", "near camera: flora active in surface mode")
	_clean(t, "stream_far_body", "only bodies near the camera stream terrain chunks")
	_clean(t, "stream_multi", "camera near one planet streams only that body (no overlapping body discs)")
	_clean(t, "sprite_mismatch", "chunk sprite nodes match rendered chunk count")
	_clean(t, "ray_values", "terrain_ray hits carry finite pos/normal and a tile id")
	_clean(t, "ray_miss", "terrain_ray from a camera near a planet hits its surface")
	_clean(t, "chunk_bound", "loaded chunk count stays bounded after 60 near frames")
	_clean(t, "clear_orphans", "clear() frees every owned node (no tracked node survives)")
	_clean(t, "clear_children", "clear() removes every owned child immediately")
	_clean(t, "orphan_monitor", "clear() does not increase the orphan node monitor")
	_clean(t, "clear_fields", "clear() empties lists and resets fields")
	t.eq(ok_clear, picks.size(), "all %d systems cleared cleanly" % picks.size())

	# --- cleanup ---
	StarSystem.planet_script_override = prev_override
	if is_instance_valid(_sys):
		_sys.clear()
		_sys.queue_free()
	if is_instance_valid(_cam):
		_cam.queue_free()
	if is_instance_valid(_host):
		_host.queue_free()
	Game.world = _prev_world
	Game.system = _prev_system
	Game.camera = _prev_camera
	await t.step(3)

func _streaming_names(near_pos: Vector2, half_diag: float) -> String:
	var names: Array[String] = []
	for e: Dictionary in _sys.body_entries:
		var pv: Variant = e.get("node", null)
		if pv is Planet and (pv as Planet).store.loaded_count() > 0:
			var c: Vector2 = e["center"]
			var r := float(e["radius"])
			var at := float(e.get("atmo_height", r * 0.18))
			names.append("%s %s r=%.0f dist=%.0f mode=%s chunks=%d" % [str(e.get("kind", "?")), str(e.get("name", "?")), r, c.distance_to(near_pos), str(e.get("mode", "?")), (pv as Planet).store.loaded_count()])
	return "; ".join(names)
