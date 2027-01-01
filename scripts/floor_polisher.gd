class_name FloorPolisher
extends CharacterBody3D
## A floor polisher that still does its rounds and guards its dock. It cannot be fought.
## Hide: it only knows what it sees, hears or bumps into. Outrun: healthy legs are faster, a
## carried plug is not. Outwit: step aside when it rushes and it stuns itself on whatever is behind,
## or get a loose block under its brushes, which jams it.
## Its brushes also eat any cable they pass over, and wind the robot in.
## Its origin is on the floor and its local -Z is the front.

signal noticed
signal struck(player: Player)
signal stunned
signal ate_cable
signal jammed(block: Prop)
signal gave_up

enum State {
	DOCKED, ## Resting at its dock between rounds.
	PATROL,
	SEARCH, ## Going to where it last saw or heard something, then looking around.
	CHASE,
	WINDUP, ## Revving up. The warning before a rush.
	RUSH, ## A straight dash it cannot steer.
	STUNNED,
	REEL, ## Has the cable in its brushes, and winds the robot in.
	SETTLE, ## Just hit the robot, and lets it get away.
}

const RADIUS := 1.6
const HEIGHT := 1.9
const CELL := 0.5
## Blocks longer than this on any side do not fit under it.
const BIGGEST_BITE := 1.25
const CALM := Color(1.0, 0.72, 0.35)
const WARY := Color(1.0, 0.95, 0.7)
const ANGRY := Color(1.0, 0.16, 0.08)

## All of these are first guesses and need playtesting. The player walks at 5, or 3.2 with the plug.
@export_group("Movement")
@export var patrol_speed := 2.2
@export var chase_speed := 4.6
@export var rush_speed := 10.0
@export var turn_speed := 2.4
@export var dock_time := 7.0

@export_group("Senses")
@export var sight_range := 13.0
## Degrees to either side of straight ahead. The headlight shows the same cone.
@export var sight_angle := 42.0
## It feels anything this close, even behind it, unless something solid is in between.
@export var feel_range := 2.9
@export var hearing_range := 16.0

@export_group("Hits")
@export var bump_damage := 8.0
@export var rush_damage := 15.0
@export var stun_time := 3.5

@export_group("Brushes")
## How fast it winds in a cable it has caught.
@export var reel_speed := 4.0
## Damage to the cable on top of the hit at the end.
@export var chew_damage := 10.0
## Gives up winding after this long, if the robot is stuck behind something.
@export var reel_time := 5.0
## How long a block under the brushes knocks it out.
@export var jam_time := 5.0

@export_group("Territory")
## The floor it looks after: x and z, measured around the parent node.
@export var beat := Rect2(-6.75, -9.5, 13.5, 19.0)
## How far past its own floor it will chase.
@export var leash := 6.0
@export var dock: Socket
## Its rounds, as markers. It starts and ends at the first one, in front of the dock.
@export var rounds: Array[Marker3D] = []

var state := State.DOCKED
## 0 to 1. At 1 it is sure, and gives chase.
var suspicion := 0.0
var speed := 0.0

var _player: Player
var _time := 0.0
var _round := 0
var _goal := Vector3.ZERO
var _path := PackedVector2Array()
var _repath := 0.0
var _grid: AStarGrid2D
## Seconds during which it lets the robot be.
var _mercy := 0.0
var _rush_wait := 0.0
var _unseen := 0.0
var _stuck := 0.0
var _ridden := 0.0
var _heard_plug := false
var _out_for := 0.0

var _block_sense: ShapeCast3D
var _housing: Node3D
var _brush: Node3D
var _eye: StandardMaterial3D
var _headlight: SpotLight3D
var _hum: AudioStreamPlayer3D


func _ready() -> void:
	motion_mode = CharacterBody3D.MOTION_MODE_FLOATING
	_build()
	if not rounds.is_empty():
		global_position = _floored(rounds[0].global_position)
		# Nose out, tail to the dock.
		if dock:
			_look_along(dock.global_basis.z)


