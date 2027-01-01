@tool
class_name Socket
extends Node3D
## A live wall socket. Its local +Z points out of the wall.

const WARM := Color(1.0, 0.62, 0.25)

@export var charge_rate := 14.0

## False for ports that take charge instead. Those never become the respawn point.
var gives_power := true
## False for sockets the robot should not wake up at, such as one that is being guarded.
var is_refuge := true

var _contacts := WARM
var _contact_glow := 4.0

var _light: OmniLight3D
var _contact_materials: Array[StandardMaterial3D] = []
var _surge := 0.0


func _ready() -> void:
	add_to_group("sockets")
	_add_box(Vector3(0.9, 1.1, 0.06), Vector3.ZERO, Color(0.42, 0.4, 0.36), 0.0)
	for x in [-0.15, 0.15]:
		_contact_materials.append(_add_box(Vector3(0.09, 0.3, 0.02), Vector3(x, 0, 0.035), _contacts, _contact_glow))
	_light = OmniLight3D.new()
	_light.light_color = WARM
	# The brightest thing in a dark room, so it can be found from far away.
	_light.omni_range = 13.0
	_light.omni_attenuation = 1.2
	_light.shadow_enabled = true
	_light.position = Vector3(0, 0, 1.1)
	add_child(_light)


func _process(delta: float) -> void:
	_surge = move_toward(_surge, 0.0, delta * 5.0)
	# A slow hum, so it looks alive next to everything that is not.
	_light.light_energy = 2.6 + sin(Time.get_ticks_msec() * 0.0018) * 0.25 + _surge * 3.0


func surge() -> void:
	_surge = 2.0


## Runs every tick while the player is plugged in.
func exchange(player: Player, dt: float) -> void:
	player.stats.charge(charge_rate * player.stats.charge_factor() * dt)


func plug_prompt() -> String:
	return "Left click to plug in"


func plugged_prompt() -> String:
	return "Charging.  E to unplug"


## Where the plug head sits when plugged in.
func plug_point() -> Vector3:
	return global_position + global_basis.z * 0.16


## Where the player's feet go while charging.
func stand_point(up: Vector3) -> Vector3:
	return global_position + global_basis.z * 0.75 - up * 0.75


func _add_box(size: Vector3, at: Vector3, color: Color, emission: float) -> StandardMaterial3D:
	var box := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	box.mesh = mesh
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	if emission > 0.0:
		mat.emission_enabled = true
		mat.emission = color
		mat.emission_energy_multiplier = emission
	box.material_override = mat
	box.position = at
	add_child(box)
	return mat
