class_name PlayerState
extends Resource
## Everything about the robot that is not movement code. Tune the tail here.

signal depleted
signal part_hurt(part: BodyPart, amount: float)
signal upgrade_unlocked(id: StringName)
## Carries the new total.
signal scrap_changed(amount: int)
## Carries the new total.
signal fuses_changed(amount: int)

## Broken legs and tail are patched up to this much when the robot wakes at a socket.
const WAKE_MINIMUM := 30.0
const WAKE_BATTERY := 5.0
## Health that one piece of scrap repairs. Guess, needs playtesting: a ruined part costs 25.
const SCRAP_HEALTH := 4.0
## Joining a cut cable: what it costs, and how much cable is lost in the joint until the tail is
## fully repaired. Guesses, need playtesting.
const SPLICE_COST := 3
const SPLICE_LOSS := 1.5
## Splices never leave less cable than this.
const SHORTEST_CABLE := 3.0
## Below this much health the cable is frayed enough to wear out, and snap, under load.
const FRAYED := 30.0
## Numbers that upgrades may raise. Only the increase is saved, so retuning them here still
## reaches old saves.
const GROWABLE: Array[StringName] = [&"max_battery", &"cable_length", &"retract_range"]

@export var max_battery := 100.0
@export var battery := 100.0
## Charge lost every second just by being awake.
@export var idle_drain := 0.55

@export_group("Tail")
## Full length of the cable. 1 unit is 10 cm, and the robot is 1 unit tall.
@export var cable_length := 6.0
## How far the robot can wander while plugged in.
@export var plugged_length := 2.6
## How far the winch can pull in after each catch. Upgrades raise this.
@export var retract_range := 4.5
@export var winch_speed := 4.5
## Charge per second while winching under load.
@export var winch_drain := 2.5
@export var throw_speed := 18.0

var scrap := 0
## Each one restores a dead socket. Kept when the robot runs out of charge.
var fuses := 0
## Cable lost to splices. Comes back when the tail is fully repaired.
var cable_lost := 0.0
## Where the plug lies while the cable is cut.
var lost_head := Vector3.ZERO

@export_group("")
## Ids of the upgrades the robot has. They are described in upgrade.gd.
@export var upgrades: Array[StringName] = []

var parts := {
	&"optics": BodyPart.new(&"optics", "Optics", "Eyes and visor.", "Impacts, sparks", {&"impact": 1.0, &"shock": 1.0}),
	&"hull": BodyPart.new(&"hull", "Hull", "The outer shell. Everything inside relies on it.", "Falls, molten metal, heat", {&"impact": 1.0, &"heat": 1.0}),
	&"internals": BodyPart.new(&"internals", "Internals", "Boards, wiring and motors.", "Hard falls, bad landings", {&"impact": 1.0, &"shock": 1.0}),
	&"battery": BodyPart.new(&"battery", "Battery", "Health, stamina and fuel in one box.", "Overcharging, stray wires", {&"shock": 1.0}),
	&"legs": BodyPart.new(&"legs", "Legs", "They take the hit when the robot can brace.", "Falls, crushing, hot surfaces", {&"impact": 1.0, &"heat": 1.0}),
	&"tail": BodyPart.new(&"tail", "Charger tail", "Cable, winch and plug. The lifeline.", "Cutting, fraying, heat, water", {&"cut": 1.0, &"heat": 1.0, &"water": 1.0}),
}

var _starting := {}


## Call once, before anything is upgraded or loaded.
func begin() -> void:
	for stat in GROWABLE:
		_starting[stat] = get(stat)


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


# --- Damage ------------------------------------------------------------------

func health(id: StringName) -> float:
	return parts[id].ratio()


func hurt(id: StringName, amount: float, kind: StringName, what: String, ongoing := false) -> float:
	# A ruined hull protects nothing behind it.
	var exposed := damage_taken() if id != &"hull" else 1.0
	var dealt: float = parts[id].hurt(amount * exposed, kind, what, ongoing)
	if dealt > 0.0:
		part_hurt.emit(parts[id], dealt)
	return dealt


func patch_up_after_sleep() -> void:
	battery = WAKE_BATTERY
	if is_cable_cut():
		splice()
	for id in [&"legs", &"tail"]:
		parts[id].health = maxf(parts[id].health, WAKE_MINIMUM)


# --- The cable ---------------------------------------------------------------

## A tail at zero health is a cut cable. There is no separate flag to keep in step.
func is_cable_cut() -> bool:
	return parts[&"tail"].health <= 0.0


func is_frayed() -> bool:
	return parts[&"tail"].health < FRAYED


## Cable the robot really has: the full length, minus what splices cost.
func usable_cable() -> float:
	return cable_length - cable_lost


## A crude joint: it works, but the cable is shorter and barely holds.
func splice() -> void:
	parts[&"tail"].health = WAKE_MINIMUM
	cable_lost = clampf(cable_lost + SPLICE_LOSS, 0.0, maxf(cable_length - SHORTEST_CABLE, 0.0))


## A worn cable charges slowly.
func charge_factor() -> float:
	return lerpf(0.4, 1.0, health(&"tail"))


# --- Scrap and repair --------------------------------------------------------

func add_scrap(amount: int) -> void:
	scrap += amount
	scrap_changed.emit(scrap)


