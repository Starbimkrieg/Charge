class_name Player
extends CharacterBody3D
## Robot movement. Everything is measured against `up`, never world Y, so walking on
## walls and ceilings (magnetic feet) needs no rewrite. The origin is at the feet.

signal landed(report: Dictionary)
signal slept
signal woke

enum Mode { NORMAL, SLAMMING, MANTLING, TUMBLING, ASLEEP, FLYING }

const MASS := 5.0
const GRAVITY := 24.0
const WALK_SPEED := 5.0
const CARRY_SPEED := 3.2
const JUMP_SPEED := 8.6
const CARRY_JUMP_SPEED := 6.0
const SOCKET_RANGE := 2.4
## Hopping off a wall: how fast, and how long before the magnets can grip again.
const LET_GO_SPEED := 5.0
const REGRIP_DELAY := 0.35
## Testing mode only.
const FLY_SPEED := 10.0

## Drops up to this height are free. A standing jump is about 1.6, so jumping never hurts.
const SAFE_FALL := 2.0
## Falls higher than this knock the robot over, with and without bracing.
const TUMBLE_BRACED := 8.3
const TUMBLE_UNBRACED := 3.0
## Damage per unit fallen past the safe height.
const FALL_DAMAGE := 4.0
## How much worse a landing is without the legs out in front.
const UNBRACED_MULTIPLIER := 2.2

@export var stats: PlayerState
@export var start_socket: Socket

var up := Vector3.UP
var facing := Vector3.FORWARD
var mode := Mode.NORMAL
var aiming := false
## False while falling with the plug in hand: the legs are not ready for the landing.
var braced := true
var last_landing := {}
## The socket in use, or the last one used.
var socket: Socket
## The last socket that gave power. The robot wakes up here.
var home_socket: Socket
var aim_target := Vector3.ZERO
## Set while a menu has the mouse. The world keeps running.
var hands_off := false
## True while magnetic feet hold the robot to something, so `up` may not be world up.
var gripping := false

var _airborne := false
var _fault := 0.0
var _next_fault := 8.0
var _regrip := 0.0
## Fell asleep on a wall, so the drop still has to do its damage.
var _dropping := false
var _timer := 0.0
var _from := Vector3.ZERO
var _to := Vector3.ZERO
var _head_from := Vector3.ZERO

@onready var tail: Tail = $Tail
@onready var camera: CameraRig = $CameraRig
@onready var robot: RobotVisual = $Robot


func _ready() -> void:
	add_to_group("player")
	stats = stats.duplicate() if stats else PlayerState.new()
	stats.begin()
	stats.depleted.connect(_fall_asleep)
	tail.player = self
	tail.stats = stats
	camera.player = self
	robot.player = self
	floor_snap_length = 0.15
	if start_socket:
		start_at(start_socket)
		_plug_in.call_deferred()


func start_at(where: Socket) -> void:
	socket = where
	facing = -socket.global_basis.z
	global_position = socket.stand_point(up)
	camera.face(facing.rotated(up, 0.7))


# --- Points on the body ------------------------------------------------------

func attach_point() -> Vector3:
	return global_position + up * 0.5


func cable_root() -> Vector3:
	return global_position + up * 0.35 - facing * 0.24


func hand_point() -> Vector3:
	return global_position + up * (0.75 if stats.legs_broken() else 1.3)


## The part that touches whatever the robot is on: its feet, or its belly when it is down.
func contact_part() -> StringName:
	return &"hull" if stats.legs_broken() or mode == Mode.TUMBLING else &"legs"


func is_charging() -> bool:
	return tail.state == Tail.State.PLUGGED and socket.gives_power


## Falling fast enough to get hurt, so it is time to brace.
func is_falling_hard() -> bool:
	return not is_on_floor() and -velocity.dot(up) > sqrt(2.0 * GRAVITY * SAFE_FALL)


## Where both hands grip the cable while hanging or pulling.
func grip_point() -> Vector3:
	return global_position + up * 0.95 + facing * 0.3


