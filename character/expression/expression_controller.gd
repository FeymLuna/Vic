extends Node
## ExpressionController: turns Vic's moods into body language. One of the few per-frame nodes; all
## TRIGGERS (mood changes, reactions) are calls/events, only the easing runs in _process.
##
## Layers, mixed every frame:
##   1. Mood: the sustained state. Each channel eases toward its target with a critically damped
##      spring (ease in AND out, no linear robot moves), with its own delay and rise time, so an
##      onset has choreography (grin first, fang a beat later).
##   2. Reactions: short keyframed overlays on top (a raised brow, a peek back, a startle). Moods
##      also schedule their own reactions ("beats") so a mood is a way of behaving, not a still.
##   3. Involuntary: blinks, small eye saccades, a living head drift, and the EARS. The ears follow
##      what she feels (`felt`), not what she shows: she can mask her face, never her ears.
##
## Interface for the brain later (whitelisted, unknown names are rejected, never executed):
##   set_mood(name, intensity, felt)  react(name, strength)  set_felt(name)  apply_brain({...})
##
## Writes: the face (FaceRig) and Spine/UpperChest/Neck/Head, eyes, ears, arms/hands/fingers for
## gestures (BodyRig). Runs after vic.gd (child node), so it layers on vic.gd's idle pose.

signal mood_changed(mood: String, felt: String)

const FaceRig := preload("res://character/expression/face_rig.gd")
const BodyRig := preload("res://character/expression/body_rig.gd")
const Lib := preload("res://character/expression/mood_library.gd")

## When the body animator (character/body_animator.gd) has a clip for a gesture, the gesture channel
## plays that clip HELD (last frame kept until the mood lets go) instead of the procedural IK
## placeholder. Candidate clip names in order (file names in character/anim/ without .res); the first
## one the animator has wins. Only held poses belong here; one-shot motions go to REACTION_CLIPS.
const GESTURE_CLIPS := {
	"arms_cross": ["arms_crossed"],
	"nails": ["look_at_nails"],
	"chin": ["thinking"],
	"hand_hip": ["hand_on_hip"],
	"akimbo": ["hands_on_hips"],
	"steeple": ["rubbing_hands"],
	"clasp_front": ["hands_clasped_front"],
	"clasp_back": ["hands_behind_back"],
	"clasp_chin": ["hands_under_chin"],
}
## Reactions that have a fitting mocap clip (Fey's Mixamo set, picked against the character bible):
## the face/ear keys still play, the body clip plays once on top. Skipped while a held gesture owns
## the body, so a sulk is never interrupted by a cheer.
const REACTION_CLIPS := {
	"startle": ["surprised"],
	"scoff": ["dismissing_gesture"],
	"sigh": ["relieved_sigh"],
	"glance_and_away": ["look_away_gesture"],
	"head_shake": ["shaking_head_no"],
	"nod": ["head_nod_yes"],
	"laugh": ["laughing"],
	"yawn": ["yawn"],
	"bored_shift": ["bored"],
	"clap": ["clapping"],
	"blow_kiss": ["blow_a_kiss"],
	"wave": ["waving", "standing_greeting"],
	"shrug": ["shrug"],
	"sarcastic_nod": ["sarcastic_nod"],
	"cocky": ["cocky"],
	"bashful": ["bashful"],
	"disappointed": ["disappointed", "rejected"],
	"bow": ["formal_bow"],
	"neck_stretch": ["neck_stretch"],
}
## Whole-body mood clips, held (poses) or looping (MOOD_LOOPS in the animator) while the mood lasts and
## no gesture clip owns the body. The procedural layers still compose on top: offended keeps its IK
## crossed arms (Mixamo has no arms-crossed clip) over the hip-shifted, turned-away stance.
const MOOD_CLIPS := {
	"offended": ["hips_over_shoulder"],
	"wistful": ["sad_idle"],
	"curious": ["look_around"],
}
const CLIP_ON := 0.5        # a gesture weight above this starts its clip, below it stops it
const POSTURE_CHANNELS := ["head_yaw", "head_pitch", "head_tilt", "body_yaw", "body_lean", "slouch",
		"shoulders_up", "gaze_x", "gaze_y", "ear_up", "ear_back", "ear_l", "ear_r"]
