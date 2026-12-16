class_name ContactSheet
extends RefCounted
## Builds labelled contact sheets of the baked art for human inspection (not used at runtime).
## Uses a tiny built-in 3x5 pixel font so labels render headlessly without any font resources.

const BG := Color(0.06, 0.07, 0.1, 1.0)
const PANEL := Color(0.09, 0.105, 0.15, 1.0)
const LABEL := Color(0.78, 0.84, 0.92, 1.0)
const ACCENT := Color(0.45, 0.9, 0.95, 1.0)

const FONT := {
	"A": "010/101/111/101/101", "B": "110/101/110/101/110", "C": "011/100/100/100/011",
	"D": "110/101/101/101/110", "E": "111/100/110/100/111", "F": "111/100/110/100/100",
	"G": "011/100/101/101/011", "H": "101/101/111/101/101", "I": "111/010/010/010/111",
	"J": "001/001/001/101/010", "K": "101/101/110/101/101", "L": "100/100/100/100/111",
	"M": "101/111/111/101/101", "N": "101/111/101/101/101", "O": "010/101/101/101/010",
	"P": "110/101/110/100/100", "Q": "010/101/101/111/011", "R": "110/101/110/101/101",
	"S": "011/100/010/001/110", "T": "111/010/010/010/010", "U": "101/101/101/101/111",
	"V": "101/101/101/101/010", "W": "101/101/111/111/101", "X": "101/101/010/101/101",
	"Y": "101/101/010/010/010", "Z": "111/001/010/100/111",
	"0": "111/101/101/101/111", "1": "010/110/010/010/111", "2": "110/001/010/100/111",
	"3": "110/001/010/001/110", "4": "101/101/111/001/001", "5": "111/100/110/001/110",
	"6": "011/100/110/101/010", "7": "111/001/010/010/010", "8": "010/101/010/101/010",
	"9": "010/101/011/001/110",
	"_": "000/000/000/000/111", "-": "000/000/111/000/000", ".": "000/000/000/000/010",
	":": "000/010/000/010/000", "/": "001/001/010/100/100", " ": "000/000/000/000/000",
}

static func text_width(s: String, scale: int = 1) -> int:
	return s.length() * 4 * scale - scale

static func text(img: Image, x: int, y: int, s: String, col: Color = LABEL, scale: int = 1) -> void:
	var cx: int = x
	for i in s.length():
		var ch: String = s[i].to_upper()
		var rows: PackedStringArray = (FONT.get(ch, FONT[" "]) as String).split("/")
		for ry in rows.size():
			var row: String = rows[ry]
			for rx in 3:
				if row[rx] == "1":
					for sy in scale:
						for sx in scale:
							var px_: int = cx + rx * scale + sx
							var py_: int = y + ry * scale + sy
							if px_ >= 0 and py_ >= 0 and px_ < img.get_width() and py_ < img.get_height():
								img.set_pixel(px_, py_, col)
		cx += 4 * scale

static func _paste(dst: Image, src: Image, dx: int, dy: int, scale: int = 1) -> void:
	var use: Image = src
	if scale != 1:
		use = Image.create_from_data(src.get_width(), src.get_height(), false, Image.FORMAT_RGBA8, src.get_data())
		use.resize(src.get_width() * scale, src.get_height() * scale, Image.INTERPOLATE_NEAREST)
	dst.blend_rect(use, Rect2i(0, 0, use.get_width(), use.get_height()), Vector2i(dx, dy))

