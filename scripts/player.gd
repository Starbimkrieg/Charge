class_name Player
extends CharacterBody3D
## Robot movement. Everything is measured against `up`, never world Y, so walking on
## walls and ceilings (magnetic feet) needs no rewrite. The origin is at the feet.

signal landed(report: Dictionary)
signal slept
signal woke

enum Mode { NORMAL, SLAMMING, PLUGGED, MANTLING, TUMBLING, ASLEEP }

const MASS := 5.0
const GRAVITY := 24.0
const WALK_SPEED := 5.0
const CARRY_SPEED := 3.2
const JUMP_SPEED := 8.6
const CARRY_JUMP_SPEED := 6.0
const SOCKET_RANGE := 2.4

## Landing speeds, in units per second.
const SOFT_LANDING := 11.0
const TUMBLE_BRACED := 20.0
const TUMBLE_UNBRACED := 11.0
## How much worse a landing is without the legs out in front.
const UNBRACED_MULTIPLIER := 1.8

@export var stats: PlayerState
@export var start_socket: Socket

var up := Vector3.UP
var facing := Vector3.FORWARD
var mode := Mode.NORMAL
var aiming := false
## False while falling with the plug in hand: the legs are not ready for the landing.
var braced := true
var last_landing := {}
var socket: Socket
var aim_target := Vector3.ZERO

var _airborne := false
var _timer := 0.0
var _from := Vector3.ZERO
var _to := Vector3.ZERO
var _head_from := Vector3.ZERO

@onready var tail: Tail = $Tail
@onready var camera: CameraRig = $CameraRig
@onready var robot: RobotVisual = $Robot


func _ready() -> void:
	stats = stats.duplicate() if stats else PlayerState.new()
	stats.depleted.connect(_fall_asleep)
	tail.player = self
	tail.stats = stats
	camera.player = self
	robot.player = self
	floor_snap_length = 0.15
	socket = start_socket
	if socket:
		facing = -socket.global_basis.z
		global_position = socket.stand_point(up)
		camera.face(facing.rotated(up, 0.7))
		_plug_in.call_deferred()


# --- Points on the body ------------------------------------------------------

func attach_point() -> Vector3:
	return global_position + up * 0.5


func cable_root() -> Vector3:
	return global_position + up * 0.35 - facing * 0.24


func hand_point() -> Vector3:
	return global_position + up * 1.3


## Where both hands grip the cable while hanging or pulling.
func grip_point() -> Vector3:
	return global_position + up * 0.95 + facing * 0.3


# --- Main loop ---------------------------------------------------------------

func _physics_process(dt: float) -> void:
	_align()
	if mode == Mode.PLUGGED:
		stats.charge(socket.charge_rate * dt)
	elif mode != Mode.ASLEEP:
		stats.spend(stats.idle_drain * dt)
	aiming = mode == Mode.NORMAL and tail.state == Tail.State.CARRIED and Input.is_action_pressed("aim")
	aim_target = camera.aim_point(stats.cable_length)
	match mode:
		Mode.NORMAL:
			_read_buttons()
			if mode == Mode.NORMAL:
				_move(dt)
			else:
				tail.after_move(dt)
		Mode.PLUGGED:
			velocity = Vector3.ZERO
			tail.after_move(dt)
			if Input.is_action_just_pressed("plug") or Input.is_action_just_pressed("jump"):
				unplug()
		Mode.SLAMMING:
			_slam(dt)
		Mode.MANTLING:
			_mantle(dt)
		Mode.TUMBLING, Mode.ASLEEP:
			_tumble(dt)


func _read_buttons() -> void:
	if Input.is_action_just_pressed("plug"):
		match tail.state:
			Tail.State.CARRIED:
				if is_on_floor():
					tail.stow()
			Tail.State.HOOKED:
				tail.release()
			Tail.State.STOWED, Tail.State.LOOSE:
				if is_on_floor() and tail.can_pick_up():
					tail.lift()
				elif tail.state == Tail.State.LOOSE:
					tail.release()
	if Input.is_action_just_pressed("fire") and tail.state == Tail.State.CARRIED:
		var near := nearby_socket()
		if near and not aiming:
			_start_slam(near)
		else:
			_face(aim_target - global_position)
			tail.throw_at(aim_target)


func wish_direction() -> Vector3:
	var stick := Input.get_vector("move_left", "move_right", "move_back", "move_forward")
	var forward := camera.flat_forward()
	return (forward.cross(up) * stick.x + forward * stick.y).limit_length(1.0)


