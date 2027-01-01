@tool
class_name DockSocket
extends Socket
## A socket some other robot lives off. It charges like any other, but the robot never wakes up
## here, because its owner would be standing over it.


func _ready() -> void:
	is_refuge = false
	super()


func plug_prompt() -> String:
	return "Left click to plug in.  Its owner will hear"


func plugged_prompt() -> String:
	return "Charging from a claimed dock.  E to unplug"
