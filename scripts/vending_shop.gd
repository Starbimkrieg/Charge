class_name VendingShop
extends CanvasLayer
## The trade menu. The world keeps running behind it, and walking away closes it.

const HELLO := "...charge. Yours? Thank you. Few would.\nTake what was stuck in my tray."
const HELLO_AGAIN := "Still here. Still stocked. Mostly."
const THANKS := "Dispensed. No refunds. There is nobody to refund you."
const EMPTY := "Nothing left. I will keep the light on."

var robot: VendingRobot
var selected := 0
## True once it has said its thanks.
var met := false

var _player: Player
var _rows: Array[Button] = []
var _list := VBoxContainer.new()
var _speech := Label.new()
var _scrap := Label.new()


func _ready() -> void:
	layer = 2
	visible = false
	# Clicks beside the panel stop here instead of grabbing the mouse for the camera.
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(center)
	var panel := PanelContainer.new()
	var back := StyleBoxFlat.new()
	back.bg_color = Color(0.03, 0.045, 0.06, 0.93)
	back.border_color = Color(0.3, 0.38, 0.44, 0.6)
	back.set_border_width_all(1)
	back.set_corner_radius_all(4)
	back.set_content_margin_all(28)
	panel.add_theme_stylebox_override("panel", back)
	center.add_child(panel)
	var column := VBoxContainer.new()
	column.custom_minimum_size = Vector2(560, 0)
	column.add_theme_constant_override("separation", 16)
	panel.add_child(column)
	_speech.add_theme_font_size_override("font_size", 18)
	_speech.add_theme_color_override("font_color", VendingRobot.GLOW)
	column.add_child(_speech)
	_list.add_theme_constant_override("separation", 6)
	column.add_child(_list)
	_scrap.add_theme_font_size_override("font_size", 18)
	column.add_child(_scrap)
	var keys := Label.new()
	keys.text = "Click or press a number to buy.  F to leave\nGamepad: D-pad to choose, X to buy, B to leave"
	keys.add_theme_font_size_override("font_size", 14)
	keys.modulate.a = 0.6
	column.add_child(keys)


func open(player: Player) -> void:
	_player = player
	player.hands_off = true
	visible = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if _rows.is_empty():
		for i in robot.items.size():
			_add_row(i)
	_speech.text = HELLO_AGAIN if met else HELLO
	met = true
	_refresh()


func close() -> void:
	visible = false
	_player.hands_off = false
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _physics_process(_dt: float) -> void:
	if visible and not robot.in_reach(_player):
		close()


func _input(event: InputEvent) -> void:
	if not visible:
		return
	var used := true
	if event.is_action_pressed("interact") or event.is_action_pressed("ui_cancel"):
		close()
	elif event.is_action_pressed("plug"):
		buy(selected)
	elif event is InputEventKey and event.pressed and not event.echo \
			and event.physical_keycode >= KEY_1 and event.physical_keycode < KEY_1 + _rows.size():
		buy(event.physical_keycode - KEY_1)
	elif event is InputEventJoypadButton and event.pressed and event.button_index == JOY_BUTTON_DPAD_DOWN:
		_select(selected + 1)
	elif event is InputEventJoypadButton and event.pressed and event.button_index == JOY_BUTTON_DPAD_UP:
		_select(selected - 1)
	else:
		used = false
	if used:
		get_viewport().set_input_as_handled()


func buy(index: int) -> void:
	_select(index)
	var item := robot.items[selected]
	var why := robot.refusal(item, _player.stats)
	if robot.buy(item, _player.stats):
		_speech.text = THANKS
		if robot.items.all(func(i: VendingItem): return robot.stock_left(i) <= 0):
			_speech.text = EMPTY
	else:
		_speech.text = why + "."
	_refresh()


func _select(index: int) -> void:
	selected = posmod(index, robot.items.size())
	_refresh()


func _add_row(index: int) -> void:
	var row := Button.new()
	row.alignment = HORIZONTAL_ALIGNMENT_LEFT
	row.focus_mode = Control.FOCUS_NONE
	row.add_theme_font_size_override("font_size", 17)
	row.mouse_entered.connect(_select.bind(index))
	row.pressed.connect(buy.bind(index))
	_list.add_child(row)
	_rows.append(row)


func _refresh() -> void:
	for i in _rows.size():
		var item := robot.items[i]
		var why := robot.refusal(item, _player.stats)
		_rows[i].text = "%s %d  %s   %d scrap   %s\n      %s" % [">" if i == selected else "  ", i + 1, item.title,
				item.cost, why if why else "%d left" % robot.stock_left(item), item.about]
		_rows[i].modulate.a = 0.45 if why else 1.0
	_scrap.text = "You have %d scrap" % _player.stats.scrap
