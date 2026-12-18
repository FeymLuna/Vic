extends Node
## Headless checks of the expression system: data integrity, timing choreography, the ear mask,
## the blush binding, the brain whitelist, and robustness without a model.
## Run: godot --headless --path . res://tests/expression_test.tscn   (exit 0 = pass)
## The controller is stepped by hand (fixed dt), so results do not depend on frame timing.

const Controller := preload("res://character/expression/expression_controller.gd")
const Lib := preload("res://character/expression/mood_library.gd")
const ModelLoader := preload("res://character/model_loader.gd")
const DT := 1.0 / 30.0

var _fails := 0


func _ready() -> void:
	_check_library()
	var info := ModelLoader.load_model()
	add_child(info["root"])
	var ex: Node = Controller.new()
	ex.set_process(false)
	add_child(ex)
	ex.setup(info["root"], info["skeleton"], 1)
	if info["placeholder"]:
		print("  (no VRM in this checkout: model-specific checks skipped)")
	else:
		_check_model_channels(ex)
		_check_timing(ex)
		_check_mask(ex)
		_check_blush(ex, info["root"])
		_check_gestures(ex, info["skeleton"])
		_check_compose(ex, info["skeleton"])
		_check_clip_slot(ex, info["skeleton"])
	_check_brain(ex)
	_check_no_model()
	print("--- %s (%d failure(s)) ---" % ["PASS" if _fails == 0 else "FAIL", _fails])
	get_tree().quit(1 if _fails > 0 else 0)


func _check_library() -> void:
	for m: String in Lib.MOODS:
		var spec: Dictionary = Lib.MOODS[m]
		_check(spec.has("pose") and spec.has("ears"), "mood %s has pose and ears" % m)
		for b: Dictionary in spec.get("beats", []):
			_check(Lib.REACTIONS.has(b["react"]), "mood %s beat %s exists" % [m, b["react"]])
	for r: String in Lib.REACTIONS:
		var keys: Array = Lib.REACTIONS[r]
		var ok: bool = keys.size() >= 2 and keys[0][0] == 0.0 and (keys[-1][1] as Dictionary).is_empty()
		for i in range(1, keys.size()):
			ok = ok and keys[i][0] > keys[i - 1][0]
		_check(ok, "reaction %s: keys start at 0, ascend, end at rest" % r)


## Every face channel the library uses must exist on the current model (by name).
func _check_model_channels(ex: Node) -> void:
	var used := {}
	for m: String in Lib.MOODS:
		for k in Lib.MOODS[m]["pose"]:
			used[k] = true
	for r: String in Lib.REACTIONS:
		for key: Array in Lib.REACTIONS[r]:
			for k in key[1]:
				used[k] = true
	var missing := []
	for k: String in used:
		if not (k in Controller.BODY_CHANNELS) and not ex.face.has_channel(k):
			missing.append(k)
	_check(missing.is_empty(), "all face channels exist on the model (missing: %s)" % [missing])
	for b in ["VicEarBase_L", "VicEarTip_L", "VicEarBase_R", "VicEarTip_R", "Head", "Neck", "LeftEye"]:
		_check(ex.body.has_bone(b), "bone %s bound" % b)


func _step(ex: Node, seconds: float) -> void:
	for i in int(round(seconds / DT)):
		ex._process(DT)


## The grin comes first, the fang a beat later (character bible: "zuerst ein einseitiges Grinsen,
## kurz darauf ein kleiner Fangzahn").
func _check_timing(ex: Node) -> void:
	ex.set_mood("composed", 1.0, "", true)
	ex.set_mood("scheming")
	_step(ex, 0.6)
	var smirk: float = ex.channel("VicSmirkL")
	var fang: float = ex.channel("VicFang")
	_check(smirk > 0.6 and fang < 0.05, "scheming at 0.6 s: grin %.2f up, fang %.2f still hidden" % [smirk, fang])
	_step(ex, 0.9)
	fang = ex.channel("VicFang")
	_check(fang > 0.6, "scheming at 1.5 s: fang %.2f out" % fang)
	# easing: no channel jumps; the first frame after a switch moves only a little
	ex.set_mood("composed", 1.0, "", true)
	ex.set_mood("offended")
	_step(ex, DT)
	_check(ex.channel("arms_cross") < 0.05, "arms start crossing smoothly (%.3f after one frame)" % ex.channel("arms_cross"))
	_step(ex, 2.0)
	_check(ex.channel("arms_cross") > 0.95, "arms crossed after 2 s (%.2f)" % ex.channel("arms_cross"))


