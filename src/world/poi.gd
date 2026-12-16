class_name Poi
extends RefCounted
## Deterministic points of interest for a planet/moon. Only placement, names and the
## terrain clearings are produced here; the gameplay structures come in later milestones.

const KINDS := {
	"ruins": {"radius": 120.0, "adj": ["Sunken", "Weathered", "Broken", "Silent", "Moss-grown", "Faded"], "noun": ["Archive", "Cloister", "Hall", "Reliquary", "Courtyard"]},
	"monolith": {"radius": 90.0, "adj": ["Humming", "Black", "Tilted", "Pale", "Carved"], "noun": ["Monolith", "Stele", "Obelisk", "Standing Stone"]},
	"wreck": {"radius": 140.0, "adj": ["Crashed", "Gutted", "Old", "Split", "Half-buried"], "noun": ["Freighter", "Hauler", "Surveyor", "Courier"]},
	"ore_deposit": {"radius": 110.0, "adj": ["Rich", "Exposed", "Veined", "Deep", "Glittering"], "noun": ["Outcrop", "Seam", "Lode", "Deposit"]},
	"drone_nest": {"radius": 100.0, "adj": ["Hissing", "Dormant", "Twisted", "Humming"], "noun": ["Hive", "Nest", "Burrow"]},
	"pirate_base": {"radius": 150.0, "adj": ["Raider", "Smuggler", "Cutthroat", "Quiet"], "noun": ["Camp", "Landing", "Outpost", "Hollow"]},
	"crystal_grove": {"radius": 120.0, "adj": ["Singing", "Glassy", "Pale", "Shimmering"], "noun": ["Grove", "Spire Field", "Crystal Stand"]},
	"geyser": {"radius": 80.0, "adj": ["Steaming", "Bubbling", "Sulphur", "Scalding"], "noun": ["Geyser", "Vent", "Spring"]},
}

const CLEARING_RADIUS_TILES := 26.0
const CLEARING_DIAMETER_MIN := 40.0
const CLEARING_DIAMETER_MAX := 60.0
const POI_MIN_DIST := 900.0
const POI_MAX_DIST_FRACTION := 0.6
const POI_SEPARATION := 240.0

static func kind_ids() -> Array:
	var ids: Array = KINDS.keys()
	ids.sort()
	return ids

## Deterministic 0..6 points of interest for a body. Each entry:
## {id, kind, world_pos, name, radius}.
static func generate(seed_value: int, radius_px: float, center_px: Vector2, biome_id: String = "") -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = TerrainGen.hash_int(seed_value, 0x901, 17)
	var count := rng.randi_range(0, 6)
	var kinds := kind_ids()
	var out: Array = []
	var min_d := POI_MIN_DIST
	var max_d := maxf(min_d, radius_px * POI_MAX_DIST_FRACTION)
	for i in count:
		for _attempt in 28:
			var kind := str(kinds[rng.randi_range(0, kinds.size() - 1)])
			var kdef: Dictionary = KINDS[kind]
			var r := float(kdef["radius"])
			var ang := rng.randf_range(0.0, TAU)
			var dist := rng.randf_range(min_d, max_d)
			var pos := center_px + Vector2(cos(ang), sin(ang)) * dist
			# keep clear of the landing zone at the disc centre and of other POIs
			if dist < 480.0 + r:
				continue
			if dist + r > radius_px * 0.86:
				continue
			var ok := true
			for p_v: Variant in out:
				var p: Dictionary = p_v
				var pp: Vector2 = p["world_pos"]
				if pos.distance_to(pp) < r + float(p["radius"]) + POI_SEPARATION:
					ok = false
					break
			if not ok:
				continue
			var adj: Array = kdef["adj"]
			var noun: Array = kdef["noun"]
			var pname: String = "%s %s" % [str(adj[rng.randi_range(0, adj.size() - 1)]), str(noun[rng.randi_range(0, noun.size() - 1)])]
			out.append({
				"id": "%s_%d" % [kind, i],
				"kind": kind,
				"world_pos": pos,
				"name": pname,
				"radius": r,
			})
			break
	return out

## Tile-space clearings ({tx, ty, r}) for the generator: the central landing zone, a couple of
## satellite clearings near it and one around every POI. Origin of the tile grid is
## center - (radius, radius).
static func build_clearings(seed_value: int, radius_px: float, center_px: Vector2, pois: Array) -> Array:
	var origin := center_px - Vector2(radius_px, radius_px)
	var ct := floori(radius_px / 16.0)
	var out: Array = []
	var r_centre := clampf(CLEARING_RADIUS_TILES, CLEARING_DIAMETER_MIN * 0.5, CLEARING_DIAMETER_MAX * 0.5)
	out.append({"tx": ct, "ty": ct, "r": r_centre})
	var disc_tiles := radius_px / 16.0
	for i in 2:
		var ang := TerrainGen.hash01(seed_value, 0xC1 + i, 41) * TAU
		var dist := lerpf(62.0, minf(120.0, maxf(62.0, disc_tiles * 0.25)), TerrainGen.hash01(seed_value, 0xC2 + i, 43))
		var sx := ct + int(round(cos(ang) * dist))
		var sy := ct + int(round(sin(ang) * dist))
		var r := lerpf(20.0, 24.0, TerrainGen.hash01(seed_value, 0xC3 + i, 47))
		var dx := float(sx - ct)
		var dy := float(sy - ct)
		if sqrt(dx * dx + dy * dy) + r < disc_tiles * 0.8:
			out.append({"tx": sx, "ty": sy, "r": r})
	for p_v: Variant in pois:
		var p: Dictionary = p_v
		var wp: Vector2 = p["world_pos"]
		var tx := floori((wp.x - origin.x) / 16.0)
		var ty := floori((wp.y - origin.y) / 16.0)
		var r_t := maxf(8.0, ceilf((float(p["radius"]) + 24.0) / 16.0))
		out.append({"tx": tx, "ty": ty, "r": r_t})
	return out
