class_name Tail
extends Node3D
## The charger tail: plug head, cable length, wrapping around corners, and pull.
## The player calls before_move() and after_move() around its own movement.

enum State {
	STOWED, ## Reeled in, dragging behind the robot.
	CARRIED, ## Held overhead with both hands.
	FLYING, ## Thrown.
	LOOSE, ## Missed or released; lying around at the end of the cable.
	HOOKED, ## Caught on something.
	PLUGGED, ## In a socket.
}

const WORLD := 1
const PROPS := 2
const HEAD_RADIUS := 0.14
const GRAVITY := 24.0
const STOWED_LENGTH := 1.7
const CARRIED_LENGTH := 3.2
const PICKUP_RANGE := 1.3
const AUTO_REEL_SPEED := 20.0
const LET_OUT_SPEED := 6.0
const MIN_LENGTH := 0.65

var player: Player
var stats: PlayerState
var state := State.STOWED
var head_pos := Vector3.ZERO
var head_vel := Vector3.ZERO
var head_dir := Vector3.DOWN
## How much cable is currently spooled out.
var length := STOWED_LENGTH
## Corners the cable is wrapped around, ordered from the head to the player.
var bends: Array[Vector3] = []
var taut := false
var winching := false
## True while hooked with the pull button held, even if the winch has nothing left to give.
var pulling := false
var hook_body: Node3D
var last_result := ""
## How much more the winch can pull in before it reaches its limit.
var retract_left := 0.0

var _hook_local := Vector3.ZERO
var _auto_reel := false
var _fire_released := false
var _last_clear := Vector3.ZERO
var _cable: Cable
var _head: Node3D


func _ready() -> void:
	top_level = true
	global_transform = Transform3D.IDENTITY
	_cable = Cable.new()
	add_child(_cable)
	_head = _build_head()
	add_child(_head)


func is_out() -> bool:
	return state in [State.FLYING, State.LOOSE, State.HOOKED]


# --- Actions -----------------------------------------------------------------

func lift() -> void:
	_set_state(State.CARRIED)


func stow() -> void:
	_set_state(State.STOWED)


func can_pick_up() -> bool:
	return state == State.STOWED or (state == State.LOOSE \
			and head_pos.distance_to(player.attach_point()) < PICKUP_RANGE)


func plug_into(socket: Socket) -> void:
	_set_state(State.PLUGGED)
	head_pos = socket.plug_point()
	head_dir = -socket.global_basis.z


## Lets go of whatever the plug is on or near and winds it home.
func release() -> void:
	if state == State.HOOKED:
		Sfx.play("release")
	hook_body = null
	_set_state(State.LOOSE)
	_auto_reel = true


## Drops the plug out of the robot's hands.
func drop() -> void:
	_set_state(State.LOOSE)
	head_vel = player.velocity
	length = CARRIED_LENGTH


func throw_at(target: Vector3) -> void:
	var from := throw_origin()
	_set_state(State.FLYING)
	# The click that throws must end before a new one can pull.
	_fire_released = false
	head_pos = from
	head_vel = launch_velocity(from, target)
	length = stats.cable_length
	_last_clear = player.attach_point()
	last_result = ""
	Sfx.play("throw")


func _set_state(to: State) -> void:
	state = to
	bends.clear()
	_auto_reel = false
	winching = false
	taut = false
	_last_clear = player.attach_point()


# --- Aiming ------------------------------------------------------------------

func throw_origin() -> Vector3:
	var hand := player.hand_point()
	return hand if _clear(player.attach_point(), hand) else player.attach_point()


## Velocity that lands the head on `target`, or the longest throw that way if it is out of reach.
func launch_velocity(from: Vector3, target: Vector3) -> Vector3:
	var up := player.up
	var offset := target - from
	var h := offset.dot(up)
	var flat := offset - up * h
	var x := flat.length()
	var v := stats.throw_speed
	if x < 0.05:
		return up * v * signf(h if h != 0.0 else 1.0)
	var v2 := v * v
	var disc := v2 * v2 - GRAVITY * (GRAVITY * x * x + 2.0 * h * v2)
	var slope := (v2 - sqrt(disc)) / (GRAVITY * x) if disc >= 0.0 else v2 / (GRAVITY * x)
	return (flat / x + up * slope).normalized() * v


