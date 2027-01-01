@tool
class_name ChargePort
extends Socket
## A socket that works the other way round: plugging in gives the player's charge away.

signal filled(player: Player)

## Charge needed before whatever is behind the port wakes up. First guess, not balanced.
@export var needed := 40.0

var received := 0.0


func _ready() -> void:
	gives_power = false
	# Light means power, and this has none to give.
	_contacts = Color(0.08, 0.08, 0.09)
	_contact_glow = 0.0
	super()


func _process(delta: float) -> void:
	super(delta)
	# No power of its own: it only glows with what it has been given.
	_light.light_energy = ratio() * 1.2 + _surge * 2.0


func ratio() -> float:
	return clampf(received / needed, 0.0, 1.0)


func is_full() -> bool:
	return received >= needed


func exchange(player: Player, dt: float) -> void:
	if is_full():
		return
	var amount := minf(minf(charge_rate * dt, needed - received), player.stats.battery)
	if amount <= 0.0:
		return
	received += amount
	player.stats.spend(amount)
	if is_full():
		filled.emit(player)


func plug_prompt() -> String:
	return "Left click to give it your charge"


func plugged_prompt() -> String:
	return "Giving charge away: %d%%.  E to stop" % roundi(ratio() * 100.0)
