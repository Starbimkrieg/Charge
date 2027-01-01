@tool
class_name ScrapPile
extends Node3D
## Scrap to walk over and pick up. Piles in the level fill up again after a while, which
## stands in for the hauler robots. Scrap dropped on death is a pile that never refills.

const REACH := 1.0
## A pile only comes back when nobody is close enough to see it pop in.
const REFILL_DISTANCE := 8.0
const COLORS: Array[Color] = [Color(0.62, 0.4, 0.26), Color(0.42, 0.45, 0.48), Color(0.5, 0.3, 0.2)]

## Guess, needs playtesting. 1 scrap repairs PlayerState.SCRAP_HEALTH points of one part.
@export var amount := 8
## Seconds until it is full again. 0 means never. Guess, needs playtesting.
@export var refill_time := 300.0
## True for scrap the robot dropped when it ran out of charge.
@export var dropped := false

## Seconds left until it refills. Only counts while the pile is gone.
var _wait := 0.0


func _ready() -> void:
	_build()
	if not Engine.is_editor_hint():
		add_to_group("dropped_scrap" if dropped else "saved")


func _physics_process(dt: float) -> void:
	if Engine.is_editor_hint():
		return
	var player := get_tree().get_first_node_in_group("player") as Player
	if player == null:
		return
	var away := player.attach_point().distance_to(global_position + global_basis.y * 0.2)
	if visible:
		if away < REACH and player.mode != Player.Mode.ASLEEP:
			_collect(player)
	elif refill_time > 0.0:
		_wait = maxf(_wait - dt, 0.0)
		visible = _wait == 0.0 and away > REFILL_DISTANCE


func _collect(player: Player) -> void:
	player.stats.add_scrap(amount)
	Sfx.play("scrap")
	visible = false
	_wait = refill_time
	if dropped:
		remove_from_group("dropped_scrap")
		queue_free()


func save_state() -> Dictionary:
	return {"here": visible, "wait": _wait}


func load_state(state: Dictionary) -> void:
	visible = state.get("here", true)
	_wait = state.get("wait", 0.0)


func _build() -> void:
	# A little heap of dull metal. Bigger piles look bigger. Nothing here glows or gleams:
	# warm light means power, and chrome means magnetic feet.
	var random := RandomNumberGenerator.new()
	random.seed = hash(name)
	for i in clampi(amount, 3, 16):
		var bit := MeshInstance3D.new()
		var mesh := BoxMesh.new()
		mesh.size = Vector3(random.randf_range(0.12, 0.3), random.randf_range(0.04, 0.1), random.randf_range(0.08, 0.2))
		bit.mesh = mesh
		var mat := StandardMaterial3D.new()
		mat.albedo_color = COLORS[i % COLORS.size()]
		mat.roughness = 0.75
		bit.material_override = mat
		var spread := 0.38 * (1.0 - i / 20.0)
		bit.position = Vector3(random.randf_range(-spread, spread), 0.05 + i * 0.022, random.randf_range(-spread, spread))
		bit.rotation = Vector3(random.randf_range(-0.5, 0.5), random.randf() * TAU, random.randf_range(-0.5, 0.5))
		add_child(bit)
