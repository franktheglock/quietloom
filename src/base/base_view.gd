class_name BaseView
extends Node2D
## Procedural world-space renderer for one PlayerBase: distinct module sprites, emissive lights,
## status LEDs, turret aim, drill/rotor animation, shield dome, tracers and PointLight2D lamps.
## Coordinates are world pixels (the view is parented at the world origin).

const TILE_PX := 16.0
const CORE_COL := Color(0.32, 0.84, 0.86, 1.0)
const STEEL := Color(0.34, 0.38, 0.44, 1.0)
const STEEL_DARK := Color(0.18, 0.21, 0.26, 1.0)
const STEEL_LIGHT := Color(0.56, 0.62, 0.70, 1.0)
const LED_GREEN := Color(0.36, 0.96, 0.56, 1.0)
const LED_AMBER := Color(1.0, 0.72, 0.26, 1.0)
const LED_RED := Color(1.0, 0.30, 0.26, 1.0)
const LAMP_COL := Color(1.0, 0.88, 0.58, 1.0)
const REFINER_TIME := 4.0
const FAB_TIME := 4.0
const MINE_TIME := 3.0
## Redraw rates (Hz) for performance tiers 0..3. Animations are procedural and slow (pulses, spins,
## drills), so 30 Hz is visually smooth and halves canvas redraw/CPU cost; lower tiers trade more.
const REDRAW_HZ: Array[float] = [30.0, 15.0, 10.0, 8.0]

var base: PlayerBase = null
var planet: Node2D = null
var lamps: Dictionary = {}         # Vector2i -> PointLight2D
var time: float = 0.0
var _light_tex: Texture2D = null

# --- throttling / caches (perf) -------------------------------------------------------------
var redraw_requests: int = 0
var draw_count: int = 0
var _redraw_acc: float = 0.0
var _redraw_interval: float = 1.0 / 30.0
var _perf_tier: int = 0
var _perf_cb: Callable
var _cached_origins: Array[Vector2i] = []
var _origins_count: int = -1
var _ore_cache: Array[Dictionary] = []
var _ore_sig_count: int = -1
var _ore_sig_rev: int = -1
var _ore_sig_planet: int = 0
var origin_cache_builds: int = 0
var ore_cache_builds: int = 0

func _init() -> void:
	z_index = 4
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF

func _ready() -> void:
	set_process(true)
	_perf_cb = Callable(self, "_on_perf_tier_changed")
	if has_node("/root/Ev"):
		Ev.on("perf_tier_changed", _perf_cb)
	if Settings.has_method("get_perf_tier"):
		_apply_perf_tier(int(Settings.get_perf_tier()))
	sync_lamps()

func bind(p_base: PlayerBase, p_planet: Node2D) -> void:
	base = p_base
	planet = p_planet
	if base != null:
		base.view = self
	_origins_count = -1
	_ore_sig_count = -1
	sync_lamps()
	queue_redraw()

func _process(delta: float) -> void:
	if base == null or not visible:
		return
	time += delta
	_redraw_acc += delta
	if _redraw_acc >= _redraw_interval:
		_redraw_acc = 0.0
		redraw_requests += 1
		queue_redraw()

func _on_perf_tier_changed(data: Dictionary) -> void:
	_apply_perf_tier(int(data.get("tier", _perf_tier)))

func _apply_perf_tier(tier: int) -> void:
	var t: int = clampi(tier, 0, REDRAW_HZ.size() - 1)
	if t == _perf_tier and _perf_cb.is_valid():
		return
	_perf_tier = t
	_redraw_interval = 1.0 / REDRAW_HZ[t]
	if _perf_tier >= 1:
		# Under load, drop the per-lamp PointLight2D lights (the drawn lamp glow stays).
		for k_v: Variant in lamps:
			var l_v: Variant = lamps[k_v]
			if l_v is PointLight2D and is_instance_valid(l_v):
				(l_v as PointLight2D).enabled = false
				(l_v as PointLight2D).visible = false
	elif base != null:
		sync_lamps()
	queue_redraw()

func get_redraw_interval() -> float:
	return _redraw_interval

func get_perf_tier() -> int:
	return _perf_tier

## Drops cached origin / ore-glow data (call after module edits if not going through sync_lamps).
func invalidate_cache() -> void:
	_origins_count = -1
	_ore_sig_count = -1

## Updates PointLight2D positions/energy and prunes removed lamps.
func sync_lamps() -> void:
	_origins_count = -1
	_ore_sig_count = -1
	if base == null or planet == null or not is_instance_valid(planet):
		_clear_lamps()
		return
	var wanted: Dictionary = {}
	for o_v: Variant in base.modules:
		var m: Dictionary = base.modules[o_v]
		if str(m.get("id", "")) != "lamp":
			continue
		var ov: Variant = m.get("origin", Vector2i.ZERO)
		if not (ov is Vector2i):
			continue
		var origin: Vector2i = ov as Vector2i
		wanted[origin] = true
		var light_v: Variant = lamps.get(origin, null)
		var light: PointLight2D = null
		if light_v is PointLight2D and is_instance_valid(light_v):
			light = light_v as PointLight2D
		else:
			light = PointLight2D.new()
			light.name = "LampLight_%d_%d" % [origin.x, origin.y]
			light.texture = _radial_texture()
			light.texture_scale = 2.5
			light.color = LAMP_COL
			light.blend_mode = Light2D.BLEND_MODE_ADD
			light.shadow_enabled = false
			add_child(light)
			lamps[origin] = light
		var enabled := bool(m.get("enabled", true))
		var powered := bool(base.powered.get(origin, enabled))
		var ratio := clampf(base.power_ratio, 0.0, 1.0)
		light.position = base.module_world_center(m)
		var lit: bool = enabled and powered and _perf_tier == 0
		light.enabled = lit
		if enabled and powered:
			light.energy = 0.08 + 0.46 * ratio
		else:
			light.energy = 0.0
		light.visible = lit
	for k_v: Variant in lamps.keys():
		if wanted.has(k_v):
			continue
		var old_v: Variant = lamps[k_v]
		if old_v is Node and is_instance_valid(old_v):
			(old_v as Node).queue_free()
		lamps.erase(k_v)

