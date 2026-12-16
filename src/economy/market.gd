class_name MarketManager
extends RefCounted
## Station markets: deterministic stock and prices per station/economy, simulated stock/demand
## (buying drains stock and raises prices, selling refills stock and lowers prices), reputation
## price modifiers and station access checks. Credits/goods live in the shared Inventory bank.
## Save provider: "markets" (stock overrides for stations that have been traded with).

const SAVE_KEY := "markets"
const SAVE_VERSION := 1
const DATA_TABLE := "markets"
const CAT_ORDER: Array[String] = ["raw", "refined", "ammo", "consumable", "artifact"]
const CAT_LABELS: Dictionary = {
	"raw": "Raw", "refined": "Refined", "ammo": "Ammo", "consumable": "Consumables", "artifact": "Artifacts",
}

var reputation: ReputationManager = null
var inventory: Inventory = null
var stock_overrides: Dictionary = {}   # station_key -> {item_id: stock int}
var _disposed: bool = false

func _init(p_reputation: ReputationManager = null, p_register_save: bool = true) -> void:
	reputation = p_reputation
	if p_register_save:
		Save.register(self, SAVE_KEY)

func dispose() -> void:
	if _disposed:
		return
	_disposed = true
	var cur: Variant = Save.providers.get(SAVE_KEY, null)
	if cur == self:
		Save.unregister(SAVE_KEY)

func reset() -> void:
	stock_overrides.clear()

func _inv() -> Inventory:
	if inventory != null:
		return inventory
	return Inventory.current()

func _rep() -> ReputationManager:
	if reputation != null:
		return reputation
	var mv: Variant = Game.main
	if mv != null and is_instance_valid(mv):
		var rv: Variant = (mv as Object).get("reputation")
		if rv is ReputationManager:
			return rv as ReputationManager
	return null

func _cfg() -> Dictionary:
	var t_v: Variant = DB.table(DATA_TABLE)
	if t_v is Dictionary:
		return t_v as Dictionary
	return {}

func _cfg_dict(key: String) -> Dictionary:
	var v: Variant = _cfg().get(key, {})
	return v as Dictionary if v is Dictionary else {}

func _cfg_float(key: String, fallback: float) -> float:
	var v: Variant = _cfg().get(key, fallback)
	if v is float or v is int:
		return float(v)
	return fallback

func _cfg_int(key: String, fallback: int) -> int:
	var v: Variant = _cfg().get(key, fallback)
	if v is float or v is int:
		return int(v)
	return fallback

# --- station helpers ---------------------------------------------------------------------------

func station_info(station: Variant) -> Dictionary:
	return Factions.station_info(station)

func station_key_for(station: Variant) -> String:
	return str(station_info(station).get("key", "0:0"))

func _economy_def(economy_id: String) -> Dictionary:
	var tab: Variant = DB.table("economies")
	if tab is Dictionary:
		var ev: Variant = (tab as Dictionary).get(economy_id, {})
		if ev is Dictionary:
			return ev as Dictionary
	return {}

func _role_of(info: Dictionary, item_id: String) -> String:
	var econ := _economy_def(str(info.get("economy", "none")))
	var ex: Variant = econ.get("exports", [])
	if ex is Array and (ex as Array).has(item_id):
		return "export"
	var im: Variant = econ.get("imports", [])
	if im is Array and (im as Array).has(item_id):
		return "import"
	return "other"

func _required_services(info: Dictionary) -> bool:
	var sv: Variant = info.get("services", [])
	if not (sv is Array):
		return true
	for s_v: Variant in (sv as Array):
		if str(s_v) == "market":
			return true
	return false

func _restricted(cat: String, economy_id: String) -> bool:
	var rc := _cfg_dict("restricted_cats")
	if not rc.has(cat):
		return false
	var allowed_v: Variant = rc[cat]
	if allowed_v is Array:
		return not (allowed_v as Array).has(economy_id)
	return false

## Stable per-station/item hash in 0..1 for deterministic stock variance and trend seed.
func _hash01(key: String, item_id: String, salt: int) -> float:
	var h: int = hash("%d|%s|%s|%d" % [int(Game.galaxy_seed), key, item_id, salt]) & 0x7fffffff
	return float(h % 10000) / 10000.0

func _base_stock(info: Dictionary, item_id: String) -> int:
	var cat := str(DB.res(item_id).get("cat", "other"))
	var role := _role_of(info, item_id)
	var bs := _cfg_dict("base_stock")
	var base_f := 15.0
	var rv: Variant = bs.get(role, null)
	if rv is float or rv is int:
		base_f = float(rv)
	elif bs.has("other"):
		base_f = float(bs["other"])
	var cm := _cfg_dict("cat_stock_mult")
	var mult := 1.0
	if cm.has(cat) and (cm[cat] is float or cm[cat] is int):
		mult = float(cm[cat])
	return maxi(1, int(round(base_f * mult)))

