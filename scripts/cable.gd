class_name Cable
extends MeshInstance3D
## The visible rope. CablePath decides where the cable really runs, but hazards damage what the
## player can see, so they look at these points.

const COUNT := 40
const RADIUS := 0.045
const SIDES := 6
const SUBSTEPS := 2
const ITERATIONS := 9
## How much further apart points lying on something may get before the pull overcomes their grip.
const GRIP := 0.004
## Dragged cable in the air sinks at least this fast, so it trails on the floor at a run.
const SINK_SPEED := 2.0
## A slack cable whose ends stay put settles over this many seconds, then lies still.
const SETTLE_TIME := 1.0
const RUBBER := Color(0.09, 0.09, 0.1)
const COPPER := Color(0.95, 0.45, 0.16)
## How many points to each side of the worst spot look frayed.
const FRAY_SPREAD := 3.5

var points := PackedVector3Array()
## How worn the cable looks, 0 to 1, and the point where it is worst.
var wear := 0.0
var wear_at := COUNT / 2
## Last spot known to be outside solid things, per point. Points can never cross a wall,
## because each one is always traced from here.
var _safe := PackedVector3Array()
var _prev := PackedVector3Array()
## Dragged cable only: 1 for each point lying on something, which grips it until it is pulled.
var _resting := PackedByteArray()
## Dragged cable only: how far each point falls per step.
var _fall := PackedFloat32Array()
var _mesh := ImmediateMesh.new()
var _query := PhysicsRayQueryParameters3D.new()
var _space: PhysicsDirectSpaceState3D
var _pending := 0.0
## How long both ends have been still, and where they were.
var _calm := 0.0
var _calm_path := PackedVector3Array()
var _calm_length := 0.0


func _ready() -> void:
	top_level = true
	mesh = _mesh
	_query.collision_mask = Tail.WORLD
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = true
	mat.roughness = 0.55
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	material_override = mat


## Lays the whole cable along a path that is known to be clear.
func reset(path: PackedVector3Array) -> void:
	points.resize(COUNT)
	for i in COUNT:
		points[i] = _along(path, float(i) / (COUNT - 1))
	_prev = points.duplicate()
	_safe = points.duplicate()
	_resting.resize(COUNT)
	_resting.fill(0)
	_fall.resize(COUNT)
	_fall.fill(0.0)
	_calm = 0.0


## `path` runs from the player to the plug head. With `free_end` it is only dragged along behind.
func simulate(path: PackedVector3Array, length: float, gravity: Vector3, free_end: bool, dt: float) -> void:
	if points.is_empty():
		reset(path)
	# Sixty updates a second are plenty for looks.
	_pending += dt
	if _pending >= 1.0 / 61.0:
		_space = get_world_3d().direct_space_state
		var path_len := _length(path)
		_watch_ends(path, length)
		if free_end:
			_drag(path[0], length, gravity)
		elif length - path_len < 0.05 + length * 0.015:
			_lay_taut(path)
		elif _calm < SETTLE_TIME:
			_hang(path, path_len, length, gravity)
		_pending = 0.0
	points[0] = path[0]
	if not free_end:
		points[COUNT - 1] = path[-1]


func _watch_ends(path: PackedVector3Array, length: float) -> void:
	_calm += _pending
	var moved := path.size() != _calm_path.size() or absf(length - _calm_length) > 0.002
	for i in path.size():
		moved = moved or path[i].distance_to(_calm_path[i]) > 0.002
	if moved:
		_calm = 0.0
		_calm_path = path.duplicate()
		_calm_length = length


func _lay_taut(path: PackedVector3Array) -> void:
	for i in COUNT:
		var target := _along(path, float(i) / (COUNT - 1))
		_prev[i] = points[i]
		points[i] = points[i].lerp(target, 0.6)
		_safe[i] = target


