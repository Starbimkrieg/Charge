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
	p.stats.unlock(&"test_upgrade")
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
	check(p.stats.has_upgrade(&"test_upgrade") and is_equal_approx(p.stats.cable_length, 8.0), "and upgrades")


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