## Labelled sheet of parts from an atlas image. ids in display order; rot 0..3.
static func parts_sheet(atlas: Image, rects: Dictionary, ids: Array, rot: int, scale: int, title: String, sheet_w: int = 1900) -> Image:
	var rec_ids: Array[String] = []
	var rec_rects: Array[Rect2i] = []
	for id: String in ids:
		var key: String = "%s/%d" % [id, rot]
		if not rects.has(key):
			continue
		var r: Array = rects[key]
		rec_ids.append(id)
		rec_rects.append(Rect2i(int(r[0]), int(r[1]), int(r[2]), int(r[3])))
	# shelf layout
	var place: Array[Vector2i] = []
	var pos_y: int = 10
	var row_h: int = 0
	var cursor: int = 10
	for i in rec_ids.size():
		var rc_id: String = rec_ids[i]
		var rc_rect: Rect2i = rec_rects[i]
		var item_w: int = maxi(rc_rect.size.x * scale, text_width(rc_id)) + 12
		var item_h: int = rc_rect.size.y * scale + 17
		if cursor + item_w > sheet_w - 10 and cursor > 10:
			cursor = 10
			pos_y += row_h
			row_h = 0
		place.append(Vector2i(cursor, pos_y))
		cursor += item_w
		row_h = maxi(row_h, item_h)
	var total_h: int = pos_y + row_h + 26
	var img := Image.create_empty(sheet_w, total_h, false, Image.FORMAT_RGBA8)
	img.fill(BG)
	# title bar
	img.fill_rect(Rect2i(0, 0, sheet_w, 20), Color(0.1, 0.13, 0.2, 1.0))
	text(img, 10, 6, title, ACCENT, 2)
	for i in rec_ids.size():
		var rc2_id: String = rec_ids[i]
		var rc2_rect: Rect2i = rec_rects[i]
		var p: Vector2i = place[i]
		var sw: int = rc2_rect.size.x * scale
		# panel under sprite
		img.fill_rect(Rect2i(p.x, p.y, maxi(sw, text_width(rc2_id)) + 6, rc2_rect.size.y * scale + 15), PANEL)
		var reg := atlas.get_region(rc2_rect)
		_paste(img, reg, p.x + 3, p.y + 2, scale)
		text(img, p.x + 3, p.y + rc2_rect.size.y * scale + 4, rc2_id, LABEL)
	return img

## Labelled sheet of 16x16 icons scaled up.
static func icons_sheet(entries: Array, scale: int, cols: int, title: String, cell_w: int = 126, cell_h: int = 84) -> Image:
	var rows: int = int(ceil(float(entries.size()) / float(cols)))
	var img := Image.create_empty(cols * cell_w + 12, rows * cell_h + 34, false, Image.FORMAT_RGBA8)
	img.fill(BG)
	img.fill_rect(Rect2i(0, 0, img.get_width(), 22), Color(0.1, 0.13, 0.2, 1.0))
	text(img, 10, 7, title, ACCENT, 2)
	var area_h: int = 16 * scale + 4
	for i in entries.size():
		var e: Array = entries[i]
		var name: String = e[0]
		var tex: Image = e[1]
		var col: int = i % cols
		var row: int = i / cols
		var cx: int = 8 + col * cell_w
		var cy: int = 28 + row * cell_h
		img.fill_rect(Rect2i(cx, cy, cell_w - 4, cell_h - 4), PANEL)
		var iw: int = tex.get_width() * scale
		var ih: int = tex.get_height() * scale
		_paste(img, tex, cx + (cell_w - 4 - iw) / 2, cy + 4 + (area_h - ih) / 2, scale)
		var tw: int = text_width(name)
		text(img, cx + maxi(2, (cell_w - 4 - tw) / 2), cy + cell_h - 14, name, LABEL)
	return img

## Labelled grid of interior tiles (keyed rects, usually 8x8) scaled up. `atlas` may be the
## albedo, normal or emissive image. `cols` tiles per row.
static func interior_tiles_sheet(atlas: Image, rects: Dictionary, keys: Array, scale: int, title: String, cols: int = 8) -> Image:
	var max_label: int = 0
	for k: String in keys:
		max_label = maxi(max_label, text_width(k))
	var cell_w: int = maxi(8 * scale, max_label) + 14
	var cell_h: int = 8 * scale + 20
	var rows: int = int(ceil(float(keys.size()) / float(maxi(cols, 1))))
	var img_w: int = cols * cell_w + 8
	var img_h: int = rows * cell_h + 34
	var img := Image.create_empty(img_w, img_h, false, Image.FORMAT_RGBA8)
	img.fill(BG)
	img.fill_rect(Rect2i(0, 0, img_w, 24), Color(0.1, 0.13, 0.2, 1.0))
	text(img, 10, 7, title, ACCENT, 2)
	for i in keys.size():
		var k2: String = str(keys[i])
		if not rects.has(k2):
			continue
		var r: Array = rects[k2]
		var src := Rect2i(int(r[0]), int(r[1]), int(r[2]), int(r[3]))
		var col: int = i % cols
		var row: int = i / cols
		var cx: int = 8 + col * cell_w
		var cy: int = 30 + row * cell_h
		img.fill_rect(Rect2i(cx, cy, cell_w - 4, cell_h - 4), PANEL)
		var reg: Image = atlas.get_region(src)
		if reg.detect_alpha() != Image.ALPHA_NONE:
			_checker(img, cx + 3, cy + 2, src.size.x * scale, src.size.y * scale)
		_paste(img, reg, cx + 3, cy + 2, scale)
		text(img, cx + 3, cy + src.size.y * scale + 5, k2, LABEL)
	return img

