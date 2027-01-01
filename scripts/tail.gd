class_name Tail
extends Node3D
## The charger tail: plug head, cable length, wrapping around corners, and pull.
## The player calls before_move() and after_move() around its own movement.

## Something is wearing the cable out, in words for the player.
signal cable_worn(text: String)

enum State {
	STOWED, ## Reeled in, dragging behind the robot.
	CARRIED, ## Held overhead with both hands.
	FLYING, ## Thrown.
	LOOSE, ## Missed or released; lying around at the end of the cable.
	HOOKED, ## Caught on something.
	PLUGGED, ## In a socket.
	CUT, ## The cable is severed. `head_pos` is where the plug fell.
}

const WORLD := 1
const PROPS := 2
const HEAD_RADIUS := 0.14
const GRAVITY := 24.0
const STOWED_LENGTH := 1.7
const CARRIED_LENGTH := 2.4
const PICKUP_RANGE := 1.3
const AUTO_REEL_SPEED := 20.0
const LET_OUT_SPEED := 6.0
const MIN_LENGTH := 0.65
## At most this much cable stays on the robot, and on the plug, after a cut.
const STUMP_LENGTH := 1.0
const LOST_LENGTH := 1.6
## Damage per second to a frayed cable that is holding the robot up or winching.
const STRAIN := 4.0
## Seconds between sparks and noises while something wears the cable.
const WEAR_PULSE := 0.25
## Pulls it takes to tear the cable out of a machine, and what each one costs the cable.
const TUGS := 5
const TUG_DAMAGE := 3.0

var player: Player
var stats: PlayerState
var state := State.STOWED
var head_pos := Vector3.ZERO
var head_vel := Vector3.ZERO
var head_dir := Vector3.DOWN
## How much cable is currently spooled out.
var length := STOWED_LENGTH
## Where the cable runs while it is out, including every corner it is bent around.
var path := CablePath.new(WORLD)
var taut := false
var winching := false
## True while hooked with the pull button held, even if the winch has nothing left to give.
var pulling := false
var hook_body: Node3D
## The machine that has swallowed the plug and is winding the cable in, if any. The state is then
## HOOKED, but the robot cannot let go: it has to tear the cable loose, or the machine has to stop.
var jaws: Node3D
var last_result := ""
## How much more the winch can pull in before it reaches its limit.
var retract_left := 0.0

var _hook_local := Vector3.ZERO
var _auto_reel := false
var _fire_released := false
var _flight_shape := PhysicsShapeQueryParameters3D.new()
var _cable: Cable
var _head: Node3D
## The piece of cable still on the plug after a cut.
var _lost_cable: Cable
var _stump := STUMP_LENGTH
var _lost := LOST_LENGTH
## Cut while plugged in, so the plug stays in the socket.
var _head_stuck := false
var _sparks: CPUParticles3D
var _was := PackedVector3Array()
var _next_pulse := 0.0
var _jaw_speed := 0.0
var _tugs := 0


func _ready() -> void:
	top_level = true
	global_transform = Transform3D.IDENTITY
	_cable = Cable.new()
	add_child(_cable)
	_lost_cable = Cable.new()
	_lost_cable.visible = false
	add_child(_lost_cable)
	_sparks = _build_sparks()
	add_child(_sparks)
	_head = _build_head()
	add_child(_head)
	var ball := SphereShape3D.new()
	ball.radius = HEAD_RADIUS
	_flight_shape.shape = ball
	_flight_shape.collision_mask = WORLD | PROPS


## True while something other than the robot is holding the plug.
func is_anchored() -> bool:
	return state == State.HOOKED or state == State.PLUGGED


## Where the cable really lies, from the robot to the plug.
func cable_points() -> PackedVector3Array:
	return _cable.points


## The most cable that can be out right now.
func max_length() -> float:
	return stats.plugged_length if state == State.PLUGGED else stats.usable_cable()


# --- Actions -----------------------------------------------------------------

func lift() -> void:
	_set_state(State.CARRIED)


func stow() -> void:
	if stats.is_cable_cut():
		return
	_set_state(State.STOWED)


