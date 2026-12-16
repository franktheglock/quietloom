class_name StarSystem
extends Node2D
## One star system, built inside itself (it is `Game.world` in galaxy mode). Owns the background,
## the star, planets and moons (Planet nodes from src/world/planet.gd, or a test stand-in injected
## through `planet_script_override`), lazily generated asteroid fields, station vessels, derelict
## wrecks and anomaly nodes. The system node sits at the world origin; all children live in
## `_content`, so rebuilding the system (`setup`) never touches siblings such as the player ship,
## AIDirector or CombatManager that main.gd also parents to Game.world.

const PLANET_SCRIPT_PATH := "res://src/world/planet.gd"
const STAR_RADIUS := 2400.0
const STAR_LETHAL_FACTOR := 1.15
const STAR_CORONA_FACTOR := 3.0
const STAR_DPS_PER_PART := 60.0
const STAR_PUSH_ACCEL := 1500.0
const CORONA_HEAT_RATE := 30.0
const LENS_PULL_ACCEL := 95.0
const STREAM_NEAR_MARGIN := 6000.0
const STREAM_SURFACE_INSET := 3000.0
const SURFACE_ZOOM := 0.95
const TEAM_BY_FACTION: Dictionary = {
	"meridian": C.TEAM_MERIDIAN,
	"rust": C.TEAM_PIRATE,
	"vael": C.TEAM_VAEL,
	"korrun": C.TEAM_KORRUN,
	"swarm": C.TEAM_SWARM,
	"none": C.TEAM_NEUTRAL,
	"independent": C.TEAM_NEUTRAL,
}
## Indices into Art.PAINT_COLORS: 0 player white-teal, 1 Meridian blue, 2 Rust red,
## 3 Vael green, 4 Korrun violet, 5 Swarm onyx, 6 neutral grey, 7 gold.
const PAINT_BY_DESIGN: Dictionary = {
	"meridian": 1,
	"rust": 2,
	"vael": 3,
	"korrun": 4,
	"independent": 6,
}

## Test hook: inject a stand-in planet script when res://src/world/planet.gd is not available yet.
static var planet_script_override: GDScript = null
static var _planet_script_cache: GDScript = null
static var _planet_script_checked: bool = false

var galaxy: Galaxy = null
var sid: int = -1
var details: Dictionary = {}
var star_pos: Vector2 = Vector2.ZERO
var star: AsteroidFieldNode.Star = null
var background: ArenaBackground = null
var station_list: Array = []
var wrecks: Array = []
var planet_nodes: Array = []
var fields: Array = []
var anomaly_nodes: Array = []
var body_entries: Array[Dictionary] = []
var spawn_point: Vector2 = Vector2.ZERO
var arrival_point: Vector2 = Vector2.ZERO
var main_station_pos: Vector2 = Vector2.ZERO
var current_planet: Node2D = null
var streaming_count: int = 0

var _content: Node2D = null
var _planet_root: Node2D = null
var _planet_entries: Array[Dictionary] = []
var _moon_entries: Array[Dictionary] = []
var _planet_lookup: Dictionary = {}   # planet id -> entry

# --- build / clear ---------------------------------------------------------------------------