func _physics_process(dt: float) -> void:
	if _grid == null:
		_map_floor()
	if _player == null:
		_player = get_tree().get_first_node_in_group("player") as Player
		if _player == null:
			return
		_player.landed.connect(_on_player_landed)
		# The handle is for the plug to catch, not for the robot to bump its head on.
		_player.add_collision_exception_with($Handle)
	_time += dt
	_mercy = maxf(_mercy - dt, 0.0)
	_rush_wait = maxf(_rush_wait - dt, 0.0)
	_listen()
	_watch(dt)
	match state:
		State.DOCKED:
			_brake(dt, 8.0)
			if _time > dock_time:
				_round = 1 % rounds.size()
				_enter(State.PATROL)
		State.PATROL:
			_patrol(dt)
		State.SEARCH:
			_search(dt)
		State.CHASE:
			_chase(dt)
		State.WINDUP:
			_wind_up(dt)
		State.RUSH:
			_rush(dt)
		State.STUNNED:
			_brake(dt, 20.0)
			if _time > _out_for:
				_enter(State.SEARCH)
		State.REEL:
			_reel(dt)
		State.SETTLE:
			_brake(dt, 14.0)
			if _time > 1.2:
				_go_home()
	_check_block()
	_check_cable()
	_check_contact()
	_check_rider(dt)


func is_hostile() -> bool:
	return state in [State.CHASE, State.WINDUP, State.RUSH, State.REEL]


func _enter(to: State) -> void:
	state = to
	_time = 0.0
	_path.clear()
	_repath = 0.0
	_stuck = 0.0


# --- Senses ------------------------------------------------------------------

func _eye_point() -> Vector3:
	return global_position + Vector3.UP * 1.1 + _front() * (RADIUS - 0.1)


## Anything solid hides the robot. Loose props are too small to.
func can_see(player: Player) -> bool:
	if not _is_prey(player):
		return false
	var to := player.attach_point() - global_position
	to.y = 0.0
	var near := to.length() < feel_range
	if not near and (to.length() > sight_range or _front().angle_to(to) > deg_to_rad(sight_angle)):
		return false
	# From the middle when close, or its own front would stick through thin walls.
	var from := global_position + Vector3.UP * 1.1 if near else _eye_point()
	for at in [player.attach_point(), player.global_position + player.up * 0.9]:
		if _clear(from, at):
			return true
	return false


## It only minds robots on or near its own floor, low enough to hit.
func _is_prey(player: Player) -> bool:
	return player.mode != Player.Mode.ASLEEP and _reachable_height(player) \
			and _in_beat(player.global_position, leash if _is_alert() else 0.0)


func _reachable_height(player: Player) -> bool:
	return player.global_position.y - global_position.y < HEIGHT - 0.5


func _is_alert() -> bool:
	return is_hostile() or state == State.SEARCH


func _in_beat(at: Vector3, extra := 0.0) -> bool:
	var local := _flat(at)
	return beat.grow(extra).has_point(local)


func _watch(dt: float) -> void:
	if state in [State.STUNNED, State.SETTLE, State.WINDUP, State.RUSH, State.REEL]:
		return
	var seen := _mercy <= 0.0 and can_see(_player)
	if state == State.CHASE:
		_unseen = 0.0 if seen else _unseen + dt
		return
	if seen:
		var away := global_position.distance_to(_player.global_position)
		# Nearly at once up close, a good second at the edge of its sight.
		suspicion += dt / lerpf(0.3, 1.1, clampf(away / sight_range, 0.0, 1.0))
		_goal = _player.global_position
		if suspicion >= 1.0:
			_notice()
	else:
		suspicion = maxf(suspicion - dt * 0.5, 0.0)


func _notice() -> void:
	suspicion = 1.0
	_unseen = 0.0
	_rush_wait = 0.8
	Sfx.play("notice")
	_enter(State.CHASE)
	noticed.emit()


## Slamming a plug in is loud, and it knows that sound.
func _listen() -> void:
	var plugged := _player.tail.state == Tail.State.PLUGGED
	if plugged and not _heard_plug and _in_beat(_player.global_position):
		hear(_player.global_position)
	_heard_plug = plugged


func _on_player_landed(report: Dictionary) -> void:
	if report.severity > 0.0 and _in_beat(_player.global_position):
		hear(_player.global_position)


