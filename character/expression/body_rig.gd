extends RefCounted
## BodyRig: the procedural bone layer of Vic's expressions. Head and spine posture, eye gaze, the
## bat ears, and two arm gestures (crossed arms, looking at her nails) via analytic two-bone IK.
##
## Rotations are written relative to the REST pose, around axes given in the parent's rest frame
## (for this rig that is the skeleton frame: +X her left, +Y up, +Z toward the viewer). So the code
## survives a model swap as long as the humanoid bone names stay. Every bone is optional: a missing
## one is skipped silently. This writes AFTER vic.gd's idle pose each frame and blends on top of it.
##
## Sign conventions of the channels (all small, in radians unless noted):
##   head_yaw    + turns her face to the viewer's right       head_pitch + chin up
##   head_tilt   + tilts her head toward the viewer's right   body_yaw   + chest turns to viewer's right
##   body_lean   + leans toward the viewer
##   gaze_x/y    -1..1, + = viewer's right / up (scaled to the model's own look range)
##   ear_up      -1..1, + = ears raised        ear_back -1..1, + = ears laid back, - = pricked forward
##   ear_l/ear_r extra raise per ear (flicks, asymmetry)
##   slouch      + rounds the back forward, - chest out       shoulders_up 0..1 shrug
##   <gesture>   0..1 weight of an arm gesture from GESTURES (arms_cross, nails, hand_hip, ...)

const EAR_UP_RAD := 0.7
const EAR_BACK_RAD := 0.75
const EAR_TIP_SHARE := 0.6        # the tip bone adds this fraction on top of the base
const NECK_SHARE := 0.35          # head turns are split over neck and head
const SHOULDER_RAD := 0.22
const SPINE_SHARE := 0.4          # body turns are split over spine and upper chest

var _sk: Skeleton3D
var _rest := {}   # bone -> [idx, parent rest global rot, local rest rot]
var _look := {}
var _arm_len := {}
var _written := {}     # bone -> rotation we set last (to tell our own write from a fresh one below)
var _frame_base := {}  # bone -> the base we composed on


func bind(sk: Skeleton3D, look: Dictionary) -> void:
	_sk = sk
	_look = look
	if sk == null:
		return
	for i in sk.get_bone_count():
		var p := sk.get_bone_parent(i)
		var prot := Quaternion.IDENTITY if p < 0 else sk.get_bone_global_rest(p).basis.get_rotation_quaternion()
		_rest[sk.get_bone_name(i)] = [i, prot, sk.get_bone_rest(i).basis.get_rotation_quaternion()]
	for side in ["Left", "Right"]:
		var u: Variant = _gpos_rest(side + "UpperArm")
		var l: Variant = _gpos_rest(side + "LowerArm")
		var h: Variant = _gpos_rest(side + "Hand")
		if u != null and l != null and h != null:
			_arm_len[side] = [(l - u).length(), (h - l).length()]


func has_bone(b: String) -> bool:
	return _rest.has(b)


func apply(c: Dictionary, dt := 0.0) -> void:
	if _sk == null:
		return
	var by: float = c.get("body_yaw", 0.0)
	var bl: float = c.get("body_lean", 0.0)
	var sl: float = c.get("slouch", 0.0)  # + rounds the back forward, - chest out
	_set_delta("Spine", Quaternion(Vector3.UP, by * SPINE_SHARE) * Quaternion(Vector3.RIGHT, bl * 0.5 + sl * 0.15))
	_set_delta("UpperChest", Quaternion(Vector3.UP, by * (1.0 - SPINE_SHARE)) * Quaternion(Vector3.RIGHT, bl * 0.5 + sl * 0.3))
	var su: float = c.get("shoulders_up", 0.0)
	_set_delta("LeftShoulder", Quaternion(Vector3.BACK, su * SHOULDER_RAD))
	_set_delta("RightShoulder", Quaternion(Vector3.BACK, -su * SHOULDER_RAD))

	var hy: float = c.get("head_yaw", 0.0)
	var hp: float = c.get("head_pitch", 0.0)
	var ht: float = c.get("head_tilt", 0.0)
	for pair in [["Neck", NECK_SHARE], ["Head", 1.0 - NECK_SHARE]]:
		var k: float = pair[1]
		_set_delta(pair[0], Quaternion(Vector3.UP, hy * k) * Quaternion(Vector3.RIGHT, -hp * k)
				* Quaternion(Vector3.BACK, -ht * k))

	_ears(c)
	_gaze(c.get("gaze_x", 0.0), c.get("gaze_y", 0.0))
	_arms(c, dt)


# ------------------------------------------------------------------ ears

