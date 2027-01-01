class_name PlayerState
extends Resource
## Everything about the robot that is not movement code. Tune the tail here.

signal depleted

@export var max_battery := 100.0
@export var battery := 100.0
## Charge lost every second just by being awake.
@export var idle_drain := 0.55

@export_group("Tail")
## Full length of the cable. 1 unit is 10 cm in the real world.
@export var cable_length := 12.0
## How far the winch can pull in after each catch. Upgrades raise this.
@export var retract_range := 7.0
@export var winch_speed := 4.5
## Charge per second while winching under load.
@export var winch_drain := 2.5
@export var throw_speed := 22.0


func spend(amount: float) -> void:
	if battery <= 0.0:
		return
	battery = maxf(battery - amount, 0.0)
	if battery == 0.0:
		depleted.emit()


func charge(amount: float) -> void:
	battery = minf(battery + amount, max_battery)


func battery_ratio() -> float:
	return battery / max_battery
