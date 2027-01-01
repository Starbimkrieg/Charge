class_name UpgradePickup
extends Area3D
## An upgrade lying in the level. Walk into it to fit it. Gone if the robot already has it.

const GLOW := Color(1.0, 0.72, 0.35)

@export var id := &"magnetic_feet"

var _model := Node3D.new()
var _stats: PlayerState


func _ready() -> void:
	collision_layer = 0
	collision_mask = 4
	var shape := CollisionShape3D.new()
	var ball := SphereShape3D.new()
	ball.radius = 0.6
	shape.shape = ball
	shape.position.y = 0.6
	add_child(shape)
	_build()
	body_entered.connect(_on_touched)


func _process(_delta: float) -> void:
	var time := Time.get_ticks_msec() * 0.001
	_model.position.y = 0.65 + sin(time * 2.0) * 0.08
	_model.rotation.y = time * 1.2
	if _stats == null:
		# The player makes its own copy of the stats when it is ready, so look it up late.
		var player := get_tree().get_first_node_in_group("player") as Player
		if player:
			_stats = player.stats
	elif _stats.has_upgrade(id):
		queue_free()


func _on_touched(body: Node3D) -> void:
	if body is Player:
		body.stats.unlock(id)
		Sfx.play("upgrade")
		queue_free()


func _build() -> void:
	# A pair of chrome soles.
	add_child(_model)
	for x in [-0.16, 0.16]:
		_box(Vector3(0.24, 0.1, 0.42), Vector3(x, 0, 0), true)
		_box(Vector3(0.16, 0.16, 0.2), Vector3(x, 0.12, 0.06), false)
	var light := OmniLight3D.new()
	light.light_color = GLOW
	light.light_energy = 2.5
	light.omni_range = 8.0
	light.shadow_enabled = true
	light.position.y = 0.9
	add_child(light)


func _box(size: Vector3, at: Vector3, chrome: bool) -> void:
	var node := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	node.mesh = mesh
	node.position = at
	if chrome:
		node.material_override = GreyBlock.chrome_material(Color(0.8, 0.82, 0.85))
	else:
		var mat := StandardMaterial3D.new()
		mat.albedo_color = GLOW
		mat.emission_enabled = true
		mat.emission = GLOW
		mat.emission_energy_multiplier = 2.5
		node.material_override = mat
	_model.add_child(node)
