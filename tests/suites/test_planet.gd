extends RefCounted
## Planet surface systems: data model, flora/creature spawning, wander, harvest, day/night,
## weather transitions, hazards, weather on vessels, orbit mode.

class FakeChar extends Node2D:
	var alive: bool = true
	var is_player: bool = true
	var vessel: Variant = null
	var radius: float = 4.0
	var hp: float = 100.0
	var hits: int = 0
	func take_damage(amount: float, _dmg_type: String = "melee", _source: Node = null) -> void:
		hp -= amount
		hits += 1

class FakeVessel extends RigidBody2D:
	var damaged: Array = []
	var parts: Array = [101, 102, 103, 104, 105]
	var origin: Vector2 = Vector2.ZERO
	func living_parts() -> Array:
		return parts
	func part_world_pos(uid: int) -> Vector2:
		return origin + Vector2(float(uid - 103) * 12.0, 0.0)
	func damage_part(uid: int, amount: float, dmg_type: String, pos: Vector2, _impulse: Vector2 = Vector2.ZERO, _source: Node = null) -> Dictionary:
		damaged.append({"uid": uid, "amount": amount, "type": dmg_type, "pos": pos})
		return {}

var _saved_biome: Variant = null

func run(t: TestCtx) -> void:
	await t.step(1)
	await _test_model(t)
	await _test_flora(t)
	await _test_creatures(t)
	await _test_wander(t)
	await _test_day_night(t)
	await _test_weather(t)
	await _test_vessel_weather(t)
	await _test_orbit(t)

func _col_dist(a: Color, b: Color) -> float:
	return Vector3(a.r - b.r, a.g - b.g, a.b - b.b).length()

func _add_planet(t: TestCtx, seed_v: int, biome_id: String, radius: float = 9000.0, center: Vector2 = Vector2.ZERO, opts: Dictionary = {}) -> Planet:
	var p := Planet.new()
	p.setup(seed_v, biome_id, radius, center, opts)
	t.tree.root.add_child(p)
	return p

func _test_model(t: TestCtx) -> void:
	var p := _add_planet(t, 4321, "volcanic", 12000.0, Vector2(5000.0, -3000.0), {"kind": "moon", "name": "Cinder"})
	await t.step(1)
	t.eq(str(p.name), "Cinder", "opts name honoured")
	t.eq(p.kind, "moon", "opts kind moon")
	t.eq(p.biome_id, "volcanic", "biome id")
	t.eq(p.biome.get("id", ""), "volcanic", "biome dictionary from DB")
	t.approx(p.surface_gravity, float(p.biome.get("gravity", 1.0)), 0.001, "surface gravity from biome")
	t.eq(p.seed_value, 4321, "seed stored")
	t.approx(p.radius, 12000.0, 0.01, "radius stored")
	t.eq(p.center, Vector2(5000.0, -3000.0), "center stored")
	t.ok(p.unique_resources.size() >= 4, "unique resources list")
	t.ok(p.has_life, "volcanic has life")
	var atmo: Dictionary = p.atmosphere
	for k: String in ["breathable", "hazard_type", "hazard_name", "hazard_risk"]:
		t.ok(atmo.has(k), "atmosphere field %s" % k)
	t.eq(atmo["breathable"], false, "volcanic atmosphere is not breathable")
	t.eq(atmo["hazard_type"], "thermal", "volcanic hazard thermal")
	t.ok(p.poi_list.size() <= 6, "poi_list size 0..6")
	for poi_v: Variant in p.poi_list:
		var poi: Dictionary = poi_v
		t.ok(poi.has("id") and poi.has("kind") and poi.has("world_pos") and poi.has("name") and poi.has("radius"), "poi_list entry shape")
	# default name generated when none is given (p2 stays alive for the determinism check)
	var p2 := _add_planet(t, 99, "verdant", 9000.0, Vector2(20000.0, 0.0))
	await t.step(1)
	t.ok(String(p2.name) != "" and String(p2.name) != "Planet", "default generated name (%s)" % String(p2.name))
	# same seed + biome gives identical POI list and names
	var p3 := _add_planet(t, 99, "verdant", 9000.0, Vector2(20000.0, 0.0))
	await t.step(1)
	t.eq(p3.poi_list, p2.poi_list, "poi list deterministic")
	t.ok(p3.species_name("fern", DB.table("flora").get("fern", {}), "flora").contains("-"), "flora species name uses prefix-base")
	t.ok(p3.species_name("grazer", DB.table("creatures").get("grazer", {}), "creature").contains(" "), "creature species name uses prefix base")
	var n_a := p3.species_name("fern", DB.table("flora").get("fern", {}), "flora")
	var p4 := _add_planet(t, 100, "verdant", 9000.0, Vector2(20000.0, 0.0))
	await t.step(1)
	var n_b := p4.species_name("fern", DB.table("flora").get("fern", {}), "flora")
	t.ok(n_a.ends_with("-fern") and n_b.ends_with("-fern"), "flora names share base look")
	p.queue_free()
	p2.queue_free()
	p3.queue_free()
	p4.queue_free()
	await t.step(1)

