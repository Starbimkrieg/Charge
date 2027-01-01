# Trickle Charge

Working title. A grimdark 3D metroidvania about a very small robot and its charger tail.

This is the first prototype: movement, the camera, the tail and body damage, in a greybox kitchen.

## Play it

1. Install [Godot 4.8](https://godotengine.org/download) (the standard version, not .NET).
2. Open Godot, choose **Import**, and pick `project.godot` in this folder.
3. Press **F5**.

Try to get from the floor socket to the glowing socket on the far island. Open drawers are
steps, metal handles and rails can be hooked, and the gap has to be swung across.

On the way, pick up the magnetic feet on the counter. Then walk into the gleaming chrome on the
fridge, near the start, and keep walking up. Only chrome grips, and it uses charge.

| Control | Action |
| --- | --- |
| WASD / mouse | Move / look |
| Space | Jump. While swinging or on a wall: let go with a hop |
| E | Lift the plug, put it down, or let go of a hook |
| Right click (hold) | Aim. Green catches, red bounces |
| Left click | Throw, or slam the plug into a nearby socket |
| Left click (hold) while hooked | Pull |
| Q (hold) while hooked | Let out cable |
| Tab | Body status. Hover over a part for details. The game keeps running |
| R / H / Esc | Restart / hide help / free the mouse |

Gamepads work too: sticks, A to jump, X for the plug, triggers to aim and throw or pull,
left shoulder to let out cable, Y for body status and the D-pad to pick a part.

There is no repair yet, so press R for a fresh robot.

## Where things are

| File | What it does |
| --- | --- |
| `scripts/player_state.gd` | Battery, tail numbers and what damage does. **Tune cable length, winch and throw here** |
| `scripts/upgrade.gd` | Every upgrade: name, power cost, how to use it. **Tune magnet drain here** |
| `scripts/upgrade_pickup.gd` | An upgrade lying in the level |
| `scripts/body_part.gd` | One damageable part: health, weaknesses, recent hits |
| `scripts/tail.gd` | The tail: throwing, catching, pulling, letting go |
| `scripts/cable_path.gd` | Keeps the cable solid: which corners and bars it is bent around |
| `scripts/cable.gd` | How the cable looks. Has no effect on gameplay |
| `scripts/player.gd` | Movement, falling, landing, climbing ledges, magnetic feet, sockets. Fall damage numbers are at the top |
| `scripts/status_screen.gd` | The Tab screen. The picture itself is `robot_diagram.gd` |
| `scripts/camera_rig.gd` | Third-person camera |
| `scripts/grey_block.gd` | Resizable building block, with its surface and whether it can be hooked |
| `scenes/kitchen.tscn` | The level |

1 unit is 10 cm in the real world, so the robot is 1 unit tall. Movement is measured against
the player's `up`, never world Y, so walls and ceilings can become floors. Magnetic feet change `up`
to match any block whose surface is `chrome`.

## Tests

The tests play the real level with simulated buttons:

```
godot --headless --fixed-fps 120 tests/run.tscn
```

Add `-- swing` (or any other word) to run only the matching tests.