func _ears(c: Dictionary) -> void:
	for side in [1.0, -1.0]:
		var suf := "L" if side > 0.0 else "R"
		var up: float = clampf(c.get("ear_up", 0.0) + c.get("ear_" + suf.to_lower(), 0.0), -1.3, 1.3)
		var back: float = clampf(c.get("ear_back", 0.0), -1.0, 1.0)
		# Left ear points to +X: +Z rotation raises its tip, +Y rotation swings it backwards.
		var q := Quaternion(Vector3.UP, side * back * EAR_BACK_RAD) * Quaternion(Vector3.BACK, side * up * EAR_UP_RAD)
		_set_delta("VicEarBase_" + suf, q)
		var q2 := Quaternion(Vector3.UP, side * back * EAR_BACK_RAD * EAR_TIP_SHARE) \
				* Quaternion(Vector3.BACK, side * up * EAR_UP_RAD * EAR_TIP_SHARE)
		_set_delta("VicEarTip_" + suf, q2)


# ------------------------------------------------------------------ eyes

func _gaze(x: float, y: float) -> void:
	if _look.is_empty():
		return
	x = clampf(x, -1.0, 1.0)
	y = clampf(y, -1.0, 1.0)
	for i: int in _look["bones"]:
		var n: Quaternion = _look["neutral"][i]
		# VRM "lookLeft" is the avatar's left = the viewer's right.
		var h: Quaternion = n.slerp(_look["L"][i] if x > 0.0 else _look["R"][i], absf(x))
		var v: Quaternion = n.slerp(_look["U"][i] if y > 0.0 else _look["D"][i], absf(y))
		# combine both deltas on the neutral pose
		_sk.set_bone_pose_rotation(i, (h * n.inverse() * v).normalized())


# ------------------------------------------------------------------ arms (gestures)

## Procedural arm gestures, placeholders until real clips exist. Each gesture gives, per hand, an IK
## target and an elbow pole in the UpperChest frame (meters; +X her left, +Y up, +Z forward, so they
## turn with her), a wrist rotation in the T-pose frame (X twist, Y side bend, Z flex) and a finger
## curl. A side that is missing stays free for other gestures. Gestures blend by weight per side.
## A gesture the body animator has a clip for is listed in `overrides`: the controller then plays
## the clip and this table is skipped for it.
const GESTURES := {
	# offended: left forearm in front reaching the right upper arm, right hand tucked under the left
	"arms_cross": {
		"Left": {"hand": Vector3(-0.105, -0.07, 0.085), "pole": Vector3(0.4, -0.3, 0.25), "rot": Vector3(0.0, 0.8, 0.0), "curl": 1.0},
		"Right": {"hand": Vector3(0.1, -0.09, 0.04), "pole": Vector3(-0.4, -0.3, 0.2), "rot": Vector3(0.0, -0.8, 0.0), "curl": 1.0},
	},
	# bored: the right hand held up in front, fingers curled, she looks at her nails
	"nails": {
		"Right": {"hand": Vector3(-0.13, 0.06, 0.3), "pole": Vector3(-0.4, -0.5, 0.0), "rot": Vector3.ZERO, "curl": 1.05},
	},
	# smug: one hand on the hip, elbow out
	"hand_hip": {
		"Right": {"hand": Vector3(-0.15, -0.27, 0.0), "pole": Vector3(-0.6, -0.05, -0.15), "rot": Vector3(0.0, 0.0, 0.5), "curl": 0.35},
	},
	# annoyed: both hands on the hips
	"akimbo": {
		"Left": {"hand": Vector3(0.15, -0.27, 0.0), "pole": Vector3(0.6, -0.05, -0.15), "rot": Vector3(0.0, 0.0, -0.5), "curl": 0.35},
		"Right": {"hand": Vector3(-0.15, -0.27, 0.0), "pole": Vector3(-0.6, -0.05, -0.15), "rot": Vector3(0.0, 0.0, 0.5), "curl": 0.35},
	},
	# skeptical: right hand at the chin, the left arm across holding that elbow
	"chin": {
		"Right": {"hand": Vector3(-0.02, 0.12, 0.15), "pole": Vector3(-0.25, -0.6, 0.15), "rot": Vector3(0.0, 0.0, 0.6), "curl": 0.8},
		"Left": {"hand": Vector3(-0.09, -0.1, 0.12), "pole": Vector3(0.4, -0.35, 0.2), "rot": Vector3(0.0, 0.6, 0.0), "curl": 0.9},
	},
	# scheming: hands together in front of the chest, fingertips touching
	"steeple": {
		"Left": {"hand": Vector3(0.03, -0.02, 0.2), "pole": Vector3(0.5, -0.45, 0.0), "rot": Vector3(-0.6, 0.0, 0.5), "curl": 0.25},
		"Right": {"hand": Vector3(-0.03, -0.02, 0.2), "pole": Vector3(-0.5, -0.45, 0.0), "rot": Vector3(-0.6, 0.0, -0.5), "curl": 0.25},
	},
	# embarrassed / curious: hands together low in front, fidgeting
	"clasp_front": {
		"Left": {"hand": Vector3(0.025, -0.27, 0.13), "pole": Vector3(0.45, -0.2, -0.2), "rot": Vector3(0.0, 0.5, 0.0), "curl": 0.7},
		"Right": {"hand": Vector3(-0.025, -0.27, 0.13), "pole": Vector3(-0.45, -0.2, -0.2), "rot": Vector3(0.0, -0.5, 0.0), "curl": 0.7},
	},
	# fond: hands clasped behind her back, the innocent "just standing here"
	"clasp_back": {
		"Left": {"hand": Vector3(0.04, -0.3, -0.14), "pole": Vector3(0.45, -0.1, 0.1), "rot": Vector3.ZERO, "curl": 0.6},
		"Right": {"hand": Vector3(-0.04, -0.3, -0.14), "pole": Vector3(-0.45, -0.1, 0.1), "rot": Vector3.ZERO, "curl": 0.6},
	},
	# delighted: hands together under the chin
	"clasp_chin": {
		"Left": {"hand": Vector3(0.025, 0.12, 0.17), "pole": Vector3(0.4, -0.6, 0.0), "rot": Vector3(-0.4, 0.0, 0.4), "curl": 0.5},
		"Right": {"hand": Vector3(-0.025, 0.12, 0.17), "pole": Vector3(-0.4, -0.6, 0.0), "rot": Vector3(-0.4, 0.0, -0.4), "curl": 0.5},
	},
}

