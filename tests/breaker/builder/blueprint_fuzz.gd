extends RefCounted
## Breaker (builder): blueprint string mutation fuzz and Blueprints.import_string (attack 4, part 2).

const U := preload("res://tests/breaker/builder/util.gd")
const MAX_MS := 50.0

var _worst_ms := 0.0
var _worst_tag := ""
var _calls := 0
var _non_null := 0

func _checksum16(s: String) -> int:
	# Mirrors ShipDesign._checksum16 (native SHA-256 prefix, 4 hex digits).
	return s.sha256_text().substr(0, 4).hex_to_int()

func _with_checksum(b64_payload: String) -> String:
	return "QL1:%s-%04x" % [b64_payload, _checksum16(b64_payload)]

func _b64_of(data: PackedByteArray) -> String:
	return Marshalls.raw_to_base64(data)

func _deflate(text: String) -> PackedByteArray:
	return text.to_utf8_buffer().compress(FileAccess.COMPRESSION_DEFLATE)

func _alt_char(c: int, step: int) -> String:
	# Base64/hex alphabet rotation, falling back to '!'.
	if c >= 65 and c <= 90:
		return char(65 + ((c - 65 + 1 + step) % 26))
	if c >= 97 and c <= 122:
		return char(97 + ((c - 97 + 1 + step) % 26))
	if c >= 48 and c <= 57:
		return char(48 + ((c - 48 + 1 + step) % 10))
	return "!"

## Calls from_blueprint(s), checks the 50 ms budget and that the result is null or a sane design.
func _probe(t: TestCtx, s: String, tag: String, expect_null: bool = false) -> ShipDesign:
	_calls += 1
	var t0 := Time.get_ticks_usec()
	var d := ShipDesign.from_blueprint(s)
	var ms := float(Time.get_ticks_usec() - t0) / 1000.0
	if ms > _worst_ms:
		_worst_ms = ms
		_worst_tag = tag
	if s.length() <= 2000000:
		t.ok(ms < MAX_MS, "%s: from_blueprint took %.1f ms (limit %.0f ms, len %d)" % [tag, ms, MAX_MS, s.length()])
	if d != null:
		_non_null += 1
		var prob := U.geometry_problem(d)
		if prob != "":
			t.ok(false, "%s: decoded a corrupt design: %s" % [tag, prob])
		var bad := Save.check(d.to_dict())
		if bad != "":
			t.ok(false, "%s: decoded design not JSON-safe: %s" % [tag, bad])
	if expect_null:
		t.ok(d == null, "%s: expected null, got design (%d parts)" % [tag, d.part_count() if d != null else 0])
	return d

func _sample_blueprints() -> Array:
	var out: Array = []
	var rng := RandomNumberGenerator.new()
	rng.seed = 0xF022
	var ex := ExampleDesigns.starter_ship()
	out.append(["starter_ship", ex.to_blueprint()])
	out.append(["starter_drone", ExampleDesigns.starter_drone().to_blueprint()])
	out.append(["gunship", ExampleDesigns.gunship().to_blueprint()])
	var r1 := U.random_connected_design(rng, 25, "ship", true)
	r1.name = "Ünïcødé ✦ \"quoted\"\n\ttabbed"
	out.append(["random_decorated", r1.to_blueprint()])
	# A 150-part hull line with cockpit and a few decorated weapons.
	var big := ShipDesign.new()
	big.name = "Long Probe"
	big.add_part("cockpit", Vector2i(0, 0), 0)
	for x in range(1, 150):
		big.add_part("wpn_pulse" if x % 10 == 0 else "hull", Vector2i(x, 0), 0)
		if x % 10 == 0:
			U.decorate_part(rng, big, big.part_at(Vector2i(x, 0)))
	out.append(["150_parts", big.to_blueprint()])
	return out