## Deterministic opening stock for an item at a station: baseline times a per-station/item seeded
## variance so prices and trends differ from the very first visit.
func _initial_stock(info: Dictionary, item_id: String) -> int:
	var base := _base_stock(info, item_id)
	var key := str(info.get("key", ""))
	var cat := str(DB.res(item_id).get("cat", "other"))
	var variance := 0.78 + 0.44 * _hash01(key, item_id, 17)
	if cat == "artifact":
		variance = 0.5 + 0.8 * _hash01(key, item_id, 31)
	return maxi(1, int(round(float(base) * variance)))

func _stock_for(info: Dictionary, item_id: String) -> int:
	var key := str(info.get("key", ""))
	var ov_v: Variant = stock_overrides.get(key, null)
	if ov_v is Dictionary and (ov_v as Dictionary).has(item_id):
		return maxi(0, int((ov_v as Dictionary)[item_id]))
	return _initial_stock(info, item_id)

func _set_stock(info: Dictionary, item_id: String, value: int) -> void:
	var key := str(info.get("key", ""))
	var max_stock := _cfg_int("max_stock", 500)
	var v := clampi(value, 0, max_stock)
	var ov_v: Variant = stock_overrides.get(key, null)
	var d: Dictionary = {}
	if ov_v is Dictionary:
		d = (ov_v as Dictionary).duplicate()
	d[item_id] = v
	stock_overrides[key] = d

func _catalog_for(info: Dictionary) -> Array[String]:
	var out: Array[String] = []
	var econ := str(info.get("economy", "none"))
	if econ == "none" and _economy_def(econ).is_empty():
		econ = "frontier"
	var ids: Array = DB.resources.keys()
	ids.sort()
	for id_v: Variant in ids:
		var id := str(id_v)
		var d: Dictionary = DB.res(id)
		if d.is_empty():
			continue
		var cat := str(d.get("cat", "other"))
		if _restricted(cat, econ):
			continue
		if econ == "none" and cat == "artifact":
			continue
		out.append(id)
	return out

func _price_for(info: Dictionary, item_id: String, stock: int, base_stock: int) -> Dictionary:
	var d: Dictionary = DB.res(item_id)
	var value := maxi(1, int(d.get("value", 1)))
	var econ_id := str(info.get("economy", "none"))
	var econ := _economy_def(econ_id)
	var pmods_v: Variant = econ.get("price_modifiers", {})
	var econ_buy := 1.0
	var econ_sell := 1.0
	if pmods_v is Dictionary:
		econ_buy = float((pmods_v as Dictionary).get("buy", 1.0))
		econ_sell = float((pmods_v as Dictionary).get("sell", 1.0))
	var role := _role_of(info, item_id)
	var role_buy := 1.0
	var role_sell := 1.0
	if role == "export":
		role_buy = _cfg_float("economy_export_buy", 0.90)
		role_sell = _cfg_float("economy_export_sell", 1.06)
	elif role == "import":
		role_buy = _cfg_float("economy_import_buy", 1.12)
		role_sell = _cfg_float("economy_import_sell", 0.98)
	var ratio := float(stock) / float(maxi(base_stock, 1))
	var elast := _cfg_float("stock_elasticity", 0.45)
	var sf := clampf(1.0 + elast * (1.0 - ratio), _cfg_float("min_stock_factor", 0.65), _cfg_float("max_stock_factor", 1.55))
	var rep_mgr := _rep()
	var faction := str(info.get("faction", "none"))
	var rep_buy := 1.0
	var rep_sell := 1.0
	if rep_mgr != null:
		rep_buy = rep_mgr.price_buy_mult(faction)
		rep_sell = rep_mgr.price_sell_mult(faction)
	var spread := _cfg_float("spread", 0.12)
	var pscale := _cfg_float("price_multiplier", 1.0)
	var base_buy := maxi(2, ceili(float(value) * pscale * econ_buy * role_buy * sf))
	var base_sell := maxi(1, roundi(float(value) * pscale * econ_sell * role_sell * sf * (1.0 - spread)))
	# Directional reputation adjustment guarantees high rep actually discounts buys / boosts sales
	# and low rep actually worsens both even for cheap goods.
	var buy_price := base_buy
	if rep_buy < 0.9999:
		buy_price = maxi(2, floori(float(base_buy) * rep_buy))
	elif rep_buy > 1.0001:
		buy_price = maxi(2, ceili(float(base_buy) * rep_buy))
	var sell_price := base_sell
	if rep_sell > 1.0001:
		sell_price = maxi(1, ceili(float(base_sell) * rep_sell))
	elif rep_sell < 0.9999:
		sell_price = maxi(1, floori(float(base_sell) * rep_sell))
	sell_price = clampi(sell_price, 1, maxi(1, buy_price - 1))
	var trend := "flat"
	var trend_pct := roundi((sf - 1.0) * 100.0)
	if sf > 1.03:
		trend = "up"
	elif sf < 0.97:
		trend = "down"
	return {
		"buy_price": buy_price,
		"sell_price": sell_price,
		"stock_factor": sf,
		"trend": trend,
		"trend_pct": trend_pct,
		"role": role,
		"base_value": value,
	}

