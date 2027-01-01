class_name Hud
extends CanvasLayer
## Prototype readouts. Plain on purpose.

## How long R has to be held to erase the save.
const START_OVER_TIME := 1.5

const HELP := """Tab  body status and repair
WASD  move        Mouse  look        Space  jump
E  lift the plug / put it down / let go / splice it back on
F  trade, or fit a fuse in a dead socket
Left click  throw, or slam into a nearby socket
Right click (hold)  aim
Left click (hold) while hooked  pull
Q (hold) while hooked  let out cable
Space while swinging  let go with a hop
R  back to your last save. Hold to start over
`  testing mode: full repair and flying
H  hide this        Esc  free the mouse"""

@export var player: Player
@export var reticle: Reticle

var _bar := ProgressBar.new()
var _prompt := Label.new()
var _info := Label.new()
var _news := Label.new()
var _help := Label.new()
var _fade := ColorRect.new()
var _optics := ColorRect.new()
var _dot := ColorRect.new()
var _fill := StyleBoxFlat.new()
var _info_time := 0.0
var _scrap := Label.new()
var _had_scrap := 0
var _body := RobotDiagram.new()
var _had_fuses := 0
## Seconds R has been held, or below zero when it is not down.
var _restart := -1.0
var _news_time := 0.0


func _ready() -> void:
	_optics.set_anchors_preset(Control.PRESET_FULL_RECT)
	_optics.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var shader := ShaderMaterial.new()
	shader.shader = preload("res://scripts/optics.gdshader")
	_optics.material = shader
	add_child(_optics)

	_fade.color = Color(0, 0, 0, 0)
	_fade.set_anchors_preset(Control.PRESET_FULL_RECT)
	_fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_fade)

	_bar.position = Vector2(28, 28)
	_bar.size = Vector2(260, 18)
	_bar.show_percentage = false
	_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var back := StyleBoxFlat.new()
	back.bg_color = Color(0, 0, 0, 0.55)
	_bar.add_theme_stylebox_override("background", back)
	_bar.add_theme_stylebox_override("fill", _fill)
	add_child(_bar)

	_dot.size = Vector2(4, 4)
	_dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_dot.set_anchors_preset(Control.PRESET_CENTER)
	_dot.position -= Vector2(2, 2)
	add_child(_dot)

	_style(_prompt, 20, Control.PRESET_CENTER_BOTTOM, Vector2(0, -90))
	_style(_info, 16, Control.PRESET_CENTER_BOTTOM, Vector2(0, -50))
	_style(_news, 18, Control.PRESET_CENTER_BOTTOM, Vector2(0, -130))
	_style(_help, 15, Control.PRESET_BOTTOM_LEFT, Vector2(28, -24))
	_help.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	_help.text = HELP
	_style(_scrap, 18, Control.PRESET_TOP_LEFT, Vector2(28, 54))
	_scrap.grow_vertical = Control.GROW_DIRECTION_END
	_body.small = true
	_body.stats = player.stats
	_body.position = Vector2(28, 88)
	add_child(_body)
	player.landed.connect(_on_landed)
	player.tail.cable_worn.connect(say)
	player.stats.scrap_changed.connect(_on_scrap_changed)
	player.stats.fuses_changed.connect(_on_fuses_changed)
	player.stats.upgrade_unlocked.connect(_on_upgrade)
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _style(label: Label, size: int, preset: Control.LayoutPreset, offset: Vector2) -> void:
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.8))
	label.add_theme_constant_override("outline_size", 6)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.set_anchors_and_offsets_preset(preset)
	label.grow_horizontal = Control.GROW_DIRECTION_BOTH if preset == Control.PRESET_CENTER_BOTTOM \
			else Control.GROW_DIRECTION_END
	label.grow_vertical = Control.GROW_DIRECTION_BEGIN
	label.position += offset
	add_child(label)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("restart"):
		_restart = 0.0
	elif event.is_action_released("restart") and _restart >= 0.0:
		get_tree().reload_current_scene()
	elif event.is_action_pressed("help"):
		_help.visible = not _help.visible
	elif event.is_action_pressed("ui_cancel"):
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif event is InputEventMouseButton and event.pressed:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _process(delta: float) -> void:
	var charge := player.stats.battery_ratio()
	_bar.value = charge * 100.0
	_fill.bg_color = Color(0.9, 0.25, 0.15).lerp(Color(1.0, 0.72, 0.35), clampf(charge * 2.0, 0.0, 1.0))
	_prompt.text = _prompt_text()
	_had_scrap = player.stats.scrap
	_scrap.text = "Scrap  %d" % _had_scrap
	if player.stats.fuses > 0:
		_scrap.text += "     Fuses  %d" % player.stats.fuses
	_had_fuses = player.stats.fuses
	_hold_restart(delta)
	if _prompt.text == "" and not player.hands_off:
		_prompt.text = _interact_text()
	_dot.visible = player.aiming
	var blur := 1.0 - player.stats.health(&"optics")
	_optics.visible = blur > 0.01
	(_optics.material as ShaderMaterial).set_shader_parameter("damage", blur)
	_info_time -= delta
	_info.visible = _info_time > 0.0
	_news_time -= delta
	_news.visible = _news_time > 0.0
	_fade.color.a = move_toward(_fade.color.a, 1.0 if player.mode == Player.Mode.ASLEEP else 0.0, delta * 0.5)


