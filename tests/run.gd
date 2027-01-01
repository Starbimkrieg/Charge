extends Node
## Plays the real kitchen scene with simulated buttons and checks the rules of the tail.
## godot --headless --fixed-fps 120 tests/run.tscn
## Add `-- name` to run only the tests whose name contains that word.

var level: Node3D
var p: Player
var t: Tail
var failures := 0
var checks := 0


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	SaveGame.path = "user://test_save.json"
	var only := OS.get_cmdline_user_args()
	for m in get_script().get_script_method_list():
		var test: String = m.name
		if not test.begins_with("test_") or (not only.is_empty() and not test.contains(only[0])):
			continue
		print("\n", test)
		await _fresh()
		await call(test)
		for a in InputMap.get_actions():
			Input.action_release(a)
	SaveGame.erase()
	print("\n%d checks, %d failed" % [checks, failures])
	get_tree().quit(1 if failures else 0)


func check(ok: bool, what: String) -> void:
	checks += 1
	if not ok:
		failures += 1
	print("  ", "ok    " if ok else "FAIL  ", what)


## Loads the level as if the game was just started, with or without the last save.
func _fresh(keep_save := false) -> void:
	if level:
		level.queue_free()
		await get_tree().process_frame
	if not keep_save:
		SaveGame.erase()
	level = load("res://scenes/kitchen.tscn").instantiate()
	add_child(level)
	p = level.get_node("Player")
	t = p.tail
	await steps(10)


func steps(n: int) -> void:
	for i in n:
		await get_tree().physics_frame


func seconds(s: float) -> void:
	await steps(int(s * 120))


func tap(action: String) -> void:
	Input.action_press(action)
	var e := InputEventAction.new()
	e.action = action
	e.pressed = true
	Input.parse_input_event(e)
	await steps(2)
	e = e.duplicate()
	e.pressed = false
	Input.parse_input_event(e)
	Input.action_release(action)
	await steps(2)


func until(condition: Callable, limit := 5.0) -> bool:
	for i in int(limit * 120):
		if condition.call():
			return true
		await get_tree().physics_frame
	return condition.call()


## Puts the robot somewhere, standing, with the plug stowed.
func place(at: Vector3, look := Vector3.FORWARD) -> void:
	p.mode = Player.Mode.NORMAL
	p.global_position = at
	p.velocity = Vector3.ZERO
	p._airborne = false
	t.stow()
	p._align()
	t.reset_cable()
	p.camera.face(look)
	await steps(30)


## Points the camera so the middle of the screen is on `target`.
func look_at(target: Vector3) -> void:
	for i in 40:
		var d := (target - p.camera.lens.global_position).normalized()
		p.camera.yaw = atan2(-d.x, -d.z)
		p.camera.pitch = asin(clampf(d.y, -0.97, 0.97))
		await get_tree().physics_frame


## Lift, aim and throw using only the real controls.
func throw_with_controls(target: Vector3) -> void:
	await tap("plug")
	Input.action_press("aim")
	await seconds(0.4)
	await look_at(target)
	await tap("fire")
	Input.action_release("aim")
	await until(func(): return t.state != Tail.State.FLYING, 2.0)


# --- Movement ----------------------------------------------------------------

func test_walk_and_jump() -> void:
	await place(Vector3(0, 0.05, 4))
	var start := p.global_position
	Input.action_press("move_forward")
	await seconds(1.0)
	Input.action_release("move_forward")
	check(start.z - p.global_position.z > 3.5, "walks where the camera faces")
	await seconds(0.3)
	check(p.velocity.length() < 0.1, "stops when the stick is released")
	var ground := p.global_position.y
	var top := ground
	Input.action_press("jump")
	for i in 60:
		await get_tree().physics_frame
		top = maxf(top, p.global_position.y)
	Input.action_release("jump")
	check(absf(top - ground - 1.5) < 0.25, "jumps about 1.5 units (%.2f)" % (top - ground))


func test_any_surface_can_be_down() -> void:
	# The left wall as a floor: +X is up.
	p.up = Vector3.RIGHT
	await place(Vector3(-15.9, 12, 5))
	await seconds(1.0)
	check(p.is_on_floor(), "stands on a wall")
	check(p.camera.lens.global_basis.y.dot(Vector3.RIGHT) > 0.5, "camera horizon follows")
	var start := p.global_position
	Input.action_press("move_forward")
	await seconds(0.8)
	Input.action_release("move_forward")
	check(p.global_position.distance_to(start) > 2.5 and p.is_on_floor(), "walks along the wall")
	await tap("plug")
	check((t.head_pos - p.global_position).dot(Vector3.RIGHT) > 1.0, "holds the plug over its head on the wall")


func test_pushes_small_things() -> void:
	var can: RigidBody3D = level.get_node("Props/TinCan")
	var tin: RigidBody3D = level.get_node("Props/HeavyTin")
	var can_at := can.global_position
	var tin_at := tin.global_position
	await place(Vector3(-9, 0.05, 7.3))
	Input.action_press("move_forward")
	await seconds(1.0)
	await place(Vector3(-4, 0.05, 8.3))
	await seconds(1.0)
	Input.action_release("move_forward")
	check(can.global_position.distance_to(can_at) > 1.0, "shoves a small can along")
	check(tin.global_position.distance_to(tin_at) < 0.3, "but not a heavy tin")


# --- Plug and battery --------------------------------------------------------

func test_plug_cycle() -> void:
	check(p.is_charging(), "starts plugged in")
	await tap("plug")
	check(t.state == Tail.State.CARRIED, "unplugging leaves the plug in hand")
	await tap("plug")
	check(t.state == Tail.State.STOWED, "can put it down")
	await tap("plug")
	check(t.state == Tail.State.CARRIED and t.head_pos.y > p.global_position.y + 1.0, "can lift it overhead")
	p.stats.battery = 50.0
	await tap("fire")
	check(p.mode == Player.Mode.SLAMMING, "fire near a socket slams the plug in")
	await seconds(1.0)
	check(p.is_charging() and p.stats.battery > 55.0, "and it charges")


func test_free_to_move_while_charging() -> void:
	p.stats.battery = 20.0
	var at := p.global_position
	p.camera.face(Vector3.RIGHT)
	Input.action_press("move_forward")
	await seconds(1.5)
	Input.action_release("move_forward")
	var moved := p.global_position.distance_to(at)
	check(moved > 1.2, "can walk around while plugged in (%.1f)" % moved)
	check(t.path.length() < p.stats.plugged_length + 0.1, "but only as far as the short cable allows (%.1f)" % t.path.length())
	check(p.is_charging() and p.stats.battery > 35.0, "and keeps charging")
	await tap("jump")
	check(p.velocity.y > 1.0 and p.is_charging(), "can jump without unplugging")
	Input.action_press("move_forward")
	await seconds(1.0)
	Input.action_release("move_forward")
	await tap("plug")
	check(not p.is_charging(), "E yanks the plug out from a distance")
	check(await until(func(): return t.state == Tail.State.STOWED, 1.5), "and reels it home")


func test_battery_death() -> void:
	await place(Vector3(0, 0.05, 4))
	await tap("plug")
	p.stats.battery = 0.01
	await seconds(0.5)
	check(p.mode == Player.Mode.ASLEEP, "falls asleep at zero")
	check(t.state == Tail.State.LOOSE, "and drops the plug")
	await seconds(3.2)
	check(p.is_charging() and p.global_position.x < -14.0, "wakes at the last socket, plugged in")
	check(p.stats.battery < 20.0, "with very little charge")


# --- Light means power -------------------------------------------------------

func test_light_follows_the_battery() -> void:
	await place(Vector3(0, 0.05, 4))
	var robot: RobotVisual = p.get_node("Robot")
	var brightness: Array[float] = []
	var reach: Array[float] = []
	# Stays above the level where the lamp starts to falter.
	for charge in [1.0, 0.6, 0.25]:
		p.stats.battery = p.stats.max_battery * charge
		await steps(4)
		brightness.append(robot._beam.light_energy)
		reach.append(robot._beam.spot_range)
	check(brightness[0] > brightness[1] and brightness[1] > brightness[2], "the lamp dims as the battery drains")
	check(reach[0] > reach[1] and reach[1] > reach[2], "and reaches less far")
	check(robot._cells[0].emission_energy_multiplier > 2.0 and robot._cells[1].emission_energy_multiplier < 0.1,
			"at a quarter charge, one of the four back lights is left")
	p.stats.battery = 0.01
	await until(func(): return p.mode == Player.Mode.ASLEEP, 2.0)
	await steps(4)
	check(robot._beam.light_energy == 0.0 and robot._lamp.light_energy == 0.0
			and robot._cells[0].emission_energy_multiplier == 0.0, "asleep, it is dark")


func test_only_power_shines_warm() -> void:
	await steps(4)
	for s: Socket in get_tree().get_nodes_in_group("sockets"):
		if s is FaultySocket:
			check(s._light.light_energy > 1.0, "%s surges with light" % s.name)
		elif s.gives_power:
			check(s._light.light_energy > 2.0, "%s is lit" % s.name)
		else:
			check(s._light.light_energy == 0.0, "%s has no power, so it is dark" % s.name)


func test_hard_landing_cannot_cancel_sleep() -> void:
	await place(Vector3(0, 0.05, 4))
	p._fall_asleep()
	p._land(30.0)
	check(p.mode == Player.Mode.ASLEEP, "stays asleep through a hard landing")


# --- Throwing ----------------------------------------------------------------

func test_reticle_never_lies() -> void:
	var targets := {
		"drawer lip": Vector3(-8, 3.5, -1.6), "blank drawer front": Vector3(-8, 2.5, -1.6),
		"rail": Vector3(-9, 2.6, 8.5), "floor": Vector3(-6, 0, 3), "far away": Vector3(-8, 8, 18),
		"sugar cube": Vector3(-11, 0.3, 3),
	}
	var want := {"drawer lip": "catches", "blank drawer front": "nothing to grip", "rail": "catches",
			"floor": "nothing to grip", "far away": "out of reach"}
	for n in targets:
		await place(Vector3(-8.7, 0.05, 6.5 if n == "rail" else 2.2))
		t.lift()
		await steps(3)
		var guess := t.predict(targets[n], 1.0 / 120.0)
		t.throw_at(targets[n])
		await until(func(): return t.state != Tail.State.FLYING, 3.0)
		check(t.last_result == guess.result and t.head_pos.distance_to(guess.pos) < 0.3,
				"%s: promised '%s', got '%s'" % [n, guess.result, t.last_result])
		if want.has(n):
			check(guess.result == want[n], "%s should be '%s'" % [n, want[n]])


func test_miss_bounces_and_reels_in() -> void:
	await place(Vector3(-8, 0.05, 3.6))
	t.lift()
	await steps(3)
	t.throw_at(Vector3(-8, 2.5, -1.6))
	await until(func(): return t.state == Tail.State.LOOSE, 2.0)
	check(t.state == Tail.State.LOOSE, "bounces off a flat front")
	await seconds(0.8)
	check(t.head_pos.y < 0.4, "falls to the floor")
	await tap("plug")
	check(await until(func(): return t.state == Tail.State.STOWED, 1.5), "E reels it back in")


func test_glancing_hit_fails() -> void:
	var hit := {"collider": level.get_node("Gap/SwingRail"), "normal": Vector3.LEFT, "position": Vector3(9.15, 12.8, -6)}
	check(t.judge_catch(hit, Vector3(10, 2, 0)) == "catches", "square hit on a bar catches")
	check(t.judge_catch(hit, Vector3(0.5, 2, 10)) == "glancing", "glancing hit does not")
	hit = {"collider": level.get_node("Counter/Toaster"), "normal": Vector3.BACK, "position": Vector3(-4.5, 11.1, -7.5)}
	check(t.judge_catch(hit, Vector3(0, 0, -10)) == "too smooth", "polished chrome never catches")