func setup(p_galaxy: Galaxy, p_sid: int) -> void:
	clear()
	galaxy = p_galaxy
	if galaxy == null:
		return
	sid = clampi(p_sid, 0, maxi(galaxy.systems.size() - 1, 0))
	details = galaxy.system_details(sid)
	var sys := galaxy.system(sid)
	_content = Node2D.new()
	_content.name = "SystemContent"
	add_child(_content)
	star_pos = Vector2.ZERO

	var star_name := str(sys.get("name", "Star"))
	var star_type := str(sys.get("star_type", "G"))
	var sc_v: Variant = sys.get("star_color", [1.0, 0.9, 0.7])
	var star_col := Color(1.0, 0.9, 0.7, 1.0)
	if sc_v is Array and (sc_v as Array).size() >= 3:
		star_col = Color(float(sc_v[0]), float(sc_v[1]), float(sc_v[2]), 1.0)
	var sr := STAR_RADIUS * float(Galaxy.STAR_RADII.get(star_type, 1.0))
	star = AsteroidFieldNode.Star.new()
	star.name = "Star"
	_content.add_child(star)
	star.setup(sr, star_col, star_type, star_name, sid, int(sys.get("seed", 0)))

	# Backdrop: arena parallax layers (far/near stars + nebula) plus a star-coloured aura and
	# faint orbit rings.
	background = ArenaBackground.new()
	background.name = "Background"
	background.z_index = -100
	_content.add_child(background)
	background.setup_layers(int(sys.get("seed", 0)) ^ 0xBA5E)
	# Dim and tint the baked nebula with the star colour; a star-tinted additive cloud layer sits
	# above it (StarNebula) so each star type gives the system its own colour cast.
	for lc: Node in background.get_children():
		if lc is ArenaParallax and lc.name == "Layer_nebula":
			(lc as ArenaParallax).self_modulate = Color(star_col.r * 0.7 + 0.3, star_col.g * 0.7 + 0.3, star_col.b * 0.7 + 0.3, 0.15)
	var star_neb := AsteroidFieldNode.Star.StarNebula.new()
	star_neb.name = "StarNebula"
	_content.add_child(star_neb)
	star_neb.setup(star_col, int(sys.get("seed", 0)) ^ 0x51A7)

	var orbits := PackedFloat32Array()
	for pdet_v: Variant in (details.get("planets", []) as Array):
		var pdet: Dictionary = pdet_v
		orbits.append(float(pdet.get("orbit", 48000.0)))
	var tint := AsteroidFieldNode.Star.SystemTint.new()
	tint.name = "SystemTint"
	_content.add_child(tint)
	tint.setup(sr, star_col, orbits)

	_build_bodies()
	_build_fields()
	_build_stations()
	_build_wrecks()
	_build_anomalies()

	var hv: Variant = details.get("home", Vector2(16000.0, 0.0))
	spawn_point = hv if hv is Vector2 else Vector2(16000.0, 0.0)
	var av: Variant = details.get("arrival", Vector2(16000.0, 0.0))
	arrival_point = av if av is Vector2 else Vector2(16000.0, 0.0)
	main_station_pos = arrival_point
	if not station_list.is_empty():
		var st0 := station_list[0] as Vessel
		if st0 != null and is_instance_valid(st0):
			main_station_pos = st0.global_position
	streaming_count = 0

## Frees everything owned by the system (all bodies, fields, stations, wrecks, anomalies,
## background and star). Siblings parented to the StarSystem node by main.gd are left alone.
func clear() -> void:
	station_list.clear()
	wrecks.clear()
	planet_nodes.clear()
	fields.clear()
	anomaly_nodes.clear()
	body_entries.clear()
	_planet_entries.clear()
	_moon_entries.clear()
	_planet_lookup.clear()
	star = null
	background = null
	current_planet = null
	streaming_count = 0
	sid = -1
	details = {}
	if _content != null and is_instance_valid(_content):
		if _content.get_parent() == self:
			remove_child(_content)
		_content.queue_free()
	_content = null
	_planet_root = null

# --- bodies ----------------------------------------------------------------------------------

func _resolve_planet_script() -> GDScript:
	if planet_script_override != null:
		return planet_script_override
	if not _planet_script_checked:
		_planet_script_checked = true
		if ResourceLoader.exists(PLANET_SCRIPT_PATH):
			var s_v: Variant = load(PLANET_SCRIPT_PATH)
			if s_v is GDScript:
				_planet_script_cache = s_v as GDScript
	return _planet_script_cache