## False, and nothing is taken, when there is not enough.
func spend_scrap(amount: int) -> bool:
	if amount > scrap:
		return false
	scrap -= amount
	scrap_changed.emit(scrap)
	return true


func add_fuse() -> void:
	fuses += 1
	fuses_changed.emit(fuses)


## False, and nothing is taken, when there is none.
func spend_fuse() -> bool:
	if fuses <= 0:
		return false
	fuses -= 1
	fuses_changed.emit(fuses)
	return true


## Scrap needed to make a part as good as new.
func repair_cost(id: StringName) -> int:
	return ceili((100.0 - parts[id].health) / SCRAP_HEALTH)


## Uses one piece of scrap on a part. False when there is none, or nothing to repair.
func repair(id: StringName) -> bool:
	if repair_cost(id) == 0 or not spend_scrap(1):
		return false
	parts[id].health = minf(parts[id].health + SCRAP_HEALTH, 100.0)
	return true


## Testing mode: everything as good as new, for free.
func repair_fully() -> void:
	battery = max_battery
	for id: StringName in parts:
		parts[id].health = 100.0


# --- Upgrades ----------------------------------------------------------------

func has_upgrade(id: StringName) -> bool:
	return id in upgrades


func unlock(id: StringName) -> void:
	if has_upgrade(id) or not Upgrade.all.has(id):
		return
	# A new array, because copies of this resource share the old one.
	var more := upgrades.duplicate()
	more.append(id)
	upgrades = more
	upgrade_unlocked.emit(id)


# --- Saving ------------------------------------------------------------------

func save_state() -> Dictionary:
	var body := {}
	for id: StringName in parts:
		body[id] = {"health": parts[id].health, "history": parts[id].history.duplicate(true)}
	var grown := {}
	for stat in GROWABLE:
		grown[stat] = get(stat) - _starting[stat]
	return {"battery": battery, "scrap": scrap, "fuses": fuses, "upgrades": upgrades.duplicate(), "parts": body, "grown": grown,
			"cable_lost": cable_lost, "lost_head": [lost_head.x, lost_head.y, lost_head.z]}


## Sets everything quietly: no signals, because nothing new happened.
func load_state(state: Dictionary) -> void:
	for stat in GROWABLE:
		set(stat, _starting[stat] + state.grown.get(stat, 0.0))
	battery = clampf(state.battery, 0.0, max_battery)
	scrap = maxi(int(state.scrap), 0)
	fuses = maxi(int(state.get("fuses", 0)), 0)
	# A new array, because copies of this resource share the old one.
	upgrades = []
	for id: String in state.upgrades:
		if Upgrade.all.has(StringName(id)):
			upgrades.append(StringName(id))
	for id: String in state.parts:
		if parts.has(StringName(id)):
			var part: BodyPart = parts[StringName(id)]
			part.health = clampf(state.parts[id].health, 0.0, 100.0)
			part.history.assign(state.parts[id].history)
	cable_lost = clampf(state.get("cable_lost", 0.0), 0.0, maxf(cable_length - SHORTEST_CABLE, 0.0))
	var at: Array = state.get("lost_head", [0.0, 0.0, 0.0])
	lost_head = Vector3(at[0], at[1], at[2])
	if battery <= 0.0:
		# The game was closed after running out of charge, before waking up.
		patch_up_after_sleep()


# --- What damage does --------------------------------------------------------

func legs_broken() -> bool:
	return parts[&"legs"].health <= 0.0


func speed_factor() -> float:
	return 0.22 if legs_broken() else lerpf(0.4, 1.0, health(&"legs"))


func jump_factor() -> float:
	return 0.0 if legs_broken() else lerpf(0.35, 1.0, health(&"legs"))


func drain_factor() -> float:
	return lerpf(2.0, 1.0, health(&"internals"))


func damage_taken() -> float:
	return lerpf(1.75, 1.0, health(&"hull"))


func has_faults() -> bool:
	return health(&"internals") < 0.5


## What the part's condition means for the player right now.
func effect_of(id: StringName) -> String:
	if parts[id].health >= 99.5:
		return "Working normally."
	match id:
		&"legs":
			if legs_broken():
				return "Cannot stand. The robot drags itself along the floor."
			return "%d%% slower, jumps %d%% lower, braces worse." % [
					roundi((1.0 - speed_factor()) * 100), roundi((1.0 - jump_factor()) * 100)]
		&"tail":
			if is_cable_cut():
				return "Cut through. No charging, throwing or swinging until the plug is spliced back on. Costs %d scrap." % SPLICE_COST
			var worn := "Charges %d%% slower." % roundi((1.0 - charge_factor()) * 100)
			if cable_lost > 0.0:
				worn += " Spliced: %d cm shorter until fully repaired." % roundi(cable_lost * 10.0)
			return worn + " Frayed: swinging and winching can snap it." if is_frayed() else worn
		&"optics":
			return "Vision is %s." % ("failing" if health(id) < 0.3 else "cracked and glitching" if health(id) < 0.7 else "slightly distorted")
		&"internals":
			var text := "Battery drains %d%% faster." % roundi((drain_factor() - 1.0) * 100)
			return text + " Movement cuts out at random." if has_faults() else text
		&"hull":
			return "Other parts take %d%% more damage." % roundi((damage_taken() - 1.0) * 100)
	return "Damaged."
