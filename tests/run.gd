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
	print("\n%d checks, %d failed" % [checks, failures])
	get_tree().quit(1 if failures else 0)


func check(ok: bool, what: String) -> void:
	checks += 1
	if not ok:
		failures += 1
	print("  ", "ok    " if ok else "FAIL  ", what)


func _fresh() -> void:
	if level:
		level.queue_free()
		await get_tree().process_frame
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
	await steps(2)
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


# --- Plug and battery --------------------------------------------------------

func test_plug_cycle() -> void:
	check(p.mode == Player.Mode.PLUGGED, "starts plugged in")
	Input.action_press("move_forward")
	var at := p.global_position
	await seconds(0.3)
	Input.action_release("move_forward")
	check(p.global_position.distance_to(at) < 0.01, "charging roots the robot")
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
	check(p.mode == Player.Mode.PLUGGED and p.stats.battery > 55.0, "and it charges")


func test_battery_death() -> void:
	await place(Vector3(0, 0.05, 4))
	await tap("plug")
	p.stats.battery = 0.01
	await seconds(0.5)
	check(p.mode == Player.Mode.ASLEEP, "falls asleep at zero")
	check(t.state == Tail.State.LOOSE, "and drops the plug")
	await seconds(3.2)
	check(p.mode == Player.Mode.PLUGGED and p.global_position.x < -14.0, "wakes at the last socket, plugged in")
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
		"handle": Vector3(-8, 7.6, -3.66), "floor": Vector3(-6, 0, 0), "far away": Vector3(-8, 16, 18),
		"sugar cube": Vector3(-11, 0.3, 3), "counter lip": Vector3(-12, 8.9, -4),
	}
	var want := {"drawer lip": "catches", "blank drawer front": "nothing to grip", "handle": "catches",
			"floor": "nothing to grip", "far away": "out of reach"}
	for n in targets:
		await place(Vector3(-8.5, 0.05, 3.5))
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
	await place(Vector3(-8, 0.05, 6))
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
	var hit := {"collider": level.get_node("Gap/SwingRail"), "normal": Vector3.LEFT, "position": Vector3(10.4, 15, -6)}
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
	var out := t.path_length(p.attach_point())
	check(out > 11.0 and out < 12.3, "walking away stops at the end of the cable (%.1f)" % out)


func test_swing() -> void:
	await place(Vector3(5.6, 9.05, -6.3), Vector3.RIGHT)
	t.lift()
	await steps(3)
	t.throw_at(Vector3(10.4, 14.95, -6.3))
	await until(func(): return t.state == Tail.State.HOOKED, 2.0)
	check(t.state == Tail.State.HOOKED, "hooks the rail from the counter")
	Input.action_press("move_forward")
	await until(func(): return not p.is_on_floor(), 2.0)
	var locked := t.length
	var worst := 0.0
	var lowest := 99.0
	var far := p.global_position.x
	for i in 160:
		await get_tree().physics_frame
		worst = maxf(worst, t.path_length(p.attach_point()) - t.length)
		lowest = minf(lowest, p.global_position.y)
		far = maxf(far, p.global_position.x)
		if p.global_position.x > 13.5 and p.velocity.x > 0.0:
			break
	check(absf(t.length - locked) < 0.01, "cable length locks while swinging")
	check(worst < 0.25, "cable does not stretch (%.2f)" % worst)
	check(lowest > 6.0, "stays off the floor (%.1f)" % lowest)
	check(far > 13.0, "swings across the gap (x = %.1f)" % far)
	var rise := p.velocity.y
	await tap("jump")
	check(t.state != Tail.State.HOOKED and p.velocity.y > rise, "Space lets go mid-swing with a hop")
	await until(func(): return p.is_on_floor(), 2.0)
	Input.action_release("move_forward")
	check(p.global_position.x > 15.0 and p.global_position.y > 8.0, "lands on the island %s" % p.global_position)


func test_pull_light_thing_to_you() -> void:
	await place(Vector3(-11, 0.05, 7))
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
	await place(Vector3(-4, 0.05, 13))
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
	check(before.distance_to(p.global_position) > 3.0, "robot is pulled to it (%.1f)" % before.distance_to(p.global_position))
	check(tin.global_position.distance_to(tin_at) < 0.6, "tin barely moves (%.2f)" % tin.global_position.distance_to(tin_at))
	check(charge - p.stats.battery > 1.5, "winching costs charge")


func test_let_out_to_rappel() -> void:
	await place(Vector3(5.5, 9.05, -5), Vector3.RIGHT)
	t.lift()
	await steps(3)
	t.throw_at(Vector3(10.4, 14.95, -5))
	await until(func(): return t.state == Tail.State.HOOKED, 2.0)
	Input.action_press("move_forward")
	await until(func(): return not p.is_on_floor(), 2.0)
	Input.action_release("move_forward")
	await seconds(1.0)
	var was := t.length
	Input.action_press("let_out")
	await seconds(0.5)
	Input.action_release("let_out")
	check(t.length > was + 2.0, "Q lets out cable (%.1f to %.1f)" % [was, t.length])


# --- Wrapping ----------------------------------------------------------------

func test_cable_wraps_and_unwraps() -> void:
	# Hook the island rim, then walk around the island's corner.
	await place(Vector3(13, 0.05, 3))
	t.lift()
	await steps(3)
	t.throw_at(Vector3(15.4, 8.1, -1.9))
	await until(func(): return t.state == Tail.State.HOOKED, 2.0)
	check(t.state == Tail.State.HOOKED, "hooks the island rim")
	p.camera.face(Vector3(-0.2, 0, -1))
	Input.action_press("move_forward")
	await seconds(1.7)
	Input.action_release("move_forward")
	check(t.bends.size() > 0, "cable bends around the corner (%d bends)" % t.bends.size())
	var straight := t.head_pos.distance_to(p.attach_point())
	check(t.path_length(p.attach_point()) > straight, "and the detour uses up cable")
	p.camera.face(Vector3(0.2, 0, 1))
	Input.action_press("move_forward")
	await seconds(2.0)
	Input.action_release("move_forward")
	check(t.bends.is_empty(), "unwraps on the way back (%d bends)" % t.bends.size())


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


func test_mid_fall_throw() -> void:
	await place(Vector3(7.5, 0.05, -6))
	p.global_position.y = 12.0
	await steps(3)
	await tap("plug")
	check(t.state == Tail.State.STOWED, "cannot grab the plug once falling")

	await place(Vector3(7.5, 0.05, -6))
	t.lift()
	p.global_position.y = 12.0
	await steps(12)
	check(not p.braced, "falling with the plug in hand")
	t.throw_at(Vector3(10.4, 14.95, -6))
	await until(func(): return t.state != Tail.State.FLYING, 2.0)
	check(t.state == Tail.State.HOOKED and p.braced, "a good throw catches, and frees the legs")
	await seconds(1.0)
	check(p.global_position.y > 1.0, "and saves the robot (y = %.1f)" % p.global_position.y)

	await place(Vector3(7.5, 0.05, -6))
	t.lift()
	p.global_position.y = 8.0
	await steps(12)
	t.throw_at(Vector3(7.5, 5, -10))
	await until(func(): return p.is_on_floor() or p.mode == Player.Mode.TUMBLING, 3.0)
	check(not p.last_landing.braced, "a miss still lands unbraced")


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
