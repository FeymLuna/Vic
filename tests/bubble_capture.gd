extends Node
## Visual check of the speech bubble and the chat box in the container (Xvfb + OpenGL): boots the
## app without the brain, feeds the bubble two sentences, saves a crop around Vic and the bubble.
## Run: xvfb-run -s "-screen 0 1920x1080x24" godot --rendering-method gl_compatibility \
##        --path . res://tests/bubble_capture.tscn

const OUT := "user://bubble.png"


func _ready() -> void:
	var app: Node = load("res://main.tscn").instantiate()
	app.skip_single_instance = true
	app.start_brain = false
	add_child(app)
	for i in 60:
		await get_tree().process_frame
	app.vic._drift_timer.stop()
	app.vic._drift_t = -1.0
	app.bubble.begin()
	app.bubble.add_sentence("...You're back. I wasn't counting the minutes.")
	app.bubble.add_sentence("The candles were, though.")
	app.chat.open()
	app.chat.set_status("starting", "")
	for i in 60:
		await get_tree().process_frame
	var hull: Rect2 = app.vic.hull()
	var img := get_viewport().get_texture().get_image()
	var area := hull.grow(60).grow_side(SIDE_TOP, 140).grow_individual(140, 0, 140, 0)
	var r := Rect2i(area).intersection(Rect2i(Vector2i.ZERO, img.get_size()))
	var crop := img.get_region(r)
	var out := Image.create(crop.get_width(), crop.get_height(), false, Image.FORMAT_RGBA8)
	out.fill(Color(0.35, 0.37, 0.42))
	out.blend_rect(crop, Rect2i(Vector2i.ZERO, crop.get_size()), Vector2i.ZERO)
	out.save_png(OUT)
	var chat_img: Image = app.chat.get_texture().get_image()
	chat_img.save_png("user://chatbox.png")
	print("[bubble] saved %s; chat box %s at %s" % [ProjectSettings.globalize_path(OUT), app.chat.size, app.chat.position])
	get_tree().quit()
