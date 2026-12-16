extends RefCounted
## Breaker (builder): serialisation round-trips for 2000 random designs (attack 4, part 1).

const U := preload("res://tests/breaker/builder/util.gd")
const MASTER_SEED := 0x5E1A
const N_DESIGNS := 2000

func run(t: TestCtx) -> void:
	_test_2000_roundtrips(t)
	_test_dict_shape(t)
	_test_json_edge_values(t)

func _test_2000_roundtrips(t: TestCtx) -> void:
	var kinds: Array[String] = ["ship", "ship", "mothership", "station", "drone"]
	var fails := 0
	var parts_total := 0
	var bytes_total := 0
	var t_enc := 0
	var t_dec := 0
	var t_dict := 0
	for i in N_DESIGNS:
		var seed_i := MASTER_SEED * 4099 + i
		var rng := RandomNumberGenerator.new()
		rng.seed = seed_i
		var kind: String = kinds[i % kinds.size()]
		var d: ShipDesign
		if i % 50 == 49:
			d = ShipDesign.new()
			d.name = U.random_name(rng)
			d.kind = kind
		else:
			d = U.random_connected_design(rng, 40, kind, true)
		if rng.randf() < 0.2:
			d.meta = {"note": "m%d" % i, "list": [1, 2.5, true, null, "s"], "nested": {"k": "v"}}
		if rng.randf() < 0.1:
			d.paint = rng.randi_range(0, 15)
		var tag := "roundtrip[%d] seed=%d kind=%s parts=%d" % [i, seed_i, kind, d.part_count()]
		var dd := d.to_dict()
		if i == 0 or i % 37 == 0:
			t.eq(Save.check(dd), "", tag + ": to_dict JSON-safe")
		else:
			var bad := Save.check(dd)
			if bad != "":
				t.eq(bad, "", tag + ": to_dict JSON-safe")
		# JSON string round trip.
		var t0 := Time.get_ticks_usec()
		var text := JSON.stringify(dd)
		var parsed: Variant = JSON.parse_string(text)
		t_dict += Time.get_ticks_usec() - t0
		if not (parsed is Dictionary):
			fails += 1
			t.ok(false, "%s: JSON.parse returned %s" % [tag, typeof(parsed)])
			continue
		var back := ShipDesign.from_dict(parsed)
		var dd_back := back.to_dict()
		if dd_back != dd:
			fails += 1
			t.ok(false, "%s: dict roundtrip differs: first diff %s" % [tag, _first_diff(dd, dd_back)])
			if fails > 15:
				break
		# Blueprint round trip.
		t0 = Time.get_ticks_usec()
		var bp := d.to_blueprint()
		t_enc += Time.get_ticks_usec() - t0
		if not bp.begins_with("QL1:"):
			fails += 1
			t.ok(false, "%s: blueprint lacks prefix" % tag)
			continue
		t0 = Time.get_ticks_usec()
		var b2 := ShipDesign.from_blueprint(bp)
		t_dec += Time.get_ticks_usec() - t0
		if b2 == null:
			fails += 1
			t.ok(false, "%s: from_blueprint returned null for exported blueprint (len %d)" % [tag, bp.length()])
			continue
		if b2.to_dict() != dd:
			fails += 1
			t.ok(false, "%s: blueprint roundtrip differs: %s" % [tag, _first_diff(dd, b2.to_dict())])
			if fails > 15:
				break
		if b2.to_blueprint() != bp:
			fails += 1
			t.ok(false, "%s: blueprint encoding not deterministic" % tag)
		# Stats and validation must survive the round trip identically.
		if i % 10 == 0:
			U.check_stats(t, d.compute_stats(), U.expected_stats(d), tag + " stats")
			var v1 := d.validate()
			var v2 := b2.validate()
			t.eq(v2.get("ok"), v1.get("ok"), tag + ": validate ok survives roundtrip")
			t.eq(v2.get("errors"), v1.get("errors"), tag + ": validate errors survive roundtrip")
			t.eq(v2.get("warnings"), v1.get("warnings"), tag + ": validate warnings survive roundtrip")
		parts_total += d.part_count()
		bytes_total += bp.length()
	t.ok(fails == 0, "%d of %d random designs failed round-trip checks" % [fails, N_DESIGNS])
	print("   [serial] %d designs, %d parts, avg blueprint %d chars; encode %.1f ms total (worst-case sum), decode %.1f ms total, JSON dict %.1f ms total" % [
		N_DESIGNS, parts_total, bytes_total / maxi(1, N_DESIGNS), t_enc / 1000.0, t_dec / 1000.0, t_dict / 1000.0])

