extends SceneTree
## Bakes a Mixamo FBX (exported "Without Skin") onto Vic's VRM skeleton as a self-contained Animation .res.
## The FBX is read at runtime through FBXDocument, so it can live anywhere (the Working Folder), it never
## has to enter the project or the public repo.
##
## Method (same idea as Fey's tool, rewritten): global-rotation transfer from keyframes and rest poses.
##   D = srcAnimGlobal * srcRestGlobal^-1 ; tgtGlobal = D * tgtRestGlobal ; local = parentGlobal^-1 * tgtGlobal
## Rest-pose agnostic, so Mixamo vs VRoid bone roll does not matter. Rotation only: root motion is dropped
## (she floats in place). Clavicles stay at rest (Mixamo's narrow clavicles fold her shoulders in).
## Fingers are transferred when the FBX animates them.
##
##   godot --headless --path . --script res://tools/retarget_anim.gd -- <in.fbx> <out.res> [leg_factor] [loop]
##
## leg_factor (0..1, default 1): damps the leg chain toward rest, for poses that would cut through clothes.
## loop: "loop" for idle loops, anything else (default) one-shot.

const MODEL := "res://character/model/Victoria-Vane.vrm"
const FPS := 60.0  # Mixamo exports 60 fps; keep every frame, the clip IS the quality

const MAP := {
	"Hips": "Hips", "Spine": "Spine", "Spine1": "Chest", "Spine2": "UpperChest", "Neck": "Neck", "Head": "Head",
	"LeftArm": "LeftUpperArm", "LeftForeArm": "LeftLowerArm", "LeftHand": "LeftHand",
	"RightArm": "RightUpperArm", "RightForeArm": "RightLowerArm", "RightHand": "RightHand",
	"LeftUpLeg": "LeftUpperLeg", "LeftLeg": "LeftLowerLeg", "LeftFoot": "LeftFoot", "LeftToeBase": "LeftToes",
	"RightUpLeg": "RightUpperLeg", "RightLeg": "RightLowerLeg", "RightFoot": "RightFoot", "RightToeBase": "RightToes",
}
const FINGERS := {"Thumb": "Thumb", "Index": "Index", "Middle": "Middle", "Ring": "Ring", "Pinky": "Little"}
const FINGER_JOINTS := ["Proximal", "Intermediate", "Distal"]
const THUMB_JOINTS := ["Metacarpal", "Proximal", "Distal"]
const LEG_BONES := ["LeftUpperLeg", "LeftLowerLeg", "LeftFoot", "LeftToes",
	"RightUpperLeg", "RightLowerLeg", "RightFoot", "RightToes"]


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() < 2:
		push_error("usage: -- <in.fbx> <out.res> [leg_factor] [loop]")
		quit(2)
		return
	var leg_factor: float = clampf(float(args[2]), 0.0, 1.0) if args.size() > 2 else 1.0
	var loop := args.size() > 3 and args[3] == "loop"
	quit(_bake(args[0], args[1], leg_factor, loop))


