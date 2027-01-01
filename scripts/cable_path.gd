class_name CablePath
extends RefCounted
## Which corners the cable is bent around, from the plug head to the player.
##
## The rule that keeps it solid: every straight piece must be clear of the world. Whenever
## either end moves, the exact moment a piece first touches something is found and a bend is
## added there. Bends only slide or disappear when the cable can really move that way.

const MAX_STEP := 0.1 ## Ends are advanced in steps smaller than the thinnest bar.
const SLIDE_STEP := 0.07
const MAX_BENDS := 32

class Bend:
	var at: Vector3
	var edge: Vector3 ## Direction of the edge it rests on. The cable may slide along it.

var head := Vector3.ZERO
var root := Vector3.ZERO
var bends: Array[Bend] = []

# The last ends for which every piece was clear.
var _good_head := Vector3.ZERO
var _good_root := Vector3.ZERO
var _query := PhysicsRayQueryParameters3D.new()
var _space: PhysicsDirectSpaceState3D


func _init(mask: int) -> void:
	_query.collision_mask = mask


func reset(new_head: Vector3, new_root: Vector3) -> void:
	head = new_head
	root = new_root
	_good_head = new_head
	_good_root = new_root
	bends.clear()


func step(new_head: Vector3, new_root: Vector3, space: PhysicsDirectSpaceState3D) -> void:
	_space = space
	head = new_head
	root = new_root
	var from_head := _good_head
	var from_root := _good_root
	var far := maxf(from_head.distance_to(head), from_root.distance_to(root))
	var steps := clampi(ceili(far / MAX_STEP), 1, 40)
	for i in steps:
		var t := float(i + 1) / steps
		if not _advance(from_head.lerp(head, t), from_root.lerp(root, t)):
			break
		_straighten()


func length() -> float:
	var total := 0.0
	var at := head
	for b in bends:
		total += at.distance_to(b.at)
		at = b.at
	return total + at.distance_to(root)


## The point the player's end is pulled towards.
func anchor() -> Vector3:
	return head if bends.is_empty() else bends[-1].at


## The point the head's end is pulled towards.
func lead() -> Vector3:
	return root if bends.is_empty() else bends[0].at


func clear(a: Vector3, b: Vector3) -> bool:
	return _ray(a, b).is_empty() and _ray(b, a).is_empty()


# --- Adding bends ------------------------------------------------------------

func _advance(h: Vector3, r: Vector3) -> bool:
	if bends.is_empty():
		var found: Variant = _bend_piece(_good_head, h, _good_root, r, 0)
		if found == null:
			return false
		bends.assign(found)
	else:
		var near_head: Variant = _bend_piece(_good_head, h, bends[0].at, bends[0].at, 0)
		var near_root: Variant = _bend_piece(bends[-1].at, bends[-1].at, _good_root, r, 0)
		if near_head == null or near_root == null or bends.size() > MAX_BENDS:
			return false
		var all: Array[Bend] = []
		all.append_array(near_head)
		all.append_array(bends)
		all.append_array(near_root)
		bends = all
	_good_head = h
	_good_root = r
	return true


## One straight piece whose ends move a0 to a1 and b0 to b1. Returns the bends it picks up
## on the way, or null if it could not be resolved.
func _bend_piece(a0: Vector3, a1: Vector3, b0: Vector3, b1: Vector3, depth: int) -> Variant:
	if clear(a1, b1):
		return []
	if depth > 5 or not clear(a0, b0):
		return null
	var free := 0.0
	var blocked := 1.0
	for i in 14:
		var mid := (free + blocked) * 0.5
		if clear(a0.lerp(a1, mid), b0.lerp(b1, mid)):
			free = mid
		else:
			blocked = mid
	var af := a0.lerp(a1, free)
	var bf := b0.lerp(b1, free)
	var bend := _corner(a0.lerp(a1, blocked), b0.lerp(b1, blocked), af, bf)
	if bend == null:
		return null
	var left: Variant = _bend_piece(af, a1, bend.at, bend.at, depth + 1)
	var right: Variant = _bend_piece(bend.at, bend.at, bf, b1, depth + 1)
	if left == null or right == null:
		return null
	return left + [bend] + right


## `a`-`b` only just touches something; `af`-`bf` only just misses it.
func _corner(a: Vector3, b: Vector3, af: Vector3, bf: Vector3) -> Bend:
	var one := _ray(a, b)
	var two := _ray(b, a)
	if one.is_empty() and two.is_empty():
		return null
	if one.is_empty():
		one = two
	if two.is_empty():
		two = one
	var p1: Vector3 = one.position
	var p2: Vector3 = two.position
	var n1: Vector3 = one.normal
	var n2: Vector3 = two.normal
	var spots := [p1, p2]
	if p1.distance_to(p2) < 0.3:
		spots.push_front((p1 + p2) * 0.5)
	for spot: Vector3 in spots:
		var lift := Geometry3D.get_closest_point_to_segment(spot, af, bf) - spot
		for out: Vector3 in [n1 + n2, lift, n1, n2]:
			if out.length() < 0.00001:
				continue
			for gap in [0.06, 0.1, 0.16]:
				var at: Vector3 = spot + out.normalized() * gap
				if clear(af, at) and clear(at, bf):
					var bend := Bend.new()
					bend.at = at
					bend.edge = n1.cross(n2)
					if bend.edge.length() < 0.1:
						bend.edge = out.cross(b - a)
					bend.edge = bend.edge.normalized()
					return bend
	return null


# --- Removing bends ----------------------------------------------------------

## Tension pulls every bend towards the straight line between its neighbours.
func _straighten() -> void:
	for pass_index in 3:
		var i := 0
		while i < bends.size():
			var a := _good_head if i == 0 else bends[i - 1].at
			var c := _good_root if i == bends.size() - 1 else bends[i + 1].at
			if _relax(bends[i], a, c):
				bends.remove_at(i)
			else:
				i += 1


func _relax(bend: Bend, a: Vector3, c: Vector3) -> bool:
	var pull := Geometry3D.get_closest_point_to_segment(bend.at, a, c) - bend.at
	var dist := pull.length()
	if dist < 0.08 and clear(a, c):
		return true
	if dist < 0.005:
		return false
	var inward := pull / dist * minf(dist, SLIDE_STEP)
	if _try_move(bend, a, c, inward):
		return false
	# Held by an edge. Friction keeps it there unless the pull is mostly sideways.
	var along := pull.dot(bend.edge)
	if absf(along) > dist * 0.55:
		_try_move(bend, a, c, bend.edge * clampf(along, -SLIDE_STEP, SLIDE_STEP))
	return false


func _try_move(bend: Bend, a: Vector3, c: Vector3, by: Vector3) -> bool:
	var to := bend.at + by
	if clear(bend.at, to + by.normalized() * 0.04) and clear(a, to) and clear(to, c):
		bend.at = to
		return true
	return false


func _ray(a: Vector3, b: Vector3) -> Dictionary:
	if a.distance_squared_to(b) < 0.000001:
		return {}
	_query.from = a
	_query.to = b
	return _space.intersect_ray(_query)
