extends RefCounted
## Screenshot scenario for the enemy AI + HUD targeting additions: spawns a pirate wave through
## the AIDirector, places the wave around the player's ship so the fight is in view, selects the
## gunship as the HUD target and gives it partial hull/shield so the target panel shows real bars.
## Also adds a neutral hauler so the radar shows hostile (red), neutral (grey) and friendly (teal).
##
##   tools\godot.cmd --path . --quit-after 900 res://tests/shot.tscn -- \
##       --script=res://tests/scenarios/enemy_ai_demo.gd --frames=40 --shots=3 --every=45 \
##       --out=C:/Users/Jayden/AppData/Local/Temp/opencode/enemy_ai_fight.png

var _tree: SceneTree = null

func _frames(n: int) -> void:
	for i in n:
		await _tree.process_frame

func _has_def(d: ShipDesign, def_id: String) -> bool:
	for uid_v: Variant in d.parts.keys():
		if str((d.parts[uid_v] as Dictionary).get("def", "")) == def_id:
			return true
	return false

func setup(root: Node) -> void:
	_tree = root.get_tree()
	await _frames(10)
	var arena: Arena = Game.world as Arena
	var pv: Variant = Game.player.get("vessel") if Game.player != null else null
	if arena == null or not (pv is Vessel):
		return
	var player_vessel: Vessel = pv
	# The starter ship has no sensor part; give this demo 1600 px so the radar and target
	# selection show the whole fight (real ships get this from a Sensor Array part).
	player_vessel.stats["sensor_range"] = 1600.0
	var pcenter := Targeting.center(player_vessel)
	var director := AIDirector.new()
	director.name = "EnemyAIDemoDirector"
	director.auto_waves = false
	director.ambient_traders = false
	arena.add_child(director)
	await _frames(2)
	# Spawn a wave through the director, then bring it into view around the player's ship.
	var wave := director.spawn_wave(4, C.TEAM_PIRATE)
	var offsets: Array[Vector2] = [
		Vector2(430.0, -110.0),
		Vector2(575.0, 235.0),
		Vector2(615.0, -300.0),
		Vector2(330.0, 330.0),
		Vector2(-520.0, 250.0),
		Vector2(840.0, -30.0),
	]
	for i in wave.size():
		var v: Vessel = wave[i]
		if v == null or not is_instance_valid(v):
			continue
		var off: Vector2 = offsets[i % offsets.size()]
		var pos := pcenter + off
		var rot := (pcenter - pos).angle()
		var com_v: Variant = v.stats.get("com", Vector2.ZERO)
		var com: Vector2 = com_v if com_v is Vector2 else Vector2.ZERO
		v.global_transform = Transform2D(rot, pos - com.rotated(rot))
		v.linear_velocity = Vector2.ZERO
		v.angular_velocity = 0.0
		v.reset_physics_interpolation()
		if v.brain is AIBrain:
			var b: AIBrain = v.brain
			b.home = pos
			# Orbit upward on both sides so the fight frames nicely above the binding bar.
			b.orbit_sign = 1.0 if off.x >= 0.0 else -1.0
	# A neutral trader in view (pacifist hauler flying between arena points).
	var hauler := ShipGenerator.generate("hauler", 4400, 4242, 1)
	var trader_pos := pcenter + Vector2(80.0, -440.0)
	director.spawn_ship(hauler, trader_pos, C.TEAM_NEUTRAL, {
		"brain": true,
		"pacifist": true,
		"rot": 0.05,
		"skill": 0.4,
		"aggression": 0.1,
		"waypoints": [pcenter + Vector2(260.0, -430.0), pcenter + Vector2(-300.0, -430.0)],
	})
	# Let the brains turn toward the player, settle at their preferred range and open fire.
	await _frames(210)
	# Pick the gunship as the HUD target (it has missile launchers); fall back to any ship.
	var target: Vessel = null
	for v_v: Variant in wave:
		if not is_instance_valid(v_v):
			continue
		var v: Vessel = v_v
		if not v.is_derelict and _has_def(v.design, "wpn_missile") and v.design.kind == "ship":
			target = v
			break
	if target == null:
		for v_v2: Variant in wave:
			if is_instance_valid(v_v2) and not (v_v2 as Vessel).is_derelict and (v_v2 as Vessel).kind == "ship":
				target = v_v2
				break
	if target != null:
		# Show a damaged target: partial shield and roughly 65-75 % hull.
		var sh_cap := float(target.stats.get("shield_cap", 0.0))
		if sh_cap > 0.0:
			target.shield = sh_cap * 0.34
		var k := 0
		for uid_v: Variant in target.hp.keys():
			var uid: int = int(uid_v)
			var frac := 0.62 + 0.05 * float(k % 4)
			target.hp[uid] = target.part_hp_max(uid) * frac
			k += 1
		if Game.hud is Hud:
			var hud := Game.hud as Hud
			hud.target_state().target = target
	# A couple of frames for the HUD to draw the bracket/panel/radar with the selection.
	await _frames(4)