func run(t: TestCtx) -> void:
	var samples := _sample_blueprints()
	_test_single_char_flips(t, samples)
	_test_truncations(t, samples)
	_test_prefix_and_wrapping(t, samples)
	_test_huge_strings(t)
	_test_checksum_valid_corruption(t, samples)
	_test_valid_json_payloads(t)
	_test_bombs(t)
	_test_over_limit_export(t)
	_test_import_string(t)
	print("   [blueprint_fuzz] %d from_blueprint calls, %d decoded designs, worst %.2f ms (%s)" % [_calls, _non_null, _worst_ms, _worst_tag])

func _test_single_char_flips(t: TestCtx, samples: Array) -> void:
	var flips := 0
	for s_v: Variant in samples:
		var s: Array = s_v
		var name := str(s[0])
		var bp := str(s[1])
		var orig_back := ShipDesign.from_blueprint(bp)
		t.ok(orig_back != null, "%s: baseline blueprint decodes" % name)
		for i in bp.length():
			var alt := _alt_char(bp.unicode_at(i), i % 3)
			if bp[i] == alt:
				continue
			var mutated := bp.substr(0, i) + alt + bp.substr(i + 1)
			_probe(t, mutated, "%s: flip@%d" % [name, i])
			flips += 1
	print("   [blueprint_fuzz] single-char flips: %d" % flips)

func _test_truncations(t: TestCtx, samples: Array) -> void:
	var n := 0
	for s_v: Variant in samples:
		var s: Array = s_v
		var name := str(s[0])
		var bp := str(s[1])
		for i in bp.length():
			var d := _probe(t, bp.substr(0, i), "%s: truncate@%d" % [name, i])
			if d != null:
				t.ok(false, "%s: truncated blueprint at %d decoded instead of null" % [name, i])
			n += 1
	print("   [blueprint_fuzz] truncations: %d" % n)

func _test_prefix_and_wrapping(t: TestCtx, samples: Array) -> void:
	var bp := str((samples[0] as Array)[1])
	var body := bp.substr(4)
	# Prefix swaps.
	for bad: String in ["QL0:" + body, "QL2:" + body, "ql1:" + body, " QL1:" + body, "QL1" + body, "" + body, "QL1:!" + body, "QL1:\u0000" + body, "🚀" + bp, "X" + bp, "QL1:" + bp]:
		_probe(t, bad, "prefix swap len=%d" % bad.length(), true)
	# Append / prepend garbage.
	for garbage: String in ["x", " ", "\n", "\u0000", "-", "--", "-0000", "QL1:AAAA-0000", bp, "é🚀", "\t\r\n", "0".repeat(1000)]:
		_probe(t, bp + garbage, "append garbage len=%d" % garbage.length())
		_probe(t, garbage + bp, "prepend garbage len=%d" % garbage.length())
	# Inject whitespace / control chars at a spread of positions.
	for pos in [0, 1, 3, 4, 5, bp.length() / 2, bp.length() - 6, bp.length() - 5, bp.length() - 1, bp.length()]:
		for ws: String in [" ", "\t", "\n", "\r", "\u0000", "\u000b"]:
			var mut := bp.substr(0, pos) + ws + bp.substr(pos)
			_probe(t, mut, "whitespace '%s'@%d" % [ws.c_escape(), pos], true)
	# Uppercase prefix only / lowercase payload.
	_probe(t, "QL1:" + body.to_upper(), "uppercased body")
	_probe(t, "QL1:" + body.to_lower(), "lowercased body")
	# Non-string-ish whitespace through import_string is stripped and accepted.
	var wrapped := ""
	for i in bp.length():
		wrapped += bp[i]
		if i % 40 == 39:
			wrapped += "\r\n  "
	var imp := Blueprints.import_string(wrapped)
	t.ok(imp != null, "import_string accepts valid blueprint wrapped in whitespace/newlines")
	if imp != null:
		t.eq(imp.to_dict(), ShipDesign.from_blueprint(bp).to_dict(), "wrapped import equals direct decode")
		t.eq(Blueprints.last_error, "", "last_error cleared after successful import")
	# import_string rejects garbage with a message.
	for bad_s: String in ["", "   \n\t", "hello", "QL0:" + body, "QL1:!!!!-0000", bp + "x", "QL0:" + "A".repeat(10000) + "-0000", "QL1:" + "A".repeat(5000) + "-0000"]:
		var r := Blueprints.import_string(bad_s)
		t.ok(r == null, "import_string rejects garbage (len %d)" % bad_s.length())
		t.ok(Blueprints.last_error != "", "import_string sets last_error for garbage (len %d)" % bad_s.length())
	t.eq(Blueprints.import_string(bp) != null, true, "last_error resets on later success")
	t.eq(Blueprints.last_error, "", "last_error empty after success")