func _clear_lamps() -> void:
	for k_v: Variant in lamps.keys():
		var old_v: Variant = lamps[k_v]
		if old_v is Node and is_instance_valid(old_v):
			(old_v as Node).queue_free()
	lamps.clear()

func get_lamp_light(origin: Vector2i) -> PointLight2D:
	var v: Variant = lamps.get(origin, null)
	if v is PointLight2D and is_instance_valid(v):
		return v as PointLight2D
	return null

func _exit_tree() -> void:
	if _perf_cb.is_valid() and has_node("/root/Ev"):
		Ev.off("perf_tier_changed", _perf_cb)
	_clear_lamps()
	_light_tex = null

func _radial_texture() -> Texture2D:
	if _light_tex != null:
		return _light_tex
	var grad := Gradient.new()
	grad.set_color(0, Color(1.0, 1.0, 1.0, 1.0))
	grad.set_color(1, Color(1.0, 1.0, 1.0, 0.0))
	grad.add_point(0.35, Color(1.0, 0.95, 0.8, 0.72))
	grad.add_point(0.7, Color(1.0, 0.86, 0.6, 0.22))
	var tex := GradientTexture2D.new()
	tex.gradient = grad
	tex.width = 128
	tex.height = 128
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(1.0, 0.5)
	_light_tex = tex
	return tex

func _is_powered(origin: Vector2i, m: Dictionary) -> bool:
	if base == null:
		return bool(m.get("enabled", true))
	return bool(base.powered.get(origin, bool(m.get("enabled", true))))

func _is_enabled(m: Dictionary) -> bool:
	return bool(m.get("enabled", true))

func _led_col(origin: Vector2i, m: Dictionary, powered: bool) -> Color:
	if not _is_enabled(m):
		return LED_RED
	var hp := float(m.get("hp", 1.0))
	var def_hp := BaseBuild.hp_of(str(m.get("id", "")))
	if def_hp > 0.0 and hp / def_hp < 0.35:
		return LED_AMBER
	if powered:
		return LED_GREEN
	return LED_AMBER

func _draw() -> void:
	draw_count += 1
	if base == null or planet == null or not is_instance_valid(planet):
		return
	_draw_ore_glows()
	var origins: Array[Vector2i] = _sorted_origins_cached()
	for o_v: Vector2i in origins:
		if not base.modules.has(o_v):
			continue
		var m: Dictionary = base.modules[o_v]
		var ov: Variant = m.get("origin", o_v)
		var origin: Vector2i = ov as Vector2i if ov is Vector2i else Vector2i.ZERO
		_draw_module(origin, m)
	# Shield dome over the whole base while the projector is active.
	_draw_shield()
	_draw_tracers()

func _sorted_origins_cached() -> Array[Vector2i]:
	if base.modules.size() != _origins_count:
		_cached_origins = base.sorted_origins()
		_origins_count = base.modules.size()
		origin_cache_builds += 1
	return _cached_origins

func _world_revision() -> int:
	if planet != null and is_instance_valid(planet):
		var w_v: Variant = planet.get("world")
		if w_v is TileWorld:
			return (w_v as TileWorld).get_revision()
	return 0

## Soft pulsing glow on mineable vein tiles adjacent to enabled auto-miners. The vein list is
## rebuilt only when modules or tiles change (was scanning 9 tiles x miners x DB.tile every draw).
func _refresh_ore_cache() -> void:
	if base == null or planet == null or not is_instance_valid(planet):
		return
	if not (planet.has_method("tile_at_tile") or planet.has_method("tile_at")):
		return
	var count: int = base.modules.size()
	var rev: int = _world_revision()
	var pid: int = planet.get_instance_id()
	if count == _ore_sig_count and rev == _ore_sig_rev and pid == _ore_sig_planet:
		return
	_ore_cache.clear()
	_ore_sig_count = count
	_ore_sig_rev = rev
	_ore_sig_planet = pid
	ore_cache_builds += 1
	var offs: Array[Vector2i] = [Vector2i(0, 0), Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1), Vector2i(1, 1), Vector2i(1, -1), Vector2i(-1, 1), Vector2i(-1, -1)]
	for o_v: Variant in base.modules:
		var m: Dictionary = base.modules[o_v]
		if str(m.get("id", "")) != "miner" or not bool(m.get("enabled", true)):
			continue
		var ov: Variant = m.get("origin", Vector2i.ZERO)
		if not (ov is Vector2i):
			continue
		var o: Vector2i = ov as Vector2i
		for off: Vector2i in offs:
			var tx := o.x + off.x
			var ty := o.y + off.y
			var tid := _tile_id_at(tx, ty)
			if tid <= 0:
				continue
			var tdef := DB.tile(tid)
			var drops_v: Variant = tdef.get("drop", null)
			if not (drops_v is Dictionary) or (drops_v as Dictionary).is_empty():
				continue
			if int(tdef.get("hard", 0)) <= 0:
				continue
			var col := Color(1.0, 0.78, 0.36, 1.0)
			var cv: Variant = tdef.get("color", null)
			if cv is Array and (cv as Array).size() >= 3:
				var ca: Array = cv as Array
				col = Color(float(ca[0]), float(ca[1]), float(ca[2])).lightened(0.25)
			var wp_v: Variant = planet.call("tile_to_world", tx, ty)
			if not (wp_v is Vector2):
				continue
			_ore_cache.append({"wp": wp_v as Vector2, "col": col, "phase": float(tx * 7 + ty * 13) * 0.21})