# --- Hooked ------------------------------------------------------------------

func test_cable_is_a_leash() -> void:
	await place(Vector3(-8, 0.05, 0.5))
	t.lift()
	await steps(3)
	t.throw_at(Vector3(-8, 3.5, -1.6))
	await until(func(): return t.state == Tail.State.HOOKED, 2.0)
	check(t.state == Tail.State.HOOKED, "hooks the drawer")
	p.camera.face(Vector3.BACK)
	Input.action_press("move_forward")
	await seconds(4.0)
	Input.action_release("move_forward")
	var out := t.path.length()
	check(out > 5.8 and out < 6.1, "walking away stops at the end of the cable (%.1f)" % out)


func test_swing() -> void:
	await place(Vector3(5.6, 9.05, -6.3), Vector3.RIGHT)
	t.lift()
	await steps(3)
	t.throw_at(Vector3(9.15, 12.8, -6.3))
	await until(func(): return t.state != Tail.State.FLYING, 2.0)
	check(t.state == Tail.State.HOOKED, "hooks the rail from the counter (%s)" % t.last_result)
	Input.action_press("move_forward")
	await until(func(): return not p.is_on_floor(), 2.0)
	var locked := t.length
	var worst := 0.0
	var lowest := 99.0
	for i in 200:
		await get_tree().physics_frame
		worst = maxf(worst, t.path.length() - t.length)
		lowest = minf(lowest, p.global_position.y)
		if p.global_position.x > 11.2 and p.velocity.x > 0.0:
			break
	check(absf(t.length - locked) < 0.01, "cable length locks while swinging")
	check(worst < 0.25, "cable does not stretch (%.2f)" % worst)
	check(lowest > 6.0, "stays off the floor (%.1f)" % lowest)
	check(p.global_position.x > 11.0, "swings across the gap (x = %.1f)" % p.global_position.x)
	var rise := p.velocity.y
	await tap("jump")
	check(t.state != Tail.State.HOOKED and p.velocity.y > rise, "Space lets go mid-swing with a hop")
	await until(func(): return p.is_on_floor(), 2.0)
	Input.action_release("move_forward")
	check(p.global_position.x > 12.4 and p.global_position.y > 8.0, "lands on the island %s" % p.global_position)


func test_pull_light_thing_to_you() -> void:
	await place(Vector3(-11, 0.05, 6.5))
	var cube: RigidBody3D = level.get_node("Props/SugarCube1")
	t.lift()
	await steps(3)
	t.throw_at(cube.global_position)
	await until(func(): return t.state == Tail.State.HOOKED, 2.0)
	check(t.hook_body == cube, "hooks the sugar cube")
	var me := p.global_position
	Input.action_press("fire")
	await seconds(1.5)
	Input.action_release("fire")
	check(cube.global_position.distance_to(p.global_position) < 1.8, "cube comes to the robot (%.1f away)" % cube.global_position.distance_to(p.global_position))
	check(p.global_position.distance_to(me) < 0.5, "robot stays put")


func test_pull_yourself_to_heavy_thing() -> void:
	await place(Vector3(-4, 0.05, 12.3))
	var tin: RigidBody3D = level.get_node("Props/HeavyTin")
	var tin_at := tin.global_position
	t.lift()
	await steps(3)
	t.throw_at(tin_at + Vector3(0, 0.3, 0.9))
	await until(func(): return t.state == Tail.State.HOOKED, 2.0)
	check(t.hook_body == tin, "hooks the heavy tin")
	var before := p.global_position
	var charge := p.stats.battery
	Input.action_press("fire")
	await seconds(1.2)
	Input.action_release("fire")
	check(before.distance_to(p.global_position) > 2.5, "robot is pulled to it (%.1f)" % before.distance_to(p.global_position))
	check(tin.global_position.distance_to(tin_at) < 0.6, "tin barely moves (%.2f)" % tin.global_position.distance_to(tin_at))
	check(charge - p.stats.battery > 1.5, "winching costs charge")


func test_let_out_to_rappel() -> void:
	await place(Vector3(7.6, 0.05, -5))
	t.lift()
	p.global_position.y = 9.5
	await steps(3)
	t.throw_at(Vector3(9.15, 12.8, -5))
	await until(func(): return t.state == Tail.State.HOOKED, 2.0)
	await seconds(1.0)
	var was := t.length
	Input.action_press("let_out")
	await seconds(0.3)
	Input.action_release("let_out")
	check(t.length > was + 1.0, "Q lets out cable (%.1f to %.1f)" % [was, t.length])
	Input.action_press("let_out")
	await seconds(2.0)
	Input.action_release("let_out")
	check(t.length <= p.stats.cable_length + 0.01, "but never more than there is (%.1f)" % t.length)


# --- Solid cable -------------------------------------------------------------

func blocked(a: Vector3, b: Vector3) -> bool:
	var q := PhysicsRayQueryParameters3D.create(a, b, Tail.WORLD)
	return not p.get_world_3d().direct_space_state.intersect_ray(q).is_empty()


## How many pieces of the real cable pass through something solid right now.
func path_clips() -> int:
	if t.state in [Tail.State.STOWED, Tail.State.CARRIED]:
		return 0
	var line := [t.path.head]
	for b in t.path.bends:
		line.append(b.at)
	line.append(t.path.root)
	var bad := int(buried_at(t.head_pos))
	for i in range(1, line.size()):
		bad += int(blocked(line[i - 1], line[i]) or blocked(line[i], line[i - 1]))
	return bad


func buried_at(at: Vector3) -> bool:
	var q := PhysicsPointQueryParameters3D.new()
	q.collision_mask = Tail.WORLD
	q.position = at
	return not p.get_world_3d().direct_space_state.intersect_point(q, 1).is_empty()


## How many points of the visible rope are buried in something solid.
func rope_buried() -> int:
	var bad := 0
	for at in t._cable.points:
		bad += int(buried_at(at))
	return bad


func test_tail_trails_behind() -> void:
	for turn: String in ["move_left", "move_right", "move_back"]:
		await place(Vector3(0, 0.05, 6))
		Input.action_press("move_forward")
		await seconds(1.0)
		var off := t.head_pos - p.global_position
		check(off.dot(p.facing) < -1.0 and off.y < 0.1, "plug drags on the floor behind")
		Input.action_release("move_forward")
		Input.action_press(turn)
		var fastest := 0.0
		var ahead := -INF
		var highest := 0.0
		for i in 90:
			var was := t.head_pos
			await get_tree().physics_frame
			off = t.head_pos - p.global_position
			fastest = maxf(fastest, was.distance_to(t.head_pos) * 60.0)
			ahead = maxf(ahead, off.dot(p.facing))
			highest = maxf(highest, off.y)
		check(fastest < 12.0 and highest < 0.3, "%s does not whip it (%.1f per second, %.2f high)" % [turn, fastest, highest])
		if turn != "move_back": # Turning right round does leave it in front until it is dragged past.
			check(ahead < 0.0, "nor bring it round in front (%.2f)" % ahead)
		Input.action_release(turn)
		await seconds(1.0)
		await _check_still("stowed")
	await place(Vector3(0, 0.05, 6))
	Input.action_press("move_left")
	await seconds(0.5)
	await tap("jump")
	var fastest := 0.0
	for i in 120:
		var was := t.head_pos
		await get_tree().physics_frame
		fastest = maxf(fastest, was.distance_to(t.head_pos) * 60.0)
	Input.action_release("move_left")
	check(fastest < 18.0, "nor does a jump (%.1f per second)" % fastest)


func test_cable_lies_still() -> void:
	await tap("move_back")
	await seconds(2.0)
	await _check_still("plugged in")
	await place(Vector3(0, 0.05, 5))
	await tap("plug")
	await seconds(2.0)
	await _check_still("carried")
	t.drop()
	await seconds(2.0)
	await _check_still("dropped")


## Nothing of the cable or plug may move or turn while the robot stands still.
func _check_still(what: String) -> void:
	var points := t._cable.points.duplicate()
	var turned := t._head.global_basis.get_rotation_quaternion()
	var most := 0.0
	var spin := 0.0
	for i in 120:
		await get_tree().physics_frame
		for k in points.size():
			most = maxf(most, points[k].distance_to(t._cable.points[k]))
		spin = maxf(spin, turned.angle_to(t._head.global_basis.get_rotation_quaternion()))
	check(most < 0.02 and spin < 0.05, "%s cable lies still when the robot does (%.3f, %.3f)" % [what, most, spin])


func test_cable_wraps_and_unwraps() -> void:
	# Hook the island rim, then walk around the island's corner.
	await place(Vector3(13.5, 0.05, 0.5))
	t.lift()
	p.global_position.y = 4.0
	await steps(2)
	t.throw_at(Vector3(13.5, 8.1, -1.9))
	await until(func(): return t.state != Tail.State.FLYING, 2.0)
	check(t.state == Tail.State.HOOKED, "hooks the island rim (%s)" % t.last_result)
	Input.action_press("let_out")
	p.camera.face(Vector3(-1, 0, -0.1))
	Input.action_press("move_forward")
	await seconds(1.2)
	p.camera.face(Vector3(0, 0, -1))
	var most := 0
	for i in 240:
		await get_tree().physics_frame
		most = maxi(most, t.path.bends.size())
	check(most > 0, "cable bends around the corner (%d bends)" % most)
	p.camera.face(Vector3(0, 0, 1))
	await seconds(1.5)
	p.camera.face(Vector3(1, 0, 0.3))
	await seconds(1.2)
	Input.action_release("move_forward")
	check(t.path.bends.is_empty(), "unwraps on the way back (%d bends)" % t.path.bends.size())


func test_throw_over_a_bar_hangs_on_it() -> void:
	# Lob the plug over the towel rail so it misses and drops behind it.
	await place(Vector3(-7, 0.05, 7.0), Vector3.BACK)
	t.lift()
	await steps(3)
	t._set_state(Tail.State.FLYING)
	t.head_pos = p.hand_point()
	t.head_vel = Vector3(0, 12.0, 4.6)
	t.length = p.stats.cable_length
	t.path.reset(t.head_pos, p.attach_point())
	await until(func(): return t.state == Tail.State.LOOSE, 2.0)
	await seconds(1.0)
	check(t.head_pos.z > 8.7, "plug came down behind the rail (z = %.1f)" % t.head_pos.z)
	check(t.path.bends.size() > 0, "cable hangs over the rail (%d bends)" % t.path.bends.size())
	var top := -9.0
	for at in t._cable.points:
		top = maxf(top, at.y)
	check(top > 2.6, "and is drawn hanging over it (%.2f)" % top)
	# Walking away drags the plug up and over, never through.
	p.camera.face(Vector3.FORWARD)
	Input.action_press("move_forward")
	var highest := 0.0
	var clips := 0
	for i in 360:
		await get_tree().physics_frame
		highest = maxf(highest, t.head_pos.y)
		clips += path_clips()
	Input.action_release("move_forward")
	check(highest > 2.4 and t.head_pos.z < 8.5, "walking away pulls the plug over the rail (peak %.1f, z = %.1f)" % [highest, t.head_pos.z])
	check(clips == 0, "without passing through it")


func test_swinging_winds_around_the_bar() -> void:
	await place(Vector3(7.5, 0.05, -6))
	t.lift()
	p.global_position.y = 10.0
	await steps(3)
	t.throw_at(Vector3(9.15, 12.8, -6))
	await until(func(): return t.state == Tail.State.HOOKED, 2.0)
	check(t.state == Tail.State.HOOKED, "hooks the rail")
	# Fling the robot right over the top.
	var most := 0
	var clips := 0
	for i in 300:
		var spoke := (p.attach_point() - Vector3(9.25, 12.8, -6)).normalized()
		p.velocity = Vector3(-spoke.y, spoke.x, 0) * 15.0
		await get_tree().physics_frame
		most = maxi(most, t.path.bends.size())
		clips += path_clips()
	check(most >= 4, "cable winds around the rail (%d bends)" % most)
	check(clips == 0, "and never cuts through it")


