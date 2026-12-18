extends Node
## Renders Vic once and saves a cropped PNG on a grey backdrop: a visual check that works in a
## cloud container (Xvfb + OpenGL), where the real D3D12 overlay cannot run. Not a Windows test.
## Run: xvfb-run -s "-screen 0 1920x1080x24" godot --rendering-method gl_compatibility \
##        --path . res://tests/preview_capture.tscn
## (import once the same way first, so textures are imported with a real renderer)

const OUT := "user://preview.png"


func _ready() -> void:
	var app: Node = load("res://main.tscn").instantiate()
	app.skip_single_instance = true
	add_child(app)
	for i in 150:
		await get_tree().process_frame
	var hull: Rect2 = app.vic.hull()
	var img := get_viewport().get_texture().get_image()
	var r := Rect2i(hull.grow(60)).intersection(Rect2i(Vector2i.ZERO, img.get_size()))
	var crop := img.get_region(r)
	var out := Image.create(crop.get_width(), crop.get_height(), false, Image.FORMAT_RGBA8)
	out.fill(Color(0.35, 0.37, 0.42))
	out.blend_rect(crop, Rect2i(Vector2i.ZERO, crop.get_size()), Vector2i.ZERO)
	out.save_png(OUT)
	print("[preview] saved %s (hull %s, top-left alpha %.2f)" % [ProjectSettings.globalize_path(OUT), hull, img.get_pixel(2, 2).a])
	get_tree().quit()