func _draw_ore_glows() -> void:
	_refresh_ore_cache()
	for item: Dictionary in _ore_cache:
		var col: Color = item["col"]
		var wp: Vector2 = item["wp"]
		var pulse := 0.5 + 0.5 * sin(time * 2.6 + float(item["phase"]))
		draw_circle(wp, 9.0, Color(col.r, col.g, col.b, 0.10 + 0.08 * pulse))
		draw_circle(wp, 3.6, Color(col.r, col.g, col.b, 0.28 + 0.25 * pulse))
		draw_circle(wp + Vector2(-2.0, -2.0) * (0.4 + 0.3 * pulse), 1.2, Color(1.0, 0.96, 0.8, 0.55 + 0.35 * pulse))

func get_ore_glow_cache_size() -> int:
	return _ore_cache.size()

func _tile_id_at(tx: int, ty: int) -> int:
	if planet.has_method("tile_at_tile"):
		var v: Variant = planet.call("tile_at_tile", tx, ty)
		if v is int:
			return int(v)
	if planet.has_method("tile_at") and planet.has_method("tile_to_world"):
		var wp: Variant = planet.call("tile_to_world", tx, ty)
		if wp is Vector2:
			var v2: Variant = planet.call("tile_at", wp)
			if v2 is int:
				return int(v2)
	return 0

func _draw_module(origin: Vector2i, m: Dictionary) -> void:
	var rect := base.module_world_rect(m)
	var c := rect.position + rect.size * 0.5
	if rect.size.x <= 0.0:
		return
	var id := str(m.get("id", ""))
	var powered := _is_powered(origin, m)
	var enabled := _is_enabled(m)
	var ratio := clampf(base.power_ratio, 0.0, 1.0)
	var phase := float(origin.x * 7 + origin.y * 13) * 0.37
	var t := time
	# Drop shadow + base plate common to every module.
	draw_rect(Rect2(rect.position + Vector2(2.0, 2.5), rect.size), Color(0.0, 0.0, 0.0, 0.28), true)
	draw_rect(rect.grow(-0.5), Color(0.10, 0.13, 0.17, 0.92), true)
	draw_rect(rect.grow(-0.5), Color(0.30, 0.36, 0.42, 0.75), false, 1.0)
	match id:
		"outpost_core":
			_draw_core(rect, c, enabled, powered, t, ratio)
		"solar_panel":
			_draw_solar(rect, c, enabled, powered, t, ratio)
		"wind_turbine":
			_draw_wind(rect, c, enabled, powered, t)
		"reactor":
			_draw_reactor(rect, c, m, enabled, powered, t)
		"battery":
			_draw_battery(rect, c, enabled, powered)
		"storage_vault":
			_draw_vault(rect, c, enabled, powered)
		"refiner":
			_draw_refiner(rect, c, m, enabled, powered, t, phase)
		"fabricator":
			_draw_fabricator(rect, c, m, enabled, powered, t, phase)
		"miner":
			_draw_miner(rect, c, m, enabled, powered, t, phase)
		"landing_pad":
			_draw_pad(rect, c, enabled, powered, t)
		"turret":
			_draw_turret(rect, c, m, enabled, powered, t)
		"shield_projector":
			_draw_shield_projector(rect, c, enabled, powered, t)
		"lamp":
			_draw_lamp(rect, c, enabled, powered, t, ratio)
		"wall":
			_draw_wall(rect, c, m, enabled)
		"drone_pad":
			_draw_drone_pad(rect, c, enabled, powered, t)
		_:
			draw_rect(rect.grow(-3.0), STEEL_DARK, true)
	# Status LED at the top-right of every module.
	var led := _led_col(origin, m, powered)
	var lp := Vector2(rect.end.x - 3.6, rect.position.y + 3.6)
	draw_circle(lp, 3.4, Color(0.0, 0.0, 0.0, 0.55))
	draw_circle(lp, 2.1, led)
	if enabled and powered:
		draw_circle(lp, 4.2, Color(led.r, led.g, led.b, 0.18))

func _draw_core(rect: Rect2, c: Vector2, enabled: bool, powered: bool, t: float, ratio: float) -> void:
	var pad := rect.grow(-3.0)
	draw_rect(pad, Color(0.16, 0.20, 0.25, 1.0), true)
	draw_rect(pad, Color(CORE_COL.r, CORE_COL.g, CORE_COL.b, 0.55), false, 1.4)
	# Octagonal central hub.
	var hub_r := minf(rect.size.x, rect.size.y) * 0.24
	var pts := PackedVector2Array()
	for i in 8:
		pts.append(c + Vector2.RIGHT.rotated(float(i) * TAU / 8.0 + PI / 8.0) * hub_r)
	draw_circle(c, hub_r * 0.94, Color(0.10, 0.15, 0.19, 1.0))
	draw_polyline(pts + PackedVector2Array([pts[0]]), CORE_COL if powered else STEEL, 1.6)
	# Glowing core dot.
	var pulse := 0.65 + 0.35 * sin(t * 3.0)
	if enabled and powered:
		draw_circle(c, hub_r * 0.62, Color(CORE_COL.r, CORE_COL.g, CORE_COL.b, 0.18 * pulse))
		draw_circle(c, hub_r * 0.34, CORE_COL.lightened(0.35))
	else:
		draw_circle(c, hub_r * 0.3, Color(0.25, 0.3, 0.35, 1.0))
	# Antenna mast + dish.
	var top := Vector2(c.x, rect.position.y + 6.0)
	draw_line(c, top, STEEL_LIGHT, 1.8)
	draw_line(top + Vector2(-5.0, 2.0), top + Vector2(5.0, 2.0), STEEL_LIGHT, 1.4)
	draw_line(top + Vector2(-3.5, 4.5), top + Vector2(3.5, 4.5), STEEL_LIGHT, 1.0)
	var blink := 0.45 + 0.55 * absf(sin(t * 4.0 + 0.6))
	draw_circle(top, 2.2, Color(1.0, 0.42, 0.34, 0.35 + 0.65 * blink) if enabled and powered else Color(0.4, 0.2, 0.2, 1.0))
	# Corner lights.
	for sx: float in [-1.0, 1.0]:
		for sy: float in [-1.0, 1.0]:
			var cp := Vector2(c.x + sx * (pad.size.x * 0.5 - 4.0), c.y + sy * (pad.size.y * 0.5 - 4.0))
			draw_circle(cp, 1.8, CORE_COL if enabled and powered else STEEL_DARK)
	# Inner deck lines.
	draw_rect(Rect2(pad.position + Vector2(5.0, pad.size.y * 0.5 - 4.0), Vector2(pad.size.x - 10.0, 8.0)), Color(CORE_COL.r, CORE_COL.g, CORE_COL.b, 0.10), true)