func rough_play(run: int) -> void:
	var spots := [Vector3(-9, 0.1, 6.6), Vector3(-8, 3.7, -2.8), Vector3(5, 9.1, -6), Vector3(-5, 9.1, -6.5), Vector3(13.4, 8.4, -5), Vector3(-15, 0.1, 1.5)]
	seed(run)
	var ticks := 0
	var clipped := 0
	var buried := 0
	var out := 0
	var moves := ["move_forward", "move_back", "move_left", "move_right", "jump", "fire", "let_out"]
	for round_index in 7:
		await place(spots[(run + round_index) % spots.size()])
		t.reset_cable()
		p.stats.battery = 100.0
		for id in p.stats.parts:
			p.stats.parts[id].health = 100.0
		t.lift()
		await steps(2)
		if p.mode != Player.Mode.NORMAL or t.state != Tail.State.CARRIED:
			continue
		var aim := Vector3(randf_range(-1, 1), randf_range(-0.2, 1.2), randf_range(-1, 1)).normalized()
		t.throw_at(p.hand_point() + aim * 5.0)
		for part in 9:
			for a in moves:
				if randf() < 0.35:
					Input.action_press(a)
				else:
					Input.action_release(a)
			p.camera.yaw = randf() * TAU
			for i in 40:
				await get_tree().physics_frame
				ticks += 1
				if t.state in [Tail.State.STOWED, Tail.State.CARRIED]:
					continue
				out += 1
				clipped += int(path_clips() > 0)
				if i % 4 == 0:
					buried += rope_buried()
		for a in moves:
			Input.action_release(a)
	check(out > 400, "run %d: cable was out for %d ticks" % [run, out])
	check(clipped == 0, "run %d: cable never passes through anything (%d bad ticks)" % [run, clipped])
	check(buried < out / 4.0 * Cable.COUNT * 0.002, "run %d: visible rope stays out of walls (%d buried points of %d)" % [run, buried, out / 4 * Cable.COUNT])


func test_rough_play_a() -> void:
	for run in 3:
		await rough_play(run)


func test_rough_play_b() -> void:
	for run in range(3, 6):
		await rough_play(run)


func test_rough_play_c() -> void:
	for run in range(6, 9):
		await rough_play(run)


# --- Falling -----------------------------------------------------------------

func drop_from(height: float, holding: bool) -> Dictionary:
	await place(Vector3(12.5, 0.05, 8))
	if holding:
		t.lift()
	p.global_position.y = height
	await steps(2)
	await until(func(): return p.is_on_floor() or p.mode == Player.Mode.TUMBLING, 3.0)
	return p.last_landing.duplicate()


func test_holding_the_plug_means_not_bracing() -> void:
	var safe := await drop_from(5.0, false)
	var risky := await drop_from(5.0, true)
	check(safe.braced and not risky.braced, "only an empty-handed fall is braced")
	check(risky.severity > safe.severity * 2.0, "same drop hurts far more (%.0f vs %.0f)" % [risky.severity, safe.severity])
	check(risky.tumbled and not safe.tumbled, "and costs control")
	check(t.state == Tail.State.LOOSE, "plug is knocked out of its hands")
	check(await until(func(): return p.mode == Player.Mode.NORMAL, 4.0), "gets back up")


func test_jumping_is_free() -> void:
	await place(Vector3(0, 0.05, 4))
	var shown := [0]
	p.landed.connect(func(_r): shown[0] += 1)
	for holding in [false, true]:
		if holding:
			t.lift()
		for i in 2:
			await tap("jump")
			await until(func(): return p.is_on_floor(), 2.0)
			await steps(20)
	await drop_from(1.9, true)
	check(shown[0] == 0, "no landing report after jumps or a 19 cm drop")
	for id in p.stats.parts:
		check(p.stats.parts[id].health == 100.0, "%s untouched" % id)


func test_falls_damage_parts() -> void:
	await drop_from(6.0, false)
	var s := p.stats
	check(s.parts[&"legs"].health < 95.0 and s.parts[&"optics"].health == 100.0, "a braced fall goes into the legs (%.0f%%)" % s.parts[&"legs"].health)
	var legs: float = s.parts[&"legs"].health
	await drop_from(6.0, true)
	check(s.parts[&"hull"].health < 90.0 and s.parts[&"optics"].health < 100.0, "an unbraced one hits everything else")
	check(legs - s.parts[&"legs"].health < 8.0, "and mostly spares the legs")
	check("not braced" in s.parts[&"hull"].history[0].what, "history says why: %s" % s.parts[&"hull"].history[0].what)


func walk_speed() -> float:
	await place(Vector3(0, 0.05, 6))
	Input.action_press("move_forward")
	await seconds(0.6)
	var speed := p.velocity.length()
	Input.action_release("move_forward")
	return speed


func test_broken_legs_mean_crawling() -> void:
	var healthy := await walk_speed()
	p.stats.hurt(&"legs", 50.0, &"impact", "test")
	var limping := await walk_speed()
	p.stats.hurt(&"legs", 500.0, &"impact", "test")
	var crawling := await walk_speed()
	check(healthy > limping and limping > crawling and crawling > 0.5, "slower, then crawling (%.1f, %.1f, %.1f)" % [healthy, limping, crawling])
	await tap("jump")
	check(p.velocity.y < 1.0, "cannot jump")
	check(p.mode == Player.Mode.NORMAL, "but is still alive")
	p.stats.battery = 0.01
	await seconds(3.8)
	check(p.stats.parts[&"legs"].health == PlayerState.WAKE_MINIMUM, "wakes with barely working legs")


func test_status_screen() -> void:
	await place(Vector3(0, 0.05, 4))
	p.stats.hurt(&"legs", 40.0, &"impact", "Fell 60 cm, braced")
	var screen: StatusScreen = level.get_node("StatusScreen")
	await tap("status")
	check(screen.visible and screen._diagram.selected == &"legs", "Tab opens it on the worst part")
	check("Fell 60 cm" in screen._details.text and "slower" in screen._details.text, "with the cause and the effect")
	for id in RobotDiagram.ORDER:
		var move := InputEventMouseMotion.new()
		var spot: Vector2 = RobotDiagram.AREAS[id][0].position + Vector2(5, 5)
		move.position = screen._diagram.get_global_transform_with_canvas() * spot
		move.global_position = move.position
		get_viewport().push_input(move, true)
		await steps(2)
		check(screen._diagram.selected == id and p.stats.parts[id].title in screen._title.text, "hovering shows %s" % id)
	await tap("plug")
	check(t.state == Tail.State.STOWED, "robot ignores tail buttons meanwhile")
	await tap("status")
	check(not screen.visible and not p.hands_off, "Tab closes it")


func test_body_display() -> void:
	await place(Vector3(0, 0.05, 4))
	var body: RobotDiagram = level.get_node("Hud")._body
	check(body.is_visible_in_tree() and not level.get_node("StatusScreen").visible, "the body shows without pressing Tab")
	await seconds(1.0)
	check(body.flash(&"legs") == 0.0, "nothing flashes while nothing hurts")
	p.stats.hurt(&"legs", 10.0, &"impact", "test")
	check(body.flash(&"legs") > 0.9, "a hurt part flashes at once")
	check(body.flash(&"hull") == 0.0, "and only that part")
	await seconds(1.2)
	check(body.flash(&"legs") == 0.0, "then it stops")
	var peaks := 0
	var rising := false
	var last := 0.0
	var lowest := 1.0
	for i in 240:
		p.stats.hurt(&"hull", 0.02, &"heat", "test", true)
		await get_tree().physics_frame
		var now := body.flash(&"hull")
		lowest = minf(lowest, now)
		if rising and now < last:
			peaks += 1
		rising = now > last
		last = now
	check(peaks in [3, 4, 5] and lowest > 0.1, "lasting damage pulses slowly, without going out (%d in 2 s)" % peaks)
	p.stats.parts[&"legs"].health = 100.0
	check(RobotDiagram.wear(p.stats.health(&"legs")) == RobotDiagram.Wear.FINE, "a healthy part looks whole")
	for step in [[59.0, RobotDiagram.Wear.DAMAGED], [29.0, RobotDiagram.Wear.FAILING], [0.0, RobotDiagram.Wear.RUINED]]:
		p.stats.parts[&"legs"].health = step[0]
		check(RobotDiagram.wear(p.stats.health(&"legs")) == step[1], "looks worse at %d%%" % step[0])
	p.stats.repair_fully()
	check(RobotDiagram.wear(p.stats.health(&"legs")) == RobotDiagram.Wear.FINE, "and whole again once repaired")


func test_mid_fall_throw() -> void:
	await place(Vector3(7.5, 0.05, -6))
	p.global_position.y = 10.0
	await steps(3)
	await tap("plug")
	check(t.state == Tail.State.STOWED, "cannot grab the plug once falling")

	await place(Vector3(7.5, 0.05, -6))
	t.lift()
	p.global_position.y = 10.0
	await steps(8)
	check(not p.braced, "falling with the plug in hand")
	t.throw_at(Vector3(9.15, 12.8, -6))
	await until(func(): return t.state != Tail.State.FLYING, 2.0)
	check(t.state == Tail.State.HOOKED and p.braced, "a good throw catches, and frees the legs (%s)" % t.last_result)
	await seconds(1.0)
	check(p.global_position.y > 1.0, "and saves the robot (y = %.1f)" % p.global_position.y)

	await place(Vector3(7.5, 0.05, -6))
	t.lift()
	p.global_position.y = 8.0
	await steps(12)
	t.throw_at(Vector3(7.5, 5, -10))
	await until(func(): return p.is_on_floor() or p.mode == Player.Mode.TUMBLING, 3.0)
	check(not p.last_landing.braced, "a miss still lands unbraced")


# --- Scrap, repair and saving ------------------------------------------------

func progress() -> Progress:
	return level.get_node("Progress")


func pile(pile_name: String) -> ScrapPile:
	return level.get_node("Scrap/" + pile_name)


## Opens the status screen on a part and holds the repair button.
func hold_repair(id: StringName, time: float) -> void:
	var screen: StatusScreen = level.get_node("StatusScreen")
	await tap("status")
	screen._diagram._select(id)
	Input.action_press("fire")
	await seconds(time)
	Input.action_release("fire")
	await tap("status")


func test_scrap_is_picked_up_and_refills() -> void:
	var heap := pile("FloorStart")
	await place(heap.global_position + Vector3(0, 0.05, 2.5))
	check(p.stats.scrap == 0 and heap.visible, "out of reach at first")
	Input.action_press("move_forward")
	await seconds(0.6)
	Input.action_release("move_forward")
	check(p.stats.scrap == heap.amount and not heap.visible, "walking over it picks it up (%d)" % p.stats.scrap)
	heap._wait = 0.01
	await seconds(0.3)
	check(not heap.visible, "does not refill while the robot is close")
	await place(heap.global_position + Vector3(11, 0.05, 1))
	await seconds(0.1)
	check(heap.visible, "but does once it is far away")


func test_every_pile_can_be_collected() -> void:
	for heap: ScrapPile in level.get_node("Scrap").get_children():
		var before := p.stats.scrap
		await place(heap.global_position + Vector3(0, 0.05, 0))
		check(p.stats.scrap == before + heap.amount and p.is_on_floor(), "%s: %d" % [heap.name, heap.amount])