func _first_diff(a: Variant, b: Variant, path: String = "root") -> String:
	if typeof(a) != typeof(b):
		if (a is int or a is float) and (b is int or b is float) and a == b:
			pass
		else:
			return "%s: type %s (%s) vs %s (%s)" % [path, type_string(typeof(a)), str(a), type_string(typeof(b)), str(b)]
	if a is Dictionary:
		var da: Dictionary = a
		var db: Dictionary = b
		var keys: Dictionary = {}
		for k: Variant in da:
			keys[k] = true
		for k: Variant in db:
			keys[k] = true
		for k_v: Variant in keys:
			if not da.has(k_v):
				return "%s: key '%s' missing on left (right=%s)" % [path, str(k_v), str(db[k_v])]
			if not db.has(k_v):
				return "%s: key '%s' missing on right (left=%s)" % [path, str(k_v), str(da[k_v])]
			var d := _first_diff(da[k_v], db[k_v], "%s.%s" % [path, str(k_v)])
			if d != "":
				return d
		return ""
	if a is Array:
		var aa: Array = a
		var ab: Array = b
		if aa.size() != ab.size():
			return "%s: array size %d vs %d" % [path, aa.size(), ab.size()]
		for i in aa.size():
			var d2 := _first_diff(aa[i], ab[i], "%s[%d]" % [path, i])
			if d2 != "":
				return d2
		return ""
	if a != b:
		return "%s: %s vs %s" % [path, str(a), str(b)]
	return ""

func _test_dict_shape(t: TestCtx) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 0xD1C7
	for i in 20:
		var d := U.random_connected_design(rng, 30, "ship", true)
		d.meta = {"k": [1, 2, 3], "s": "v"}
		var dd := d.to_dict()
		for k: String in ["v", "name", "kind", "next_uid", "paint", "meta", "parts"]:
			t.ok(dd.has(k), "shape[%d]: to_dict has key %s" % [i, k])
		t.ok(dd["v"] is int, "shape[%d]: v is int" % i)
		t.ok(dd["name"] is String, "shape[%d]: name is String" % i)
		t.ok(dd["kind"] is String, "shape[%d]: kind is String" % i)
		t.ok(dd["next_uid"] is int, "shape[%d]: next_uid is int" % i)
		t.ok(dd["paint"] is int, "shape[%d]: paint is int" % i)
		t.ok(dd["meta"] is Dictionary, "shape[%d]: meta is Dictionary" % i)
		t.ok(dd["parts"] is Array, "shape[%d]: parts is Array" % i)
		t.eq((dd["parts"] as Array).size(), d.part_count(), "shape[%d]: parts array length = part count" % i)
		var seen_uids: Dictionary = {}
		for p_v: Variant in dd["parts"]:
			t.ok(p_v is Dictionary, "shape[%d]: part entry is Dictionary" % i)
			var p: Dictionary = p_v
			for k: String in ["uid", "def", "cell", "rot", "key", "toggle", "channel", "mods", "paint", "custom"]:
				if not p.has(k):
					t.ok(false, "shape[%d]: part entry missing %s" % [i, k])
			t.ok(p.get("uid") is int and int(p.get("uid")) > 0, "shape[%d]: uid positive int" % i)
			t.ok(not seen_uids.has(p.get("uid")), "shape[%d]: uid unique" % i)
			seen_uids[p.get("uid")] = true
			t.ok(p.get("def") is String, "shape[%d]: def String" % i)
			var cell_v: Variant = p.get("cell")
			t.ok(cell_v is Array and (cell_v as Array).size() == 2 and (cell_v as Array)[0] is int and (cell_v as Array)[1] is int, "shape[%d]: cell is [int,int]" % i)
			t.ok(p.get("rot") is int and int(p.get("rot")) >= 0 and int(p.get("rot")) <= 3, "shape[%d]: rot in 0..3" % i)
			t.ok(p.get("key") is String and ShipDesign.is_valid_key(str(p.get("key"))), "shape[%d]: key valid" % i)
			t.ok(p.get("toggle") is bool, "shape[%d]: toggle bool" % i)
			t.ok(p.get("channel") is String, "shape[%d]: channel String" % i)
			t.ok(p.get("mods") is Array, "shape[%d]: mods Array" % i)
			for m_v: Variant in (p.get("mods") as Array):
				t.ok(m_v is Dictionary and (m_v as Dictionary).get("id") is String and (m_v as Dictionary).get("n") is int, "shape[%d]: mod entry {id:String,n:int}" % i)
			t.ok(p.get("paint") is int, "shape[%d]: paint int" % i)
			t.ok(p.get("custom") is Dictionary, "shape[%d]: custom Dictionary" % i)
		# Deterministic encode: to_dict twice identical.
		t.eq(d.to_dict(), dd, "shape[%d]: to_dict deterministic" % i)

