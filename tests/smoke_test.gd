extends Node
## Headless smoke test: boots the real app scene, lets Vic live for a moment, checks the wiring
## and the model contract, prints a report, exits 0 (pass) or 1 (fail).
## Run: godot --headless --path . res://tests/smoke_test.tscn

const REQUIRED_BONES := ["Hips", "Spine", "Chest", "Neck", "Head", "LeftUpperArm", "RightUpperArm",
		"LeftLowerArm", "RightLowerArm", "LeftHand", "RightHand", "LeftUpperLeg", "RightUpperLeg",
		"LeftLowerLeg", "RightLowerLeg", "LeftFoot", "RightFoot"]
const OPTIONAL_BONES := ["VicEarBase_L", "VicEarTip_L", "VicEarBase_R", "VicEarTip_R"]
const OPTIONAL_SHAPES := ["Fcl_EYE_Close", "VicSmirkL", "VicSmirkR", "VicBrowUpL", "VicBrowUpR", "VicFang", "VicBlush"]

const VicScript := preload("res://character/vic.gd")
const OverlayManagerScript := preload("res://core/overlay/overlay_manager.gd")

var _fails := 0


func _ready() -> void:
	var app: Node = load("res://main.tscn").instantiate()
	app.skip_single_instance = true  # a running Vic on the desktop must not skip the checks
	add_child(app)
	for i in 90:
		await get_tree().process_frame
	var vic: Node3D = app.vic
	if vic == null:
		print("--- FAIL (app did not start) ---")
		get_tree().quit(1)
		return
	var ov: Node = app.overlays
	_check(ov.overlays.size() >= 1, "at least one overlay")
	_check(vic != null and vic.is_inside_tree(), "Vic is in the tree")
	var h: Rect2 = vic.hull()
	_check(h.has_area(), "hull has area: %s" % h)
	_check(h.size.y > VicScript.TARGET_HEIGHT_PX * 0.8 and h.size.y < VicScript.TARGET_HEIGHT_PX * 1.6, "hull height plausible (%.0f px)" % h.size.y)
	_check(Engine.max_fps > 0 and Engine.max_fps <= OverlayManagerScript.FPS_CAP, "fps paced to monitor (%d)" % Engine.max_fps)
	_check(vic.current_screen() >= 0, "Vic is on a screen")
	_check(vic.expression != null and vic.expression.current_mood() != "", "expression controller runs (mood %s)" % (vic.expression.current_mood() if vic.expression else "-"))
	# Drag contract: grab follows the cursor offset, release keeps her on-screen.
	vic.grab()
	_check(vic.is_grabbed(), "grab works")
	vic.release()
	_check(not vic.is_grabbed(), "release works")
	_check(ov.screen_rect(vic.current_screen()).has_point(vic.pos), "she stays inside her monitor")

	await _check_springs(vic)
	_check_hold(vic)

	var info: Dictionary = vic.model_info
	print("--- model report ---")
	print("placeholder: ", info["placeholder"])
	var sk: Skeleton3D = info["skeleton"]
	if sk:
		var missing := REQUIRED_BONES.filter(func(b): return sk.find_bone(b) < 0)
		_check(missing.is_empty(), "humanoid bones present (missing: %s)" % [missing])
		print("optional bones: ", OPTIONAL_BONES.map(func(b): return "%s=%s" % [b, sk.find_bone(b) >= 0]))
	var shapes := {}
	for mi: MeshInstance3D in info["meshes"]:
		for s in OPTIONAL_SHAPES:
			if mi.find_blend_shape_by_name(s) >= 0:
				shapes[s] = true
	print("optional shapes: ", OPTIONAL_SHAPES.map(func(s): return "%s=%s" % [s, shapes.has(s)]))
	var mats := {}
	for mi: MeshInstance3D in info["meshes"]:
		for si in mi.mesh.get_surface_count():
			var m := mi.get_active_material(si)
			if m:
				var kind := m.get_class()
				if m is ShaderMaterial and (m as ShaderMaterial).shader:
					kind = (m as ShaderMaterial).shader.resource_path.get_file()
				elif m is BaseMaterial3D:
					kind += "/" + ["opaque", "alpha", "scissor", "hash", "depth_prepass"][(m as BaseMaterial3D).transparency]
				mats[kind] = mats.get(kind, 0) + 1
	print("materials by kind: ", mats)
	print("--- %s (%d failure(s)) ---" % ["PASS" if _fails == 0 else "FAIL", _fails])
	get_tree().quit(1 if _fails > 0 else 0)