func _build_bodies() -> void:
	var pscript := _resolve_planet_script()
	_planet_root = Node2D.new()
	_planet_root.name = "Bodies"
	_content.add_child(_planet_root)
	if pscript == null or not pscript.can_instantiate():
		return
	var planets: Array = details.get("planets", [])
	for pdet_v: Variant in planets:
		var pdet: Dictionary = pdet_v
		var pid := int(pdet.get("id", 0))
		var pr := float(pdet.get("radius", 12000.0))
		var porbit := float(pdet.get("orbit", 48000.0))
		var pang := float(pdet.get("angle", 0.0))
		var pcenter := star_pos + Vector2(porbit, 0.0).rotated(pang)
		var entry := _make_body(
			pscript, "planet", pid, int(pdet.get("seed_value", 0)), str(pdet.get("biome", "barren")),
			pr, str(pdet.get("name", "Planet")), pcenter,
			porbit, pang, float(pdet.get("orbit_period", 420.0)), -1, -1
		)
		if entry.is_empty():
			continue
		_planet_entries.append(entry)
		_planet_lookup[pid] = entry
		body_entries.append(entry)
		planet_nodes.append(entry["node"])
		# Moons orbit their planet.
		for mdet_v: Variant in (pdet.get("moons", []) as Array):
			var mdet: Dictionary = mdet_v
			var mid := int(mdet.get("id", 0))
			var mrad := float(mdet.get("radius", 3200.0))
			var morbit := float(mdet.get("orbit", 400.0))
			var mang := float(mdet.get("angle", 0.0))
			var mcenter := pcenter + Vector2(morbit, 0.0).rotated(mang)
			var mperiod := clampf(38.0 + morbit * 0.14, 40.0, 140.0)
			var mentry := _make_body(
				pscript, "moon", mid, int(mdet.get("seed_value", 0)), str(mdet.get("biome", "barren")),
				mrad, str(mdet.get("name", "Moon")), mcenter,
				morbit, mang, mperiod, pid, mid
			)
			if mentry.is_empty():
				continue
			_moon_entries.append(mentry)
			body_entries.append(mentry)
			planet_nodes.append(mentry["node"])

func _make_body(pscript: GDScript, kind: String, body_id: int, seed_value: int, biome: String,
		radius: float, body_name: String, center: Vector2, orbit: float, angle: float,
		period: float, parent_planet_id: int, moon_id: int) -> Dictionary:
	var inst_v: Variant = pscript.new()
	if not (inst_v is Node2D):
		return {}
	var node := inst_v as Node2D
	node.name = "%s_%s_%d" % [kind.capitalize(), body_name.replace(" ", "_"), body_id]
	_planet_root.add_child(node)
	var opts := {
		"name": body_name,
		"kind": kind,
		"id": body_id,
		"planet_id": parent_planet_id if kind == "moon" else body_id,
		"moon_id": moon_id,
	}
	node.call("setup", seed_value, biome, radius, center, opts)
	node.position = center
	var atmo_h := radius * 0.18
	var ah_v: Variant = node.get("atmo_height")
	if ah_v is float or ah_v is int:
		atmo_h = float(ah_v)
	return {
		"node": node,
		"kind": kind,
		"id": body_id,
		"seed_value": seed_value,
		"biome": biome,
		"name": body_name,
		"radius": radius,
		"orbit": orbit,
		"angle": angle,
		"orbit_period": maxf(period, 1.0),
		"center": center,
		"atmo_height": atmo_h,
		"parent_planet_id": parent_planet_id,
		"moon_id": moon_id,
		"mode": "",
		"key": "%s:%d:%d" % [kind, parent_planet_id if kind == "moon" else body_id, moon_id],
	}

# --- fields / stations / wrecks / anomalies --------------------------------------------------

func _build_fields() -> void:
	for fdet_v: Variant in (details.get("asteroid_fields", []) as Array):
		var fdet: Dictionary = fdet_v
		var fnode := AsteroidFieldNode.new()
		fnode.name = "Field_%d" % int(fdet.get("id", 0))
		_content.add_child(fnode)
		var cv: Variant = fdet.get("center", Vector2(80000.0, 0.0))
		var c: Vector2 = cv if cv is Vector2 else Vector2(80000.0, 0.0)
		fnode.setup(int(fdet.get("id", 0)), int(fdet.get("seed_value", 0)), star_pos + c, float(fdet.get("radius", 1200.0)))
		fields.append(fnode)