## gesture name -> true when a clip plays it instead (set by the controller)
var overrides := {}


func _arms(c: Dictionary, dt: float) -> void:
	var chest := _chest()
	for side in ["Left", "Right"]:
		var tw := 0.0
		var target := Vector3.ZERO
		var pole := Vector3.ZERO
		var rot := Vector3.ZERO
		var curl := 0.0
		for g: String in GESTURES:
			if overrides.has(g) or not GESTURES[g].has(side):
				continue
			var w := clampf(float(c.get(g, 0.0)), 0.0, 1.0)
			if w < 0.001:
				continue
			var spec: Dictionary = GESTURES[g][side]
			tw += w
			target += spec["hand"] * w
			pole += spec["pole"] * w
			rot += spec["rot"] * w
			curl += float(spec["curl"]) * w
		if tw < 0.001:
			_curl(side, 0.0)
			if _rest.has(side + "Hand"):  # nobody below may pose the hand: hand it back its base
				_write(_rest[side + "Hand"][0], _base(_rest[side + "Hand"][0]))
			continue
		_curl(side, curl / tw * minf(tw, 1.0))
		_ik(side, chest * (target / tw), chest * (pole / tw), rot / tw, minf(tw, 1.0))


func _chest() -> Transform3D:
	for b in ["UpperChest", "Chest", "Spine"]:
		if _rest.has(b):
			return _sk.get_bone_global_pose(_rest[b][0])
	return Transform3D.IDENTITY


