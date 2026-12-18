extends Node
## Tray icon + the menu (talk, quit). The overlays never take focus, so there are no hotkeys: quitting
## goes through this menu, reachable from the tray icon AND by right-clicking Vic herself.

const ICON_SIZE := 32
const ID_QUIT := 0
const ID_TALK := 1

signal talk_requested

var _menu: PopupMenu


func _ready() -> void:
	_menu = PopupMenu.new()
	_menu.add_item("Mit Vic reden", ID_TALK)
	_menu.add_separator()
	_menu.add_item("Vic beenden", ID_QUIT)
	_menu.id_pressed.connect(_on_menu)
	add_child(_menu)
	if not DisplayServer.has_feature(DisplayServer.FEATURE_STATUS_INDICATOR):
		return  # headless / unsupported platform: right-click on Vic still works
	var tray := StatusIndicator.new()
	tray.tooltip = "Victoria Vane (Rechtsklick: reden oder beenden)"
	tray.icon = _make_icon()
	add_child(tray)
	tray.menu = tray.get_path_to(_menu)


## Open the menu at a desktop position (Godot logical screen coordinates).
func show_menu_at(screen_pos: Vector2i) -> void:
	_menu.position = screen_pos
	_menu.popup()


func _on_menu(id: int) -> void:
	if id == ID_QUIT:
		get_tree().quit()
	elif id == ID_TALK:
		talk_requested.emit()


## Placeholder icon: a rose dot. Replace with a real .ico once there is art for it.
func _make_icon() -> Texture2D:
	var img := Image.create(ICON_SIZE, ICON_SIZE, false, Image.FORMAT_RGBA8)
	var c := Vector2(ICON_SIZE, ICON_SIZE) * 0.5
	for y in ICON_SIZE:
		for x in ICON_SIZE:
			var d := Vector2(x + 0.5, y + 0.5).distance_to(c)
			img.set_pixel(x, y, Color("ea84bc", clampf(ICON_SIZE * 0.42 - d, 0.0, 1.0)))
	return ImageTexture.create_from_image(img)