func can_pick_up() -> bool:
	return state == State.STOWED or (state == State.LOOSE \
			and head_pos.distance_to(player.attach_point()) < PICKUP_RANGE)


func plug_into(socket: Socket) -> void:
	_set_state(State.PLUGGED)
	hook_body = null
	retract_left = INF
	head_pos = socket.plug_point()
	path.reset(head_pos, player.attach_point())
	length = clampf(path.length() + 0.15, MIN_LENGTH, max_length())
	head_dir = -socket.global_basis.z


## Lets go of whatever the plug is on or near and winds it home.
func release() -> void:
	if state == State.CUT:
		return
	if is_anchored():
		Sfx.play("release")
	hook_body = null
	_set_state(State.LOOSE)
	_auto_reel = true
	length = path.length()


## A machine has got hold of the cable. It swallows the plug, wherever that was, and winds the
## robot in at this speed until it lets go with release().
func swallow(by: Node3D, at: Vector3, speed: float) -> void:
	if state == State.CUT:
		return
	_set_state(State.HOOKED)
	jaws = by
	hook_body = by
	head_pos = at
	head_vel = Vector3.ZERO
	_hook_local = by.global_transform.affine_inverse() * at
	head_dir = (at - player.attach_point()).normalized()
	retract_left = 0.0
	_jaw_speed = speed
	_tugs = 0
	path.reset(at, player.attach_point())
	length = path.length()
	_cable.reset(PackedVector3Array([player.cable_root(), at]))


## One hard pull on a swallowed cable. Enough of them tear it loose, a little worse for wear.
func tug() -> void:
	_tugs += 1
	stats.hurt(&"tail", TUG_DAMAGE, &"cut", "Torn out of a machine", _tugs > 1)
	_spark(head_pos)
	Sfx.play("creak")
	if _tugs >= TUGS and not stats.is_cable_cut():
		release()


## Drops the plug out of the robot's hands.
func drop() -> void:
	_set_state(State.LOOSE)
	path.reset(head_pos, player.attach_point())
	head_vel = player.velocity
	length = CARRIED_LENGTH


func throw_at(target: Vector3) -> void:
	var from := throw_origin()
	_set_state(State.FLYING)
	# The click that throws must end before a new one can pull.
	_fire_released = false
	head_pos = from
	head_vel = launch_velocity(from, target)
	length = stats.usable_cable()
	path.reset(from, player.attach_point())
	last_result = ""
	Sfx.play("throw")


func _set_state(to: State) -> void:
	state = to
	_auto_reel = false
	winching = false
	taut = false
	pulling = false
	jaws = null
	_lost_cable.visible = state == State.CUT


# --- Aiming ------------------------------------------------------------------

func throw_origin() -> Vector3:
	var hand := player.hand_point()
	return hand if _ray(player.attach_point(), hand, WORLD).is_empty() else player.attach_point()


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
		if pos.distance_to(player.attach_point()) > stats.usable_cable():
			break
	return {"arc": arc, "hit": {}, "pos": pos, "result": "out of reach"}


func _step_head(pos: Vector3, vel: Vector3, dt: float) -> Dictionary:
	# A plug that is no longer attached has nothing to do with where the robot stands.
	var g := (Vector3.DOWN if state == State.CUT else -player.up) * GRAVITY
	var move := vel * dt + g * dt * dt * 0.5
	var hit := _sweep(pos, move)
	if hit:
		return {"pos": hit.stop, "vel": vel, "hit": hit}
	return {"pos": pos + move, "vel": vel + g * dt, "hit": {}}


