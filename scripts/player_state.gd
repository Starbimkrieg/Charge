class_name PlayerState
extends Resource
## Everything about the robot that is not movement code. Tune the tail here.

signal depleted
signal part_hurt(part: BodyPart, amount: float)
signal upgrade_unlocked(id: StringName)
## Carries the new total.
signal scrap_changed(amount: int)

## Broken legs and tail are patched up to this much when the robot wakes at a socket.
const WAKE_MINIMUM := 30.0
const WAKE_BATTERY := 5.0
## Health that one piece of scrap repairs. Guess, needs playtesting: a ruined part costs 25.
const SCRAP_HEALTH := 4.0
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

@export_group("")
## Ids of the upgrades the robot has. They are described in upgrade.gd.
@export var upgrades: Array[StringName] = []

var parts := {
	&"optics": BodyPart.new(&"optics", "Optics", "Eyes and visor.", "Impacts, sparks", {&"impact": 1.0, &"shock": 1.0}),
	&"hull": BodyPart.new(&"hull", "Hull", "The outer shell. Everything inside relies on it.", "Falls, molten metal, heat", {&"impact": 1.0, &"heat": 1.0}),
	&"internals": BodyPart.new(&"internals", "Internals", "Boards, wiring and motors.", "Hard falls, bad landings", {&"impact": 1.0, &"shock": 1.0}),
	&"battery": BodyPart.new(&"battery", "Battery", "Health, stamina and fuel in one box.", "Overcharging, stray wires", {&"shock": 1.0}),
	&"legs": BodyPart.new(&"legs", "Legs", "They take the hit when the robot can brace.", "Falls, crushing", {&"impact": 1.0}),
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


func hurt(id: StringName, amount: float, kind: StringName, what: String) -> float:
	# A ruined hull protects nothing behind it.
	var exposed := damage_taken() if id != &"hull" else 1.0
	var dealt: float = parts[id].hurt(amount * exposed, kind, what)
	if dealt > 0.0:
		part_hurt.emit(parts[id], dealt)
	return dealt


func patch_up_after_sleep() -> void:
	battery = WAKE_BATTERY
	for id in [&"legs", &"tail"]:
		parts[id].health = maxf(parts[id].health, WAKE_MINIMUM)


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
	return {"battery": battery, "scrap": scrap, "upgrades": upgrades.duplicate(), "parts": body, "grown": grown}


## Sets everything quietly: no signals, because nothing new happened.
func load_state(state: Dictionary) -> void:
	for stat in GROWABLE:
		set(stat, _starting[stat] + state.grown.get(stat, 0.0))
	battery = clampf(state.battery, 0.0, max_battery)
	scrap = maxi(int(state.scrap), 0)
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
		&"optics":
			return "Vision is %s." % ("failing" if health(id) < 0.3 else "cracked and glitching" if health(id) < 0.7 else "slightly distorted")
		&"internals":
			var text := "Battery drains %d%% faster." % roundi((drain_factor() - 1.0) * 100)
			return text + " Movement cuts out at random." if has_faults() else text
		&"hull":
			return "Other parts take %d%% more damage." % roundi((damage_taken() - 1.0) * 100)
	return "Damaged."