func test_repair() -> void:
	await place(Vector3(0, 0.05, 4))
	p.stats.hurt(&"legs", 20.0, &"impact", "test")
	await hold_repair(&"legs", 1.0)
	check(p.stats.parts[&"legs"].health == 80.0, "no scrap, no repair")
	p.stats.add_scrap(50)
	var cost := p.stats.repair_cost(&"legs")
	await hold_repair(&"legs", 0.75)
	check(p.stats.parts[&"legs"].health == 88.0 and p.stats.scrap == 48, "repairs piece by piece while held (%d%%)" % p.stats.parts[&"legs"].health)
	await hold_repair(&"legs", 3.0)
	check(p.stats.parts[&"legs"].health == 100.0 and p.stats.scrap == 50 - cost, "stops when fixed, at the promised price (%d)" % cost)
	p.stats.hurt(&"optics", 20.0, &"impact", "test")
	Input.action_press("move_forward")
	await seconds(0.3)
	await hold_repair(&"optics", 0.8)
	Input.action_release("move_forward")
	check(p.stats.parts[&"optics"].health == 80.0, "not while walking")


func test_broken_parts_need_a_socket() -> void:
	p.stats.add_scrap(50)
	p.stats.hurt(&"optics", 500.0, &"impact", "test")
	await place(Vector3(0, 0.05, 4))
	await hold_repair(&"optics", 0.8)
	check(p.stats.parts[&"optics"].health == 0.0 and p.stats.scrap == 50, "cannot fix a broken part in the field")
	await _fresh()
	p.stats.add_scrap(50)
	p.stats.hurt(&"optics", 500.0, &"impact", "test")
	await hold_repair(&"optics", 0.8)
	check(p.stats.parts[&"optics"].health > 0.0, "but can while plugged in")


## The whole loop, with real falls, pickups, buttons and sockets.
func test_hurt_collect_repair_quit_resume() -> void:
	await drop_from(6.0, true)
	await until(func(): return p.mode == Player.Mode.NORMAL, 4.0)
	var hurt: float = p.stats.parts[&"hull"].health
	check(hurt < 90.0, "a fall does damage (hull %.0f%%)" % hurt)
	await place(pile("BesideBooks").global_position + Vector3(0, 0.05, 0))
	await hold_repair(&"hull", 0.7)
	var fixed: float = p.stats.parts[&"hull"].health
	check(fixed > hurt and p.stats.scrap < 8, "scrap repairs it (%.0f%%, %d scrap left)" % [fixed, p.stats.scrap])
	p.stats.unlock(&"magnetic_feet")
	p.stats.cable_length += 2.0
	# Plug into the counter socket.
	await place(Vector3(1.5, 9.05, -8.6))
	await tap("plug")
	await tap("fire")
	await seconds(1.0)
	check(p.is_charging(), "plugs in at the counter")
	var scrap := p.stats.scrap
	await _fresh(true)
	check(p.is_charging() and p.socket.name == "CounterSocket" and p.global_position.y > 8.9, "resumes at that socket")
	check(is_equal_approx(p.stats.parts[&"hull"].health, fixed), "with the same hull")
	check(p.stats.parts[&"hull"].history.size() == 1 and "not braced" in p.stats.parts[&"hull"].history[0].what, "and damage history")
	check(p.stats.scrap == scrap and not pile("BesideBooks").visible and pile("Island").visible, "the same scrap, in hand and in the level")
	check(p.stats.has_upgrade(&"magnetic_feet") and is_equal_approx(p.stats.cable_length, 8.0), "and upgrades")


func test_only_sockets_save() -> void:
	# Leave the socket first: unplugging saves too.
	await place(Vector3(0, 0.05, 4))
	await place(pile("FloorStart").global_position + Vector3(0, 0.05, 0))
	check(p.stats.scrap > 0, "carrying scrap")
	await _fresh(true)
	check(p.stats.scrap == 0 and pile("FloorStart").visible, "quitting in the field goes back to the last socket")


func test_dropped_scrap() -> void:
	await place(Vector3(0, 0.05, 4))
	p.stats.add_scrap(20)
	p.stats.hurt(&"legs", 500.0, &"impact", "test")
	p.stats.battery = 0.01
	await seconds(0.5)
	check(p.mode == Player.Mode.ASLEEP and p.stats.scrap == 0, "running out of charge drops all scrap")
	await _fresh(true)
	check(p.stats.battery > 0.0 and p.stats.health(&"legs") > 0.0, "quitting right then still wakes up alive")
	check(p.stats.scrap == 0, "without the scrap")
	await place(Vector3(0, 0.05, 4))
	check(p.stats.scrap == 20, "which still lies where the robot fell")
	progress().save()
	await _fresh(true)
	await place(Vector3(0, 0.05, 4))
	check(p.stats.scrap == 20, "and can only be picked up once")


func test_bad_save_is_kept_aside() -> void:
	var file := FileAccess.open(SaveGame.path, FileAccess.WRITE)
	file.store_string("{ not a save")
	file.close()
	await _fresh(true)
	check(p.is_charging() and p.stats.scrap == 0, "starts fresh instead of crashing")
	check(FileAccess.get_file_as_string(SaveGame.path + ".broken") == "{ not a save", "and keeps the broken file")
	DirAccess.remove_absolute(SaveGame.path + ".broken")


func test_everything_bought_and_found_is_saved() -> void:
	var v := await wake_vendor()
	p.stats.add_scrap(14 - p.stats.scrap)
	check(v.buy(v.items[0], p.stats), "buys a battery cell")
	p.stats.unlock(&"magnetic_feet")
	# Plug into the real socket next to the robot.
	await place(level.get_node("Sockets/IslandSocket").stand_point(Vector3.UP))
	await tap("plug")
	await tap("fire")
	await seconds(1.0)
	check(p.is_charging(), "plugs in on the island")
	await _fresh(true)
	v = level.get_node("Gap/VendingRobot")
	check(p.socket.name == "IslandSocket" and p.stats.max_battery == 120.0 and p.stats.scrap == 0, "resumes with the bigger battery, paid for")
	check(v.awake and v.stock_left(v.items[0]) == 0, "robot is still awake and sold out of it")
	await steps(5)
	check(p.stats.has_upgrade(&"magnetic_feet") and not level.has_node("Upgrades/MagneticFeet"), "magnets still fitted, pickup still gone")
	p.stats.add_scrap(6)
	check("6 scrap" in level.get_node("Hud")._info.text, "pickup message counts only the new scrap")


func test_quitting_asleep_at_the_vendor_resumes_at_a_socket() -> void:
	var v: VendingRobot = level.get_node("Gap/VendingRobot")
	await place(v.port.stand_point(Vector3.UP))
	p.stats.battery = 12.0
	await tap("plug")
	await tap("fire")
	check(await until(func(): return p.mode == Player.Mode.ASLEEP, 3.0), "gives away its last charge")
	await _fresh(true)
	check(p.is_charging() and p.socket.name == "StartSocket", "resumes at the last live socket")
	check((level.get_node("Gap/VendingRobot") as VendingRobot).port.received > 5.0, "and the robot keeps the charge it was given")


# --- Floor polisher ----------------------------------------------------------

func polisher() -> FloorPolisher:
	return level.get_node("PolisherDen/Polisher")


## Puts the polisher somewhere on its rounds, facing a place.
func put_polisher(at: Vector3, toward: Vector3) -> FloorPolisher:
	var f := polisher()
	f.global_position = at
	f._look_along(toward - at)
	f._round = 2
	f.speed = 0.0
	f.suspicion = 0.0
	f._mercy = 0.0
	f._enter(FloorPolisher.State.PATROL)
	return f


func test_polisher_does_its_rounds() -> void:
	var f := polisher()
	check(f.state == FloorPolisher.State.DOCKED, "starts at its dock")
	var legs := {}
	var back := await until(func():
		legs[f._round] = true
		return legs.size() == f.rounds.size() and f.state == FloorPolisher.State.DOCKED, 60.0)
	check(back, "visits every stop and docks again %s" % [legs.keys()])
	check(f.global_position.distance_to(f.rounds[0].global_position) < 0.8, "right in front of the dock")
	check(f.global_basis.z.x > 0.9, "facing out")
	check(p.stats.health(&"legs") == 1.0, "and leaves a robot elsewhere alone")


func test_polisher_sees_chases_and_hits() -> void:
	var f := put_polisher(Vector3(17, 0, 15.5), Vector3(17, 0, 5))
	await place(Vector3(17, 0.05, 6))
	t.lift()
	check(await until(func(): return f.is_hostile(), 2.5), "notices a robot in its light")
	check(await until(func(): return p.mode == Player.Mode.TUMBLING, 6.0), "and knocks it over")
	check(p.stats.health(&"legs") < 1.0 and p.stats.health(&"hull") < 1.0, "which hurts legs and hull")
	check("floor polisher" in p.stats.parts[&"legs"].history[0].what, "history says: %s" % p.stats.parts[&"legs"].history[0].what)
	check(t.state != Tail.State.CARRIED, "the plug is knocked away")
	var legs := p.stats.health(&"legs")
	await until(func(): return p.mode == Player.Mode.NORMAL, 4.0)
	await seconds(1.0)
	check(p.stats.health(&"legs") == legs, "then it leaves time to get away")


func test_polisher_cannot_see_through_things() -> void:
	# The crate stands between them.
	var f := put_polisher(Vector3(23, 0, 9.0), Vector3(21.5, 0, 0))
	await place(Vector3(21.5, 0.05, 2.5))
	check(not f.can_see(p), "a crate hides the robot")
	p.global_position.x = 27.0
	await steps(2)
	f._look_along(p.global_position - f.global_position)
	check(f.can_see(p), "stepping out does not")
	f._look_along(f.global_position - p.global_position)
	check(not f.can_see(p), "behind its back it sees nothing")


func test_polisher_loses_a_robot_in_the_box() -> void:
	var f := put_polisher(Vector3(25, 0, 9), Vector3(25, 0, 20))
	await place(Vector3(21.6, 0.05, 11.6))
	f._goal = p.global_position
	f._notice()
	check(await until(func(): return not f.is_hostile() and f.state != FloorPolisher.State.STUNNED, 9.0), "gives up the chase")
	check(await until(func(): return f.state == FloorPolisher.State.DOCKED, 30.0), "and goes back to its dock")
	check(p.stats.health(&"legs") == 1.0, "the box keeps it safe")


func test_polisher_stuns_itself() -> void:
	# It rushes at the robot, which steps aside, and hits the crate behind.
	var f := put_polisher(Vector3(15.6, 0, 5.5), Vector3(22, 0, 5.5))
	await place(Vector3(19.1, 0.05, 5.5))
	f._notice()
	f._rush_wait = 0.0
	check(await until(func(): return f.state == FloorPolisher.State.WINDUP, 1.0), "revs up first")
	await seconds(0.5)
	p.camera.face(Vector3.FORWARD)
	Input.action_press("move_forward")
	var hit := await until(func(): return f.state == FloorPolisher.State.STUNNED, 2.0)
	check(hit, "then crashes into the crate")
	check(p.mode == Player.Mode.NORMAL and p.stats.health(&"legs") == 1.0, "stepping aside is enough")
	Input.action_release("move_forward")
	await seconds(f.stun_time - 0.5)
	check(f.state == FloorPolisher.State.STUNNED, "and it is out for a while")


func test_polisher_can_be_outrun() -> void:
	var f := put_polisher(Vector3(22, 0, 1.8), Vector3(10, 0, 1.8))
	await place(Vector3(17.5, 0.05, 1.5), Vector3.LEFT)
	f._notice()
	Input.action_press("move_forward")
	await seconds(4.0)
	Input.action_release("move_forward")
	check(p.stats.health(&"legs") == 1.0, "healthy legs get away")
	check(await until(func(): return not f.is_hostile(), 3.0), "and it will not follow far")
	check(f._in_beat(f.global_position, f.leash + 0.5), "never leaving its area %s" % f.global_position)


