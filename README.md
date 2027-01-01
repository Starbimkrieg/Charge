# Trickle Charge

Working title. A grimdark 3D metroidvania about a very small robot and its charger tail.

This is the first prototype: movement, the camera and the tail, in a greybox kitchen.

## Play it

1. Install [Godot 4.8](https://godotengine.org/download) (the standard version, not .NET).
2. Open Godot, choose **Import**, and pick `project.godot` in this folder.
3. Press **F5**.

Try to get from the floor socket to the glowing socket on the far island. Open drawers are
steps, metal handles and rails can be hooked, and the gap has to be swung across.

| Control | Action |
| --- | --- |
| WASD / mouse | Move / look |
| Space | Jump. While swinging: let go with a hop |
| E | Lift the plug, put it down, or let go of a hook |
| Right click (hold) | Aim. Green catches, red bounces |
| Left click | Throw, or slam the plug into a nearby socket |
| Left click (hold) while hooked | Pull |
| Q (hold) while hooked | Let out cable |
| R / H / Esc | Restart / hide help / free the mouse |

Gamepads work too: sticks, A to jump, X for the plug, triggers to aim and throw or pull,
left shoulder to let out cable.

## Where things are

| File | What it does |
| --- | --- |
| `scripts/player_state.gd` | Battery and tail numbers. **Tune cable length, winch and throw here** |
| `scripts/tail.gd` | The tail: throwing, catching, pulling, wrapping around corners |
| `scripts/cable.gd` | How the cable looks. Has no effect on gameplay |
| `scripts/player.gd` | Movement, falling, landing, climbing ledges, sockets |
| `scripts/camera_rig.gd` | Third-person camera |
| `scripts/grey_block.gd` | Resizable building block, with its surface and whether it can be hooked |
| `scenes/kitchen.tscn` | The level |

1 unit is 10 cm in the real world, so the robot is 1 unit tall. Movement is measured against
the player's `up`, never world Y, so walls and ceilings can become floors.

## Tests

The tests play the real level with simulated buttons:

```
godot --headless --fixed-fps 120 tests/run.tscn
```

Add `-- swing` (or any other word) to run only the matching tests.
