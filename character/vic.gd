extends Node3D
## Vic: the figure on the desktop. Hovers, drifts slowly around her monitor, can be picked up
## and dropped anywhere (including onto another monitor).
##
## State lives in desktop pixels (`pos` = the point under her feet, Godot logical coordinates);
## the node's 3D position is derived from it via OverlayManager.px_to_world (world is in meters). This node owns the model's
## placement and the procedural idle; later systems (mood, LLM brain, clips) hook in on top.

const ModelLoader := preload("res://character/model_loader.gd")
const Overlay := preload("res://core/overlay/overlay_manager.gd")
const BodyAnimatorScript := preload("res://character/body_animator.gd")

const TARGET_HEIGHT_PX := 320.0   # on-screen height at 100 % scale; tune after first look
const HOVER_PX := 34.0            # how far her feet float above `pos`
const BOB_PX := 7.0               # primary bob amplitude
const BOB_HZ := 0.41
const BOB2_PX := 3.0              # slower second bob, de-synced so it never reads as a metronome
const BOB2_HZ := 0.17
const SWAY_PX := 4.0
const SWAY_HZ := 0.11
const DRIFT_GAP_S := Vector2(10.0, 28.0)  # pause between self-chosen drifts
const DRIFT_SPEED_PX_S := 110.0           # cruise speed of a drift; she is never in a hurry
const DRIFT_RANGE_PX := 520.0             # max distance of one drift
const LEAN_PER_SPEED := 0.0006            # rad of roll per px/s of horizontal speed
const LEAN_MAX := 0.18
const EDGE_MARGIN_PX := 40.0
const HULL_PAD := 0.07                    # hull padding as a fraction of her height
const HULL_TOP_PAD := 0.16                # extra above the Head bone (hair buns, ears)
const FLOAT_KNEE_RAD := 0.18                # weightless knee bend on top of standing clips
const FLOAT_FOOT_RAD := 0.22
const FINGER_CURL_RAD := 0.32               # relaxed hand; clips have no finger tracks                # feet point down a little, like the v0.2 demo
const ARM_DOWN_DEG := 74.0                # T-pose -> relaxed arms (rest-agnostic, global space)
const BLINK_GAP_S := Vector2(2.5, 6.0)
const HULL_BONES := ["Head", "Neck", "Hips", "LeftHand", "RightHand", "LeftLowerArm",
		"RightLowerArm", "LeftFoot", "RightFoot", "LeftToes", "RightToes"]

var overlays: Node  # core/overlay/overlay_manager.gd
var pos := Vector2.ZERO
var model_info: Dictionary
## Last mood tag from the brain (smug, bored, curious, ...). Seam for body language: stored only,
## nothing reacts to it yet; expressions, ears and clips hook in here later.
var mood := "neutral"
## Real body clips (Mixamo); falls back to the procedural pose when no clips are synced.
var body: Node

var _model: Node3D
var _skel: Skeleton3D
var _model_scale := 1.0  # model meters -> world meters (close to 1: physics stays real)
var _t := 0.0
var _grabbed := false
var _grab_offset := Vector2.ZERO
var _drift_from := Vector2.ZERO
var _drift_to := Vector2.ZERO
var _drift_t := -1.0
var _drift_len := 0.0
var _vel := Vector2.ZERO
var _lean := 0.0
var _rest := {}          # bone name -> [index, parent global rest rot, local rest rot]
var _blink_mesh: MeshInstance3D
var _blink_idx := -1
var _blink_t := 0.0
var _next_blink := 3.0
var _drift_timer: Timer
var _hull := Rect2()
var _hull_frame := -1


