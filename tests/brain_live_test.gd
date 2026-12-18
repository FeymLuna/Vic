extends Node
## Live brain test with the REAL in-process path: VicBrain extension + llama.cpp shared libraries +
## a GGUF (in CI a tiny fixture model with Gemma 4's real tokenizer). Checks loading, missing
## pieces, streaming, cancel, prefix reuse, token-id bias, the dash ban and the whole Brain.ask
## loop. Says SKIP and exits 0 when the extension or the runtime is not available.
##
## Run: VIC_TEST_LLAMA_LIB=<dir with libllama.so / llama.dll> VIC_TEST_MODEL=<model.gguf> \
##      godot --headless --path . res://tests/brain_live_test.tscn

const BrainScript := preload("res://core/brain/brain.gd")
const BrainConfig := preload("res://core/brain/brain_config.gd")
const LocalLLM := preload("res://core/brain/local_llm.gd")
const Prompt := preload("res://core/brain/gemma_prompt.gd")

var _fails := 0


func _ready() -> void:
	var lib := OS.get_environment("VIC_TEST_LLAMA_LIB")
	var model := OS.get_environment("VIC_TEST_MODEL")
	if lib == "" or model == "" or not ClassDB.class_exists("VicBrain"):
		print("--- SKIP (needs the VicBrain extension, VIC_TEST_LLAMA_LIB and VIC_TEST_MODEL) ---")
		get_tree().quit(0)
		return
	await _test_missing(lib, model)
	await _test_live(lib, model)
	print("--- %s (%d failure(s)) ---" % ["PASS" if _fails == 0 else "FAIL", _fails])
	get_tree().quit(1 if _fails > 0 else 0)


func _cfg(lib: String, model: String) -> RefCounted:
	var c: RefCounted = BrainConfig.new()
	c.runtime_dir = lib
	c.model = model
	c.ctx = 4096
	c.gpu_layers = "0"
	return c


func _wait(cond: Callable, frames := 1500) -> bool:
	for i in frames:
		if cond.call():
			return true
		await get_tree().process_frame
	return false


func _test_missing(lib: String, model: String) -> void:
	print("missing pieces")
	var llm: Node = LocalLLM.new()
	llm.config = _cfg("/nonexistent", model)
	add_child(llm)
	llm.start()
	_check(llm.state == "missing" and llm.detail.contains("runtime"), "no runtime -> missing (%s)" % llm.detail)
	llm.config = _cfg(lib, "/nonexistent/model.gguf")
	llm.start()
	_check(llm.state == "missing" and llm.detail.contains("model"), "no model -> missing (%s)" % llm.detail)
	var junk := OS.get_temp_dir().path_join("vic-not-a-model.gguf")
	var f := FileAccess.open(junk, FileAccess.WRITE)
	f.store_string("this is not a gguf")
	f.close()
	llm.config = _cfg(lib, junk)
	llm.start()
	await _wait(func(): return llm.state != "starting")
	_check(llm.state == "failed", "broken model file -> failed, no crash (%s)" % llm.detail.left(70))
	DirAccess.remove_absolute(junk)
	llm.stop()
	llm.queue_free()