# --- Main loop ---------------------------------------------------------------

func _physics_process(dt: float) -> void:
	if Input.is_action_just_pressed("testing_mode"):
		_set_flying(mode != Mode.FLYING)
	_align()
	if tail.state == Tail.State.PLUGGED:
		socket.exchange(self, dt)
	if not is_charging() and mode not in [Mode.ASLEEP, Mode.FLYING]:
		stats.spend(stats.idle_drain * stats.drain_factor() * dt)
	_run_faults(dt)
	aiming = mode == Mode.NORMAL and tail.state == Tail.State.CARRIED and not hands_off \
			and Input.is_action_pressed("aim")
	aim_target = camera.aim_point(stats.usable_cable())
	match mode:
		Mode.NORMAL:
			if not hands_off:
				_read_buttons()
			if mode == Mode.NORMAL:
				_move(dt)
			else:
				tail.after_move(dt)
		Mode.SLAMMING:
			_slam(dt)
		Mode.MANTLING:
			_mantle(dt)
		Mode.TUMBLING, Mode.ASLEEP:
			_tumble(dt)
		Mode.FLYING:
			_fly(dt)


## Bad internals make the controls cut out for a moment now and then.
func _run_faults(dt: float) -> void:
	_fault = maxf(_fault - dt, 0.0)
	if not stats.has_faults() or mode != Mode.NORMAL:
		return
	_next_fault -= dt
	if _next_fault <= 0.0:
		_next_fault = randf_range(5.0, 13.0)
		_fault = 0.4
		robot.flicker()
		Sfx.play("zap")


func _read_buttons() -> void:
	if Input.is_action_just_pressed("plug"):
		match tail.state:
			Tail.State.CARRIED:
				if is_on_floor():
					tail.stow()
			Tail.State.HOOKED:
				if tail.jaws:
					tail.tug()
				else:
					tail.release()
			Tail.State.PLUGGED:
				unplug()
			Tail.State.STOWED, Tail.State.LOOSE:
				if is_on_floor() and tail.can_pick_up():
					tail.lift()
				elif tail.state == Tail.State.LOOSE:
					tail.release()
			Tail.State.CUT:
				if tail.splice_problem() == "":
					tail.splice()
	if Input.is_action_just_pressed("fire") and tail.state == Tail.State.CARRIED:
		var near := nearby_socket()
		if near and not aiming:
			_start_slam(near)
		else:
			_face(aim_target - global_position)
			tail.throw_at(aim_target)


func wish_direction() -> Vector3:
	if _fault > 0.0:
		return Vector3.ZERO
	var stick := Input.get_vector("move_left", "move_right", "move_back", "move_forward")
	# The camera is still rolling for a moment after `up` changes, so flatten it.
	var forward := camera.flat_forward().slide(up).normalized()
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
		var speed := (CARRY_SPEED if carrying else WALK_SPEED) * (0.6 if aiming else 1.0) * stats.speed_factor()
		flat = flat.move_toward(wish * speed, 42.0 * dt)
	elif wish != Vector3.ZERO:
		var speed := maxf(flat.length(), WALK_SPEED)
		flat = (flat + wish * 14.0 * dt).limit_length(speed)
	velocity = flat + up * rise

	floor_snap_length = 0.15
	if Input.is_action_just_pressed("jump"):
		if gripping:
			_let_go(up * LET_GO_SPEED)
		elif grounded and not stats.legs_broken():
			floor_snap_length = 0.0
			velocity += up * ((CARRY_JUMP_SPEED if carrying else JUMP_SPEED) * sqrt(stats.jump_factor()) - rise)
			Sfx.play("release")
		elif tail.state == Tail.State.HOOKED and not tail.jaws:
			# Let go mid-swing, with a small kick so a good release feels good.
			tail.release()
			velocity += up * 3.0

	tail.before_move(dt, Input.is_action_pressed("fire") and not hands_off, Input.is_action_pressed("let_out"))
	if tail.taut and velocity.dot(up) > 0.2:
		floor_snap_length = 0.0

	if aiming:
		_face(aim_target - global_position)
	elif wish.length() > 0.1:
		facing = facing.slerp(wish.normalized(), 1.0 - exp(-14.0 * dt)).normalized() \
				if facing.dot(wish.normalized()) > -0.98 else facing.rotated(up, 0.3)

	var before := velocity
	move_and_slide()
	_push_props(before, wish)
	_update_grip(dt, wish)
	tail.after_move(dt)
	_check_landing(before)
	if mode == Mode.NORMAL and not gripping:
		_try_mantle(wish)