func _draw_solar(rect: Rect2, c: Vector2, enabled: bool, powered: bool, _t: float, _ratio: float) -> void:
	var panel := rect.grow(-2.0)
	var blue := Color(0.16, 0.34, 0.66, 1.0) if enabled and powered else Color(0.10, 0.14, 0.22, 1.0)
	draw_rect(panel, blue, true)
	draw_rect(panel, Color(0.55, 0.78, 1.0, 0.8) if enabled and powered else Color(0.3, 0.35, 0.42, 0.8), false, 1.0)
	# 3x3 cell grid.
	var cols := 3
	for i in range(1, cols):
		var gx := panel.position.x + panel.size.x * float(i) / float(cols)
		draw_line(Vector2(gx, panel.position.y + 1.0), Vector2(gx, panel.end.y - 1.0), Color(0.72, 0.88, 1.0, 0.55 if enabled and powered else 0.2), 1.0)
	for j in range(1, cols):
		var gy := panel.position.y + panel.size.y * float(j) / float(cols)
		draw_line(Vector2(panel.position.x + 1.0, gy), Vector2(panel.end.x - 1.0, gy), Color(0.72, 0.88, 1.0, 0.55 if enabled and powered else 0.2), 1.0)
	if enabled and powered:
		# Specular sheen stripes.
		draw_line(Vector2(panel.position.x + 2.4, panel.end.y - 2.4), Vector2(panel.position.x + panel.size.x * 0.45, panel.position.y + 2.4), Color(0.78, 0.94, 1.0, 0.34), 2.0)
		draw_line(Vector2(panel.position.x + 5.2, panel.end.y - 2.4), Vector2(panel.position.x + panel.size.x * 0.62, panel.position.y + 2.4), Color(0.78, 0.94, 1.0, 0.24), 1.4)
		draw_circle(c, 1.6, Color(0.6, 0.95, 1.0, 0.9))

func _draw_wind(rect: Rect2, c: Vector2, enabled: bool, powered: bool, t: float) -> void:
	var mast_base := Vector2(c.x, rect.end.y - 3.0)
	var hub := Vector2(c.x, c.y - 2.0)
	draw_line(mast_base, hub, STEEL_LIGHT, 2.4)
	draw_line(mast_base + Vector2(-3.0, 0.0), mast_base + Vector2(3.0, 0.0), STEEL, 1.6)
	var spin := t * 5.2 if enabled and powered else 0.0
	var col := Color(0.88, 0.93, 0.98, 1.0) if enabled and powered else Color(0.45, 0.5, 0.56, 1.0)
	for i in 3:
		var ang := spin + float(i) * TAU / 3.0
		var tip := hub + Vector2.RIGHT.rotated(ang) * 6.4
		draw_line(hub, tip, col, 2.2)
		draw_circle(tip, 1.2, col)
	draw_circle(hub, 2.0, Color(0.95, 0.98, 1.0, 1.0) if enabled and powered else STEEL)

func _draw_reactor(rect: Rect2, c: Vector2, m: Dictionary, enabled: bool, powered: bool, t: float) -> void:
	var body := rect.grow(-3.0)
	draw_rect(body, Color(0.16, 0.19, 0.22, 1.0), true)
	draw_rect(body, Color(0.45, 0.52, 0.46, 0.85), false, 1.2)
	# Coolant pipes.
	for i in 3:
		var px := body.position.x + 4.0 + float(i) * (body.size.x - 8.0) * 0.5
		draw_line(Vector2(px, body.position.y), Vector2(px, body.position.y + 4.0), Color(0.5, 0.58, 0.55, 0.8), 1.4)
		draw_line(Vector2(px, body.end.y - 4.0), Vector2(px, body.end.y), Color(0.5, 0.58, 0.55, 0.8), 1.4)
	var core_r := minf(body.size.x, body.size.y) * 0.28
	var burn := float(m.get("custom", {}).get("burn_left", 0.0)) if m.get("custom", {}) is Dictionary else 0.0
	var active := enabled and powered and (burn > 0.0 or Game.is_creative())
	if active:
		var pulse := 0.7 + 0.3 * sin(t * 5.0)
		draw_circle(c, core_r * 1.9, Color(0.35, 1.0, 0.62, 0.16 * pulse))
		draw_circle(c, core_r * 1.25, Color(0.42, 1.0, 0.68, 0.28))
		draw_circle(c, core_r * 0.72, Color(0.82, 1.0, 0.88, 0.95))
		draw_arc(c, core_r * 1.35, 0.0, TAU, 20, Color(0.45, 1.0, 0.7, 0.7), 1.4, true)
	else:
		draw_circle(c, core_r * 0.9, Color(0.16, 0.22, 0.20, 1.0))
		draw_arc(c, core_r * 0.9, 0.0, TAU, 16, STEEL_DARK, 1.2, true)
	# Hazard stripes.
	for sx: float in [-1.0, 1.0]:
		var bx := c.x + sx * (body.size.x * 0.5 - 5.0)
		draw_line(Vector2(bx - 2.0, body.position.y + 3.0), Vector2(bx + 2.0, body.position.y + 7.0), Color(1.0, 0.76, 0.25, 0.75), 1.6)

