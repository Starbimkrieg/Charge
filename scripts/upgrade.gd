class_name Upgrade
extends RefCounted
## What an upgrade is called, what it costs and how to use it. Which ones the robot has is
## in PlayerState.upgrades. Tune power costs here.

enum Drain {
	NONE, ## Passive.
	WHILE_ACTIVE, ## `cost` is charge per second.
	PER_USE, ## `cost` is charge per use.
}

static var all := {
	&"magnetic_feet": Upgrade.new("Magnetic feet", Drain.WHILE_ACTIVE, 2.0, &"legs",
			"Walk into gleaming chrome to climb it. Space lets go.\nUses charge while attached."),
}

var title: String
var drain: Drain
var cost: float
## The body part it is fitted to.
var part: StringName
var how_to: String


func _init(p_title: String, p_drain: Drain, p_cost: float, p_part: StringName, p_how_to: String) -> void:
	title = p_title
	drain = p_drain
	cost = p_cost
	part = p_part
	how_to = p_how_to
