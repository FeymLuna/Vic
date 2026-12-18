extends RefCounted
## RepetitionGuard: keeps Vic from parroting her prompt and from leaning on favourite words.
##
## Gemma 4 12B, measured in the brain test (2026-12-18): it copies example lines from the system
## prompt word for word ("The room was just unusually quiet" in 3 of 4 long runs) and returns to
## the same crutch words ("I suppose" in 24 of 117 replies). Prompt wording alone halved the
## crutch words but could not stop the copying. So the guard works on three layers:
##
##  1. prevention, before sampling: `logit_bias()` pushes down the tokens of crutch words she used
##     in her last few replies (the server's DRY sampler, configured by the brain, additionally
##     punishes any long token run that already exists in the context, prompt included).
##  2. detection, per sentence while streaming: `check_sentence()` rejects a sentence that copies
##     a protected line (5 words in a row, or a short line whole) or repeats 6 words in a row of
##     something she said recently, in this session or in earlier ones.
##  3. memory: `remember_reply()` keeps fingerprints (hashes) of her recent n-grams, never the
##     text, so favourite answers are caught across sessions without storing what was said.
##
## Since 2026-12-18 (Feym) the brain runs it in observe mode by default: layer 2 and 3 only count
## and log, layer 1 is off. brain.cfg guard_mode=block switches the full guard on.
##
## Pure logic, no nodes, no I/O except the optional fingerprint file: unit-testable headless.

const PROTECTED_N := 5          # words in a row that count as copying a protected line
const SELF_N := 6               # words in a row that count as repeating herself
const SHORT_EXACT_MAX := 2      # protected lines this short only hit as a whole sentence
const RECENT_REPLIES := 60      # how many of her replies the self-repeat memory spans
const CRUTCH_WINDOW := 4        # a crutch word used in the last N replies gets biased
const CRUTCH_BIAS := -2.5       # logit bias per token, once
const CRUTCH_BIAS_HEAVY := -5.0 # used twice or more within the window

var _protected: Array = []             # [{text, words:PackedStringArray}]
var _protected_grams := {}             # n-gram string -> protected line
var _crutch: PackedStringArray = []
var _recent_grams: Array = []          # Array[PackedInt64Array], hashes of SELF_N-grams per reply, oldest first
var _recent_set := {}                  # hash -> count
var _recent_words: Array = []          # Array[PackedStringArray], words of the last CRUTCH_WINDOW replies (session only)
var _token_ids := {}                   # word -> PackedInt32Array, see set_token_ids()


func setup(protected_lines: Array, crutch_words: Array) -> void:
	_protected.clear()
	_protected_grams.clear()
	for line in protected_lines:
		var w := words(str(line))
		if w.is_empty():
			continue
		_protected.append({"text": str(line), "words": w})
		for g in _ngrams(w, PROTECTED_N):
			_protected_grams[g] = str(line)
	_crutch = PackedStringArray()
	for c in crutch_words:
		_crutch.append(" ".join(words(str(c))))


## Lowercase words without punctuation; apostrophes kept so "I'm" stays one word.
static func words(text: String) -> PackedStringArray:
	var t := text.to_lower()
	for pair in [["’", "'"], ["‘", "'"], ["“", " "], ["”", " "], ["…", " "]]:
		t = t.replace(pair[0], pair[1])
	var out := PackedStringArray()
	var cur := ""
	for ch in t:
		var c := ch.unicode_at(0)
		var is_word := (c >= 97 and c <= 122) or (c >= 48 and c <= 57) or c > 127 or ch == "'"
		if is_word:
			cur += ch
		elif cur != "":
			out.append(cur.trim_prefix("'").trim_suffix("'"))
			cur = ""
	if cur != "":
		out.append(cur.trim_prefix("'").trim_suffix("'"))
	return out


static func _ngrams(w: PackedStringArray, n: int) -> PackedStringArray:
	var out := PackedStringArray()
	for i in range(0, w.size() - n + 1):
		out.append(" ".join(w.slice(i, i + n)))
	return out


## Checks one new sentence. `before` is the already accepted text of the same reply, so a copy
## that straddles a sentence boundary is caught too (but only n-grams touching the new sentence
## count). Returns {} when clean, else {kind: "protected"|"self", match: String, line: String}.
func check_sentence(sentence: String, before := "") -> Dictionary:
	var prev := words(before)
	var new_w := words(sentence)
	if new_w.is_empty():
		return {}
	# Short protected lines: only as a whole sentence (2 words) or contained (3-4 words).
	var joined := " " + " ".join(new_w) + " "
	for p in _protected:
		var pw: PackedStringArray = p["words"]
		if pw.size() >= PROTECTED_N:
			continue
		var pj := " ".join(pw)
		if (pw.size() <= SHORT_EXACT_MAX and " ".join(new_w) == pj) \
				or (pw.size() > SHORT_EXACT_MAX and joined.contains(" " + pj + " ")):
			return {"kind": "protected", "match": pj, "line": p["text"]}
	var tail := prev.slice(maxi(0, prev.size() - (SELF_N - 1)))
	var all := tail.duplicate()
	all.append_array(new_w)
	var first_new := tail.size()
	for n_kind in [["protected", PROTECTED_N], ["self", SELF_N]]:
		var n: int = n_kind[1]
		# Straddling grams need at least 2 new words: "I didn't miss you." + "The candles..." shares
		# one word of the protected line's next part by chance, "...you. The room" does not.
		for i in range(maxi(0, first_new - n + 2), all.size() - n + 1):
			var g := " ".join(all.slice(i, i + n))
			if n_kind[0] == "protected" and _protected_grams.has(g):
				return {"kind": "protected", "match": g, "line": _protected_grams[g]}
			if n_kind[0] == "self" and _recent_set.has(g.hash()):
				return {"kind": "self", "match": g, "line": ""}
	return {}