static var BODY_CHANNELS: Array = POSTURE_CHANNELS + BodyRig.GESTURES.keys()
const EAR_CHANNELS := ["ear_up", "ear_back"]
const LID := "Fcl_EYE_Close"
const RELEASE_RISE := 0.55        # how fast channels of the previous mood let go
const EAR_RISE := 0.3             # ears are quick: they are the reflexive part
const BLINK_S := 0.17
const BLINK_GAP := Vector2(2.2, 5.5)
const SACCADE_GAP := Vector2(0.6, 2.6)
const SACCADE_AMP := 0.14
const HEAD_DRIFT := 0.022         # rad, slow living sway of the head on top of everything

var face := FaceRig.new()
var body := BodyRig.new()
var rng := RandomNumberGenerator.new()

var _mood := ""
var _felt := ""
var _intensity := 1.0
var _now := 0.0
var _ch := {}          # channel -> {"x", "v", "target", "w" (spring omega), "pending": [target, at, w] | []}
var _reactions := []   # [{"keys": Array, "t": float, "k": float}]
var _beats := []       # [{"spec": Dictionary, "next": float}]
var _twitch := 0.3
var _blink_next := 2.0
var _blink_t := -1.0
var _blink_rate := 1.0
var _sacc := Vector2.ZERO
var _sacc_next := 1.0
var _phase := Vector3.ZERO
var _ear_flick_next := 4.0
var _has_face := false
var _beats_on := true
var _skel: Skeleton3D
var _dt := 0.0
var _animator: Node
var _gesture_clip := {}   # gesture -> clip name in the body animator
var _mood_clip := {}      # mood -> clip name in the body animator
var _clip_playing := ""


## Bind to the loaded model. Works (body-only or as a no-op) when the model lacks a face or bones.
func setup(model: Node3D, skeleton: Skeleton3D, seed := -1) -> void:
	if seed >= 0:
		rng.seed = seed
	else:
		rng.randomize()
	_has_face = face.bind(model, skeleton)
	body.bind(skeleton, face.look)
	_phase = Vector3(rng.randf() * TAU, rng.randf() * TAU, rng.randf() * TAU)
	set_mood(Lib.DEFAULT_MOOD, 1.0, "", true)


# ------------------------------------------------------------------ public interface

func mood_names() -> Array:
	return Lib.mood_names()


func reaction_names() -> Array:
	return Lib.reaction_names()


func current_mood() -> String:
	return _mood


## The mood her ears are telling (equals the shown mood unless she is masking).
func current_felt() -> String:
	return _felt if _felt != "" else _mood


func has_flag(flag: String) -> bool:
	return flag in Lib.MOODS.get(_mood, {}).get("flags", [])


