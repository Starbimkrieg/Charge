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

static var _grime_texture: NoiseTexture2D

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
	mat.albedo_texture = _grime()
	mat.uv1_triplanar = true
	mat.uv1_world_triplanar = true
	mat.uv1_scale = Vector3.ONE * 0.06
	if glow > 0.0:
		mat.emission_enabled = true
		mat.emission = color
		mat.emission_energy_multiplier = glow
	_mesh.material_override = chrome_material(color) if is_magnetic() else mat


## Whether magnetic feet can grip it. Only chrome: rust and dull metal give no grip.
func is_magnetic() -> bool:
	return surface == &"chrome"


## Stains that run on from block to block. One picture, shared by all of them.
static func _grime() -> Texture2D:
	if _grime_texture == null:
		var noise := FastNoiseLite.new()
		noise.frequency = 0.012
		noise.fractal_octaves = 5
		noise.fractal_gain = 0.6
		var shades := Gradient.new()
		shades.set_color(0, Color(0.74, 0.72, 0.68))
		shades.set_color(1, Color.WHITE)
		shades.set_offset(0, 0.2)
		shades.set_offset(1, 0.65)
		_grime_texture = NoiseTexture2D.new()
		_grime_texture.seamless = true
		_grime_texture.generate_mipmaps = true
		_grime_texture.noise = noise
		_grime_texture.color_ramp = shades
	return _grime_texture


static func chrome_material(tint: Color) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://scripts/chrome.gdshader")
	mat.set_shader_parameter("tint", tint)
	return mat