func _test_live(lib: String, model: String) -> void:
	print("live, in process")
	var b: Node = BrainScript.new()
	b.config = _cfg(lib, model)
	b.config.guard_mode = "block"  # exercise the full guard (bias ids, DRY) against the real tokenizer
	b.fingerprints_path = ""
	b.log_path = ""
	add_child(b)
	var llm: Node = b.server
	_check(llm == b.client, "one LocalLLM serves as both lifecycle and completion side")
	var t0 := Time.get_ticks_msec()
	b.start()
	_check(llm.state == "starting", "loading on the worker thread, state starting")
	var frames := [0]
	var up: bool = await _wait(func():
		frames[0] += 1
		return llm.state in ["ready", "failed"])
	_check(up and llm.state == "ready", "model loaded in %d ms while %d frames rendered on (%s)" % [Time.get_ticks_msec() - t0, frames[0], llm.detail])
	if llm.state != "ready":
		b.queue_free()
		return

	var res := {"text": "", "done": [], "fail": ""}
	var on_chunk := func(t): res["text"] += t
	var on_done := func(i): res["done"].append(i)
	var on_fail := func(r): res["fail"] = r
	llm.chunk.connect(on_chunk)
	llm.finished.connect(on_done)
	llm.failed.connect(on_fail)

	# Streaming + cancel: the old job stops, the next one is clean.
	llm.complete({"prompt": Prompt.build("sys", [], "hi"), "n_predict": 1500, "temperature": 1.0, "top_k": 64})
	await _wait(func(): return res["text"].split(" ", false).size() >= 8)
	_check(res["text"].split(" ", false).size() >= 8, "tokens stream in while generating")
	llm.cancel()
	res["text"] = ""
	t0 = Time.get_ticks_msec()
	llm.complete({"prompt": Prompt.build("sys", [], "hi"), "n_predict": 10, "temperature": 1.0, "top_k": 64})
	await _wait(func(): return res["done"].size() > 0 or res["fail"] != "")
	await _wait(func(): return false, 30)  # a stale finish of the cancelled job would land here
	_check(res["done"].size() == 1 and res["fail"] == "", "cancelled job swallowed, exactly one finish for the new one (%d)" % res["done"].size())
	_check(Time.get_ticks_msec() - t0 < 4000, "new request did not wait for the cancelled 1500-token job (%d ms)" % (Time.get_ticks_msec() - t0))
	_check(not res["text"].contains("\ufffd"), "UTF-8 intact across token boundaries")

	# Prefix reuse: same system prompt + one more turn evaluates only the new tail.
	var sys := "You are a test. ".repeat(40)
	res["done"].clear()
	llm.complete({"prompt": Prompt.build(sys, [], "hi"), "n_predict": 4})
	await _wait(func(): return res["done"].size() > 0)
	res["done"].clear()
	llm.complete({"prompt": Prompt.build(sys, [{"user": "hi", "model": "[smug] Hello."}], "and now?"), "n_predict": 4})
	await _wait(func(): return res["done"].size() > 0)
	var tm: Dictionary = res["done"][0]["timings"] if res["done"] else {}
	print("  second turn: cache_n %s, prompt_n %s" % [tm.get("cache_n"), tm.get("prompt_n")])
	_check(int(tm.get("cache_n", 0)) > 100 and int(tm.get("prompt_n", 999)) < 40, "KV prefix reused, only the new turn evaluated")

	# Token-id bias from the live tokenizer.
	var ids: Dictionary = b.guard._token_ids
	print("  resolved ids: tedious=%s suppose=%s droll=%s" % [ids.get("tedious"), ids.get("suppose"), ids.get("droll")])
	_check(ids.get("tedious", PackedInt32Array()).has(67271), "' tedious' resolved to its Gemma token id")
	_check(not ids.has("droll"), "'droll' (pieces ' d'+'roll') NOT biased: would hit every ' d'")

	# A/B on the same model: raw vs. the brain's bias after she said "tedious" twice, plus dash ban.
	b.guard.remember_reply("How tedious. Truly tedious.")
	var raw := await _sample(llm, res, [], 6)
	var guarded := await _sample(llm, res, b.guard.logit_bias() + BrainScript.DASH_BAN, 6)
	print("  ' tedious' in 6x60 tokens: raw %d, with bias %d; dashes: raw %d, with ban %d" % [raw.count(" tedious"), guarded.count(" tedious"), raw.count("—"), guarded.count("—")])
	_check(raw.count(" tedious") > 0 and guarded.count(" tedious") * 4 <= raw.count(" tedious"), "bias suppresses the crutch word")
	_check(raw.count("—") > 0 and guarded.count("—") == 0, "dash banned at the token level")
	llm.chunk.disconnect(on_chunk)
	llm.finished.disconnect(on_done)
	llm.failed.disconnect(on_fail)

	# The whole loop through Brain.ask (DRY on, as in the app).
	var done := []
	b.reply_finished.connect(func(m, t, s): done.append([m, t, s]))
	b.ask("hello vic")
	await _wait(func(): return not done.is_empty())
	_check(done.size() == 1 and not str(done[0][2]["stopped_by"]).begins_with("error"),
			"brain.ask produced a reply (%s): %s" % [done[0][2]["stopped_by"] if done else "", str(done[0][1]).left(70) if done else ""])
	if done:
		_check(not str(done[0][1]).contains("—"), "no dash in what she says")
		print("  stats: ", done[0][2])

	# Unload frees the model; loading again works.
	b.stop()
	_check(llm.state == "off", "stop() unloads (state off)")
	b.start()
	await _wait(func(): return llm.state in ["ready", "failed"])
	_check(llm.state == "ready", "reload after stop works")
	b.stop()
	b.queue_free()


func _sample(llm: Node, res: Dictionary, bias: Array, n: int) -> String:
	var all := ""
	for i in n:
		res["text"] = ""
		res["done"].clear()
		llm.complete({"prompt": "<|turn>user\nhi %d<turn|>\n<|turn>model\n" % i, "n_predict": 60,
				"temperature": 1.0, "top_k": 64, "top_p": 0.95, "logit_bias": bias})
		await _wait(func(): return res["done"].size() > 0 or res["fail"] != "")
		all += res["text"]
	return all


func _check(ok: bool, what: String) -> void:
	print(("  ok   " if ok else "  FAIL ") + what)
	if not ok:
		_fails += 1