func _move(dt: float) -> void:
	var grounded := is_on_floor()
	var wish := wish_direction()
	var carrying := tail.state == Tail.State.CARRIED
	var swinging := tail.taut and not grounded
	var dragged := tail.winching and not tail._pulls_body()

	velocity -= up * GRAVITY * dt
	var rise := velocity.dot(up)
	var flat := velocity - up * rise
	if swinging or dragged:
		# Pump the swing. Only add speed the player could plausibly build up.
		if flat.dot(wish) < 12.0:
			flat += wish * 9.0 * dt
	elif grounded:
		var speed := (CARRY_SPEED if carrying else WALK_SPEED) * (0.6 if aiming else 1.0)
		flat = flat.move_toward(wish * speed, 42.0 * dt)
	elif wish != Vector3.ZERO:
		var speed := maxf(flat.length(), WALK_SPEED)
		flat = (flat + wish * 14.0 * dt).limit_length(speed)
	velocity = flat + up * rise

	floor_snap_length = 0.15
	if Input.is_action_just_pressed("jump"):
		if grounded:
			floor_snap_length = 0.0
			velocity += up * ((CARRY_JUMP_SPEED if carrying else JUMP_SPEED) - rise)
			Sfx.play("release")
		elif tail.state == Tail.State.HOOKED:
			# Let go mid-swing, with a small kick so a good release feels good.
			tail.release()
			velocity += up * 3.0

	tail.before_move(dt, Input.is_action_pressed("fire"), Input.is_action_pressed("let_out"))
	if tail.taut and velocity.dot(up) > 0.2:
		floor_snap_length = 0.0

	if aiming:
		_face(aim_target - global_position)
	elif wish.length() > 0.1:
		facing = facing.slerp(wish.normalized(), 1.0 - exp(-14.0 * dt)).normalized() \
				if facing.dot(wish.normalized()) > -0.98 else facing.rotated(up, 0.3)

	var before := velocity
	move_and_slide()
	_push_props(before)
	tail.after_move(dt)
	_check_landing(before)
	if mode == Mode.NORMAL:
		_try_mantle(wish)


func _push_props(before: Vector3) -> void:
	for i in get_slide_collision_count():
		var hit := get_slide_collision(i)
		var body := hit.get_collider() as RigidBody3D
		if body:
			var push := maxf(0.0, -before.dot(hit.get_normal()))
			body.apply_impulse(-hit.get_normal() * minf(push, 5.0) * 0.12, hit.get_position() - body.global_position)


# --- Falling -----------------------------------------------------------------

func on_tail_caught() -> void:
	# The cable has the robot now, so the legs are free again.
	braced = true


func _check_landing(before: Vector3) -> void:
	var grounded := is_on_floor()
	if grounded and _airborne:
		_land(maxf(0.0, -before.dot(up)))
	elif not grounded:
		if not _airborne:
			braced = tail.state != Tail.State.CARRIED
		if is_on_wall() and not tail.winching:
			var bump := maxf(0.0, -before.dot(get_wall_normal()))
			if bump > 12.0:
				braced = false
				_start_tumble()
	_airborne = not grounded


func _land(speed: float) -> void:
	var limit := TUMBLE_BRACED if braced else TUMBLE_UNBRACED
	var severity := maxf(0.0, speed - SOFT_LANDING * (1.0 if braced else 0.6)) \
			* (1.0 if braced else UNBRACED_MULTIPLIER)
	last_landing = {"speed": speed, "braced": braced, "severity": severity, "tumbled": speed > limit}
	if speed > 5.0:
		Sfx.play("thud")
		robot.squash(clampf(speed / 24.0, 0.1, 0.6))
		landed.emit(last_landing)
	if severity > 0.0:
		camera.shake(clampf(severity / 30.0, 0.1, 0.7))
	if speed > limit:
		velocity += up * speed * 0.22
		_start_tumble()
	braced = true


func _start_tumble() -> void:
	if mode == Mode.ASLEEP:
		return
	mode = Mode.TUMBLING
	_timer = 0.0
	if tail.state == Tail.State.CARRIED:
		tail.drop()
	robot.start_tumble(velocity)


func _tumble(dt: float) -> void:
	# Stand-in for the real ragdoll: no control until the robot settles.
	velocity -= up * GRAVITY * dt
	if is_on_floor():
		var rise := velocity.dot(up)
		velocity = (velocity - up * rise).move_toward(Vector3.ZERO, 9.0 * dt) + up * rise
	tail.before_move(dt, false, false)
	var before := velocity
	move_and_slide()
	if is_on_wall() and before.dot(get_wall_normal()) < -3.0:
		velocity = before.bounce(get_wall_normal()) * 0.35
	tail.after_move(dt)
	if mode == Mode.ASLEEP:
		_timer += dt
		if _timer > 3.0:
			wake_at_socket()
	elif (is_on_floor() and velocity.length() < 0.6) or (tail.taut and not is_on_floor()):
		_timer += dt
		if _timer > 0.55:
			mode = Mode.NORMAL
			_airborne = not is_on_floor()
			robot.stop_tumble()


# --- Climbing over ledges ----------------------------------------------------