func _test_huge_strings(t: TestCtx) -> void:
	var m1 := 1024 * 1024
	var cases: Array = [
		["1MB A", "A".repeat(m1)],
		["1MB QL1:A", "QL1:" + "A".repeat(m1)],
		["1MB QL1:b64-dash", "QL1:" + "A".repeat(m1) + "-0000"],
		["20MB A", "A".repeat(20 * m1)],
		["20MB QL1:A", "QL1:" + "A".repeat(20 * m1)],
		["20MB QL1:split-dash", "QL1:" + "A".repeat(10 * m1) + "-" + "A".repeat(10 * m1 - 9)],
		["20MB base64ish-dash", "QL1:" + "QUJD".repeat(5 * m1) + "-0000"],
		["20MB prefix-swapped", "QL0:" + "A".repeat(20 * m1)],
		["1MB null chars", "QL1:" + "\u0000".repeat(m1) + "-0000"],
		["1MB unicode", "QL1:" + "é🚀✦".repeat(m1 / 4) + "-0000"],
	]
	for c_v: Variant in cases:
		var c: Array = c_v
		var t0 := Time.get_ticks_usec()
		var d := ShipDesign.from_blueprint(str(c[1]))
		var ms := float(Time.get_ticks_usec() - t0) / 1000.0
		t.ok(d == null, "huge string '%s' rejected" % str(c[0]))
		t.ok(ms < MAX_MS, "huge string '%s' under 50 ms (took %.1f ms)" % [str(c[0]), ms])
		_calls += 1
		if ms > _worst_ms:
			_worst_ms = ms
			_worst_tag = "huge " + str(c[0])

