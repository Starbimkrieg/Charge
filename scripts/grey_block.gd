@tool
class_name GreyBlock
extends StaticBody3D
## A plain box for blocking out rooms. Resize it with `size`, not with scale.

enum Hook {
	EDGES, ## The plug only catches near the top edge.
	ALWAYS, ## Bars, handles and rails: catches anywhere.
	NEVER, ## Too smooth to hook.
}

@export var size := Vector3.ONE:
	set(v):
		size = v
		_rebuild()
@export var color := Color(0.3, 0.32, 0.35):
	set(v):
		color = v
		_rebuild()
@export var hook := Hook.EDGES
## Surface tag that upgrades and damage will query: plain, chrome, rust, hot, wet, live_wire.
@export var surface := &"plain":
	set(v):
		surface = v
		_rebuild()
@export var glow := 0.0:
	set(v):
		glow = v
		_rebuild()

var _mesh: MeshInstance3D
var _shape: CollisionShape3D


func _ready() -> void:
	_rebuild()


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
	mat.roughness = 0.9
	if glow > 0.0:
		mat.emission_enabled = true
		mat.emission = color
		mat.emission_energy_multiplier = glow
	_mesh.material_override = chrome_material(color) if is_magnetic() else mat


## Whether magnetic feet can grip it. Only chrome: rust and dull metal give no grip.
func is_magnetic() -> bool:
	return surface == &"chrome"


static func chrome_material(tint: Color) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://scripts/chrome.gdshader")
	mat.set_shader_parameter("tint", tint)
	return mat