func _test_json_edge_values(t: TestCtx) -> void:
	# Hostile numeric/object values in custom and meta: to_dict must stay JSON-representable and
	# round-trip identically. Objects/Vectors are stringified by _sanitize_json (documented path).
	var d := ShipDesign.new()
	d.name = "JSON Edges"
	var u := d.add_part("hull", Vector2i(0, 0), 0)
	d.parts[u]["custom"] = {"obj": RefCounted.new(), "vec": Vector2(1.5, -2.5), "vec2i": Vector2i(3, 4), "col": Color(1, 0.5, 0), "sn": &"name"}
	d.meta = {"big_ok": 900719925474099, "neg_zero": -0.0, "unicode": "日本語 🚀 \u0001\t\n"}
	var dd := d.to_dict()
	t.eq(Save.check(dd), "", "edge values: to_dict JSON-safe")
	t.ok(dd["parts"][0]["custom"]["obj"] is String, "edge values: object stringified")
	t.ok(dd["parts"][0]["custom"]["vec"] is String, "edge values: Vector2 stringified")
	var parsed: Variant = JSON.parse_string(JSON.stringify(dd))
	t.ok(parsed is Dictionary, "edge values: JSON parses")
	if parsed is Dictionary:
		var back := ShipDesign.from_dict(parsed).to_dict()
		t.eq(back, dd, "edge values: obj/vec/big_ok/unicode roundtrip identical")
	# BUG: non-finite floats pass _sanitize_json and Save.check but JSON turns them into null/warns.
	var nan_d := ShipDesign.new()
	var nu := nan_d.add_part("hull", Vector2i(0, 0), 0)
	nan_d.parts[nu]["custom"] = {"nan": NAN, "inf": INF, "ninf": -INF}
	var nan_dd := nan_d.to_dict()
	var nan_bad := Save.check(nan_dd)
	t.eq(nan_bad, "", "BUG: Save.check rejects NaN/Inf in to_dict (got '%s')" % nan_bad)
	var nan_parsed: Variant = JSON.parse_string(JSON.stringify(nan_dd))
	if nan_parsed is Dictionary:
		var nan_back := ShipDesign.from_dict(nan_parsed).to_dict()
		t.eq(nan_back, nan_dd, "BUG: NaN/Inf custom survives JSON roundtrip")
	else:
		t.ok(false, "BUG: JSON of NaN/Inf custom did not parse")
	# BUG: integers above 2^53 lose precision through JSON and to_dict changes.
	var big_d := ShipDesign.new()
	var bu := big_d.add_part("hull", Vector2i(0, 0), 0)
	big_d.parts[bu]["custom"] = {"big": 9007199254740993}
	big_d.meta = {"big": 9007199254740993}
	var big_dd := big_d.to_dict()
	var big_parsed: Variant = JSON.parse_string(JSON.stringify(big_dd))
	if big_parsed is Dictionary:
		var big_back := ShipDesign.from_dict(big_parsed).to_dict()
		t.eq(big_back, big_dd, "BUG: int > 2^53 survives JSON roundtrip unchanged")
	else:
		t.ok(false, "BUG: JSON of big int did not parse")
