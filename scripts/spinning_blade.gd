@tool
class_name SpinningBlade
extends Node3D
## The look of a toothed disc that never stops turning. It spins around its local X.

@export var radius := 0.7
@export var turns_per_second := 2.5


func _ready() -> void:
	var steel := StandardMaterial3D.new()
	steel.albedo_color = Color(0.5, 0.52, 0.55)
	steel.metallic = 0.5
	steel.roughness = 0.45
	var disc := MeshInstance3D.new()
	var round_mesh := CylinderMesh.new()
	round_mesh.top_radius = radius * 0.92
	round_mesh.bottom_radius = radius * 0.92
	round_mesh.height = 0.06
	disc.mesh = round_mesh
	disc.rotation.z = PI * 0.5
	disc.material_override = steel
	add_child(disc)
	for i in 16:
		var tooth := MeshInstance3D.new()
		var mesh := PrismMesh.new()
		mesh.size = Vector3(0.22, 0.16, 0.05)
		mesh.left_to_right = 0.0
		tooth.mesh = mesh
		tooth.material_override = steel
		var turn := Basis(Vector3.RIGHT, TAU * i / 16.0)
		tooth.transform = Transform3D(turn * Basis(Vector3.UP, PI * 0.5), turn * Vector3(0, radius * 0.95, 0))
		add_child(tooth)


func _process(delta: float) -> void:
	if not Engine.is_editor_hint():
		rotate_object_local(Vector3.RIGHT, TAU * turns_per_second * delta)
