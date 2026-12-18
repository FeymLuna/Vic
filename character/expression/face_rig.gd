extends RefCounted
## FaceRig: binds the expression controller to whatever face the loaded model has.
##
## Everything is resolved BY NAME at bind time, never by index (shape indices moved between model
## versions). Two kinds of face channels exist:
## - VRM expressions ("happy", "VicBlush", ...): read from the model's own expression animations
##   (godot-vrm bakes every VRM expression into an AnimationPlayer). An expression can carry blend
##   shapes AND material changes; the blush, for instance, is a morph plus a UV shift along an
##   alpha ramp on "Rose Cheeks". Both are applied here, scaled by the weight, exactly once.
## - Raw blend shapes ("Fcl_EYE_Close", ...): set directly on every mesh that has them.
## A channel the model does not have is reported once by `missing()` and otherwise ignored, so a
## different or older model never breaks anything.
##
## Why the material part is not left to the AnimationPlayer: godot-vrm builds the expression
## animations while the materials are still StandardMaterial3D and only converts them to MToon
## afterwards, so the baked blush track targets `uv1_offset`, which the final ShaderMaterial does not
## have. Played as is, the blush would stay invisible. We translate that one case to the MToon
## parameter `_MainTex_ST` (see docs/decisions.md V-030). Nothing else may drive the blush in
## addition, or the offset would be applied twice.

var _root: Node
var _expr := {}          # name -> {"shapes": [[MeshInstance3D, idx, value]], "mats": [binding]}
var _shape_owners := {}  # raw shape name -> [[MeshInstance3D, idx]]
var _touched := {}       # "meshid:idx" -> [MeshInstance3D, idx] (zeroed as baseline each frame)
var _mats := []          # material bindings (all expressions), reset to their base each frame
var _missing := {}
var look := {}           # eye gaze poses: {"bones": [idx], "neutral": {idx: Quat}, "L"/"R"/"U"/"D": {idx: Quat}}


## Returns false if there is no face at all (placeholder): the controller then runs body-only.
func bind(model: Node, skeleton: Skeleton3D) -> bool:
	_root = model
	for n in model.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi.mesh == null:
			continue
		for i in mi.mesh.get_blend_shape_count():
			var s := String(mi.mesh.get_blend_shape_name(i))
			if not _shape_owners.has(s):
				_shape_owners[s] = []
			_shape_owners[s].append([mi, i])
	var player: AnimationPlayer = null
	for n in model.find_children("*", "AnimationPlayer", true, false):
		player = n
		break
	if player:
		_read_expressions(player)
		if skeleton:
			_read_look(player, skeleton)
	return not _shape_owners.is_empty()


func has_channel(name: String) -> bool:
	return _expr.has(name) or _shape_owners.has(name)


func has_expression(name: String) -> bool:
	return _expr.has(name)


func missing() -> Array:
	return _missing.keys()


## Apply a full set of face weights for this frame: {channel name: weight 0..1}. Everything this rig
## owns is reset first, so weights never accumulate across frames.
func apply(weights: Dictionary) -> void:
	var acc := {}  # touched key -> summed value
	for name: String in weights:
		var w: float = weights[name]
		if absf(w) < 0.0005:
			continue
		if _expr.has(name):
			for s: Array in _expr[name]["shapes"]:
				var k := _key(s[0], s[1])
				acc[k] = acc.get(k, 0.0) + w * float(s[2])
		elif _shape_owners.has(name):
			for o: Array in _shape_owners[name]:
				var k := _key(o[0], o[1])
				_touched[k] = o
				acc[k] = acc.get(k, 0.0) + w
		else:
			_missing[name] = true
	for k: String in _touched:
		var o: Array = _touched[k]
		(o[0] as MeshInstance3D).set_blend_shape_value(o[1], clampf(acc.get(k, 0.0), 0.0, 1.0))
	for b: Dictionary in _mats:
		b["acc"] = 0.0
	for name: String in weights:
		if _expr.has(name):
			for b: Dictionary in _expr[name]["mats"]:
				b["acc"] = b["acc"] + float(weights[name])
	for b: Dictionary in _mats:
		var m: Material = b["material"]
		var k := clampf(b["acc"], 0.0, 1.0)
		m.set(b["property"], b["base"].lerp(b["target"], k))


func _key(mi: MeshInstance3D, idx: int) -> String:
	return "%d:%d" % [mi.get_instance_id(), idx]


