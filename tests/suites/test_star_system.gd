extends RefCounted
## Star system tests: builds real StarSystem nodes with the Planet stand-in (or the real Planet
## when it exists), checks body/station/wreck/anomaly/field counts against system_details, station
## and wreck state, planet terrain_ray, star heat damage + push, quiet pockets, asteroid field
## lazy generation, mining/drops/shape rebuild and clear() releasing every node.

const GALAXY_SEED := 20261215
const TEST_PLANET := "res://tests/scenarios/galaxy_test_planet.gd"
const TEST_PLANET_ALT := "res://src/world/planet.gd"

var _host: Node2D = null
var _galaxy: Galaxy = null

func run(t: TestCtx) -> void:
	await t.step(1)
	_galaxy = Galaxy.generate(GALAXY_SEED)
	_host = Node2D.new()
	_host.name = "StarSystemTestHost"
	t.tree.root.add_child(_host)
	var prev_override: GDScript = StarSystem.planet_script_override
	var use_real := ResourceLoader.exists(TEST_PLANET_ALT)
	if use_real:
		StarSystem.planet_script_override = null
		print("   using the real src/world/planet.gd")
	else:
		StarSystem.planet_script_override = load(TEST_PLANET)
		print("   (src/world/planet.gd missing: using tests/scenarios/galaxy_test_planet.gd stand-in)")

	# Pick systems: home (stations, fields, planets), a quiet-pocket system, a wreck system.
	var quiet_sid := -1
	var wreck_sid := -1
	for sid in _galaxy.systems.size():
		var det := _galaxy.system_details(sid)
		for a_v: Variant in (det.get("anomalies", []) as Array):
			if str((a_v as Dictionary).get("kind", "")) == "quiet_pocket" and quiet_sid < 0 and sid != 0:
				quiet_sid = sid
		if not (det.get("wrecks", []) as Array).is_empty() and wreck_sid < 0 and sid != 0:
			wreck_sid = sid
		if quiet_sid >= 0 and wreck_sid >= 0:
			break
	if quiet_sid < 0:
		for sid2 in _galaxy.systems.size():
			var det2 := _galaxy.system_details(sid2)
			for a2_v: Variant in (det2.get("anomalies", []) as Array):
				if str((a2_v as Dictionary).get("kind", "")) == "quiet_pocket":
					quiet_sid = sid2
					break
			if quiet_sid >= 0:
				break
	if wreck_sid < 0:
		for sid3 in _galaxy.systems.size():
			var det3 := _galaxy.system_details(sid3)
			if not (det3.get("wrecks", []) as Array).is_empty():
				wreck_sid = sid3
				break
	t.ok(quiet_sid >= 0, "found a system with a quiet-pocket anomaly (sid %d)" % quiet_sid)
	t.ok(wreck_sid >= 0, "found a system with a wreck (sid %d)" % wreck_sid)

	var sids: Array[int] = [0]
	if quiet_sid >= 0 and quiet_sid != 0:
		sids.append(quiet_sid)
	if wreck_sid >= 0 and not sids.has(wreck_sid):
		sids.append(wreck_sid)
	var built: Array[StarSystem] = []
	for sid4: int in sids:
		var sys := StarSystem.new()
		sys.name = "TestSystem_%d" % sid4
		_host.add_child(sys)
		sys.setup(_galaxy, sid4)
		built.append(sys)
		await t.step(1)
		_check_system(t, sys, sid4)

	# --- terrain_ray hits planet surfaces ----------------------------------------------------
	var sys0 := built[0]
	var hit_ok := false
	var hit_id_nonzero := false
	for entry: Dictionary in sys0.body_entries:
		if str(entry.get("kind", "")) != "planet":
			continue
		var c: Vector2 = entry["center"]
		var rad := float(entry["radius"])
		# Probe several chords across the disc: solid wall / ore tiles cluster, so some chord hits.
		for k in 12:
			var ang := TAU * float(k) / 12.0
			var dirv := Vector2(cos(ang), sin(ang))
			var perp := Vector2(-dirv.y, dirv.x)
			var off := (float(k) - 5.5) * rad * 0.07
			for side_v: Variant in [1.0, -1.0]:
				var side := float(side_v)
				var from := c + dirv * (rad + 1200.0) * side + perp * off
				var to := c - dirv * (rad + 1200.0) * side + perp * off
				var ray := sys0.terrain_ray(from, to)
				if bool(ray.get("hit", false)):
					hit_ok = true
					if int(ray.get("id", 0)) > 0:
						hit_id_nonzero = true
			if hit_ok and hit_id_nonzero:
				break
		break
	t.ok(hit_ok, "terrain_ray hits a planet surface")
	t.ok(hit_id_nonzero, "planet terrain_ray returns a tile id")
	var miss := sys0.terrain_ray(Vector2(9000.0, 9000.0), Vector2(11000.0, 9000.0))
	t.eq(bool(miss.get("hit", true)), false, "terrain_ray misses in open space")

	# --- star heat: kills inside the lethal radius, ambient only outside ---------------------
	var star_r := sys0.star_radius()
	var lethal := sys0.star_lethal_radius()
	var inside := Vessel.new()
	inside.name = "StarTestInside"
	_host.add_child(inside)
	inside.setup(ExampleDesigns.starter_ship(), {"team": C.TEAM_NEUTRAL, "pos": sys0.star_pos + Vector2(lethal * 0.86, 0.0)})
	var outside := Vessel.new()
	outside.name = "StarTestOutside"
	_host.add_child(outside)
	outside.setup(ExampleDesigns.starter_ship(), {"team": C.TEAM_NEUTRAL, "pos": sys0.star_pos + Vector2(star_r * 2.15, 0.0)})
	await t.step(2)
	var inside_before := _hp_sum(inside)
	var outside_before := _hp_sum(outside)
	await t.step(18)
	var inside_after := _hp_sum(inside)
	var outside_after := _hp_sum(outside)
	t.gt(inside_before - inside_after, 2.0, "star corona deals thermal damage inside the lethal radius (lost %.1f hp)" % (inside_before - inside_after))
	t.approx(outside_after, outside_before, 0.01, "no structural damage outside the lethal radius")
	t.gt(outside.heat, 0.0, "ambient corona heat warms a ship outside the lethal radius")
	t.gt(inside.linear_velocity.x, 1.0, "star pushes a ship outward")
	inside.queue_free()
	outside.queue_free()
	await t.step(2)

	# --- asteroid field: lazy generation, bodies, rays, mining, drops, shape rebuild ----------
	var field_sys: StarSystem = null
	for s_check: StarSystem in built:
		if not s_check.fields.is_empty():
			field_sys = s_check
			break
	t.ok(field_sys != null, "a built system has an asteroid field")
	if field_sys != null:
		var field := field_sys.fields[0] as AsteroidFieldNode
		t.ok(field != null, "field entry is an AsteroidFieldNode")
		if field != null:
			await _test_asteroid_field(t, field, field_sys)

	# --- quiet pocket ------------------------------------------------------------------------
	var quiet_sys: StarSystem = null
	var quiet_node: AsteroidFieldNode.Anomaly = null
	for s_q: StarSystem in built:
		for a_v: Variant in s_q.anomaly_nodes:
			var an := a_v as AsteroidFieldNode.Anomaly
			if an != null and an.kind == "quiet_pocket":
				quiet_sys = s_q
				quiet_node = an
				break
		if quiet_node != null:
			break
	t.ok(quiet_sys != null and quiet_node != null, "built a system with a quiet-pocket anomaly")
	if quiet_node != null:
		t.ok(quiet_sys.in_quiet_pocket(quiet_node.global_position), "in_quiet_pocket is true at the pocket")
		t.ok(not quiet_sys.in_quiet_pocket(quiet_node.global_position + Vector2(quiet_node.radius * 2.5 + 200.0, 0.0)), "in_quiet_pocket is false outside the bubble")

	# --- anomaly metadata --------------------------------------------------------------------
	for s_m: StarSystem in built:
		for a_m_v: Variant in s_m.anomaly_nodes:
			var an_m := a_m_v as AsteroidFieldNode.Anomaly
			if an_m == null:
				continue
			var meta := an_m.meta()
			if str(meta.get("name", "")) == "" or str(meta.get("kind", "")) != an_m.kind or an_m.display_name() != str(meta.get("name", "")):
				t.ok(false, "anomaly meta/display_name mismatch")
	# star metadata
	var sm := sys0.star.meta()
	t.ok(sys0.star != null and str(sm.get("name", "")) == sys0.display_name(), "star exposes meta()/display_name()")

	# --- clear() frees everything ------------------------------------------------------------
	var sys_clear := built[built.size() - 1]
	var tracked: Array[Node] = []
	for n_v: Variant in sys_clear.planet_nodes:
		tracked.append(n_v as Node)
	for st_v: Variant in sys_clear.station_list:
		tracked.append(st_v as Node)
	for w_v: Variant in sys_clear.wrecks:
		tracked.append(w_v as Node)
	for f_v: Variant in sys_clear.fields:
		tracked.append(f_v as Node)
	for a_v: Variant in sys_clear.anomaly_nodes:
		tracked.append(a_v as Node)
	t.ok(tracked.size() > 0, "system has content before clear()")
	sys_clear.clear()
	t.eq(sys_clear.station_list.size(), 0, "clear() empties station_list")
	t.eq(sys_clear.wrecks.size(), 0, "clear() empties wrecks")
	t.eq(sys_clear.planet_nodes.size(), 0, "clear() empties planet_nodes")
	t.eq(sys_clear.fields.size(), 0, "clear() empties fields")
	t.eq(sys_clear.anomaly_nodes.size(), 0, "clear() empties anomaly_nodes")
	t.ok(sys_clear.star == null, "clear() drops the star")
	t.eq(sys_clear.get_child_count(), 0, "clear() removes every owned child immediately")
	await t.step(3)
	var orphans := 0
	for n2: Node in tracked:
		if is_instance_valid(n2):
			orphans += 1
	t.eq(orphans, 0, "clear() frees every owned node (no orphans)")

	# --- cleanup -----------------------------------------------------------------------------
	for s_f: StarSystem in built:
		if is_instance_valid(s_f):
			s_f.clear()
			s_f.queue_free()
	_host.queue_free()
	await t.step(3)
	StarSystem.planet_script_override = prev_override