func test_polisher_cannot_reach_up() -> void:
	var f := put_polisher(Vector3(21.5, 0, 9.5), Vector3(21.5, 0, 0))
	await place(Vector3(21.5, 0.05, 3.2))
	p.global_position = Vector3(21.5, 2.45, 5.5)
	f._notice()
	check(await until(func(): return not f.is_hostile(), 8.0), "loses interest in a robot on the crate")
	check(p.stats.health(&"legs") == 1.0 and p.global_position.y > 2.0, "which stays safe up there")


func test_polisher_shakes_off_riders() -> void:
	put_polisher(Vector3(18, 0, 15.5), Vector3(18, 0, 0))
	await place(Vector3(18, 2.2, 15.5))
	check(await until(func(): return p.mode == Player.Mode.TUMBLING, 2.0), "throws the robot off its back")
	await until(func(): return p.mode == Player.Mode.NORMAL, 3.0)
	check(p.global_position.y < 0.3, "onto the floor")


func test_polisher_hears_its_dock_being_used() -> void:
	var f := put_polisher(Vector3(17, 0, 1.8), Vector3(0, 0, 1.8))
	var old_home := p.home_socket
	await place(Vector3(26, 0.05, 9), Vector3.RIGHT)
	p.stats.battery = 30.0
	await tap("plug")
	check("owner" in level.get_node("Hud")._prompt.text, "prompt warns: %s" % level.get_node("Hud")._prompt.text)
	await tap("fire")
	check(await until(func(): return p.is_charging(), 1.5), "its dock charges the robot")
	check(await until(func(): return f._is_alert(), 0.5), "but the noise brings the polisher")
	check(await until(func(): return p.mode == Player.Mode.TUMBLING, 15.0), "which throws the robot out")
	check(not p.is_charging() and p.stats.battery > 35.0, "after a little stolen charge (%.0f)" % p.stats.battery)
	check(p.home_socket == old_home, "the robot would still wake at its own socket")


func test_polisher_ignores_a_sleeping_robot() -> void:
	var f := put_polisher(Vector3(17, 0, 15.5), Vector3(17, 0, 5))
	await place(Vector3(17, 0.05, 8))
	p.stats.battery = 0.01
	await until(func(): return p.mode == Player.Mode.ASLEEP, 1.0)
	f._go_home()
	await seconds(2.0)
	check(not f.is_hostile() and p.stats.health(&"legs") == 1.0, "a dormant robot is no threat to it")


func test_polisher_eats_the_cable() -> void:
	# The plug lies across its way, and the robot is out of its sight behind it all.
	var f := put_polisher(Vector3(17, 0, 15), Vector3(17, 0, 5))
	await place(Vector3(20, 0.05, 9.2))
	t.lift()
	await steps(3)
	t.throw_at(Vector3(16.9, 0, 9.2))
	await until(func(): return t.state == Tail.State.LOOSE, 2.0)
	f._round = 3
	check(await until(func(): return t.jaws == f, 6.0), "eats a cable lying in its way")
	check("caught" in level.get_node("Hud")._prompt.text, "and the screen says so: %s" % level.get_node("Hud")._prompt.text)
	var away := p.global_position.distance_to(f.global_position)
	await tap("jump")
	check(t.jaws == f, "jumping does not get rid of it")
	p.camera.face(p.global_position - f.global_position)
	Input.action_press("move_forward")
	check(await until(func(): return p.mode == Player.Mode.TUMBLING, 4.0), "drags the robot in from %.1f, however it runs" % away)
	Input.action_release("move_forward")
	check("Dragged" in p.stats.parts[&"legs"].history[0].what, "and hits it: %s" % p.stats.parts[&"legs"].history[0].what)
	check(p.stats.health(&"tail") < 1.0 and not p.stats.is_cable_cut(), "the cable is chewed but whole")
	check(t.jaws == null and await until(func(): return t.state == Tail.State.STOWED, 3.0), "and comes back out")


func test_polisher_cable_can_be_torn_loose() -> void:
	var f := put_polisher(Vector3(17, 0, 9), Vector3(17, 0, 0))
	await place(Vector3(17, 0.05, 2.8))
	t.swallow(f, f._mouth(), f.reel_speed)
	f._enter(FloorPolisher.State.REEL)
	for i in Tail.TUGS:
		await tap("plug")
	check(t.jaws == null, "a few quick pulls tear the cable loose")
	check(p.mode == Player.Mode.NORMAL and p.stats.health(&"legs") == 1.0, "before it can hit")
	check(p.stats.health(&"tail") < 1.0, "at a price (%d%%)" % roundi(p.stats.health(&"tail") * 100))
	check(f.is_hostile(), "and it is not pleased")
	check(await until(func(): return t.state == Tail.State.STOWED, 2.0), "the plug comes home")


func test_polisher_cutting_the_cable_frees_the_robot() -> void:
	var f := put_polisher(Vector3(17, 0, 9), Vector3(17, 0, 0))
	await place(Vector3(17, 0.05, 2.8))
	t.swallow(f, f._mouth(), f.reel_speed)
	f._enter(FloorPolisher.State.REEL)
	await steps(5)
	p.stats.parts[&"tail"].health = 0.0
	await steps(5)
	check(t.state == Tail.State.CUT and t.jaws == null and f.state != FloorPolisher.State.REEL, "a cut cable ends it")


func test_polisher_can_snap_a_frayed_cable() -> void:
	var f := put_polisher(Vector3(17, 0, 9), Vector3(17, 0, 0))
	await place(Vector3(17, 0.05, 2.8))
	p.stats.parts[&"tail"].health = 1.0
	t.swallow(f, f._mouth(), f.reel_speed)
	f._enter(FloorPolisher.State.REEL)
	check(await until(func(): return t.state == Tail.State.CUT, 2.0), "a frayed cable snaps in its grip")
	check(p.mode == Player.Mode.NORMAL, "before the robot is hit")


func test_polisher_chokes_on_a_block() -> void:
	var f := put_polisher(Vector3(17, 0, 13), Vector3(17, 0, 0))
	f._round = 3
	var block: Prop = level.get_node("PolisherDen/BlockByTheTin")
	block.global_position = Vector3(17, 0.37, 10)
	check(await until(func(): return f.state == FloorPolisher.State.STUNNED, 4.0), "a block under its brushes knocks it out")
	check(not block.visible, "the block is gone")
	await seconds(f.jam_time - 0.5)
	check(f.state == FloorPolisher.State.STUNNED, "for a few seconds")
	check(await until(func(): return f.state != FloorPolisher.State.STUNNED, 1.0), "then it starts up again")
	block._gone = 0.1
	check(await until(func(): return block.visible, 1.0) and block.global_position.distance_to(Vector3(14.6, 0.37, 10.6)) < 0.3, "another block turns up where it was")


func test_polisher_block_dragged_by_the_tail() -> void:
	# The way to do it in play: hook a block and pull it across while being chased.
	var f := put_polisher(Vector3(17, 0, 13.5), Vector3(17, 0, 0))
	await place(Vector3(17, 0.05, 4))
	var block: Prop = level.get_node("PolisherDen/BlockByTheTin")
	block.global_position = Vector3(17, 0.37, 8.5)
	await steps(10)
	t.lift()
	await steps(3)
	t.throw_at(block.global_position)
	await until(func(): return t.state != Tail.State.FLYING, 2.0)
	check(t.hook_body == block, "hooks the block (%s)" % t.last_result)
	f._rush_wait = 9.0
	f._notice()
	f._rush_wait = 9.0
	check(await until(func(): return f.state == FloorPolisher.State.STUNNED, 5.0), "the polisher runs into it and jams")
	check(t.hook_body == null and p.stats.health(&"legs") == 1.0, "the plug lets go and the robot is fine")


func test_polisher_handle_is_easy_to_hook() -> void:
	var f := polisher()
	var caught := 0
	var tries := 0
	# From behind and the sides, aiming a bit off on purpose.
	for from in [Vector3(0, 0, 4.5), Vector3(3, 0, 3.5), Vector3(-3, 0, 3.5), Vector3(3.8, 0, 1.2)]:
		for off in [Vector3.ZERO, Vector3(0, 0.35, 0), Vector3(0, -0.35, 0), Vector3(0.6, 0, 0), Vector3(-0.6, 0, 0)]:
			put_polisher(Vector3(17, 0, 8), Vector3(17, 0, 0))
			f._mercy = 99.0
			f._enter(FloorPolisher.State.STUNNED)
			f._out_for = 99.0
			p.global_position = f.to_global(from) + Vector3.UP * 0.05
			p.velocity = Vector3.ZERO
			t.stow()
			await steps(4)
			t.lift()
			await steps(3)
			t.throw_at(f.to_global(Vector3(0, 2.5, 1.2) + off))
			await until(func(): return t.state != Tail.State.FLYING, 2.0)
			tries += 1
			caught += int(t.state == Tail.State.HOOKED)
	check(caught >= tries - 2, "%d of %d rough throws catch" % [caught, tries])
	# Towed along behind it.
	put_polisher(Vector3(17, 0, 8), Vector3(17, 0, 0))
	await place(Vector3(17, 0.05, 13))
	f._mercy = 99.0
	t.lift()
	await steps(3)
	t.throw_at(f.to_global(Vector3(0, 2.5, 1.2)))
	await until(func(): return t.state != Tail.State.FLYING, 2.0)
	var z := p.global_position.z
	f._round = 4
	await seconds(3.0)
	check(z - p.global_position.z > 2.0, "and it tows the robot along (%.1f)" % (z - p.global_position.z))
	check(t.state == Tail.State.HOOKED and t.jaws == null, "without eating that cable")


# --- The whole route ---------------------------------------------------------

func hook_and_climb(target: Vector3, height: float) -> void:
	await throw_with_controls(target)
	check(t.state == Tail.State.HOOKED, "throw at %s catches (%s)" % [target, t.last_result])
	Input.action_press("fire")
	var up_there := await until(func(): return p.is_on_floor() and p.global_position.y > height - 0.1, 5.0)
	Input.action_release("fire")
	check(up_there, "pulls itself up to %.1f (y = %.1f)" % [height, p.global_position.y])
	if t.state == Tail.State.HOOKED:
		await tap("plug")
	await until(func(): return t.state == Tail.State.STOWED, 2.0)


func test_climb_to_the_counter_with_real_controls() -> void:
	await place(Vector3(-8, 0.05, 1.5))
	await hook_and_climb(Vector3(-8, 3.45, -1.6), 3.6)
	p.camera.face(Vector3.RIGHT)
	Input.action_press("move_right")
	await seconds(0.1)
	Input.action_release("move_right")
	await hook_and_climb(Vector3(-4.7, 6.2, -2.6), 6.4)
	await hook_and_climb(Vector3(-2.5, 8.9, -4.0), 9.0)


# --- Magnetic feet -----------------------------------------------------------

## Turns the camera so that "forward" goes this way, whatever the robot is standing on.
func steer(direction: Vector3) -> void:
	var local := p.camera._frame.inverse() * direction
	p.camera.yaw = atan2(-local.x, -local.z)


## Holds forward and steers until `done`, or gives up.
func walk(direction: Vector3, done: Callable, limit := 6.0) -> bool:
	Input.action_press("move_forward")
	var ok: bool = await until(func():
		steer(direction)
		return done.call(), limit)
	Input.action_release("move_forward")
	return ok


func on_the_fridge() -> void:
	p.stats.unlock(&"magnetic_feet")
	await place(Vector3(-8, 0.05, 13), Vector3.LEFT)
	Input.action_press("move_forward")
	await until(func(): return p.gripping, 2.0)
	Input.action_release("move_forward")


