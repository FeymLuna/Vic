extends Node
## Test double for the completion side of core/brain/local_llm.gd: same signals and calls, no model. Each complete()
## pops the next scripted reply and streams it in small chunks over the next frames.

signal chunk(text: String)
signal finished(info: Dictionary)
signal failed(reason: String)

var host := "127.0.0.1"
var port := 0
var api_key := ""
var scripts: Array = []        # Array of String (reply) or {"fail": reason}
var bodies: Array = []         # every request body, for assertions
var _gen := 0
var _busy := false


func is_busy() -> bool:
	return _busy


func complete(body: Dictionary) -> void:
	bodies.append(body)
	_gen += 1
	_busy = true
	var id := _gen
	var script = scripts.pop_front() if not scripts.is_empty() else "[bored] ..."
	_play(id, script)


func cancel() -> void:
	_gen += 1  # invalidates the running playback
	_busy = false


func _play(id: int, script) -> void:
	await get_tree().process_frame
	if script is Dictionary:
		if id == _gen:
			_busy = false
			failed.emit(script["fail"])
		return
	var text: String = script
	var i := 0
	while i < text.length():
		if id != _gen:
			return
		chunk.emit(text.substr(i, 7))
		i += 7
		await get_tree().process_frame
	if id == _gen:
		_busy = false
		finished.emit({"stopped_by": "eos", "timings": {"predicted_per_second": 55.0, "prompt_n": 10}})
