class_name SurvivalDiscoveries
extends Discoveries
## Discoveries variant used by main.gd: first-scan and story rewards are paid through the
## credits_provider hook into the shared Inventory wallet (the single source of truth). The
## inherited local `credits` counter is kept as a legacy read-only mirror of rewards paid so
## older callers/tests that read `main.discoveries.credits` still see the totals; spending and
## saving always use Inventory.credits.

func _pay(amount: int, reason: String) -> void:
	if amount <= 0:
		return
	if credits_provider.is_valid():
		credits_provider.call(amount, reason)
		credits += amount
	else:
		credits += amount
	Ev.emit("credits", {"delta": amount, "reason": reason})