## Moves the whole round head rather than a thin line, so it cannot squeeze past a bar.
func _sweep(pos: Vector3, move: Vector3) -> Dictionary:
	var space := get_world_3d().direct_space_state
	var ignore: Array[RID] = []
	for attempt in 4:
		_flight_shape.exclude = ignore
		_flight_shape.margin = 0.0
		_flight_shape.transform.origin = pos
		_flight_shape.motion = move
		var travel := space.cast_motion(_flight_shape)
		if travel[1] >= 1.0:
			return {}
		_flight_shape.transform.origin = pos + move * travel[1]
		_flight_shape.motion = Vector3.ZERO
		_flight_shape.margin = 0.02
		var touch := space.get_rest_info(_flight_shape)
		if touch.is_empty():
			# Something is there even if the contact is too faint to measure: stop dead.
			var found := space.intersect_shape(_flight_shape, 1)
			var body: Object = found[0].collider if found else null
			return {"position": pos + move.normalized() * HEAD_RADIUS, "normal": -move.normalized(),
					"stop": pos + move * travel[0], "collider": body}
		if move.dot(touch.normal) >= 0.0:
			# Only leaving something it was resting on. Look for anything else in the way.
			ignore.append(touch.rid)
			continue
		return {"position": touch.point, "normal": touch.normal, "stop": pos + move * travel[0],
				"collider": instance_from_id(touch.collider_id)}
	return {}


## "catches", or the reason it will bounce off.
func judge_catch(hit: Dictionary, vel: Vector3) -> String:
	var n: Vector3 = hit.normal
	var square := absf(vel.normalized().dot(n))
	var body: Object = hit.collider
	if body == null:
		return "glancing"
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
	if n.dot(up) > 0.15:
		return true # Resting right on the lip itself.
	if n.dot(up) < -0.3:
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
	pulling = is_anchored() and pull and _fire_released
	match state:
		State.FLYING:
			_fly(dt)
		State.LOOSE:
			_drift(dt, pull and _fire_released)
		State.HOOKED, State.PLUGGED:
			_hold(dt, pulling, let_out)
		State.CUT:
			if not _head_stuck:
				_fall(dt)
				_lift_off_surface()
			stats.lost_head = head_pos


func after_move(dt: float) -> void:
	if is_anchored():
		# Take up whatever stretch the movement step left behind.
		_trace()
		var over := path.length() - length
		if over > 0.02 and not _pulls_body():
			player.move_and_collide((path.anchor() - path.root).normalized() * minf(over, 0.15))
			_trace()
	elif state == State.CARRIED:
		head_pos = player.hand_point()
		head_dir = player.facing
	_update_visuals(dt)
	_wear(dt)


func _fly(dt: float) -> void:
	var s := _step_head(head_pos, head_vel, dt)
	head_pos = s.pos
	head_vel = s.vel
	head_dir = head_vel.normalized()
	_trace()
	if s.hit:
		last_result = judge_catch(s.hit, head_vel)
		if last_result == "catches":
			_catch(s.hit)
		else:
			_bounce(s.hit)
	elif path.length() > stats.usable_cable():
		last_result = "out of reach"
		_miss()
		head_vel *= 0.15


func _catch(hit: Dictionary) -> void:
	_set_state(State.HOOKED)
	hook_body = hit.collider
	_hook_local = hook_body.global_transform.affine_inverse() * head_pos
	head_dir = -hit.normal
	retract_left = stats.retract_range
	length = clampf(path.length() + 0.15, MIN_LENGTH, stats.usable_cable())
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
	_set_state(State.LOOSE)
	length = clampf(path.length() + 0.4, 1.0, stats.usable_cable())


func _drift(dt: float, pull: bool) -> void:
	if pull:
		_auto_reel = true
	if _auto_reel:
		length -= AUTO_REEL_SPEED * dt
		if path.length() < 1.2 or length < 0.5:
			stow()
			return
	else:
		_fall(dt)
	_trace()
	# A loose head has little weight, so the cable drags it rather than the player. It follows
	# the cable, and the cable is always clear, so the head cannot be dragged through things.
	var over := path.length() - length
	while over > 0.0001:
		var gap := path.lead() - head_pos
		var go := minf(over, gap.length())
		if go > 0.0001:
			head_pos += gap.normalized() * go
			head_dir = -gap.normalized()
			over -= go
			if not _auto_reel:
				head_vel -= gap.normalized() * minf(0.0, head_vel.dot(gap.normalized()))
			_trace()
		if path.bends.is_empty():
			break
		if head_pos.distance_to(path.bends[0].at) < 0.02:
			path.bends.pop_front()
		elif go <= 0.0001:
			break
	if not _auto_reel:
		_lift_off_surface()