func _test_checksum_valid_corruption(t: TestCtx, samples: Array) -> void:
	# 1) Valid base64 of random bytes with a correct checksum.
	var rng := RandomNumberGenerator.new()
	rng.seed = 0xC0DE
	for i in 120:
		var n := rng.randi_range(0, 400)
		if i < 4:
			n = [0, 1, 2, 3][i]
		var raw := PackedByteArray()
		raw.resize(n)
		for j in n:
			raw[j] = rng.randi_range(0, 255)
		if i % 3 == 0 and n >= 2:
			# Force a valid-looking zlib header so the decompressor is reached.
			raw[0] = 0x78
			raw[1] = 0x9C
		var s := _with_checksum(_b64_of(raw))
		_probe(t, s, "random bytes checksum-valid #%d" % i, true)
	# 2) Correct checksum over a valid blueprint's payload with bytes corrupted.
	for si in [0, 2]:
		var sample: Array = samples[si]
		var bp := str(sample[1])
		var dash := bp.rfind("-")
		var b64 := bp.substr(4, dash - 4)
		var positions: Array = [1, 2, 3, b64.length() / 4, b64.length() / 2, b64.length() - 5, b64.length() - 2]
		for pos_v: Variant in positions:
			var pos := int(pos_v)
			if pos < 0 or pos >= b64.length():
				continue
			var mutated := b64.substr(0, pos) + _alt_char(b64.unicode_at(pos), pos) + b64.substr(pos + 1)
			if mutated == b64:
				continue
			_probe(t, _with_checksum(mutated), "%s: corrupt payload@%d + good checksum" % [str(sample[0]), pos])
		# Truncated payload with a correct checksum.
		for cut in [4, 8, 16, 24]:
			if b64.length() > cut + 8:
				var short := b64.substr(0, b64.length() - cut)
				_probe(t, _with_checksum(short), "%s: truncated payload -%d + good checksum" % [str(sample[0]), cut])
	# 3) Trick zlib headers with a valid checksum.
	for cmf: int in [0x78, 0x88, 0x08, 0xF8, 0x79, 0x00]:
		var flg := (31 - ((cmf * 256) % 31)) % 31
		var payload := PackedByteArray([cmf, flg, 0x03, 0x00, 0x00, 0x00, 0x00, 0x01])
		_probe(t, _with_checksum(_b64_of(payload)), "zlib cmf=0x%02x" % cmf, true)
	# FDICT set, and bad deflate streams inside a valid header.
	var fdict_payload := PackedByteArray([0x78, 0xBB, 0, 0, 0, 1, 0x03, 0x00])
	_probe(t, _with_checksum(_b64_of(fdict_payload)), "zlib FDICT set", true)
	for garbage: PackedByteArray in [PackedByteArray([0x78, 0x9C, 0xFF, 0xFF, 0xFF, 0xFF, 0, 0, 0, 0]), PackedByteArray([0x78, 0x9C]), PackedByteArray([0x78, 0x9C, 0x06])]:
		_probe(t, _with_checksum(_b64_of(garbage)), "zlib bad deflate len=%d" % garbage.size(), true)
	# 4) Base64 syntax edge cases with a valid checksum.
	for b64_bad: String in ["", "A", "AA", "AAA", "====", "A===", "=AAA", "AA=A", "AAA=", "AAAA=", "AA==AA==", "AB CD", "AB\tCD", "AB\nCD", "AB-CD", "AB_D", "QUJD\n"]:
		_probe(t, _with_checksum(b64_bad), "b64 syntax '%s'" % b64_bad.c_escape())
	# 5) Bad checksums / hex syntax on an otherwise valid payload.
	var good_bp := str((samples[0] as Array)[1])
	var dash0 := good_bp.rfind("-")
	var good_body := good_bp.substr(4, dash0 - 4)
	for hex_bad: String in ["", "0", "00", "000", "00000", "zzzz", "GGGG", "12 4", "-000", "\u00000000", "0000-"]:
		_probe(t, "QL1:%s-%s" % [good_body, hex_bad], "checksum hex '%s'" % hex_bad.c_escape(), true)
	# Multiple dashes.
	_probe(t, "QL1:%s--0000" % good_body, "double dash", true)
	_probe(t, "QL1:%s-%s-%s" % [good_body, good_body, good_bp.substr(dash0 + 1)], "two payloads", true)
	_probe(t, "-QL1:AAAA-0000", "leading dash", true)