func _push_props(before: Vector3, wish: Vector3) -> void:
	for i in get_slide_collision_count():
		var hit := get_slide_collision(i)
		var body := hit.get_collider() as RigidBody3D
		if body == null:
			continue
		var n := hit.get_normal()
		var impulse := minf(maxf(0.0, -before.dot(n)), 5.0) * 0.12
		if body.mass < MASS:
			# Small things get shoved along at a walking pace.
			var pace := maxf(0.0, -wish.dot(n)) * 2.4 * stats.speed_factor()
			impulse = maxf(impulse, (pace + body.linear_velocity.dot(n)) * body.mass)
		body.apply_impulse(-n * impulse, (hit.get_position() - body.global_position) * 0.3)


# --- Magnetic feet -----------------------------------------------------------

func can_grip() -> bool:
	return stats.has_upgrade(&"magnetic_feet") and not stats.legs_broken() and stats.battery > 0.0


func _update_grip(dt: float, wish: Vector3) -> void:
	_regrip = maxf(_regrip - dt, 0.0)
	if gripping:
		if not can_grip():
			_let_go(Vector3.ZERO)
			return
		stats.spend(Upgrade.all[&"magnetic_feet"].cost * dt)
		if mode != Mode.NORMAL:
			return # That was the last of the charge.
	elif not can_grip() or _regrip > 0.0 or tail.winching:
		return
	if _step_onto_wall(wish) or not gripping:
		return
	var under := tail._ray(attach_point(), attach_point() - up * 0.75, Tail.WORLD)
	if _holds(under):
		if under.normal.dot(up) < 0.999:
			_stand_on(under) # Follow curves.
	elif under.is_empty() and _step_around_edge():
		pass
	else:
		_let_go(Vector3.ZERO)


## Whether the robot can stay on this surface: chrome at any angle, or any ordinary floor.
func _holds(hit: Dictionary) -> bool:
	if hit.is_empty():
		return false
	return hit.normal.y > 0.7 or (hit.collider is GreyBlock and hit.collider.is_magnetic())


## Walking into something chrome, or from a chrome wall back onto a floor.
func _step_onto_wall(wish: Vector3) -> bool:
	for i in get_slide_collision_count():
		var n := get_slide_collision(i).get_normal()
		if absf(n.dot(up)) > 0.5 or wish.dot(-n) < 0.3:
			continue
		var hit := tail._ray(attach_point(), attach_point() - n * 0.8, Tail.WORLD)
		if _holds(hit) and _stand_on(hit):
			return true
	return false


## Over an outside corner, such as from the front of a fridge onto its top.
func _step_around_edge() -> bool:
	var ahead := velocity.slide(up)
	if ahead.length() < 0.1:
		ahead = facing
	ahead = ahead.normalized()
	var below := global_position - up * 0.1
	var hit := tail._ray(below + ahead * 0.15, below - ahead * 0.5, Tail.WORLD)
	return _holds(hit) and _stand_on(hit)