## Full market listing for a station: Array[Dictionary] entries sorted by category order.
func items_for(station: Variant) -> Array:
	var info := station_info(station)
	var out: Array = []
	if not _required_services(info):
		return out
	var ids := _catalog_for(info)
	for id: String in ids:
		var rec := item_info_from_info(info, id)
		if not rec.is_empty():
			out.append(rec)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var ca := CAT_ORDER.find(str(a.get("cat", "other")))
		var cb := CAT_ORDER.find(str(b.get("cat", "other")))
		if ca < 0:
			ca = 99
		if cb < 0:
			cb = 99
		if ca != cb:
			return ca < cb
		return str(a.get("id", "")) < str(b.get("id", ""))
	)
	return out

func item_info_from_info(info: Dictionary, item_id: String) -> Dictionary:
	if not DB.resources.has(item_id):
		return {}
	var d: Dictionary = DB.res(item_id)
	var base_stock := _base_stock(info, item_id)
	var stock := _stock_for(info, item_id)
	var p := _price_for(info, item_id, stock, base_stock)
	return {
		"id": item_id,
		"name": str(d.get("name", item_id.capitalize())),
		"cat": str(d.get("cat", "other")),
		"desc": str(d.get("desc", "")),
		"stock": stock,
		"base_stock": base_stock,
		"buy_price": int(p["buy_price"]),
		"sell_price": int(p["sell_price"]),
		"trend": str(p["trend"]),
		"trend_pct": int(p["trend_pct"]),
		"role": str(p["role"]),
		"base_value": int(p["base_value"]),
	}

func item_info(station: Variant, item_id: String) -> Dictionary:
	var info := station_info(station)
	if not _required_services(info):
		return {}
	if not _catalog_for(info).has(item_id):
		return {}
	return item_info_from_info(info, item_id)

## Market summary for screens: station info, access, reputation standing and credits.
func market_view(station: Variant) -> Dictionary:
	var info := station_info(station)
	var rep_mgr := _rep()
	var access := {"allowed": true, "dock_allowed": true, "trade_allowed": true, "missions_allowed": true, "hostile": false, "embargoed": false, "reason": ""}
	if rep_mgr != null:
		access = rep_mgr.station_access(info)
	var inv := _inv()
	return {
		"station": info,
		"economy_name": str(_economy_def(str(info.get("economy", "none"))).get("name", str(info.get("economy", "none")).capitalize())),
		"economy_desc": str(_economy_def(str(info.get("economy", "none"))).get("desc", "")),
		"faction_name": Factions.display_name(str(info.get("faction", "none"))),
		"faction": str(info.get("faction", "none")),
		"standing": rep_mgr.standing(str(info.get("faction", "none"))) if rep_mgr != null else "Neutral",
		"rep": rep_mgr.rep(str(info.get("faction", "none"))) if rep_mgr != null else 0,
		"access": access,
		"credits": inv.credits if inv != null else 0,
		"items": items_for(station),
	}

# --- trading -----------------------------------------------------------------------------------

func _trade_denied(info: Dictionary) -> String:
	var rep_mgr := _rep()
	if rep_mgr == null:
		return ""
	var ac := rep_mgr.station_access(info)
	if not bool(ac.get("trade_allowed", false)):
		return str(ac.get("reason", "Trade refused."))
	return ""

