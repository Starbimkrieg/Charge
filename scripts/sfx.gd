extends Node
## Placeholder sounds, generated at startup so the prototype needs no audio files.

const RATE := 22050

var _sounds := {}


func _ready() -> void:
	# name: [seconds, start pitch, end pitch, noise amount, volume]
	_sounds["clunk"] = _make(0.28, 150.0, 45.0, 0.35, 0.9)
	_sounds["zap"] = _make(0.35, 900.0, 120.0, 0.7, 0.35)
	_sounds["throw"] = _make(0.22, 260.0, 520.0, 0.8, 0.25)
	_sounds["catch"] = _make(0.16, 1250.0, 700.0, 0.25, 0.6)
	_sounds["bounce"] = _make(0.1, 520.0, 300.0, 0.3, 0.4)
	_sounds["release"] = _make(0.12, 420.0, 800.0, 0.3, 0.35)
	_sounds["thud"] = _make(0.3, 95.0, 35.0, 0.5, 0.9)
	_sounds["scrap"] = _make(0.18, 700.0, 980.0, 0.45, 0.35)
	_sounds["repair"] = _make(0.14, 340.0, 210.0, 0.55, 0.45)
	_sounds["magnet"] = _make(0.14, 210.0, 120.0, 0.15, 0.6)
	_sounds["upgrade"] = _make(0.9, 320.0, 1100.0, 0.02, 0.5)
	_sounds["notice"] = _make(0.5, 300.0, 760.0, 0.1, 0.6)
	_sounds["rev"] = _make(0.75, 760.0, 90.0, 0.4, 0.6)
	_sounds["wake"] = _make(0.9, 60.0, 520.0, 0.05, 0.5)
	_sounds["fray"] = _make(0.12, 1500.0, 600.0, 0.85, 0.3)
	_sounds["creak"] = _make(0.3, 130.0, 190.0, 0.3, 0.4)
	_sounds["snap"] = _make(0.5, 1700.0, 70.0, 0.6, 0.9)
	_sounds["sleep"] = _make(1.2, 420.0, 40.0, 0.05, 0.5)


func play(sound: String) -> void:
	var p := AudioStreamPlayer.new()
	p.stream = _sounds[sound]
	p.pitch_scale = randf_range(0.94, 1.06)
	p.finished.connect(p.queue_free)
	add_child(p)
	p.play()


func _make(secs: float, from: float, to: float, noise: float, volume: float) -> AudioStreamWAV:
	var count := int(secs * RATE)
	var data := PackedByteArray()
	data.resize(count * 2)
	var phase := 0.0
	for i in count:
		var t := float(i) / count
		phase += TAU * lerpf(from, to, t) / RATE
		var s := lerpf(sin(phase), randf_range(-1.0, 1.0), noise) * pow(1.0 - t, 2.5) * volume
		data.encode_s16(i * 2, int(clampf(s, -1.0, 1.0) * 32000.0))
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = RATE
	wav.data = data
	return wav
