class_name RobotDiagram
extends Control
## Front view of the robot. Every part is an area that can be hovered. The Tab screen shows it
## large, and the HUD shows it small. Parts flash red when they are hurt, and look more broken
## the less health they have.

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

## How broken a part looks. The steps follow BodyPart.condition().
enum Wear { FINE, DAMAGED, FAILING, RUINED }

## Bright enough to find in a dark room, because the part itself has gone dark.
const RUINED_EDGE := Color(0.72, 0.2, 0.15)
const FLASH := Color(1.0, 0.07, 0.05)
## Seconds a flash takes to fade after the last damage.
const FLASH_TIME := 0.9
## Flashes per second while damage keeps coming. Keep it below 3, faster can trigger seizures.
const FLASH_RATE := 2.0
## Cracks, as fractions of the part's size. Worse parts get more of them.
const CRACKS := [
	[Vector2(0.66, 0.0), Vector2(0.52, 0.28), Vector2(0.66, 0.46), Vector2(0.5, 0.74)],
	[Vector2(0.0, 0.62), Vector2(0.24, 0.5), Vector2(0.36, 0.78), Vector2(0.3, 1.0)],
	[Vector2(1.0, 0.56), Vector2(0.76, 0.66), Vector2(0.82, 0.86), Vector2(0.64, 1.0)],
]
## What the small version cuts away, and how far it shrinks the rest.
const SMALL_CORNER := Vector2(62, 24)
const SMALL_SIZE := Vector2(302, 412)
const SMALL_ZOOM := 0.44

var stats: PlayerState
## The HUD version: no numbers, nothing to select.
var small := false
var selected := &"hull"
## For each part that was just hurt: {"left": seconds still to glow, "age": seconds since it began}
var _flashes := {}


static func tint(ratio: float) -> Color:
	# Light means power: healthy parts glow warm, broken ones go dark red.
	if ratio <= 0.0:
		return Color(0.42, 0.1, 0.08)
	return Color(0.86, 0.24, 0.15).lerp(Color(1.0, 0.74, 0.38), clampf(ratio * 1.25 - 0.25, 0.0, 1.0))


func _ready() -> void:
	stats.part_hurt.connect(_on_part_hurt)
	if small:
		custom_minimum_size = SMALL_SIZE * SMALL_ZOOM
		size = custom_minimum_size
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		selected = &""
	else:
		custom_minimum_size = Vector2(370, 440)


func _process(delta: float) -> void:
	for id: StringName in _flashes.keys():
		_flashes[id].left -= delta
		_flashes[id].age += delta
		if _flashes[id].left <= 0.0:
			_flashes.erase(id)
	queue_redraw()


func _on_part_hurt(part: BodyPart, _amount: float) -> void:
	# Damage that keeps coming goes on pulsing instead of starting over every tick.
	if _flashes.has(part.id):
		_flashes[part.id].left = FLASH_TIME
	else:
		_flashes[part.id] = {"left": FLASH_TIME, "age": 0.0}


## How red a part is right now, from 0 to 1.
func flash(id: StringName) -> float:
	if not _flashes.has(id):
		return 0.0
	var pulse := 0.6 + 0.4 * cos(TAU * FLASH_RATE * _flashes[id].age)
	return pulse * clampf(_flashes[id].left / FLASH_TIME, 0.0, 1.0)


static func wear(ratio: float) -> Wear:
	if ratio <= 0.0:
		return Wear.RUINED
	if ratio < 0.3:
		return Wear.FAILING
	return Wear.DAMAGED if ratio < 0.6 else Wear.FINE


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
	if small:
		draw_set_transform(-SMALL_CORNER * SMALL_ZOOM, 0.0, Vector2.ONE * SMALL_ZOOM)
	for id in [&"hull", &"tail", &"legs", &"battery", &"internals", &"optics"]:
		var color := tint(stats.health(id))
		var lit: bool = id == selected
		if id == &"tail":
			_draw_tail(color, lit)
		else:
			var shade := 0.34 if id == &"hull" else 0.62
			var fill := color.darkened(1.0 - shade - (0.14 if lit else 0.0))
			for area: Rect2 in AREAS[id]:
				_draw_plate(area, id, fill, _edge(color, lit))
	_draw_eyes()
	if small:
		return
	for id in LABELS:
		_label(LABELS[id], "%d%%" % ceili(stats.health(id) * 100.0), id == selected)


func _edge(color: Color, lit: bool) -> Color:
	return Color(1, 1, 1, 0.95) if lit else Color(color, 0.8)


