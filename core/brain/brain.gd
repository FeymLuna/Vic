extends Node
## Brain: Vic's voice in text. Takes what the user typed, asks Gemma 4 12B (in-process, VicBrain),
## and hands back a mood and clean sentences while the reply is still streaming.
##
## Owns the conversation history, the system prompt for this session and the repetition guard.
## Knows nothing about bubbles, voices or bones: the UI and the figure listen to its signals.
##
## Repetition guard (see repetition_guard.gd), brain.cfg guard_mode:
## observe (default): every sentence is checked, copies and crutch words are counted and logged,
##   nothing is blocked or biased. Feym decides after real conversations what actually grates.
## block: a copied or self-repeated sentence aborts the stream; generation resumes from the accepted
##   text (pre-filled into the model turn) with the offending words pushed down. After max_retries the
##   reply ends at the last accepted sentence; if nothing was accepted she stays demonstratively silent.
## The dash ban is separate and always on (no dashes, Feym's standing rule).

signal status_changed(state: String, detail: String)
signal thinking                               # request sent, nothing back yet
signal mood_changed(mood: String)
signal sentence(text: String)                 # one clean sentence (guard-checked in block mode)
signal reply_finished(mood: String, text: String, stats: Dictionary)

const BrainConfig := preload("res://core/brain/brain_config.gd")
const LocalLLM := preload("res://core/brain/local_llm.gd")
const Guard := preload("res://core/brain/repetition_guard.gd")
const Prompt := preload("res://core/brain/gemma_prompt.gd")
const ReplyStream := preload("res://core/brain/reply_stream.gd")

const PERSONA_PROMPT := "res://character/persona/system_prompt.md"
const PERSONA_LINES := "res://character/persona/voice_lines.json"
const FINGERPRINTS := "user://brain_fingerprints.bin"
const LOG := "user://logs/brain.jsonl"
const AWAY_NOTE_MIN := 30            # minutes of silence before she is told the user was away
const CHARS_PER_TOKEN := 3.6         # history budget estimate (English); generous margin below
const HISTORY_MARGIN_TOKENS := 600
# Dashes: the voice reads them badly and Feym wants none. Banned at the token level as well.
const DASH_BAN := [["—", false], [" —", false], ["–", false], [" –", false]]

## Where her n-gram fingerprints and the metrics log go; tests set both to "" (no disk writes).
var fingerprints_path := FINGERPRINTS
var log_path := LOG
## Injected by tests; created in _ready otherwise. In the app both are the same LocalLLM node:
## `server` is its lifecycle side (state, start, stop), `client` its completion side.
var config: RefCounted
var server: Node
var client: Node

var system_prompt := ""
var history: Array = []         # [{user, model}]
var guard: RefCounted

var _busy := false
var _user_text := ""
var _stream: RefCounted
var _mood := ""
var _accepted := ""
var _attempt := 0
var _extra_bias := PackedStringArray()
var _hits: Array = []
var _t_send := 0.0
var _ttft := -1.0
var _pending := ""              # one message typed while the server was still loading
var _last_user_ms := -1
var _session_started := false
var _first_timings := {}
var _tok_ids := {}              # word -> PackedInt32Array, resolved once the model is ready


func _ready() -> void:
	if config == null:
		config = BrainConfig.load_or_default()
	guard = Guard.new()
	var lines := _load_lines()
	guard.setup(lines.get("known_lines", []), lines.get("crutch_words", []))
	if fingerprints_path != "":
		guard.load_fingerprints(fingerprints_path)
	system_prompt = FileAccess.get_file_as_string(PERSONA_PROMPT)
	if server == null:
		var llm: Node = LocalLLM.new()
		llm.config = config
		llm.name = "LocalLLM"
		add_child(llm)
		server = llm
		if client == null:
			client = llm
	server.state_changed.connect(_on_server_state)
	client.chunk.connect(_on_chunk)
	client.finished.connect(_on_finished)
	client.failed.connect(_on_failed)


func start() -> void:
	server.start()


func stop() -> void:
	client.cancel()
	server.stop()
	_save_fingerprints()


func _exit_tree() -> void:
	_save_fingerprints()


func _save_fingerprints() -> void:
	if guard and fingerprints_path != "":
		guard.save_fingerprints(fingerprints_path)


