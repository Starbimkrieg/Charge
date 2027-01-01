class_name VendingRobot
extends Node3D
## A dormant vending unit. Give it charge through its port and it wakes, then sells parts for scrap.
## Its origin is at its feet and its local +Z is the front.

signal woke(player: Player)
signal sold_item(item: VendingItem)

const REACH := 2.8
const GLOW := Color(1.0, 0.72, 0.35)
const DARK := Color(0.13, 0.14, 0.16)

@export var items: Array[VendingItem] = []
## Scrap rattling in its tray, handed over as thanks for waking it. First guess: it buys one cable segment.
@export var wake_gift := 10

var awake := false
## Item id to number sold. Kept here because the items themselves are shared resources.
var sold := {}

var _eyes: StandardMaterial3D
var _lamp: OmniLight3D
var _samples := {}

@onready var port: ChargePort = $Port
@onready var shop: VendingShop = $Shop


func _ready() -> void:
	add_to_group("interactable")
	add_to_group("saved")
	port.filled.connect(_wake)
	shop.robot = self
	_build_front()
	_refresh()


func _process(_delta: float) -> void:
	var level := 1.0 if awake else port.ratio() * 0.35
	if not awake and sin(Time.get_ticks_msec() * 0.03) > 0.3:
		level *= 0.3
	_eyes.emission_energy_multiplier = level * 4.0
	_lamp.light_energy = level * 2.0


func _input(event: InputEvent) -> void:
	# While open, the shop itself listens for the same button to close.
	if event.is_action_pressed("interact") and not shop.visible:
		var player := get_tree().get_first_node_in_group("player") as Player
		if player and can_trade(player) and not player.hands_off:
			get_viewport().set_input_as_handled()
			shop.open(player)


# --- Talking to it -----------------------------------------------------------

func in_reach(player: Player) -> bool:
	var at := to_local(player.attach_point())
	return player.mode == Player.Mode.NORMAL and at.z > 0.0 and at.distance_to(Vector3(0, 0.8, 0)) < REACH


func can_trade(player: Player) -> bool:
	return awake and in_reach(player) and player.is_on_floor()


func interact_prompt(player: Player) -> String:
	if can_trade(player):
		return "F to trade"
	if not awake and in_reach(player) and player.is_on_floor():
		return "Dormant.  E to lift your plug, then give it charge"
	return ""


func _wake(player: Player) -> void:
	awake = true
	_refresh()
	player.tail.release()
	player.stats.add_scrap(wake_gift)
	Sfx.play("wake")
	woke.emit(player)


# --- Trading -----------------------------------------------------------------

func stock_left(item: VendingItem) -> int:
	return item.stock - int(sold.get(item.id, 0))


## Why this cannot be bought right now, or "" if it can.
func refusal(item: VendingItem, stats: PlayerState) -> String:
	if stock_left(item) <= 0:
		return "Sold out"
	if not item.is_useful_to(stats):
		return "Not needed"
	if stats.scrap < item.cost:
		return "Not enough scrap"
	return ""


func buy(item: VendingItem, stats: PlayerState) -> bool:
	if not awake or refusal(item, stats) != "" or not stats.spend_scrap(item.cost):
		return false
	sold[item.id] = int(sold.get(item.id, 0)) + 1
	item.apply_to(stats)
	_refresh()
	Sfx.play("clunk")
	sold_item.emit(item)
	return true


# --- Saving ------------------------------------------------------------------

func save_state() -> Dictionary:
	return {"awake": awake, "received": port.received, "sold": sold.duplicate()}


func load_state(state: Dictionary) -> void:
	awake = state.get("awake", false)
	shop.met = awake
	port.received = state.get("received", 0.0)
	sold.clear()
	for id in state.get("sold", {}):
		sold[StringName(id)] = int(state.sold[id])
	_refresh()


# --- Looks -------------------------------------------------------------------

func _refresh() -> void:
	# Once it is awake the port is just a hole in the front: it takes no more.
	if awake:
		port.remove_from_group("sockets")
	else:
		port.add_to_group("sockets")
	for item in items:
		_samples[item.id].visible = stock_left(item) > 0


## Greybox front: a face on top, and a window with one sample of everything it still has.
func _build_front() -> void:
	_box(Vector3(1.9, 0.6, 0.05), Vector3(0, 2.85, 0.02), DARK)
	_eyes = StandardMaterial3D.new()
	_eyes.albedo_color = GLOW.darkened(0.7)
	_eyes.emission_enabled = true
	_eyes.emission = GLOW
	for x in [-0.35, 0.35]:
		_box(Vector3(0.28, 0.2, 0.05), Vector3(x, 2.85, 0.05), GLOW).material_override = _eyes
	_box(Vector3(1.9, 0.9, 0.05), Vector3(0, 1.95, 0.02), DARK)
	for i in items.size():
		var x := (i - (items.size() - 1) * 0.5) * 0.44
		_samples[items[i].id] = _box(Vector3(0.28, 0.4, 0.14), Vector3(x, 1.85, 0.1), items[i].color)
	_box(Vector3(0.9, 0.3, 0.1), Vector3(-0.5, 0.55, 0.04), DARK)
	_lamp = OmniLight3D.new()
	_lamp.light_color = GLOW
	_lamp.omni_range = 7.0
	_lamp.position = Vector3(0, 2.3, 0.9)
	add_child(_lamp)


func _box(size: Vector3, at: Vector3, color: Color) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	node.mesh = mesh
	node.position = at
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.8
	node.material_override = mat
	add_child(node)
	return node