## Makes the surface at `hit` the new "down". False if the robot does not fit there.
func _stand_on(hit: Dictionary) -> bool:
	var n: Vector3 = hit.normal
	var turn := Quaternion(up, n) if up.dot(n) > -0.999 else Quaternion(facing, PI)
	var room := PhysicsShapeQueryParameters3D.new()
	room.shape = $Shape.shape
	room.transform = Transform3D(Basis(turn) * global_basis, hit.position + n * 0.56)
	room.collision_mask = Tail.WORLD
	if not get_world_3d().direct_space_state.intersect_shape(room, 1).is_empty():
		return false
	var was := robot.global_transform
	var corner := up.dot(n) < 0.9
	# Walking carries on around the corner. A fall just slides along the wall.
	velocity = turn * velocity.slide(up) if is_on_floor() else velocity.slide(n)
	facing = turn * facing
	up = n
	global_position = hit.position + n * 0.02
	_align()
	gripping = n.y <= 0.7
	if gripping:
		braced = true
	if corner:
		robot.roll_from(was)
		Sfx.play("magnet")
	return true


func _let_go(push: Vector3) -> void:
	if not gripping:
		return
	var was := robot.global_transform
	var middle := attach_point()
	gripping = false
	_regrip = REGRIP_DELAY
	# Turn around the middle of the body, so the robot does not end up inside the wall.
	up = Vector3.UP
	global_position = middle - up * 0.5
	velocity += push
	_airborne = false
	_align()
	robot.roll_from(was)
	Sfx.play("release")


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
				var amount := (bump - 9.0) * 3.0
				stats.hurt(&"hull", amount * 0.6, &"impact", "Hit a wall")
				stats.hurt(&"optics", amount * 0.4, &"impact", "Hit a wall")
				_start_tumble()
	_airborne = not grounded


func _land(speed: float) -> void:
	# Judge by height: twice the drop, twice the trouble.
	var height := speed * speed / (2.0 * GRAVITY)
	var past_safe := maxf(0.0, height - SAFE_FALL)
	var tumbled := height > (TUMBLE_BRACED if braced else TUMBLE_UNBRACED)
	var severity := 0.0
	if past_safe > 0.0:
		severity = past_safe * FALL_DAMAGE
		if braced:
			# Bad legs soak up less, and pass the rest on.
			severity *= 1.0 + (1.0 - stats.health(&"legs")) * 0.8
		else:
			severity *= UNBRACED_MULTIPLIER
		var what := "Fell %d cm, %s" % [roundi(height * 10.0), "braced" if braced else "not braced"]
		var spread := {&"legs": 0.7, &"internals": 0.15, &"hull": 0.15} if braced \
				else {&"hull": 0.4, &"internals": 0.3, &"optics": 0.2, &"legs": 0.1}
		for id in spread:
			stats.hurt(id, severity * spread[id], &"impact", what)
		Sfx.play("thud")
		camera.shake(clampf(severity / 40.0, 0.15, 0.7))
	robot.squash(clampf(height * 0.06, 0.0, 0.6))
	last_landing = {"height": height, "braced": braced, "severity": severity, "tumbled": tumbled}
	if severity > 0.0:
		landed.emit(last_landing)
	if tumbled:
		velocity += up * speed * 0.22
		_start_tumble()
	braced = true


func _start_tumble() -> void:
	if mode == Mode.ASLEEP:
		return
	_let_go(Vector3.ZERO)
	mode = Mode.TUMBLING
	_timer = 0.0
	if tail.state == Tail.State.CARRIED:
		tail.drop()
	robot.start_tumble(velocity)


## Something knocked the robot off its feet. It loses its grip on everything, sockets included.
func knock_over(push: Vector3) -> void:
	if mode == Mode.ASLEEP:
		return
	if tail.is_anchored():
		tail.release()
	_start_tumble()
	velocity = push
	robot.start_tumble(push)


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
		if _dropping and is_on_floor():
			_dropping = false
			_land(maxf(0.0, -before.dot(up)))
		_timer += dt
		if _timer > 3.0:
			wake_at_socket()
	elif (is_on_floor() and velocity.length() < 0.6) or (tail.taut and not is_on_floor()):
		_timer += dt
		if _timer > 0.55:
			mode = Mode.NORMAL
			_airborne = not is_on_floor()
			robot.stop_tumble()


# --- Testing mode ------------------------------------------------------------

