extends Node
## Test double for the lifecycle side of core/brain/local_llm.gd: a state you set by hand.

signal state_changed(state: String, detail: String)

var state := "ready"
var detail := ""
var host := "127.0.0.1"
var port := 1
var api_key := ""


func is_ready() -> bool:
	return state == "ready"


func start() -> void:
	pass


func stop() -> void:
	set_state("off", "")


func set_state(s: String, d := "") -> void:
	state = s
	detail = d
	state_changed.emit(s, d)