## Runs a throw without throwing. Uses the same steps as the real one, so the reticle never lies.
func predict(target: Vector3, dt: float) -> Dictionary:
	var pos := throw_origin()
	var vel := launch_velocity(pos, target)
	var arc := PackedVector3Array([pos])
	for i in 300:
		var s := _step_head(pos, vel, dt)
		pos = s.pos
		vel = s.vel
		arc.append(pos)
		if s.hit:
			var result := judge_catch(s.hit, vel)
			return {"arc": arc, "hit": s.hit, "pos": pos, "result": result}
		if pos.distance_to(player.attach_point()) > stats.cable_length:
			break
	return {"arc": arc, "hit": {}, "pos": pos, "result": "out of reach"}


func _step_head(pos: Vector3, vel: Vector3, dt: float) -> Dictionary:
	var g := -player.up * GRAVITY
	var move := vel * dt + g * dt * dt * 0.5
	var reach := move + move.normalized() * HEAD_RADIUS
	var hit := _ray(pos, pos + reach, WORLD | PROPS)
	if hit:
		return {"pos": hit.position + hit.normal * HEAD_RADIUS, "vel": vel, "hit": hit}
	return {"pos": pos + move, "vel": vel + g * dt, "hit": {}}


## "catches", or the reason it will bounce off.
func judge_catch(hit: Dictionary, vel: Vector3) -> String:
	var n: Vector3 = hit.normal
	var square := absf(vel.normalized().dot(n))
	var body: Object = hit.collider
	if body is RigidBody3D:
		return "catches" if square > 0.45 else "glancing"
	if body is GreyBlock:
		if body.hook == GreyBlock.Hook.NEVER:
			return "too smooth"
		if body.hook == GreyBlock.Hook.ALWAYS:
			return "catches" if square > 0.2 else "glancing"
	if not _near_edge(hit.position, n):
		return "nothing to grip"
	return "catches" if square > 0.3 else "glancing"


func _near_edge(at: Vector3, n: Vector3) -> bool:
	var up := player.up
	if n.dot(up) > 0.7:
		# On top of something: the lip has to be on the player's side.
		var back := player.attach_point() - at
		back = (back - up * back.dot(up)).normalized()
		return _ray(at + up * 0.1 + back * 0.5, at - up * 0.3 + back * 0.5, WORLD).is_empty()
	if absf(n.dot(up)) > 0.3:
		return false
	# On a side: there has to be a top just above it.
	var above := at + n * 0.05 + up * 0.5
	if _ray(above, above - n * 0.25, WORLD):
		return false
	var lip := _ray(above - n * 0.2, above - n * 0.2 - up * 0.65, WORLD)
	return not lip.is_empty() and lip.normal.dot(up) > 0.7


# --- Simulation --------------------------------------------------------------

func before_move(dt: float, pull: bool, let_out: bool) -> void:
	if not pull:
		_fire_released = true
	taut = false
	winching = false
	pulling = state == State.HOOKED and pull and _fire_released
	match state:
		State.FLYING:
			_fly(dt)
		State.LOOSE:
			_drift(dt, pull and _fire_released)
		State.HOOKED:
			_hold(dt, pull and _fire_released, let_out)


func after_move(dt: float) -> void:
	var attach := player.attach_point()
	if state == State.HOOKED:
		# Take up whatever stretch the movement step left behind.
		var over := path_length(attach) - length
		if over > 0.02 and not _pulls_body():
			player.move_and_collide((_last_anchor() - attach).normalized() * minf(over, 0.15))
			attach = player.attach_point()
	elif state == State.CARRIED:
		head_pos = player.hand_point()
		head_dir = player.facing
	_update_visuals(dt)


func _fly(dt: float) -> void:
	var s := _step_head(head_pos, head_vel, dt)
	head_pos = s.pos
	head_vel = s.vel
	head_dir = head_vel.normalized()
	_wrap(player.attach_point())
	if s.hit:
		last_result = judge_catch(s.hit, head_vel)
		if last_result == "catches":
			_catch(s.hit)
		else:
			_bounce(s.hit)
	elif head_pos.distance_to(player.attach_point()) > stats.cable_length:
		last_result = "out of reach"
		_miss()
		head_vel *= 0.15


func _catch(hit: Dictionary) -> void:
	var wraps := bends.duplicate()
	_set_state(State.HOOKED)
	bends.assign(wraps)
	hook_body = hit.collider
	_hook_local = hook_body.global_transform.affine_inverse() * head_pos
	head_dir = -hit.normal
	retract_left = stats.retract_range
	length = clampf(path_length(player.attach_point()) + 0.15, MIN_LENGTH, stats.cable_length)
	if hook_body is RigidBody3D:
		hook_body.apply_impulse(head_vel * 0.08, head_pos - hook_body.global_position)
	head_vel = Vector3.ZERO
	Sfx.play("catch")
	player.on_tail_caught()


