# Trickle Charge

Working title. A grimdark 3D metroidvania about a very small robot and its charger tail.

This is the first prototype: movement, the camera, the tail, body damage,
scrap, repair and saving, in a greybox kitchen.

## Play it

1. Install [Godot 4.8](https://godotengine.org/download) (the standard version, not .NET).
2. Open Godot, choose **Import**, and pick `project.godot` in this folder.
3. Press **F5**.

Try to get from the floor socket to the glowing socket on the far island. Open drawers are
steps, metal handles and rails can be hooked, and the gap has to be swung across.

On the way, pick up the magnetic feet on the counter. Then walk into the gleaming chrome on the
fridge, near the start, and keep walking up. Only chrome grips, and it uses charge.

The clean floor beyond the island belongs to a floor polisher, and it guards its dock. You cannot
fight it. Stay out of its headlight, hide behind things or in the cardboard box, climb the crate,
or step aside when it revs up so it crashes and stuns itself. You can steal charge from its dock,
but it hears the plug go in, and you will not wake up there.

Mind your cable: if it drives over it, it eats it and winds you in for a hit. Press E fast to tear
loose. A small block under its brushes does the opposite and knocks it out for a few seconds, so hook
one and drag it across its path. The handle on its back can be hooked too.

| Control | Action |
| --- | --- |
| WASD / mouse | Move / look |
| Space | Jump. While swinging or on a wall: let go with a hop |
| E | Lift the plug, put it down, let go of a hook, or splice a cut cable |
| Right click (hold) | Aim. Green catches, red bounces |
| Left click | Throw, or slam the plug into a nearby socket |
| Left click (hold) while hooked | Pull |
| Q (hold) while hooked | Let out cable |
| Tab | Body status. Hover over a part for details, hold left click to repair it. The game keeps running |
| R | Back to your last save. Hold to erase it and start over |
| H / Esc | Hide help / free the mouse |
| ` (above Tab) | Testing mode on or off: full repair and battery, and flying. Space goes up, Shift goes down |

Gamepads work too: sticks, A to jump, X for the plug, triggers to aim and throw or pull,
left shoulder to let out cable, Y for body status, the D-pad to pick a part and right trigger to repair it.

Testing mode is keyboard only. You can still be hurt in it. Switching it on at a socket, or
plugging in afterwards, saves the repaired robot. Switching it off in the air drops you from that height.

## Scrap, repair and saving

- Walk over scrap to pick it up. Piles fill up again after five minutes.
- Repair parts on the Tab screen while standing still. One scrap repairs 4%. A part at 0% can
  only be repaired while plugged in.
- The game saves while you are plugged in, and when your battery runs out. Quitting anywhere
  else takes you back to your last socket, as it was when you left it.
- Running out of charge drops all your scrap where you fell. Go back for it.

## Body display

The small robot under the battery bar shows every part all the time. A part flashes red while it is
being hurt. Below 60% it cracks, below 30% it cracks further, and at 0% it goes dark and broken. The
Tab screen uses the same picture, with numbers.

## Cable damage

Three hazards on the floor around the start socket are there to test this:

- **Knife:** dragging cable across the edge frays it. Pulled tight, it is cut in about two seconds.
- **Hot plate:** melts cable lying on it in about four seconds, and burns whatever touches it: the legs,
  or the hull once the robot is down.
- **Slicer:** cuts any cable at once, and throws the robot if it gets too close.

Every hot thing has a heat level, from a warm radiator to molten metal. The hot plate is the middle one.

A worn cable charges slowly. Below 30% it also wears out while swinging or winching, and can snap.
A healthy cable never does.

A cut cable cannot charge, throw or swing. Walk to the plug and press E to splice it back on for
3 scrap. Each splice costs 15 cm of cable until the tail is repaired to 100%. Running out of charge
also gets you a splice, along with the usual loss of scrap.

## Broken sockets

- **Dead** sockets are dark. Stand in front of one and press F to fit a fuse. From then on it is a
  normal socket: it charges, saves, and the robot can wake up there.
- **Surging** sockets flicker and spark. Plugging in shocks the robot's internals and throws it off.
  Nothing in the game can repair them yet.

There are two dead sockets and two fuses in the kitchen. Running out of charge does not cost fuses.

## Where things are

| File | What it does |
| --- | --- |
| `scripts/player_state.gd` | Battery, tail numbers and what damage does. **Tune cable length, winch and throw here** |
| `scripts/scrap_pile.gd` | Scrap to pick up. Set `amount` and `refill_time` on each pile in the level |
| `scripts/progress.gd` | What gets saved, when, and how it is put back |
| `scripts/save_game.gd` | The save file. In Godot: **Project > Open User Data Folder** |
| `scripts/upgrade.gd` | Every upgrade: name, power cost, how to use it. **Tune magnet drain here** |
| `scripts/upgrade_pickup.gd` | An upgrade lying in the level |
| `scripts/body_part.gd` | One damageable part: health, weaknesses, recent hits |
| `scripts/tail.gd` | The tail: throwing, catching, pulling, letting go |
| `scripts/cable_path.gd` | Keeps the cable solid: which corners and bars it is bent around |
| `scripts/cable.gd` | The visible cable. Hazards damage what you can see |
| `scripts/heat.gd` | The heat scale shared by all hazards. **Tune how dangerous heat is here** |
| `scripts/cable_hazard.gd` | A zone that damages the cable. **Tune each hazard in `scenes/hazards`** |
| `scripts/status_screen.gd` | The Tab screen and repairing. The picture itself is `robot_diagram.gd` |
| `scripts/robot_diagram.gd` | The picture of the robot, on the HUD and the Tab screen. **Tune the red flash at the top** |
| `scripts/player.gd` | Movement, falling, landing, climbing ledges, magnetic feet, sockets. Fall damage numbers are at the top |
| `scripts/robot_visual.gd` | How the robot looks, and its lights, which dim as the battery drains |
| `scripts/camera_rig.gd` | Third-person camera |
| `scripts/grey_block.gd` | Resizable building block, with its surface and whether it can be hooked |
| `scripts/floor_polisher.gd` | The floor polisher. **Tune its speed, senses and damage at the top** |
| `scripts/faulty_socket.gd` | Dead and surging sockets. Set `fault` on each one. `restore()` repairs it for good |
| `scripts/fuse_pickup.gd` | A fuse lying in the level |
| `scripts/dock_socket.gd` | A socket that belongs to another robot. Charges, but you never wake up there |
| `scenes/polisher_den.tscn` | The polisher, its dock, its rounds and the cover around them |
| `scenes/kitchen.tscn` | The level |

1 unit is 10 cm in the real world, so the robot is 1 unit tall. Movement is measured against
the player's `up`, never world Y, so walls and ceilings can become floors. Magnetic feet change `up`
to match any block whose surface is `chrome`.

Light means power: the room is dark and cold, and only powered things glow warm, so keep warm
light off anything without power. Chrome that magnets grip gleams white. Set how dark the kitchen
is with the ambient light and moonlight under `Light` in the level.

## Tests

The tests play the real level with simulated buttons:

```
godot --headless --fixed-fps 120 tests/run.tscn
```

Add `-- swing` (or any other word) to run only the matching tests.