## Something made a noise: go and look. It does not know yet who it was.
func hear(at: Vector3) -> void:
	if state in [State.DOCKED, State.PATROL, State.SEARCH] and _mercy <= 0.0 \
			and global_position.distance_to(at) < hearing_range:
		suspicion = maxf(suspicion, 0.5)
		_goal = at
		_enter(State.SEARCH)


# --- What it does ------------------------------------------------------------

func _patrol(dt: float) -> void:
	if rounds.is_empty():
		_brake(dt, 8.0)
		return
	if suspicion > 0.0 and can_see(_player):
		# Stops and stares before it is sure.
		_brake(dt, 6.0)
		_turn_to(_player.global_position - global_position, dt, turn_speed * 0.6)
		return
	if _drive_to(rounds[_round].global_position, patrol_speed, dt):
		if _round == 0:
			if dock == null or _turn_to(dock.global_basis.z, dt, turn_speed):
				_enter(State.DOCKED)
		else:
			_round = (_round + 1) % rounds.size()
			_path.clear()


func _search(dt: float) -> void:
	if _stuck == 0.0 and not _drive_to(_goal, chase_speed * 0.75, dt) and _time < 8.0:
		return
	# There now, or as near as it gets. Look around, then give up.
	_stuck += dt
	_brake(dt, 8.0)
	rotate_y(sin(_stuck * 1.5) * turn_speed * 0.55 * dt)
	if _stuck > 4.5:
		gave_up.emit()
		_go_home()


func _chase(dt: float) -> void:
	var at := _player.global_position
	if _player.mode == Player.Mode.ASLEEP or not _in_beat(at, leash):
		gave_up.emit()
		_go_home()
		return
	# For a moment after losing sight it still knows which way the robot went.
	if _unseen < 0.5:
		_goal = at
	elif _reachable_height(_player):
		_enter(State.SEARCH)
		return
	var to := at - global_position
	to.y = 0.0
	if _rush_wait <= 0.0 and _unseen == 0.0 and to.length() > 3.0 and to.length() < 8.0 \
			and _front().angle_to(to) < 0.35:
		Sfx.play("rev")
		_enter(State.WINDUP)
		return
	_drive_to(_goal, chase_speed, dt)
	# The robot is up on something or inside something: wait a little, then lose interest.
	_stuck = _stuck + dt if speed < 0.6 or not _reachable_height(_player) else maxf(_stuck - dt, 0.0)
	if _stuck > 4.0:
		gave_up.emit()
		_mercy = 5.0
		_go_home()


func _wind_up(dt: float) -> void:
	_brake(dt, 12.0)
	# Stops aiming just before it goes, which is the moment to step aside.
	if _time < 0.5:
		_turn_to(_player.global_position - global_position, dt, turn_speed * 1.3)
	if _time > 0.75:
		speed = rush_speed
		_enter(State.RUSH)


func _rush(dt: float) -> void:
	# It brakes late, so it will not stop for walls, only run out of steam.
	speed = rush_speed if _time < 0.9 else move_toward(speed, 0.0, 16.0 * dt)
	var hit := _roll(dt)
	if hit and hit.get_normal().dot(_front()) < -0.5 and speed > 5.0:
		_knock_out(stun_time)
		if global_position.distance_to(_player.global_position) < 9.0:
			_player.camera.shake(0.4)
	elif speed < 1.0 or not _in_beat(global_position, leash):
		speed = minf(speed, chase_speed)
		_rush_wait = 2.5
		_unseen = 0.0
		_enter(State.CHASE)


func _knock_out(time: float) -> void:
	speed = 0.0
	_out_for = time
	_let_go_of_cable()
	Sfx.play("thud")
	_enter(State.STUNNED)
	stunned.emit()


func _go_home() -> void:
	suspicion = 0.0
	_round = 0
	_enter(State.PATROL)


# --- Touching the robot ------------------------------------------------------