func _test_valid_json_payloads(t: TestCtx) -> void:
	var texts: Array = [
		["empty", ""],
		["hello", "hello"],
		["array", "[]"],
		["array2", "[1,2,3]"],
		["number", "123"],
		["string", "\"text\""],
		["null", "null"],
		["true", "true"],
		["broken json", "{\"parts\": ["],
		["empty object", "{}"],
		["parts empty", "{\"parts\": []}"],
		["parts wrong", "{\"parts\": \"x\"}"],
		["unknown keys", "{\"v\": 99, \"name\": \"X\", \"kind\": \"station\", \"parts\": [], \"extra\": {\"a\": 1}}"],
		["trailing garbage", "{\"parts\": []} trailing"],
		["nul in json", "{\"name\": \"a\u0000b\", \"parts\": []}"],
	]
	for tv: Variant in texts:
		var tc: Array = tv
		var payload := _deflate(str(tc[1]))
		var bp := _with_checksum(_b64_of(payload))
		var d := _probe(t, bp, "json payload '%s'" % str(tc[0]))
		match str(tc[0]):
			"hello", "array", "array2", "number", "string", "null", "true", "broken json", "trailing garbage":
				t.ok(d == null, "json payload '%s' should be rejected" % str(tc[0]))
			"empty object", "parts empty", "parts wrong", "unknown keys", "nul in json":
				t.ok(d != null, "json payload '%s' should decode to a design" % str(tc[0]))
			"empty":
				t.ok(d == null, "empty text payload rejected (uncompressed empty is not valid JSON)")
	var weird_dicts: Array = [
		["unknown def", "{\"parts\": [{\"uid\": 1, \"def\": \"ghost\", \"cell\": [0, 0]}]}"],
		["overlap", "{\"parts\": [{\"uid\": 1, \"def\": \"hull\", \"cell\": [0, 0]}, {\"uid\": 2, \"def\": \"hull\", \"cell\": [0, 0]}]}"],
		["bad channel", "{\"parts\": [{\"uid\": 1, \"def\": \"hull\", \"cell\": [0, 0], \"channel\": \"bad channel !!!!!!!!!!!!!!!!\"}]}"],
		["huge cell", "{\"parts\": [{\"uid\": 1, \"def\": \"hull\", \"cell\": [99999999999, 0]}]}"],
		["rot 99", "{\"parts\": [{\"uid\": 1, \"def\": \"hull\", \"cell\": [0, 0], \"rot\": 99}]}"],
		["mods hostile", "{\"parts\": [{\"uid\": 1, \"def\": \"wpn_pulse\", \"cell\": [0, 0], \"mods\": [{\"id\": \"overcharge\", \"n\": 999}, {\"id\": \"homing\", \"n\": -5}, {\"id\": \"fire\", \"n\": \"x\"}]}]}"],
	]
	for wd_v: Variant in weird_dicts:
		var wd: Array = wd_v
		var bp2 := _with_checksum(_b64_of(_deflate(str(wd[1]))))
		var d2 := _probe(t, bp2, "weird json dict '%s'" % str(wd[0]))
		t.ok(d2 != null, "weird json dict '%s' decodes to a sanitised design" % str(wd[0]))
		if d2 == null:
			continue
		if str(wd[0]) == "mods hostile":
			t.eq(d2.get_part(d2.part_at(Vector2i(0, 0))).get("mods", []), [{"id": "overcharge", "n": 3}, {"id": "homing", "n": 1}, {"id": "fire", "n": 1}], "weird json mods clamped/merged")
		if str(wd[0]) == "huge cell":
			t.eq(d2.part_count(), 0, "weird json huge cell dropped")
		if str(wd[0]) == "bad channel":
			var ch := str(d2.get_part(d2.part_at(Vector2i(0, 0))).get("channel", ""))
			t.ok(ch == "" or BuilderModel.is_valid_channel(ch), "weird json dict bad channel sanitised (got '%s')" % ch)