func _ready() -> void:
	model_info = ModelLoader.load_model()
	_model = model_info["root"]
	_skel = model_info["skeleton"]
	_model_scale = TARGET_HEIGHT_PX / Overlay.PX_PER_M / float(model_info["height"])
	var pivot := Node3D.new()
	pivot.name = "Pivot"
	add_child(pivot)
	pivot.add_child(_model)
	_model.scale = Vector3.ONE * _model_scale
	_model.position.y = -float(model_info["feet_y"]) * _model_scale  # feet at the node origin
	_cache_rest()
	body = BodyAnimatorScript.new()
	body.name = "Body"
	add_child(body)
	if _skel:
		body.setup(_model)
	_pose_body(0.0)
	_anchor_springs_in_world()
	_find_blink()

	var r: Rect2 = overlays.screen_rect(0)
	pos = Vector2(r.position.x + r.size.x * 0.72, r.end.y - 120.0)
	_drift_timer = Timer.new()
	_drift_timer.one_shot = true
	_drift_timer.timeout.connect(_start_drift)
	add_child(_drift_timer)
	_drift_timer.start(randf_range(4.0, 8.0))
	overlays.topology_changed.connect(_on_topology_changed)
	print("[Vic] model %s, height %.2f m, scale %.3f, %d meshes, skeleton %s" % [
		"PLACEHOLDER" if model_info["placeholder"] else ModelLoader.MODEL_PATH,
		model_info["height"], _model_scale, model_info["meshes"].size(),
		"%d bones" % _skel.get_bone_count() if _skel else "none"])


func _process(dt: float) -> void:
	_t += dt
	var prev := pos
	if _grabbed:
		pos = Vector2(DisplayServer.mouse_get_position()) + _grab_offset
		if not (DisplayServer.mouse_get_button_state() & MOUSE_BUTTON_MASK_LEFT):
			release()  # button went up somewhere we never got the event
	elif _drift_t >= 0.0:
		_drift_t += dt
		var k := clampf(_drift_t * DRIFT_SPEED_PX_S / maxf(_drift_len, 1.0), 0.0, 1.0)
		pos = _drift_from.lerp(_drift_to, smoothstep(0.0, 1.0, k))
		if k >= 1.0:
			_drift_t = -1.0
			_drift_timer.start(randf_range(DRIFT_GAP_S.x, DRIFT_GAP_S.y))
	_vel = _vel.lerp((pos - prev) / maxf(dt, 0.0001), 1.0 - exp(-dt * 6.0))

	var bob := sin(_t * TAU * BOB_HZ) * BOB_PX + sin(_t * TAU * BOB2_HZ + 1.3) * BOB2_PX
	var sway := sin(_t * TAU * SWAY_HZ + 0.7) * SWAY_PX
	var lift := 0.0 if _grabbed else HOVER_PX
	position = Overlay.px_to_world(Vector2(pos.x + sway, pos.y - lift - bob))
	var target_lean := clampf(-_vel.x * LEAN_PER_SPEED, -LEAN_MAX, LEAN_MAX)
	_lean = lerpf(_lean, target_lean, 1.0 - exp(-dt * 5.0))
	rotation.z = _lean + sin(_t * TAU * 0.13) * 0.02

	_pose_body(dt)
	_blink(dt)


# ------------------------------------------------------------------ overlay contract

func is_grabbed() -> bool:
	return _grabbed


func grab() -> void:
	_grabbed = true
	body.stop_gesture()
	_drift_t = -1.0
	_drift_timer.stop()
	_grab_offset = pos - Vector2(DisplayServer.mouse_get_position())


func release() -> void:
	if not _grabbed:
		return
	_grabbed = false
	pos = _clamp_to_screen(pos, current_screen())
	_drift_timer.start(randf_range(DRIFT_GAP_S.x, DRIFT_GAP_S.y))


## Screen-space hit hull (Godot logical px) from the live skeleton, so it follows her pose.
func hull() -> Rect2:
	var f := Engine.get_process_frames()
	if f == _hull_frame:
		return _hull
	_hull_frame = f
	var pts := PackedVector2Array()
	if _skel:
		for b in HULL_BONES:
			var i := _skel.find_bone(b)
			if i >= 0:
				var g := _skel.global_transform * _skel.get_bone_global_pose(i).origin
				pts.append(Overlay.world_to_px(g))
	if pts.size() < 3:  # placeholder or unusual rig: a body band
		var feet := Overlay.world_to_px(position)
		_hull = Rect2(feet.x - TARGET_HEIGHT_PX * 0.2, feet.y - TARGET_HEIGHT_PX, TARGET_HEIGHT_PX * 0.4, TARGET_HEIGHT_PX)
		return _hull
	var r := Rect2(pts[0], Vector2.ZERO)
	for p in pts:
		r = r.expand(p)
	_hull = r.grow(TARGET_HEIGHT_PX * HULL_PAD).grow_side(SIDE_TOP, TARGET_HEIGHT_PX * HULL_TOP_PAD)
	return _hull