## Switch the shown mood. `intensity` scales the face/body (0..1.5). `felt`: the mood she actually
## feels, shown only by her ears; "" = she means what she shows. `snap` skips easing (tests, boot).
func set_mood(mood: String, intensity := 1.0, felt := "", snap := false) -> bool:
	if not Lib.MOODS.has(mood) or (felt != "" and not Lib.MOODS.has(felt)):
		push_warning("[Expression] unknown mood %s / felt %s" % [mood, felt])
		return false
	var spec: Dictionary = Lib.MOODS[mood]
	var prev: Dictionary = Lib.MOODS.get(_mood, {})
	var mood_rise: float = spec.get("rise", 0.8)
	_intensity = clampf(intensity, 0.0, 1.5)
	var keys := {}
	for k in prev.get("pose", {}):
		keys[k] = true
	for k in spec["pose"]:
		keys[k] = true
	for k: String in keys:
		var target := 0.0
		var delay := 0.0
		var rise := maxf(RELEASE_RISE, mood_rise * 0.8)
		if spec["pose"].has(k):
			var e: Variant = spec["pose"][k]
			if e is Array:
				target = float(e[0])
				delay = float(e[1])
				rise = float(e[2]) if e.size() > 2 else mood_rise
			else:
				target = float(e)
				rise = mood_rise
		_drive(k, target * _intensity, delay, rise, snap)
	var changed := mood != _mood or felt != _felt
	_mood = mood
	_set_ears(felt, snap)
	_blink_rate = float(spec.get("blink", 1.0))
	_beats.clear()
	for b: Dictionary in spec.get("beats", []):
		_beats.append({"spec": b, "next": _now + rng.randf_range(b["every"][0], b["every"][1]) * 0.6})
	if changed and not snap:
		_blink_next = minf(_blink_next, _now + 0.08)  # a mood shift usually comes with a blink
		mood_changed.emit(_mood, current_felt())
	return true


## Change only what she feels (the ears), keeping the face.
func set_felt(felt: String) -> bool:
	if felt != "" and not Lib.MOODS.has(felt):
		return false
	_set_ears(felt, false)
	mood_changed.emit(_mood, current_felt())
	return true


func react(name: String, strength := 1.0) -> bool:
	if not Lib.REACTIONS.has(name):
		push_warning("[Expression] unknown reaction %s" % name)
		return false
	_reactions.append({"keys": Lib.REACTIONS[name], "t": 0.0, "k": clampf(strength, 0.0, 1.5), "name": name})
	if _animator != null and _clip_playing == "" and strength >= 0.5:
		for c: String in REACTION_CLIPS.get(name, []):
			if _animator.play(c, false):
				break
	return true


## The brain's entry point. Accepts {"mood": str, "intensity": float, "felt": str, "react": str}.
## Returns {"ok": bool, "rejected": [field names]}. Nothing outside the whitelist can happen.
func apply_brain(cmd: Dictionary) -> Dictionary:
	var rejected := []
	if cmd.has("mood"):
		if not set_mood(str(cmd["mood"]), float(cmd.get("intensity", 1.0)), str(cmd.get("felt", ""))):
			rejected.append("mood")
	elif cmd.has("felt"):
		if not set_felt(str(cmd["felt"])):
			rejected.append("felt")
	if cmd.has("react") and str(cmd["react"]) != "":
		if not react(str(cmd["react"]), float(cmd.get("react_strength", 1.0))):
			rejected.append("react")
	return {"ok": rejected.is_empty(), "rejected": rejected}


## Current value of one channel (mood layer only). For tests and debugging.
func channel(name: String) -> float:
	return _ch[name]["x"] if _ch.has(name) else 0.0


## Hand gestures over to the body animator for every gesture it has a clip for. Its idle beats
## (autonomy) run only while she rests in the default mood; any other mood is in charge itself.
func bind_body_animator(animator: Node) -> void:
	_animator = animator
	_gesture_clip.clear()
	_mood_clip.clear()
	body.overrides.clear()
	if animator == null or not animator.get("available"):
		return
	for g: String in GESTURE_CLIPS:
		for c: String in GESTURE_CLIPS[g]:
			if animator.has_clip(c):
				_gesture_clip[g] = c
				body.overrides[g] = true
				print("[Expression] gesture %s plays clip '%s'" % [g, c])
				break
	for m: String in MOOD_CLIPS:
		for c: String in MOOD_CLIPS[m]:
			if animator.has_clip(c):
				_mood_clip[m] = c
				break


func gesture_source(gesture: String) -> String:
	return "clip:" + _gesture_clip[gesture] if _gesture_clip.has(gesture) else "procedural"