func say(text: String) -> void:
	_info.text = text
	_info_time = 3.0


func _hold_restart(delta: float) -> void:
	if _restart < 0.0:
		return
	_restart += delta
	if _restart > START_OVER_TIME:
		SaveGame.erase()
		get_tree().reload_current_scene()
		_restart = -1.0
	elif _restart > 0.3:
		_info.text = "Keep holding to erase your save and start over"
		_info_time = 0.3


func _on_scrap_changed(total: int) -> void:
	if total > _had_scrap:
		say("Picked up %d scrap" % (total - _had_scrap))


func _on_fuses_changed(total: int) -> void:
	say("Got a fuse. It can restore a dead socket" if total > _had_fuses else "Socket restored")


func _prompt_text() -> String:
	var tail := player.tail
	match player.mode:
		Player.Mode.ASLEEP, Player.Mode.TUMBLING:
			return ""
		Player.Mode.FLYING:
			return "Testing mode.  Space up, Shift down.  ` to switch off"
	match tail.state:
		Tail.State.CARRIED:
			if player.aiming:
				return reticle.result.capitalize()
			if player.nearby_socket():
				return player.nearby_socket().plug_prompt()
			return "Falling with the plug: throw it!" if not player.is_on_floor() else ""
		Tail.State.HOOKED:
			if tail.jaws:
				return "Your cable is caught!  Press E fast to tear it loose"
			if tail.retract_left <= 0.0:
				return "Winch is at its limit"
			return "Hold left click to pull.  Space or E to let go"
		Tail.State.PLUGGED:
			return player.socket.plugged_prompt()
		Tail.State.CUT:
			if player.gripping:
				return "Magnets on.  Space to let go"
			var problem := tail.splice_problem()
			if problem:
				return problem
			return "E to splice the plug back on  (%d scrap)" % PlayerState.SPLICE_COST
		Tail.State.LOOSE:
			if player.gripping:
				return "Magnets on.  Space to let go"
			return "E to pick it up" if tail.can_pick_up() else "Missed: %s.  E to reel in" % tail.last_result \
					if tail.last_result not in ["", "catches"] else ""
	return "Magnets on.  Space to let go" if player.gripping else ""


func _on_upgrade(id: StringName) -> void:
	_news_time = 9.0
	_news.text = "%s fitted\n%s" % [Upgrade.all[id].title, Upgrade.all[id].how_to]


func _interact_text() -> String:
	for thing in get_tree().get_nodes_in_group("interactable"):
		var text: String = thing.interact_prompt(player)
		if text:
			return text
	return ""


func _on_landed(report: Dictionary) -> void:
	say("Fell %d cm, %s.  Damage: %d%s" % [roundi(report.height * 10.0),
			"braced" if report.braced else "NOT braced", roundi(report.severity),
			"  (lost control)" if report.tumbled else ""])
