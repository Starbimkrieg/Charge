class_name RobotVisual
extends Node3D
## Greybox robot made of simple shapes. Will be replaced by a proper model later.

const BODY := Color(0.72, 0.7, 0.64)
const DARK := Color(0.2, 0.2, 0.22)
const MAGNET := Color(0.45, 0.8, 1.0)
const GLOW := Color(1.0, 0.72, 0.35)
## What its light turns into when the battery is nearly empty.
const EMBER := Color(1.0, 0.36, 0.12)
## Lights on its back, where the camera can see them. Each one stands for an equal share of the battery.
const CELLS := 4
const BEAM_TILT := -0.12

var player: Player

var _body: Node3D
var _legs: Array[Node3D] = []
var _arms: Array[Node3D] = []
var _eyes: StandardMaterial3D
var _soles: Array[MeshInstance3D] = []
var _sole_glow: StandardMaterial3D
var _lamp: OmniLight3D
var _beam: SpotLight3D
var _cells: Array[StandardMaterial3D] = []
var _walk := 0.0
var _squash := 0.0
var _tumbling := false
var _spin_axis := Vector3.RIGHT
var _spin := 0.0
var _flicker := 0.0


func _ready() -> void:
	_body = Node3D.new()
	add_child(_body)
	_part(_body, Vector3(0.42, 0.36, 0.34), Vector3(0, 0.45, 0), BODY)
	_part(_body, Vector3(0.5, 0.3, 0.4), Vector3(0, 0.8, 0), BODY)
	_part(_body, Vector3(0.42, 0.18, 0.04), Vector3(0, 0.81, -0.2), DARK)
	_eyes = StandardMaterial3D.new()
	_eyes.albedo_color = GLOW
	_eyes.emission_enabled = true
	_eyes.emission = GLOW
	for x in [-0.1, 0.1]:
		_part(_body, Vector3(0.08, 0.09, 0.03), Vector3(x, 0.81, -0.215), GLOW).material_override = _eyes
	for x in [-0.12, 0.12]:
		_legs.append(_limb(Vector3(x, 0.28, 0), Vector3(0.12, 0.28, 0.14)))
	# Only there once magnetic feet are fitted. They light up while they hold.
	_sole_glow = StandardMaterial3D.new()
	_sole_glow.albedo_color = MAGNET
	_sole_glow.emission_enabled = true
	_sole_glow.emission = MAGNET
	for leg in _legs:
		var sole := _part(leg, Vector3(0.17, 0.05, 0.22), Vector3(0, -0.255, -0.02), MAGNET)
		sole.material_override = _sole_glow
		_soles.append(sole)
	for x in [-0.27, 0.27]:
		_arms.append(_limb(Vector3(x, 0.58, 0), Vector3(0.09, 0.38, 0.1)))
	_lamp = OmniLight3D.new()
	_lamp.light_color = GLOW
	_lamp.position = Vector3(0, 1.0, -0.6)
	add_child(_lamp)
	# The head lamp sits on the body, so it swings around when the robot tumbles.
	_beam = SpotLight3D.new()
	_beam.spot_angle = 42.0
	_beam.spot_angle_attenuation = 0.7
	_beam.spot_attenuation = 0.8
	_beam.shadow_enabled = true
	_beam.position = Vector3(0, 0.84, -0.26)
	_beam.rotation.x = BEAM_TILT
	_body.add_child(_beam)
	for i in CELLS:
		var cell := _part(_body, Vector3(0.3, 0.045, 0.02), Vector3(0, 0.33 + i * 0.075, 0.175), DARK)
		var mat: StandardMaterial3D = cell.material_override
		mat.emission_enabled = true
		_cells.append(mat)


func squash(amount: float) -> void:
	_squash = maxf(_squash, amount)


func flicker() -> void:
	_flicker = 0.45


## Call after the player's `up` jumps to a new surface, so the robot rolls over instead of snapping.
func roll_from(was: Transform3D) -> void:
	global_transform = was


func start_tumble(speed: Vector3) -> void:
	_tumbling = true
	_spin = clampf(speed.length() * 0.9, 2.0, 14.0)
	var local := player.global_basis.inverse() * speed
	_spin_axis = Vector3.UP.cross(local).normalized() if absf(local.x) + absf(local.z) > 0.2 else Vector3.RIGHT


func stop_tumble() -> void:
	_tumbling = false


