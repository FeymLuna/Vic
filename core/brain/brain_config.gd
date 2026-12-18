extends RefCounted
## BrainConfig: where the brain lives and how much of the GPU it may take.
##
## Read from `user://brain.cfg` (on Windows %APPDATA%\Vic\brain.cfg). A commented template is
## written on first start, so the knobs are discoverable without reading code. Every key is
## optional; missing keys keep the defaults below. Neither the model nor llama.cpp is in git.

const PATH := "user://brain.cfg"
const MODEL_FILE := "gemma-4-12B-it-Q4_K_M.gguf"

# [runtime]
var runtime_dir := ""      # folder with llama.dll + ggml*.dll (b10621); "" = search the usual places
var model := ""            # GGUF path; "" = search the usual places
var ctx := 8192            # context window in tokens; the brain test peaked at 2.3k
var gpu_layers := "all"    # "all" or a number of the 48 layers; fewer = partial CPU offload
var kv_type := "f16"       # KV cache type: f16, q8_0 (about half the KV VRAM), q4_0
var flash_attn := "auto"   # on / off / auto
var swa_full := true       # full sliding-window cache: lets each turn reuse the cached prompt
var threads := 0           # CPU threads for offloaded layers; 0 = llama.cpp default

# [sampling] Google's model card values for Gemma 4 (checked 2026-12-18)
var temperature := 1.0
var top_p := 0.95
var top_k := 64
var min_p := 0.0
var n_predict := 200

# [guard]
## observe (default): count and log copies and crutch words, change nothing.
## block: reject copied/self-repeated sentences (retry), push crutch words down, DRY on.
## off: no guard at all (raw Gemma, for A/B tests). The dash ban is not part of the guard.
var guard_mode := "observe"
var dry_multiplier := 0.8   # DRY: penalises repeating long token runs that already exist in the context
var dry_base := 1.75
var dry_allowed_length := 3
var max_retries := 2

# [privacy]
var log_text := false       # metrics are always logged; what was said only if this is true


static func load_or_default(path := PATH) -> RefCounted:
	var c := new()
	if not FileAccess.file_exists(path) and path == PATH:
		c.write_template(path)
	var f := ConfigFile.new()
	if f.load(path) != OK:
		return c
	for section in f.get_sections():
		for key in f.get_section_keys(section):
			if key in c:
				var v = f.get_value(section, key)
				c.set(key, v)
	c.gpu_layers = str(c.gpu_layers)
	return c


func write_template(path: String) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return
	f.store_string(TEMPLATE)


## Folder of the llama.cpp runtime: config value, then tools/llama (tools/fetch-llama.ps1), then
## the identical b10621 Vulkan build Feym already has from the voice audition.
func resolve_runtime_dir() -> String:
	var lib := "llama.dll" if OS.get_name() == "Windows" else "libllama.so"
	var cands := PackedStringArray()
	if runtime_dir != "":
		cands.append(runtime_dir)
	cands.append(ProjectSettings.globalize_path("res://tools/llama"))
	var home := OS.get_environment("USERPROFILE")
	if home != "":
		cands.append(home.path_join("Cowork/Projects/Vic/voice-audition/gguf/llama-vulkan"))
	for c in cands:
		if FileAccess.file_exists(c.path_join(lib)):
			return c
	return ""


func load_params() -> Dictionary:
	return {"n_gpu_layers": -1 if gpu_layers == "all" else int(gpu_layers), "n_ctx": int(ctx),
			"n_threads": int(threads), "flash_attn": str(flash_attn), "kv_type": str(kv_type),
			"swa_full": bool(swa_full)}


func resolve_model() -> String:
	var cands := PackedStringArray()
	if model != "":
		cands.append(model)
	var home := OS.get_environment("USERPROFILE")
	if home != "":
		cands.append(home.path_join("Cowork/Projects/Vic/brain/" + MODEL_FILE))
		cands.append(home.path_join("Cowork/Projects/Vic/brain-test/models/" + MODEL_FILE))
	for c in cands:
		if FileAccess.file_exists(c):
			return c
	return ""


func sampling() -> Dictionary:
	return {"temperature": temperature, "top_p": top_p, "top_k": top_k, "min_p": min_p,
			"repeat_penalty": 1.0}


func blocking() -> bool:
	return guard_mode == "block"


func observing() -> bool:
	return guard_mode == "observe" or guard_mode == "block"


func dry() -> Dictionary:
	if not blocking():
		return {}
	return {"dry_multiplier": dry_multiplier, "dry_base": dry_base,
			# Scan the whole context, so the prompt's example lines are covered too.
			"dry_allowed_length": dry_allowed_length, "dry_penalty_last_n": ctx,
			# Sentence punctuation does NOT break runs here (default breakers are \n : " *), so
			# a copied line is penalised across its full stops too.
			"dry_sequence_breakers": ["\n", ":", "\"", "*"]}


const TEMPLATE := """; Vic's brain (Gemma 4 12B via llama.cpp, inside Vic). Lines starting with ; are comments.
; Delete this file to get the defaults back.

[runtime]
; Folder with llama.dll and ggml*.dll (llama.cpp b10621). Empty = tools\\llama\\ (tools\\fetch-llama.ps1)
; or the voice-audition folder.
runtime_dir=""
; Empty = search %USERPROFILE%\\Cowork\\Projects\\Vic\\brain\\ and ...\\brain-test\\models\\
model=""
ctx=8192

; VRAM. Measured 2026-12-18 (brain test, llama-server of the same llama.cpp): all layers on the GPU, 8k context = 7.8 GB.
; Partial offload keeps layers on the CPU: less VRAM, slower replies. Gemma 4 12B has 48 layers.
; Rough guide (extrapolated from file size / 48 layers, NOT measured): each layer is about 0.15 GB,
; so gpu_layers=36 is about 2 GB less VRAM. Measure with Task Manager > GPU > dedicated memory.
gpu_layers="all"
; q8_0 roughly halves the KV cache.
kv_type="f16"
flash_attn="auto"
; true = full-size sliding-window cache, needed to reuse the cached prompt between turns
; (otherwise every reply re-reads the whole conversation). Costs some VRAM (not measured yet).
swa_full=true
threads=0

[sampling]
temperature=1.0
top_p=0.95
top_k=64
min_p=0.0
n_predict=200

[guard]
; Repetition guard against copied prompt lines and favourite words.
; observe = only count and log (user://logs/brain.jsonl), change nothing (default).
; block   = stop copied or repeated sentences, push favourite words down, DRY penalty on.
; off     = no guard at all.
guard_mode="observe"
dry_multiplier=0.8
dry_allowed_length=3
max_retries=2

[privacy]
; true = also log what was said to user://logs/brain.jsonl (default: only timings and counters).
log_text=false
"""