func _hang(path: PackedVector3Array, path_len: float, length: float, gravity: Vector3) -> void:
	var pins := {0: path[0], COUNT - 1: path[-1]}
	# The cable stays hung over every bend it has, slack or not.
	var walked := 0.0
	for i in range(1, path.size() - 1):
		walked += path[i].distance_to(path[i - 1])
		pins[clampi(roundi(walked / path_len * (COUNT - 1)), 1, COUNT - 2)] = path[i]
	var rest := length / (COUNT - 1)
	var h := _pending / SUBSTEPS
	var keep := lerpf(0.985, 0.5, _calm / SETTLE_TIME)
	for s in SUBSTEPS:
		for i in range(1, COUNT):
			var old := points[i]
			var move := (old - _prev[i]) * keep + gravity * h * h
			_prev[i] = old
			points[i] = old + move.limit_length(0.3)
		for n in ITERATIONS:
			for i in pins:
				points[i] = pins[i]
			for i in range(1, COUNT):
				var d := points[i] - points[i - 1]
				var dist := d.length()
				if dist > rest:
					var fix := d * (0.5 * (dist - rest) / dist)
					points[i - 1] += fix
					points[i] -= fix
		for i in pins:
			points[i] = pins[i]
			_safe[i] = pins[i]
		_collide_points(pins)
		_collide_pieces(pins)
	# Snagged on the wrong side of something: lay it out again rather than stretch.
	for i in range(1, COUNT):
		if points[i].distance_to(points[i - 1]) > rest * 3.0 + 0.25:
			reset(path)
			return


## The cable trailing behind the robot. Each point only moves when the one before it pulls it,
## so the plug can never outrun the robot, and whatever lies on the floor stays put.
func _drag(root: Vector3, length: float, gravity: Vector3) -> void:
	var rest := length / (COUNT - 1)
	var h := _pending / SUBSTEPS
	var down := gravity.normalized()
	var start := points[0]
	for s in SUBSTEPS:
		var old := points.duplicate()
		points[0] = start.lerp(root, float(s + 1) / SUBSTEPS)
		var held := COUNT
		for i in range(1, COUNT):
			if _resting[i]:
				held = mini(held, i)
				points[i] += gravity * h * h
				continue
			# Only gravity builds up speed. If the pull along the cable did too, it would whip.
			_fall[i] = minf(maxf(_fall[i], SINK_SPEED * h) + gravity.length() * h * h, 0.3)
			points[i] += down * _fall[i]
		if held < COUNT:
			# The piece between the robot and the floor sags from both ends instead of
			# its weight dragging the rest of the cable in.
			for n in ITERATIONS:
				for i in range(held - 1, 0, -1):
					points[i] = points[i + 1] + (points[i] - points[i + 1]).limit_length(rest)
				for i in range(1, held):
					points[i] = points[i - 1] + (points[i] - points[i - 1]).limit_length(rest)
		_safe[0] = points[0]
		for i in range(1, COUNT):
			var reach := rest + (GRIP if _resting[i] else 0.0)
			points[i] = points[i - 1] + (points[i] - points[i - 1]).limit_length(reach)
			_slide_point(i, down)
			_fall[i] = clampf((points[i] - old[i]).dot(down), 0.0, _fall[i])
		_prev = points.duplicate()
		_collide_pieces({0: root})
	for i in range(1, COUNT):
		if points[i].distance_to(points[i - 1]) > rest * 3.0 + 0.25:
			reset(PackedVector3Array([root]))
			return


## Moves a dragged point from its last safe spot, sliding along whatever is in the way.
func _slide_point(i: int, down: Vector3) -> void:
	var from := _safe[i]
	var to := points[i]
	for attempt in 3:
		var move := to - from
		if move.length_squared() < 0.0000001:
			break
		var hit := _ray(from, to + move.normalized() * RADIUS)
		if hit.is_empty():
			break
		to += hit.normal * maxf(RADIUS - (to - hit.position).dot(hit.normal), 0.0)
	var under := _ray(to, to + down * (RADIUS + 0.005))
	_resting[i] = 0 if under.is_empty() else 1
	if under:
		to = under.position - down * RADIUS
	if not _ray(from, to).is_empty():
		to = from
	points[i] = to
	_safe[i] = to


func _collide_points(pins: Dictionary) -> void:
	for i in range(1, COUNT):
		if pins.has(i):
			continue
		var from := _safe[i]
		var move := points[i] - from
		if move.length_squared() < 0.0000001:
			points[i] = from
			continue
		var hit := _ray(from, points[i] + move.normalized() * RADIUS)
		if hit:
			var n: Vector3 = hit.normal
			# Keep the part of the move that runs along the surface.
			var slide := move - n * move.dot(n)
			var at: Vector3 = hit.position + n * RADIUS
			var rest_of := slide * 0.5 * (1.0 - clampf(from.distance_to(at) / move.length(), 0.0, 1.0))
			if rest_of.length_squared() > 0.000001 and _ray(at, at + rest_of + rest_of.normalized() * RADIUS).is_empty():
				at += rest_of
			if not _ray(from, at).is_empty():
				at = from
			points[i] = at
			_prev[i] = at - (at - _prev[i]) * 0.3
			_prev[i] += n * (at - _prev[i]).dot(n)
		_safe[i] = points[i]


