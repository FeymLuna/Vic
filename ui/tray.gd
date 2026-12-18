extends Node
## Tray icon with the only way to quit (the overlays never take focus, so no hotkeys).
class_name Tray

const ICON_SIZE := 32


func _ready() -> void:
	if not DisplayServer.has_feature(DisplayServer.FEATURE_STATUS_INDICATOR):
		return  # headless / unsupported platform
	var menu := PopupMenu.new()
	menu.add_item("Vic beenden", 0)
	menu.id_pressed.connect(_on_menu)
	add_child(menu)
	var tray := StatusIndicator.new()
	tray.tooltip = "Victoria Vane"
	tray.icon = _make_icon()
	add_child(tray)
	tray.menu = tray.get_path_to(menu)


func _on_menu(id: int) -> void:
	if id == 0:
		get_tree().quit()


## Placeholder icon: a rose dot. Replace with a real .ico once there is art for it.
func _make_icon() -> Texture2D:
	var img := Image.create(ICON_SIZE, ICON_SIZE, false, Image.FORMAT_RGBA8)
	var c := Vector2(ICON_SIZE, ICON_SIZE) * 0.5
	for y in ICON_SIZE:
		for x in ICON_SIZE:
			var d := Vector2(x + 0.5, y + 0.5).distance_to(c)
			img.set_pixel(x, y, Color("ea84bc", clampf(ICON_SIZE * 0.42 - d, 0.0, 1.0)))
	return ImageTexture.create_from_image(img)
