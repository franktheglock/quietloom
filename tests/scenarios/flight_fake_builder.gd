extends Control
## Test double for the builder screen (the real one lives in src/builder/ and is owned by another
## worker). Used by tests/suites/test_flight.gd to exercise the builder round trip: Player opens
## the "builder" screen with {"design": ShipDesign, "live": true}; saving emits closed({"saved":
## true, "design": ShipDesign}); cancelling emits closed({"saved": false, "design": null}).

signal closed(data: Dictionary)

var pause_world: bool = true
var args: Dictionary = {}
var design: ShipDesign = null
var live: bool = false

func setup(p_args: Dictionary) -> void:
	args = p_args
	var dv: Variant = p_args.get("design", null)
	design = (dv as ShipDesign).clone() if dv is ShipDesign else ShipDesign.new()
	live = bool(p_args.get("live", false))

## Saves the design with one extra hull plate added at the first free cell.
func save_modified() -> void:
	if design == null:
		design = ShipDesign.new()
	var bounds := design.bounds()
	var y0 := bounds.position.y - 2
	var x0 := bounds.position.x
	var placed := false
	for dy in range(0, bounds.size.y + 4):
		for dx in range(0, bounds.size.x + 2):
			if design.add_part("hull", Vector2i(x0 + dx, y0 + dy), 0) >= 0:
				placed = true
				break
		if placed:
			break
	closed.emit({"saved": true, "design": design})

func save_design(p_design: ShipDesign) -> void:
	closed.emit({"saved": true, "design": p_design})

func cancel() -> void:
	closed.emit({"saved": false, "design": null})