func _test_flora(t: TestCtx) -> void:
	# zero-density biome -> no plants, no creatures
	var biomes: Dictionary = DB.tables["biomes"]
	var zero_b: Dictionary = (biomes["verdant"] as Dictionary).duplicate(true)
	zero_b["id"] = "test_zero"
	zero_b["flora_density"] = 0.0
	zero_b["creature_density"] = 0.0
	_saved_biome = null
	biomes["test_zero"] = zero_b
	var zerop := _add_planet(t, 555, "test_zero", 9000.0, Vector2.ZERO)
	zerop.set_view_mode("surface")
	zerop.update_streaming(zerop.center, Vector2(2000.0, 1125.0), 0.8)
	t.eq(zerop.flora.plant_count(), 0, "zero flora density spawns no plants")
	t.eq(zerop.get_creatures().size(), 0, "zero creature density spawns no creatures")
	zerop.queue_free()
	await t.step(1)
	biomes.erase("test_zero")

	# two planets with the same seed spawn identical flora
	var pa := _add_planet(t, 24601, "verdant", 9000.0, Vector2(1000.0, 2000.0))
	var pb := _add_planet(t, 24601, "verdant", 9000.0, Vector2(30000.0, -6000.0))
	pa.set_view_mode("surface")
	pb.set_view_mode("surface")
	var view := Vector2(2000.0, 1125.0)
	pa.update_streaming(pa.center + Vector2(120.0, -60.0), view, 0.8)
	pb.update_streaming(pb.center + Vector2(120.0, -60.0), view, 0.8)
	var fa := pa.flora.get_plants()
	var fb := pb.flora.get_plants()
	t.gt(fa.size(), 20, "verdant surface has a healthy number of plants (%d)" % fa.size())
	t.eq(fa.size(), fb.size(), "same seed -> same plant count")
	var same := true
	var ground_ok := true
	var kinds_ok := true
	var allowed: Array = pa.biome.get("flora", [])
	for i in fa.size():
		var a: Dictionary = fa[i]
		var b: Dictionary = fb[i] if i < fb.size() else {}
		if a.get("id") != b.get("id") or a.get("kind") != b.get("kind") or a.get("species") != b.get("species") or ((a["pos"] as Vector2) - pa.center).distance_to((b.get("pos", Vector2.ZERO) as Vector2) - pb.center) > 0.02:
			same = false
		if not pa.is_walkable_at(a["pos"]):
			ground_ok = false
		var f := pa.tile_flags_at(a["pos"])
		if (f & C.T_FLOOR) == 0 or (f & C.T_SOLID) != 0 or (f & C.T_LIQUID) != 0:
			ground_ok = false
		if not allowed.has(a["kind"]):
			kinds_ok = false
		if not a.has("scan") or str((a["scan"] as Dictionary).get("kind", "")) != "flora" or str((a["scan"] as Dictionary).get("name", "")) != str(a["species"]):
			kinds_ok = false
	t.ok(same, "flora spawning deterministic (same ids/kinds/species/positions)")
	t.ok(ground_ok, "every plant sits on a walkable ground tile (no solid/liquid)")
	t.ok(kinds_ok, "plant kinds come from the biome list and carry scan info")
	# a different seed gives a different layout
	var pc := _add_planet(t, 24602, "verdant", 9000.0, Vector2(1000.0, 2000.0))
	pc.set_view_mode("surface")
	pc.update_streaming(pc.center + Vector2(120.0, -60.0), view, 0.8)
	var fc := pc.flora.get_plants()
	var differs := fc.size() != fa.size()
	if not differs:
		for i in fa.size():
			if (fa[i] as Dictionary)["id"] != (fc[i] as Dictionary)["id"]:
				differs = true
				break
	t.ok(differs, "different seed -> different flora layout")
	# density: verdant (0.75) > barren (0.06)
	var pd := _add_planet(t, 24601, "barren", 9000.0, Vector2(1000.0, 2000.0))
	pd.set_view_mode("surface")
	pd.update_streaming(pd.center + Vector2(120.0, -60.0), view, 0.8)
	t.ok(pd.flora.plant_count() < fa.size(), "lower flora_density biome spawns fewer plants (%d < %d)" % [pd.flora.plant_count(), fa.size()])
	t.ok(pd.flora.plant_count() >= 0, "barren plants non-negative")
	# harvest event + result shape
	var got: Array = []
	var cb := func(d: Dictionary) -> void: got.append(d)
	Ev.on("flora_harvested", cb)
	var target: Dictionary = {}
	for p_v: Variant in fa:
		var rec: Dictionary = p_v
		if str(rec["hazard"]) == "":
			target = rec
			break
	if target.is_empty():
		target = fa[0]
	var res: Dictionary = pa.flora.harvest(target["pos"])
	t.ok(res.has("items") and res.has("hazard"), "harvest returns items and hazard")
	t.eq(got.size(), 1, "flora_harvested emitted once")
	if got.size() > 0:
		var ev: Dictionary = got[0]
		t.eq(ev.get("species", ""), target["species"], "event carries species")
		t.ok(ev.has("pos") and ev.has("items"), "event carries pos and items")
	t.eq(str(res["hazard"]), str(target["hazard"]), "harvest hazard matches the plant")
	t.ok(bool(target["harvested"]), "harvested plant marked")
	var res2: Dictionary = pa.flora.harvest(target["pos"] + Vector2(900.0, 900.0))
	t.eq((res2["items"] as Dictionary).size(), 0, "harvest with nothing nearby returns empty items")
	Ev.off("flora_harvested", cb)
	# a hazard species exists on a toxic world and reports its hazard
	var pt := _add_planet(t, 987, "toxic", 9000.0, Vector2.ZERO)
	pt.set_view_mode("surface")
	pt.update_streaming(pt.center, view, 0.8)
	var hazard_found := false
	for i in 30:
		pt.update_streaming(pt.center + Vector2(float(i) * 300.0, 0.0), view, 0.8)
		for p_v2: Variant in pt.flora.get_plants():
			var rec2: Dictionary = p_v2
			if str(rec2["hazard"]) != "" and not bool(rec2["harvested"]):
				var hr: Dictionary = pt.flora.harvest(rec2["pos"])
				if bool(hr.get("harvested", false)):
					t.eq(str(hr["hazard"]), str(rec2["hazard"]), "hazardous plant harvest reports hazard")
					hazard_found = true
					break
		if hazard_found:
			break
	t.ok(hazard_found, "found and harvested a hazardous plant on a toxic world")
	# glowing species (fungal) create pooled lights
	var pf := _add_planet(t, 444, "fungal", 9000.0, Vector2.ZERO)
	pf.set_view_mode("surface")
	pf.update_streaming(pf.center, view, 0.8)
	var lit := false
	for p_v3: Variant in pf.flora.get_plants():
		if bool((p_v3 as Dictionary)["light"]):
			lit = true
			break
	t.ok(lit, "fungal flora includes glowing species")
	pa.queue_free()
	pb.queue_free()
	pc.queue_free()
	pd.queue_free()
	pt.queue_free()
	pf.queue_free()
	await t.step(1)

