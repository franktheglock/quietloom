extends RefCounted
## Headless tests for the radiance-cascade GI module (src/gfx/gi.gd).
## Rendering/shader output cannot be verified headless (the dummy renderer never executes the
## shaders); these checks cover the API contract, submission bookkeeping, state transitions,
## quality switching, resize rebuilds, settings opt-out and teardown.

func run(t: TestCtx) -> void:
	_test_api_without_tree(t)
	await _test_in_tree(t)


func _test_api_without_tree(t: TestCtx) -> void:
	var gi := GI.new()
	t.ok(gi.enabled, "new GI is enabled by default")
	t.eq(gi.quality, 2, "new GI defaults to quality 2")
	t.ok(not gi.is_active(), "detached GI is not active")
	t.eq(gi.get_pass_count(), 0, "detached GI has no passes")
	t.eq(gi.get_irradiance_size(), Vector2i.ZERO, "detached GI has no irradiance buffer")

	# submission bookkeeping
	gi.clear_frame()
	t.eq(gi.get_occluder_count(), 0, "clear_frame empties occluders")
	var xf := Transform2D(0.4, Vector2(30.0, 40.0))
	gi.add_occluder_rect(xf, Rect2(-10.0, -10.0, 20.0, 20.0))
	gi.add_occluder_rect(xf, Rect2(0.0, 0.0, 0.0, 10.0))
	gi.add_occluder_rect(xf, Rect2(0.0, 0.0, -4.0, 10.0))
	t.eq(gi.get_occluder_count(), 1, "rect occluder appended; empty/negative rects ignored")
	var img := Image.create(8, 8, false, Image.FORMAT_RGBA8)
	img.fill(Color.WHITE)
	var tex := ImageTexture.create_from_image(img)
	gi.add_occluder_tex(xf, Rect2(-8.0, -8.0, 16.0, 16.0), tex)
	gi.add_occluder_tex(xf, Rect2(-8.0, -8.0, 16.0, 16.0), null)
	t.eq(gi.get_occluder_count(), 2, "tex occluder appended; null texture ignored")
	gi.add_emitter(Vector2(5.0, 6.0), 50.0, Color(1.0, 0.5, 0.2))
	gi.add_emitter(Vector2(5.0, 6.0), 0.0, Color(1.0, 0.5, 0.2))
	gi.add_emitter(Vector2(5.0, 6.0), -12.0, Color(1.0, 0.5, 0.2))
	t.eq(gi.get_emitter_count(), 1, "only positive-radius emitters are stored")
	gi.clear_frame()
	t.eq(gi.get_occluder_count(), 0, "clear_frame empties occluder rects/textures")
	t.eq(gi.get_emitter_count(), 0, "clear_frame empties emitters")

	# property clamping and off state without a tree
	gi.quality = 99
	t.eq(gi.quality, 4, "quality clamps to QUALITY_MAX (4 = software path-traced)")
	gi.quality = -5
	t.eq(gi.quality, 0, "quality clamps to 0")
	gi.enabled = false
	gi.add_occluder_rect(xf, Rect2(0.0, 0.0, 10.0, 10.0))
	gi.add_emitter(Vector2.ZERO, 20.0, Color.WHITE)
	t.eq(gi.get_occluder_count() + gi.get_emitter_count(), 0, "disabled GI ignores submissions")
	gi.enabled = true
	gi.quality = 2
	gi.add_occluder_rect(xf, Rect2(0.0, 0.0, 10.0, 10.0))
	t.eq(gi.get_occluder_count(), 1, "re-enabled GI accepts submissions again")
	gi.sync_settings()
	t.eq(gi.quality, 2, "follow_settings=false does not overwrite quality")
	gi.free()