func _fall(dt: float) -> void:
	var s := _step_head(head_pos, head_vel, dt)
	head_pos = s.pos
	head_vel = s.vel
	if s.hit:
		if head_vel.length() > 3.0:
			Sfx.play("bounce")
		head_vel = head_vel.bounce(s.hit.normal) * 0.3
		if head_vel.length() < 1.0:
			head_vel = Vector3.ZERO


## The cable hugs corners more tightly than the plug can, so keep the plug's own width clear.
func _lift_off_surface() -> void:
	_flight_shape.exclude = []
	_flight_shape.margin = 0.0
	_flight_shape.motion = Vector3.ZERO
	_flight_shape.transform.origin = head_pos
	var touch := get_world_3d().direct_space_state.get_rest_info(_flight_shape)
	if touch.is_empty():
		return
	var depth: float = HEAD_RADIUS - (head_pos - touch.point).dot(touch.normal)
	var to: Vector3 = head_pos + touch.normal * clampf(depth, 0.0, HEAD_RADIUS)
	if state == State.CUT:
		if _ray(head_pos, to, WORLD).is_empty():
			head_pos = to
	elif path.clear(head_pos, to) and path.clear(to, path.lead()):
		head_pos = to
		_trace()


func _hold(dt: float, pull: bool, let_out: bool) -> void:
	if state == State.HOOKED:
		if not is_instance_valid(hook_body):
			release()
			return
		head_pos = hook_body.global_transform * _hook_local
	_trace()
	var used := path.length()
	if jaws:
		length = maxf(minf(length, used) - _jaw_speed * dt, MIN_LENGTH)
	elif let_out:
		var more := maxf(0.0, minf(LET_OUT_SPEED * dt, max_length() - length))
		length += more
		if state == State.HOOKED:
			retract_left = minf(retract_left + more, stats.retract_range)
	elif pull:
		# The winch stalls instead of straining the cable.
		if retract_left > 0.0 and length > MIN_LENGTH and length > used - 0.5:
			var less := minf(stats.winch_speed * dt, length - MIN_LENGTH)
			length -= less
			if used >= length:
				winching = true
				retract_left -= less
				stats.spend(stats.winch_drain * dt)
	elif player.is_on_floor():
		# The spool follows the player around, then locks when they leave the ground.
		length = clampf(used + 0.15, MIN_LENGTH, max_length())

	taut = used >= length - 0.01
	if taut:
		_apply_tension(used - length)


func _apply_tension(over: float) -> void:
	var dir := (path.anchor() - path.root).normalized()
	var player_give := 1.0 / (player.MASS * (4.0 if player.is_on_floor() else 1.0))
	var closing := player.velocity.dot(dir)
	var body_give := 0.0
	var body_dir := Vector3.ZERO
	var arm := Vector3.ZERO
	var body: RigidBody3D
	if hook_body is RigidBody3D:
		body = hook_body
		body_dir = (path.lead() - head_pos).normalized()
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


func _trace() -> void:
	path.step(head_pos, player.attach_point(), get_world_3d().direct_space_state)


func _ray(a: Vector3, b: Vector3, mask: int) -> Dictionary:
	var q := PhysicsRayQueryParameters3D.create(a, b, mask)
	return get_world_3d().direct_space_state.intersect_ray(q)


# --- Wear and cutting --------------------------------------------------------

