class_name Door
extends RefCounted
## One doorway inside a ship interior: a 2x2-tile interior door between two rooms, or an exterior
## hatch/dock door (2 tiles on a cell's outer ring).

var id: int = 0
var kind: String = "door"                 # "door" | "hatch" | "dock"
var tiles: Array[Vector2i] = []           # 2 tiles (exterior) or 4 tiles (between rooms)
var open: bool = false
var locked: bool = false
var broken: bool = false                  # destroyed: stays open
var hp: float = 100.0
var pos: Vector2 = Vector2.ZERO           # local px, centre of the doorway
var horizontal: bool = false              # true when the door line runs along local X
var room_a: int = -1
var room_b: int = -1                      # -1 = outside
## True for a dock door cut at runtime by ShipInterior.open_dock_door (managed by close_dock_doors).
var dynamic: bool = false
var breach_locked: bool = false           # locked by a hull breach (released when the breach is sealed)