func _bounce(hit: Dictionary) -> void:
	Sfx.play("bounce")
	_miss()
	head_vel = head_vel.bounce(hit.normal) * 0.35


func _miss() -> void:
	var wraps := bends.duplicate()
	_set_state(State.LOOSE)
	bends.assign(wraps)
	length = clampf(path_length(player.attach_point()) + 0.6, 1.0, stats.cable_length)


func _drift(dt: float, pull: bool) -> void:
	if pull:
		_auto_reel = true
	var attach := player.attach_point()
	if _auto_reel:
		length -= AUTO_REEL_SPEED * dt
		if path_length(attach) < 1.2 or length < 0.5:
			stow()
			return
	else:
		var s := _step_head(head_pos, head_vel, dt)
		head_pos = s.pos
		head_vel = s.vel
		if s.hit:
			if head_vel.length() > 3.0:
				Sfx.play("bounce")
			head_vel = head_vel.bounce(s.hit.normal) * 0.3
			if head_vel.length() < 1.0:
				head_vel = Vector3.ZERO
	_wrap(attach)
	# A loose head has little weight, so the cable drags it rather than the player.
	var over := path_length(attach) - length
	while over > 0.0:
		var toward := bends[0] if not bends.is_empty() else attach
		var gap := toward - head_pos
		var step := minf(over, gap.length())
		if not _auto_reel:
			var hit := _ray(head_pos, head_pos + gap.normalized() * (step + HEAD_RADIUS), WORLD)
			if hit:
				head_pos += (gap - hit.normal * gap.dot(hit.normal)).limit_length(step)
				break
		head_pos += gap.normalized() * step
		head_dir = -gap.normalized() if gap.length() > 0.01 else head_dir
		over -= step
		if not bends.is_empty() and head_pos.distance_to(bends[0]) < 0.05:
			bends.pop_front()
		elif step <= 0.0001 or bends.is_empty():
			break


func _hold(dt: float, pull: bool, let_out: bool) -> void:
	if not is_instance_valid(hook_body):
		release()
		return
	head_pos = hook_body.global_transform * _hook_local
	var attach := player.attach_point()
	_wrap(attach)
	var path := path_length(attach)
	if let_out:
		var more := minf(LET_OUT_SPEED * dt, stats.cable_length - length)
		length += more
		retract_left = minf(retract_left + more, stats.retract_range)
	elif pull:
		# The winch stalls instead of straining the cable.
		if retract_left > 0.0 and length > MIN_LENGTH and length > path - 0.5:
			var less := minf(stats.winch_speed * dt, length - MIN_LENGTH)
			length -= less
			if path >= length:
				winching = true
				retract_left -= less
				stats.spend(stats.winch_drain * dt)
	elif player.is_on_floor():
		# The spool follows the player around, then locks when they leave the ground.
		length = clampf(path + 0.15, MIN_LENGTH, stats.cable_length)

	taut = path >= length - 0.01
	if taut:
		_apply_tension(attach, path - length)


func _apply_tension(attach: Vector3, over: float) -> void:
	var dir := (_last_anchor() - attach).normalized()
	var player_give := 1.0 / (player.MASS * (4.0 if player.is_on_floor() else 1.0))
	var closing := player.velocity.dot(dir)
	var body_give := 0.0
	var body_dir := Vector3.ZERO
	var arm := Vector3.ZERO
	var body: RigidBody3D
	if hook_body is RigidBody3D:
		body = hook_body
		body_dir = ((bends[0] if not bends.is_empty() else attach) - head_pos).normalized()
		arm = head_pos - body.global_position
		body_give = 1.0 / body.mass
		closing += (body.linear_velocity + body.angular_velocity.cross(arm)).dot(body_dir)
	var need := clampf(over * 12.0, 0.0, 7.0) - closing
	if need <= 0.0:
		return
	var impulse := need / (player_give + body_give)
	player.velocity += dir * impulse * player_give
	if body:
		body.sleeping = false
		body.apply_impulse(body_dir * impulse * 0.5, arm)


## True when the hooked thing should come to the player instead of the other way round.
func _pulls_body() -> bool:
	return hook_body is RigidBody3D and hook_body.mass < player.MASS


# --- Wrapping ----------------------------------------------------------------

func path_length(attach: Vector3) -> float:
	var total := 0.0
	var at := head_pos
	for b in bends:
		total += at.distance_to(b)
		at = b
	return total + at.distance_to(attach)


