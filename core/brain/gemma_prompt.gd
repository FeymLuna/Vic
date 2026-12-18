extends RefCounted
## Gemma 4 prompt format, built by hand as one raw string for VicBrain.complete().
##
## Checked against Google's docs (2026-12-18): turns are `<|turn>ROLE\n ... <turn|>` with the roles
## system, user, model. With thinking off, Gemma 4 (all sizes except E2B/E4B) still emits an empty
## thought block `<|channel>thought\n<channel|>` before the answer, so we pre-fill it: the model
## starts straight with the answer and no thought tags can leak. Earlier thoughts are never put
## back into the history (the docs require stripping them).
##
## No `<bos>` here: VicBrain tokenizes with add_special, so llama.cpp inserts BOS when the model asks.
## The brain test put one in by hand and the server log warned about a double BOS on every request.

const TURN_OPEN := "<|turn>"
const TURN_CLOSE := "<turn|>"
const EMPTY_THOUGHT := "<|channel>thought\n<channel|>"
const STOP := ["<turn|>", "<|turn>", "<|channel>", "<channel|>"]


## history: Array of {"user": String, "model": String}; prefill: text the model turn already starts
## with (used to resume a reply after the guard rejected a sentence).
static func build(system: String, history: Array, user_text: String, prefill := "") -> String:
	var p := TURN_OPEN + "system\n" + system.strip_edges() + TURN_CLOSE + "\n"
	for h in history:
		p += TURN_OPEN + "user\n" + _clean(str(h["user"])) + TURN_CLOSE + "\n"
		p += TURN_OPEN + "model\n" + _clean(str(h["model"])) + TURN_CLOSE + "\n"
	p += TURN_OPEN + "user\n" + _clean(user_text) + TURN_CLOSE + "\n"
	p += TURN_OPEN + "model\n" + EMPTY_THOUGHT + prefill
	return p


## User text must not be able to open or close turns (prompt injection through the chat box).
static func _clean(s: String) -> String:
	for t in ["<|turn>", "<turn|>", "<|channel>", "<channel|>", "<|think|>", "<bos>", "<eos>"]:
		s = s.replace(t, "")
	return s.strip_edges()