func _read_expressions(player: AnimationPlayer) -> void:
	var base := player.get_node(player.root_node)
	for anim_name in player.get_animation_list():
		if anim_name == "RESET" or anim_name.begins_with("look"):
			continue
		var anim := player.get_animation(anim_name)
		var e := {"shapes": [], "mats": []}
		var tex_st := {}  # material -> {"offset": Vector3, "scale": Vector3} (uv1_* tracks on MToon)
		for t in anim.get_track_count():
			if anim.track_get_key_count(t) == 0:
				continue
			var path := anim.track_get_path(t)
			var value: Variant = anim.track_get_key_value(t, 0)
			var node := base.get_node_or_null(NodePath(String(path.get_concatenated_names())))
			if anim.track_get_type(t) == Animation.TYPE_BLEND_SHAPE:
				var mi := node as MeshInstance3D
				var shape := String(path.get_concatenated_subnames())
				if mi and mi.mesh:
					var idx := mi.find_blend_shape_by_name(shape)
					if idx >= 0:
						e["shapes"].append([mi, idx, float(value)])
						_touched[_key(mi, idx)] = [mi, idx]
			elif anim.track_get_type(t) == Animation.TYPE_VALUE and node is MeshInstance3D:
				# "mesh:surface_9/material:uv1_offset" -> material resource + property name
				var subs := String(path.get_concatenated_subnames()).split(":")
				if subs.size() < 3 or subs[0] != "mesh":
					continue
				var mi := node as MeshInstance3D
				var surf := int(subs[1].trim_prefix("surface_").trim_suffix("/material"))
				if surf < 0 or surf >= mi.mesh.get_surface_count():
					continue
				var mat := mi.mesh.surface_get_material(surf)
				var prop := subs[2]
				if mat == null:
					continue
				if prop in mat:
					_add_mat(e, mat, prop, mat.get(prop), value)
				elif prop in ["uv1_offset", "uv1_scale"] and mat is ShaderMaterial:
					if not tex_st.has(mat):
						tex_st[mat] = {}
					tex_st[mat][prop] = value
		for mat: ShaderMaterial in tex_st:
			_bind_main_tex_st(e, mat, tex_st[mat])
		_expr[anim_name] = e


func _bind_main_tex_st(e: Dictionary, mat: ShaderMaterial, uv: Dictionary) -> void:
	var st: Variant = mat.get_shader_parameter("_MainTex_ST")
	if not (st is Vector4):
		return
	var off: Vector3 = uv.get("uv1_offset", Vector3(st.z, st.w, 0.0))
	var sc: Vector3 = uv.get("uv1_scale", Vector3(st.x, st.y, 1.0))
	var target := Vector4(sc.x, sc.y, off.x, off.y)
	_add_mat(e, mat, "shader_parameter/_MainTex_ST", st, target)
	if mat.next_pass is ShaderMaterial:  # MToon outline pass samples the same texture
		_add_mat(e, mat.next_pass, "shader_parameter/_MainTex_ST", st, target)


func _add_mat(e: Dictionary, mat: Material, prop: String, base: Variant, target: Variant) -> void:
	for b: Dictionary in _mats:  # share one binding per material property across expressions
		if b["material"] == mat and b["property"] == prop:
			e["mats"].append(b)
			return
	var b := {"material": mat, "property": prop, "base": base, "target": target, "acc": 0.0}
	_mats.append(b)
	e["mats"].append(b)


## Eye-bone poses from the model's look* expressions: the extremes the model author chose, so the
## gaze range is the model's own and no axis is guessed.
func _read_look(player: AnimationPlayer, sk: Skeleton3D) -> void:
	var bones := []
	for bn in ["LeftEye", "RightEye"]:
		var i := sk.find_bone(bn)
		if i >= 0:
			bones.append(i)
	if bones.is_empty():
		return
	look["bones"] = bones
	look["neutral"] = {}
	for i: int in bones:
		look["neutral"][i] = sk.get_bone_rest(i).basis.get_rotation_quaternion()
	for pair in [["L", "lookLeft"], ["R", "lookRight"], ["U", "lookUp"], ["D", "lookDown"]]:
		look[pair[0]] = {}
		for i: int in bones:
			look[pair[0]][i] = _bone_quat(player, pair[1], sk.get_bone_name(i), look["neutral"][i])


func _bone_quat(player: AnimationPlayer, anim_name: String, bone: String, fallback: Quaternion) -> Quaternion:
	if not player.has_animation(anim_name):
		return fallback
	var anim := player.get_animation(anim_name)
	for t in anim.get_track_count():
		if anim.track_get_type(t) == Animation.TYPE_ROTATION_3D and String(anim.track_get_path(t).get_concatenated_subnames()) == bone \
				and anim.track_get_key_count(t) > 0:
			return anim.track_get_key_value(t, 0)
	return fallback