static func team_for_faction(faction_id: String) -> int:
	return int(TEAM_BY_FACTION.get(faction_id, C.TEAM_NEUTRAL))

func _build_stations() -> void:
	for sdet_v: Variant in (details.get("stations", []) as Array):
		var sdet: Dictionary = sdet_v
		var st_name := str(sdet.get("name", "Station"))
		var services: Array = (sdet.get("services", []) as Array).duplicate()
		var st_faction := str(sdet.get("faction", "none"))
		var st_design := str(sdet.get("design", "independent"))
		var st_econ := str(sdet.get("economy", "none"))
		var st_id := int(sdet.get("id", 0))
		var design := ExampleDesigns.station()
		design.name = st_name
		design.paint = int(PAINT_BY_DESIGN.get(st_design, 7))
		design.set_meta("name", st_name)
		design.set_meta("services", services)
		design.set_meta("faction", st_faction)
		design.set_meta("economy", st_econ)
		design.set_meta("station_id", st_id)
		design.set_meta("system_id", sid)
		var pos := star_pos + Vector2(float(sdet.get("offset", 45000.0)), 0.0).rotated(float(sdet.get("angle", 0.0)))
		var rot := float(sdet.get("angle", 0.0)) + PI
		# The fixed home station is always shown level (long axis horizontal) beside the spawn.
		if sid == Galaxy.HOME_ID and st_id == 0:
			rot = 0.0
		var v := Vessel.new()
		v.name = "Station_%d" % st_id
		_content.add_child(v)
		v.setup(design, {"team": team_for_faction(st_faction), "pos": pos, "rot": rot})
		v.freeze_mode = RigidBody2D.FREEZE_MODE_STATIC
		v.freeze = true
		v.linear_velocity = Vector2.ZERO
		v.angular_velocity = 0.0
		if v.design != null:
			v.design.set_meta("name", st_name)
			v.design.set_meta("services", services)
			v.design.set_meta("faction", st_faction)
			v.design.set_meta("economy", st_econ)
			v.design.set_meta("station_id", st_id)
			v.design.set_meta("system_id", sid)
		v.set_meta("station", true)
		v.set_meta("station_name", st_name)
		v.set_meta("services", services)
		v.set_meta("faction", st_faction)
		v.set_meta("design_id", st_design)
		v.set_meta("economy", st_econ)
		v.set_meta("station_id", st_id)
		v.set_meta("system_id", sid)
		v.set_meta("station_info", sdet.duplicate(true))
		station_list.append(v)

func _build_wrecks() -> void:
	var n_tab: Dictionary = DB.table("names")
	var prefixes: Array = n_tab.get("station_prefixes", ["Broken", "Lost", "Pale"])
	for wdet_v: Variant in (details.get("wrecks", []) as Array):
		var wdet: Dictionary = wdet_v
		var wseed := int(wdet.get("seed_value", 0))
		var wrng := RandomNumberGenerator.new()
		wrng.seed = wseed ^ 0x77EC4A11
		var tier := clampi(int(wdet.get("tier", 1)), 1, 3)
		var d := ExampleDesigns.wreck()
		d.name = "Derelict %s" % str(prefixes[wrng.randi_range(0, prefixes.size() - 1)])
		d.paint = wrng.randi_range(0, 7)
		_vary_wreck(d, wrng, tier)
		var pos := star_pos + Vector2(float(wdet.get("offset", 70000.0)), 0.0).rotated(float(wdet.get("angle", 0.0)))
		var v := Vessel.new()
		v.name = "Wreck_%d" % int(wdet.get("id", 0))
		_content.add_child(v)
		v.setup(d, {
			"team": C.TEAM_NEUTRAL,
			"pos": pos,
			"rot": wrng.randf_range(0.0, TAU),
			"derelict": true,
			"ang_vel": wrng.randf_range(-0.16, 0.16),
		})
		v.is_derelict = true
		v.angular_damp_mode = RigidBody2D.DAMP_MODE_REPLACE
		v.angular_damp = 0.0
		v.set_meta("wreck", true)
		v.set_meta("wreck_id", int(wdet.get("id", 0)))
		v.set_meta("tier", tier)
		v.set_meta("system_id", sid)
		wrecks.append(v)