func _check_contact() -> void:
	if not state in [State.CHASE, State.RUSH, State.REEL] or _player.mode in [Player.Mode.ASLEEP, Player.Mode.TUMBLING]:
		return
	var to := _player.global_position - global_position
	var height := to.y
	to.y = 0.0
	if to.length() > RADIUS + 0.45 or height > HEIGHT - 0.15 or height < -1.0:
		return
	# A thin wall between them still counts as a wall.
	if not _clear(global_position + Vector3.UP * 0.5, _player.attach_point()):
		return
	# Only when driving at it. Running into its side is harmless.
	var reeling := state == State.REEL
	if not reeling and (speed < 1.0 or to.normalized().dot(_front()) < 0.3):
		return
	var rushing := state == State.RUSH
	var damage := rush_damage if rushing else bump_damage
	var what := "Rammed by a floor polisher" if rushing else "Dragged into a floor polisher" if reeling \
			else "Run over by a floor polisher"
	if reeling:
		_player.stats.hurt(&"tail", chew_damage, &"cut", "Chewed by a floor polisher")
	_player.stats.hurt(&"legs", damage, &"impact", what)
	_player.stats.hurt(&"hull", damage * 0.5, &"impact", what)
	_player.knock_over(to.normalized() * (9.0 if rushing else 6.0) + Vector3.UP * 4.0)
	_player.camera.shake(0.6 if rushing else 0.4)
	Sfx.play("thud")
	# It only wants the robot gone, so it leaves time to go.
	_mercy = 5.0
	suspicion = 0.0
	_enter(State.SETTLE)
	struck.emit(_player)


# --- Brushes -----------------------------------------------------------------

## Just inside the front of the skirt, where things get pulled under.
func _mouth() -> Vector3:
	return global_position + _front() * 1.2 + Vector3.UP * 0.15


## Any cable on the floor under the front half gets eaten, noticed or not. Not in a rush: then it
## is too fast to get hold of anything, so stepping aside stays safe.
func _check_cable() -> void:
	var tail := _player.tail
	if not state in [State.PATROL, State.SEARCH, State.CHASE] or speed < 0.5 or _mercy > 0.0 \
			or _player.mode != Player.Mode.NORMAL or tail.state == Tail.State.CUT or tail.hook_body == self:
		return
	for at in tail.cable_points():
		var off := at - global_position
		if off.y < 0.4 and Vector2(off.x, off.z).length() < 1.4 and off.dot(_front()) > 0.2:
			tail.swallow(self, _mouth(), reel_speed)
			Sfx.play("rev")
			suspicion = 1.0
			_enter(State.REEL)
			ate_cable.emit()
			return


func _reel(dt: float) -> void:
	_brake(dt, 14.0)
	_turn_to(_player.global_position - global_position, dt, turn_speed)
	if _player.tail.jaws != self:
		# Torn loose or cut. It saw who did that.
		_rush_wait = 1.5
		_unseen = 0.0
		_enter(State.CHASE)
	elif _time > reel_time or _player.mode == Player.Mode.ASLEEP:
		_let_go_of_cable()
		_mercy = 3.0
		_go_home()


func _let_go_of_cable() -> void:
	if _player.tail.jaws == self:
		_player.tail.release()


## A loose block at the brushes goes in, and does not agree with it.
func _check_block() -> void:
	if state in [State.DOCKED, State.STUNNED, State.WINDUP] or (speed < 0.5 and state != State.REEL):
		return
	for i in _block_sense.get_collision_count():
		var block := _block_sense.get_collider(i) as Prop
		if block == null or block.size[block.size.max_axis_index()] > BIGGEST_BITE:
			continue
		if _player.tail.hook_body == block:
			_player.tail.release()
		block.be_eaten()
		_knock_out(jam_time)
		Sfx.play("snap")
		jammed.emit(block)
		return


## Nobody rides the polisher: it shakes them off.
func _check_rider(dt: float) -> void:
	var to := _player.global_position - global_position
	var on_top := to.y > HEIGHT - 0.3 and to.y < HEIGHT + 0.3 and Vector2(to.x, to.z).length() < RADIUS + 0.3 \
			and _player.is_on_floor() and _player.mode == Player.Mode.NORMAL
	_ridden = _ridden + dt if on_top else 0.0
	if _ridden < 0.8:
		return
	_ridden = 0.0
	to.y = 0.0
	var off := to.normalized() if to.length() > 0.2 else _front()
	_player.knock_over(off * 5.0 + Vector3.UP * 4.0)
	Sfx.play("rev")
	hear(_player.global_position)