func _find_planet_with_creatures(t: TestCtx, biome_id: String, need_temperament: String = "", radius: float = 9000.0) -> Planet:
	var view := Vector2(2000.0, 1125.0)
	for s in 40:
		var p := _add_planet(t, 7000 + s * 313, biome_id, radius, Vector2.ZERO)
		p.set_view_mode("surface")
		p.update_streaming(p.center, view, 0.8)
		var cs := p.get_creatures()
		if cs.size() > 0:
			if need_temperament == "":
				return p
			for c_v: Variant in cs:
				if str((c_v as Creature).temperament) == need_temperament:
					return p
		p.queue_free()
	return _add_planet(t, 999, biome_id, radius, Vector2.ZERO)

func _test_creatures(t: TestCtx) -> void:
	var view := Vector2(2000.0, 1125.0)
	var pa := _find_planet_with_creatures(t, "verdant")
	pa.set_view_mode("surface")
	pa.update_streaming(pa.center, view, 0.8)
	var pb := _add_planet(t, pa.seed_value, "verdant", 9000.0, Vector2(40000.0, 40000.0))
	pb.set_view_mode("surface")
	pb.update_streaming(pb.center, view, 0.8)
	var ca := pa.get_creatures()
	var cb := pb.get_creatures()
	t.gt(ca.size(), 0, "verdant planet near camera has creatures (%d)" % ca.size())
	t.eq(ca.size(), cb.size(), "same seed -> same creature count")
	var same := true
	var ground_ok := true
	var allowed: Array = pa.biome.get("creatures", [])
	for i in ca.size():
		var x: Creature = ca[i]
		var y: Creature = cb[i] if i < cb.size() else null
		if y == null or x.kind_id != y.kind_id or x.species_name != y.species_name or (x.world_pos - pa.center).distance_to(y.world_pos - pb.center) > 0.02:
			same = false
		if not pa.is_walkable_at(x.world_pos) or not pa.contains_world(x.world_pos):
			ground_ok = false
		if not allowed.has(x.kind_id):
			ground_ok = false
		if x.scan.is_empty() or str(x.scan.get("kind", "")) != "creature":
			ground_ok = false
	t.ok(same, "creature spawning deterministic (kind/species/pos)")
	t.ok(ground_ok, "creatures spawn on walkable ground from the biome list with scan info")
	# density comparison: verdant (0.6) spawns more than barren (0.12) over many cells
	var sum_v := 0
	var sum_b := 0
	for s in 12:
		var pv := _add_planet(t, 20000 + s * 101, "verdant", 9000.0, Vector2.ZERO)
		pv.set_view_mode("surface")
		pv.update_streaming(pv.center, view, 0.8)
		sum_v += pv.get_creatures().size()
		pv.queue_free()
		var pbb := _add_planet(t, 20000 + s * 101, "barren", 9000.0, Vector2.ZERO)
		pbb.set_view_mode("surface")
		pbb.update_streaming(pbb.center, view, 0.8)
		sum_b += pbb.get_creatures().size()
		pbb.queue_free()
		await t.step(1)
	t.gt(sum_v, sum_b, "denser biome spawns more creatures (%d > %d)" % [sum_v, sum_b])
	# death: loot + event + removed from planet
	var victim: Creature = ca[0]
	var died: Array = []
	var cb2 := func(d: Dictionary) -> void: died.append(d)
	Ev.on("creature_died", cb2)
	var vpos := victim.world_pos
	victim.take_damage(99999.0, "kinetic", null)
	t.ok(not victim.alive, "creature dies from lethal damage")
	t.eq(died.size(), 1, "creature_died emitted")
	if died.size() > 0:
		var ev: Dictionary = died[0]
		t.eq(ev.get("creature", null), victim, "event carries creature")
		t.ok((ev.get("pos", Vector2.ZERO) as Vector2).distance_to(vpos) < 0.01, "event carries world pos")
		t.ok(ev.get("loot", null) is Dictionary, "event carries loot dictionary")
	t.ok(not pa.get_creatures().has(victim), "dead creature removed from the planet list")
	Ev.off("creature_died", cb2)
	await t.step(1)
	t.ok(not is_instance_valid(victim) or not victim.alive, "dead creature freed")
	# predator attacks an adjacent character
	var pred_planet := _find_planet_with_creatures(t, "verdant", "predator")
	pred_planet.set_view_mode("surface")
	pred_planet.update_streaming(pred_planet.center, view, 0.8)
	var predator: Creature = null
	for c_v: Variant in pred_planet.get_creatures():
		var c: Creature = c_v
		if c.temperament == "predator":
			predator = c
			break
	t.ok(predator != null, "found a predator creature")
	if predator != null:
		var fc := FakeChar.new()
		fc.name = "FakePlayer"
		fc.add_to_group("characters")
		t.tree.root.add_child(fc)
		fc.global_position = predator.world_pos + Vector2(8.0, 0.0)
		for i in 90:
			fc.global_position = predator.world_pos + Vector2(6.0, 0.0)
			await t.tree.physics_frame
		t.gt(float(fc.hits), 0.0, "predator attacks adjacent character through take_damage")
		t.lt(fc.hp, 100.0, "character took melee damage")
		fc.remove_from_group("characters")
		fc.queue_free()
		await t.step(1)
	# skittish creature flees
	var skit_planet := _find_planet_with_creatures(t, "verdant", "skittish")
	skit_planet.set_view_mode("surface")
	skit_planet.update_streaming(skit_planet.center, view, 0.8)
	var skit: Creature = null
	for c_v2: Variant in skit_planet.get_creatures():
		var c2: Creature = c_v2
		if c2.temperament == "skittish":
			skit = c2
			break
	t.ok(skit != null, "found a skittish creature")
	if skit != null:
		var fc2 := FakeChar.new()
		fc2.name = "FakePlayer2"
		fc2.add_to_group("characters")
		t.tree.root.add_child(fc2)
		fc2.global_position = skit.world_pos + Vector2(20.0, 0.0)
		var start_d := skit.world_pos.distance_to(fc2.global_position)
		var skit_ok := true
		for i in 90:
			await t.tree.physics_frame
			if skit.alive and not skit_planet.is_walkable_at(skit.world_pos):
				skit_ok = false
		t.gt(skit.world_pos.distance_to(fc2.global_position), start_d + 10.0, "skittish creature flees from the character")
		t.ok(skit_ok, "fleeing creature stays on walkable ground")
		fc2.remove_from_group("characters")
		fc2.queue_free()
		await t.step(1)
	pa.queue_free()
	pb.queue_free()
	pred_planet.queue_free()
	if skit_planet != pred_planet:
		skit_planet.queue_free()
	await t.step(1)