## Everything that damages the cable, and what follows from its health. Nothing else has to
## call anything: whoever changes the tail's health, this picks it up on the next tick.
func _wear(dt: float) -> void:
	var tail_part: BodyPart = stats.parts[&"tail"]
	if tail_part.health >= 100.0:
		stats.cable_lost = 0.0
	if state == State.CUT:
		if not stats.is_cable_cut():
			# Mended some other way than by splicing: a whole new plug.
			_set_state(State.STOWED)
			reset_cable()
		return
	if player.mode != Player.Mode.ASLEEP:
		_next_pulse -= dt
		for hazard: CableHazard in get_tree().get_nodes_in_group("cable_hazards"):
			var at := hazard.touched_point(_cable.points)
			if at < 0 or stats.is_cable_cut():
				continue
			_cable_hurt(hazard.cable_damage(dt, _slid(at), taut), hazard.kind, hazard.what, at)
		if stats.is_frayed() and taut and (jaws or winching or not player.is_on_floor()):
			_cable_hurt(STRAIN * dt, &"cut", "Strained while frayed", _cable.wear_at)
	_was = _cable.points.duplicate()
	_cable.wear = 1.0 - tail_part.ratio()
	if stats.is_cable_cut():
		_cut_at(_cable.wear_at)


## How far this point of the cable was dragged since the last tick.
func _slid(at: int) -> float:
	if _was.size() != Cable.COUNT:
		return 0.0
	var move := _cable.points[at] - _was[at]
	if is_anchored():
		# New cable comes off the spool at the robot, which spreads the points out again but
		# does not pull anything along. Only sideways movement is real.
		move = move.slide((_cable.points[at] - _cable.points[at - 1]).normalized())
	# A jump this big is the cable being laid out anew.
	return move.length() if move.length() < 0.5 else 0.0


func _cable_hurt(amount: float, kind: StringName, what: String, at: int) -> void:
	if stats.hurt(&"tail", amount, kind, what, true) <= 0.0:
		return
	_cable.wear_at = clampi(at, 1, Cable.COUNT - 2)
	if _next_pulse <= 0.0:
		_next_pulse = WEAR_PULSE
		_spark(_cable.points[_cable.wear_at])
		Sfx.play("creak" if stats.is_frayed() else "fray")
		cable_worn.emit("%s.  Cable at %d%%" % [what, ceili(stats.parts[&"tail"].health)])


## Splits the cable in two: a stump on the robot, and the plug with whatever was left on it.
func _cut_at(point: int) -> void:
	var line := _cable.points
	var stump := _trim(line.slice(0, point + 1), STUMP_LENGTH)
	var rest := line.slice(point)
	rest.reverse()
	rest = _trim(rest, LOST_LENGTH)
	_spark(line[point])
	Sfx.play("snap")
	player.camera.shake(0.4)
	_head_stuck = state == State.PLUGGED
	if state == State.CARRIED:
		head_vel = player.velocity
	elif state != State.FLYING and state != State.LOOSE:
		head_vel = Vector3.ZERO
	_come_apart(stump, rest)
	cable_worn.emit("Your cable was cut")


func _come_apart(stump: PackedVector3Array, rest: PackedVector3Array) -> void:
	_set_state(State.CUT)
	hook_body = null
	retract_left = 0.0
	stats.lost_head = head_pos
	path.reset(player.attach_point(), player.attach_point())
	_stump = maxf(_cable._length(stump), 0.3)
	_lost = maxf(_cable._length(rest), 0.3)
	_cable.reset(stump)
	_lost_cable.reset(rest)
	for end: Cable in [_cable, _lost_cable]:
		end.wear = 1.0
		end.wear_at = Cable.COUNT - 1


## Picks up where a save left off: cable cut, plug lying where it fell.
func resume_cut() -> void:
	head_pos = stats.lost_head
	head_vel = Vector3.ZERO
	_head_stuck = false
	_come_apart(PackedVector3Array([player.cable_root()]), PackedVector3Array([head_pos]))


## Why the plug cannot be spliced back on right now, or nothing if it can.
func splice_problem() -> String:
	var away := head_pos.distance_to(player.attach_point())
	if away > PICKUP_RANGE:
		return "Cable cut: no charging.  The plug is %d cm away" % roundi(away * 10.0)
	if stats.scrap < PlayerState.SPLICE_COST:
		return "Splicing the plug back on takes %d scrap" % PlayerState.SPLICE_COST
	return "" if player.is_on_floor() else "Stand still to splice the plug back on"


