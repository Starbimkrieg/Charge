class_name BodyPart
extends RefCounted
## One damageable part of the robot.

const HISTORY := 4

var id: StringName
var title: String
var about: String
var weak_to: String
## How much of each kind of damage gets through. Kinds that are not listed do nothing.
var multipliers: Dictionary
var health := 100.0
## The latest hits, newest first: {"what": String, "amount": float}
var history: Array[Dictionary] = []


func _init(p_id: StringName, p_title: String, p_about: String, p_weak: String, p_multipliers: Dictionary) -> void:
	id = p_id
	title = p_title
	about = p_about
	weak_to = p_weak
	multipliers = p_multipliers


func ratio() -> float:
	return health / 100.0


## With `ongoing`, damage that keeps coming from one thing counts as a single hit in the history.
func hurt(amount: float, kind: StringName, what: String, ongoing := false) -> float:
	var dealt := minf(amount * multipliers.get(kind, 0.0), health)
	if dealt <= 0.0:
		return 0.0
	health -= dealt
	if health < 0.5:
		health = 0.0
	if ongoing and not history.is_empty() and history[0].what == what:
		history[0].amount += dealt
		return dealt
	history.push_front({"what": what, "amount": dealt})
	history.resize(mini(history.size(), HISTORY))
	return dealt


func condition() -> String:
	if health <= 0.0:
		return "Broken"
	if health < 30.0:
		return "Failing"
	if health < 60.0:
		return "Damaged"
	if health < 95.0:
		return "Worn"
	return "Good"