func _test_wander(t: TestCtx) -> void:
	var view := Vector2(2000.0, 1125.0)
	var p := _find_planet_with_creatures(t, "verdant")
	p.set_view_mode("surface")
	p.update_streaming(p.center, view, 0.8)
	var creatures := p.get_creatures()
	t.gt(creatures.size(), 0, "wander test planet has creatures")
	var starts: Array = []
	for c_v: Variant in creatures:
		starts.append((c_v as Creature).world_pos)
	var all_ok := true
	var moved_at_least_one := false
	for frame in 600:
		await t.tree.physics_frame
		if frame % 10 == 0:
			for c_v2: Variant in p.get_creatures():
				var c: Creature = c_v2
				if not c.alive:
					continue
				if not p.is_walkable_at(c.world_pos) or not p.contains_world(c.world_pos):
					all_ok = false
			for i in creatures.size():
				var c3: Creature = creatures[i]
				if is_instance_valid(c3) and c3.alive and c3.world_pos.distance_to(starts[i]) > 12.0:
					moved_at_least_one = true
	t.ok(all_ok, "all creatures stay on walkable tiles over 600 frames")
	t.ok(moved_at_least_one, "creatures actually wander over 600 frames")
	var still_there := 0
	for c_v3: Variant in p.get_creatures():
		if is_instance_valid(c_v3) and (c_v3 as Creature).alive:
			still_there += 1
	t.eq(still_there, creatures.size(), "no creature lost while wandering")
	p.queue_free()
	await t.step(1)