func _try_mantle(wish: Vector3) -> void:
	if is_on_floor():
		return
	var toward := wish
	if tail.pulling:
		# Climb on to whatever the hook bit into.
		toward = tail.head_dir
		if absf(toward.dot(up)) > 0.7:
			toward = tail.head_pos - attach_point()
	toward -= up * toward.dot(up)
	if toward.length() < 0.05:
		return
	toward = toward.normalized()
	var space := get_world_3d().direct_space_state
	var wall := PhysicsRayQueryParameters3D.create(global_position + up * 0.3, global_position + up * 0.3 + toward * 0.65, Tail.WORLD)
	var wall_hit := space.intersect_ray(wall)
	if wall_hit.is_empty() or absf(wall_hit.normal.dot(up)) > 0.4:
		return
	var over: Vector3 = global_position + up * 1.45 - wall_hit.normal * (global_position + up * 0.3 - wall_hit.position).dot(wall_hit.normal)
	over -= wall_hit.normal * 0.4
	var ledge := space.intersect_ray(PhysicsRayQueryParameters3D.create(over, over - up * 1.35, Tail.WORLD))
	if ledge.is_empty() or ledge.normal.dot(up) < 0.7:
		return
	var room := PhysicsShapeQueryParameters3D.new()
	room.shape = $Shape.shape
	room.transform = Transform3D(global_basis, ledge.position + up * 0.56)
	room.collision_mask = Tail.WORLD
	if not space.intersect_shape(room, 1).is_empty():
		return
	mode = Mode.MANTLING
	_timer = 0.0
	_from = global_position
	_to = ledge.position + up * 0.03
	_face(-wall_hit.normal)
	braced = true


func _mantle(dt: float) -> void:
	_timer += dt / 0.32
	var t := minf(_timer, 1.0)
	var rise := up * (_to - _from).dot(up)
	var climb := smoothstep(0.0, 0.7, t)
	var step_in := smoothstep(0.5, 1.0, t)
	global_position = _from + rise * climb + (_to - _from - rise) * step_in
	velocity = Vector3.ZERO
	tail.before_move(dt, false, false)
	velocity = Vector3.ZERO
	tail.after_move(dt)
	if t >= 1.0:
		global_position = _to
		mode = Mode.NORMAL
		_airborne = false
		if tail.state == Tail.State.HOOKED and tail.path_length(attach_point()) < 2.0:
			tail.release()


# --- Sockets and sleep -------------------------------------------------------

func nearby_socket() -> Socket:
	var best: Socket
	var best_dist := SOCKET_RANGE
	for s: Socket in get_tree().get_nodes_in_group("sockets"):
		var dist := s.global_position.distance_to(attach_point())
		if dist < best_dist and (attach_point() - s.global_position).dot(s.global_basis.z) > 0.0:
			best = s
			best_dist = dist
	return best if is_on_floor() else null


func _start_slam(target: Socket) -> void:
	socket = target
	mode = Mode.SLAMMING
	_timer = 0.0
	_from = global_position
	_to = socket.stand_point(up)
	_head_from = hand_point() - _from


func _slam(dt: float) -> void:
	_timer += dt / 0.42
	var t := minf(_timer, 1.0)
	global_position = _from.lerp(_to, smoothstep(0.0, 0.55, t))
	facing = facing.slerp(-socket.global_basis.z, 1.0 - exp(-20.0 * dt)).normalized()
	# Wind up overhead, then bring it down hard.
	var overhead := global_position + _head_from + up * 0.15 * sin(t * PI) + socket.global_basis.z * 0.2 * t
	tail.after_move(dt)
	tail.head_pos = overhead.lerp(socket.plug_point(), pow(clampf((t - 0.6) / 0.4, 0.0, 1.0), 3.0))
	if t >= 1.0:
		_plug_in()


func _plug_in() -> void:
	mode = Mode.PLUGGED
	tail.plug_into(socket)
	socket.surge()
	camera.shake(0.45)
	robot.squash(0.25)
	Sfx.play("clunk")
	Sfx.play("zap")


func unplug() -> void:
	mode = Mode.NORMAL
	tail.lift()
	_airborne = false
	Sfx.play("release")


func _fall_asleep() -> void:
	if mode == Mode.ASLEEP:
		return
	if tail.state == Tail.State.CARRIED:
		tail.drop()
	mode = Mode.ASLEEP
	_timer = 0.0
	robot.start_tumble(Vector3.ZERO)
	Sfx.play("sleep")
	slept.emit()


func wake_at_socket() -> void:
	if socket == null:
		get_tree().reload_current_scene()
		return
	velocity = Vector3.ZERO
	global_position = socket.stand_point(up)
	facing = -socket.global_basis.z
	stats.battery = 5.0
	braced = true
	_airborne = false
	robot.stop_tumble()
	camera.face(facing.rotated(up, 0.7))
	_plug_in()
	tail.reset_cable()
	woke.emit()


# --- Orientation -------------------------------------------------------------

func _face(direction: Vector3) -> void:
	direction -= up * direction.dot(up)
	if direction.length() > 0.05:
		facing = direction.normalized()


func _align() -> void:
	up_direction = up
	facing -= up * facing.dot(up)
	if facing.length() < 0.01:
		facing = up.cross(Vector3.RIGHT if absf(up.x) < 0.9 else Vector3.BACK)
	facing = facing.normalized()
	global_basis = Basis.looking_at(facing, up)