## Two-bone IK in skeleton space, blended onto the current (idle) pose by `w`. The bend is computed
## with minimal twist relative to the parent, which keeps the skinning of the forearm clean.
func _ik(side: String, target: Vector3, pole: Vector3, hand_rot: Vector3, w: float) -> void:
	if not _arm_len.has(side) or not _rest.has(side + "Hand"):
		return
	var iu: int = _rest[side + "UpperArm"][0]
	var il: int = _rest[side + "LowerArm"][0]
	var ih: int = _rest[side + "Hand"][0]
	var a: float = _arm_len[side][0]
	var b: float = _arm_len[side][1]
	var parent_g := _sk.get_bone_global_pose(_sk.get_bone_parent(iu))
	var s := (parent_g * _sk.get_bone_rest(iu)).origin
	var to_t := target - s
	var d := clampf(to_t.length(), absf(a - b) + 0.01, a + b - 0.005)
	var dir := to_t.normalized()
	var pole_dir := (pole - s) - dir * (pole - s).dot(dir)
	if pole_dir.length_squared() < 1e-6:
		pole_dir = Vector3.DOWN
	pole_dir = pole_dir.normalized()
	var cos_a := clampf((a * a + d * d - b * b) / (2.0 * a * d), -1.0, 1.0)
	var elbow := s + dir * (a * cos_a) + pole_dir * (a * sqrt(1.0 - cos_a * cos_a))
	var hand := s + dir * d

	# upper arm: rest-follow orientation, then swing its bone axis onto shoulder->elbow
	var u_follow := parent_g.basis.get_rotation_quaternion() * _sk.get_bone_rest(iu).basis.get_rotation_quaternion()
	var u_axis := u_follow * _bone_axis(iu, il)
	var u_g := _arc(u_axis, elbow - s) * u_follow
	var u_local := parent_g.basis.get_rotation_quaternion().inverse() * u_g
	# lower arm: follow the new upper arm, swing onto elbow->hand
	var l_follow := u_g * _sk.get_bone_rest(il).basis.get_rotation_quaternion()
	var l_axis := l_follow * _bone_axis(il, ih)
	var l_g := _arc(l_axis, hand - elbow) * l_follow
	var l_local := u_g.inverse() * l_g
	# hand: follow the forearm, plus a wrist rotation given in the T-pose frame (forearm along X,
	# palm down): X twists the forearm, Z flexes the wrist, Y bends it sideways.
	var h_follow := l_g * _sk.get_bone_rest(ih).basis.get_rotation_quaternion()
	var h_rest_g := _sk.get_bone_global_rest(ih).basis.get_rotation_quaternion()
	var h_g := h_follow * h_rest_g.inverse() * Quaternion.from_euler(hand_rot) * h_rest_g
	var h_local := l_g.inverse() * h_g

	_blend(iu, u_local, w)
	_blend(il, l_local, w)
	_write(ih, _base(ih).slerp(h_local.normalized(), clampf(w, 0.0, 1.0)))


## Unit direction from bone i to its child c, expressed in bone i's own rest frame.
func _bone_axis(i: int, c: int) -> Vector3:
	return _sk.get_bone_rest(c).origin.normalized()


func _arc(from: Vector3, to: Vector3) -> Quaternion:
	from = from.normalized()
	to = to.normalized()
	var dot := from.dot(to)
	if dot > 0.99999:
		return Quaternion.IDENTITY
	if dot < -0.99999:
		var ortho := from.cross(Vector3.UP)
		if ortho.length_squared() < 1e-6:
			ortho = from.cross(Vector3.RIGHT)
		return Quaternion(ortho.normalized(), PI)
	return Quaternion(from.cross(to).normalized(), acos(dot))


func _blend(i: int, q: Quaternion, w: float) -> void:
	_write(i, _base(i).slerp(q.normalized(), clampf(w, 0.0, 1.0)))


const FINGERS := ["Index", "Middle", "Ring", "Little"]


func _curl(side: String, amount: float) -> void:
	var sgn := 1.0 if side == "Left" else -1.0
	for f in FINGERS:
		var k := 0.85
		for seg in ["Proximal", "Intermediate", "Distal"]:
			# In the rest (T-pose) frame fingers point along +-X; curling bends them around Z
			# toward -Y (palm down in T-pose).
			_set_delta(side + f + seg, Quaternion(Vector3.BACK, -sgn * amount * k * 0.6))
			k = 1.0


# ------------------------------------------------------------------ helpers

## Rotate a bone by `delta` (axes in the parent's rest frame) on top of its BASE pose: whatever the
## layers below set this frame (body clip, vic.gd's float additives), or rest if nobody did.
func _set_delta(bone: String, delta: Quaternion) -> void:
	var j: Array = _rest.get(bone, [])
	if j.is_empty():
		return
	var space: Quaternion = j[1]
	_write(j[0], space.inverse() * delta * space * _base(j[0]))


## The pose the layers BELOW this one gave bone i this frame. If the bone still holds exactly what we
## wrote last frame, nobody below touched it (no clip track, no additive): reuse last frame's base
## instead of stacking our own offset on itself. Otherwise it is a fresh pose from below.
func _base(i: int) -> Quaternion:
	var cur := _sk.get_bone_pose_rotation(i)
	if _written.has(i) and _frame_base.has(i) and cur.is_equal_approx(_written[i]):
		return _frame_base[i]
	_frame_base[i] = cur
	_written.erase(i)
	return cur


func _write(i: int, q: Quaternion) -> void:
	q = q.normalized()
	_sk.set_bone_pose_rotation(i, q)
	_written[i] = _sk.get_bone_pose_rotation(i)


func _gpos_rest(bone: String) -> Variant:
	if not _rest.has(bone):
		return null
	return _sk.get_bone_global_rest(_rest[bone][0]).origin
