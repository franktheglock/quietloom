class_name CombatManager
extends Node
## Wires the combat core to the world (DESIGN.md 6): creates the Projectiles node (exposed as
## Game.projectiles) and the Salvage node, attaches a WeaponController to every vessel (on
## "vessel_spawned" and to vessels already in the tree, never twice), and forwards "salvage_drop"
## events to the salvage field.

var projectiles: Projectiles = null
var salvage: Salvage = null
var controllers: Dictionary = {}       # vessel instance id -> WeaponController

func _init() -> void:
	projectiles = Projectiles.new()
	projectiles.name = "Projectiles"
	add_child(projectiles)
	salvage = Salvage.new()
	salvage.name = "Salvage"
	add_child(salvage)

func _ready() -> void:
	# Expose on the Game autoload. Game.set() is a no-op until game.gd declares these properties;
	# the metas are a fallback lookup for modules that cannot rely on the typed members yet.
	Game.set("projectiles", projectiles)
	Game.set("combat", self)
	Game.set_meta("projectiles", projectiles)
	Game.set_meta("combat", self)
	Ev.on("vessel_spawned", _on_vessel_spawned)
	Ev.on("salvage_drop", _on_salvage_drop)
	if is_inside_tree():
		var tree := get_tree()
		if tree != null:
			for n: Node in tree.get_nodes_in_group("vessels"):
				if n is Vessel:
					attach_to_vessel(n as Vessel)

func _exit_tree() -> void:
	Ev.off("vessel_spawned", _on_vessel_spawned)
	Ev.off("salvage_drop", _on_salvage_drop)
	if Game.has_meta("projectiles") and Game.get_meta("projectiles") == projectiles:
		Game.remove_meta("projectiles")
	if Game.has_meta("combat") and Game.get_meta("combat") == self:
		Game.remove_meta("combat")

## Attaches a WeaponController to `vessel` unless it already has one. Returns the controller.
func attach_to_vessel(vessel: Vessel) -> WeaponController:
	if vessel == null or not is_instance_valid(vessel):
		return null
	var existing_v: Variant = vessel.get_meta("weapon_controller") if vessel.has_meta("weapon_controller") else null
	if existing_v != null and is_instance_valid(existing_v) and existing_v is WeaponController:
		var existing: WeaponController = existing_v
		controllers[vessel.get_instance_id()] = existing
		return existing
	var child: Node = vessel.get_node_or_null("WeaponController")
	if child is WeaponController:
		var existing2: WeaponController = child
		vessel.set_meta("weapon_controller", existing2)
		controllers[vessel.get_instance_id()] = existing2
		return existing2
	var wc := WeaponController.new()
	wc.name = "WeaponController"
	wc.vessel = vessel
	wc.projectiles = projectiles
	vessel.add_child(wc, false)
	vessel.set_meta("weapon_controller", wc)
	controllers[vessel.get_instance_id()] = wc
	return wc

## Returns the WeaponController of `vessel`, or null when it has none (or was freed).
func controller_for(vessel: Vessel) -> WeaponController:
	if vessel == null or not is_instance_valid(vessel):
		return null
	var id: int = vessel.get_instance_id()
	if controllers.has(id):
		var c_v: Variant = controllers[id]
		if c_v == null or not is_instance_valid(c_v):
			controllers.erase(id)
		elif c_v is WeaponController and (c_v as WeaponController).vessel == vessel:
			return c_v as WeaponController
		else:
			controllers.erase(id)
	var meta_v: Variant = vessel.get_meta("weapon_controller") if vessel.has_meta("weapon_controller") else null
	if meta_v != null and is_instance_valid(meta_v) and meta_v is WeaponController:
		controllers[id] = meta_v
		return meta_v as WeaponController
	return null

func _on_vessel_spawned(data: Dictionary) -> void:
	var vv: Variant = data.get("vessel", null)
	if vv is Vessel:
		attach_to_vessel(vv as Vessel)

func _on_salvage_drop(data: Dictionary) -> void:
	if salvage == null or not is_instance_valid(salvage):
		return
	var pv: Variant = data.get("pos", Vector2.ZERO)
	var pos: Vector2 = pv if pv is Vector2 else Vector2.ZERO
	var part_def: String = str(data.get("part_def", ""))
	var team: int = int(data.get("team", C.TEAM_NEUTRAL))
	salvage.spawn(pos, part_def, team)

var _prune_countdown: int = 120

func _physics_process(_delta: float) -> void:
	# Prune freed vessels from the controller map now and then (not every tick).
	_prune_countdown -= 1
	if _prune_countdown <= 0:
		_prune_countdown = 120
		if controllers.size() > 64:
			for id_v: Variant in controllers.keys():
				var c_v: Variant = controllers[id_v]
				if c_v == null or not is_instance_valid(c_v):
					controllers.erase(id_v)
