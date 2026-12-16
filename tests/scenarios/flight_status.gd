extends RefCounted
## Screenshot scenario showing HUD warning states: damaged hull, drained shield, brownout,
## overheating, low fuel, a bound part slot highlighted and all four toast kinds.
##
##   tools\godot.cmd --path . --quit-after 600 res://tests/shot.tscn -- \
##       --script=res://tests/scenarios/flight_status.gd --frames=10 \
##       --out=user://flight_status.png

func setup(root: Node) -> void:
	var tree: SceneTree = root.get_tree()
	for i in 6:
		await tree.process_frame
	var v: Vessel = Game.player.vessel
	if v == null:
		return
	# Bind a couple of parts to slots so the binding bar has icons / short names and one toggle.
	var bound := 0
	for uid_v: Variant in v.design.parts:
		var uid: int = int(uid_v)
		var def_id := str(v.design.parts[uid].get("def", ""))
		if bound == 0 and def_id == "cockpit":
			v.design.parts[uid]["key"] = "part_1"
			v.design.parts[uid]["toggle"] = true
			bound += 1
		elif bound == 1 and def_id == "thruster_m":
			v.design.parts[uid]["key"] = "part_2"
			v.design.parts[uid]["toggle"] = false
			bound += 1
		elif bound == 2 and def_id == "shield_s":
			v.design.parts[uid]["key"] = "part_3"
			v.design.parts[uid]["toggle"] = false
			bound += 1
		elif bound == 3 and def_id == "wpn_pulse":
			v.design.parts[uid]["key"] = "part_4"
			bound += 1
		if bound >= 4:
			break
	# Damage every part to ~42 % so the hull bar shows the amber warning state.
	for uid_v2: Variant in v.design.parts:
		var uid2: int = int(uid_v2)
		v.hp[uid2] = v.part_hp_max(uid2) * 0.42
	v.shield = float(v.stats.get("shield_cap", 0.0)) * 0.25
	v.energy = float(v.stats.get("battery", 0.0)) * 0.12
	v.heat = float(v.stats.get("heat_cap", 0.0)) * 1.08
	v.fuel = float(v.stats.get("fuel_cap", 0.0)) * 0.12
	v.power_ratio = 0.55
	Input.action_press("thrust_fwd")
	Input.action_press("boost")
	Ev.toast("Salvage beacon detected on the outer ring.", "info")
	Ev.toast("Refit complete: hull plate added.", "good")
	Ev.toast("Power demand exceeds generation — brownout.", "warn")
	Ev.toast("Hull breach in cargo bay!", "bad")
	for i in 24:
		await tree.process_frame