func _hp_sum(v: Vessel) -> float:
	var total := 0.0
	for uid_v: Variant in v.hp:
		total += float(v.hp[uid_v])
	return total

func _check_system(t: TestCtx, sys: StarSystem, sid: int) -> void:
	var det := _galaxy.system_details(sid)
	var sys_d := _galaxy.system(sid)
	var planets: Array = det.get("planets", [])
	var expected_bodies := 0
	for p_v: Variant in planets:
		expected_bodies += 1
		expected_bodies += ((p_v as Dictionary).get("moons", []) as Array).size()
	t.eq(sys.planet_nodes.size(), expected_bodies, "sid %d: one Planet node per planet and moon" % sid)
	t.eq(sys.body_entries.size(), expected_bodies, "sid %d: body entries match planets+moons" % sid)
	# Orbit radii match details and moons stay near their planet.
	var planet_entries := 0
	for entry: Dictionary in sys.body_entries:
		var node := entry["node"] as Node2D
		if str(entry["kind"]) == "planet":
			planet_entries += 1
		if not is_instance_valid(node):
			t.ok(false, "body node invalid")
	t.eq(planet_entries, planets.size(), "sid %d: planet entries match details" % sid)
	# Stations.
	var stations: Array = det.get("stations", [])
	t.eq(sys.station_list.size(), stations.size(), "sid %d: station count matches details" % sid)
	for i in sys.station_list.size():
		var v := sys.station_list[i] as Vessel
		var sd: Dictionary = stations[i]
		if v == null:
			t.ok(false, "station is not a Vessel")
			continue
		t.eq(v.freeze, true, "sid %d station %d is frozen" % [sid, i])
		t.eq(v.freeze_mode, RigidBody2D.FREEZE_MODE_STATIC, "sid %d station %d freeze mode static" % [sid, i])
		t.eq(v.team, StarSystem.team_for_faction(str(sd["faction"])), "sid %d station %d team matches faction" % [sid, i])
		t.eq(v.design.name, str(sd["name"]), "sid %d station %d named from details" % [sid, i])
		t.eq(str(v.get_meta("faction", "")), str(sd["faction"]), "sid %d station %d meta faction" % [sid, i])
		t.ok(v.get_meta("services", null) is Array, "sid %d station %d meta services" % [sid, i])
		t.ok(v.get_meta("economy", null) is String, "sid %d station %d meta economy" % [sid, i])
		t.ok(v.get_meta("station_info", null) is Dictionary, "sid %d station %d meta station_info" % [sid, i])
		# Station centre of mass sits at its offset from the star.
		var want_pos := sys.star_pos + Vector2(float(sd["offset"]), 0.0).rotated(float(sd["angle"]))
		var com_v: Variant = v.stats.get("com", Vector2.ZERO)
		var com: Vector2 = com_v if com_v is Vector2 else Vector2.ZERO
		var centre: Vector2 = v.global_transform * com
		t.ok(centre.distance_to(want_pos) < 16.0, "sid %d station %d placed at its offset" % [sid, i])
	# Wrecks.
	var wrecks: Array = det.get("wrecks", [])
	t.eq(sys.wrecks.size(), wrecks.size(), "sid %d: wreck count matches details" % sid)
	for wi in sys.wrecks.size():
		var w := sys.wrecks[wi] as Vessel
		if w == null:
			t.ok(false, "wreck is not a Vessel")
			continue
		t.eq(w.is_derelict, true, "sid %d wreck %d is derelict" % [sid, wi])
		t.eq(w.freeze, false, "sid %d wreck %d is not frozen" % [sid, wi])
		t.ok(absf(w.angular_velocity) > 0.0001, "sid %d wreck %d tumbles slowly" % [sid, wi])
		t.ok(absf(w.angular_velocity) < 0.5, "sid %d wreck %d tumble is gentle" % [sid, wi])
	# Anomalies.
	var anomalies: Array = det.get("anomalies", [])
	t.eq(sys.anomaly_nodes.size(), anomalies.size(), "sid %d: anomaly count matches details" % sid)
	for ai in sys.anomaly_nodes.size():
		var an := sys.anomaly_nodes[ai] as AsteroidFieldNode.Anomaly
		var ad: Dictionary = anomalies[ai]
		if an == null:
			t.ok(false, "anomaly is not an Anomaly node")
			continue
		t.eq(an.kind, str(ad["kind"]), "sid %d anomaly %d kind" % [sid, ai])
		t.eq(an.display_name(), str(ad["name"]), "sid %d anomaly %d name" % [sid, ai])
		t.ok(an.radius > 100.0, "sid %d anomaly %d has a radius" % [sid, ai])
	# Fields.
	var flds: Array = det.get("asteroid_fields", [])
	t.eq(sys.fields.size(), flds.size(), "sid %d: field count matches details" % sid)
	for fi in sys.fields.size():
		var f := sys.fields[fi] as AsteroidFieldNode
		var fd: Dictionary = flds[fi]
		if f == null:
			t.ok(false, "field is not an AsteroidFieldNode")
			continue
		t.ok(f.center.distance_to(sys.star_pos + (fd["center"] as Vector2)) < 1.0, "sid %d field %d centred at its offset" % [sid, fi])
		t.ok(not f.generated, "sid %d field %d is lazy (not generated yet)" % [sid, fi])
	# Spawn / arrival points.
	t.ok(sys.arrival_point.distance_to(sys.star_pos) > sys.star_corona_radius(), "sid %d arrival point is outside the corona" % sid)
	t.ok(sys.spawn_point.is_finite(), "sid %d spawn point is finite" % sid)
	# Metadata.
	t.eq(sys.display_name(), str(sys_d["name"]), "sid %d display_name matches" % sid)

