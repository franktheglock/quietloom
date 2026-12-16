class_name EconomyAdapter
extends RefCounted
## Bridges the ship builder's economy interface (can_afford / spend / refund / available /
## unavailable_reason) to the shared Inventory bank and blueprint unlocks.

var inventory: Inventory = null

func _init(inv: Inventory) -> void:
	inventory = inv

func can_afford(cost: Dictionary) -> bool:
	if inventory == null:
		return false
	return inventory.can_afford(cost)

func spend(cost: Dictionary) -> bool:
	if inventory == null:
		return false
	return inventory.spend(cost)

func refund(cost: Dictionary) -> void:
	if inventory == null:
		return
	inventory.refund(cost)

func available(part_id: String) -> bool:
	if Game.is_creative():
		return true
	if inventory == null:
		return true
	return inventory.available(part_id)

func unavailable_reason(part_id: String) -> String:
	if available(part_id):
		return ""
	if inventory == null:
		return "Unavailable"
	if DB.part(part_id).is_empty():
		return "Unknown part"
	return "Blueprint locked — unlock it in the Inventory (I) for %d cr" % inventory.unlock_cost(part_id)
