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
##   arms_cross, nails  0..1 gesture weights

const EAR_UP_RAD := 0.7
const EAR_BACK_RAD := 0.75
const EAR_TIP_SHARE := 0.6        # the tip bone adds this fraction on top of the base
const NECK_SHARE := 0.35          # head turns are split over neck and head
const SPINE_SHARE := 0.4          # body turns are split over spine and upper chest

var _sk: Skeleton3D
var _rest := {}   # bone -> [idx, parent rest global rot, local rest rot]
var _look := {}
var _arm_len := {}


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


func apply(c: Dictionary) -> void:
	if _sk == null:
		return
	var by: float = c.get("body_yaw", 0.0)
	var bl: float = c.get("body_lean", 0.0)
	_set_delta("Spine", Quaternion(Vector3.UP, by * SPINE_SHARE) * Quaternion(Vector3.RIGHT, bl * 0.5))
	_set_delta("UpperChest", Quaternion(Vector3.UP, by * (1.0 - SPINE_SHARE)) * Quaternion(Vector3.RIGHT, bl * 0.5))

	var hy: float = c.get("head_yaw", 0.0)
	var hp: float = c.get("head_pitch", 0.0)
	var ht: float = c.get("head_tilt", 0.0)
	for pair in [["Neck", NECK_SHARE], ["Head", 1.0 - NECK_SHARE]]:
		var k: float = pair[1]
		_set_delta(pair[0], Quaternion(Vector3.UP, hy * k) * Quaternion(Vector3.RIGHT, -hp * k)
				* Quaternion(Vector3.BACK, -ht * k))

	_ears(c)
	_gaze(c.get("gaze_x", 0.0), c.get("gaze_y", 0.0))
	_arms(c.get("arms_cross", 0.0), c.get("nails", 0.0))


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


# ------------------------------------------------------------------ arms

## Targets are in the UpperChest frame (meters; +X her left, +Y up, +Z forward), so they follow her
## when she turns. Poles say where the elbow goes.
const CROSS := {
	# left forearm in front, its hand reaching the right upper arm
	"Left": {"hand": Vector3(-0.105, -0.07, 0.085), "pole": Vector3(0.4, -0.3, 0.25), "hand_rot": Vector3(0.0, 0.8, 0.0)},
	# right forearm behind it, the hand tucked under the left upper arm
	"Right": {"hand": Vector3(0.1, -0.09, 0.04), "pole": Vector3(-0.4, -0.3, 0.2), "hand_rot": Vector3(0.0, -0.8, 0.0)},
}
const NAILS := {"hand": Vector3(-0.13, 0.06, 0.3), "pole": Vector3(-0.4, -0.5, 0.0)}
const NAILS_HAND_ROT := Vector3(0.0, 0.0, 0.0)   # palm toward her face, fingers up
const NAILS_CURL := 1.05                           # finger curl (rad, spread over 3 joints)


func _arms(cross: float, nails: float) -> void:
	cross = clampf(cross, 0.0, 1.0)
	nails = clampf(nails, 0.0, 1.0)
	if cross < 0.001 and nails < 0.001:
		for side in ["Left", "Right"]:
			_curl(side, 0.0)
			if _rest.has(side + "Hand"):
				_sk.set_bone_pose_rotation(_rest[side + "Hand"][0], _rest[side + "Hand"][2])
		return
	var chest := _chest()
	for side in ["Left", "Right"]:
		var w := cross
		var target: Vector3
		var pole: Vector3
		var hand_rot := Vector3.ZERO
		if side == "Right" and nails > 0.001:
			# Looking at her nails wins over crossing for the right arm; blend between the two.
			var k := nails / maxf(nails + cross, 0.001)
			target = CROSS[side]["hand"].lerp(NAILS["hand"], k)
			pole = CROSS[side]["pole"].lerp(NAILS["pole"], k)
			hand_rot = CROSS[side]["hand_rot"].lerp(NAILS_HAND_ROT, k)
			w = maxf(cross, nails)
			_curl(side, NAILS_CURL * nails)
		else:
			target = CROSS[side]["hand"]
			pole = CROSS[side]["pole"]
			hand_rot = CROSS[side]["hand_rot"]
			_curl(side, 1.0 * cross)
		_ik(side, chest * target, chest * pole, hand_rot, w)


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
	# vic.gd never poses the hands, so blend them from rest, not from last frame's result
	_sk.set_bone_pose_rotation(ih, _sk.get_bone_rest(ih).basis.get_rotation_quaternion().slerp(h_local.normalized(), w))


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
	var cur := _sk.get_bone_pose_rotation(i)
	_sk.set_bone_pose_rotation(i, cur.slerp(q.normalized(), clampf(w, 0.0, 1.0)).normalized())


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

## Set a bone to its rest pose rotated by `delta` (axes in the parent's rest frame).
func _set_delta(bone: String, delta: Quaternion) -> void:
	var j: Array = _rest.get(bone, [])
	if j.is_empty():
		return
	var space: Quaternion = j[1]
	_sk.set_bone_pose_rotation(j[0], (space.inverse() * delta * space * j[2]).normalized())


func _gpos_rest(bone: String) -> Variant:
	if not _rest.has(bone):
		return null
	return _sk.get_bone_global_rest(_rest[bone][0]).origin