## A mask: offended on the face, fond in the ears.
func _check_mask(ex: Node) -> void:
	ex.set_mood("composed", 1.0, "", true)
	ex.set_mood("offended", 1.0, "fond")
	_step(ex, 2.0)
	_check(ex.channel("arms_cross") > 0.9 and ex.channel("ear_up") > 0.5,
			"masked: arms crossed (%.2f) but ears up (%.2f), she gives herself away" % [ex.channel("arms_cross"), ex.channel("ear_up")])
	_check(ex.current_felt() == "fond", "current_felt reports the mask")
	ex.set_mood("offended")
	_step(ex, 2.0)
	_check(ex.channel("ear_up") < -0.5, "unmasked offended: ears droop (%.2f)" % ex.channel("ear_up"))


## The blush is a morph plus a UV shift along an alpha ramp. godot-vrm bakes the shift onto a
## property the MToon material does not have, so FaceRig binds it to _MainTex_ST itself.
func _check_blush(ex: Node, model: Node) -> void:
	var face: MeshInstance3D = model.find_child("Face", true, false)
	var mat: ShaderMaterial = null
	if face:
		for si in face.mesh.get_surface_count():
			var m := face.mesh.surface_get_material(si)
			if m is ShaderMaterial and str(m.resource_name) == "Rose Cheeks":
				mat = m
	if mat == null:
		print("  (no 'Rose Cheeks' material: blush check skipped)")
		return
	ex.set_mood("composed", 1.0, "", true)
	_step(ex, DT)
	var st0: Vector4 = mat.get_shader_parameter("_MainTex_ST")
	ex.set_mood("embarrassed", 1.0, "", true)
	_step(ex, DT)
	var st1: Vector4 = mat.get_shader_parameter("_MainTex_ST")
	var shape := face.get_blend_shape_value(face.find_blend_shape_by_name("VicBlush"))
	_check(absf(st0.z) < 0.01, "no blush when composed (offset %.3f)" % st0.z)
	_check(st1.z > 0.5 and shape > 0.7, "embarrassed: blush offset %.3f and morph %.2f" % [st1.z, shape])
	# document the importer behaviour this works around (informational, not a failure)
	var player: AnimationPlayer = model.find_children("*", "AnimationPlayer", true, false)[0]
	var tracks := []
	var anim := player.get_animation("VicBlush")
	for t in anim.get_track_count():
		tracks.append(str(anim.track_get_path(t)).get_slice(":", 3))
	print("  info: godot-vrm VicBlush material tracks target %s (MToon has _MainTex_ST)" % [tracks.filter(func(s): return s != "")])


## Gestures reach their IK targets and leave no NaN anywhere.
func _check_gestures(ex: Node, sk: Skeleton3D) -> void:
	for m in Lib.MOODS:
		ex.set_mood(m)
		_step(ex, 0.4)
	for r in Lib.REACTIONS:
		ex.react(r)
	_step(ex, 3.0)
	var bad := []
	for i in sk.get_bone_count():
		var q := sk.get_bone_pose_rotation(i)
		if is_nan(q.x) or is_nan(q.y) or is_nan(q.z) or is_nan(q.w):
			bad.append(sk.get_bone_name(i))
	_check(bad.is_empty(), "no NaN bone rotations after cycling every mood and reaction (%s)" % [bad])
	ex.set_mood("offended", 1.0, "", true)
	_step(ex, DT)
	var hand := sk.get_bone_global_pose(sk.find_bone("LeftHand")).origin
	var chest := sk.get_bone_global_pose(sk.find_bone("UpperChest"))
	var target: Vector3 = chest * ex.body.GESTURES["arms_cross"]["Left"]["hand"]
	_check(hand.distance_to(target) < 0.01, "crossed arms: left hand on target (%.3f m off)" % hand.distance_to(target))


const FAKE_ANIMATOR := """
extends Node
signal clip_started(clip)
signal clip_finished(clip)
var available := true
var autonomy := true
var played := []
var _cur := ""
func has_clip(c): return c in ["arms_crossed", "thinking", "surprised", "sad_idle"]
func play(c, hold := false):
	played.append(c + (":hold" if hold else ""))
	_cur = c
	return true
func stop_gesture():
	played.append("stop")
	_cur = ""
func current(): return _cur
"""


