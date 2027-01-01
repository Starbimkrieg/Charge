@tool
class_name Prop
extends RigidBody3D
## A loose box the plug can hook and drag.

@export var size := Vector3.ONE * 0.5:
	set(v):
		size = v
		_rebuild()
@export var color := Color(0.8, 0.8, 0.78):
	set(v):
		color = v
		_rebuild()

## Seconds before a block that was eaten turns up again where it started.
const RETURN_TIME := 45.0
const RETURN_DISTANCE := 8.0

var _home := Transform3D.IDENTITY
var _gone := 0.0
var _layers := 0
var _mesh: MeshInstance3D
var _shape: CollisionShape3D


func _ready() -> void:
	_rebuild()
	_home = global_transform
	set_physics_process(false)


## Something has eaten it. Another one appears in its old place later, when nobody is near.
func be_eaten() -> void:
	visible = false
	freeze = true
	_layers = collision_layer
	collision_layer = 0
	_gone = RETURN_TIME
	set_physics_process(true)


func _physics_process(dt: float) -> void:
	_gone -= dt
	var player := get_tree().get_first_node_in_group("player") as Player
	if _gone > 0.0 or (player and player.global_position.distance_to(_home.origin) < RETURN_DISTANCE):
		return
	global_transform = _home
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	collision_layer = _layers
	freeze = false
	visible = true
	set_physics_process(false)


func _rebuild() -> void:
	if not is_inside_tree():
		return
	if _mesh == null:
		_mesh = MeshInstance3D.new()
		_mesh.mesh = BoxMesh.new()
		add_child(_mesh)
		_shape = CollisionShape3D.new()
		_shape.shape = BoxShape3D.new()
		add_child(_shape)
	(_mesh.mesh as BoxMesh).size = size
	(_shape.shape as BoxShape3D).size = size
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.8
	_mesh.material_override = mat