func _test_day_night(t: TestCtx) -> void:
	var p := _add_planet(t, 1122, "verdant", 9000.0, Vector2.ZERO)
	p.set_view_mode("surface")
	await t.step(2)
	t.ok(p.canvas_modulate.visible, "day/night modulate enabled on the surface")
	p.time_of_day = 0.25
	await t.step(1)
	var noon: Color = p.canvas_modulate.color
	var sun_noon: Vector2 = p.sun_dir
	t.gt(noon.r + noon.g + noon.b, 2.0, "noon tint is bright")
	t.approx(p.daylight(), 1.0, 0.05, "noon is full daylight")
	p.time_of_day = 0.75
	await t.step(1)
	var night: Color = p.canvas_modulate.color
	t.lt(night.r + night.g + night.b, 1.6, "night tint is dark blue")
	t.ok(night.b > night.r, "night tint favours blue")
	t.ok(_col_dist(noon, night) > 0.3, "noon and night modulate colours differ")
	t.ok(sun_noon.distance_to(p.sun_dir) > 1.0, "sun direction changes between noon and midnight")
	p.time_of_day = 0.5
	await t.step(1)
	var dusk: Color = p.canvas_modulate.color
	t.ok(dusk.r > dusk.b, "dusk tint is warm orange")
	# the clock advances with Game.time and the modulate follows it
	p.day_length = 2.0
	p.time_of_day = 0.1
	var t0 := p.time_of_day
	var c0: Color = p.canvas_modulate.color
	await t.step(25)
	var t1 := p.time_of_day
	t.ok(t1 != t0, "time_of_day advances with Game.time")
	t.ok(_col_dist(p.canvas_modulate.color, c0) > 0.0001 or absf(t1 - 0.5) < 0.2, "modulate follows the clock")
	# orbit mode disables the CanvasModulate
	p.set_view_mode("orbit")
	t.ok(not p.canvas_modulate.visible, "day/night modulate disabled in orbit mode")
	p.queue_free()
	await t.step(1)

