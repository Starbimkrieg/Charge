class_name CameraRig
extends Node3D
## Free third-person camera. Its horizon follows the player's `up`, so walls feel like floors.

const MOUSE_SPEED := 0.0025
const STICK_SPEED := 2.8
const DISTANCE := 4.6
const AIM_DISTANCE := 2.5

var player: Player
var yaw := 0.0
var pitch := -0.25

var _frame := Basis.IDENTITY
var _focus := Vector3.ZERO
var _distance := DISTANCE
var _aim := 0.0
var _shake := 0.0
var _ready_to_follow := false

@onready var lens: Camera3D = $Camera3D


func _ready() -> void:
	top_level = true


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var speed := MOUSE_SPEED * lerpf(1.0, 0.6, _aim)
		yaw -= event.screen_relative.x * speed
		_tilt(-event.screen_relative.y * speed)


func face(direction: Vector3) -> void:
	yaw = atan2(-direction.x, -direction.z)


func shake(amount: float) -> void:
	_shake = maxf(_shake, amount)


func flat_forward() -> Vector3:
	return -(_frame * Basis(Vector3.UP, yaw)).z


## What the middle of the screen is pointing at.
func aim_point(reach: float) -> Vector3:
	var from := lens.global_position
	var dir := -lens.global_basis.z
	# Skip anything between the camera and the robot.
	var start := from + dir * maxf(0.0, (player.attach_point() - from).dot(dir))
	var to := from + dir * (reach + _distance)
	var q := PhysicsRayQueryParameters3D.create(start, to, Tail.WORLD | Tail.PROPS)
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	return hit.position if hit else to


func _tilt(amount: float) -> void:
	pitch = clampf(pitch + amount, -1.35, 1.25)


func _process(delta: float) -> void:
	if player == null:
		return
	var look := Input.get_vector("look_left", "look_right", "look_up", "look_down")
	yaw -= look.x * STICK_SPEED * delta
	_tilt(-look.y * STICK_SPEED * delta)

	# Roll the horizon smoothly when the player's idea of "up" changes.
	var tilt := Quaternion(_frame.y, player.up) if _frame.y.dot(player.up) > -0.999 \
			else Quaternion(_frame.x, PI)
	_frame = (Basis(Quaternion.IDENTITY.slerp(tilt, 1.0 - exp(-7.0 * delta))) * _frame).orthonormalized()

	_aim = move_toward(_aim, 1.0 if player.aiming else 0.0, delta * 6.0)
	var aim := smoothstep(0.0, 1.0, _aim)
	var target := player.global_position + player.up * lerpf(0.95, 1.25, aim)
	_focus = _focus.lerp(target, 1.0 - exp(-18.0 * delta)) if _ready_to_follow else target
	_ready_to_follow = true

	var view := _frame * Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, pitch)
	var pivot := _sweep(_focus, _focus + view.x * 0.65 * aim)
	var want := lerpf(DISTANCE, AIM_DISTANCE, aim)
	var free := _sweep(pivot, pivot + view.z * want).distance_to(pivot)
	# Snap in so walls never cover the view, ease back out.
	_distance = free if free < _distance else lerpf(_distance, free, 1.0 - exp(-6.0 * delta))
	lens.global_basis = view
	lens.global_position = pivot + view.z * _distance
	lens.fov = lerpf(70.0, 58.0, aim)

	_shake = move_toward(_shake, 0.0, delta * 1.8)
	var jolt := _shake * _shake * 0.25
	lens.global_position += view * Vector3(randf_range(-jolt, jolt), randf_range(-jolt, jolt), 0)


func _sweep(from: Vector3, to: Vector3) -> Vector3:
	if from.is_equal_approx(to):
		return to
	var q := PhysicsShapeQueryParameters3D.new()
	var ball := SphereShape3D.new()
	ball.radius = 0.16
	q.shape = ball
	q.transform.origin = from
	q.motion = to - from
	q.collision_mask = Tail.WORLD
	return from + q.motion * get_world_3d().direct_space_state.cast_motion(q)[0]