func _draw_battery(rect: Rect2, c: Vector2, enabled: bool, powered: bool) -> void:
	var body := rect.grow(-3.0)
	draw_rect(body, Color(0.15, 0.18, 0.22, 1.0), true)
	draw_rect(body, Color(0.42, 0.50, 0.58, 0.9), false, 1.0)
	# Terminal nub.
	draw_rect(Rect2(c.x - 3.0, body.position.y - 2.0, 6.0, 3.0), STEEL_LIGHT, true)
	var cap := base.battery_cap if base != null else 0.0
	var frac := clampf(base.battery / cap, 0.0, 1.0) if base != null and cap > 0.0 else 0.0
	for i in 3:
		var by := body.position.y + 3.0 + float(i) * (body.size.y - 8.0) / 3.0
		var bar := Rect2(body.position.x + 2.5, by, body.size.x - 5.0, 2.2)
		draw_rect(bar, Color(0.08, 0.10, 0.14, 1.0), true)
		if frac > float(i) / 3.0 and enabled:
			var fill := clampf(frac * 3.0 - float(i), 0.0, 1.0)
			draw_rect(Rect2(bar.position.x, bar.position.y, bar.size.x * fill, bar.size.y), Color(0.45, 0.95, 0.62, 1.0) if powered else Color(0.85, 0.68, 0.3, 1.0), true)
	draw_line(Vector2(c.x, body.position.y + 1.5), Vector2(c.x + 1.6, c.y), Color(1.0, 0.86, 0.3, 0.9), 1.2)

func _draw_vault(rect: Rect2, c: Vector2, enabled: bool, powered: bool) -> void:
	var box := rect.grow(-3.0)
	draw_rect(box, Color(0.36, 0.40, 0.45, 1.0), true)
	draw_rect(box, Color(0.62, 0.68, 0.74, 0.9), false, 1.4)
	# Ribbed door lines.
	for i in 3:
		var lx := box.position.x + box.size.x * (0.25 + 0.25 * float(i))
		draw_line(Vector2(lx, box.position.y + 3.0), Vector2(lx, box.end.y - 3.0), Color(0.22, 0.26, 0.31, 0.75), 1.2)
	# Corner bolts.
	for sx: float in [-1.0, 1.0]:
		for sy: float in [-1.0, 1.0]:
			draw_circle(Vector2(c.x + sx * (box.size.x * 0.5 - 3.0), c.y + sy * (box.size.y * 0.5 - 3.0)), 1.3, Color(0.72, 0.78, 0.84, 0.9))
	# Door seam + lock indicator.
	draw_line(Vector2(box.position.x + 2.0, c.y), Vector2(box.end.x - 2.0, c.y), Color(0.18, 0.22, 0.26, 0.85), 1.4)
	var filled := 0.0
	if base != null:
		var cap := 0
		var total := 0
		for o_v: Variant in base.modules:
			var mm: Dictionary = base.modules[o_v]
			var mv: Variant = mm.get("def", {})
			if mv is Dictionary and bool((mv as Dictionary).get("pool", false)):
				cap += BaseBuild.storage_of(str(mm.get("id", "")))
				total += BaseBuild.storage_used(mm.get("storage", {}))
		filled = clampf(float(total) / float(maxi(cap, 1)), 0.0, 1.0)
	draw_rect(Rect2(box.position.x + 4.0, box.end.y - 6.0, box.size.x - 8.0, 2.6), Color(0.08, 0.1, 0.14, 1.0), true)
	draw_rect(Rect2(box.position.x + 4.0, box.end.y - 6.0, (box.size.x - 8.0) * filled, 2.6), LED_GREEN if enabled and powered else LED_AMBER, true)

func _draw_refiner(rect: Rect2, c: Vector2, m: Dictionary, enabled: bool, powered: bool, t: float, phase: float) -> void:
	# Tank on the left, pipe on the right.
	var tank_r := minf(rect.size.x, rect.size.y) * 0.30
	var tank_c := Vector2(c.x - rect.size.x * 0.16, c.y + 1.0)
	draw_circle(tank_c, tank_r, Color(0.28, 0.44, 0.52, 1.0))
	draw_arc(tank_c, tank_r, 0.0, TAU, 22, Color(0.62, 0.84, 0.92, 0.9), 1.6, true)
	draw_circle(tank_c + Vector2(-tank_r * 0.3, -tank_r * 0.3), tank_r * 0.34, Color(0.72, 0.92, 1.0, 0.45))
	if enabled and powered:
		var bubble := fposmod(t * 0.9 + phase, 1.0)
		draw_circle(tank_c + Vector2(2.0, tank_r * 0.4 - bubble * tank_r * 0.8), 1.5, Color(0.8, 1.0, 1.0, 0.7))
		draw_circle(tank_c + Vector2(-3.0, tank_r * 0.2 - fposmod(t * 0.7 + phase, 1.0) * tank_r * 0.6), 1.1, Color(0.8, 1.0, 1.0, 0.55))
	var pipe_x := c.x + rect.size.x * 0.20
	draw_line(Vector2(tank_c.x + tank_r, tank_c.y), Vector2(pipe_x, tank_c.y), STEEL_LIGHT, 2.6)
	draw_line(Vector2(pipe_x, tank_c.y), Vector2(pipe_x, rect.position.y + 5.0), STEEL_LIGHT, 2.6)
	draw_line(Vector2(pipe_x - 2.2, rect.position.y + 5.0), Vector2(pipe_x + 2.2, rect.position.y + 5.0), STEEL, 2.0)
	# Progress bar at the bottom.
	var prog := clampf(float(m.get("tick", 0.0)) / REFINER_TIME, 0.0, 1.0)
	var bar := Rect2(rect.position.x + 3.0, rect.end.y - 4.0, rect.size.x - 6.0, 2.2)
	draw_rect(bar, Color(0.08, 0.1, 0.14, 1.0), true)
	if prog > 0.0:
		draw_rect(Rect2(bar.position, Vector2(bar.size.x * prog, bar.size.y)), Color(0.42, 0.9, 0.96, 0.9), true)

