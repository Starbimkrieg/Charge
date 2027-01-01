@tool
class_name FusePickup
extends Node3D
## A fuse to walk over and pick up. It brings one dead socket back to life, and it never refills.

const REACH := 1.0


func _ready() -> void:
	_build()
	if not Engine.is_editor_hint():
		add_to_group("saved")


func _physics_process(_dt: float) -> void:
	if Engine.is_editor_hint() or not visible:
		return
	var player := get_tree().get_first_node_in_group("player") as Player
	if player and player.mode not in [Player.Mode.ASLEEP, Player.Mode.FLYING] \
			and player.attach_point().distance_to(global_position + global_basis.y * 0.2) < REACH:
		visible = false
		player.stats.add_fuse()
		Sfx.play("catch")


func save_state() -> Dictionary:
	return {"here": visible}


func load_state(state: Dictionary) -> void:
	visible = state.get("here", true)


## A glass tube with copper caps. It has no power, so it does not glow.
func _build() -> void:
	_tube(0.13, 0.5, 0.0, Color(0.6, 0.72, 0.7))
	for x in [-0.27, 0.27]:
		_tube(0.16, 0.16, x, Color(0.72, 0.4, 0.2))


func _tube(radius: float, length: float, x: float, color: Color) -> void:
	var node := MeshInstance3D.new()
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	mesh.height = length
	node.mesh = mesh
	node.rotation.z = PI / 2.0
	node.position = Vector3(x, 0.17, 0)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.35
	node.material_override = mat
	add_child(node)
