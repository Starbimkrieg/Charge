class_name Heat
## How hot things are, shared by every hazard so they stay in proportion. Tune heat here.
## All the numbers are guesses that need playtesting.

enum Level {
	NONE,
	WARM, ## A radiator or an overheating machine. Unpleasant.
	HOT, ## Steam, hot pipes.
	BURNING, ## A hot plate.
	GLOWING, ## Red-hot metal, furnace walls.
	MOLTEN, ## Lava and molten slag. Ruins whatever touches it in under a second.
}

## Damage per second to the robot, and to cable lying in it.
const BODY: Array[float] = [0.0, 4.0, 9.0, 18.0, 45.0, 180.0]
const CABLE: Array[float] = [0.0, 4.0, 10.0, 22.0, 60.0, 500.0]
## How much of it the part that touches takes. The rest rises into the hull.
const TOUCHING := 0.75


## Call every tick while the robot stands or lies in something hot.
static func burn(player: Player, level: Level, dt: float, what: String) -> void:
	var damage := BODY[level] * dt
	var touching := player.contact_part()
	if touching == &"hull":
		player.stats.hurt(&"hull", damage, &"heat", what, true)
		return
	player.stats.hurt(touching, damage * TOUCHING, &"heat", what, true)
	player.stats.hurt(&"hull", damage * (1.0 - TOUCHING), &"heat", what, true)
