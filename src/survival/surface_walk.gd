class_name SurfaceWalk
extends RefCounted
## Planet-surface walking helpers for an on-foot Character whose `vessel` is null: collision
## against the planet's TileWorld (tiles are stored relative to planet.gen.origin), the landed
## ship's footprint cells (axis-aligned in ship-local space) and the planet disc edge, plus a
## spawn finder that picks a walkable tile just outside the landed ship.

const EDGE_MARGIN := 16.0
## Cache of ship footprint cells per vessel instance. Building the rect list walks every part and
## its cells in GDScript; SurfaceWalk.move()/dist_to_ship()/is_clear() call this several times per
## physics tick while walking on a planet, so the footprint is built once per (vessel, design,
## part count) and reused. Call clear_cache() if a ship's design is mutated in place.
static var _ship_cells_cache: Dictionary = {}   # instance id -> {design, count, cells}

## Tiny ship-cell rectangles (ship-local px) occupied by the vessel's parts.
## The returned array is cached and must not be mutated by callers.
static func ship_local_cells(vessel: Vessel) -> Array[Rect2]:
	var none: Array[Rect2] = []
	if vessel == null or not is_instance_valid(vessel) or vessel.design == null:
		return none
	var design: ShipDesign = vessel.design
	var count: int = design.parts.size()
	var vid: int = vessel.get_instance_id()
	var entry_v: Variant = _ship_cells_cache.get(vid, null)
	if entry_v is Dictionary:
		var entry: Dictionary = entry_v
		if entry["design"] == design and int(entry["count"]) == count:
			return entry["cells"]
	var out: Array[Rect2] = []
	var ps := float(C.PART)
	for uid_v: Variant in design.parts:
		var cells: Array[Vector2i] = design.part_cells(int(uid_v))
		for c: Vector2i in cells:
			out.append(Rect2(float(c.x) * ps, float(c.y) * ps, ps, ps))
	if _ship_cells_cache.size() > 96:
		_ship_cells_cache.clear()
	_ship_cells_cache[vid] = {"design": design, "count": count, "cells": out}
	return out

static func clear_cache() -> void:
	_ship_cells_cache.clear()

## Moves a circle out of the ship's occupied cells (in ship-local space) and returns world pos.
static func resolve_ship(vessel: Vessel, world_pos: Vector2, radius: float) -> Vector2:
	if vessel == null or not is_instance_valid(vessel) or vessel.design == null:
		return world_pos
	var cells := ship_local_cells(vessel)
	if cells.is_empty():
		return world_pos
	var lp: Vector2 = vessel.to_local(world_pos)
	var r2 := radius * radius
	for _pass in 2:
		var moved := false
		for rect: Rect2 in cells:
			var cx := clampf(lp.x, rect.position.x, rect.end.x)
			var cy := clampf(lp.y, rect.position.y, rect.end.y)
			var dx := lp.x - cx
			var dy := lp.y - cy
			var d2 := dx * dx + dy * dy
			if d2 >= r2:
				continue
			moved = true
			if d2 > 1e-8:
				var d := sqrt(d2)
				lp += Vector2(dx, dy) / d * (radius - d)
			else:
				# Centre is inside the cell: push out through the nearest edge.
				var left := lp.x - rect.position.x
				var right := rect.end.x - lp.x
				var top := lp.y - rect.position.y
				var bottom := rect.end.y - lp.y
				var m := minf(minf(left, right), minf(top, bottom))
				if m == left:
					lp.x = rect.position.x - radius
				elif m == right:
					lp.x = rect.end.x + radius
				elif m == top:
					lp.y = rect.position.y - radius
				else:
					lp.y = rect.end.y + radius
		if not moved:
			break
	return vessel.to_global(lp)

## Distance from a world point to the nearest occupied ship cell (0 when inside the footprint).
static func dist_to_ship(vessel: Vessel, world_pos: Vector2) -> float:
	if vessel == null or not is_instance_valid(vessel) or vessel.design == null:
		return INF
	var cells := ship_local_cells(vessel)
	if cells.is_empty():
		return INF
	var lp: Vector2 = vessel.to_local(world_pos)
	var best := INF
	for rect: Rect2 in cells:
		var cx := clampf(lp.x, rect.position.x, rect.end.x)
		var cy := clampf(lp.y, rect.position.y, rect.end.y)
		var d := Vector2(lp.x - cx, lp.y - cy).length()
		if d < best:
			best = d
			if d <= 0.0:
				return 0.0
	return best

static func overlaps_ship(vessel: Vessel, world_pos: Vector2, radius: float) -> bool:
	return dist_to_ship(vessel, world_pos) < radius - 0.01