func _drive_clips(out: Dictionary) -> void:
	if _animator == null or (_gesture_clip.is_empty() and _mood_clip.is_empty()):
		return
	_animator.autonomy = _mood == Lib.DEFAULT_MOOD
	var best := ""
	var best_w := CLIP_ON
	for g: String in _gesture_clip:
		var w := float(out.get(g, 0.0))
		if w > best_w:
			best = g
			best_w = w
	var want: String = _gesture_clip.get(best, _mood_clip.get(_mood, ""))
	if want != "" and _clip_playing == "" and _animator.current() != "":
		pass  # a one-shot reaction clip owns the body: take over once it is back at the idle
	elif want != "" and want != _clip_playing:
		# held: the clip keeps its last frame until the mood lets go (loops simply keep looping)
		if _animator.play(want, true):
			_clip_playing = want
	elif want == "" and _clip_playing != "":
		if _animator.current() == _clip_playing:
			_animator.stop_gesture()
		_clip_playing = ""
	elif _clip_playing != "" and _animator.current() != _clip_playing:
		_clip_playing = ""  # stopped from outside (she was grabbed): replay once the mood still wants it


## Mood beats (self-scheduled reactions) on/off. Off only for side-by-side comparisons in tests.
func set_beats_enabled(on: bool) -> void:
	_beats_on = on


func is_reacting() -> bool:
	return not _reactions.is_empty()


# ------------------------------------------------------------------ internals

func _set_ears(felt: String, snap: bool) -> void:
	_felt = "" if felt == _mood else felt
	var src: Dictionary = Lib.MOODS[_felt if _felt != "" else _mood].get("ears", {})
	for k in EAR_CHANNELS:
		_drive(k, float(src.get(k, 0.0)), 0.0, EAR_RISE * (2.5 if float(src.get(k, 0.0)) < 0.0 and k == "ear_up" else 1.0), snap)
	_twitch = float(src.get("twitch", 0.3))


func _drive(k: String, target: float, delay: float, rise: float, snap: bool) -> void:
	if not _ch.has(k):
		_ch[k] = {"x": 0.0, "v": 0.0, "target": 0.0, "w": 6.0, "pending": []}
	var c: Dictionary = _ch[k]
	var w := 4.0 / maxf(rise, 0.05)
	if snap:
		c["x"] = target
		c["v"] = 0.0
		c["target"] = target
		c["w"] = w
		c["pending"] = []
	elif delay <= 0.0:
		c["target"] = target
		c["w"] = w
		c["pending"] = []
	else:
		c["pending"] = [target, _now + delay, w]


func _process(dt: float) -> void:
	_now += dt
	_dt = dt
	var out := {}
	# 1. mood layer: critically damped springs
	for k: String in _ch:
		var c: Dictionary = _ch[k]
		var p: Array = c["pending"]
		if not p.is_empty() and _now >= p[1]:
			c["target"] = p[0]
			c["w"] = p[2]
			c["pending"] = []
		# exact critically damped step: frame-rate independent, never overshoots, eases in and out
		var w: float = c["w"]
		var d: float = float(c["x"]) - float(c["target"])
		var tmp: float = (float(c["v"]) + w * d) * dt
		var e := exp(-w * dt)
		c["x"] = float(c["target"]) + (d + tmp) * e
		c["v"] = (float(c["v"]) - w * tmp) * e
		out[k] = c["x"]
	# 2. reactions
	for b: Dictionary in (_beats if _beats_on else []):
		if _now >= b["next"]:
			var spec: Dictionary = b["spec"]
			if not _busy_with(spec["react"]):
				react(spec["react"], 1.0)
			b["next"] = _now + rng.randf_range(spec["every"][0], spec["every"][1])
	var done := []
	for r: Dictionary in _reactions:
		r["t"] += dt
		var keys: Array = r["keys"]
		if r["t"] >= keys[-1][0]:
			done.append(r)
			continue
		var pose := _sample(keys, r["t"])
		for k: String in pose:
			out[k] = out.get(k, 0.0) + pose[k] * r["k"]
	for r in done:
		_reactions.erase(r)
	# 3. involuntary
	_involuntary(dt, out)
	_drive_clips(out)
	_apply(out)