func _vary_wreck(d: ShipDesign, rng: RandomNumberGenerator, tier: int) -> void:
	var add_pool: Array[String] = ["hull", "hull", "armor", "cargo_s", "thruster_s", "reactor_s", "hull_wedge"]
	var cell_pool: Array[Vector2i] = [
		Vector2i(2, 0), Vector2i(2, 1), Vector2i(4, 1), Vector2i(2, 3), Vector2i(4, 3),
		Vector2i(3, 1), Vector2i(5, 1), Vector2i(5, 2), Vector2i(4, 3), Vector2i(5, 0),
		Vector2i(-1, 1), Vector2i(-1, 2), Vector2i(2, 4), Vector2i(3, 4),
	]
	var to_add := 1 + tier + rng.randi_range(0, 2)
	for i in to_add:
		var cell: Vector2i = cell_pool[rng.randi_range(0, cell_pool.size() - 1)]
		var part_id: String = add_pool[rng.randi_range(0, add_pool.size() - 1)]
		d.add_part(part_id, cell, 0)
	# Pull off a part or two so wrecks differ from each other.
	var keys: Array = d.parts.keys()
	if keys.size() > 6:
		var rem := rng.randi_range(0, mini(2, tier))
		for i in rem:
			if keys.size() <= 4:
				break
			var idx := rng.randi_range(0, keys.size() - 1)
			var uid := int(keys[idx])
			keys.remove_at(idx)
			d.parts.erase(uid)

func _build_anomalies() -> void:
	var sys_name := str(details.get("name", ""))
	for adet_v: Variant in (details.get("anomalies", []) as Array):
		var adet: Dictionary = adet_v
		var node := AsteroidFieldNode.Anomaly.new()
		node.name = "Anomaly_%s_%d" % [str(adet.get("kind", "signal")), int(adet.get("id", 0))]
		_content.add_child(node)
		node.position = star_pos + Vector2(float(adet.get("offset", 80000.0)), 0.0).rotated(float(adet.get("angle", 0.0)))
		node.setup(
			str(adet.get("kind", "signal")), int(adet.get("id", 0)), str(adet.get("name", "Anomaly")),
			int(adet.get("seed_value", 0)), sys_name, sid
		)
		anomaly_nodes.append(node)

# --- per-tick simulation ---------------------------------------------------------------------

func _physics_process(delta: float) -> void:
	if _content == null or details.is_empty():
		return
	# Planets and moons hold their generated orbital positions: they are the system's fixed
	# landmarks (a planet lapping its star in minutes would race at hundreds of px/s, impossible
	# to catch, and each planet's streamed terrain grid is anchored where it was set up).
	for entry: Dictionary in _planet_entries:
		var ang := float(entry["angle"])
		entry["angle"] = ang
		var c := star_pos + Vector2(float(entry["orbit"]), 0.0).rotated(ang)
		entry["center"] = c
		var node_v: Variant = entry["node"]
		if node_v != null and is_instance_valid(node_v):
			_move_body_node(node_v as Node2D, c)
	for entry2: Dictionary in _moon_entries:
		var parent_v: Variant = _planet_lookup.get(int(entry2["parent_planet_id"]), null)
		if parent_v == null:
			continue
		var parent: Dictionary = parent_v
		var ang2 := float(entry2["angle"])
		entry2["angle"] = ang2
		var c2: Vector2 = (parent["center"] as Vector2) + Vector2(float(entry2["orbit"]), 0.0).rotated(ang2)
		entry2["center"] = c2
		var node_v2: Variant = entry2["node"]
		if node_v2 != null and is_instance_valid(node_v2):
			_move_body_node(node_v2 as Node2D, c2)

	var tree := get_tree()
	if tree == null:
		return
	var vessels := tree.get_nodes_in_group("vessels")
	_apply_star_effects(vessels, delta)
	_apply_anomaly_effects(vessels)