func state() -> String:
	return server.state


func is_busy() -> bool:
	return _busy


## The user said something. Interrupts a reply in progress (the accepted part is kept).
func ask(text: String) -> void:
	text = text.strip_edges()
	if text == "":
		return
	if not server.is_ready():
		if server.state == "starting":
			_pending = text
			status_changed.emit("starting", "she is still waking up; your message waits")
		else:
			status_changed.emit(server.state, server.detail)
		return
	if _busy:
		client.cancel()
		_finish_reply("interrupted")
	_begin(text)


# ------------------------------------------------------------------ one reply

func _begin(text: String) -> void:
	_user_text = _world_note() + text
	_busy = true
	_mood = ""
	_accepted = ""
	_attempt = 0
	_extra_bias = PackedStringArray()
	_hits = []
	_ttft = -1.0
	_first_timings = {}
	_t_send = Time.get_ticks_msec()
	_stream = ReplyStream.new()
	thinking.emit()
	_request()


func _request() -> void:
	var prefill := ""
	if _attempt > 0:
		prefill = "[%s] %s" % [_mood, _accepted]
		if _accepted != "":
			prefill += " "
		_stream = ReplyStream.new()
		_stream.mood = _mood  # the tag is already in the prefill
	var body := {
		"prompt": Prompt.build(system_prompt, _trimmed_history(), _user_text, prefill),
		"n_predict": int(config.n_predict),
		"cache_prompt": true,
		"stop": Prompt.STOP,
		"logit_bias": DASH_BAN + (guard.logit_bias(_extra_bias) if config.blocking() else []),
	}
	body.merge(config.sampling())
	body.merge(config.dry())
	client.complete(body)


func _on_chunk(text: String) -> void:
	if not _busy:
		return
	if _ttft < 0.0:
		_ttft = Time.get_ticks_msec() - _t_send
	var r: Dictionary = _stream.feed(text)
	if r["mood"] != "" and _mood == "":
		_mood = r["mood"]
		mood_changed.emit(_mood)
	for s in r["sentences"]:
		if not _accept(s):
			return


func _on_finished(info: Dictionary) -> void:
	if not _busy:
		return
	if _first_timings.is_empty():
		_first_timings = info.get("timings", {})
	var r: Dictionary = _stream.finish()
	if r["mood"] != "" and _mood == "":
		_mood = r["mood"]
		mood_changed.emit(_mood)
	for s in r["sentences"]:
		if not _accept(s):
			return
	_finish_reply(info.get("stopped_by", "eos"))


func _on_failed(reason: String) -> void:
	if not _busy:
		return
	push_warning("[Brain] request failed: " + reason)
	_finish_reply("error: " + reason)
	status_changed.emit("error", reason)


## true = sentence accepted and shown. false = rejected; a retry (or the end) is already under way.
func _accept(s: String) -> bool:
	if config.observing():
		var hit: Dictionary = guard.check_sentence(s, _accepted)
		if not hit.is_empty():
			_hits.append({"kind": hit["kind"], "match": hit["match"]})
			if not config.blocking():
				print("[Brain] guard (observe): %s copy \"%s\"" % [hit["kind"], hit["match"]])
			else:
				print("[Brain] guard: rejected %s copy \"%s\"" % [hit["kind"], hit["match"]])
				client.cancel()
				_attempt += 1
				if _attempt > int(config.max_retries):
					_finish_reply("guard")
					return false
				for w in Guard.distinctive_words(hit["match"]):
					if not _extra_bias.has(w):
						_extra_bias.append(w)
				_request()
				return false
	_accepted = s if _accepted == "" else _accepted + " " + s
	sentence.emit(s)
	return true