func _test_in_tree(t: TestCtx) -> void:
	# The runner calls run() from its own _ready(); let the tree finish setting up first.
	await t.step(1)
	var host := Node.new()
	host.name = "GITestHost"
	t.tree.root.add_child(host)
	var wv := SubViewport.new()
	wv.name = "WorldViewport"
	wv.size = Vector2i(320, 180)
	wv.use_hdr_2d = true
	wv.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	host.add_child(wv)
	var world := Node2D.new()
	wv.add_child(world)
	var cam := Camera2D.new()
	cam.position = Vector2(100.0, 50.0)
	cam.process_callback = Camera2D.CAMERA2D_PROCESS_PHYSICS
	world.add_child(cam)
	cam.make_current()

	var img := Image.create(8, 8, false, Image.FORMAT_RGBA8)
	img.fill(Color.WHITE)
	var tex := ImageTexture.create_from_image(img)

	var gi := GI.new()
	gi.name = "GI"
	gi.follow_settings = false
	wv.add_child(gi)
	t.ok(not gi.is_active(), "GI is not active before setup()")
	gi.setup(wv, cam)
	t.ok(gi.is_active(), "GI is active after setup()")
	t.ok(gi.is_built(), "GI built its pass chain on setup()")
	t.eq(gi.get_built_quality(), 2, "built at requested quality 2")
	t.eq(gi.get_level_count(), 6, "quality 2 uses 6 cascade levels")
	t.eq(gi.get_irradiance_size(), Vector2i(80, 45), "quality 2 probe grid = ceil(size / 4)")
	t.eq(gi.get_pass_count(), 17, "quality 2 pass chain: 2 maps + init + 7 JFA + 6 cascades + irradiance")
	var overlay: ColorRect = gi.get_overlay()
	t.ok(overlay != null, "overlay ColorRect exists")
	t.ok(overlay != null and overlay.visible, "overlay is visible while active")
	t.ok(overlay != null and overlay.get_parent() is CanvasLayer, "overlay lives in a root canvas layer")
	_check_modes(t, gi, SubViewport.UPDATE_ALWAYS, "active GI leaves every pass on UPDATE_ALWAYS")

	# submissions while active
	gi.clear_frame()
	var xf := Transform2D(0.2, Vector2(10.0, 20.0))
	gi.add_occluder_rect(xf, Rect2(-5.0, -5.0, 10.0, 10.0))
	gi.add_occluder_rect(xf, Rect2(0.0, 0.0, 12.0, 12.0))
	gi.add_occluder_tex(xf, Rect2(-8.0, -8.0, 16.0, 16.0), tex)
	gi.add_occluder_tex(xf, Rect2(-8.0, -8.0, 16.0, 16.0), null)
	gi.add_emitter(Vector2(40.0, 30.0), 60.0, Color(0.2, 1.5, 0.4))
	gi.add_emitter(Vector2(40.0, 30.0), -1.0, Color.WHITE)
	t.eq(gi.get_occluder_count(), 3, "active GI stores rect and texture occluders, ignores null/empty")
	t.eq(gi.get_emitter_count(), 1, "active GI stores valid emitters only")
	gi.clear_frame()
	t.eq(gi.get_occluder_count(), 0, "clear_frame clears occluders while active")
	t.eq(gi.get_emitter_count(), 0, "clear_frame clears emitters while active")

	# step a few frames so _process / frame_pre_draw run
	await t.step(4)
	t.ok(gi.is_active(), "GI stays active across frames")

	# --- disabled = fully off, zero work ---
	gi.enabled = false
	t.ok(not gi.is_active(), "enabled=false deactivates GI")
	t.ok(overlay != null and not overlay.visible, "overlay hidden when disabled")
	_check_modes(t, gi, SubViewport.UPDATE_DISABLED, "disabled GI disables every pass viewport")
	gi.clear_frame()
	gi.add_occluder_rect(xf, Rect2(0.0, 0.0, 10.0, 10.0))
	gi.add_occluder_tex(xf, Rect2(0.0, 0.0, 10.0, 10.0), tex)
	gi.add_emitter(Vector2.ZERO, 30.0, Color.WHITE)
	t.eq(gi.get_occluder_count() + gi.get_emitter_count(), 0, "disabled GI ignores all submissions")
	await t.step(2)
	_check_modes(t, gi, SubViewport.UPDATE_DISABLED, "no pass re-enabled itself while disabled")

	gi.enabled = true
	t.ok(gi.is_active(), "re-enabling restores activity")
	t.ok(overlay != null and overlay.visible, "overlay visible again after re-enable")
	_check_modes(t, gi, SubViewport.UPDATE_ALWAYS, "passes re-enabled with GI")

	# --- quality switching ---
	gi.quality = 1
	t.ok(gi.is_active(), "switching to quality 1 stays active")
	t.eq(gi.get_built_quality(), 1, "rebuilt for quality 1")
	t.eq(gi.get_level_count(), 4, "quality 1 uses 4 cascade levels")
	t.eq(gi.get_irradiance_size(), Vector2i(40, 23), "quality 1 probe grid = ceil(size / 8)")
	t.eq(gi.get_pass_count(), 14, "quality 1 pass chain: 2 maps + init + 6 JFA + 4 cascades + irradiance")
	t.ok(gi.get_overlay() != null and gi.get_overlay().visible, "overlay rebuilt and visible for quality 1")
	_check_modes(t, gi, SubViewport.UPDATE_ALWAYS, "quality 1 passes are updating")
	await t.step(2)

	gi.quality = 0
	t.ok(not gi.is_active(), "quality 0 turns GI off even when enabled")
	t.ok(gi.get_overlay() != null and not gi.get_overlay().visible, "quality 0 hides the overlay")
	_check_modes(t, gi, SubViewport.UPDATE_DISABLED, "quality 0 disables every pass")
	gi.clear_frame()
	gi.add_occluder_rect(xf, Rect2(0.0, 0.0, 10.0, 10.0))
	t.eq(gi.get_occluder_count(), 0, "quality 0 ignores submissions")

	gi.quality = 2
	t.ok(gi.is_active(), "back to quality 2 is active")
	t.eq(gi.get_built_quality(), 2, "back to quality 2 rebuilds at quality 2")
	t.eq(gi.get_level_count(), 6, "quality 2 levels restored")
	t.eq(gi.get_irradiance_size(), Vector2i(80, 45), "quality 2 probe grid restored")
	gi.clear_frame()
	gi.add_occluder_rect(xf, Rect2(0.0, 0.0, 10.0, 10.0))
	t.eq(gi.get_occluder_count(), 1, "quality 2 accepts submissions after rebuild")
	await t.step(2)

	# --- setup is idempotent ---
	var passes_before: int = gi.get_pass_count()
	gi.setup(wv, cam)
	await t.step(1)
	t.ok(gi.is_active(), "second setup() keeps GI active")
	t.eq(gi.get_pass_count(), passes_before, "second setup() with same viewport/camera does not rebuild")

	# --- viewport resize rebuilds the chain ---
	wv.size = Vector2i(400, 220)
	await t.step(3)
	t.eq(gi._built_size, Vector2i(400, 220), "GI rebuilt for the new viewport size")
	t.ok(gi.is_active(), "GI still active after resize")
	t.eq(gi.get_irradiance_size(), Vector2i(100, 55), "probe grid matches resized viewport")
	t.eq(gi.get_level_count(), 6, "cascade count preserved after resize")
	await t.step(2)
	_check_modes(t, gi, SubViewport.UPDATE_ALWAYS, "passes update after resize")

	# --- teardown: removing GI removes its helper nodes from the host ---
	wv.remove_child(gi)
	await t.step(3)
	t.eq(host.get_child_count(), 1, "removing GI frees its pass root and overlay, leaving only the world viewport")
	t.ok(not gi.is_active(), "removed GI is inactive")
	wv.add_child(gi)
	gi.setup(wv, cam)
	t.ok(gi.is_active(), "GI works again after being re-added and set up")
	await t.step(2)
	t.eq(gi.get_irradiance_size(), Vector2i(100, 55), "re-added GI uses the current viewport size")

	# --- teardown with the host: no errors when everything is freed together ---
	gi.enabled = false
	host.queue_free()
	await t.step(3)
	t.ok(not is_instance_valid(gi), "GI is freed together with its host")


func _check_modes(t: TestCtx, gi: GI, want: int, msg: String) -> void:
	var vps: Array = [gi._occ_vp, gi._em_vp, gi._irr_vp]
	vps.append_array(gi._jfa_vps)
	vps.append_array(gi._level_vps)
	var all_ok: bool = vps.size() > 4
	for vp: Variant in vps:
		if vp == null or not is_instance_valid(vp as Object):
			all_ok = false
			continue
		if (vp as SubViewport).render_target_update_mode != want:
			all_ok = false
	t.ok(all_ok, msg)