func _apply_star_effects(vessels: Array[Node], delta: float) -> void:
	if star == null or not is_instance_valid(star):
		return
	var lethal := star_lethal_radius()
	var corona := star_corona_radius()
	for v_v: Node in vessels:
		if not (v_v is Vessel):
			continue
		var v := v_v as Vessel
		if v.design == null or v.is_queued_for_deletion() or not v.is_inside_tree():
			continue
		var d := v.global_position.distance_to(star_pos)
		if d > corona:
			continue
		if d <= lethal:
			if v.freeze:
				continue
			var off := v.global_position - star_pos
			if off.length_squared() < 1.0:
				off = Vector2.RIGHT
			var dir := off.normalized()
			var push := STAR_PUSH_ACCEL * (1.0 - 0.4 * clampf(d / maxf(lethal, 1.0), 0.0, 1.0))
			v.apply_central_force(dir * v.mass * push)
			v.add_heat(STAR_DPS_PER_PART * delta)
			# 60 thermal dps to every living part.
			var uids := v.living_parts()
			var hit_pos := v.global_position + dir * 24.0
			for uid: int in uids:
				v.damage_part(uid, STAR_DPS_PER_PART * delta, "thermal", hit_pos, Vector2.ZERO, null)
		else:
			# Corona: ambient heat only, nothing structural.
			v.add_heat(CORONA_HEAT_RATE * delta)

## Moves a Planet node along its orbit and keeps its own `center` field in sync (Planet's
## contains_world / altitude / landing_check / terrain_ray use `center`, not `position`).
static func _move_body_node(node: Node2D, c: Vector2) -> void:
	node.position = c
	var obj: Object = node as Object
	if "center" in obj:
		obj.set("center", c)

func _apply_anomaly_effects(vessels: Array[Node]) -> void:
	for a_v: Variant in anomaly_nodes:
		if not is_instance_valid(a_v):
			continue
		var anode := a_v as AsteroidFieldNode.Anomaly
		if anode == null or anode.kind != "lens":
			continue
		var ac := anode.global_position
		var r := anode.radius
		var r2 := r * r
		for v_v: Node in vessels:
			if not (v_v is Vessel):
				continue
			var v := v_v as Vessel
			if v.design == null or v.freeze or v.is_queued_for_deletion() or not v.is_inside_tree():
				continue
			var to := ac - v.global_position
			var d2 := to.length_squared()
			if d2 < r2 and d2 > 900.0:
				var d := sqrt(d2)
				var f := 1.0 - d / r
				v.apply_central_force(to / d * v.mass * LENS_PULL_ACCEL * f)

func _process(_delta: float) -> void:
	streaming_count = 0
	if _content == null or body_entries.is_empty():
		return
	var cam_v: Variant = Game.camera
	if cam_v == null or not is_instance_valid(cam_v):
		return
	var center := Vector2.ZERO
	var zoom := 0.75
	if cam_v is CameraRig:
		center = (cam_v as CameraRig).view_center()
		zoom = (cam_v as CameraRig).zoom.x
	elif cam_v is Camera2D:
		center = (cam_v as Camera2D).get_screen_center_position()
		zoom = (cam_v as Camera2D).zoom.x
	else:
		return
	if zoom <= 0.001:
		zoom = 0.001
	var vp := Vector2(1600.0, 900.0)
	if Game.world_viewport != null and is_instance_valid(Game.world_viewport):
		var vs := Game.world_viewport.size
		if vs.x > 0 and vs.y > 0:
			vp = Vector2(vs)
	var view_world := vp / zoom
	var half_diag := view_world.length() * 0.5
	for entry: Dictionary in body_entries:
		var node_v: Variant = entry.get("node", null)
		if node_v == null or not is_instance_valid(node_v):
			continue
		var p := node_v as Node2D
		var c: Vector2 = p.position
		var rad := float(entry["radius"])
		var atmo := float(entry.get("atmo_height", rad * 0.18))
		var dist := c.distance_to(center)
		var near := dist <= rad + atmo + STREAM_NEAR_MARGIN or dist <= rad + half_diag
		var mode := "orbit"
		if near:
			# Surface mode (terrain chunks, flora, creatures and the day/night CanvasModulate)
			# only activates once the camera actually enters the planet's atmosphere. The old
			# "within 3000 px of the atmosphere" rule triggered surface mode while simply
			# flying past a large nearby world and its global CanvasModulate tinted the whole
			# star system (dark dusk colours over every ship and station).
			if dist <= rad + atmo:
				mode = "surface"
			else:
				mode = "approach"
		if str(entry.get("mode", "")) != mode:
			entry["mode"] = mode
			if p.has_method("set_view_mode"):
				p.call("set_view_mode", mode)
		if mode != "orbit":
			if p.has_method("update_streaming"):
				p.call("update_streaming", center, view_world, zoom)
			streaming_count += 1