func current_screen() -> int:
	var s: int = overlays.screen_at(hull().get_center())
	return s if s >= 0 else maxi(0, overlays.screen_at(pos))


func screens_touched() -> PackedInt32Array:
	var s: PackedInt32Array = overlays.screens_overlapping(hull())
	if s.is_empty():
		s.append(0)
	return s


func set_mood(m: String) -> void:
	mood = m


# ------------------------------------------------------------------ movement

func _start_drift() -> void:
	if _grabbed:
		return
	var screen := current_screen()
	var target := pos + Vector2(randf_range(-1.0, 1.0), randf_range(-0.45, 0.35)) * DRIFT_RANGE_PX
	_drift_from = pos
	_drift_to = _clamp_to_screen(target, screen)
	_drift_len = _drift_from.distance_to(_drift_to)
	_drift_t = 0.0


## Keep her whole body (incl. hover and bob) inside the monitor's usable area.
func _clamp_to_screen(p: Vector2, screen: int) -> Vector2:
	var r: Rect2 = overlays.screen_rect(screen)
	var half_w := TARGET_HEIGHT_PX * 0.25
	var top := r.position.y + TARGET_HEIGHT_PX + HOVER_PX + BOB_PX + BOB2_PX + EDGE_MARGIN_PX
	return Vector2(clampf(p.x, r.position.x + half_w + EDGE_MARGIN_PX, r.end.x - half_w - EDGE_MARGIN_PX),
			clampf(p.y, top, r.end.y - EDGE_MARGIN_PX))


func _on_topology_changed() -> void:
	if overlays.screen_at(pos) < 0:
		var r: Rect2 = overlays.screen_rect(0)
		pos = _clamp_to_screen(r.get_center(), 0)


# ------------------------------------------------------------------ physics

## godot-vrm simulates springs in the SKELETON's space when the model sets no center, so moving
## the whole character (hover, drift, drag) never reaches the hair: it moves along rigidly. Giving
## it a world-fixed center makes the simulation world-space, so inertia and drag show. V-010.
func _anchor_springs_in_world() -> void:
	if not ("default_springbone_center" in _model):
		return  # placeholder or a non-VRM model
	var anchor := Node3D.new()
	anchor.name = "SpringWorldAnchor"
	anchor.top_level = true  # ignores Vic's transform: stays at the world origin
	add_child(anchor)
	_model.set("default_springbone_center", anchor)
	_model.set("override_springbone_center", true)


# ------------------------------------------------------------------ procedural idle

func _cache_rest() -> void:
	if _skel == null:
		return
	for i in _skel.get_bone_count():
		var parent := _skel.get_bone_parent(i)
		var prot := Quaternion.IDENTITY if parent < 0 else _skel.get_bone_global_rest(parent).basis.get_rotation_quaternion()
		_rest[_skel.get_bone_name(i)] = [i, prot, _skel.get_bone_rest(i).basis.get_rotation_quaternion()]


## Rotate a bone by `radians` around a GLOBAL axis, relative to its rest. Independent of how the
## rig's local bone axes are oriented, so it survives a model swap (same idea as the v0.2 demo).
func _rot(bone: String, axis: Vector3, radians: float) -> void:
	var j: Array = _rest.get(bone, [])
	if j.is_empty():
		return
	var space: Quaternion = j[1]
	_skel.set_bone_pose_rotation(j[0], (space.inverse() * Quaternion(axis, radians) * space * j[2]).normalized())


## Body pose for this frame: clips first (if synced), then the floating additives on top; without
## clips the old procedural T-pose relaxation stands in.
func _pose_body(dt: float) -> void:
	if body.available:
		body.advance(dt)
		_float_additives()
	else:
		_idle_pose()


