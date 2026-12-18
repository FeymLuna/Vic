extends RefCounted
## ReplyStream: turns the raw token stream into what Vic does: one mood tag, then clean spoken
## sentences, one at a time, so the bubble (and later the voice) can start before the reply ends.
##
## Contract with the system prompt: every reply starts with exactly one tag like `[smug]`; the rest
## is spoken aloud, so stage directions, emoji and dashes are scrubbed here as a last belt.

const MOODS := ["smug", "bored", "curious", "pleased", "annoyed", "flustered", "soft", "sulky", "mischievous"]
const NEUTRAL := "neutral"
const MAX_TAG_WAIT := 24  # chars: if no tag shows up by then, she answered without one

var mood := ""            # "" until the tag is resolved
var _buf := ""            # raw text after the tag, not yet emitted as a sentence
var _head := ""           # raw text before the tag is resolved
var _emoji := RegEx.new()
var _stage := RegEx.new()
var _spaces := RegEx.new()
var _tag := RegEx.new()


func _init() -> void:
	_emoji.compile("[\\x{1F000}-\\x{1FAFF}\\x{2600}-\\x{27BF}\\x{FE0F}\\x{200D}]")
	_stage.compile("\\*[^*]*\\*|\\*")
	_spaces.compile("\\s+")
	_tag.compile("^\\s*\\[[A-Za-z]+\\]\\s*")


## Feed raw text. Returns {"mood": String or "", "sentences": PackedStringArray}. A mood is
## returned exactly once, as soon as it is known.
func feed(chunk: String) -> Dictionary:
	var out := {"mood": "", "sentences": PackedStringArray()}
	if mood == "":
		_head += chunk
		var stripped := _head.strip_edges(true, false)
		if stripped.begins_with("["):
			var close := stripped.find("]")
			if close < 0 and stripped.length() < MAX_TAG_WAIT:
				return out
			var tag := stripped.substr(1, close - 1).strip_edges().to_lower() if close > 0 else ""
			mood = tag if MOODS.has(tag) else NEUTRAL
			_buf = stripped.substr(close + 1) if close > 0 else stripped
		elif stripped == "":
			return out
		else:
			mood = NEUTRAL
			_buf = stripped
		out["mood"] = mood
	else:
		_buf += chunk
	out["sentences"] = _take_sentences(false)
	return out


## End of stream: whatever is left is the last sentence.
func finish() -> Dictionary:
	var out := {"mood": "", "sentences": PackedStringArray()}
	if mood == "":
		mood = NEUTRAL
		_buf = _head
		out["mood"] = mood
	out["sentences"] = _take_sentences(true)
	return out


## A sentence ends at . ! ? (or a run of them) followed by whitespace. "..." at the START of a
## sentence (Vic's pauses) stays with it; "Mr." style abbreviations are rare enough in her speech.
func _take_sentences(flush: bool) -> PackedStringArray:
	var out := PackedStringArray()
	var i := 0
	var start := 0
	while i < _buf.length():
		var c := _buf[i]
		if c in ".!?…":
			var j := i
			while j + 1 < _buf.length() and _buf[j + 1] in ".!?…\"'”’)":
				j += 1
			var body := _buf.substr(start, j + 1 - start)
			if j + 1 < _buf.length() and _buf[j + 1] in " \n\t" and _has_words(body):
				var s := clean(body)
				if s != "":
					out.append(s)
				start = j + 1
			i = j + 1
		else:
			i += 1
	_buf = _buf.substr(start)
	if flush:
		var s := clean(_buf)
		if s != "":
			out.append(s)
		_buf = ""
	return out


static func _has_words(s: String) -> bool:
	for ch in s:
		if ch.to_lower() != ch.to_upper():
			return true
	return false


## Spoken text only: no stage directions, emoji, stray tags or dashes (Feym: never a dash).
func clean(s: String) -> String:
	for t in ["<|channel>", "<channel|>", "<|turn>", "<turn|>"]:
		s = s.replace(t, "")
	s = _tag.sub(s, "")  # a second mood tag (e.g. in a resumed reply) is not spoken
	s = _stage.sub(s, "", true)
	s = _emoji.sub(s, "", true)
	s = s.replace(" — ", ", ").replace(" – ", ", ").replace("—", ", ").replace("–", ", ")
	s = _spaces.sub(s, " ", true).strip_edges()
	s = s.replace(" ,", ",").replace(",,", ",")
	return s if _has_words(s) else ""