func _draw_fabricator(rect: Rect2, c: Vector2, m: Dictionary, enabled: bool, powered: bool, t: float, phase: float) -> void:
	var frame := rect.grow(-3.0)
	draw_rect(frame, Color(0.20, 0.23, 0.28, 1.0), true)
	draw_rect(frame, Color(0.55, 0.64, 0.72, 0.85), false, 1.2)
	# Gantry rails.
	var rail_y := c.y - rect.size.y * 0.14
	draw_line(Vector2(frame.position.x + 3.0, rail_y), Vector2(frame.end.x - 3.0, rail_y), STEEL_LIGHT, 1.8)
	# Printer head moving along the rail.
	var nx := c.x + sin(t * 2.2 + phase) * (frame.size.x * 0.26)
	var head := Rect2(nx - 3.0, rail_y, 6.0, 5.0)
	draw_rect(head, Color(0.95, 0.62, 0.28, 0.95) if enabled and powered else STEEL, true)
	if enabled and powered:
		var drip := 0.4 + 0.6 * absf(sin(t * 6.0 + phase))
		draw_circle(Vector2(nx, rail_y + 7.0 + drip * 2.0), 1.6, Color(1.0, 0.78, 0.42, 0.85))
	# Output tray.
	var tray := Rect2(frame.position.x + 5.0, frame.end.y - 8.0, frame.size.x - 10.0, 5.0)
	draw_rect(tray, Color(0.10, 0.13, 0.16, 1.0), true)
	draw_rect(tray, Color(0.4, 0.48, 0.54, 0.8), false, 1.0)
	var prog := clampf(float(m.get("tick", 0.0)) / FAB_TIME, 0.0, 1.0)
	if prog > 0.0:
		draw_rect(Rect2(tray.position.x + 1.0, tray.position.y + 1.0, (tray.size.x - 2.0) * prog, 2.6), Color(1.0, 0.74, 0.36, 0.9), true)

func _draw_miner(rect: Rect2, c: Vector2, m: Dictionary, enabled: bool, powered: bool, t: float, phase: float) -> void:
	var body := rect.grow(-3.0)
	draw_rect(body, Color(0.22, 0.25, 0.28, 1.0), true)
	draw_rect(body, Color(0.58, 0.62, 0.66, 0.85), false, 1.0)
	# Drill mast bobbing while active.
	var tick := float(m.get("tick", 0.0))
	var active := enabled and powered
	var bob := sin(t * (8.0 if active else 1.5) + phase) * (1.8 if active else 0.0)
	var drill_base := Vector2(c.x, c.y + bob)
	draw_line(Vector2(drill_base.x - 4.0, body.position.y + 3.0), Vector2(drill_base.x - 4.0, body.end.y - 3.0), STEEL_LIGHT, 1.4)
	draw_line(Vector2(drill_base.x + 4.0, body.position.y + 3.0), Vector2(drill_base.x + 4.0, body.end.y - 3.0), STEEL_LIGHT, 1.4)
	# Drill bit (diamond outline + flutes).
	var bit_top := drill_base + Vector2(0.0, -3.5)
	var bit_bot := drill_base + Vector2(0.0, 4.5)
	var bit_l := Vector2(bit_bot.x - 3.6, bit_bot.y - 2.5)
	var bit_r := Vector2(bit_bot.x + 3.6, bit_bot.y - 2.5)
	var bit_col := Color(0.86, 0.80, 0.62, 1.0) if active else STEEL
	draw_line(bit_top, bit_l, bit_col, 1.6)
	draw_line(bit_l, bit_bot, bit_col, 1.6)
	draw_line(bit_bot, bit_r, bit_col, 1.6)
	draw_line(bit_r, bit_top, bit_col, 1.6)
	draw_line(bit_top, bit_bot, bit_col, 2.2)
	draw_line(Vector2(drill_base.x - 2.2, bit_top.y + 2.0), Vector2(drill_base.x + 2.2, bit_top.y + 4.2), Color(0.35, 0.3, 0.22, 0.9), 1.0)
	# Progress ring / arc at the bottom.
	if active:
		var prog := clampf(tick / MINE_TIME, 0.0, 1.0)
		draw_arc(Vector2(c.x, body.end.y - 2.5), 4.2, -PI * 0.5, -PI * 0.5 + TAU * prog, 12, Color(1.0, 0.78, 0.36, 0.9), 1.6, true)