## With a body animator that has clips: gesture channels trigger clips instead of IK, the mood still
## decides when, and the animator's own idle beats only run in the resting mood.
func _check_clip_slot(ex: Node, _sk: Skeleton3D) -> void:
	var scr := GDScript.new()
	scr.source_code = FAKE_ANIMATOR
	scr.reload()
	var anim: Node = scr.new()
	add_child(anim)
	ex.bind_body_animator(anim)
	_check(ex.gesture_source("arms_cross") == "clip:arms_crossed" and ex.gesture_source("chin") == "clip:thinking"
			and ex.gesture_source("nails") == "procedural", "gestures map to available clips, the rest stays procedural")
	ex.set_mood("composed", 1.0, "", true)
	_step(ex, DT)
	_check(anim.autonomy, "resting mood: the animator's own idle beats may run")
	ex.set_mood("offended")
	_step(ex, 1.5)
	_check(anim.played == ["arms_crossed:hold"] and not anim.autonomy, "offended plays the crossed-arms clip once, held (%s), autonomy off" % [anim.played])
	ex.react("startle")
	_check(anim.played.size() == 1, "a reaction clip never interrupts a held gesture")
	ex.set_mood("composed")
	_step(ex, 1.5)
	_check(anim.played.back() == "stop", "leaving the mood stops the clip (%s)" % [anim.played])
	ex.react("startle")
	_check(anim.played.back() == "surprised", "startle plays the 'surprised' clip once when the body is free")
	ex.set_mood("wistful")
	_step(ex, 0.5)
	_check(anim.played.back() == "surprised", "a mood clip waits while a reaction clip owns the body (%s)" % [anim.played])
	anim._cur = ""  # the reaction clip ended, back at the idle
	_step(ex, DT)
	_check(anim.played.back() == "sad_idle:hold", "wistful then takes the body with its mood clip (%s)" % [anim.played])
	ex.set_mood("composed")
	_step(ex, DT)
	_check(anim.played.back() == "stop", "leaving the mood stops the mood clip")
	ex.bind_body_animator(null)
	anim.queue_free()


## Layers below (clips, vic.gd additives) own the base pose; the expression offset composes on top
## and never stacks on itself.
func _check_compose(ex: Node, sk: Skeleton3D) -> void:
	var head := sk.find_bone("Head")
	ex.set_mood("offended", 1.0, "", true)
	ex.set_beats_enabled(false)
	_step(ex, 0.5)
	var q1 := sk.get_bone_pose_rotation(head)
	_step(ex, DT)
	var q2 := sk.get_bone_pose_rotation(head)
	_check(q1.angle_to(q2) < 0.01, "no accumulation without a clip (%.4f rad per frame)" % q1.angle_to(q2))
	var clip_q := Quaternion(Vector3.RIGHT, 0.3)  # what a clip would write into the head
	sk.set_bone_pose_rotation(head, clip_q)
	_step(ex, DT)
	var a := sk.get_bone_pose_rotation(head)
	sk.set_bone_pose_rotation(head, clip_q)
	_step(ex, DT)
	var b := sk.get_bone_pose_rotation(head)
	_check(a.angle_to(clip_q) > 0.1 and a.angle_to(clip_q) < 0.6 and a.angle_to(b) < 0.01,
			"composes on the clip's head pose (offset %.2f rad, stable %.4f)" % [a.angle_to(clip_q), a.angle_to(b)])
	ex.set_beats_enabled(true)


func _check_brain(ex: Node) -> void:
	var r: Dictionary = ex.apply_brain({"mood": "smug", "felt": "fond", "react": "fang_flash"})
	_check(r["ok"] and ex.current_mood() == "smug" and ex.current_felt() == "fond", "brain sets mood, felt and reaction")
	r = ex.apply_brain({"mood": "rm -rf", "react": "explode"})
	_check(not r["ok"] and r["rejected"] == ["mood", "react"] and ex.current_mood() == "smug",
			"brain: unknown names rejected, state unchanged")


## No skeleton, no face: must still run.
func _check_no_model() -> void:
	var ex: Node = Controller.new()
	ex.set_process(false)
	add_child(ex)
	ex.setup(Node3D.new(), null, 1)
	ex.set_mood("offended")
	ex.react("startle")
	_step(ex, 1.0)
	_check(ex.current_mood() == "offended", "runs without a model (body-less, face-less)")


func _check(ok: bool, what: String) -> void:
	print("  %s %s" % ["ok  " if ok else "FAIL", what])
	if not ok:
		_fails += 1