# --- Driving -----------------------------------------------------------------

func _front() -> Vector3:
	return -global_basis.z


func _look_along(direction: Vector3) -> void:
	direction.y = 0.0
	if direction.length() > 0.01:
		global_basis = Basis.looking_at(direction.normalized())


func _brake(dt: float, how_hard: float) -> void:
	speed = move_toward(speed, 0.0, how_hard * dt)
	_roll(dt)


## True once it faces that way.
func _turn_to(direction: Vector3, dt: float, rate: float) -> bool:
	direction.y = 0.0
	if direction.length() < 0.01:
		return true
	var off := _front().signed_angle_to(direction, Vector3.UP)
	rotate_y(clampf(off, -rate * dt, rate * dt))
	return absf(off) < 0.05


## Drives around obstacles towards a place. True once it is there, or as near as it can get.
func _drive_to(target: Vector3, top_speed: float, dt: float) -> bool:
	_repath -= dt
	if _path.is_empty() or _repath <= 0.0:
		_repath = 0.25
		_path = _find_path(target)
	var here := _flat(global_position)
	while _path.size() > 1 and (here.distance_to(_path[0]) < 0.4 or _open_line(here, _path[1])):
		_path.remove_at(0)
	if _path.is_empty() or (_path.size() == 1 and here.distance_to(_path[0]) < 0.4):
		_brake(dt, 10.0)
		if is_hostile():
			_turn_to(target - global_position, dt, turn_speed)
		return true
	var next := _unflat(_path[0]) - global_position
	next.y = 0.0
	_turn_to(next, dt, turn_speed)
	# It is heavy and only drives forwards, so it slows right down for corners.
	var want := top_speed * clampf(inverse_lerp(0.3, 0.95, _front().dot(next.normalized())), 0.0, 1.0)
	if _path.size() == 1 and not is_hostile():
		want = minf(want, maxf(next.length() * 2.0, 0.5))
	speed = move_toward(speed, want, (7.0 if want > speed else 11.0) * dt)
	_roll(dt)
	return false


## Moves straight ahead. Gives back whatever stopped it, if anything did.
func _roll(_dt: float) -> KinematicCollision3D:
	velocity = _front() * speed
	var floor_level := global_position.y
	move_and_slide()
	global_position.y = floor_level
	var hit := get_last_slide_collision()
	if hit and hit.get_normal().dot(_front()) < -0.5 and state != State.RUSH:
		speed = minf(speed, 1.5)
	return hit


# --- Finding the way ---------------------------------------------------------

## Notes once where it fits. Anything solid that is added to its floor is picked up by itself.
func _map_floor() -> void:
	_grid = AStarGrid2D.new()
	var area := beat.grow(leash)
	_grid.region = Rect2i(Vector2i((area.position / CELL).floor()), Vector2i((area.size / CELL).ceil()))
	_grid.cell_size = Vector2.ONE * CELL
	_grid.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
	_grid.update()
	var space := get_world_3d().direct_space_state
	var body := CylinderShape3D.new()
	body.radius = RADIUS + 0.1
	body.height = HEIGHT - 0.2
	var room := PhysicsShapeQueryParameters3D.new()
	room.shape = body
	room.collision_mask = Tail.WORLD
	for x in range(_grid.region.position.x, _grid.region.end.x):
		for y in range(_grid.region.position.y, _grid.region.end.y):
			var at := _unflat(Vector2(x, y) * CELL)
			room.transform.origin = at + Vector3.UP * (HEIGHT * 0.5 + 0.05)
			# Solid things in the way, or no floor underneath.
			if space.intersect_shape(room, 1) or _clear(at + Vector3.UP * 0.5, at - Vector3.UP * 0.5):
				_grid.set_point_solid(Vector2i(x, y))


func _find_path(target: Vector3) -> PackedVector2Array:
	var from := _nearest_free(_flat(global_position))
	var to := _nearest_free(_flat(target))
	return _grid.get_point_path(from, to, true)