func test_magnet_pickup_and_fridge_climb() -> void:
	check(not p.stats.has_upgrade(&"magnetic_feet"), "starts without magnetic feet")
	await place(Vector3(1, 9.05, -5.5), Vector3.RIGHT)
	await walk(Vector3.RIGHT, func(): return p.stats.has_upgrade(&"magnetic_feet"), 1.5)
	check(p.stats.has_upgrade(&"magnetic_feet"), "walking into the pickup on the counter fits them")
	await steps(5)
	check(not level.has_node("Upgrades/MagneticFeet"), "and the pickup is gone")
	check("chrome" in level.get_node("Hud")._news.text, "and the screen says how to use them")

	# One held button from the floor, with the camera left alone: forward turns into up.
	await place(Vector3(-8, 0.05, 13), Vector3.LEFT)
	Input.action_press("move_forward")
	check(await until(func(): return p.gripping, 2.0), "walking into the chrome strip grips it")
	check(await until(func(): return p.global_position.y > 8.0, 4.0), "forward keeps going up (y = %.1f)" % p.global_position.y)
	Input.action_release("move_forward")
	check(p.up.is_equal_approx(Vector3.RIGHT) and p.is_on_floor(), "standing on the front of the fridge")
	check(p.camera.lens.global_basis.y.dot(Vector3.RIGHT) > 0.5, "camera rolled with it")
	check(await walk(Vector3.BACK, func(): return p.global_position.z > 15.5), "walks sideways along the chrome")
	check(await walk(Vector3.UP, func(): return not p.gripping), "and up over the top edge")
	await seconds(0.5)
	check(p.up == Vector3.UP and p.is_on_floor() and p.global_position.y > 17.9, "stands upright on top of the fridge %s" % p.global_position)
	check(await walk(Vector3(-1, 0, -0.35), func(): return p.nearby_socket() != null), "and reaches the socket up there")
	for id in p.stats.parts:
		check(p.stats.parts[id].health == 100.0, "%s unhurt" % id)


func test_magnet_needs_the_upgrade_and_chrome() -> void:
	await place(Vector3(-8, 0.05, 13), Vector3.LEFT)
	Input.action_press("move_forward")
	await seconds(1.0)
	check(not p.gripping and p.global_position.y < 0.2, "no grip without the upgrade")
	p.stats.unlock(&"magnetic_feet")
	await place(Vector3(-8, 0.05, 11.2), Vector3.LEFT)
	Input.action_press("move_forward")
	await seconds(1.0)
	Input.action_release("move_forward")
	check(not p.gripping and p.global_position.y < 0.2, "no grip on the dull door beside the strip")
	await on_the_fridge()
	await walk(Vector3.UP, func(): return not p.gripping)
	check(not p.gripping and p.global_position.y > 9.0 and p.global_position.y < 10.5, "the rusted plate lets go (y = %.1f)" % p.global_position.y)
	await steps(5)
	await until(func(): return p.is_on_floor(), 3.0)
	check(p.up == Vector3.UP and p.last_landing.height > 7.0 and p.last_landing.severity > 0.0, "and the fall hurts (%.0f)" % p.last_landing.severity)


func test_magnet_let_go_and_walk_down() -> void:
	await on_the_fridge()
	await walk(Vector3.UP, func(): return p.global_position.y > 3.0)
	await tap("jump")
	check(not p.gripping and p.up == Vector3.UP and p.velocity.x > 2.0, "Space hops off the wall")
	await until(func(): return p.is_on_floor(), 2.0)
	check(p.global_position.y < 0.1, "and lands on the floor")
	await on_the_fridge()
	await walk(Vector3.UP, func(): return p.global_position.y > 3.0)
	check(await walk(Vector3.DOWN, func(): return not p.gripping), "walking down steps back onto the floor")
	await steps(20)
	check(p.up == Vector3.UP and p.is_on_floor() and p.global_position.y < 0.1, "standing upright")


func test_magnet_uses_charge_and_drops_when_empty() -> void:
	await on_the_fridge()
	p.stats.battery = 50.0
	await seconds(2.0)
	var spent := 50.0 - p.stats.battery
	check(p.gripping and p.global_position.distance_to(Vector3(-9.9, p.global_position.y, 13)) < 0.3, "holds still on the wall")
	check(spent > 4.0 and spent < 6.5, "holding on costs charge (%.1f in 2 s)" % spent)
	await walk(Vector3.UP, func(): return p.global_position.y > 7.0)
	p.stats.battery = 0.02
	await steps(5)
	check(p.mode == Player.Mode.ASLEEP and not p.gripping and p.up == Vector3.UP, "an empty battery lets go")
	await until(func(): return p.is_on_floor(), 2.0)
	await steps(5)
	check(p.last_landing.severity > 20.0 and not p.last_landing.braced, "and the fall does unbraced damage (%.0f)" % p.last_landing.severity)
	await seconds(3.0)
	check(p.is_charging() and p.up == Vector3.UP and p.stats.has_upgrade(&"magnetic_feet"), "wakes at the socket, magnets still fitted")


func test_magnet_walks_on_ceilings() -> void:
	# A chrome wall with a chrome ceiling, out on the open floor.
	for part in [[Vector3(2, 2.5, 10), Vector3(0.4, 5, 4)], [Vector3(4.2, 5.2, 10), Vector3(4.8, 0.4, 4)]]:
		var block := GreyBlock.new()
		block.position = part[0]
		block.size = part[1]
		block.surface = &"chrome"
		level.add_child(block)
	p.stats.unlock(&"magnetic_feet")
	await place(Vector3(4, 0.05, 10), Vector3.LEFT)
	await walk(Vector3.LEFT, func(): return p.gripping, 2.0)
	check(await walk(Vector3.UP, func(): return p.up.y < -0.9), "walks from the wall onto the ceiling")
	check(await walk(Vector3.RIGHT, func(): return p.global_position.x > 5.0), "and along it, upside down")
	check(p.gripping and p.is_on_floor(), "still holding on")
	await walk(Vector3.RIGHT, func(): return p.up.x > 0.9 or not p.gripping)
	check(p.gripping and p.up.x > 0.9, "and around the outside edge")


func test_magnet_cable_stays_solid() -> void:
	# Throw from the fridge front, then walk over its top edge with the cable out.
	await on_the_fridge()
	await walk(Vector3.UP, func(): return p.global_position.y > 8.5)
	await walk(Vector3.BACK, func(): return p.global_position.z > 15.5)
	await walk(Vector3.UP, func(): return p.global_position.y > 16.0)
	t.lift()
	await steps(3)
	check(t.head_pos.x > p.global_position.x + 1.0, "holds the plug out from the wall")
	t.throw_at(p.hand_point() + Vector3(3, -2, 0))
	await until(func(): return t.state != Tail.State.FLYING, 2.0)
	var clips := [0]
	await walk(Vector3.UP, func():
		clips[0] += path_clips()
		return not p.gripping)
	check(not p.gripping and p.up == Vector3.UP, "reaches the top with the cable out")
	await walk(Vector3.LEFT, func():
		clips[0] += path_clips()
		return p.global_position.x < -13.0, 2.0)
	check(clips[0] == 0, "cable never passes through the edge (%d bad ticks)" % clips[0])


# --- Testing mode ------------------------------------------------------------

func release_key(code: Key) -> void:
	var e := InputEventKey.new()
	e.physical_keycode = code
	Input.parse_input_event(e)
	await steps(2)


func tap_testing_key() -> void:
	await press_key(KEY_QUOTELEFT)
	await release_key(KEY_QUOTELEFT)


func test_testing_mode_repairs_and_flies() -> void:
	await place(Vector3(0, 0.05, 4))
	for id in p.stats.parts:
		p.stats.hurt(id, 200.0, &"impact", "test")
		p.stats.parts[id].health = 0.0
	p.stats.battery = 5.0
	await tap_testing_key()
	check(p.mode == Player.Mode.FLYING, "backtick switches it on")
	check(p.stats.parts.values().all(func(part): return part.health == 100.0), "repairs every part")
	check(p.stats.battery == p.stats.max_battery, "fills the battery")
	Input.action_press("jump")
	await seconds(1.0)
	Input.action_release("jump")
	await seconds(0.3)
	var at := p.global_position
	check(at.y > 8.0, "Space flies up (%.1f)" % at.y)
	await seconds(1.0)
	check(p.global_position.distance_to(at) < 0.01, "hovers when nothing is pressed")
	check(p.stats.battery == p.stats.max_battery, "without using charge")
	Input.action_press("move_forward")
	await seconds(0.5)
	Input.action_release("move_forward")
	check(at.z - p.global_position.z > 3.0, "flies where the camera faces")
	await press_key(KEY_SHIFT)
	await seconds(1.5)
	await release_key(KEY_SHIFT)
	check(p.global_position.y < 0.1 and p.global_position.y > -0.05, "Shift flies down, and the floor is solid")
	check(p.stats.health(&"legs") == 1.0, "touching down does no damage")


func test_testing_mode_reaches_the_fridge_top() -> void:
	await place(Vector3(-6, 0.05, 14), Vector3.LEFT)
	await tap_testing_key()
	Input.action_press("jump")
	await until(func(): return p.global_position.y > 18.3)
	Input.action_release("jump")
	Input.action_press("move_forward")
	await until(func(): return p.global_position.x < -12.5)
	Input.action_release("move_forward")
	await tap_testing_key()
	await seconds(1.0)
	check(p.mode == Player.Mode.NORMAL and p.is_on_floor() and p.global_position.y > 17.9, "switching off lands on top")
	check(p.stats.health(&"legs") == 1.0, "a short drop is free")


func test_testing_mode_works_from_any_state() -> void:
	await tap_testing_key()
	check(p.mode == Player.Mode.FLYING and not p.is_charging(), "unplugs")
	Input.action_press("jump")
	await seconds(1.0)
	Input.action_release("jump")
	check(p.global_position.y > 6.0 and t.state == Tail.State.STOWED, "and the cable does not hold it back")
	await tap_testing_key()
	check(await until(func(): return p.is_on_floor(), 3.0) and p.stats.health(&"legs") < 1.0, "switching off high up is a real fall")
	await place(Vector3(0, 0.05, 4))
	await tap("plug")
	await tap_testing_key()
	check(t.state == Tail.State.STOWED, "puts the carried plug away")
	await tap_testing_key()
	p._start_tumble()
	await steps(5)
	await tap_testing_key()
	check(p.mode == Player.Mode.FLYING and not p.robot._tumbling, "recovers from a tumble")
	await tap_testing_key()
	p.stats.spend(1000.0)
	await seconds(0.5)
	check(p.mode == Player.Mode.ASLEEP, "asleep with an empty battery")
	await tap_testing_key()
	await seconds(3.5)
	check(p.mode == Player.Mode.FLYING and p.global_position.x > -5.0, "wakes up on the spot")
	check(p.stats.battery == p.stats.max_battery, "fully charged")


func test_testing_mode_lets_go_of_walls() -> void:
	p.stats.unlock(&"magnetic_feet")
	await place(Vector3(-8.5, 0.05, 13), Vector3.LEFT)
	Input.action_press("move_forward")
	var up_wall := await until(func(): return p.gripping and p.global_position.y > 2.0)
	Input.action_release("move_forward")
	await tap_testing_key()
	check(up_wall and not p.gripping and p.up == Vector3.UP and p.mode == Player.Mode.FLYING, "flies upright off a wall")


# --- Vending robot -----------------------------------------------------------

func press_key(code: Key) -> void:
	var e := InputEventKey.new()
	e.physical_keycode = code
	e.pressed = true
	Input.parse_input_event(e)
	await steps(2)