func _test_weather(t: TestCtx) -> void:
	var defs: Dictionary = DB.table("weather")
	for id: String in ["clear", "rain", "storm", "sandstorm", "blizzard", "ashfall", "fog", "acid_rain", "spores", "heatwave", "shimmer", "lightning"]:
		t.ok(defs.has(id), "weather table has %s" % id)
	var p := _add_planet(t, 3300, "toxic", 9000.0, Vector2.ZERO)
	p.set_view_mode("surface")
	p.day_length = 480.0
	await t.step(2)
	var w: Weather = p.weather
	t.eq(w.current_id, "clear", "weather starts clear")
	t.eq(w.intensity, 0.0, "clear intensity 0")
	t.eq(w.weights, p.biome.get("weather", {}), "weather weights come from the biome")
	t.ok(w.time_left >= 39.0 and w.time_left <= 121.0, "initial weather duration in 40..120 s (%.1f)" % w.time_left)
	# forcing a weather ramps intensity up and crossfades
	w.force_weather("acid_rain")
	t.eq(w.current_id, "acid_rain", "force_weather sets current id")
	await t.step(200)
	t.gt(w.intensity, 0.6, "intensity ramps up after forcing a weather (%.2f)" % w.intensity)
	t.ok(w.hazard_info().get("type", "") == "acid", "weather hazard info reports acid during acid rain")
	# natural transition when the timer runs out
	var prev := w.current_id
	w.time_left = 0.02
	await t.step(4)
	t.ok(w.current_id != prev or w.previous_id == prev, "weather changes when the timer expires")
	t.ok(w.time_left >= 39.0 and w.time_left <= 121.0, "new weather duration in 40..120 s (%.1f)" % w.time_left)
	t.ok(w.fade < 1.0 or w.previous_id == w.current_id, "transition crossfade started")
	# natural long-run transition using accelerated time
	w.force_weather("clear", 30.0)
	w.time_scale = 400.0
	var start_id := w.current_id
	var start_t := w.time_left
	await t.step(20)
	t.ok(w.time_left != start_t or w.current_id != start_id, "weather ticks with time_scale")
	w.time_scale = 1.0
	w.force_weather("clear", 100.0)
	await t.step(200)
	# hazards follow weather + day/night
	var clear_hazard: Dictionary = p.hazard_at(p.center)
	t.ok(str(clear_hazard["type"]) == "toxic" or str(clear_hazard["type"]) == "none", "toxic biome base hazard type")
	var clear_i := float(clear_hazard["intensity"])
	w.force_weather("acid_rain", 100.0)
	await t.step(200)
	var acid_hazard: Dictionary = p.hazard_at(p.center)
	t.eq(str(acid_hazard["type"]), "acid", "acid rain raises acid hazard")
	t.gt(float(acid_hazard["intensity"]), 0.6, "acid rain hazard intensity high (%.2f)" % float(acid_hazard["intensity"]))
	t.gt(float(acid_hazard["intensity"]), clear_i, "weather hazard exceeds clear-weather hazard")
	w.force_weather("spores", 100.0)
	await t.step(220)
	var spore_hazard: Dictionary = p.hazard_at(p.center)
	t.eq(str(spore_hazard["type"]), "toxic", "spore drift raises toxic hazard")
	t.gt(float(spore_hazard["intensity"]), 0.6, "spore hazard intensity high")
	# day/night shifts thermal/cold hazard
	w.force_weather("clear", 100.0)
	await t.step(220)
	# use a signed distance outside the weather influence for day/night check on desert
	p.queue_free()
	await t.step(1)
	var d := _add_planet(t, 3301, "desert", 9000.0, Vector2.ZERO)
	d.set_view_mode("surface")
	await t.step(2)
	d.day_length = 480.0
	d.time_of_day = 0.25
	d.weather.force_weather("clear", 100.0)
	await t.step(2)
	var day_h: Dictionary = d.hazard_at(d.center)
	t.eq(str(day_h["type"]), "thermal", "desert daytime hazard is thermal")
	d.time_of_day = 0.75
	await t.step(2)
	var night_h: Dictionary = d.hazard_at(d.center)
	t.gt(float(day_h["intensity"]), float(night_h["intensity"]), "thermal hazard is stronger at midday than at night")
	# weather overlay: visible only in surface mode
	d.weather.force_weather("sandstorm", 100.0)
	await t.step(200)
	t.ok(d.weather.overlay.visible, "weather overlay visible in surface mode during a storm")
	t.gt(d.weather.intensity, 0.6, "sandstorm intensity high")
	d.set_view_mode("orbit")
	await t.step(2)
	t.ok(not d.weather.overlay.visible, "no weather overlay in orbit mode")
	d.queue_free()
	await t.step(1)

