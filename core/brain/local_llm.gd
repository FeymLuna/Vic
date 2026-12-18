extends Node
## LocalLLM: Gemma inside Vic's own process, through the VicBrain GDExtension (V-020).
##
## One node plays both roles the brain needs: the "server" (state: off / missing / starting /
## ready / failed, start and stop) and the "client" (one streaming completion at a time, cancel).
## No socket anywhere. VicBrain does the heavy work on its own worker thread; this node polls its
## event queue in _process only while something is loading or generating.
##
## Missing pieces are a state, not a crash: no extension, no llama.cpp runtime or no model ->
## "missing" with a plain reason, and Vic keeps floating without a brain.

signal state_changed(state: String, detail: String)
signal chunk(text: String)
signal finished(info: Dictionary)   # {"stopped_by": "eos"|"limit"|"word", "timings": {...}}
signal failed(reason: String)

var config: RefCounted  # brain_config.gd
var state := "off"
var detail := ""

var _vb: RefCounted = null     # VicBrain
var _active := false           # a completion of ours is running
var _skip := 0                 # cancelled completions whose events are still in the queue


func _ready() -> void:
	set_process(false)


func is_ready() -> bool:
	return state == "ready"


func is_busy() -> bool:
	return _active


func start() -> void:
	if state in ["starting", "ready"]:
		return
	if not ClassDB.class_exists("VicBrain"):
		_set_state("missing", "VicBrain extension not built (os_bridge\\vicbrain\\build.cmd)")
		return
	var lib_dir: String = config.resolve_runtime_dir()
	if lib_dir == "":
		_set_state("missing", "llama.cpp runtime not found (tools\\fetch-llama.ps1, or runtime_dir= in brain.cfg)")
		return
	var model: String = config.resolve_model()
	if model == "":
		_set_state("missing", "model not found (%s, or model= in brain.cfg)" % config.MODEL_FILE)
		return
	if _vb == null:
		_vb = ClassDB.instantiate("VicBrain")
	if not _vb.open_runtime(lib_dir):
		_set_state("failed", _vb.last_error())
		return
	var params: Dictionary = config.load_params()
	_vb.load_model(model, params)
	_set_state("starting", "loading %s (gpu_layers %s, ctx %d, kv %s)" % [model.get_file(), config.gpu_layers, params["n_ctx"], params["kv_type"]])
	set_process(true)


## Frees the model (and its VRAM). Blocks until the worker has let go; used on quit.
func stop() -> void:
	if _vb:
		_vb.unload()
	_active = false
	_skip = 0
	set_process(false)
	if state != "missing":
		_set_state("off", "")


func _exit_tree() -> void:
	if _vb:
		_vb.unload()


## body: the same keys the brain always sends (prompt, n_predict, stop, logit_bias, sampling, DRY).
func complete(body: Dictionary) -> void:
	if not is_ready():
		failed.emit("brain not ready (%s)" % state)
		return
	cancel()
	var params := body.duplicate()
	var prompt: String = params.get("prompt", "")
	params.erase("prompt")
	_active = true
	_vb.complete(prompt, params)
	set_process(true)


func cancel() -> void:
	if _active:
		_vb.cancel()
		_skip += 1
		_active = false


## First token of `text` (no BOS) with its piece, for the guard's bias ids. Only while idle.
func first_token(text: String) -> Dictionary:
	if not is_ready() or _vb.is_busy():
		return {}
	var t: Array = _vb.tokenize_pieces(text)
	return t[0] if not t.is_empty() else {}


func _process(_dt: float) -> void:
	if _vb == null:
		set_process(false)
		return
	for ev in _vb.poll():
		match ev["type"]:
			"loaded":
				if ev["ok"]:
					_set_state("ready", "ready after %.1f s (%s)" % [float(ev["ms"]) / 1000.0, ev["detail"]])
				else:
					_set_state("failed", str(ev["detail"]))
			"token":
				if _skip == 0 and _active:
					chunk.emit(ev["text"])
			"done":
				if _skip > 0:
					_skip -= 1
				elif _active:
					_active = false
					finished.emit({"stopped_by": ev["stopped_by"], "timings": ev["timings"]})
			"error":
				if _skip > 0:
					_skip -= 1
				elif _active:
					_active = false
					failed.emit(str(ev["message"]))
	if state != "starting" and not _active and _skip == 0 and not _vb.is_busy():
		set_process(false)


func _set_state(s: String, d: String) -> void:
	state = s
	detail = d
	print("[LocalLLM] %s: %s" % [s, d.left(300)])
	state_changed.emit(s, d)