func _busy_with(name: String) -> bool:
	for r: Dictionary in _reactions:
		if r["name"] == name:
			return true
	return false


static func _sample(keys: Array, t: float) -> Dictionary:
	for i in range(1, keys.size()):
		if t <= keys[i][0]:
			var t0: float = keys[i - 1][0]
			var k := smoothstep(0.0, 1.0, (t - t0) / maxf(keys[i][0] - t0, 0.0001))
			var a: Dictionary = keys[i - 1][1]
			var b: Dictionary = keys[i][1]
			var out := {}
			for n in a:
				out[n] = lerpf(a[n], b.get(n, 0.0), k)
			for n in b:
				if not a.has(n):
					out[n] = lerpf(0.0, b[n], k)
			return out
	return {}


func _involuntary(dt: float, out: Dictionary) -> void:
	# living head drift: three incommensurate slow sines, never a loop you can spot
	out["head_yaw"] = out.get("head_yaw", 0.0) + HEAD_DRIFT * sin(_now * 0.31 + _phase.x)
	out["head_pitch"] = out.get("head_pitch", 0.0) + HEAD_DRIFT * 0.6 * sin(_now * 0.23 + _phase.y)
	out["head_tilt"] = out.get("head_tilt", 0.0) + HEAD_DRIFT * 0.8 * sin(_now * 0.17 + _phase.z)
	# eye saccades: small quick jumps, held
	if _now >= _sacc_next:
		_sacc = Vector2(rng.randf_range(-1.0, 1.0), rng.randf_range(-0.6, 0.6)) * SACCADE_AMP
		_sacc_next = _now + rng.randf_range(SACCADE_GAP.x, SACCADE_GAP.y)
	out["gaze_x"] = out.get("gaze_x", 0.0) + _sacc.x
	out["gaze_y"] = out.get("gaze_y", 0.0) + _sacc.y
	# ears: restless in proportion to how she feels; a slow sway plus rare single flicks
	var sway := 0.05 + 0.08 * _twitch
	out["ear_l"] = out.get("ear_l", 0.0) + sway * sin(_now * (1.3 + _twitch) + _phase.x)
	out["ear_r"] = out.get("ear_r", 0.0) + sway * sin(_now * (1.1 + _twitch) + _phase.y)
	if _now >= _ear_flick_next:
		react("ear_flick" if rng.randf() < 0.5 else "ear_flick_r", rng.randf_range(0.5, 1.0) * (0.6 + _twitch))
		_ear_flick_next = _now + rng.randf_range(2.0, 9.0) / maxf(_twitch, 0.15)
	# blink: on top of whatever lid the mood holds
	var lid: float = clampf(out.get(LID, 0.0), 0.0, 1.0)
	var blink := 0.0
	if _blink_t >= 0.0:
		_blink_t += dt
		var k := _blink_t / BLINK_S
		blink = sin(clampf(k, 0.0, 1.0) * PI)
		if k >= 1.0:
			_blink_t = -1.0
			var gap := rng.randf_range(BLINK_GAP.x, BLINK_GAP.y) / maxf(_blink_rate, 0.1)
			if rng.randf() < 0.12:
				gap = 0.25  # the occasional double blink
			_blink_next = _now + gap
	elif _now >= _blink_next:
		_blink_t = 0.0
	out[LID] = lid + (1.0 - lid) * blink


func _apply(out: Dictionary) -> void:
	var b := {}
	var f := {}
	for k: String in out:
		if k in BODY_CHANNELS:
			b[k] = out[k]
		else:
			f[k] = out[k]
	body.apply(b, _dt)
	if _has_face:
		face.apply(f)
