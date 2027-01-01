class_name VendingItem
extends Resource
## One line on a vending robot's shelf. Prices, stock and effects are data, so tune them in the scene.
## The current numbers in vending_robot.tscn are first guesses, not balanced.

@export var id := &""
@export var title := ""
@export var about := ""
## Price in scrap.
@export var cost := 5
## How many the robot has. Sold items never come back.
@export var stock := 1
@export var color := Color(0.8, 0.6, 0.3)
## Condition restored per body part, such as {&"legs": 100.0}.
@export var mends: Dictionary[StringName, float] = {}
## Permanent gains per PlayerState number, such as {&"max_battery": 20.0}.
@export var raises: Dictionary[StringName, float] = {}


## False when buying it would change nothing, so the player cannot waste scrap.
func is_useful_to(stats: PlayerState) -> bool:
	if not raises.is_empty():
		return true
	for part in mends:
		if stats.parts[part].health < 99.5:
			return true
	return false


func apply_to(stats: PlayerState) -> void:
	for part in mends:
		stats.parts[part].health = minf(stats.parts[part].health + mends[part], 100.0)
	for stat in raises:
		stats.set(stat, stats.get(stat) + raises[stat])