func _process(delta: float) -> void:
	if player == null:
		return
	_animate_lights()
	transform = transform.interpolate_with(Transform3D.IDENTITY, 1.0 - exp(-16.0 * delta))
	for sole in _soles:
		sole.visible = player.stats.has_upgrade(&"magnetic_feet")
	_sole_glow.emission_energy_multiplier = 3.0 if player.gripping else 0.25
	_squash = move_toward(_squash, 0.0, delta * 1.6)
	_body.scale = Vector3(1.0 + _squash * 0.4, 1.0 - _squash, 1.0 + _squash * 0.4)

	if _tumbling:
		if not player.is_on_floor() or player.velocity.length() > 1.0:
			_body.basis = Basis(_spin_axis, _spin * delta) * _body.basis.orthonormalized()
		else:
			var flop := Basis(Vector3.RIGHT, PI * 0.5)
			_body.basis = _body.basis.orthonormalized().slerp(flop, 1.0 - exp(-8.0 * delta))
		_body.position = _body.position.lerp(Vector3.UP * 0.2, 1.0 - exp(-10.0 * delta))
		for limb in _legs + _arms:
			limb.rotation.x = sin(Time.get_ticks_msec() * 0.01 + limb.position.x * 20.0) * 0.5
		return

	# With broken legs it lies on its front and drags itself by the arms.
	var crawling := player.stats.legs_broken() and player.is_on_floor()
	var pose := Basis(Vector3.RIGHT, -1.25) if crawling else Basis.IDENTITY
	_body.position = _body.position.lerp(Vector3(0, 0.18, 0.45) if crawling else Vector3.ZERO, 1.0 - exp(-14.0 * delta))
	var upright := _body.basis.orthonormalized().slerp(pose, 1.0 - exp(-12.0 * delta))
	_body.basis = upright.scaled(_body.scale)
	# Lying on its front, it lifts the lamp to keep looking ahead.
	_beam.rotation.x = lerp_angle(_beam.rotation.x, 1.15 if crawling else BEAM_TILT, 1.0 - exp(-12.0 * delta))

	var flat := player.velocity - player.up * player.velocity.dot(player.up)
	var moving := clampf(flat.length() / Player.WALK_SPEED, 0.0, 1.0)
	var grounded := player.is_on_floor()
	_walk += delta * (5.0 + 11.0 * moving)
	for i in 2:
		var side := 1.0 if i == 0 else -1.0
		var leg := sin(_walk) * 0.8 * moving * side if grounded else 0.25 * side
		if crawling:
			leg = 0.0
		elif player.is_falling_hard() and player.braced:
			leg = -0.5
		_legs[i].rotation.x = lerp_angle(_legs[i].rotation.x, leg, 1.0 - exp(-20.0 * delta))
		var arm := -leg * 0.7
		var tail := player.tail
		if tail.state == Tail.State.CARRIED or player.mode == Player.Mode.SLAMMING:
			arm = PI * 0.94
		elif crawling:
			arm = PI * 0.8 + sin(_walk * 0.6) * 0.5 * side * moving * 4.0
		elif tail.is_anchored() and not grounded and (tail.taut or tail.winching):
			arm = PI * 0.72
		_arms[i].rotation.x = lerp_angle(_arms[i].rotation.x, arm, 1.0 - exp(-22.0 * delta))


## How brightly it shines, from 0 to 1. Light means power: this follows the battery and nothing else.
func power_level() -> float:
	return 0.0 if player.mode == Player.Mode.ASLEEP else lerpf(0.1, 1.0, player.stats.battery_ratio())


func _animate_lights() -> void:
	var charge := player.stats.battery_ratio()
	var level := power_level()
	var time := Time.get_ticks_msec() * 0.001
	# Nearly empty, it falters now and then. Kept slow and uneven: a fast strobe is hard on the eyes.
	if charge < 0.2 and sin(time * 2.3) + sin(time * 3.7) > 1.3:
		level *= 0.45
	_flicker = maxf(_flicker - get_process_delta_time(), 0.0)
	if _flicker > 0.0 and fmod(_flicker, 0.12) > 0.05:
		level = 0.0
	var color := EMBER.lerp(GLOW, smoothstep(0.0, 0.5, charge))
	_eyes.emission = color
	_eyes.emission_energy_multiplier = level * 4.0
	_lamp.light_color = color
	_lamp.light_energy = level * 1.1
	_lamp.omni_range = lerpf(3.5, 7.0, level)
	# The beam gets shorter as well as dimmer, so the dark closes in.
	_beam.light_color = color
	_beam.light_energy = level * 5.0
	_beam.spot_range = lerpf(5.0, 20.0, level)
	for i in CELLS:
		_cells[i].emission = color
		_cells[i].emission_energy_multiplier = clampf(charge * CELLS - i, 0.0, 1.0) * 2.5 if level > 0.0 else 0.0


func _limb(at: Vector3, size: Vector3) -> Node3D:
	var joint := Node3D.new()
	joint.position = at
	_body.add_child(joint)
	_part(joint, size, Vector3(0, -size.y * 0.5, 0), DARK)
	return joint


func _part(parent: Node3D, size: Vector3, at: Vector3, color: Color) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	node.mesh = box
	node.position = at
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.7
	node.material_override = mat
	parent.add_child(node)
	return node