# --- queries ---------------------------------------------------------------------------------

func star_radius() -> float:
	if star != null and is_instance_valid(star):
		return star.radius
	return STAR_RADIUS

func star_lethal_radius() -> float:
	return star_radius() * STAR_LETHAL_FACTOR

func star_corona_radius() -> float:
	return star_radius() * STAR_CORONA_FACTOR

## Delegates to the player's warp capability so `Game.world.warp_stats()` works too.
func warp_stats() -> Dictionary:
	var p: Variant = Game.player
	if p != null and is_instance_valid(p) and p.has_method("warp_stats"):
		var r_v: Variant = p.call("warp_stats")
		if r_v is Dictionary:
			return r_v as Dictionary
	return {"range": 0, "fuel": 0, "can_warp": false, "reason": "No ship"}

func display_name() -> String:
	return str(details.get("name", "Unknown System"))

func meta() -> Dictionary:
	var sys := galaxy.system(sid) if galaxy != null and sid >= 0 else {}
	return {
		"kind": "system",
		"id": sid,
		"name": display_name(),
		"faction": str(sys.get("faction", "none")),
		"economy": str(sys.get("economy", "none")),
		"star_type": str(sys.get("star_type", "G")),
		"danger": float(sys.get("danger", 0.0)),
		"planet_count": int(sys.get("planet_count", 0)),
		"scannable": true,
	}

func _body_info(entry: Dictionary, p: Node2D, surface_d: float) -> Dictionary:
	return {
		"planet": p,
		"node": p,
		"body": entry,
		"kind": str(entry.get("kind", "planet")),
		"name": str(entry.get("name", "")),
		"biome": str(entry.get("biome", "barren")),
		"distance": surface_d,
		"center": entry.get("center", Vector2.ZERO),
		"radius": float(entry.get("radius", 1000.0)),
		"planet_id": int(entry.get("parent_planet_id", entry.get("id", -1))),
		"moon_id": int(entry.get("moon_id", -1)),
		"key": str(entry.get("key", "")),
	}

## The body whose disc (plus `margin` px) contains world_pos, or {} when in open space.
func body_at(world_pos: Vector2, margin: float = 0.0) -> Dictionary:
	var best: Dictionary = {}
	var best_d := INF
	for entry: Dictionary in body_entries:
		var node_v: Variant = entry.get("node", null)
		if node_v == null or not is_instance_valid(node_v):
			continue
		var p := node_v as Node2D
		var c: Vector2 = entry["center"]
		var rad := float(entry["radius"])
		var dist := c.distance_to(world_pos)
		var inside := false
		if p.has_method("contains_world"):
			inside = bool(p.call("contains_world", world_pos))
		else:
			inside = dist <= rad
		if inside or dist <= rad + margin:
			var surface_d := maxf(0.0, dist - rad)
			if surface_d < best_d:
				best_d = surface_d
				best = _body_info(entry, p, surface_d)
	return best

