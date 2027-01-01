class_name StatusScreen
extends CanvasLayer
## Tab: a picture of the robot with the condition of every part. Hover for the details.

## Seconds each piece of scrap takes to fit. Guess, needs playtesting.
const REPAIR_TIME := 0.3

@export var player: Player

var _panel := PanelContainer.new()
var _diagram := RobotDiagram.new()
var _title := Label.new()
var _bar := ProgressBar.new()
var _fill := StyleBoxFlat.new()
var _details := RichTextLabel.new()
var _repair := Label.new()
var _wait := REPAIR_TIME


func _ready() -> void:
	layer = 2
	visible = false
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)

	var back := StyleBoxFlat.new()
	back.bg_color = Color(0.03, 0.045, 0.06, 0.93)
	back.border_color = Color(0.3, 0.38, 0.44, 0.6)
	back.set_border_width_all(1)
	back.set_corner_radius_all(4)
	back.set_content_margin_all(28)
	_panel.add_theme_stylebox_override("panel", back)
	center.add_child(_panel)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 36)
	_panel.add_child(row)
	_diagram.stats = player.stats
	_diagram.picked.connect(_show_part)
	row.add_child(_diagram)

	var side := VBoxContainer.new()
	side.custom_minimum_size = Vector2(350, 0)
	side.add_theme_constant_override("separation", 12)
	row.add_child(side)
	_title.add_theme_font_size_override("font_size", 26)
	side.add_child(_title)
	_bar.custom_minimum_size = Vector2(0, 10)
	_bar.show_percentage = false
	var empty := StyleBoxFlat.new()
	empty.bg_color = Color(1, 1, 1, 0.08)
	_bar.add_theme_stylebox_override("background", empty)
	_bar.add_theme_stylebox_override("fill", _fill)
	side.add_child(_bar)
	_details.bbcode_enabled = true
	_details.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_details.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_details.add_theme_font_size_override("normal_font_size", 16)
	side.add_child(_details)
	_repair.add_theme_font_size_override("font_size", 16)
	side.add_child(_repair)


func _input(event: InputEvent) -> void:
	if event.is_action_pressed("status"):
		get_viewport().set_input_as_handled()
		toggle()
	elif visible and event.is_action_pressed("ui_cancel"):
		get_viewport().set_input_as_handled()
		toggle()
	elif visible and event is InputEventMouseButton:
		# Clicks belong to this screen, not to the robot or the camera.
		get_viewport().set_input_as_handled()
	elif visible and event is InputEventJoypadButton and event.pressed:
		if event.button_index in [JOY_BUTTON_DPAD_DOWN, JOY_BUTTON_DPAD_RIGHT]:
			_diagram.cycle(1)
		elif event.button_index in [JOY_BUTTON_DPAD_UP, JOY_BUTTON_DPAD_LEFT]:
			_diagram.cycle(-1)


func toggle() -> void:
	if not visible and player.hands_off:
		return # Another menu is open.
	visible = not visible
	player.hands_off = visible
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if visible else Input.MOUSE_MODE_CAPTURED
	if visible:
		_diagram.pick_worst()


func _process(_delta: float) -> void:
	if visible:
		_diagram.queue_redraw()
		_show_part(_diagram.selected)


## Hold to repair the selected part, one piece of scrap at a time. The world keeps moving,
## so it takes a safe spot.
func _physics_process(dt: float) -> void:
	if not visible or not Input.is_action_pressed("fire"):
		_wait = REPAIR_TIME
		return
	_wait -= dt
	if _wait <= 0.0 and player.repair_problem(_diagram.selected) == "":
		player.stats.repair(_diagram.selected)
		_wait = REPAIR_TIME
		Sfx.play("repair")


func _show_part(id: StringName) -> void:
	var part: BodyPart = player.stats.parts[id]
	_title.text = "%s   %d%%" % [part.title, ceili(part.health)]
	_bar.value = part.health
	_fill.bg_color = RobotDiagram.tint(part.ratio())
	var text := "[color=#%s]%s[/color]\n[color=#9aa7b0]%s[/color]" % [
			RobotDiagram.tint(part.ratio()).to_html(false), part.condition(), part.about]
	if id == &"battery":
		text += "\n\n[color=#9aa7b0]Charge[/color]\n%d of %d" % [ceili(player.stats.battery), player.stats.max_battery]
	elif id == &"tail":
		text += "\n\n[color=#9aa7b0]Cable[/color]\n%d cm long, winch pulls in %d cm" % [
				roundi(player.stats.usable_cable() * 10.0), roundi(player.stats.retract_range * 10.0)]
	for upgrade_id in player.stats.upgrades:
		var upgrade: Upgrade = Upgrade.all[upgrade_id]
		if upgrade.part == id:
			text += "\n\n[color=#9aa7b0]Fitted: %s[/color]\n%s" % [upgrade.title, upgrade.how_to]
	text += "\n\n[color=#9aa7b0]Right now[/color]\n" + player.stats.effect_of(id)
	text += "\n\n[color=#9aa7b0]Damaged by[/color]\n" + part.weak_to
	text += "\n\n[color=#9aa7b0]Latest damage[/color]"
	if part.history.is_empty():
		text += "\nNone"
	for hit in part.history:
		text += "\n%s  [color=#e8735a]-%d[/color]" % [hit.what, maxi(1, roundi(hit.amount))]
	_details.text = text
	var problem := player.repair_problem(id)
	var cost := player.stats.repair_cost(id)
	_repair.text = "Scrap: %d\n" % player.stats.scrap
	if problem == "":
		_repair.text += "Hold left click to repair  (%d for all of it)" % cost
	else:
		_repair.text += problem + ("  (needs %d)" % cost if problem == "No scrap" else "")
	_repair.modulate = Color(1.0, 0.74, 0.38) if problem == "" else Color(0.6, 0.65, 0.69)