## On top of a clip: Mixamo clips are made for standing, Vic floats. Let the lower legs and feet
## hang a little (as if weightless) and keep the ear idle. Composed onto the clip's pose.
func _float_additives() -> void:
	if _skel == null:
		return
	for side in [1.0, -1.0]:
		var n := "Left" if side > 0.0 else "Right"
		_rot_add(n + "LowerLeg", Vector3.RIGHT, FLOAT_KNEE_RAD + side * 0.05)
		_rot_add(n + "Foot", Vector3.RIGHT, FLOAT_FOOT_RAD + side * 0.04)
		_relax_fingers(n, side)
		var ear := 0.06 * sin(_t * 2.6 + (0.0 if side > 0.0 else 1.0)) \
				+ 0.4 * exp(-pow((fmod(_t + (0.0 if side > 0.0 else 2.73), 6.1) - 2.8) / 0.118, 2.0))
		var suf := "L" if side > 0.0 else "R"
		_rot("VicEarBase_" + suf, Vector3.BACK, side * ear * 0.31)
		_rot("VicEarTip_" + suf, Vector3.BACK, side * ear * 0.31 * 0.49)


## Mixamo clips carry no finger tracks, so the hands would stay flat as in the T-pose ("blades").
## A soft, slightly staggered curl (index least, little finger most) reads as a relaxed hand.
## Axes are in the rest (T-pose) frame: fingers point along +-X, palms face -Y, so a curl is a
## rotation about Z; the thumb folds about Y toward the palm.
func _relax_fingers(n: String, side: float) -> void:
	var breathe := 0.03 * sin(_t * TAU * 0.24)
	var spread := {"Index": 0.0, "Middle": 0.08, "Ring": 0.16, "Little": 0.24}
	for f in spread:
		var base: float = FINGER_CURL_RAD + spread[f] + breathe
		_rot(n + f + "Proximal", Vector3.BACK, -side * base)
		_rot(n + f + "Intermediate", Vector3.BACK, -side * base * 1.2)
		_rot(n + f + "Distal", Vector3.BACK, -side * base * 0.8)
	_rot(n + "ThumbProximal", Vector3.UP, side * 0.35)
	_rot(n + "ThumbDistal", Vector3.BACK, -side * 0.25)


## Like _rot, but on top of the bone's CURRENT pose (e.g. a clip) instead of its rest.
func _rot_add(bone: String, axis: Vector3, radians: float) -> void:
	var j: Array = _rest.get(bone, [])
	if j.is_empty():
		return
	var space: Quaternion = j[1]
	var cur := _skel.get_bone_pose_rotation(j[0])
	_skel.set_bone_pose_rotation(j[0], (space.inverse() * Quaternion(axis, radians) * space * cur).normalized())


func _idle_pose() -> void:
	if _skel == null:
		return
	var breathe := sin(_t * TAU * 0.24)
	for side in [1.0, -1.0]:
		var n := "Left" if side > 0.0 else "Right"
		_rot(n + "UpperArm", Vector3.BACK, -side * deg_to_rad(ARM_DOWN_DEG - 2.5 - 1.5 * breathe))
		_rot(n + "LowerArm", Vector3.RIGHT, -0.21)
		_rot(n + "LowerLeg", Vector3.RIGHT, 0.12 + side * 0.06)
		_rot(n + "Foot", Vector3.RIGHT, 0.16 + side * 0.05)
		# Optional bat ears: a slow living twitch. Skipped if the model has no such bones.
		var ear := 0.06 * sin(_t * 2.6 + (0.0 if side > 0.0 else 1.0)) \
				+ 0.4 * exp(-pow((fmod(_t + (0.0 if side > 0.0 else 2.73), 6.1) - 2.8) / 0.118, 2.0))
		var a := ear * 0.31
		var suf := "L" if side > 0.0 else "R"
		_rot("VicEarBase_" + suf, Vector3.BACK, side * a)
		_rot("VicEarTip_" + suf, Vector3.BACK, side * a * 0.49)
	_rot("Chest", Vector3.RIGHT, -0.015 * breathe)


func _find_blink() -> void:
	for mi: MeshInstance3D in model_info["meshes"]:
		var idx := mi.find_blend_shape_by_name("Fcl_EYE_Close")
		if idx >= 0:
			_blink_mesh = mi
			_blink_idx = idx
			return


func _blink(dt: float) -> void:
	if _blink_mesh == null:
		return
	_blink_t += dt
	if _blink_t < _next_blink:
		return
	var k := (_blink_t - _next_blink) / 0.16  # 160 ms blink
	_blink_mesh.set_blend_shape_value(_blink_idx, sin(clampf(k, 0.0, 1.0) * PI))
	if k >= 1.0:
		_blink_t = 0.0
		_next_blink = randf_range(BLINK_GAP_S.x, BLINK_GAP_S.y)