## Repairs everything and lets the robot fly, for trying things out. It can still be hurt.
func _set_flying(on: bool) -> void:
	velocity = Vector3.ZERO
	if not on:
		mode = Mode.NORMAL
		_airborne = false # Any fall is measured from here.
		return
	_let_go(Vector3.ZERO)
	if tail.state == Tail.State.CARRIED:
		tail.stow()
	elif tail.state != Tail.State.STOWED:
		tail.release()
	robot.stop_tumble()
	_dropping = false
	_fault = 0.0
	mode = Mode.FLYING
	stats.repair_fully()
	Sfx.play("repair")


func _fly(dt: float) -> void:
	var wish := Vector3.ZERO
	if not hands_off:
		wish = wish_direction()
		if wish.length() > 0.1:
			_face(wish)
		wish += up * Input.get_axis("fly_down", "jump")
	velocity = velocity.move_toward(wish * FLY_SPEED, 60.0 * dt)
	floor_snap_length = 0.0
	tail.before_move(dt, false, false)
	move_and_slide()
	tail.after_move(dt)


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
		if tail.state == Tail.State.HOOKED and tail.path.length() < 2.0:
			tail.release()


# --- Repair ------------------------------------------------------------------

## Why a part cannot be repaired right now, or nothing if it can.
func repair_problem(id: StringName) -> String:
	if stats.repair_cost(id) == 0:
		return "Nothing to repair"
	if id == &"tail" and stats.is_cable_cut():
		return "Cut. Stand by the plug and press E to splice it"
	if stats.parts[id].health <= 0.0 and not is_charging():
		return "Broken. Plug into a socket to repair it"
	if stats.scrap == 0:
		return "No scrap"
	if mode != Mode.NORMAL or not is_on_floor() or velocity.length() > 0.5:
		return "Stand still to repair"
	return ""


# --- Sockets and sleep -------------------------------------------------------

func nearby_socket() -> Socket:
	var best: Socket
	var best_dist := SOCKET_RANGE
	for s: Socket in get_tree().get_nodes_in_group("sockets"):
		var dist := s.global_position.distance_to(attach_point())
		if dist < best_dist and (attach_point() - s.global_position).dot(s.global_basis.z) > 0.0:
			best = s
			best_dist = dist
	# The slam only works standing upright, so not from a wall.
	return best if is_on_floor() and not gripping else null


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
	if tail.state == Tail.State.CUT:
		mode = Mode.NORMAL
		return
	tail.head_pos = overhead.lerp(socket.plug_point(), pow(clampf((t - 0.6) / 0.4, 0.0, 1.0), 3.0))
	if t >= 1.0:
		_plug_in()


func _plug_in() -> void:
	mode = Mode.NORMAL
	_airborne = false
	if socket.gives_power and (socket.is_refuge or home_socket == null):
		home_socket = socket
	if stats.is_cable_cut():
		# A save from right after the cable was cut.
		tail.resume_cut()
		return
	tail.plug_into(socket)
	socket.surge()
	camera.shake(0.45)
	robot.squash(0.25)
	Sfx.play("clunk")
	Sfx.play("zap")


## Up close the robot pulls the plug out by hand. Further away it yanks the cable.
func unplug() -> void:
	if tail.path.length() < 1.7 and is_on_floor():
		tail.lift()
		Sfx.play("release")
	else:
		tail.release()


func _fall_asleep() -> void:
	if mode == Mode.ASLEEP:
		return
	if tail.state == Tail.State.CARRIED:
		tail.drop()
	if gripping:
		_let_go(Vector3.ZERO)
		_dropping = true
		braced = false
	mode = Mode.ASLEEP
	_timer = 0.0
	robot.start_tumble(Vector3.ZERO)
	Sfx.play("sleep")
	slept.emit()


func wake_at_socket() -> void:
	if home_socket == null:
		get_tree().reload_current_scene()
		return
	socket = home_socket
	velocity = Vector3.ZERO
	global_position = socket.stand_point(up)
	facing = -socket.global_basis.z
	stats.patch_up_after_sleep()
	braced = true
	_airborne = false
	robot.stop_tumble()
	camera.face(facing.rotated(up, 0.7))
	_align()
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
