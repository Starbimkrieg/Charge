class_name SaveGame
## The save file itself. Knows nothing about what is in it: see progress.gd for that.

const VERSION := 1

## The tests point this somewhere else so they never touch a real save.
static var path := "user://save.json"


static func write(data: Dictionary) -> bool:
	data["version"] = VERSION
	# Write next to the old save and swap, so a crash halfway cannot ruin it.
	var file := FileAccess.open(path + ".new", FileAccess.WRITE)
	if file == null:
		push_warning("Could not save: %s" % error_string(FileAccess.get_open_error()))
		return false
	var stored := file.store_string(JSON.stringify(data, "\t"))
	file.close()
	if not stored:
		push_warning("Could not save: the disk may be full")
		return false
	var error := DirAccess.rename_absolute(path + ".new", path)
	if error != OK:
		push_warning("Could not save: %s" % error_string(error))
	return error == OK


## The saved data, or an empty dictionary when there is nothing usable.
static func read() -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(path)) == OK and json.data is Dictionary \
			and json.data.get("version") == float(VERSION):
		return json.data
	# Keep it: the next save would otherwise overwrite it.
	push_warning("The save could not be read. It was kept as %s.broken" % path)
	DirAccess.rename_absolute(path, path + ".broken")
	return {}


static func erase() -> void:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