## Labelled line-up of character kinds (3 frames each) scaled up. `rects` maps kind -> [3 rects].
static func character_sheet(atlas: Image, rects: Dictionary, kinds: Array, scale: int, title: String) -> Image:
	var label_w: int = 64
	var cell_w: int = 12 * scale + 10
	var row_h: int = 12 * scale + 14
	var block_w: int = label_w + 3 * cell_w + 8
	var block_h: int = int(ceil(float(kinds.size()) / 2.0)) * row_h
	var img_w: int = 2 * block_w + 16
	var img_h: int = block_h + 38
	var img := Image.create_empty(img_w, img_h, false, Image.FORMAT_RGBA8)
	img.fill(BG)
	img.fill_rect(Rect2i(0, 0, img_w, 24), Color(0.1, 0.13, 0.2, 1.0))
	text(img, 10, 7, title, ACCENT, 2)
	var per_col: int = int(ceil(float(kinds.size()) / 2.0))
	for i in kinds.size():
		var kind: String = str(kinds[i])
		var col: int = i / per_col
		var row: int = i % per_col
		var x0: int = 8 + col * block_w
		var y0: int = 30 + row * row_h
		img.fill_rect(Rect2i(x0, y0, block_w - 6, row_h - 4), PANEL)
		text(img, x0 + 5, y0 + 12 * scale / 2 - 2, kind, LABEL)
		var arr: Variant = rects.get(kind, [])
		if not (arr is Array):
			continue
		for f in (arr as Array).size():
			var ra: Array = arr[f]
			var src := Rect2i(int(ra[0]), int(ra[1]), int(ra[2]), int(ra[3]))
			var reg: Image = atlas.get_region(src)
			if reg.detect_alpha() != Image.ALPHA_NONE:
				_checker(img, x0 + label_w + f * cell_w, y0 + 2, 12 * scale, 12 * scale)
			_paste(img, reg, x0 + label_w + f * cell_w, y0 + 2, scale)
	return img

## Auto-flow sheet for arbitrary sized images. entries: Array of [label, Image, scale].
static func flow_sheet(entries: Array, sheet_w: int, title: String) -> Image:
	var place: Array[Vector2i] = []
	var cursor: int = 10
	var pos_y: int = 34
	var row_h: int = 0
	for e: Array in entries:
		var tex: Image = e[1]
		var sc: int = int(e[2])
		var w: int = tex.get_width() * sc
		var h: int = tex.get_height() * sc
		var item_w: int = maxi(w, text_width(str(e[0]))) + 18
		var item_h: int = h + 22
		if cursor + item_w > sheet_w - 10 and cursor > 10:
			cursor = 10
			pos_y += row_h
			row_h = 0
		place.append(Vector2i(cursor, pos_y))
		cursor += item_w
		row_h = maxi(row_h, item_h)
	var img := Image.create_empty(sheet_w, pos_y + row_h + 10, false, Image.FORMAT_RGBA8)
	img.fill(BG)
	img.fill_rect(Rect2i(0, 0, sheet_w, 24), Color(0.1, 0.13, 0.2, 1.0))
	text(img, 10, 7, title, ACCENT, 2)
	for i in entries.size():
		var e2: Array = entries[i]
		var tex2: Image = e2[1]
		var sc2: int = int(e2[2])
		var p: Vector2i = place[i]
		var w2: int = tex2.get_width() * sc2
		var h2: int = tex2.get_height() * sc2
		# checkerboard behind semi-transparent images
		img.fill_rect(Rect2i(p.x, p.y, maxi(w2, text_width(str(e2[0]))) + 4, h2 + 16), PANEL)
		if tex2.detect_alpha() != Image.ALPHA_NONE:
			_checker(img, p.x + 2, p.y + 2, w2, h2)
			_paste(img, tex2, p.x + 2, p.y + 2, sc2)
		else:
			_paste(img, tex2, p.x + 2, p.y + 2, sc2)
		text(img, p.x + 2, p.y + h2 + 4, str(e2[0]), LABEL)
	return img

static func _checker(img: Image, x0: int, y0: int, w: int, h: int) -> void:
	var c1 := Color(0.16, 0.18, 0.24, 1.0)
	var c2 := Color(0.1, 0.115, 0.16, 1.0)
	for y in range(y0, mini(y0 + h, img.get_height())):
		for x in range(x0, mini(x0 + w, img.get_width())):
			var on: bool = (((x - x0) / 8) + ((y - y0) / 8)) % 2 == 0
			img.set_pixel(x, y, c1 if on else c2)
