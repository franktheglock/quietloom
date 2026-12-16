extends RefCounted
## Art suite: baked atlas integrity, manifest/rects, normals, emissive, named textures, icons,
## the Art autoload contract and its fallbacks.

const TEX_NAMES: Array[String] = [
	"bg_stars_far", "bg_stars_near", "bg_nebula_a", "bg_nebula_b", "bg_nebula_c",
	"fx_glow", "fx_glow_hard", "fx_ring", "fx_smoke", "fx_spark", "fx_plume", "fx_shield",
	"fx_debris_0", "fx_debris_1", "fx_debris_2", "fx_debris_3", "fx_flare", "fx_star",
	"light_radial", "light_cone", "white", "reticle", "cursor_aim",
]
const CAT_ICONS: Array[String] = [
	"cat_structure", "cat_propulsion", "cat_power", "cat_defense", "cat_control", "cat_cargo",
	"cat_weapons", "cat_utility", "cat_crew", "cat_logic", "cat_station",
]
const UI_ICONS: Array[String] = [
	"hull", "shield", "power", "heat", "fuel", "cargo", "mass", "thrust", "turn", "cost",
	"lock", "warn", "check", "cross", "gear", "key", "scan", "target", "star", "planet",
	"moon", "station", "asteroid", "wreck", "anomaly", "ship", "drone", "crew", "bounty", "trade",
	"wrench", "book", "map", "skull", "heart", "o2", "hazard", "battery", "ammo", "clock",
	"plus", "minus", "up", "down", "left", "right", "save", "load", "undo", "redo",
	"mirror", "paint", "trash", "play", "pause",
]

