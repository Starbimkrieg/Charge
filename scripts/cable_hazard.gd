@tool
class_name CableHazard
extends Node3D
## A box-shaped zone that damages the cable, and optionally the robot. It has no body of its
## own: put it in a scene with whatever it belongs to. Its size is measured from its middle.
## All the numbers on the hazards in scenes/hazards are guesses that need playtesting.

@export var size := Vector3.ONE
## "cut" or "heat". See BodyPart for what each part is weak to.
@export var kind := &"cut"
## For the damage history and the message on screen, such as "Cut on a knife".
@export var what := ""

@export_group("Cable")
## Goes straight through, whatever state the cable is in.
@export var severs := false
## Damage for just lying in it, per second.
@export var per_second := 0.0
## Damage for each unit of cable dragged across it. Lying still costs nothing.
@export var per_unit := 0.0
## Damage per second while the cable is pulled tight against it.
@export var when_taut := 0.0

@export_group("Robot")
## Hull damage per second.
@export var burns := 0.0
## Hull damage for one hit, which also throws the robot off its feet.
@export var hits := 0.0

## How far outside the box the cable already touches it, and how far the robot's middle does.
const CABLE_REACH := 0.1
const ROBOT_REACH := 0.55

var _rest := 0.0


func _ready() -> void:
	if not Engine.is_editor_hint():
		add_to_group("cable_hazards")


## The first point of a cable, counted from the robot, that is in this. -1 if none is.
func touched_point(points: PackedVector3Array) -> int:
	var to_here := global_transform.affine_inverse()
	var box := _box(CABLE_REACH)
	for i in range(1, points.size()):
		if box.intersects_segment(to_here * points[i - 1], to_here * points[i]):
			return i
	return -1


func cable_damage(dt: float, slid: float, taut: bool) -> float:
	if severs:
		return 1000.0
	return per_second * dt + per_unit * slid + (when_taut * dt if taut else 0.0)


func _physics_process(dt: float) -> void:
	if Engine.is_editor_hint() or (burns <= 0.0 and hits <= 0.0):
		return
	_rest = maxf(_rest - dt, 0.0)
	var player := get_tree().get_first_node_in_group("player") as Player
	if player == null or player.mode == Player.Mode.ASLEEP \
			or not _box(ROBOT_REACH).has_point(to_local(player.attach_point())):
		return
	if burns > 0.0:
		player.stats.hurt(&"hull", burns * dt, kind, what, true)
	if hits > 0.0 and _rest <= 0.0 and player.mode == Player.Mode.NORMAL:
		_rest = 1.0
		player.stats.hurt(&"hull", hits, &"impact", what)
		var away := (player.attach_point() - global_position).slide(player.up).normalized()
		player.knock_over(away * 6.0 + player.up * 4.0)
		player.camera.shake(0.6)
		Sfx.play("clunk")


func _box(grow: float) -> AABB:
	return AABB(size * -0.5, size).grow(grow)