func _last_anchor() -> Vector3:
	return head_pos if bends.is_empty() else bends.back()


func _wrap(attach: Vector3) -> void:
	while not bends.is_empty():
		var corner: Vector3 = bends.back()
		var beyond := head_pos if bends.size() == 1 else bends[-2]
		if _can_straighten(attach, corner, beyond):
			bends.pop_back()
		else:
			break
	for i in 4:
		var anchor := _last_anchor()
		if _clear(attach, anchor):
			_last_clear = attach
			return
		if bends.size() > 24 or not _clear(_last_clear, anchor):
			return
		# Find the moment the cable first touched something, and bend it there.
		var free := _last_clear
		var blocked := attach
		for k in 14:
			var mid := free.lerp(blocked, 0.5)
			if _clear(mid, anchor):
				free = mid
			else:
				blocked = mid
		var near := _ray(blocked, anchor, WORLD)
		var far := _ray(anchor, blocked, WORLD)
		if near.is_empty() or far.is_empty():
			return
		var at: Vector3 = far.position
		var out: Vector3 = near.normal + far.normal
		if out.length() < 0.2:
			out = Geometry3D.get_closest_point_to_segment(at, free, anchor) - at
		at += out.normalized() * 0.07
		if at.distance_to(anchor) < 0.03 or not _clear(at, anchor):
			return
		bends.append(at)
		_last_clear = free


func _can_straighten(attach: Vector3, corner: Vector3, beyond: Vector3) -> bool:
	for t in [0.0, 0.35, 0.7, 1.0]:
		if not _clear(attach, corner.lerp(beyond, t)):
			return false
	return true


func _clear(a: Vector3, b: Vector3) -> bool:
	var d := b - a
	if d.length() < 0.1:
		return true
	var inset := d.normalized() * 0.03
	return _ray(a + inset, b - inset, WORLD).is_empty()


func _ray(a: Vector3, b: Vector3, mask: int) -> Dictionary:
	var q := PhysicsRayQueryParameters3D.create(a, b, mask)
	return get_world_3d().direct_space_state.intersect_ray(q)


# --- Visuals -----------------------------------------------------------------

func _update_visuals(dt: float) -> void:
	var path := PackedVector3Array([player.cable_root()])
	for i in range(bends.size() - 1, -1, -1):
		path.append(bends[i])
	path.append(head_pos)
	if state == State.HOOKED and taut:
		path.insert(1, player.grip_point())
	var g := -player.up * GRAVITY
	match state:
		State.STOWED:
			_cable.simulate(PackedVector3Array([path[0]]), STOWED_LENGTH, g, true, dt)
			var end := _cable.points[Cable.COUNT - 1]
			head_dir = (end - _cable.points[Cable.COUNT - 4]).normalized()
			head_pos = end
		State.CARRIED, State.PLUGGED:
			_cable.simulate(path, CARRIED_LENGTH, g, false, dt)
		State.FLYING:
			_cable.simulate(path, path_length(path[0]) * 1.1, g, false, dt)
		State.HOOKED when taut:
			_cable.simulate(path, 0.0, g, false, dt)
		_:
			_cable.simulate(path, maxf(length, 0.5), g, false, dt)
	_head.global_position = head_pos
	if head_dir.length_squared() > 0.5:
		var side := Vector3.UP if absf(head_dir.y) < 0.95 else Vector3.RIGHT
		var want := Basis.looking_at(head_dir, side)
		_head.global_basis = _head.global_basis.orthonormalized().slerp(want, 1.0 - exp(-25.0 * dt))


## Call after teleporting, so the cable does not whip across the room.
func reset_cable() -> void:
	_cable.reset(player.cable_root(), head_pos)


func _build_head() -> Node3D:
	var root := Node3D.new()
	var body := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(0.34, 0.24, 0.3)
	body.mesh = box
	var dark := StandardMaterial3D.new()
	dark.albedo_color = Color(0.16, 0.15, 0.15)
	body.material_override = dark
	root.add_child(body)
	var metal := StandardMaterial3D.new()
	metal.albedo_color = Color(0.9, 0.75, 0.45)
	metal.metallic = 0.8
	metal.roughness = 0.3
	for x in [-0.08, 0.08]:
		var prong := MeshInstance3D.new()
		var m := BoxMesh.new()
		m.size = Vector3(0.05, 0.12, 0.2)
		prong.mesh = m
		prong.position = Vector3(x, 0, -0.24)
		prong.material_override = metal
		root.add_child(prong)
	return root