func _finish_reply(stopped_by: String) -> void:
	if not _busy:
		return
	_busy = false
	if _mood == "":
		_mood = ReplyStream.NEUTRAL
		mood_changed.emit(_mood)
	if _accepted == "":
		# Nothing survived the guard (or the server died first): a pause is in character.
		_accepted = "..."
		sentence.emit(_accepted)
	history.append({"user": _user_text, "model": "[%s] %s" % [_mood, _accepted]})
	guard.remember_reply(_accepted)
	var stats := {
		"ttft_ms": _ttft, "total_ms": Time.get_ticks_msec() - _t_send,
		"tok_s": _first_timings.get("predicted_per_second", 0.0),
		"prompt_n": _first_timings.get("prompt_n", 0), "cached_n": _first_timings.get("cache_n", 0),
		"guard_mode": config.guard_mode, "retries": _attempt, "guard_hits": _hits,
		"crutch": guard.crutch_in(_accepted) if config.observing() else {},
		"stopped_by": stopped_by,
		"words": _accepted.split(" ", false).size(), "mood": _mood,
	}
	_log(stats)
	reply_finished.emit(_mood, _accepted, stats)


# ------------------------------------------------------------------ context

## World notes in square brackets: the prompt tells her to react to them, never quote them.
func _world_note() -> String:
	var now := Time.get_ticks_msec()
	var note := ""
	if not _session_started:
		_session_started = true
		var t := Time.get_time_dict_from_system()
		note = "[It is %02d:%02d.] " % [t["hour"], t["minute"]]
	elif _last_user_ms >= 0 and now - _last_user_ms > AWAY_NOTE_MIN * 60000:
		note = "[The user was quiet for %d minutes.] " % int((now - _last_user_ms) / 60000)
	_last_user_ms = now
	return note


## Oldest exchanges drop out first once the estimate would not fit the context any more.
func _trimmed_history() -> Array:
	var budget := (int(config.ctx) - int(config.n_predict) - HISTORY_MARGIN_TOKENS) * CHARS_PER_TOKEN
	budget -= system_prompt.length() + _user_text.length()
	var out: Array = []
	var used := 0.0
	for i in range(history.size() - 1, -1, -1):
		var h: Dictionary = history[i]
		used += str(h["user"]).length() + str(h["model"]).length() + 40
		if used > budget:
			break
		out.push_front(h)
	return out


func _load_lines() -> Dictionary:
	var d = JSON.parse_string(FileAccess.get_file_as_string(PERSONA_LINES))
	return d if d is Dictionary else {}


## Prompt v3: v2 from the brain test, but the fixed example block is replaced by a few lines drawn
## per session. Drawn once per session so the prompt prefix stays cacheable.
func _on_server_state(s: String, d: String) -> void:
	status_changed.emit(s, d)
	if s == "ready" and config.blocking():
		_resolve_bias_tokens()
	if s == "ready" and _pending != "":
		var p := _pending
		_pending = ""
		ask(p)
	elif s != "starting":
		_pending = ""
		if _busy and s != "ready":
			client.cancel()
			_finish_reply("server " + s)


## Token ids for the guard's words, from the model's own tokenizer (a few dozen lookups, done
## once when the model is ready, before the first request).
func _resolve_bias_tokens() -> void:
	_tok_ids.clear()
	if not server.has_method("first_token"):
		return
	for w in guard.bias_vocabulary():
		var ids := PackedInt32Array()
		for v in Guard.token_variants(w):
			var t: Dictionary = server.first_token(v)
			if not t.is_empty() and t["piece"] is String and Guard.usable_first_piece(w, t["piece"]) \
					and not ids.has(int(t["id"])):
				ids.append(int(t["id"]))
		if not ids.is_empty():
			_tok_ids[w] = ids
			guard.set_token_ids(w, ids)
	print("[Brain] guard bias tokens resolved for %d words" % _tok_ids.size())


func _log(stats: Dictionary) -> void:
	if log_path == "":
		return
	var rec := stats.duplicate()
	rec["time"] = Time.get_datetime_string_from_system()
	if not config.log_text:
		# Copies of a known line (bible / prompt) are repo text and stay; her own repeats are
		# what she said, so only their kind is kept.
		rec["guard_hits"] = rec["guard_hits"].map(func(h): return h if h["kind"] == "protected" else {"kind": h["kind"]})
	if config.log_text:
		rec["user"] = _user_text
		rec["reply"] = _accepted
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(log_path).get_base_dir())
	var f := FileAccess.open(log_path, FileAccess.READ_WRITE if FileAccess.file_exists(log_path) else FileAccess.WRITE)
	if f:
		f.seek_end()
		f.store_line(JSON.stringify(rec))
