extends Node3D
## VicApp: composition root. Builds the overlays, puts Vic on the desktop, adds the tray icon.
## No logic of its own beyond wiring; systems (mood, brain, voice) plug in here later.

var overlays: OverlayManager
var vic: Vic


func _ready() -> void:
	if not OSBridge.acquire_single_instance():
		print("[VicApp] another Vic is already running, exiting")
		get_tree().quit()
		return
	overlays = OverlayManager.new()
	overlays.name = "Overlays"
	add_child(overlays)
	vic = Vic.new()
	vic.name = "Vic"
	vic.overlays = overlays
	add_child(vic)
	overlays.figure = vic
	var tray := Tray.new()
	tray.name = "Tray"
	add_child(tray)
	print("[VicApp] up: %d overlay(s), native bridge: %s" % [overlays.overlays.size(), OSBridge.is_native()])