## Nearest body by distance to its surface, within max_dist px (or {}).
func nearest_body(world_pos: Vector2, max_dist: float) -> Dictionary:
	var best: Dictionary = {}
	var best_d := INF
	for entry: Dictionary in body_entries:
		var node_v: Variant = entry.get("node", null)
		if node_v == null or not is_instance_valid(node_v):
			continue
		var p := node_v as Node2D
		var c: Vector2 = entry["center"]
		var rad := float(entry["radius"])
		var surface_d := maxf(0.0, c.distance_to(world_pos) - rad)
		if surface_d <= max_dist and surface_d < best_d:
			best_d = surface_d
			best = _body_info(entry, p, surface_d)
	return best

## The body whose atmosphere (disc + atmo ring) contains world_pos: {} or a body info
## dictionary with "altitude" (0 at surface, 1 at the rim, negative inside the disc).
func atmosphere_at(world_pos: Vector2) -> Dictionary:
	var best: Dictionary = {}
	var best_alt := INF
	for entry: Dictionary in body_entries:
		var node_v: Variant = entry.get("node", null)
		if node_v == null or not is_instance_valid(node_v):
			continue
		var p := node_v as Node2D
		var has := false
		if p.has_method("in_atmosphere"):
			has = bool(p.call("in_atmosphere", world_pos))
		else:
			var c: Vector2 = entry["center"]
			var rad := float(entry["radius"])
			var atmo := float(entry.get("atmo_height", rad * 0.18))
			has = c.distance_to(world_pos) <= rad + atmo
		if not has:
			continue
		var alt := 1.0
		if p.has_method("altitude"):
			alt = float(p.call("altitude", world_pos))
		if alt < best_alt:
			best_alt = alt
			best = _body_info(entry, p, 0.0)
			best["altitude"] = alt
			best["in_atmosphere"] = true
	return best

func in_quiet_pocket(pos: Vector2) -> bool:
	for a_v: Variant in anomaly_nodes:
		if not is_instance_valid(a_v):
			continue
		var anode := a_v as AsteroidFieldNode.Anomaly
		if anode == null or anode.kind != "quiet_pocket":
			continue
		if pos.distance_to(anode.global_position) <= anode.radius * 1.08:
			return true
	return false

## Forward terrain queries to the planet whose disc the segment touches, otherwise to a near
## asteroid field. Returns {hit, pos, normal, tile: Vector2i, id}.
func terrain_ray(from: Vector2, to: Vector2) -> Dictionary:
	for entry: Dictionary in body_entries:
		var node_v: Variant = entry.get("node", null)
		if node_v == null or not is_instance_valid(node_v):
			continue
		var p := node_v as Node2D
		var c: Vector2 = entry["center"]
		var rad := float(entry["radius"])
		if _seg_dist_sq(c, from, to) <= (rad + 6.0) * (rad + 6.0):
			if p.has_method("terrain_ray"):
				var r_v: Variant = p.call("terrain_ray", from, to)
				if r_v is Dictionary and bool((r_v as Dictionary).get("hit", false)):
					return r_v as Dictionary
	for f_v: Variant in fields:
		if not is_instance_valid(f_v):
			continue
		var f := f_v as AsteroidFieldNode
		var rr := float(f.field_radius) + 300.0
		if _seg_dist_sq(f.center, from, to) <= rr * rr:
			var fr := f.terrain_ray(from, to)
			if bool(fr.get("hit", false)):
				return fr
	return {"hit": false, "pos": to, "normal": Vector2.ZERO, "tile": Vector2i.ZERO, "id": 0}

static func _seg_dist_sq(c: Vector2, a: Vector2, b: Vector2) -> float:
	var ab := b - a
	var l2 := ab.length_squared()
	if l2 < 0.0001:
		return c.distance_squared_to(a)
	var t := clampf((c - a).dot(ab) / l2, 0.0, 1.0)
	var p := a + ab * t
	return c.distance_squared_to(p)