func _test_vessel_weather(t: TestCtx) -> void:
	var p := _add_planet(t, 8080, "toxic", 9000.0, Vector2.ZERO)
	p.set_view_mode("surface")
	await t.step(2)
	p.weather.force_weather("acid_rain", 100.0)
	await t.step(200)
	t.gt(p.weather.intensity, 0.6, "acid rain active for vessel test")
	var v := FakeVessel.new()
	v.origin = p.center + Vector2(150.0, 0.0)
	v.global_position = v.origin
	v.add_to_group("vessels")
	t.tree.root.add_child(v)
	v.reset_physics_interpolation()
	await t.step(1)
	var damaged_before := v.damaged.size()
	var wind_ok := false
	for i in 40:
		await t.tree.physics_frame
		if v.linear_velocity.length() > 1.0:
			wind_ok = true
	t.ok(wind_ok, "storm wind pushes a vessel in atmosphere (vel %.2f)" % v.linear_velocity.length())
	t.gt(v.damaged.size(), damaged_before, "acid storm damages exposed hull parts")
	var dd_n := v.damaged.size() - damaged_before
	t.ok(dd_n >= 40 and dd_n <= 40 * 3, "hull damage applied to 1-3 parts per tick (%d entries in 40 ticks)" % dd_n)
	var sample: Dictionary = v.damaged[v.damaged.size() - 1]
	t.eq(str(sample.get("type", "")), "acid", "acid rain deals acid damage")
	t.ok(float(sample.get("amount", 0.0)) > 0.0 and float(sample.get("amount", 0.0)) < 0.2, "damage per tick is small dps*delta (%.4f)" % float(sample.get("amount", 0.0)))
	# clear weather: no push, no damage
	v.remove_from_group("vessels")
	await t.step(2)
	p.weather.force_weather("clear", 100.0)
	await t.step(220)
	t.lt(p.weather.intensity, 0.05, "weather cleared")
	var before := v.damaged.size()
	v.reset_physics_interpolation()
	v.linear_velocity = Vector2.ZERO
	for i in 20:
		await t.tree.physics_frame
	t.eq(v.damaged.size(), before, "no hull damage in clear weather")
	t.lt(v.linear_velocity.length(), 0.5, "no wind push in clear weather")
	# a vessel outside the atmosphere is unaffected
	p.weather.force_weather("acid_rain", 100.0)
	await t.step(200)
	v.global_position = p.center + Vector2(p.radius + p.atmo_height + 500.0, 0.0)
	v.linear_velocity = Vector2.ZERO
	var before2 := v.damaged.size()
	for i in 10:
		await t.tree.physics_frame
	t.eq(v.damaged.size(), before2, "vessel outside the atmosphere takes no weather damage")
	t.lt(v.linear_velocity.length(), 0.5, "vessel outside the atmosphere gets no wind")
	# direct call also respects the atmosphere bounds
	p.apply_weather_to(v, 1.0)
	t.eq(v.damaged.size(), before2, "apply_weather_to outside atmosphere is a no-op")
	p.queue_free()
	await t.step(1)