## Stops the cable sinking through a corner or a thin bar between two points.
func _collide_pieces(pins: Dictionary) -> void:
	for i in range(1, COUNT):
		var one := _ray(points[i - 1], points[i])
		if one.is_empty():
			continue
		var two := _ray(points[i], points[i - 1])
		var out: Vector3 = one.normal + (two.normal if two else Vector3.ZERO)
		if out.length() < 0.1:
			out = one.normal
		out = out.normalized() * 0.06
		for k in [i - 1, i]:
			if not pins.has(k) and _ray(points[k], points[k] + out).is_empty():
				points[k] += out
				_prev[k] = points[k]
				_safe[k] = points[k]


func _ray(a: Vector3, b: Vector3) -> Dictionary:
	_query.from = a
	_query.to = b
	return _space.intersect_ray(_query)


func _length(path: PackedVector3Array) -> float:
	var total := 0.0
	for i in range(1, path.size()):
		total += path[i].distance_to(path[i - 1])
	return total


func _along(path: PackedVector3Array, ratio: float) -> Vector3:
	var left := _length(path) * ratio
	for i in range(1, path.size()):
		var span := path[i].distance_to(path[i - 1])
		if left <= span or i == path.size() - 1:
			return path[i - 1].lerp(path[i], clampf(left / maxf(span, 0.0001), 0.0, 1.0))
		left -= span
	return path[-1]


func _process(_delta: float) -> void:
	_mesh.clear_surfaces()
	if points.size() < 2:
		return
	global_transform = Transform3D.IDENTITY
	_mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
	var side := Vector3.ZERO
	var last_ring := PackedVector3Array()
	var last_normals := PackedVector3Array()
	var last_color := RUBBER
	for i in COUNT:
		var frayed := wear * maxf(0.0, 1.0 - absf(i - wear_at) / FRAY_SPREAD)
		var color := RUBBER.lerp(COPPER, minf(frayed * 1.3, 1.0))
		var thick := RADIUS * (1.0 - 0.6 * frayed)
		var dir := points[mini(i + 1, COUNT - 1)] - points[maxi(i - 1, 0)]
		dir = dir.normalized() if dir.length_squared() > 0.000001 else Vector3.UP
		side = side - dir * side.dot(dir)
		if side.length_squared() < 0.001:
			side = dir.cross(Vector3.RIGHT if absf(dir.x) < 0.8 else Vector3.UP)
		side = side.normalized()
		var other := dir.cross(side)
		var ring := PackedVector3Array()
		var normals := PackedVector3Array()
		for s in SIDES:
			var a := TAU * s / SIDES
			var n := side * cos(a) + other * sin(a)
			normals.append(n)
			ring.append(points[i] + n * thick)
		if i > 0:
			for s in SIDES:
				var t := (s + 1) % SIDES
				_vertex(last_ring[s], last_normals[s], last_color)
				_vertex(ring[s], normals[s], color)
				_vertex(ring[t], normals[t], color)
				_vertex(last_ring[s], last_normals[s], last_color)
				_vertex(ring[t], normals[t], color)
				_vertex(last_ring[t], last_normals[t], last_color)
		if i == wear_at:
			# Loose strands stick out of the worst spot, more of them as it gets worse.
			for s in int(wear * SIDES):
				var out := (normals[s] + dir * (0.9 if s % 2 else -0.9)).normalized()
				var across := normals[(s + 2) % SIDES] * 0.012
				_vertex(points[i] - across, normals[s], COPPER)
				_vertex(points[i] + across, normals[s], COPPER)
				_vertex(points[i] + out * 0.16, normals[s], COPPER)
		last_ring = ring
		last_normals = normals
		last_color = color
	_mesh.surface_end()


func _vertex(at: Vector3, normal: Vector3, color: Color) -> void:
	_mesh.surface_set_color(color)
	_mesh.surface_set_normal(normal)
	_mesh.surface_add_vertex(at)
