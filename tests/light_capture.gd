extends Node
## Renders the same close-up of Vic under several light rigs, side by side, for judging the look in a
## cloud container (Xvfb + OpenGL). Output: user://capture/lights.png
## Run: xvfb-run -s "-screen 0 1920x1080x24" godot --rendering-method gl_compatibility --path . \
##        res://tests/light_capture.tscn -- [zoom]

func _variants(om: Node) -> Array:
	var old := {"ambient_color": Color(0.87, 0.75, 0.93), "ambient_energy": 0.6, "lights": [
		{"from": Vector3(-1, 2, 2), "color": Color("ffdedc"), "energy": 0.95},
		{"from": Vector3(1, 1, -1), "color": Color("8bddff"), "energy": 1.3}]}
	var key: Dictionary = om.LIGHT_RIG
	return [["alt (2 Lichter)", old], ["aktuell", key]]

func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	var zoom: float = float(args[0]) if args.size() > 0 else 2.2
	var app: Node = load("res://main.tscn").instantiate()
	app.skip_single_instance = true
	add_child(app)
	var vic: Node3D = app.vic
	vic._drift_timer.stop()
	vic.body.autonomy = false
	for i in 30:
		await RenderingServer.frame_post_draw
	vic.set_process(false)
	var cam: Camera3D = app.overlays.overlays[0]["camera"]
	var c: Vector2 = vic.hull().get_center()
	cam.size /= zoom
	var w: Vector3 = app.overlays.px_to_world(c)
	cam.position = Vector3(w.x, w.y, cam.position.z)
	var tiles: Array[Image] = []
	for v in _variants(app.overlays):
		app.overlays.apply_light_rig(v[1])
		for i in 4:
			await RenderingServer.frame_post_draw
		var img := get_viewport().get_texture().get_image()
		var sz := Vector2i(int(img.get_size().y * 0.6), img.get_size().y)
		var tile := Image.create(sz.x, sz.y, false, Image.FORMAT_RGBA8)
		tile.fill(Color(0.35, 0.37, 0.42))
		tile.blend_rect(img.get_region(Rect2i((img.get_size() - sz) / 2, sz)), Rect2i(Vector2i.ZERO, sz), Vector2i.ZERO)
		tiles.append(tile)
		print("[lights] ", v[0])
	var out := Image.create(tiles[0].get_width() * tiles.size(), tiles[0].get_height(), false, Image.FORMAT_RGBA8)
	for i in tiles.size():
		out.blit_rect(tiles[i], Rect2i(Vector2i.ZERO, tiles[i].get_size()), Vector2i(i * tiles[0].get_width(), 0))
	DirAccess.make_dir_recursive_absolute("user://capture")
	out.save_png("user://capture/lights.png")
	print("[lights] -> ", ProjectSettings.globalize_path("user://capture/lights.png"))
	get_tree().quit()