func run(t: TestCtx) -> void:
	# ---------------------------------------------------------------- manifest + atlas images
	var mtext: String = FileAccess.get_file_as_string("res://assets/generated/parts_atlas.json")
	var parsed: Variant = JSON.parse_string(mtext)
	t.ok(parsed is Dictionary, "parts_atlas.json parses as a Dictionary")
	if not (parsed is Dictionary):
		return
	var manifest: Dictionary = parsed
	var meta: Dictionary = manifest.get("_meta", {})
	t.ok(meta.has("size"), "manifest has _meta.size")
	var msize: Array = meta.get("size", [0, 0])
	var atlas_size := Vector2i(int(msize[0]), int(msize[1]))
	t.ok(atlas_size.x > 0 and atlas_size.y > 0, "atlas size is positive")
	# blueprint-size sanity: atlas no larger than 4096x2048
	t.ok(atlas_size.x <= 4096 and atlas_size.y <= 2048, "atlas fits within 4096x2048 (got %dx%d)" % [atlas_size.x, atlas_size.y])
	t.eq(Art.atlas_size, atlas_size, "Art.atlas_size matches manifest")
	t.eq(int(meta.get("padding", -1)), 2, "manifest padding is 2 px")
	var pad: int = int(meta.get("padding", 2))

	var alb_tex: Texture2D = load("res://assets/generated/parts.png")
	var nrm_tex: Texture2D = load("res://assets/generated/parts_n.png")
	var emi_tex: Texture2D = load("res://assets/generated/parts_e.png")
	t.ok(alb_tex != null and nrm_tex != null and emi_tex != null, "part atlases load as textures")
	if alb_tex == null or nrm_tex == null or emi_tex == null:
		return
	var alb_img: Image = alb_tex.get_image()
	var nrm_img: Image = nrm_tex.get_image()
	var emi_img: Image = emi_tex.get_image()
	t.eq(Vector2i(alb_img.get_width(), alb_img.get_height()), atlas_size, "albedo atlas image size matches manifest")
	t.eq(Vector2i(nrm_img.get_width(), nrm_img.get_height()), atlas_size, "normal atlas image size matches manifest")
	t.eq(Vector2i(emi_img.get_width(), emi_img.get_height()), atlas_size, "emissive atlas image size matches manifest")
	t.eq(alb_img.get_format(), Image.FORMAT_RGBA8, "albedo atlas is RGBA8")
	t.eq(nrm_img.get_format(), Image.FORMAT_RGBA8, "normal atlas is RGBA8")
	t.eq(emi_img.get_format(), Image.FORMAT_RGBA8, "emissive atlas is RGBA8")

	# ---------------------------------------------------------------- every part, 4 rotations
	var padded: Array[Rect2] = []
	var ok_rects: int = 0
	var glow_meta: Dictionary = meta.get("emissive", {})
	var glow_parts: int = 0
	for id: String in DB.parts:
		var def: Dictionary = DB.part(id)
		var want_glow: bool = bool(def.get("art", {}).get("emissive", false))
		t.ok(manifest.has(id), "manifest has part %s" % id)
		if not manifest.has(id):
			continue
		var arr: Array = manifest[id]
		t.eq(arr.size(), 4, "part %s has 4 rotation rects" % id)
		if arr.size() != 4:
			continue
		var pt := Art.part_tex(id, 0)
		t.ok(pt != null and pt.diffuse_texture != null, "part_tex %s is a CanvasTexture with diffuse" % id)
		t.ok(pt.diffuse_texture == alb_tex, "part_tex %s uses the shared atlas diffuse texture" % id)
		t.ok(pt.normal_texture == nrm_tex, "part_tex %s uses the shared normal atlas" % id)
		var pe: Texture2D = Art.part_emissive(id, 0)
		if want_glow:
			glow_parts += 1
			t.ok(pe != null, "emissive-flagged part %s serves an emissive texture" % id)
			t.ok(bool(glow_meta.get(id, false)), "manifest marks %s as emissive" % id)
		else:
			t.ok(bool(glow_meta.get(id, false)) == (pe != null), "part %s emissive flag matches served texture" % id)
		if pe != null:
			t.ok(pe is CanvasTexture and (pe as CanvasTexture).diffuse_texture == emi_tex, "part_emissive %s is the shared emissive atlas" % id)
		for rot in 4:
			var psize: Vector2i = DB.part_size(id, rot)
			var expect := Vector2i(psize.x * 32, psize.y * 32)
			var ra: Array = arr[rot]
			t.eq(ra.size(), 4, "part %s rot %d rect has 4 numbers" % [id, rot])
			var rect := Rect2(float(ra[0]), float(ra[1]), float(ra[2]), float(ra[3]))
			t.eq(Art.part_rect(id, rot), rect, "Art.part_rect matches manifest for %s rot %d" % [id, rot])
			t.eq(Vector2i(int(rect.size.x), int(rect.size.y)), Vector2i(expect.x, expect.y), "part %s rot %d rect size matches footprint" % [id, rot])
			# inside the atlas with full padding around it
			var fits: bool = rect.position.x >= pad and rect.position.y >= pad \
				and rect.end.x <= float(atlas_size.x - pad) and rect.end.y <= float(atlas_size.y - pad)
			t.ok(fits, "part %s rot %d rect inside atlas with padding" % [id, rot])
			if fits:
				ok_rects += 1
			padded.append(rect.grow(float(pad)))
			# samples inside the rect: albedo has opaque pixels; emissive has glow iff flagged
			var any_opaque: bool = false
			var any_glow: bool = false
			var gx: int = int(rect.position.x)
			var gy: int = int(rect.position.y)
			var gw: int = int(rect.size.x)
			var gh: int = int(rect.size.y)
			for sy in range(0, gh, 4):
				for sx in range(0, gw, 4):
					if alb_img.get_pixel(gx + sx, gy + sy).a > 0.5:
						any_opaque = true
					if emi_img.get_pixel(gx + sx, gy + sy).a > 0.5:
						any_glow = true
			# also scan the full rect for glow (sparse glows can fall between samples)
			if want_glow and not any_glow:
				for sy in gh:
					for sx in gw:
						if emi_img.get_pixel(gx + sx, gy + sy).a > 0.5:
							any_glow = true
							break
					if any_glow:
						break
			if want_glow:
				t.ok(any_glow, "emissive atlas has glowing pixels for %s rot %d" % [id, rot])
			if rot == 0:
				t.ok(any_opaque, "albedo atlas has opaque pixels for %s" % id)
	t.eq(ok_rects, DB.parts.size() * 4, "all part rects are inside the atlas with padding")
	t.ok(glow_parts >= 18, "at least 18 parts carry emissive maps (got %d)" % glow_parts)

	# ---------------------------------------------------------------- no overlaps (including padding)
	var overlaps: int = 0
	for i in padded.size():
		var a: Rect2 = padded[i]
		for j in range(i + 1, padded.size()):
			if a.intersects(padded[j]):
				overlaps += 1
	t.eq(overlaps, 0, "no two sprite rects overlap, even with %d px padding" % pad)

	# ---------------------------------------------------------------- normal atlas: flat majority
	var total_px: int = atlas_size.x * atlas_size.y
	var flat_px: int = 0
	var tilted_px: int = 0
	var acc := 0
	var nbytes: PackedByteArray = nrm_img.get_data()
	var ebytes: PackedByteArray = emi_img.get_data()
	for i in range(0, nbytes.size(), 4):
		var nr: int = nbytes[i]
		var ng: int = nbytes[i + 1]
		var nb: int = nbytes[i + 2]
		if absi(nr - 128) <= 2 and absi(ng - 128) <= 2 and nb >= 250:
			flat_px += 1
		else:
			tilted_px += 1
		if ebytes[i + 3] > 0 and (ebytes[i] > 8 or ebytes[i + 1] > 8 or ebytes[i + 2] > 8):
			acc += 1
	var flat_ratio: float = float(flat_px) / float(maxi(total_px, 1))
	t.gt(flat_ratio, 0.5, "flat normals (0.5,0.5,1) are the majority of the normal atlas (%.1f%%)" % (flat_ratio * 100.0))
	t.gt(float(tilted_px) / float(total_px), 0.02, "normal atlas contains real bevel gradients")
	# every pixel in the normal atlas is opaque (padding + transparent parts stay valid)
	var nrm_alpha_ok: bool = true
	for i in range(3, nbytes.size(), 4):
		if nbytes[i] != 255:
			nrm_alpha_ok = false
			break
	t.ok(nrm_alpha_ok, "normal atlas is fully opaque")
	# emissive atlas: black except glowing features
	t.gt(float(acc), 0.0, "emissive atlas has glowing pixels")
	t.lt(float(acc) / float(total_px), 0.15, "emissive atlas is black except glowing features (%.2f%% lit)" % (float(acc) / float(total_px) * 100.0))

	# flat sample check: interior flat pixel of a known part is exactly (128,128,255)
	var hull_rect: Rect2 = Art.part_rect("hull", 0)
	var hx: int = int(hull_rect.position.x)
	var hy: int = int(hull_rect.position.y)
	var probe_col: Color = nrm_img.get_pixel(hx + 16, hy + 16)
	t.ok(absi(probe_col.r8 - 128) <= 2 and absi(probe_col.g8 - 128) <= 2 and probe_col.b8 == 255, "flat interior pixel of hull is a flat normal")
	# padding around a sprite is extruded from its own edge pixels, never from a neighbour
	t.eq(alb_img.get_pixel(hx - 1, hy + 16), alb_img.get_pixel(hx, hy + 16), "albedo padding 1 px left is extruded from the sprite edge")
	t.eq(alb_img.get_pixel(hx - 2, hy + 16), alb_img.get_pixel(hx, hy + 16), "albedo padding 2 px left is extruded from the sprite edge")
	t.eq(alb_img.get_pixel(hx + 16, hy - 2), alb_img.get_pixel(hx + 16, hy), "albedo padding 2 px above is extruded from the sprite edge")
	t.eq(nrm_img.get_pixel(hx - 1, hy + 16), nrm_img.get_pixel(hx, hy + 16), "normal padding is extruded from the sprite edge")
	var pad_n: Color = nrm_img.get_pixel(hx - 2, hy + 16)
	t.ok(absi(pad_n.r8 - 128) <= 2 and absi(pad_n.g8 - 128) <= 2 and pad_n.b8 == 255, "extruded padding around the frame is a flat normal")

	# ---------------------------------------------------------------- named textures
	for tex_name: String in TEX_NAMES:
		t.ok(Art.has(tex_name), "Art.has(%s)" % tex_name)
		var tx: Texture2D = Art.tex(tex_name)
		var fb: Texture2D = Art.tex("__missing__")
		t.ok(tx != null and tx != fb, "Art.tex(%s) returns a real texture" % tex_name)
		if tx != null:
			t.ok(tx.get_width() > 0 and tx.get_height() > 0, "%s has a valid size" % tex_name)
	var expect_sizes := {
		"bg_stars_far": Vector2i(512, 512), "bg_stars_near": Vector2i(512, 512),
		"bg_nebula_a": Vector2i(1024, 1024), "bg_nebula_b": Vector2i(1024, 1024), "bg_nebula_c": Vector2i(1024, 1024),
		"fx_glow": Vector2i(64, 64), "fx_glow_hard": Vector2i(32, 32), "fx_ring": Vector2i(128, 128),
		"fx_smoke": Vector2i(64, 64), "fx_spark": Vector2i(16, 16), "fx_plume": Vector2i(64, 32),
		"fx_shield": Vector2i(128, 128), "fx_debris_0": Vector2i(16, 16), "fx_debris_1": Vector2i(16, 16),
		"fx_debris_2": Vector2i(16, 16), "fx_debris_3": Vector2i(16, 16), "fx_flare": Vector2i(64, 16),
		"fx_star": Vector2i(256, 256), "light_radial": Vector2i(256, 256), "light_cone": Vector2i(256, 256),
		"white": Vector2i(4, 4), "reticle": Vector2i(32, 32), "cursor_aim": Vector2i(32, 32),
	}
	for sname: String in expect_sizes:
		var st: Texture2D = Art.tex(sname)
		var es: Vector2i = expect_sizes[sname]
		t.eq(Vector2i(st.get_width(), st.get_height()), es, "%s has the expected size %dx%d" % [sname, es.x, es.y])
	t.ok(Art.fx("glow") == Art.tex("fx_glow"), "Art.fx('glow') == tex('fx_glow')")
	t.ok(Art.fx("plume") == Art.tex("fx_plume"), "Art.fx('plume') == tex('fx_plume')")
	t.ok(Art.fx("debris_2") == Art.tex("fx_debris_2"), "Art.fx('debris_2') == tex('fx_debris_2')")
	t.ok(Art.tex("fx_shield").get_image().detect_alpha() != Image.ALPHA_NONE, "fx_shield has an alpha channel with transparency")
	t.ok(Art.tex("white").get_image().get_pixel(0, 0) == Color(1, 1, 1, 1), "white.png is opaque white")

	# ---------------------------------------------------------------- icons
	var icon_manifest: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/generated/icons/icons.json"))
	var listed: Array = icon_manifest.get("names", [])
	var fb_icon: Texture2D = Art.tex("__missing__")
	var want_icons: Array[String] = []
	for rid: String in DB.resources:
		want_icons.append(rid)
	for cname: String in CAT_ICONS:
		want_icons.append(cname)
	for uname: String in UI_ICONS:
		want_icons.append(uname)
	t.eq(UI_ICONS.size(), 55, "UI glyph list has 55 names")
	t.eq(want_icons.size(), DB.resources.size() + 11 + 55, "expected icon count")
	t.eq(listed.size(), want_icons.size(), "icons.json lists every baked icon")
	t.gt(DB.resources.size(), 30, "resources table is loaded")
	for iname: String in want_icons:
		t.ok(listed.has(iname), "icons.json lists %s" % iname)
		t.ok(Art.has("icon:" + iname), "Art.has('icon:%s')" % iname)
		var it: Texture2D = Art.icon(iname)
		t.ok(it != null and it != fb_icon, "Art.icon(%s) returns a real texture" % iname)
		if it != null:
			t.eq(Vector2i(it.get_width(), it.get_height()), Vector2i(16, 16), "icon %s is 16x16" % iname)
	# every part category has a category icon
	var cats_seen: Dictionary = {}
	for pid: String in DB.parts:
		cats_seen[str(DB.part(pid).get("cat", ""))] = true
	for cat: String in cats_seen:
		t.ok(Art.has("icon:cat_" + cat), "category icon exists for part category '%s'" % cat)

	# ---------------------------------------------------------------- paint palette
	t.eq(Art.paint_count(), 8, "paint palette has 8 colours")
	var seen_cols: Array[Color] = []
	for i in 8:
		var pc: Color = Art.paint_color(i)
		t.ok(pc.a >= 0.999, "paint colour %d is opaque" % i)
		t.ok(not seen_cols.has(pc), "paint colour %d is distinct" % i)
		seen_cols.append(pc)
		t.ok(Art.paint_accent(i).a >= 0.999, "paint accent %d is opaque" % i)
	t.eq(Art.paint_color(8), Art.paint_color(0), "paint_color wraps around the palette")
	t.eq(Art.paint_color(-1), Art.paint_color(7), "paint_color wraps for negative indices")
	# player 0 is light white-teal, swarm 5 is dark
	var p0: Color = Art.paint_color(0)
	var p5: Color = Art.paint_color(5)
	t.ok(p0.r > 0.8 and p0.g > 0.85 and p0.b > 0.8, "palette 0 is light white-teal")
	t.ok(p5.r < 0.35 and p5.g < 0.35 and p5.b < 0.35, "palette 5 is near-black")

	# ---------------------------------------------------------------- missing textures never crash
	var miss: Texture2D = Art.tex("definitely_not_a_texture")
	t.ok(miss != null, "missing texture returns the non-null checker fallback")
	t.eq(Vector2i(miss.get_width(), miss.get_height()), Vector2i(8, 8), "checker fallback is 8x8")
	t.ok(not Art.has("definitely_not_a_texture"), "has() is false for a missing texture")
	var no_icon: Texture2D = Art.icon("no_such_icon")
	t.ok(no_icon == miss, "missing icon returns the checker fallback")
	var fb_pt: CanvasTexture = Art.part_tex("no_such_part", 0)
	t.ok(fb_pt != null and fb_pt.diffuse_texture != null, "unknown part returns the fallback plate CanvasTexture")
	t.ok(fb_pt.diffuse_texture != alb_tex, "fallback plate is not the atlas")
	t.eq(Vector2i(fb_pt.diffuse_texture.get_width(), fb_pt.diffuse_texture.get_height()), Vector2i(32, 32), "fallback plate is 32x32")
	t.eq(Art.part_rect("no_such_part", 2), Rect2(0, 0, 32, 32), "unknown part_rect is a 32x32 rect")
	t.ok(Art.part_emissive("no_such_part", 0) == null, "unknown part_emissive returns null")
	t.eq(Art.part_rect("hull", 4), Art.part_rect("hull", 0), "rot wraps (4 -> 0)")
	t.eq(Art.part_rect("hull", -1), Art.part_rect("hull", 3), "negative rot wraps (-1 -> 3)")
	t.ok(Art.part_emissive("hull", 0) == null, "non-glowing part_emissive is null")
	t.ok(Art.part_emissive("thruster_m", 2) != null, "glowing part_emissive is non-null for every rotation")

	# ---------------------------------------------------------------- register / runtime cache
	var probe: ImageTexture = ImageTexture.create_from_image(Image.create_empty(2, 2, false, Image.FORMAT_RGBA8))
	Art.register("test:probe", probe)
	t.ok(Art.has("test:probe"), "register() adds a runtime texture")
	t.ok(Art.tex("test:probe") == probe, "tex() returns the registered texture")

	# ---------------------------------------------------------------- app icon
	var app_tex: Texture2D = load("res://assets/icon.png")
	t.ok(app_tex != null, "assets/icon.png loads")
	if app_tex != null:
		t.eq(Vector2i(app_tex.get_width(), app_tex.get_height()), Vector2i(128, 128), "app icon is 128x128")
		var app_img: Image = app_tex.get_image()
		t.ok(app_img.get_pixel(64, 64).a > 0.9 and app_img.detect_alpha() == Image.ALPHA_NONE, "app icon is fully opaque")

	# ---------------------------------------------------------------- load performance
	t.lt(Art.load_ms, 300.0, "Art startup loading is well under 300 ms (%.1f ms)" % Art.load_ms)
	# reload from disk must work and stay fast
	Art.reload()
	t.lt(Art.load_ms, 300.0, "Art.reload() is under 300 ms (%.1f ms)" % Art.load_ms)
	t.ok(Art.has("fx_glow") and Art.has("icon:ferrite_ore") and Art.part_emissive("reactor_l", 0) != null, "reload() restores textures, icons and parts")
	t.eq(Art.tex("fx_glow").get_width(), 64, "reload() restores texture sizes")
	# register survives nothing across reload; add a harmless probe again for any later suites
	Art.register("test:probe2", probe)