## After a reply is final: feed the self-repeat memory and the crutch window.
func remember_reply(text: String) -> void:
	var w := words(text)
	var hashes := PackedInt64Array()
	for g in _ngrams(w, SELF_N):
		hashes.append(g.hash())
	_push_hashes(hashes)
	_recent_words.append(w)
	while _recent_words.size() > CRUTCH_WINDOW:
		_recent_words.pop_front()


func _push_hashes(hashes: PackedInt64Array) -> void:
	_recent_grams.append(hashes)
	for h in hashes:
		_recent_set[h] = _recent_set.get(h, 0) + 1
	while _recent_grams.size() > RECENT_REPLIES:
		for h in _recent_grams.pop_front():
			var c: int = _recent_set.get(h, 0) - 1
			if c <= 0:
				_recent_set.erase(h)
			else:
				_recent_set[h] = c


## Words whose token ids the brain should resolve once the server is up (via /tokenize).
## Biasing by string is not safe: llama.cpp then pushes down EVERY token of the string, and with
## Gemma's vocabulary "Tedious" is " Ted"+"ious", "droll" is " d"+"roll". So bias works on ids only.
func bias_vocabulary() -> PackedStringArray:
	var out := PackedStringArray()
	for c in _crutch:
		for w in distinctive_words(c):
			if not out.has(w):
				out.append(w)
	for p in _protected:
		for w in distinctive_words(p["text"]):
			if not out.has(w):
				out.append(w)
	return out


## The text variants a word appears as inside a reply; each tokenizes differently.
static func token_variants(word: String) -> PackedStringArray:
	return PackedStringArray([" " + word, " " + word.capitalize(), word.capitalize(), word])


## word -> ids to push down. Built by the brain: per variant, the FIRST token, and only if that
## token's piece is most of the word (at least 4 letters and 60 %), so the bias never hits
## generic pieces like " d", " Pe" or "Supp" (which would also push down "support").
func set_token_ids(word: String, ids: PackedInt32Array) -> void:
	_token_ids[word] = ids


static func usable_first_piece(word: String, piece: String) -> bool:
	var core := piece.strip_edges().to_lower()
	return core.length() >= 4 and core.length() * 5 >= word.length() * 3 and word.to_lower().begins_with(core)


## Crutch words she used within the window (and the extra words of a rejected copy) ->
## logit_bias entries [[token_id, bias], ...] for VicBrain.
func logit_bias(extra_words: PackedStringArray = PackedStringArray()) -> Array:
	var per_word := {}
	var counts := crutch_counts()
	for c in counts:
		for w in distinctive_words(c):
			per_word[w] = minf(per_word.get(w, 0.0), CRUTCH_BIAS_HEAVY if counts[c] >= 2 else CRUTCH_BIAS)
	for e in extra_words:
		per_word[e] = CRUTCH_BIAS_HEAVY
	var out: Array = []
	var seen := {}
	for w in per_word:
		for id in _token_ids.get(w, PackedInt32Array()):
			if not seen.has(id):
				seen[id] = true
				out.append([id, per_word[w]])
	return out


func crutch_counts() -> Dictionary:
	var counts := {}
	for w: PackedStringArray in _recent_words:
		var j := " " + " ".join(w) + " "
		for c in _crutch:
			var n := j.count(" " + c + " ")
			if n > 0:
				counts[c] = counts.get(c, 0) + n
	return counts


## Crutch words in one reply (observe mode statistics).
func crutch_in(text: String) -> Dictionary:
	var counts := {}
	var j := " " + " ".join(words(text)) + " "
	for c in _crutch:
		var n := j.count(" " + c + " ")
		if n > 0:
			counts[c] = n
	return counts


## Distinctive words of a rejected match (for the retry bias): skips short and very common words,
## so the retry does not push down "the" or "you".
static func distinctive_words(match_text: String) -> PackedStringArray:
	const COMMON := ["the", "you", "your", "you're", "was", "were", "just", "that", "this", "and",
			"but", "with", "have", "i'm", "i'll", "not", "for", "are", "it's", "then", "what", "when"]
	var out := PackedStringArray()
	for w in words(match_text):
		if w.length() >= 4 and not COMMON.has(w):
			out.append(w)
	return out


# ------------------------------------------------------------------ fingerprint persistence

## Saves only hashes of her recent n-grams (no text): favourite answers stay detectable across
## sessions, but nothing she or the user said can be read back from the file.
func save_fingerprints(path: String) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return
	f.store_var(_recent_grams)


func load_fingerprints(path: String) -> void:
	if not FileAccess.file_exists(path):
		return
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return
	var data = f.get_var()
	if data is Array:
		for h in data:
			if h is PackedInt64Array:
				_push_hashes(h)