func _draw_plate(area: Rect2, id: StringName, fill: Color, edge: Color) -> void:
	var worn := wear(stats.health(id))
	var red := flash(id)
	if worn == Wear.RUINED:
		fill = Color(0.05, 0.035, 0.035)
		if id != selected:
			edge = RUINED_EDGE
	fill = fill.lerp(FLASH, red)
	edge = edge.lerp(FLASH.lightened(0.35), red)
	var outline := _chipped(area, worn)
	draw_colored_polygon(outline, fill)
	for i in worn:
		var crack := PackedVector2Array()
		for point: Vector2 in CRACKS[i]:
			crack.append(area.position + point * area.size)
		draw_polyline(crack, edge if worn == Wear.RUINED else Color(0.02, 0.02, 0.025), 4.0, true)
	outline.append(outline[0])
	draw_polyline(outline, edge, _line() + red * 3.0, true)


## The small version needs thicker lines to stay visible.
func _line() -> float:
	return 3.5 if small else 2.0


## The outline of a part, with a bite out of one more corner for every step of wear.
func _chipped(area: Rect2, worn: Wear) -> PackedVector2Array:
	var corners: Array[Vector2] = [area.position + Vector2(area.size.x, 0), area.position + Vector2(0, area.size.y),
			area.end, area.position]
	var bite := minf(area.size.x, area.size.y) * 0.3
	var outline := PackedVector2Array()
	# Around the part, as indices into `corners`, which is in the order the corners break.
	var around := [3, 0, 2, 1]
	for i in 4:
		var corner := corners[around[i]]
		if around[i] >= worn:
			outline.append(corner)
			continue
		var back := corner.direction_to(corners[around[i - 1]])
		var on := corner.direction_to(corners[around[(i + 1) % 4]])
		outline.append(corner + back * bite)
		outline.append(corner + (back * 0.75 + on * 0.55) * bite)
		outline.append(corner + (back * 0.3 + on * 0.6) * bite)
		outline.append(corner + on * bite * 1.2)
	return outline


func _draw_eyes() -> void:
	var color := tint(stats.health(&"optics")).lerp(Color.WHITE, flash(&"optics"))
	var ruined := wear(stats.health(&"optics")) == Wear.RUINED
	for x in [150, 200]:
		var eye := Rect2(x, 58, 20, 10)
		if ruined:
			eye = eye.grow_individual(-2, 1, -2, 5)
			draw_line(eye.position, eye.end, RUINED_EDGE, 4.0, true)
			draw_line(Vector2(eye.end.x, eye.position.y), Vector2(eye.position.x, eye.end.y), RUINED_EDGE, 4.0, true)
		else:
			draw_rect(eye, color)


func _draw_tail(color: Color, lit: bool) -> void:
	var worn := wear(stats.health(&"tail"))
	var red := flash(&"tail")
	var edge := (RUINED_EDGE if worn == Wear.RUINED and not lit else _edge(color, lit)).lerp(FLASH.lightened(0.35), red)
	var core := color.darkened(0.3).lerp(FLASH, red)
	var curve := Curve2D.new()
	curve.add_point(Vector2(262, 278), Vector2.ZERO, Vector2(40, 0))
	curve.add_point(Vector2(324, 330), Vector2(0, -34), Vector2(0, 30))
	curve.add_point(Vector2(321, 384), Vector2(0, -20))
	var points := curve.get_baked_points()
	var middle := points.size() / 2
	if worn == Wear.RUINED:
		# Cut through, like the real cable.
		var gap := points.size() / 7
		for piece: PackedVector2Array in [points.slice(0, middle - gap), points.slice(middle + gap)]:
			draw_polyline(piece, edge, 11.0, true)
			draw_polyline(piece, core, 7.0, true)
		_draw_strands(points[middle - gap - 1], 1.0, edge)
		_draw_strands(points[middle + gap], -1.0, edge)
	else:
		draw_polyline(points, edge, 11.0, true)
		draw_polyline(points, core, 7.0, true)
		if worn != Wear.FINE:
			_draw_strands(points[middle], 1.0, edge)
		if worn == Wear.FAILING:
			_draw_strands(points[middle], -1.0, edge)
	_draw_plate(Rect2(290, 384, 62, 32), &"tail", color.darkened(0.24 if lit else 0.38), _edge(color, lit))
	for x in [304, 330]:
		draw_rect(Rect2(x, 416, 8, 14), color.lerp(FLASH, red))


## Frayed wires sticking out of the cable, downwards or upwards.
func _draw_strands(at: Vector2, down: float, color: Color) -> void:
	for x in [-15.0, -4.0, 14.0]:
		draw_line(at, at + Vector2(x, 15.0 * down), color, 3.0, true)


func _label(at: Vector2, text: String, lit: bool) -> void:
	var font := get_theme_default_font()
	var wide := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 15).x
	var spot := at - Vector2(wide * 0.5, 0)
	draw_string_outline(font, spot, text, HORIZONTAL_ALIGNMENT_LEFT, -1, 15, 5, Color(0, 0, 0, 0.75))
	draw_string(font, spot, text, HORIZONTAL_ALIGNMENT_LEFT, -1, 15, Color.WHITE if lit else Color(0.9, 0.92, 0.94, 0.85))