## True when the player is close enough to the landed ship's footprint (or hatch) to climb in.
static func within_board_reach(vessel: Vessel, world_pos: Vector2, reach: float = 20.0) -> bool:
	return dist_to_ship(vessel, world_pos) <= reach

## World position pushed out of the planet's solid terrain tiles.
static func resolve_terrain(planet: Planet, world_pos: Vector2, radius: float) -> Vector2:
	if planet == null or planet.world == null:
		return world_pos
	var origin: Vector2 = planet.gen.origin if planet.gen != null else Vector2.ZERO
	var local := world_pos - origin
	var pushed: Vector2 = planet.world.resolve_circle(local, radius)
	return pushed + origin

## Keeps a world position at least `margin` px inside the planet disc edge.
static func clamp_to_disc(planet: Planet, world_pos: Vector2, margin: float = EDGE_MARGIN) -> Vector2:
	if planet == null:
		return world_pos
	var lim := maxf(planet.radius - margin, 1.0)
	var off := world_pos - planet.center
	var d2 := off.length_squared()
	if d2 <= lim * lim:
		return world_pos
	var d := sqrt(d2)
	if d < 0.0001:
		return planet.center
	return planet.center + off / d * lim

## One movement step: terrain, disc edge and ship footprint, all resolved. `dir` need not be
## normalised (it is limited to length 1 by the caller).
static func move(planet: Planet, vessel: Vessel, from: Vector2, dir: Vector2, speed: float, delta: float, radius: float) -> Vector2:
	if planet == null or delta <= 0.0 or speed <= 0.0:
		return from
	var p := from + dir * speed * delta
	for _i in 2:
		p = resolve_terrain(planet, p, radius)
		p = clamp_to_disc(planet, p, EDGE_MARGIN)
		if vessel != null and is_instance_valid(vessel):
			p = resolve_ship(vessel, p, radius)
	p = resolve_terrain(planet, p, radius)
	p = clamp_to_disc(planet, p, EDGE_MARGIN)
	return p

## True when a circle of `radius` can stand at world_pos (walkable ground, clear of rock and ship).
static func is_clear(planet: Planet, vessel: Vessel, world_pos: Vector2, radius: float) -> bool:
	if planet == null:
		return false
	if not planet.is_walkable_at(world_pos):
		return false
	if world_pos.distance_to(clamp_to_disc(planet, world_pos, EDGE_MARGIN)) > 0.01:
		return false
	if overlaps_ship(vessel, world_pos, radius + 0.5):
		return false
	var r := resolve_terrain(planet, world_pos, radius)
	return r.distance_to(world_pos) <= 0.25

## Nearest walkable tile centre just outside the landed ship's footprint (Vector2.INF if none).
static func find_spawn(planet: Planet, vessel: Vessel, radius: float) -> Vector2:
	if planet == null or planet.gen == null or planet.world == null:
		return Vector2.INF
	var center := planet.center
	if vessel != null and is_instance_valid(vessel):
		var com_v: Variant = vessel.stats.get("com", Vector2.ZERO) if not vessel.stats.is_empty() else Vector2.ZERO
		var com: Vector2 = com_v if com_v is Vector2 else Vector2.ZERO
		center = vessel.global_transform * com
	var tc := planet.world_to_tile(center)
	for ring in range(1, 90):
		var best := Vector2.INF
		var best_d := INF
		var open_best := Vector2.INF
		var open_d := INF
		for dy in range(-ring, ring + 1):
			for dx in range(-ring, ring + 1):
				if maxi(absi(dx), absi(dy)) != ring:
					continue
				var pos := planet.tile_to_world(tc.x + dx, tc.y + dy)
				if not is_clear(planet, vessel, pos, radius):
					continue
				var d := pos.distance_squared_to(center)
				if d < best_d:
					best_d = d
					best = pos
				# Prefer a hatch spot with at least one open cardinal step so the player never
				# exits the ship into a pocket walled in by hull, rock or water.
				if d < open_d and _has_open_step(planet, vessel, pos, radius):
					open_d = d
					open_best = pos
		if open_best.is_finite():
			return open_best
		if best.is_finite():
			return best
	return Vector2.INF

static func _has_open_step(planet: Planet, vessel: Vessel, pos: Vector2, radius: float) -> bool:
	for d: Vector2 in [Vector2.RIGHT, Vector2.LEFT, Vector2.DOWN, Vector2.UP]:
		if is_clear(planet, vessel, pos + d * 24.0, radius):
			return true
	return false
