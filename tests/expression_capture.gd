extends Node
## Renders every mood (and a few reactions and masks) as frame sequences, so moods can be judged
## from a cloud container without running Vic on the desktop. Boots the real app scene, freezes
## her drift, and films her upper body through an extra camera that shares the overlay's world.
##
## Run (fixed fps makes the timing exact and the run deterministic):
##   xvfb-run -a -s "-screen 0 1920x1080x24" godot --rendering-method gl_compatibility --fixed-fps 30 \
##     --path . res://tests/expression_capture.tscn -- --out=/abs/dir [--only=mood1,mood2]
## --desktop: instead, one still per mood at the REAL on-screen size (her figure ~320 px, cropped
##   1:1 from the overlay view, beats off, 3 s settled) and <out>/desktop_sheet.png side by side:
##   the check that moods stay distinguishable at the size she actually has on the desktop.
## Output: <out>/<sequence>/f0000.jpg ... plus <out>/index.json (sequence, fps, per-frame values).
## tools/expression_sheets.py turns that into labeled contact strips and an MP4.

const FPS := 30
const SECONDS := 6.0
const SIZE := Vector2i(480, 600)  # per view; the saved frame is body | face side by side
const VIEW_M := 0.98            # body view: ortho height in world meters (bun tips to hips)
const FACE_M := 0.44            # face view: ears, brows, fang
const BG := Color(0.33, 0.34, 0.38)

## [name, call, args, lead-in mood]. Every sequence starts from `composed` (settled), then switches.
const SEQUENCES := [
	["composed", "set_mood", ["composed"]],
	["bored", "set_mood", ["bored"]],
	["skeptical", "set_mood", ["skeptical"]],
	["curious", "set_mood", ["curious"]],
	["scheming", "set_mood", ["scheming"]],
	["embarrassed", "set_mood", ["embarrassed"]],
	["offended", "set_mood", ["offended"]],
	["fond", "set_mood", ["fond"]],
	["smug", "set_mood", ["smug"]],
	["delighted", "set_mood", ["delighted"]],
	["wistful", "set_mood", ["wistful"]],
	["annoyed", "set_mood", ["annoyed"]],
	["sleepy", "set_mood", ["sleepy"]],
	# masks: the face says one thing, the ears another
	["offended_but_fond", "set_mood", ["offended", 1.0, "fond"]],
	["smug_but_embarrassed", "set_mood", ["smug", 1.0, "embarrassed"]],
	# reactions over the resting mood
	["react_startle", "react", ["startle"]],
	["react_brow_raise", "react", ["brow_raise"]],
	["react_eye_roll", "react", ["eye_roll"]],
	["react_scoff", "react", ["scoff"]],
	["react_pout", "react", ["pout"]],
]

var _out := ""
var _only := []
var _seconds := SECONDS
var _desktop := false


