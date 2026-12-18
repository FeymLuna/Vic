extends RefCounted
## ModelLoader: loads Vic's VRM so that swapping the file breaks nothing.
##
## Contract with the model (the ONLY assumptions the code makes):
## - VRM 1.0 humanoid, imported by the vendored godot-vrm addon, front facing +Z, T- or A-pose.
## - Humanoid bone names (Hips, Head, LeftUpperArm, ...). Optional extras are looked up by name
##   and simply skipped when missing (ear bones VicEar*, blend shape Fcl_EYE_Close).
## Everything else (size, pivot, mesh names, material count) is measured at load time.
##
## The VRM itself is NOT in git (docs/decisions.md V-004). tools/sync-model.cmd copies the current
## version from the working folder to MODEL_PATH and reimports it. If the file is missing the app
## still runs with a placeholder, so tests and fresh clones never break.
class_name ModelLoader

const MODEL_PATH := "res://character/model/Victoria-Vane.vrm"


## Returns {root: Node3D, skeleton: Skeleton3D|null, meshes: Array[MeshInstance3D],
##          height: float (model units), feet_y: float, placeholder: bool}
static func load_model() -> Dictionary:
	var root: Node3D = null
	var placeholder := false
	if ResourceLoader.exists(MODEL_PATH):
		var packed := load(MODEL_PATH) as PackedScene
		if packed:
			root = packed.instantiate() as Node3D
	if root == null:
		push_warning("[ModelLoader] %s missing or not imported, using placeholder (run tools/sync-model.cmd)" % MODEL_PATH)
		root = _placeholder()
		placeholder = true

	var meshes: Array[MeshInstance3D] = []
	var aabb := AABB()
	var first := true
	for n in root.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		meshes.append(mi)
		# Skinned AABBs are unreliable at ~200x scale; never let culling drop face/hair meshes.
		mi.extra_cull_margin = 16384.0
		var a := _relative_xform(root, mi) * mi.get_aabb()
		aabb = a if first else aabb.merge(a)
		first = false

	var skeleton: Skeleton3D = null
	var sks := root.find_children("*", "Skeleton3D", true, false)
	if not sks.is_empty():
		skeleton = sks[0]

	return {
		"root": root,
		"skeleton": skeleton,
		"meshes": meshes,
		"height": maxf(aabb.size.y, 0.01),
		"feet_y": aabb.position.y,
		"placeholder": placeholder,
	}


static func _relative_xform(root: Node3D, node: Node3D) -> Transform3D:
	var t := Transform3D.IDENTITY
	var n: Node = node
	while n != null and n != root:
		if n is Node3D:
			t = (n as Node3D).transform * t
		n = n.get_parent()
	return t


## A 1.5 m pink capsule: visible proof that overlay, hover and click-through work without the VRM.
static func _placeholder() -> Node3D:
	var root := Node3D.new()
	root.name = "Placeholder"
	var mi := MeshInstance3D.new()
	var cap := CapsuleMesh.new()
	cap.radius = 0.22
	cap.height = 1.5
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color("ea84bc")
	cap.material = mat
	mi.mesh = cap
	mi.position.y = 0.75
	root.add_child(mi)
	return root