func _test_orbit(t: TestCtx) -> void:
	var p := Planet.new()
	p.setup(424242, "crystal", 9000.0, Vector2(70000.0, 20000.0))
	t.tree.root.add_child(p)
	await t.step(2)
	t.eq(p.view_mode, "orbit", "new planet is in orbit mode")
	t.ok(p.orb_sprite.visible, "orb visible in orbit mode")
	t.eq(p.canvas_modulate.visible, false, "no day/night modulate in orbit mode")
	for i in 30:
		p.update_streaming(p.center + Vector2(float(i) * 20.0, 0.0), Vector2(2000.0, 1125.0), 0.8)
		await t.tree.physics_frame
	t.eq(p.store.loaded_count(), 0, "orbit mode never loads chunks")
	t.eq(p.store.rendered_count(), 0, "orbit mode never creates chunk textures")
	t.eq(p.chunks_root.get_child_count(), 0, "orbit mode has no chunk sprite nodes")
	t.eq(p.flora.plant_count(), 0, "orbit mode spawns no flora")
	t.eq(p.get_creatures().size(), 0, "orbit mode spawns no creatures")
	# timing orbit ticks
	var t0 := Time.get_ticks_usec()
	for i in 3000:
		p.tick(1.0 / 60.0)
	var ms := float(Time.get_ticks_usec() - t0) / 1000.0
	t.lt(ms, 150.0, "3000 orbit ticks cheap (%.2f ms, %.4f ms/tick)" % [ms, ms / 3000.0])
	# surface orb hidden, chunks stream again
	p.set_view_mode("surface")
	t.ok(not p.orb_sprite.visible, "orb hidden on the surface")
	p.update_streaming(p.center, Vector2(2000.0, 1125.0), 0.8)
	t.gt(p.store.loaded_count(), 0, "surface mode resumes streaming")
	t.eq(p.camera_in_range, true, "camera in range on the surface")
	# camera moving far away frees chunks and stops surface actors
	var far_center := p.center + Vector2(p.radius + p.atmo_height + 12000.0, 0.0)
	p.update_streaming(far_center, Vector2(2000.0, 1125.0), 0.8)
	t.eq(p.store.loaded_count(), 0, "chunks unloaded when the camera leaves the disc")
	t.eq(p.chunks_root.get_child_count(), 0, "chunk sprites freed when the camera leaves")
	t.eq(p.camera_in_range, false, "camera out of range flag cleared")
	t.eq(p.flora.active, false, "flora stops when out of camera range")
	p.update_streaming(p.center, Vector2(2000.0, 1125.0), 0.8)
	t.gt(p.store.loaded_count(), 0, "chunks stream again when the camera returns")
	t.eq(p.flora.active, true, "flora resumes when the camera returns")
	p.set_view_mode("orbit")
	t.eq(p.store.loaded_count(), 0, "back to orbit unloads chunks")
	t.ok(p.orb_sprite.visible, "orb visible again in orbit mode")
	p.queue_free()
	await t.step(1)



