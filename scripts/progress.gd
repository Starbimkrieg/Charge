class_name Progress
extends Node
## Saves and resumes the game. Sockets are the save points: everything is saved while the
## robot is plugged in, and when it runs out of charge. Must be the last node in the level.
##
## To save something in the level, add it to the "saved" group and give it save_state()
## and load_state(Dictionary). Both must stick to what JSON can hold.

const SAVE_EVERY := 3.0

@export var player: Player
@export var hud: Hud

var _was_charging := false
var _next_save := 0.0


func _ready() -> void:
	player.slept.connect(_on_slept)
	_resume(SaveGame.read())


func _physics_process(dt: float) -> void:
	var charging := player.is_charging()
	_next_save -= dt
	if charging != _was_charging or (charging and _next_save <= 0.0):
		var saved := save()
		if charging and not _was_charging:
			hud.say("Progress saved" if saved else "Could not save progress")
	_was_charging = charging


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST and player.is_charging():
		save()


func save() -> bool:
	_next_save = SAVE_EVERY
	var level := get_parent()
	var world := {}
	for node in get_tree().get_nodes_in_group("saved"):
		if level.is_ancestor_of(node):
			world[str(level.get_path_to(node))] = node.save_state()
	var drops := []
	for pile: ScrapPile in get_tree().get_nodes_in_group("dropped_scrap"):
		var q := pile.quaternion
		drops.append({"amount": pile.amount, "at": [pile.position.x, pile.position.y, pile.position.z],
				"turn": [q.x, q.y, q.z, q.w]})
	return SaveGame.write({
		"robot": player.stats.save_state(),
		"socket": str(level.get_path_to(player.home_socket)) if player.home_socket else "",
		"world": world,
		"drops": drops,
	})


func _resume(data: Dictionary) -> void:
	if data.is_empty():
		return
	var level := get_parent()
	player.stats.load_state(data.robot)
	var socket := level.get_node_or_null(NodePath(data.socket)) as Socket
	if socket:
		player.start_at(socket)
	for path: String in data.world:
		var node := level.get_node_or_null(path)
		if node and node.is_in_group("saved"):
			node.load_state(data.world[path])
	for drop: Dictionary in data.drops:
		_drop.call_deferred(int(drop.amount), Transform3D(
				Basis(Quaternion(drop.turn[0], drop.turn[1], drop.turn[2], drop.turn[3]).normalized()),
				Vector3(drop.at[0], drop.at[1], drop.at[2])))


## Running out of charge costs all carried scrap. It waits where the robot fell.
func _on_slept() -> void:
	var lost := player.stats.scrap
	if lost > 0 and player.stats.spend_scrap(lost):
		var from := player.attach_point()
		var ray := PhysicsRayQueryParameters3D.create(from, from - player.up * 60.0, Tail.WORLD)
		var ground := player.get_world_3d().direct_space_state.intersect_ray(ray)
		_drop(lost, Transform3D(player.global_basis, ground.get("position", player.global_position)))
		hud.say("Dropped %d scrap" % lost)
	save()


func _drop(amount: int, at: Transform3D) -> void:
	var pile := ScrapPile.new()
	pile.amount = amount
	pile.dropped = true
	pile.refill_time = 0.0
	pile.transform = at
	get_parent().add_child(pile)