func _nearest_free(at: Vector2) -> Vector2i:
	var low := _grid.region.position
	var high := _grid.region.end - Vector2i.ONE
	var start := Vector2i((at / CELL).round()).clamp(low, high)
	if not _grid.is_point_solid(start):
		return start
	var best := start
	var best_away := INF
	# Far enough to get out from under anything it could sensibly be standing next to.
	for x in range(-9, 10):
		for y in range(-9, 10):
			var cell := start + Vector2i(x, y)
			if cell != cell.clamp(low, high) or _grid.is_point_solid(cell):
				continue
			var away := at.distance_squared_to(Vector2(cell) * CELL)
			if away < best_away:
				best = cell
				best_away = away
	return best


func _open_line(a: Vector2, b: Vector2) -> bool:
	var count := ceili(a.distance_to(b) / (CELL * 0.5))
	for i in range(1, count + 1):
		var cell := Vector2i((a.lerp(b, float(i) / count) / CELL).round())
		if not _grid.region.has_point(cell) or _grid.is_point_solid(cell):
			return false
	return true


func _flat(at: Vector3) -> Vector2:
	var local := (get_parent() as Node3D).to_local(at)
	return Vector2(local.x, local.z)


func _unflat(at: Vector2) -> Vector3:
	return _floored((get_parent() as Node3D).to_global(Vector3(at.x, 0, at.y)))


func _floored(at: Vector3) -> Vector3:
	return Vector3(at.x, global_position.y, at.z)


func _clear(a: Vector3, b: Vector3) -> bool:
	return get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(a, b, Tail.WORLD)).is_empty()


# --- Looks and sound ---------------------------------------------------------

func _process(delta: float) -> void:
	var color := CALM.lerp(WARY, minf(suspicion * 2.0, 1.0))
	var level := 1.0
	var wobble := Vector3.ZERO
	match state:
		State.DOCKED:
			level = 0.45 + 0.1 * sin(_time * 2.0)
		State.CHASE, State.RUSH:
			color = ANGRY
		State.REEL:
			color = ANGRY
			wobble = Vector3(randf_range(-0.03, 0.03), 0, randf_range(-0.03, 0.03))
		State.WINDUP:
			color = ANGRY
			level = 1.6 if fmod(_time, 0.14) < 0.07 else 0.4
			wobble = Vector3(randf_range(-0.05, 0.05), 0, randf_range(-0.05, 0.05)) + Vector3(0, 0, 0.3 * _time)
		State.STUNNED:
			level = 0.5 if fmod(_time, 0.5) < 0.08 else 0.05
			wobble.y = -0.08
	_eye.albedo_color = color
	_eye.emission = color
	_eye.emission_energy_multiplier = level * 5.0
	_headlight.light_color = color
	_headlight.light_energy = level * 5.0
	_housing.position = _housing.position.lerp(wobble, 1.0 - exp(-25.0 * delta))
	var spin := 0.0 if state == State.STUNNED else 30.0 if is_hostile() else 2.0 if state == State.DOCKED else 9.0
	_brush.rotate_y(spin * delta)
	_hum.pitch_scale = lerpf(_hum.pitch_scale, 0.35 if state in [State.DOCKED, State.STUNNED] \
			else 2.2 if state == State.WINDUP else 1.7 if state == State.REEL else 0.8 + speed * 0.14, 1.0 - exp(-6.0 * delta))


