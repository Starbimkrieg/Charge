@tool
class_name FaultySocket
extends Socket
## A socket that does not work until it is restored. After that it is like any other socket, for good.
## A dead one only needs a fuse. A surging one needs repairs the robot cannot do yet: whatever
## teaches it that only has to call restore().

enum Fault {
	DEAD, ## Blown fuse: dark, and there is nothing to plug into.
	SURGING, ## Live but wild: throws the robot off and gives no charge.
}

## Guesses, need playtesting.
const SHOCK_DAMAGE := 12.0
const SHOCK_THROW := 6.0
const COLD := Color(0.08, 0.08, 0.09)
const WHITE_HOT := Color(1.0, 0.86, 0.62)

@export var fault := Fault.DEAD

var restored := false

var _sparks: GPUParticles3D


func _ready() -> void:
	super()
	if fault == Fault.SURGING:
		# Scorch marks, so it can be told apart when it happens to be calm.
		for i in 5:
			_add_box(Vector3(0.3, 0.55 - i * 0.07, 0.01), Vector3(-0.4 + i * 0.2, 0.55 + 0.12 * (i % 2), -0.02 + i * 0.001),
					Color(0.03, 0.025, 0.02), 0.0).roughness = 1.0
	_build_sparks()
	_refresh()
	if not Engine.is_editor_hint():
		add_to_group("saved")
		add_to_group("interactable")


func _process(delta: float) -> void:
	super(delta)
	if restored:
		return
	if fault == Fault.DEAD:
		_light.light_energy = 0.0
		return
	# Uneven swells rather than hard flashes: wrong at a glance, but slow enough to be safe to look at.
	var time := Time.get_ticks_msec() * 0.001
	var swell := 0.5 + 0.5 * sin(time * 7.0) * sin(time * 2.3)
	_light.light_energy = 2.2 + swell * 4.0 + _surge * 3.0


func _input(event: InputEvent) -> void:
	if Engine.is_editor_hint() or not event.is_action_pressed("interact"):
		return
	var player := get_tree().get_first_node_in_group("player") as Player
	if player and not player.hands_off and _in_reach(player) and _is_dead() and player.stats.spend_fuse():
		get_viewport().set_input_as_handled()
		restore()
		surge()
		Sfx.play("clunk")
		Sfx.play("wake")


## Makes it a normal socket from now on.
func restore() -> void:
	restored = true
	_refresh()


func interact_prompt(player: Player) -> String:
	if not _is_dead() or not _in_reach(player):
		return ""
	return "F to fit a fuse" if player.stats.fuses > 0 else "Dead socket.  It needs a fuse"


func exchange(player: Player, dt: float) -> void:
	if restored:
		super(player, dt)
		return
	# knock_over also lets go of the plug, so this happens once per try.
	player.stats.hurt(&"internals", SHOCK_DAMAGE, &"shock", "Surging socket")
	player.knock_over(global_basis.z * SHOCK_THROW + player.up * SHOCK_THROW * 0.5)
	player.robot.flicker()
	Sfx.play("zap")


func plug_prompt() -> String:
	return super() if restored else "Surging.  Plugging in will shock you"


func save_state() -> Dictionary:
	return {"restored": restored}


func load_state(state: Dictionary) -> void:
	restored = state.get("restored", false)
	_refresh()


func _is_dead() -> bool:
	return fault == Fault.DEAD and not restored


func _in_reach(player: Player) -> bool:
	var away := player.attach_point() - global_position
	return player.mode == Player.Mode.NORMAL and player.is_on_floor() and not player.gripping \
			and away.length() < Player.SOCKET_RANGE and away.dot(global_basis.z) > 0.0


func _refresh() -> void:
	gives_power = restored
	# Nothing to plug into while it is dead.
	if _is_dead():
		remove_from_group("sockets")
	else:
		add_to_group("sockets")
	for mat in _contact_materials:
		mat.albedo_color = COLD if _is_dead() else WARM
		mat.emission = WARM if restored else WHITE_HOT
		mat.emission_energy_multiplier = _contact_glow if restored else 9.0
		mat.emission_enabled = not _is_dead()
	_sparks.emitting = fault == Fault.SURGING and not restored


func _build_sparks() -> void:
	_sparks = GPUParticles3D.new()
	_sparks.amount = 40
	_sparks.lifetime = 0.7
	_sparks.explosiveness = 0.6
	_sparks.randomness = 1.0
	_sparks.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_sparks.position = Vector3(0, 0, 0.08)
	var motion := ParticleProcessMaterial.new()
	motion.direction = Vector3(0, 0.4, 1)
	motion.spread = 50.0
	motion.initial_velocity_min = 1.0
	motion.initial_velocity_max = 3.5
	motion.gravity = Vector3(0, -9, 0)
	_sparks.process_material = motion
	var spark := BoxMesh.new()
	spark.size = Vector3.ONE * 0.06
	var mat := StandardMaterial3D.new()
	mat.albedo_color = WARM
	mat.emission_enabled = true
	mat.emission = WARM
	mat.emission_energy_multiplier = 6.0
	spark.material = mat
	_sparks.draw_pass_1 = spark
	add_child(_sparks)