func walk_to(target: Vector3, close := 0.25) -> bool:
	Input.action_press("move_forward")
	var there := await until(func():
		p.camera.face(target - p.global_position)
		return Vector2(target.x - p.global_position.x, target.z - p.global_position.z).length() < close, 4.0)
	Input.action_release("move_forward")
	await seconds(0.3)
	return there


func wake_vendor() -> VendingRobot:
	var v: VendingRobot = level.get_node("Gap/VendingRobot")
	await place(v.port.stand_point(Vector3.UP))
	await tap("plug")
	await tap("fire")
	await until(func(): return v.awake, 6.0)
	await until(func(): return t.state == Tail.State.STOWED, 2.0)
	return v


func test_vendor_whole_trip_with_real_controls() -> void:
	# From the counter: swing over, give charge, wake the robot and buy something.
	var v: VendingRobot = level.get_node("Gap/VendingRobot")
	var hud: Hud = level.get_node("Hud")
	await place(Vector3(5.6, 9.05, -6.3), Vector3.RIGHT)
	await throw_with_controls(Vector3(9.15, 12.8, -6.3))
	check(t.state == Tail.State.HOOKED, "hooks the swing rail")
	p.camera.face(Vector3.RIGHT)
	Input.action_press("move_forward")
	await until(func(): return p.global_position.x > 11.2 and p.velocity.x > 0.0, 4.0)
	await tap("jump")
	await until(func(): return p.is_on_floor(), 2.0)
	Input.action_release("move_forward")
	check(p.global_position.y > 8.0, "lands on the island %s" % p.global_position)
	await until(func(): return p.mode == Player.Mode.NORMAL and t.state == Tail.State.STOWED, 3.0)
	check(await walk_to(v.port.stand_point(Vector3.UP)), "walks up to the robot %s" % p.global_position)
	check("Dormant" in hud._prompt.text, "prompt says it is dormant: %s" % hud._prompt.text)
	await tap("interact")
	check(not v.shop.visible, "it will not trade while dormant")
	await tap("plug")
	check("give it your charge" in hud._prompt.text, "prompt offers to give charge: %s" % hud._prompt.text)
	var before := p.stats.battery
	await tap("fire")
	check(await until(func(): return v.awake, 6.0), "wakes once it has been given enough")
	var gave := before - p.stats.battery
	check(gave > v.port.needed and gave < v.port.needed + 5.0, "at the player's own expense (%.0f)" % gave)
	check(p.stats.scrap == v.wake_gift, "and hands over the scrap in its tray")
	check(await until(func(): return t.state == Tail.State.STOWED, 2.0), "plug comes home by itself")
	check("trade" in hud._prompt.text, "prompt offers a trade: %s" % hud._prompt.text)
	await tap("interact")
	check(v.shop.visible and p.hands_off, "F opens the shop")
	var cable := p.stats.cable_length
	await press_key(KEY_2)
	check(p.stats.cable_length == cable + 1.0 and p.stats.scrap == 0, "2 buys a longer cable for scrap")
	await tap("interact")
	check(not v.shop.visible and not p.hands_off, "F closes it again")


func test_vendor_charge_is_kept_between_visits() -> void:
	var v: VendingRobot = level.get_node("Gap/VendingRobot")
	await place(v.port.stand_point(Vector3.UP))
	await tap("plug")
	await tap("fire")
	await seconds(1.4)
	check(not p.is_charging(), "giving charge does not count as charging")
	await tap("plug")
	var given := v.port.received
	check(given > 5.0 and not v.awake and t.state == Tail.State.CARRIED, "can stop half way (%.0f)" % given)
	await seconds(0.5)
	check(v.port.received == given, "and it keeps what it got")


func test_vendor_can_drain_you_but_is_no_respawn() -> void:
	var v: VendingRobot = level.get_node("Gap/VendingRobot")
	await place(v.port.stand_point(Vector3.UP))
	p.stats.battery = 12.0
	await tap("plug")
	await tap("fire")
	check(await until(func(): return p.mode == Player.Mode.ASLEEP, 3.0), "giving too much puts the player to sleep")
	check(not v.awake and v.port.received > 5.0, "without waking the robot (%.0f)" % v.port.received)
	await seconds(3.3)
	check(p.global_position.x < -14.0 and p.is_charging(), "wakes at the last live socket, charging")


func test_vendor_trades_fairly() -> void:
	var v := await wake_vendor()
	var cell := v.items[0]
	var legs := v.items[2]
	p.stats.scrap = 100
	check(not v.buy(legs, p.stats) and p.stats.scrap == 100, "will not sell legs to healthy legs")
	p.stats.hurt(&"legs", 60.0, &"impact", "test")
	check(v.buy(legs, p.stats) and p.stats.health(&"legs") == 1.0, "spare legs mend broken ones")
	check(p.stats.scrap == 100 - legs.cost, "for the listed price")
	check(v.buy(cell, p.stats) and p.stats.max_battery == 120.0, "a battery cell raises the maximum")
	check(not v.buy(cell, p.stats) and v.refusal(cell, p.stats) == "Sold out", "and there is only one")
	check(not v._samples[cell.id].visible, "its place in the window is empty")
	p.stats.scrap = 1
	p.stats.hurt(&"legs", 60.0, &"impact", "test")
	check(not v.buy(legs, p.stats) and p.stats.scrap == 1, "no credit")
	# Through JSON, the way a save file would.
	var data: Dictionary = JSON.parse_string(JSON.stringify(v.save_state()))
	await _fresh()
	v = level.get_node("Gap/VendingRobot")
	check(not v.awake and v.stock_left(v.items[0]) == 1, "a fresh level starts dormant and fully stocked")
	v.load_state(data)
	check(v.awake and v.stock_left(v.items[0]) == 0 and v.stock_left(v.items[2]) == 1, "saved state comes back")
	check(p.stats.scrap == 0, "without paying the gift twice")


func test_vendor_shop_screen() -> void:
	var v := await wake_vendor()
	var status: StatusScreen = level.get_node("StatusScreen")
	await tap("interact")
	await tap("status")
	check(v.shop.visible and not status.visible and p.hands_off, "Tab does not open a second menu on top")
	var row: Button = v.shop._rows[1]
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.position = row.get_global_transform_with_canvas() * (row.size * 0.5)
	click.global_position = click.position
	click.pressed = true
	get_viewport().push_input(click, true)
	await steps(2)
	click = click.duplicate()
	click.pressed = false
	get_viewport().push_input(click, true)
	await steps(2)
	check(v.stock_left(v.items[1]) == 0 and p.stats.scrap == 0, "clicking a row buys it")
	check(t.state == Tail.State.STOWED, "and the robot keeps its hands still")
	p.camera.face(Vector3.BACK)
	Input.action_press("move_forward")
	check(await until(func(): return not v.shop.visible, 2.0) and not p.hands_off, "walking away closes it")


# --- Cable damage ------------------------------------------------------------

func tail_health() -> float:
	return p.stats.parts[&"tail"].health


func hazard(hazard_name: String) -> Node3D:
	return level.get_node("Hazards/" + hazard_name)


func cut_cable() -> void:
	p.stats.hurt(&"tail", 500.0, &"cut", "test")
	await steps(3)


func test_knife_frays_then_cuts() -> void:
	var knife := hazard("Knife").global_position
	await place(knife + Vector3(0, 0.05, 2.5))
	check(tail_health() == 100.0, "no damage from standing near it")
	Input.action_press("move_forward")
	await until(func(): return p.global_position.z < knife.z + 0.7, 2.0)
	await tap("jump")
	await until(func(): return p.is_on_floor(), 2.0)
	check(p.global_position.z < knife.z - 1.0, "can jump over the knife (%.1f past)" % (knife.z - p.global_position.z))
	await seconds(0.3)
	Input.action_release("move_forward")
	check(tail_health() > 95.0, "a running jump carries the tail over too (%.0f%%)" % tail_health())
	# A slow hop with the plug in hand does not.
	p.stats.parts[&"tail"].health = 100.0
	p.stats.parts[&"tail"].history.clear()
	await place(knife + Vector3(0, 0.05, 2.0))
	t.lift()
	Input.action_press("move_forward")
	await until(func(): return p.global_position.z < knife.z + 0.6, 2.0)
	await tap("jump")
	await seconds(1.5)
	Input.action_release("move_forward")
	var left := tail_health()
	check(left < 97.0 and left > 50.0, "dragging the tail over it frays the cable (%.0f%%)" % left)
	check(p.stats.parts[&"tail"].history.size() == 1 and "knife" in p.stats.parts[&"tail"].history[0].what, "logged as one hit")
	# Hooked to something low behind it, then pulled tight over the edge.
	var bar := GreyBlock.new()
	bar.position = knife + Vector3(0, 0.3, -1.3)
	bar.size = Vector3(2, 0.2, 0.2)
	bar.hook = GreyBlock.Hook.ALWAYS
	level.add_child(bar)
	p.stats.parts[&"tail"].health = 100.0
	await place(knife + Vector3(0, 0.05, 2.5))
	t.lift()
	await steps(3)
	t.throw_at(bar.global_position)
	await until(func(): return t.state != Tail.State.FLYING, 2.0)
	check(t.state == Tail.State.HOOKED, "hooks a bar behind the knife (%s)" % t.last_result)
	p.camera.face(Vector3.BACK)
	Input.action_press("move_forward")
	check(await until(func(): return t.taut, 2.0), "cable goes tight across it")
	var from := tail_health()
	await seconds(0.5)
	check(from > 50.0 and tail_health() < from - 10.0 and t.state == Tail.State.HOOKED, "tight is much worse, but leaves time to react (%.0f%% to %.0f%%)" % [from, tail_health()])
	check(await until(func(): return t.state == Tail.State.CUT, 4.0), "until it is cut through")
	Input.action_release("move_forward")
	check(t.head_pos.distance_to(bar.global_position) < 1.5, "the plug stays on that side")


func test_hot_plate_burns_what_touches_it() -> void:
	var plate := hazard("HotPlate").global_position
	await place(plate + Vector3(1.9, 0.05, 0))
	await seconds(0.5)
	check(p.stats.health(&"legs") == 1.0, "standing beside it does nothing")
	await place(plate + Vector3(0, 0.45, 0))
	await seconds(1.0)
	var legs: float = 1.0 - p.stats.health(&"legs")
	var hull: float = 1.0 - p.stats.health(&"hull")
	check(legs > 0.1 and legs > hull * 2.0 and hull > 0.0, "the legs on it take most of the heat (legs -%.0f%%, hull -%.0f%%)" % [legs * 100, hull * 100])
	check(p.stats.parts[&"legs"].history.size() == 1 and "hot plate" in p.stats.parts[&"legs"].history[0].what, "logged as one burn")
	check(tail_health() < 100.0, "and the tail lying on it burns too")
	check(await until(func(): return t.state == Tail.State.CUT, 6.0), "the cable melts through")
	check(p.stats.health(&"legs") > 0.0, "before the legs are gone (%.0f%%)" % p.stats.parts[&"legs"].health)
	p.stats.parts[&"legs"].health = 0.0
	hull = p.stats.health(&"hull")
	await seconds(1.0)
	check(hull - p.stats.health(&"hull") > 0.15, "with no legs left, the hull lies in it")


func test_heat_varies_by_hazard() -> void:
	var zone: CableHazard = hazard("HotPlate").get_node("Heat")
	check(zone.heat == Heat.Level.BURNING, "the hot plate is in the middle of the scale")
	var ruined_in := []
	for level_of_heat: Heat.Level in [Heat.Level.WARM, Heat.Level.BURNING, Heat.Level.MOLTEN]:
		p.stats.repair_fully()
		await place(zone.global_position + Vector3(0, -0.1, 0))
		p.stats.repair_fully()
		zone.heat = level_of_heat
		await seconds(0.25)
		ruined_in.append(100.0 - p.stats.parts[&"legs"].health)
		zone.heat = Heat.Level.NONE
	check(ruined_in[0] < ruined_in[1] * 0.5 and ruined_in[2] > ruined_in[1] * 5.0, "a quarter second costs the legs %.0f%%, %.0f%% or %.0f%%" % ruined_in)
	check(t.state == Tail.State.CUT, "molten metal goes through cable at once")