## Greybox machine: brush skirt, wide body, motor housing, a visor and a folded handle.
func _build() -> void:
	var shape := CollisionShape3D.new()
	var body := CylinderShape3D.new()
	body.radius = RADIUS
	body.height = HEIGHT - 0.1
	shape.shape = body
	shape.position.y = HEIGHT * 0.5 + 0.05
	add_child(shape)

	_block_sense = ShapeCast3D.new()
	var bite := BoxShape3D.new()
	bite.size = Vector3(2.2, 0.5, 0.5)
	_block_sense.shape = bite
	_block_sense.position = Vector3(0, 0.35, -1.5)
	_block_sense.target_position = Vector3.ZERO
	_block_sense.collision_mask = Tail.PROPS
	_block_sense.add_exception(self)
	add_child(_block_sense)

	_brush = Node3D.new()
	add_child(_brush)
	_disc(_brush, 1.5, 0.3, 0.17, Color(0.12, 0.13, 0.15))
	for i in 10:
		var tuft := _box(_brush, Vector3(0.3, 0.26, 0.14), Vector3(0, 0.15, 1.5), Color(0.5, 0.46, 0.36))
		tuft.position = tuft.position.rotated(Vector3.UP, TAU * i / 10.0)
		tuft.rotation.y = TAU * i / 10.0

	_housing = Node3D.new()
	add_child(_housing)
	_disc(_housing, RADIUS, 0.75, 0.7, Color(0.62, 0.5, 0.2))
	_disc(_housing, RADIUS + 0.02, 0.14, 0.42, Color(0.1, 0.1, 0.11))
	_disc(_housing, 1.25, 0.5, 1.3, Color(0.35, 0.37, 0.38))
	_disc(_housing, 1.1, 0.34, 1.72, Color(0.28, 0.3, 0.31))
	# The handle a cleaner used to hold. Bare metal like every other bar the plug can catch.
	var metal := Color(0.6, 0.62, 0.64)
	for x in [-0.75, 0.75]:
		_box(_housing, Vector3(0.14, 1.0, 0.14), Vector3(x, 2.3, 1.15), metal).rotation.x = 0.3
	_box(_housing, Vector3(1.7, 0.2, 0.2), Vector3(0, 2.75, 1.29), metal)
	# What the plug feels is a good deal bigger than what you see, because it is a moving target.
	var grab := GreyBlock.new()
	grab.name = "Handle"
	grab.size = Vector3(1.9, 1.2, 0.7)
	grab.hook = GreyBlock.Hook.ALWAYS
	grab.collision_layer = Tail.PROPS
	grab.collision_mask = 0
	grab.position = Vector3(0, 2.4, 1.2)
	add_child(grab)
	grab._mesh.visible = false
	_box(_housing, Vector3(1.5, 0.42, 0.5), Vector3(0, 1.28, -1.15), Color(0.08, 0.08, 0.09))
	_eye = StandardMaterial3D.new()
	_eye.emission_enabled = true
	for x in [-0.4, 0.4]:
		_box(_housing, Vector3(0.45, 0.16, 0.06), Vector3(x, 1.3, -1.41), CALM).material_override = _eye

	_headlight = SpotLight3D.new()
	_headlight.position = Vector3(0, 1.3, -1.5)
	_headlight.rotation.x = -0.12
	_headlight.spot_range = sight_range
	_headlight.spot_angle = sight_angle
	_headlight.spot_angle_attenuation = 0.6
	_headlight.shadow_enabled = true
	_housing.add_child(_headlight)

	_hum = AudioStreamPlayer3D.new()
	_hum.stream = _make_hum()
	_hum.unit_size = 5.0
	_hum.max_distance = 30.0
	_hum.volume_db = -8.0
	add_child(_hum)
	_hum.play()


## One second of motor that loops without a click, because every tone fits it a whole number of times.
func _make_hum() -> AudioStreamWAV:
	var data := PackedByteArray()
	data.resize(Sfx.RATE * 2)
	for i in Sfx.RATE:
		var t := TAU * i / Sfx.RATE
		var s := sin(t * 70.0) * 0.45 + sin(t * 141.0) * 0.25 + sin(t * 283.0) * 0.12 * (1.0 + sin(t * 9.0))
		data.encode_s16(i * 2, int(s * 0.7 * 32000.0))
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = Sfx.RATE
	wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
	wav.loop_end = Sfx.RATE
	wav.data = data
	return wav


func _disc(parent: Node3D, radius: float, height: float, y: float, color: Color) -> void:
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	mesh.height = height
	mesh.radial_segments = 28
	_add(parent, mesh, Vector3(0, y, 0), color)


func _box(parent: Node3D, size: Vector3, at: Vector3, color: Color) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	return _add(parent, mesh, at, color)


func _add(parent: Node3D, mesh: Mesh, at: Vector3, color: Color) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.position = at
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.75
	node.material_override = mat
	parent.add_child(node)
	return node
