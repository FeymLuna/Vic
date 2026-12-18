extends Node
## Renders Vic during a scripted sideways drag and saves a contact strip of frames, to check spring
## motion in a cloud container (Xvfb + OpenGL). Same run recipe as preview_capture.tscn.

const OUT := "user://motion_strip.png"
const FRAMES := [0, 6, 12, 18, 26, 36, 50, 80]
const SWEEP_PX := 300.0
const SWEEP_FRAMES := 15.0


func _ready() -> void:
	var app: Node = load("res://main.tscn").instantiate()
	app.skip_single_instance = true
	add_child(app)
	var vic: Node3D = app.vic
	for i in 60:
		await get_tree().process_frame
	vic._drift_timer.stop()
	vic._drift_t = -1.0
	var start: Vector2 = vic.pos
	var shots: Array[Image] = []
	for f in FRAMES[-1] + 1:
		vic.pos = start + Vector2(SWEEP_PX * clampf(f / SWEEP_FRAMES, 0.0, 1.0), 0.0)
		await RenderingServer.frame_post_draw
		if f in FRAMES:
			var hull: Rect2 = vic.hull()
			var img := get_viewport().get_texture().get_image()
			var r := Rect2i(hull.grow_individual(140, 60, 140, 20)).intersection(Rect2i(Vector2i.ZERO, img.get_size()))
			shots.append(img.get_region(r))
	var w := 0
	var h := 0
	for s in shots:
		w += s.get_width()
		h = maxi(h, s.get_height())
	var strip := Image.create(w, h, false, Image.FORMAT_RGBA8)
	strip.fill(Color(0.35, 0.37, 0.42))
	var x := 0
	for s in shots:
		strip.blend_rect(s, Rect2i(Vector2i.ZERO, s.get_size()), Vector2i(x, 0))
		x += s.get_width()
	strip.save_png(OUT)
	print("[motion] saved %s (frames %s)" % [ProjectSettings.globalize_path(OUT), FRAMES])
	get_tree().quit()