func _bake(src_path: String, out_path: String, leg_factor: float, loop: bool) -> int:
	var doc := FBXDocument.new()
	var state := FBXState.new()
	if doc.append_from_file(src_path, state) != OK:
		push_error("cannot read " + src_path)
		return 1
	var src_scene := doc.generate_scene(state)
	var src_skel := _find(src_scene, "Skeleton3D") as Skeleton3D
	var ap := _find(src_scene, "AnimationPlayer") as AnimationPlayer
	if src_skel == null or ap == null:
		push_error("no skeleton/animation in " + src_path)
		return 1
	var src_anim := _pick_anim(ap)
	var prefix := _mixamo_prefix(src_skel)

	var vrm: Node = (load(MODEL) as PackedScene).instantiate()
	var tgt_skel := _find(vrm, "Skeleton3D") as Skeleton3D
	var skel_rel := str(vrm.get_path_to(tgt_skel))

	var pairs := _bone_pairs(prefix)
	var rot_track := {}
	for ti in src_anim.get_track_count():
		if src_anim.track_get_type(ti) == Animation.TYPE_ROTATION_3D:
			var bi := src_skel.find_bone(String(src_anim.track_get_path(ti)).get_slice(":", 1))
			if bi >= 0:
				rot_track[bi] = ti

	var out := Animation.new()
	out.length = src_anim.length
	out.loop_mode = Animation.LOOP_LINEAR if loop else Animation.LOOP_NONE
	var track_of := {}
	var src_of := {}
	var fingers := 0
	for sname: String in pairs:
		var si := src_skel.find_bone(sname)
		var ti := tgt_skel.find_bone(pairs[sname])
		if si < 0 or ti < 0:
			continue
		var is_finger := not MAP.values().has(pairs[sname])
		if is_finger and not rot_track.has(si):
			continue  # fingers only when the clip moves them
		fingers += int(is_finger)
		var tr := out.add_track(Animation.TYPE_ROTATION_3D)
		out.track_set_path(tr, NodePath("%s:%s" % [skel_rel, pairs[sname]]))
		track_of[ti] = tr
		src_of[ti] = si
	var idxs := track_of.keys()
	idxs.sort()  # parents have lower indices in both rigs

	var src_rest := {}
	var tgt_rest := {}
	var steps := int(round(out.length * FPS))
	for s in steps + 1:
		var t := minf(s / FPS, out.length)
		var memo := {}
		var tgt_anim := {}
		for ti: int in idxs:
			var si: int = src_of[ti]
			var d := _anim_g(src_skel, si, src_anim, rot_track, t, memo) * _rest_g(src_skel, si, src_rest).inverse()
			if leg_factor < 1.0 and tgt_skel.get_bone_name(ti) in LEG_BONES:
				d = Basis(Quaternion.IDENTITY.slerp(d.get_rotation_quaternion(), leg_factor))
			var g := d * _rest_g(tgt_skel, ti, tgt_rest)
			tgt_anim[ti] = g
			var par := _animated_parent(tgt_skel, ti, tgt_anim, tgt_rest)
			out.rotation_track_insert_key(track_of[ti], t, (par.inverse() * g).get_rotation_quaternion())

	var err := ResourceSaver.save(out, out_path)
	print("BAKED %s <- %s : %.2fs, %d tracks (%d finger), %s, legs %.2f, err %d" % [
		out_path.get_file(), src_path.get_file(), out.length, out.get_track_count(), fingers,
		"loop" if loop else "one-shot", leg_factor, err])
	src_scene.free()
	vrm.free()
	return 0 if err == OK else 1


## Global rotation of the nearest ancestor: animated if we drive it, otherwise its rest (clavicles etc.).
func _animated_parent(skel: Skeleton3D, bi: int, anim: Dictionary, rest: Dictionary) -> Basis:
	var p := skel.get_bone_parent(bi)
	if p < 0:
		return Basis.IDENTITY
	if anim.has(p):
		return anim[p]
	# An undriven parent sits at its local rest, but under a possibly driven grandparent.
	return _animated_parent(skel, p, anim, rest) * skel.get_bone_rest(p).basis.orthonormalized()


func _bone_pairs(prefix: String) -> Dictionary:
	var pairs := {}
	for k: String in MAP:
		pairs[prefix + k] = MAP[k]
	for side in ["Left", "Right"]:
		for f: String in FINGERS:
			var joints: Array = THUMB_JOINTS if f == "Thumb" else FINGER_JOINTS
			for j in 3:
				pairs["%s%sHand%s%d" % [prefix, side, f, j + 1]] = "%s%s%s" % [side, FINGERS[f], joints[j]]
	return pairs


func _mixamo_prefix(skel: Skeleton3D) -> String:
	for i in skel.get_bone_count():
		var n := skel.get_bone_name(i)
		if n.ends_with("Hips"):
			return n.trim_suffix("Hips")
	return "mixamorig_"


func _pick_anim(ap: AnimationPlayer) -> Animation:
	var best: Animation = null
	for n in ap.get_animation_list():
		var a := ap.get_animation(n)
		if n.contains("mixamo") :
			return a
		if best == null or a.length > best.length:
			best = a  # Mixamo FBX may carry a stray short "Take 001"
	return best


func _rest_g(skel: Skeleton3D, bi: int, memo: Dictionary) -> Basis:
	if memo.has(bi):
		return memo[bi]
	var b := skel.get_bone_rest(bi).basis.orthonormalized()
	var p := skel.get_bone_parent(bi)
	var g: Basis = b if p < 0 else _rest_g(skel, p, memo) * b
	memo[bi] = g
	return g


func _anim_g(skel: Skeleton3D, bi: int, anim: Animation, tracks: Dictionary, t: float, memo: Dictionary) -> Basis:
	if memo.has(bi):
		return memo[bi]
	var b: Basis
	if tracks.has(bi):
		b = Basis(anim.rotation_track_interpolate(tracks[bi], t))
	else:
		b = skel.get_bone_rest(bi).basis.orthonormalized()
	var p := skel.get_bone_parent(bi)
	var g: Basis = b if p < 0 else _anim_g(skel, p, anim, tracks, t, memo) * b
	memo[bi] = g
	return g


func _find(n: Node, cls: String) -> Node:
	if n.is_class(cls):
		return n
	for c in n.get_children():
		var r := _find(c, cls)
		if r:
			return r
	return null