func _test_bombs(t: TestCtx) -> void:
	# Highly compressible payloads that expand to the 16 MB raw limit or try to exceed it.
	for mb: int in [4, 16, 24]:
		var zeros := PackedByteArray()
		zeros.resize(mb * 1024 * 1024)
		var payload := zeros.compress(FileAccess.COMPRESSION_DEFLATE)
		var bp := _with_checksum(_b64_of(payload))
		var t0 := Time.get_ticks_usec()
		var d := ShipDesign.from_blueprint(bp)
		var ms := float(Time.get_ticks_usec() - t0) / 1000.0
		_calls += 1
		t.ok(d == null, "zero bomb %dMB rejected" % mb)
		print("   [blueprint_fuzz] zero bomb %dMB: payload %d chars, bp %d chars, decode %.1f ms" % [mb, payload.size(), bp.length(), ms])
	# Compressed 14 MB JSON array (valid JSON, not a dictionary).
	var arr_text := "[" + "\"aaaa\",".repeat(2 * 1024 * 1024) + "1]"
	var arr_payload := arr_text.to_utf8_buffer().compress(FileAccess.COMPRESSION_DEFLATE)
	var arr_bp := _with_checksum(_b64_of(arr_payload))
	var t1 := Time.get_ticks_usec()
	var arr_d := ShipDesign.from_blueprint(arr_bp)
	var arr_ms := float(Time.get_ticks_usec() - t1) / 1000.0
	_calls += 1
	t.ok(arr_d == null, "14MB JSON array blueprint rejected")
	t.ok(arr_ms < MAX_MS, "14MB JSON array blueprint under 50 ms (bp %d chars, took %.1f ms)" % [arr_bp.length(), arr_ms])
	print("   [blueprint_fuzz] 14MB JSON array: raw %d chars, bp %d chars, decode %.1f ms" % [arr_text.length(), arr_bp.length(), arr_ms])

func _test_over_limit_export(t: TestCtx) -> void:
	# A design with a large custom blob exports to a blueprint longer than from_blueprint accepts.
	var d := ShipDesign.new()
	d.name = "Blob"
	var u := d.add_part("hull", Vector2i(0, 0), 0)
	var rng := RandomNumberGenerator.new()
	rng.seed = 0xB10B
	var raw := PackedByteArray()
	raw.resize(460000)
	for i in raw.size():
		raw[i] = rng.randi_range(0, 255)
	d.parts[u]["custom"] = {"blob": Marshalls.raw_to_base64(raw)}
	var bp := d.to_blueprint()
	# Export and import limits agree: an incompressible blob beyond the payload limit is refused at
	# export (empty string) rather than emitting a share string that from_blueprint would reject.
	if bp == "":
		t.ok(true, "over-limit blob export refused (empty blueprint string)")
	else:
		var back := _probe(t, bp, "large own export", false)
		t.ok(back != null, "BUG: to_blueprint output re-imports (exported %d chars)" % bp.length())

func _test_import_string(t: TestCtx) -> void:
	# Blueprints.import_string strips whitespace char-by-char; measure how it scales.
	var sizes: Array = [4096, 16384, 32768, 65536]
	var times: Array = []
	for n_v: Variant in sizes:
		var n := int(n_v)
		var g := "QL1:" + "A".repeat(n)
		var t0 := Time.get_ticks_usec()
		var r := Blueprints.import_string(g)
		var ms := float(Time.get_ticks_usec() - t0) / 1000.0
		times.append(ms)
		t.ok(r == null, "import_string rejects %d-char garbage" % n)
		t.ok(ms < 100.0, "BUG: import_string on %d-char garbage under 100 ms (took %.1f ms)" % [n, ms])
		print("   [blueprint_fuzz] import_string garbage %d chars: %.1f ms" % [n, ms])
	# Quadratic growth check: doubling the size should not quadruple the time.
	var ratio := float(times[3]) / maxf(float(times[2]), 0.001)
	var ratio_prev := float(times[2]) / maxf(float(times[1]), 0.001)
	t.ok(ratio < 2.5, "BUG: import_string scales sub-quadratically (32K->64K x%.1f, 16K->32K x%.1f)" % [ratio, ratio_prev])
	# A valid blueprint with a handful of line breaks is fine and fast.
	var bp := ExampleDesigns.gunship().to_blueprint()
	var wrapped := ""
	for i in bp.length():
		wrapped += bp[i]
		if i % 76 == 75:
			wrapped += "\n"
	var t2 := Time.get_ticks_usec()
	var imp := Blueprints.import_string(wrapped)
	var wrap_ms := float(Time.get_ticks_usec() - t2) / 1000.0
	t.ok(imp != null, "import_string accepts wrapped gunship blueprint")
	t.ok(wrap_ms < 100.0, "wrapped gunship import under 100 ms (took %.1f ms)" % wrap_ms)