## A held gesture must stay on its last frame (offended arms stay crossed) and leave on stop_gesture().
## Skipped when no clips are synced (they live outside the repo).
func _check_hold(vic: Node3D) -> void:
	var body: Node = vic.body
	var clip := "thinking"
	if not body.has_clip(clip):
		print("hold check skipped (no clip '%s')" % clip)
		return
	body.autonomy = false
	body.play(clip, true)
	var sk: Skeleton3D = vic.model_info["skeleton"]
	var arm := sk.find_bone("RightLowerArm")
	var len: float = body.player.get_animation(clip).length
	var t := 0.0
	while t < len + 1.5:
		vic._process(1.0 / 30.0)
		t += 1.0 / 30.0
	var a := sk.get_bone_pose_rotation(arm)
	for i in 30:
		vic._process(1.0 / 30.0)
	var b := sk.get_bone_pose_rotation(arm)
	_check(body.current() == clip and body.holding(), "held gesture stays after its end")
	_check(a.angle_to(b) < 0.01, "held pose is stable (drift %.4f rad)" % a.angle_to(b))
	body.stop_gesture()
	_check(body.current() == "" and not body.holding(), "stop_gesture releases the hold")


## Springs must react to motion: jerk her sideways and watch a hair tip in the head's frame.
func _check_springs(vic: Node3D) -> void:
	var sk: Skeleton3D = vic.model_info["skeleton"]
	if sk == null or vic.model_info["placeholder"]:
		return
	var head := sk.find_bone("Head")
	var tips := ["Vic_Wave_0_5", "Vic_Bun_L_End", "Vic_Wave_3_5"].map(func(b): return sk.find_bone(b)).filter(func(i): return i >= 0)
	if head < 0 or tips.is_empty():
		print("  skip springs (no known spring tips in this model)")
		return
	vic._drift_timer.stop()
	vic._drift_t = -1.0
	# Modifier (spring) results only exist while the skeleton applies them, so sample them in
	# skeleton_updated; outside it Godot hands back the pre-modifier pose.
	var samples: Array = []
	var sampler := func(): samples.append(_tip_offsets(sk, head, tips))
	sk.skeleton_updated.connect(sampler)
	for f in 30:
		await get_tree().process_frame
	var rest: Array = samples[-1] if not samples.is_empty() else _tip_offsets(sk, head, tips)
	samples.clear()
	var start: Vector2 = vic.pos
	for f in 90:
		# 0.25 s sideways sweep of 300 px, then hold: a quick drag
		vic.pos = start + Vector2(300.0 * clampf(f / 15.0, 0.0, 1.0), 0.0)
		await get_tree().process_frame
	sk.skeleton_updated.disconnect(sampler)
	var max_dev := 0.0
	for now in samples:
		for i in now.size():
			max_dev = maxf(max_dev, now[i].distance_to(rest[i]))
	var series := PackedStringArray()
	for now in samples:
		var d := 0.0
		for i in now.size():
			d = maxf(d, now[i].distance_to(rest[i]))
		series.append("%.2f" % d)
	print("  spring tip deviation per frame: ", " ".join(series))
	var settle := 0.0
	for i in samples[-1].size():
		settle = maxf(settle, samples[-1][i].distance_to(rest[i]))
	_check(max_dev > 0.02, "spring bones swing on a drag (max tip deviation %.3f m)" % max_dev)
	_check(max_dev < 1.2 and not is_nan(max_dev), "springs stay sane (no explosion, max %.3f m)" % max_dev)
	_check(settle < 0.05, "springs settle after the drag (%.3f m off rest)" % settle)


func _tip_offsets(sk: Skeleton3D, head: int, tips: Array) -> Array:
	var h := sk.get_bone_global_pose(head)
	return tips.map(func(t): return h.affine_inverse() * sk.get_bone_global_pose(t).origin)


func _check(ok: bool, what: String) -> void:
	print(("  ok   " if ok else "  FAIL ") + what)
	if not ok:
		_fails += 1
