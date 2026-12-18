extends Node3D
## VicApp: composition root. Builds the overlays, puts Vic on the desktop, adds the tray icon.
## No logic of its own beyond wiring; systems (mood, brain, voice) plug in here later.
##
## Scripts are wired by preload, never by class_name: the global class cache only exists after an
## editor/--import pass, and a plain run on a fresh clone must not depend on it.

const OverlayManagerScript := preload("res://core/overlay/overlay_manager.gd")
const VicScript := preload("res://character/vic.gd")
const TrayScript := preload("res://ui/tray.gd")
const BrainScript := preload("res://core/brain/brain.gd")
const BubbleScript := preload("res://ui/speech_bubble.gd")
const ChatBoxScript := preload("res://ui/chat_box.gd")

## Tests set this before adding the app: a running Vic must not make a test exit silently.
var skip_single_instance := false
## Tests can keep the brain from loading the model (headless smoke test).
var start_brain := true
var overlays: Node
var vic: Node3D
var brain: Node
var bubble: Node3D
var chat: Window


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
	_build_brain(tray)
	print("[VicApp] up: %d overlay(s), native bridge: %s" % [overlays.overlays.size(), OSBridge.is_native()])


## Gemma brain + the text in/out around it. The app keeps running without it: if the llama.cpp runtime or
## the model is missing, the chat box says so and Vic simply floats on.
func _build_brain(tray: Node) -> void:
	brain = BrainScript.new()
	brain.name = "Brain"
	add_child(brain)
	bubble = BubbleScript.new()
	bubble.name = "SpeechBubble"
	bubble.figure = vic
	add_child(bubble)
	chat = ChatBoxScript.new()
	chat.name = "ChatBox"
	chat.figure = vic
	add_child(chat)
	tray.talk_requested.connect(chat.open)
	chat.submitted.connect(brain.ask)
	brain.status_changed.connect(chat.set_status)
	brain.thinking.connect(bubble.begin)
	brain.sentence.connect(bubble.add_sentence)
	brain.reply_finished.connect(func(_m, _t, _s): bubble.finish())
	brain.mood_changed.connect(vic.set_mood)
	if start_brain:
		brain.start()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST and brain:
		brain.stop()