func _draw_pad(rect: Rect2, c: Vector2, enabled: bool, powered: bool, t: float) -> void:
	var pad := rect.grow(-2.0)
	draw_rect(pad, Color(0.15, 0.18, 0.22, 1.0), true)
	draw_rect(pad, Color(0.45, 0.52, 0.58, 0.85), false, 1.6)
	# Corner hazard stripes.
	var col_h := Color(0.98, 0.78, 0.28, 0.9)
	var stripe := 6.0
	var corners: Array[Vector2] = [
		pad.position, Vector2(pad.end.x, pad.position.y),
		Vector2(pad.position.x, pad.end.y), pad.end,
	]
	for cp: Vector2 in corners:
		var sx := 1.0 if cp.x < c.x else -1.0
		var sy := 1.0 if cp.y < c.y else -1.0
		draw_line(cp, cp + Vector2(sx * stripe, 0.0), col_h, 2.0)
		draw_line(cp, cp + Vector2(0.0, sy * stripe), col_h, 2.0)
	# Big H marking.
	var w := pad.size.x * 0.34
	var h := pad.size.y * 0.44
	var lw := maxf(3.0, pad.size.x * 0.075)
	var hc := Color(0.36, 0.9, 0.86, 0.95) if enabled else Color(0.35, 0.42, 0.46, 0.8)
	draw_rect(Rect2(c.x - w * 0.5, c.y - h * 0.5, lw, h), hc, true)
	draw_rect(Rect2(c.x + w * 0.5 - lw, c.y - h * 0.5, lw, h), hc, true)
	draw_rect(Rect2(c.x - w * 0.5, c.y - lw * 0.5, w, lw), hc, true)
	# Inner approach circle + blinking edge lights.
	draw_arc(c, h * 0.72, 0.0, TAU, 28, Color(0.36, 0.9, 0.86, 0.22), 1.2, true)
	var blink := 0.5 + 0.5 * sin(t * 2.6)
	var lcol := Color(0.45, 1.0, 0.85, 0.35 + 0.55 * blink) if powered else Color(0.4, 0.44, 0.48, 0.5)
	for i in 8:
		var ang := float(i) * TAU / 8.0 + PI / 8.0
		var lp := c + Vector2(cos(ang), sin(ang)) * (minf(pad.size.x, pad.size.y) * 0.40)
		draw_circle(lp, 1.8, lcol)

func _draw_turret(rect: Rect2, c: Vector2, m: Dictionary, enabled: bool, powered: bool, t: float) -> void:
	var active := enabled and powered
	# Mounting base ring.
	draw_circle(c, rect.size.x * 0.32, Color(0.20, 0.23, 0.27, 1.0))
	draw_arc(c, rect.size.x * 0.32, 0.0, TAU, 18, Color(0.62, 0.68, 0.74, 0.9), 1.4, true)
	var custom_v: Variant = m.get("custom", {})
	var custom: Dictionary = custom_v if custom_v is Dictionary else {}
	var aim := float(custom.get("aim", -PI * 0.5))
	var fire_t := float(custom.get("fire_t", 0.0))
	draw_set_transform(c, aim, Vector2.ONE)
	# Twin barrel gun body pointing +X.
	draw_rect(Rect2(-2.5, -3.6, 12.0 + (2.5 if fire_t > 0.0 else 0.0), 2.6), Color(0.66, 0.72, 0.78, 1.0) if active else STEEL, true)
	draw_rect(Rect2(-2.5, 1.0, 12.0 + (2.5 if fire_t > 0.0 else 0.0), 2.6), Color(0.66, 0.72, 0.78, 1.0) if active else STEEL, true)
	draw_circle(Vector2.ZERO, 3.4, Color(0.28, 0.52, 0.56, 1.0) if active else STEEL_DARK)
	draw_circle(Vector2.ZERO, 1.4, LED_RED if active else STEEL)
	if fire_t > 0.0 and active:
		draw_circle(Vector2(11.5, 0.0), 2.8, Color(1.0, 0.85, 0.45, 0.9))
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	if active:
		draw_arc(c, rect.size.x * 0.42, 0.0, TAU, 20, Color(1.0, 0.45, 0.32, 0.22 + 0.06 * sin(t * 4.0)), 1.0, true)

func _draw_shield_projector(rect: Rect2, c: Vector2, enabled: bool, powered: bool, t: float) -> void:
	var body := rect.grow(-4.0)
	draw_rect(body, Color(0.15, 0.20, 0.26, 1.0), true)
	draw_rect(body, Color(0.45, 0.68, 0.9, 0.85), false, 1.2)
	# Emitter coils / rings.
	var active := enabled and powered
	for i in 3:
		var rr := minf(rect.size.x, rect.size.y) * (0.12 + 0.10 * float(i))
		draw_arc(c, rr, 0.0, TAU, 22, Color(0.42, 0.78, 1.0, 0.85 if active else 0.35), 1.6, true)
	if active:
		var pulse := 0.5 + 0.5 * sin(t * 3.2)
		draw_circle(c, minf(rect.size.x, rect.size.y) * 0.16, Color(0.6, 0.9, 1.0, 0.55 + 0.35 * pulse))
	else:
		draw_circle(c, minf(rect.size.x, rect.size.y) * 0.13, Color(0.20, 0.26, 0.31, 1.0))
	# Emitter pylon tips.
	for sx: float in [-1.0, 1.0]:
		for sy: float in [-1.0, 1.0]:
			draw_circle(Vector2(c.x + sx * body.size.x * 0.5, c.y + sy * body.size.y * 0.5), 2.0, Color(0.5, 0.85, 1.0, 0.9) if active else STEEL)

func _draw_shield() -> void:
	if base == null or base.shield <= 0.0 or planet == null or not is_instance_valid(planet):
		return
	var proj_origin := Vector2i(-999999, -999999)
	var proj: Dictionary = {}
	for o_v: Variant in base.modules:
		var m: Dictionary = base.modules[o_v]
		if str(m.get("id", "")) != "shield_projector":
			continue
		if not bool(m.get("enabled", true)):
			continue
		var ov: Variant = m.get("origin", Vector2i.ZERO)
		if not (ov is Vector2i):
			continue
		if not _is_powered(ov as Vector2i, m):
			continue
		proj_origin = ov as Vector2i
		proj = m
		break
	if proj.is_empty():
		return
	var bounds := base.tile_bounds()
	var c := BaseBuild.rect_center(planet, bounds.position, bounds.size)
	var rad := maxf(float(maxi(bounds.size.x, bounds.size.y)) * TILE_PX * 0.62, 36.0)
	var frac := clampf(base.shield / BaseDefense.SHIELD_CAP, 0.0, 1.0)
	var pulse := 0.5 + 0.5 * sin(time * 2.4)
	draw_circle(c, rad, Color(0.32, 0.72, 1.0, 0.045 + 0.035 * pulse))
	draw_arc(c, rad, 0.0, TAU, 48, Color(0.42, 0.82, 1.0, 0.18 + 0.16 * frac), 2.2, true)
	draw_arc(c, rad - 3.0, float(proj_origin.x) * 0.3, float(proj_origin.x) * 0.3 + TAU * frac, 40, Color(0.62, 0.92, 1.0, 0.42), 1.4, true)

