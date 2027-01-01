class_name Cable
extends MeshInstance3D
## The visible rope. Purely cosmetic: Tail decides what the cable really does.

const COUNT := 44
const RADIUS := 0.045
const SIDES := 6
const ITERATIONS := 14

var points := PackedVector3Array()
var _prev := PackedVector3Array()
var _mesh := ImmediateMesh.new()


func _ready() -> void:
	top_level = true
	mesh = _mesh
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.09, 0.09, 0.1)
	mat.roughness = 0.55
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	material_override = mat


func reset(from: Vector3, to: Vector3) -> void:
	points.resize(COUNT)
	for i in COUNT:
		points[i] = from.lerp(to, float(i) / (COUNT - 1))
	_prev = points.duplicate()


## `path` runs from the player to the plug head. With `free_end` the head just dangles.
func simulate(path: PackedVector3Array, length: float, gravity: Vector3, free_end: bool, dt: float) -> void:
	if points.is_empty():
		reset(path[0], path[path.size() - 1])
	var path_len := 0.0
	for i in range(1, path.size()):
		path_len += path[i].distance_to(path[i - 1])
	if not free_end and length - path_len < 0.05 + length * 0.015:
		_lay_taut(path, path_len)
		return

	var space := get_world_3d().direct_space_state
	var query := PhysicsRayQueryParameters3D.create(Vector3.ZERO, Vector3.ZERO, Tail.WORLD)
	for i in range(1, COUNT):
		var old := points[i]
		var step := (old - _prev[i]) * 0.985 + gravity * dt * dt
		_prev[i] = old
		points[i] = old + step.limit_length(0.6)

	var pins := {0: path[0]}
	if not free_end:
		pins[COUNT - 1] = path[path.size() - 1]
		# Bends stay put at their distance from the head.
		var from_head := 0.0
		for i in range(path.size() - 2, 0, -1):
			from_head += path[i].distance_to(path[i + 1])
			var index := roundi((1.0 - from_head / length) * (COUNT - 1))
			pins[clampi(index, 1, COUNT - 2)] = path[i]

	var rest := length / (COUNT - 1)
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

	for i in range(1, COUNT):
		if pins.has(i):
			continue
		query.from = _prev[i]
		query.to = points[i] + (points[i] - _prev[i]).normalized() * RADIUS
		var hit := space.intersect_ray(query)
		if hit:
			points[i] = hit.position + hit.normal * RADIUS
			# Friction, so the cable drags instead of sliding.
			_prev[i] = points[i].lerp(_prev[i], 0.25)
			_prev[i] += hit.normal * maxf(0.0, (points[i] - _prev[i]).dot(hit.normal))


func _lay_taut(path: PackedVector3Array, path_len: float) -> void:
	var seg := 1
	var walked := 0.0
	for i in COUNT:
		var want := path_len * i / (COUNT - 1)
		while seg < path.size() - 1 and walked + path[seg].distance_to(path[seg - 1]) < want:
			walked += path[seg].distance_to(path[seg - 1])
			seg += 1
		var span := path[seg].distance_to(path[seg - 1])
		var target := path[seg - 1].lerp(path[seg], clampf((want - walked) / maxf(span, 0.001), 0.0, 1.0))
		_prev[i] = points[i]
		points[i] = points[i].lerp(target, 0.35)
	points[0] = path[0]
	points[COUNT - 1] = path[path.size() - 1]


func _process(_delta: float) -> void:
	_mesh.clear_surfaces()
	if points.size() < 2:
		return
	global_transform = Transform3D.IDENTITY
	_mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
	var side := Vector3.ZERO
	var last_ring := PackedVector3Array()
	var last_normals := PackedVector3Array()
	for i in COUNT:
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
			ring.append(points[i] + n * RADIUS)
		if i > 0:
			for s in SIDES:
				var t := (s + 1) % SIDES
				_vertex(last_ring[s], last_normals[s])
				_vertex(ring[s], normals[s])
				_vertex(ring[t], normals[t])
				_vertex(last_ring[s], last_normals[s])
				_vertex(ring[t], normals[t])
				_vertex(last_ring[t], last_normals[t])
		last_ring = ring
		last_normals = normals
	_mesh.surface_end()


func _vertex(at: Vector3, normal: Vector3) -> void:
	_mesh.surface_set_normal(normal)
	_mesh.surface_add_vertex(at)
