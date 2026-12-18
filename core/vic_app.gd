extends Node3D
## VicApp: composition root. Builds the overlays, puts Vic on the desktop, adds the tray icon.
## No logic of its own beyond wiring; systems (mood, brain, voice) plug in here later.
##
## Scripts are wired by preload, never by class_name: the global class cache only exists after an
## editor/--import pass, and a plain run on a fresh clone must not depend on it.

const OverlayManagerScript := preload("res://core/overlay/overlay_manager.gd")
const VicScript := preload("res://character/vic.gd")
const TrayScript := preload("res://ui/tray.gd")
const LifeDriverScript := preload("res://core/life/life_driver.gd")

## Tests set this before adding the app: a running Vic must not make a test exit silently.
var skip_single_instance := false
var overlays: Node
var vic: Node3D
var life: Node  # core/life/life_driver.gd: her inner life (signal life_event, member life)


func _ready() -> void:
	if not skip_single_instance and not OSBridge.acquire_single_instance():
		print("[VicApp] another Vic is already running, exiting")
		get_tree().quit()
		return
	overlays = OverlayManagerScript.new()
	overlays.name = "Overlays"
	add_child(overlays)
	vic = VicScript.new()
	vic.name = "Vic"
	vic.overlays = overlays
	add_child(vic)
	overlays.figure = vic
	var tray: Node = TrayScript.new()
	tray.name = "Tray"
	add_child(tray)
	overlays.figure_right_clicked.connect(tray.show_menu_at)
	life = LifeDriverScript.new()
	life.name = "Life"
	add_child(life)
	print("[VicApp] up: %d overlay(s), native bridge: %s" % [overlays.overlays.size(), OSBridge.is_native()])