func _draw_tracers() -> void:
	if base == null or base.tracers.is_empty():
		return
	for tv: Variant in base.tracers:
		if not (tv is Dictionary):
			continue
		var tr: Dictionary = tv as Dictionary
		var from_v: Variant = tr.get("from", null)
		var to_v: Variant = tr.get("to", null)
		if not (from_v is Vector2) or not (to_v is Vector2):
			continue
		var age := float(tr.get("age", 0.0))
		var life := maxf(float(tr.get("life", 0.12)), 0.01)
		var a := clampf(1.0 - age / life, 0.0, 1.0)
		if a <= 0.01:
			continue
		var col_v: Variant = tr.get("color", Color(1.0, 0.8, 0.42))
		var col: Color = col_v if col_v is Color else Color(1.0, 0.8, 0.42)
		var from: Vector2 = from_v as Vector2
		var to: Vector2 = to_v as Vector2
		draw_line(from, to, Color(col.r, col.g, col.b, 0.25 * a), 4.0, true)
		draw_line(from, to, Color(col.r, col.g, col.b, 0.95 * a), 1.6, true)
		draw_circle(to, 2.6 * a + 0.6, Color(col.r, col.g, col.b, 0.85 * a))

func _draw_lamp(rect: Rect2, c: Vector2, enabled: bool, powered: bool, t: float, ratio: float) -> void:
	var active := enabled and powered
	var pulse := 0.90 + 0.10 * sin(t * 3.4)
	if active:
		var glow := 0.55 + 0.45 * ratio
		draw_circle(c, rect.size.x * 0.42 * glow * pulse, Color(LAMP_COL.r, LAMP_COL.g, LAMP_COL.b, 0.11))
		draw_circle(c, rect.size.x * 0.24 * glow * pulse, Color(1.0, 0.92, 0.68, 0.24))
		draw_circle(c, rect.size.x * 0.11, Color(1.0, 0.97, 0.84, 0.92))
		draw_line(Vector2(c.x, c.y + 4.0), Vector2(c.x, rect.end.y - 2.0), STEEL_LIGHT, 1.8)
	else:
		draw_circle(c, rect.size.x * 0.17, Color(0.22, 0.25, 0.28, 1.0))
		draw_arc(c, rect.size.x * 0.17, 0.0, TAU, 12, Color(0.4, 0.45, 0.5, 0.8), 1.2, true)
		draw_line(Vector2(c.x, c.y + 4.0), Vector2(c.x, rect.end.y - 2.0), STEEL, 1.8)

func _draw_wall(rect: Rect2, c: Vector2, m: Dictionary, enabled: bool) -> void:
	var box := rect.grow(-1.5)
	var hp_frac := clampf(float(m.get("hp", 300.0)) / BaseBuild.hp_of("wall"), 0.0, 1.0)
	var base_col := Color(0.42, 0.47, 0.54, 1.0) if enabled else Color(0.30, 0.33, 0.37, 1.0)
	draw_rect(box, base_col, true)
	draw_rect(box, Color(0.72, 0.78, 0.84, 0.85), false, 1.2)
	draw_line(Vector2(box.position.x, c.y), Vector2(box.end.x, c.y), Color(0.26, 0.3, 0.35, 0.8), 1.2)
	draw_line(Vector2(c.x, box.position.y), Vector2(c.x, box.end.y), Color(0.26, 0.3, 0.35, 0.55), 1.0)
	for sx: float in [-1.0, 1.0]:
		for sy: float in [-1.0, 1.0]:
			draw_circle(Vector2(c.x + sx * (box.size.x * 0.5 - 2.6), c.y + sy * (box.size.y * 0.5 - 2.6)), 1.2, Color(0.8, 0.85, 0.9, 0.9))
	if hp_frac < 0.6:
		draw_line(box.position + Vector2(3.0, 4.0), c + Vector2(-2.0, 2.0), Color(0.12, 0.12, 0.14, 0.85), 1.4)
		draw_line(c + Vector2(-2.0, 2.0), box.position + Vector2(box.size.x * 0.72, box.size.y * 0.45), Color(0.12, 0.12, 0.14, 0.85), 1.2)

func _draw_drone_pad(rect: Rect2, c: Vector2, enabled: bool, powered: bool, t: float) -> void:
	var r := minf(rect.size.x, rect.size.y) * 0.42
	var pts := PackedVector2Array()
	for i in 8:
		pts.append(c + Vector2.RIGHT.rotated(float(i) * TAU / 8.0 + PI / 8.0) * r)
	draw_circle(c, r * 0.92, Color(0.17, 0.22, 0.27, 1.0))
	var active := enabled and powered
	draw_polyline(pts + PackedVector2Array([pts[0]]), Color(0.52, 0.72, 0.9, 0.9) if active else Color(0.4, 0.44, 0.5, 0.85), 1.6)
	draw_arc(c, r * 0.60, 0.0, TAU, 24, Color(0.45, 0.75, 0.95, 0.55 if active else 0.25), 1.2, true)
	# Two drone charging sockets.
	for i in 2:
		var ang := PI * 0.5 + float(i) * PI
		var sp := c + Vector2(cos(ang), sin(ang)) * r * 0.42
		draw_circle(sp, 2.4, Color(0.56, 0.85, 1.0, 0.9) if active else Color(0.25, 0.28, 0.32, 1.0))
		if active:
			var pulse := 0.5 + 0.5 * sin(t * 3.0 + float(i) * 1.7)
			draw_arc(sp, 4.2, 0.0, TAU, 12, Color(0.56, 0.85, 1.0, 0.25 + 0.25 * pulse), 1.0, true)