func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			_out = a.trim_prefix("--out=")
		elif a.begins_with("--seconds="):
			_seconds = float(a.trim_prefix("--seconds="))
		elif a == "--desktop":
			_desktop = true
		elif a.begins_with("--only="):
			_only = Array(a.trim_prefix("--only=").split(","))
	if _out == "":
		_out = ProjectSettings.globalize_path("user://expression_frames")
	DirAccess.make_dir_recursive_absolute(_out)

	var app: Node = load("res://main.tscn").instantiate()
	app.skip_single_instance = true
	add_child(app)
	await get_tree().process_frame
	var vic: Node3D = app.vic
	vic._drift_timer.stop()
	vic._drift_t = -1.0
	var ex: Node = vic.expression
	for i in 20:
		await get_tree().process_frame

	if _desktop:
		await _desktop_sheet(vic, ex)
		return
	var sk: Skeleton3D = vic.model_info["skeleton"]
	var head_y := vic.global_position.y + 1.3
	if sk:
		head_y = (sk.global_transform * sk.get_bone_global_pose(sk.find_bone("Head")).origin).y
	var views := [
		_view(Vector3(vic.global_position.x, head_y - VIEW_M * 0.3, 20.0), VIEW_M),
		_view(Vector3(vic.global_position.x, head_y + 0.05, 20.0), FACE_M),
	]

	var index := []
	for seq in SEQUENCES:
		if not _only.is_empty() and not (seq[0] in _only):
			continue
		ex.set_mood("composed", 1.0, "", true)
		ex.rng.seed = 7
		for i in FPS * 2:  # settle in the resting mood
			await get_tree().process_frame
		ex.callv(seq[1], seq[2])
		var dir: String = _out.path_join(seq[0])
		DirAccess.make_dir_recursive_absolute(dir)
		var frames := []
		for f in int(_seconds * FPS):
			await RenderingServer.frame_post_draw
			var out := Image.create(SIZE.x * views.size(), SIZE.y, false, Image.FORMAT_RGBA8)
			out.fill(BG)
			for v in views.size():
				var img: Image = views[v].get_texture().get_image()
				img.convert(Image.FORMAT_RGBA8)
				out.blend_rect(img, Rect2i(Vector2i.ZERO, SIZE), Vector2i(SIZE.x * v, 0))
			out.convert(Image.FORMAT_RGB8)
			out.save_jpg(dir.path_join("f%04d.jpg" % f), 0.92)
			frames.append({"t": f / float(FPS), "mood": ex.current_mood(), "felt": ex.current_felt()})
		index.append({"name": seq[0], "call": seq[1], "args": seq[2], "frames": frames.size()})
		print("[capture] %s: %d frames" % [seq[0], frames.size()])
	var fa := FileAccess.open(_out.path_join("index.json"), FileAccess.WRITE)
	fa.store_string(JSON.stringify({"fps": FPS, "seconds": _seconds, "sequences": index}, "  "))
	fa.close()
	print("[capture] done -> %s" % _out)
	get_tree().quit()


func _desktop_sheet(vic: Node3D, ex: Node) -> void:
	ex.set_beats_enabled(false)
	var shots: Array[Image] = []
	var names := []
	for seq in SEQUENCES:
		if seq[1] != "set_mood" or (not _only.is_empty() and not (seq[0] in _only)):
			continue
		ex.set_mood("composed", 1.0, "", true)
		for i in 10:
			await get_tree().process_frame
		ex.callv(seq[1], seq[2])
		for i in FPS * 3:
			await get_tree().process_frame
		await RenderingServer.frame_post_draw
		var img := get_viewport().get_texture().get_image()
		img.convert(Image.FORMAT_RGBA8)
		var hull: Rect2 = vic.hull()
		var c := hull.get_center()
		var r := Rect2i(Vector2i(int(c.x) - 110, int(hull.position.y) - 30), Vector2i(220, int(hull.size.y) + 60))
		r = r.intersection(Rect2i(Vector2i.ZERO, img.get_size()))
		var tile := Image.create(220, int(hull.size.y) + 60, false, Image.FORMAT_RGBA8)
		tile.fill(BG)
		tile.blend_rect(img.get_region(r), Rect2i(Vector2i.ZERO, r.size), Vector2i.ZERO)
		tile.convert(Image.FORMAT_RGB8)
		tile.save_png(_out.path_join("desktop_%s.png" % seq[0]))
		shots.append(tile)
		names.append(seq[0])
	var w := 0
	var h := 0
	for t in shots:
		w += t.get_width()
		h = maxi(h, t.get_height())
	var sheet := Image.create(maxi(w, 1), maxi(h, 1), false, Image.FORMAT_RGB8)
	sheet.fill(BG)
	var x := 0
	for t in shots:
		sheet.blit_rect(t, Rect2i(Vector2i.ZERO, t.get_size()), Vector2i(x, 0))
		x += t.get_width()
	sheet.save_png(_out.path_join("desktop_sheet.png"))
	var fa := FileAccess.open(_out.path_join("desktop_order.json"), FileAccess.WRITE)
	fa.store_string(JSON.stringify(names))
	fa.close()
	print("[capture] desktop sheet: %s" % [names])
	get_tree().quit()


## An extra camera on the overlay's world (same lights, same model), front orthographic like the overlay.
func _view(at: Vector3, height_m: float) -> SubViewport:
	var vp := SubViewport.new()
	vp.size = SIZE
	vp.transparent_bg = true
	vp.msaa_3d = Viewport.MSAA_4X
	vp.world_3d = get_viewport().world_3d
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(vp)
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = height_m
	cam.position = at
	vp.add_child(cam)
	cam.current = true
	return vp