## Buy qty units of item_id at station. Returns {ok, reason, total, price, qty, stock, credits}.
func buy(station: Variant, item_id: String, qty: int = 1) -> Dictionary:
	if qty <= 0:
		return {"ok": false, "reason": "Invalid quantity."}
	var info := station_info(station)
	if not _required_services(info):
		return {"ok": false, "reason": "No market at this station."}
	var denied := _trade_denied(info)
	if denied != "":
		return {"ok": false, "reason": denied}
	var inv := _inv()
	if inv == null:
		return {"ok": false, "reason": "No inventory."}
	if not _catalog_for(info).has(item_id):
		return {"ok": false, "reason": "Item not sold here."}
	var rec := item_info_from_info(info, item_id)
	if rec.is_empty():
		return {"ok": false, "reason": "Item not sold here."}
	var stock := int(rec["stock"])
	if stock < qty:
		return {"ok": false, "reason": "Out of stock (%d available)." % stock, "stock": stock}
	var price := int(rec["buy_price"])
	var total := price * qty
	if inv.credits < total:
		return {"ok": false, "reason": "Not enough credits (need %d)." % total, "total": total, "credits": inv.credits}
	if not inv.spend_credits(total):
		return {"ok": false, "reason": "Not enough credits (need %d)." % total}
	var added := inv.add(item_id, qty)
	if added <= 0:
		inv.add_credits(total)
		return {"ok": false, "reason": "Could not store cargo."}
	_set_stock(info, item_id, stock - added)
	var total_paid := price * added
	if total_paid != total:
		inv.add_credits(total - total_paid)
	Ev.emit("trade", {
		"station": station if station is Vessel else null,
		"station_key": str(info.get("key", "")),
		"faction": str(info.get("faction", "none")),
		"kind": "buy", "item": item_id, "item_id": item_id, "qty": added,
		"credits": total_paid, "total": total_paid, "price": price,
	})
	return {"ok": true, "reason": "", "total": total_paid, "price": price, "qty": added, "stock": stock - added, "credits": inv.credits}

## Sell qty units of item_id from the Inventory bank at station.
func sell(station: Variant, item_id: String, qty: int = 1) -> Dictionary:
	if qty <= 0:
		return {"ok": false, "reason": "Invalid quantity."}
	var info := station_info(station)
	if not _required_services(info):
		return {"ok": false, "reason": "No market at this station."}
	var denied := _trade_denied(info)
	if denied != "":
		return {"ok": false, "reason": denied}
	var inv := _inv()
	if inv == null:
		return {"ok": false, "reason": "No inventory."}
	if not _catalog_for(info).has(item_id):
		return {"ok": false, "reason": "This market does not buy that."}
	var have := inv.count(item_id)
	if have < qty:
		return {"ok": false, "reason": "You only have %d." % have}
	var rec := item_info_from_info(info, item_id)
	if rec.is_empty():
		return {"ok": false, "reason": "Item not traded here."}
	var max_stock := _cfg_int("max_stock", 500)
	var stock := int(rec["stock"])
	var space := max_stock - stock
	if space <= 0:
		return {"ok": false, "reason": "Market is saturated for that item."}
	var sell_qty := mini(qty, space)
	var price := int(rec["sell_price"])
	var removed := inv.remove(item_id, sell_qty)
	if removed <= 0:
		return {"ok": false, "reason": "Nothing to sell."}
	var total := price * removed
	inv.add_credits(total)
	_set_stock(info, item_id, stock + removed)
	Ev.emit("trade", {
		"station": station if station is Vessel else null,
		"station_key": str(info.get("key", "")),
		"faction": str(info.get("faction", "none")),
		"kind": "sell", "item": item_id, "item_id": item_id, "qty": removed,
		"credits": total, "total": total, "price": price,
	})
	return {"ok": true, "reason": "", "total": total, "price": price, "qty": removed, "stock": stock + removed, "credits": inv.credits}

# --- persistence ------------------------------------------------------------------------------

func save_data() -> Dictionary:
	var out: Dictionary = {}
	for key_v: Variant in stock_overrides:
		var key := str(key_v)
		var ov_v: Variant = stock_overrides[key_v]
		if not (ov_v is Dictionary):
			continue
		var d: Dictionary = {}
		for item_v: Variant in (ov_v as Dictionary):
			var item := str(item_v)
			var q := int((ov_v as Dictionary)[item_v])
			if DB.resources.has(item) and q >= 0:
				d[item] = q
		if not d.is_empty():
			out[key] = d
	return {"version": SAVE_VERSION, "stock": out}

func load_data(d: Dictionary) -> void:
	stock_overrides.clear()
	var sv: Variant = d.get("stock", {})
	if not (sv is Dictionary):
		return
	for key_v: Variant in (sv as Dictionary):
		var rec_v: Variant = (sv as Dictionary)[key_v]
		if not (rec_v is Dictionary):
			continue
		var d2: Dictionary = {}
		for item_v: Variant in (rec_v as Dictionary):
			var item := str(item_v)
			if not DB.resources.has(item):
				continue
			var qv: Variant = (rec_v as Dictionary)[item_v]
			var q := 0
			if qv is int:
				q = int(qv)
			elif qv is float and is_finite(float(qv)):
				q = int(qv)
			elif qv is String and (qv as String).is_valid_int():
				q = (qv as String).to_int()
			d2[item] = clampi(q, 0, _cfg_int("max_stock", 500))
		if not d2.is_empty():
			stock_overrides[str(key_v)] = d2