func splice() -> void:
	stats.spend_scrap(PlayerState.SPLICE_COST)
	stats.splice()
	_set_state(State.CARRIED)
	head_pos = player.hand_point()
	_cable.wear_at = Cable.COUNT / 2
	reset_cable()
	_spark(head_pos)
	Sfx.play("repair")
	Sfx.play("zap")


func _trim(line: PackedVector3Array, most: float) -> PackedVector3Array:
	var full := _cable._length(line)
	if full <= most:
		return line
	var short := PackedVector3Array()
	for i in Cable.COUNT:
		short.append(_cable._along(line, most / full * i / (Cable.COUNT - 1)))
	return short


# --- Visuals -----------------------------------------------------------------

func _update_visuals(dt: float) -> void:
	var g := -player.up * GRAVITY
	match state:
		State.STOWED:
			_cable.simulate(PackedVector3Array([player.cable_root()]), STOWED_LENGTH, g, true, dt)
			var end := _cable.points[Cable.COUNT - 1]
			var along := end - _cable.points[Cable.COUNT - 4]
			if along.length() > 0.05: # Bunched up, the cable has no direction to speak of.
				head_dir = along.normalized()
			head_pos = end
		State.CUT:
			_cable.simulate(PackedVector3Array([player.cable_root()]), _stump, g, true, dt)
			_lost_cable.simulate(PackedVector3Array([head_pos]), _lost, Vector3.DOWN * GRAVITY, true, dt)
		State.CARRIED:
			_cable.simulate(PackedVector3Array([player.cable_root(), head_pos]), CARRIED_LENGTH, g, false, dt)
		_:
			var line := _visible_path()
			var used := _cable._length(line)
			var slack := 0.0
			if state == State.FLYING:
				slack = used * 0.08
			elif not taut:
				slack = maxf(0.0, length - path.length())
			_cable.simulate(line, used + slack, g, false, dt)
	_head.global_position = head_pos
	if head_dir.length_squared() > 0.5:
		var side := Vector3.UP if state == State.CUT else player.up
		if absf(head_dir.dot(side)) > 0.95:
			side = Vector3.RIGHT if absf(head_dir.x) < 0.8 else Vector3.BACK
		var want := Basis.looking_at(head_dir, side)
		_head.global_basis = _head.global_basis.orthonormalized().slerp(want, 1.0 - exp(-25.0 * dt))


## The real path, plus the last bit from the robot's hands or middle to its back.
func _visible_path() -> PackedVector3Array:
	var line := PackedVector3Array([player.cable_root()])
	var next := path.anchor()
	if is_anchored() and taut and not player.is_on_floor() and path.clear(player.grip_point(), next):
		line.append(player.grip_point())
	elif not path.clear(player.cable_root(), next):
		line.append(player.attach_point())
	for i in range(path.bends.size() - 1, -1, -1):
		line.append(path.bends[i].at)
	line.append(head_pos)
	return line


## Call after teleporting, so the cable does not whip across the room.
func reset_cable() -> void:
	if state == State.STOWED:
		head_pos = player.cable_root()
	path.reset(head_pos, player.attach_point())
	_cable.reset(PackedVector3Array([player.cable_root(), head_pos]))


func _spark(at: Vector3) -> void:
	_sparks.global_position = at
	_sparks.restart()


func _build_sparks() -> CPUParticles3D:
	var sparks := CPUParticles3D.new()
	sparks.emitting = false
	sparks.one_shot = true
	sparks.explosiveness = 0.9
	sparks.amount = 16
	sparks.lifetime = 0.45
	sparks.local_coords = false
	sparks.spread = 180.0
	sparks.initial_velocity_min = 1.0
	sparks.initial_velocity_max = 3.5
	sparks.gravity = Vector3.DOWN * 9.0
	var bit := BoxMesh.new()
	bit.size = Vector3.ONE * 0.035
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(1.0, 0.8, 0.4)
	mat.emission_enabled = true
	mat.emission = Color(1.0, 0.65, 0.25)
	mat.emission_energy_multiplier = 3.0
	bit.material = mat
	sparks.mesh = bit
	return sparks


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
