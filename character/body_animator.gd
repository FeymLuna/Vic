extends Node
## BodyAnimator: real animation clips for Vic's body (Mixamo, retargeted onto her skeleton).
##
## Layering, in this order every frame (vic.gd drives it, the AnimationPlayer runs in MANUAL mode so
## the order is guaranteed instead of depending on node processing order):
##   1. clips: a looping idle as the base, gestures cross-faded on top and back (AnimationPlayer)
##   2. vic.gd's procedural additives on top of the clip pose (float dangle of the legs, breathing)
##   3. the expression layer (face, head, ears, gaze), a later child of Vic
##
## Clips live OUTSIDE git (Mixamo terms, V-014): tools/sync-model.cmd copies the baked .res files from
## the working folder into CLIP_DIR. No clips -> `available` is false and vic.gd keeps its procedural
## pose, so nothing breaks.
##
## Body clips never move her through space (root motion is dropped when baking); she still floats.

signal clip_started(clip: String)
signal clip_finished(clip: String)

const CLIP_DIR := "res://character/anim/"
## Base idles, looped. The first one that exists is the default; others rotate in for variety.
const IDLE_CLIPS: PackedStringArray = ["female_idle", "breathing_idle", "happy"]
## Small self-initiated beats while nobody tells her what to do. Picked to fit Vic (bored, aloof,
## dismissive). The brain/life layer overrides this through play(); see set_autonomy().
const IDLE_BEATS: PackedStringArray = ["bored", "look_away_gesture", "dismissing_gesture", "thinking", "yawn",
	"neck_stretch", "cocky", "bashful"]
## Clips that loop when played on request (mood idles), besides IDLE_CLIPS.
const MOOD_LOOPS: PackedStringArray = ["sad_idle", "look_around"]
## A clip with this track animates the fingers itself; the procedural finger curl then stands down.
const FINGER_PROBE := "LeftIndexProximal"
const BEAT_GAP_S := Vector2(18.0, 45.0)
const IDLE_SWITCH_GAP_S := Vector2(40.0, 90.0)
const BLEND_IN_S := 0.45
const BLEND_OUT_S := 0.6

var available := false
var player: AnimationPlayer
var autonomy := true          # self-initiated idle beats; the life/brain layer may turn this off

var _idle := ""
var _current := ""            # the clip currently owning the body ("" = idle)
var _hold := false            # keep the last frame of _current until stop_gesture()
var _beat_in := 0.0
var _idle_switch_in := 0.0


## Build the player on the model root (track paths are "<Skeleton>:<Bone>", relative to the model).
func setup(model: Node3D) -> void:
	var lib := AnimationLibrary.new()
	for f in _clip_files():
		var clip := load(CLIP_DIR + f) as Animation
		if clip:
			lib.add_animation(f.get_basename(), clip)
	if lib.get_animation_list().is_empty():
		return
	player = AnimationPlayer.new()
	player.name = "BodyClips"
	model.add_child(player)
	player.root_node = player.get_path_to(model)
	player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	player.add_animation_library("", lib)
	player.animation_finished.connect(_on_finished)
	for n in IDLE_CLIPS:
		if player.has_animation(n):
			_idle = n
			break
	if _idle == "":
		_idle = player.get_animation_list()[0]
	for n in player.get_animation_list():
		player.get_animation(n).loop_mode = Animation.LOOP_LINEAR if n in IDLE_CLIPS or n in MOOD_LOOPS else Animation.LOOP_NONE
	player.play(_idle)
	available = true
	_beat_in = randf_range(BEAT_GAP_S.x, BEAT_GAP_S.y)
	_idle_switch_in = randf_range(IDLE_SWITCH_GAP_S.x, IDLE_SWITCH_GAP_S.y)
	print("[BodyAnimator] %d clips, idle '%s'" % [player.get_animation_list().size(), _idle])


## Advance the clips by dt. Call once per frame BEFORE any procedural layer touches the skeleton.
func advance(dt: float) -> void:
	if not available:
		return
	player.advance(dt)
	if _current != "" or not autonomy:
		return
	_beat_in -= dt
	_idle_switch_in -= dt
	if _beat_in <= 0.0:
		_beat_in = randf_range(BEAT_GAP_S.x, BEAT_GAP_S.y)
		var pool := Array(IDLE_BEATS).filter(func(n): return player.has_animation(n))
		if not pool.is_empty():
			play(pool.pick_random())
	elif _idle_switch_in <= 0.0:
		_idle_switch_in = randf_range(IDLE_SWITCH_GAP_S.x, IDLE_SWITCH_GAP_S.y)
		var idles := Array(IDLE_CLIPS).filter(func(n): return player.has_animation(n) and n != _idle)
		if not idles.is_empty():
			_idle = idles.pick_random()
			player.play(_idle, BLEND_OUT_S * 2.0)


func has_clip(clip: String) -> bool:
	return available and player.has_animation(clip)


func clip_names() -> PackedStringArray:
	return player.get_animation_list() if available else PackedStringArray()


## Play a one-shot gesture, cross-faded in; it fades back to the idle when it ends. With hold the last
## frame stays until stop_gesture() (offended arms stay crossed while the mood lasts). Returns false if
## the clip does not exist. A new gesture interrupts the current one (also cross-faded).
func play(clip: String, hold := false) -> bool:
	if not has_clip(clip):
		return false
	_current = clip
	_hold = hold
	player.speed_scale = 1.0
	player.play(clip, BLEND_IN_S)
	clip_started.emit(clip)
	return true


## Back to the idle loop now (e.g. she is grabbed), cross-faded.
func stop_gesture() -> void:
	if not available or _current == "":
		return
	var was := _current
	_current = ""
	_hold = false
	player.speed_scale = 1.0
	player.play(_idle, BLEND_OUT_S)
	clip_finished.emit(was)


## True when the clip that owns the body animates the fingers (Mixamo clips baked with fingers).
func fingers_driven() -> bool:
	if not available:
		return false
	var a := player.get_animation(_current if _current != "" else _idle)
	return a != null and _has_finger_track(a)


func _has_finger_track(a: Animation) -> bool:
	if not a.has_meta("fingers"):
		var found := false
		for t in a.get_track_count():
			if String(a.track_get_path(t)).ends_with(":" + FINGER_PROBE):
				found = true
				break
		a.set_meta("fingers", found)
	return a.get_meta("fingers")


func current() -> String:
	return _current


## True while a held gesture sits on its last frame.
func holding() -> bool:
	return _hold and _current != "" and player.speed_scale == 0.0


func _on_finished(clip: String) -> void:
	if clip != _current:
		return
	if _hold:
		# Freeze on the last frame but keep the player writing the pose every frame, so the additive
		# layers above always start from the clip pose and never accumulate.
		player.play(clip, 0.0)
		player.seek(player.current_animation_length, true)
		player.speed_scale = 0.0
		return
	_current = ""
	player.play(_idle, BLEND_OUT_S)
	clip_finished.emit(clip)


func _clip_files() -> PackedStringArray:
	var out := PackedStringArray()
	for f in DirAccess.get_files_at(CLIP_DIR):
		if f.get_extension() == "res":
			out.append(f)
	return out
