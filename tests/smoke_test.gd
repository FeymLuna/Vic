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
	# Drag contract: grab follows the cursor offset, release keeps her on-screen.
	vic.grab()
	_check(vic.is_grabbed(), "grab works")
	vic.release()
	_check(not vic.is_grabbed(), "release works")
	_check(ov.screen_rect(vic.current_screen()).has_point(vic.pos), "she stays inside her monitor")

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


func _check(ok: bool, what: String) -> void:
	print(("  ok   " if ok else "  FAIL ") + what)
	if not ok:
		_fails += 1
