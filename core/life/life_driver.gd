extends Node
## LifeDriver: runs VicLife inside the app. A 1 Hz timer (no _process), perception from OSBridge,
## persistence to user://life.json, and one signal the rest of the app listens to.
##
## Consumers (built in other work streams, they only need this signal and `life`):
##   brain       on "initiate": word a line from life.brain_context() + the topic, then call
##               life.on_she_volunteered(); on a chat message: life.on_user_message(), and for
##               remarks it extracts: life.note_remark()
##   body/face   on "activity", "mood", "phase", "ritual", "silence": show it
##
## Perception: until VicOS has the sensors (GetLastInputInfo idle, foreground class, fullscreen,
## music), missing ones read as "user present, nothing special". That keeps the app alive; her
## day-protest and "nobody here" rules only become real with the idle sensor.

signal life_event(e: Dictionary)

const VicLife := preload("res://core/life/vic_life.gd")
const SAVE_PATH := "user://life.json"
const SAVE_EVERY_S := 300.0
const LOG_EVENTS := true

var life = VicLife.new()
var _save_t := 0.0


func _ready() -> void:
	_load()
	var t := Timer.new()
	t.wait_time = 1.0
	t.autostart = true
	t.timeout.connect(_tick)
	add_child(t)
	_tick()


func _exit_tree() -> void:
	_save()


## Feed a chat line from the user (the brain stream calls this).
func user_message(text: String) -> void:
	_dispatch(life.on_user_message(_now(), text, _date()))


func touched(kind: String) -> void:
	_dispatch(life.on_touched(_now(), kind, _date()))


func _tick() -> void:
	_dispatch(life.tick(_now(), _perceive()))
	_save_t += 1.0
	if _save_t >= SAVE_EVERY_S:
		_save_t = 0.0
		_save()


func _perceive() -> Dictionary:
	var dt := Time.get_datetime_dict_from_system()
	var p := {"minute": int(dt["hour"]) * 60 + int(dt["minute"]), "date": _date(),
		"idle_s": 0.0, "fullscreen": false, "fg_class": "", "music": false}
	# Optional sensors: used as soon as the native bridge provides them.
	if OSBridge.has_method("user_idle_seconds"):
		p["idle_s"] = float(OSBridge.call("user_idle_seconds"))
	if OSBridge.has_method("foreground_class"):
		p["fg_class"] = String(OSBridge.call("foreground_class"))
	if OSBridge.has_method("foreground_fullscreen"):
		p["fullscreen"] = bool(OSBridge.call("foreground_fullscreen"))
	if OSBridge.has_method("music_playing"):
		p["music"] = bool(OSBridge.call("music_playing"))
	return p


func _dispatch(events: Array) -> void:
	for e in events:
		if LOG_EVENTS:
			print("[Life] ", e)
		life_event.emit(e)


func _now() -> float:
	return Time.get_unix_time_from_system()


func _date() -> String:
	return Time.get_date_string_from_system()


func _save() -> void:
	var d := {"version": 1}
	life.save_to(d)
	# Atomic: write a temp file, then rename over the old one (a crash never leaves half a file).
	var tmp := SAVE_PATH + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		push_warning("[Life] cannot write " + tmp)
		return
	f.store_string(JSON.stringify(d, "\t"))
	f.close()
	DirAccess.rename_absolute(ProjectSettings.globalize_path(tmp), ProjectSettings.globalize_path(SAVE_PATH))


func _load() -> void:
	if not FileAccess.file_exists(SAVE_PATH):
		return
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(SAVE_PATH))
	if parsed is Dictionary:
		life.load_from(parsed)
	else:
		push_warning("[Life] unreadable " + SAVE_PATH + ", starting fresh")