func test_slicer_cuts_at_once_and_knocks() -> void:
	var slicer := hazard("Slicer").global_position
	await place(slicer + Vector3(1.6, 0.05, 0), Vector3.LEFT)
	check(tail_health() == 100.0 and p.mode == Player.Mode.NORMAL, "safe beside it")
	t.lift()
	await steps(3)
	t._set_state(Tail.State.FLYING)
	t.head_pos = p.hand_point()
	t.head_vel = Vector3(-7, 5, 0)
	await until(func(): return t.state != Tail.State.FLYING, 2.0)
	await seconds(1.0)
	check(t.state == Tail.State.CUT and t.head_pos.x < slicer.x, "a cable thrown across it is cut at once")
	await seconds(1.0)
	var at := t.head_pos
	await seconds(0.5)
	check(t.head_pos.distance_to(at) < 0.02 and t.head_pos.y < 1.0, "and the plug comes to rest %s" % at)
	var hull: float = p.stats.parts[&"hull"].health
	p.camera.face(Vector3.LEFT)
	Input.action_press("move_forward")
	check(await until(func(): return p.mode == Player.Mode.TUMBLING, 2.0), "walking into it throws the robot")
	Input.action_release("move_forward")
	check(p.stats.parts[&"hull"].health < hull - 10.0, "and hurts")
	check(await until(func(): return p.mode == Player.Mode.NORMAL, 4.0) and p.global_position.x > slicer.x + 1.0, "away from the blade")


func test_cut_cable_and_splice() -> void:
	var hud: Hud = level.get_node("Hud")
	await place(Vector3(0, 0.05, 4))
	await cut_cable()
	check(t.state == Tail.State.CUT and t._lost_cable.visible, "cable comes apart")
	p.camera.face(Vector3.FORWARD)
	Input.action_press("move_forward")
	await seconds(0.8)
	Input.action_release("move_forward")
	await seconds(0.3)
	check(t.head_pos.distance_to(p.global_position) > 2.5, "the plug stays behind")
	check("cm away" in hud._prompt.text, "prompt says where: %s" % hud._prompt.text)
	p.stats.add_scrap(5)
	await tap("plug")
	await tap("fire")
	check(t.state == Tail.State.CUT and p.stats.scrap == 5, "cannot lift, throw or splice from afar")
	check("Cut" in p.repair_problem(&"tail"), "or repair it from the status screen")
	check(await walk_to(t.head_pos, 0.8), "walks back to it")
	p.stats.scrap = 2
	await tap("plug")
	check(t.state == Tail.State.CUT and "3 scrap" in hud._prompt.text, "splicing takes scrap: %s" % hud._prompt.text)
	p.stats.scrap = 30
	await tap("plug")
	check(t.state == Tail.State.CARRIED and p.stats.scrap == 27, "E splices it back on")
	check(tail_health() == 30.0 and is_equal_approx(t.max_length(), 4.5), "weak, and shorter (%.1f)" % t.max_length())
	await tap("plug")
	await hold_repair(&"tail", 7.0)
	check(tail_health() == 100.0 and is_equal_approx(t.max_length(), 6.0), "a full repair brings the length back (%.1f)" % t.max_length())


func test_cut_in_every_state() -> void:
	# Plugged in: the plug stays in the wall.
	var at := t.head_pos
	await cut_cable()
	await seconds(0.5)
	check(not p.is_charging() and t.head_pos == at, "plugged in: charging stops, plug stays in the socket")
	p.stats.scrap = 3
	await tap("plug")
	await tap("fire")
	await seconds(1.0)
	check(p.is_charging(), "and can be spliced and plugged back in on the spot")
	# In the middle of a slam.
	await tap("plug")
	await tap("fire")
	check(p.mode == Player.Mode.SLAMMING, "slamming")
	await cut_cable()
	await seconds(1.0)
	check(p.mode == Player.Mode.NORMAL and t.state == Tail.State.CUT and not p.is_charging(), "mid-slam: never reaches the socket")
	# Swinging.
	p.stats.parts[&"tail"].health = 100.0
	await place(Vector3(7.6, 0.05, -5))
	t.lift()
	p.global_position.y = 9.5
	await steps(3)
	t.throw_at(Vector3(9.15, 12.8, -5))
	await until(func(): return t.state == Tail.State.HOOKED, 2.0)
	await seconds(0.5)
	await cut_cable()
	await until(func(): return p.is_on_floor(), 3.0)
	await seconds(1.5)
	check(p.global_position.y < 0.2 and t.head_pos.y < 0.3, "swinging: robot and plug both fall")


func test_healthy_cable_never_wears_but_frayed_snaps() -> void:
	for health: float in [100.0, 20.0]:
		await place(Vector3(7.6, 0.05, -5))
		p.stats.parts[&"tail"].health = health
		t.lift()
		p.global_position.y = 9.5
		await steps(3)
		t.throw_at(Vector3(9.15, 12.8, -5))
		await until(func(): return t.state == Tail.State.HOOKED, 2.0)
		await seconds(7.0)
		if health == 100.0:
			check(t.state == Tail.State.HOOKED and tail_health() == 100.0, "hanging does nothing to a healthy cable")
		else:
			check(t.state == Tail.State.CUT, "but a badly frayed one gives way")


func test_worn_cable_charges_slowly() -> void:
	var gains := []
	for health: float in [100.0, 40.0]:
		p.stats.parts[&"tail"].health = health
		p.stats.battery = 20.0
		await seconds(1.0)
		gains.append(p.stats.battery - 20.0)
	check(gains[1] < gains[0] * 0.75 and gains[1] > 5.0, "%.1f a second, down to %.1f" % gains)


func test_sleep_and_other_repairs_mend_a_cut() -> void:
	await place(Vector3(0, 0.05, 4))
	await cut_cable()
	p.stats.parts[&"tail"].health = 100.0
	await steps(3)
	check(t.state == Tail.State.STOWED and not t._lost_cable.visible and is_equal_approx(t.max_length(), 6.0), "a tail healed by anything else comes back whole")
	await cut_cable()
	p.stats.repair_fully()
	await steps(3)
	check(t.state == Tail.State.STOWED, "and so does testing mode's full repair")
	await cut_cable()
	p.stats.battery = 0.01
	await seconds(3.8)
	check(p.is_charging() and not t._lost_cable.visible, "running flat with a cut cable still wakes up charging")
	check(tail_health() == 30.0 and is_equal_approx(p.stats.usable_cable(), 4.5), "on a crude, short splice (%.1f)" % p.stats.usable_cable())
	for i in 4:
		p.stats.splice()
	check(p.stats.usable_cable() == PlayerState.SHORTEST_CABLE, "never shorter than %.1f" % p.stats.usable_cable())


func test_cut_cable_is_saved() -> void:
	await cut_cable()
	await steps(10)
	var at := t.head_pos
	await _fresh(true)
	await seconds(1.0)
	check(t.state == Tail.State.CUT and not p.is_charging(), "a save from a cut cable resumes with it cut")
	check(Vector2(t.head_pos.x - at.x, t.head_pos.z - at.z).length() < 0.5, "and the plug where it was")
	check(p.home_socket != null, "and a socket to wake up at")
	p.stats.scrap = 3
	check(await walk_to(t.head_pos + Vector3(0.6, 0, 0), 0.4), "can walk to it")
	await tap("plug")
	check(t.state == Tail.State.CARRIED, "and splice it")
	# A save from before cables could be damaged.
	progress().save()
	var data := SaveGame.read()
	data.robot.erase("cable_lost")
	data.robot.erase("lost_head")
	SaveGame.write(data)
	await _fresh(true)
	check(is_equal_approx(p.stats.usable_cable(), 6.0), "older saves still load")


# --- Broken sockets ----------------------------------------------------------

func test_a_fuse_restores_a_dead_socket() -> void:
	var s: FaultySocket = level.get_node("Sockets/GapSocket")
	await steps(4)
	check(s._light.light_energy == 0.0, "a dead socket is dark")
	await place(s.stand_point(Vector3.UP) + Vector3(0, 0.05, 0.3))
	await tap("interact")
	check(p.nearby_socket() == null and not s.restored, "it takes no plug, and no fuse the robot does not have")
	check("needs a fuse" in s.interact_prompt(p), "and says what it needs")
	await place(level.get_node("Fuses/CuttingBoard").global_position + Vector3(0, 0.05, 0))
	check(p.stats.fuses == 1 and not level.get_node("Fuses/CuttingBoard").visible, "picks up the fuse on the cutting board")
	await place(s.stand_point(Vector3.UP) + Vector3(0, 0.05, 0.3))
	await tap("interact")
	check(s.restored and p.stats.fuses == 0, "F fits it")
	check(s._light.light_energy > 2.0, "and the socket lights up")
	await tap("plug")
	p.stats.battery = 20.0
	await tap("fire")
	await seconds(1.0)
	check(p.is_charging() and p.stats.battery > 25.0, "it charges like any other")
	await _fresh(true)
	s = level.get_node("Sockets/GapSocket")
	check(p.is_charging() and p.socket == s and s.restored, "after quitting, the robot wakes there, still repaired")
	check(p.stats.fuses == 0 and not level.get_node("Fuses/CuttingBoard").visible, "and the fuse stays spent")
	check(not level.get_node("Sockets/FrontSocket").restored, "the other dead socket is still dead")


func test_running_out_keeps_fuses() -> void:
	p.stats.add_fuse()
	await place(Vector3(0, 0.05, 4))
	p.stats.battery = 0.01
	await seconds(4.0)
	check(p.is_charging() and p.stats.fuses == 1, "fuses are not dropped")
	await _fresh(true)
	check(p.stats.fuses == 1, "and are saved")
	# A save from before fuses.
	progress().save()
	var data := SaveGame.read()
	data.robot.erase("fuses")
	data.world.erase("Sockets/GapSocket")
	SaveGame.write(data)
	await _fresh(true)
	check(p.stats.fuses == 0 and not level.get_node("Sockets/GapSocket").restored, "older saves still load")


func test_surging_sockets_throw_the_robot_off() -> void:
	for path in ["Sockets/SurgingCounter", "Sockets/SurgingIsland", "Sockets/SurgingCorner"]:
		var s: FaultySocket = level.get_node(path)
		var home := p.home_socket
		await place(s.stand_point(Vector3.UP) + s.global_basis.z * 0.3 + Vector3(0, 0.05, 0))
		p.stats.repair_fully()
		p.stats.battery = 50.0
		await tap("plug")
		check(p.nearby_socket() == s and "shock" in s.plug_prompt(), "%s warns first" % s.name)
		await tap("fire")
		check(await until(func(): return p.mode == Player.Mode.TUMBLING, 1.5), "plugging in throws the robot off")
		check(p.stats.parts[&"internals"].health == 100.0 - FaultySocket.SHOCK_DAMAGE, "and shocks it, once")
		check(await until(func(): return p.mode == Player.Mode.NORMAL, 4.0), "it gets back up at %s" % p.global_position)
		check(p.global_position.y > s.global_position.y - 1.5, "without being thrown off the edge")
		check(p.stats.battery < 50.0 and p.home_socket == home, "with no charge, and it will not wake up there")
		p.stats.add_fuse()
		await place(s.stand_point(Vector3.UP) + Vector3(0, 0.05, 0))
		await tap("interact")
		check(not s.restored and p.stats.fuses == 1, "a fuse does not help")
		p.stats.fuses = 0
