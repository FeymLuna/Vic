extends Node
## Renders Vic playing one clip (or the idle) at a fixed 30 fps clock and writes numbered PNG frames
## plus a contact strip, for judging motion quality in a cloud container (Xvfb + OpenGL).
## Args after "--": <clip or "idle"> [seconds] [every_nth_for_strip] [zoom, e.g. 3 = close-up]
## Run: xvfb-run -s "-screen 0 1920x1080x24" godot --rendering-method gl_compatibility --path . \
##        res://tests/clip_capture.tscn -- waving 4 10

const FPS := 30.0

func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	var clip: String = args[0] if args.size() > 0 else "idle"
	var secs: float = float(args[1]) if args.size() > 1 else 4.0
	var nth: int = int(args[2]) if args.size() > 2 else 10
	var zoom: float = float(args[3]) if args.size() > 3 else 1.0
	var app: Node = load("res://main.tscn").instantiate()
	app.skip_single_instance = true
	add_child(app)
	var vic: Node3D = app.vic
	vic._drift_timer.stop()
	vic.body.autonomy = false
	Engine.max_fps = 0
	for i in 20:
		await RenderingServer.frame_post_draw
	vic.set_process(false)  # drive her clock ourselves: deterministic 30 fps
	var zoom_center := Vector2.ZERO
	if zoom > 1.0:
		# Close-up: shrink the ortho view around her and render at full window size.
		var cam: Camera3D = app.overlays.overlays[0]["camera"]
		var h: Rect2 = vic.hull()
		zoom_center = h.get_center()
		cam.size /= zoom
		var w: Vector3 = app.overlays.px_to_world(zoom_center)
		cam.position = Vector3(w.x, w.y, cam.position.z)
		await RenderingServer.frame_post_draw
	if clip != "idle":
		vic.body.play(clip)
	var dir := "user://capture/%s" % clip
	DirAccess.make_dir_recursive_absolute(dir)
	var shots: Array[Image] = []
	var n := int(secs * FPS)
	var crop := Rect2i()
	for f in n:
		vic._process(1.0 / FPS)
		await RenderingServer.frame_post_draw
		var img := get_viewport().get_texture().get_image()
		if crop.size == Vector2i.ZERO:
			if zoom > 1.0:
				var sz := Vector2i(img.get_size().y * 0.62, img.get_size().y)
				crop = Rect2i((img.get_size() - sz) / 2, sz)
			else:
				crop = Rect2i(vic.hull().grow_individual(120, 50, 120, 30)).intersection(Rect2i(Vector2i.ZERO, img.get_size()))
		var c := img.get_region(crop)
		var out := Image.create(c.get_width(), c.get_height(), false, Image.FORMAT_RGBA8)
		out.fill(Color(0.35, 0.37, 0.42))
		out.blend_rect(c, Rect2i(Vector2i.ZERO, c.get_size()), Vector2i.ZERO)
		out.save_png("%s/f%04d.png" % [dir, f])
		if f % nth == 0:
			shots.append(out)
	var strip := Image.create(crop.size.x * shots.size(), crop.size.y, false, Image.FORMAT_RGBA8)
	for i in shots.size():
		strip.blit_rect(shots[i], Rect2i(Vector2i.ZERO, crop.size), Vector2i(i * crop.size.x, 0))
	strip.save_png("%s_strip.png" % dir)
	print("[capture] %s: %d frames -> %s" % [clip, n, ProjectSettings.globalize_path(dir)])
	get_tree().quit()