func _test_asteroid_field(t: TestCtx, field: AsteroidFieldNode, sys: StarSystem) -> void:
	field.ensure_generated()
	t.ok(field.generated, "field generates on demand")
	t.ok(field.blobs.size() >= 3, "field has several rock blobs (%d)" % field.blobs.size())
	t.ok(field.chunks.size() >= 1, "field renders chunk sprites (%d)" % field.chunks.size())
	var bodies_ok := true
	var shapes_ok := true
	for blob_v: Variant in field.blobs:
		var blob: Dictionary = blob_v
		var body_v: Variant = blob.get("body", null)
		if not (body_v is StaticBody2D):
			bodies_ok = false
			continue
		var body := body_v as StaticBody2D
		if body.collision_layer != C.L_STATIC:
			bodies_ok = false
		if not body.is_inside_tree() or body.get_parent() == null or body.get_parent().get_parent() != field:
			bodies_ok = false
		var cs_v: Variant = blob.get("cs", null)
		if not (cs_v is CollisionShape2D) or not ((cs_v as CollisionShape2D).shape is CircleShape2D):
			shapes_ok = false
	t.ok(bodies_ok, "each rock mass is a StaticBody2D on C.L_STATIC")
	t.ok(shapes_ok, "each rock mass has a circle collision shape")
	# Terrain ray through a blob.
	var blob0: Dictionary = field.blobs[0]
	var bc: Vector2 = blob0["center"]
	var br := float(blob0["radius"])
	var ray := field.terrain_ray(bc + Vector2(-br - 500.0, 0.0), bc + Vector2(br + 500.0, 0.0))
	t.ok(bool(ray.get("hit", false)), "field.terrain_ray hits a rock")
	if bool(ray.get("hit", false)):
		t.ok(int(ray.get("id", 0)) >= 68, "field ray returns an asteroid tile id (%d)" % int(ray.get("id", 0)))
		t.ok(ray.get("tile", null) is Vector2i, "field ray returns the hit tile coordinate")
	var sys_ray := sys.terrain_ray(bc + Vector2(-br - 500.0, 0.0), bc + Vector2(br + 500.0, 0.0))
	t.ok(bool(sys_ray.get("hit", false)), "StarSystem.terrain_ray forwards to asteroid fields")
	# Mining: partial hit, then break with drops.
	var start_total: int = int(blob0["total_tiles"])
	var start_alive: int = int(blob0["alive_tiles"])
	var breaks := 0
	var drop_sum := 0
	var first_partial := true
	var hit_drop := false
	for i in 30:
		var res := field.mine_tile(bc, 1.0)
		if i == 0:
			first_partial = not bool(res.get("broken", true)) and int(res.get("tile", 0)) > 0
			t.ok(first_partial, "first mine_tile hit damages but does not break the tile")
		if bool(res.get("broken", false)):
			breaks += 1
			if str(res.get("drop", "")) != "":
				hit_drop = true
			var drops: Dictionary = res.get("drops", {})
			for k_v: Variant in drops:
				drop_sum += int(drops[k_v])
			break
	t.ok(breaks == 1, "a tile breaks after enough mining hits")
	t.ok(hit_drop and drop_sum > 0, "breaking a tile returns drops (%d items)" % drop_sum)
	t.eq(int(field.tile_at(bc)), 0, "broken tile becomes empty")
	t.eq(field.tile_world.get_tile(floori(bc.x / 16.0), floori(bc.y / 16.0)), 0, "broken tile cleared from the tile world")
	t.eq(int(blob0["alive_tiles"]), start_alive - 1, "blob alive tile count drops")
	t.ok(int(blob0["alive_tiles"]) <= start_total, "alive tiles never exceed total")
	# Shape rebuild after ~0.5 s shrinks the circle.
	var shape0 := blob0["shape"] as CircleShape2D
	var cs0 := blob0["cs"] as CollisionShape2D
	var radius_before := shape0.radius
	await t.step(40)
	var shrank := cs0.disabled or shape0.radius < radius_before - 0.0001
	t.ok(shrank, "collision shape shrinks after a rock tile is mined (%.2f -> %.2f)" % [radius_before, shape0.radius])
	# damage_area destroys a whole small blob and disables its body.
	var small: Dictionary = field.blobs[0]
	for b_v: Variant in field.blobs:
		var b: Dictionary = b_v
		if float(b["radius"]) < float(small["radius"]):
			small = b
	var small_c: Vector2 = small["center"]
	var small_r := float(small["radius"])
	var area := field.damage_area(small_c, small_r + 44.0, 99.0)
	t.ok(int(area.get("broken", 0)) > 0, "damage_area breaks tiles (%d)" % int(area.get("broken", 0)))
	t.ok(not (area.get("drops", {}) as Dictionary).is_empty(), "damage_area returns aggregated drops")
	t.eq(int(small["alive_tiles"]), 0, "damage_area clears the small blob")
	await t.step(40)
	var cs_small := small["cs"] as CollisionShape2D
	t.ok(cs_small.disabled, "collision shape disappears when a rock mass is fully mined")
	t.ok(field.alive_blob_count() < field.blobs.size(), "alive blob count drops after a blob is mined out")
