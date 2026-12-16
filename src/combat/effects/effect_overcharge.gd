class_name EffectOvercharge
extends ProjEffect
## Overcharge: applied when the shot spec is built (see WeaponController.shot_multipliers):
## damage x dmg_mult^stacks, heat x heat_mult^stacks, power x energy_mult^stacks.
## The projectile itself has no extra behaviour.

func dmg_multiplier() -> float:
	return pow(float(params.get("dmg_mult", 1.35)), float(stacks))

func heat_multiplier() -> float:
	return pow(float(params.get("heat_mult", 1.5)), float(stacks))

func energy_multiplier() -> float:
	return pow(float(params.get("energy_mult", 1.3)), float(stacks))
