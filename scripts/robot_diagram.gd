class_name RobotDiagram
extends Control
## Front view of the robot. Every part is an area that can be hovered.

signal picked(id: StringName)

const ORDER: Array[StringName] = [&"optics", &"internals", &"battery", &"legs", &"tail", &"hull"]
## Inner parts come first in ORDER, so they win over the hull behind them.
const AREAS := {
	&"optics": [Rect2(122, 52, 126, 58)],
	&"internals": [Rect2(127, 170, 116, 52)],
	&"battery": [Rect2(127, 232, 116, 52)],
	&"legs": [Rect2(122, 312, 48, 92), Rect2(200, 312, 48, 92)],
	&"tail": [Rect2(290, 262, 34, 34), Rect2(306, 290, 36, 90), Rect2(284, 372, 74, 56)],
	&"hull": [Rect2(97, 30, 176, 102), Rect2(109, 142, 152, 160), Rect2(68, 152, 30, 112), Rect2(272, 152, 30, 100)],
}
const LABELS := {
	&"optics": Vector2(185, 86), &"internals": Vector2(185, 201), &"battery": Vector2(185, 263),
	&"legs": Vector2(185, 426), &"tail": Vector2(321, 405), &"hull": Vector2(185, 158),
}

var stats: PlayerState
var selected := &"hull"


static func tint(ratio: float) -> Color:
	# Light means power: healthy parts glow warm, broken ones go dark red.
	if ratio <= 0.0:
		return Color(0.42, 0.1, 0.08)
	return Color(0.86, 0.24, 0.15).lerp(Color(1.0, 0.74, 0.38), clampf(ratio * 1.25 - 0.25, 0.0, 1.0))


func _ready() -> void:
	custom_minimum_size = Vector2(370, 440)


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		var id := part_at(event.position)
		if id != &"" and id != selected:
			_select(id)


func part_at(at: Vector2) -> StringName:
	for id in ORDER:
		for area: Rect2 in AREAS[id]:
			if area.has_point(at):
				return id
	return &""


func cycle(by: int) -> void:
	_select(ORDER[posmod(ORDER.find(selected) + by, ORDER.size())])


func pick_worst() -> void:
	var worst := &"hull"
	for id in ORDER:
		if stats.health(id) < stats.health(worst):
			worst = id
	_select(worst)


func _select(id: StringName) -> void:
	selected = id
	picked.emit(id)
	queue_redraw()


func _draw() -> void:
	for id in [&"hull", &"tail", &"legs", &"battery", &"internals", &"optics"]:
		var color := tint(stats.health(id))
		var lit: bool = id == selected
		if id == &"tail":
			_draw_tail(color, lit)
		else:
			for area: Rect2 in AREAS[id]:
				var shade := 0.34 if id == &"hull" else 0.62
				draw_rect(area, Color(color.darkened(1.0 - shade - (0.14 if lit else 0.0)), 1.0))
				draw_rect(area, Color(1, 1, 1, 0.95) if lit else Color(color, 0.8), false, 2.0)
	for x in [150, 200]:
		draw_rect(Rect2(x, 58, 20, 10), tint(stats.health(&"optics")))
	for id in LABELS:
		_label(LABELS[id], "%d%%" % ceili(stats.health(id) * 100.0), id == selected)


func _draw_tail(color: Color, lit: bool) -> void:
	var curve := Curve2D.new()
	curve.add_point(Vector2(262, 278), Vector2.ZERO, Vector2(40, 0))
	curve.add_point(Vector2(324, 330), Vector2(0, -34), Vector2(0, 30))
	curve.add_point(Vector2(321, 384), Vector2(0, -20))
	draw_polyline(curve.get_baked_points(), Color(1, 1, 1, 0.95) if lit else Color(color, 0.8), 11.0, true)
	draw_polyline(curve.get_baked_points(), color.darkened(0.3), 7.0, true)
	var head := Rect2(290, 384, 62, 32)
	draw_rect(head, Color(color.darkened(0.24 if lit else 0.38), 1.0))
	draw_rect(head, Color(1, 1, 1, 0.95) if lit else Color(color, 0.8), false, 2.0)
	for x in [304, 330]:
		draw_rect(Rect2(x, 416, 8, 14), color)


func _label(at: Vector2, text: String, lit: bool) -> void:
	var font := get_theme_default_font()
	var wide := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 15).x
	var spot := at - Vector2(wide * 0.5, 0)
	draw_string_outline(font, spot, text, HORIZONTAL_ALIGNMENT_LEFT, -1, 15, 5, Color(0, 0, 0, 0.75))
	draw_string(font, spot, text, HORIZONTAL_ALIGNMENT_LEFT, -1, 15, Color.WHITE if lit else Color(0.9, 0.92, 0.94, 0.85))
