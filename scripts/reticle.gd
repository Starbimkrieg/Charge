class_name Reticle
extends Node3D
## Draws the throw arc and shows whether the plug will catch where it lands.

const DOTS := 26
const GOOD := Color(0.35, 1.0, 0.55)
const BAD := Color(1.0, 0.4, 0.3)

@export var player: Player

var result := ""

var _dots := MultiMeshInstance3D.new()
var _ring := MeshInstance3D.new()
var _mat := StandardMaterial3D.new()


func _ready() -> void:
	_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_mat.no_depth_test = true
	var ball := SphereMesh.new()
	ball.radius = 0.035
	ball.height = 0.07
	ball.radial_segments = 8
	ball.rings = 4
	var many := MultiMesh.new()
	many.transform_format = MultiMesh.TRANSFORM_3D
	many.mesh = ball
	many.instance_count = DOTS
	_dots.multimesh = many
	_dots.material_override = _mat
	_dots.custom_aabb = AABB(Vector3.ONE * -500, Vector3.ONE * 1000)
	add_child(_dots)
	var torus := TorusMesh.new()
	torus.inner_radius = 0.2
	torus.outer_radius = 0.26
	_ring.mesh = torus
	_ring.material_override = _mat
	add_child(_ring)


func _physics_process(dt: float) -> void:
	visible = player.aiming
	result = ""
	if not visible:
		return
	var guess := player.tail.predict(player.aim_target, dt)
	result = guess.result
	_mat.albedo_color = GOOD if result == "catches" else BAD
	var arc: PackedVector3Array = guess.arc
	for i in DOTS:
		var at := arc[int(float(i + 1) / DOTS * (arc.size() - 1))]
		_dots.multimesh.set_instance_transform(i, Transform3D(Basis.IDENTITY, at))
	_ring.visible = not guess.hit.is_empty()
	if _ring.visible:
		var n: Vector3 = guess.hit.normal
		var side := n.cross(Vector3.UP if absf(n.y) < 0.9 else Vector3.RIGHT).normalized()
		_ring.global_transform = Transform3D(Basis(side, n, side.cross(n)), guess.hit.position + n * 0.03)
