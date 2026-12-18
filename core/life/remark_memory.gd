extends RefCounted
## RemarkMemory: the things you mention in passing, and Vic's way of remembering them.
##
## "She remembers casual remarks" is one of her quiet tells of affection. This store is that memory:
## small, local, bounded, and shaped for a 12B model's context.
##
## Capture: the brain notes a remark as a SHORT paraphrase in her words about you ("has a dentist
## appointment on Friday", "hates cilantro"), with a kind, a salience and optionally a due date. This
## class never sees raw chat; it validates, dedupes and stores what it is given.
## Recall: a ranked selection that fits a TOKEN BUDGET (relevance to the moment x retention x novelty),
## so the prompt never grows with the store. Callbacks: at most one remark at a time that she may bring
## up herself, gated by trust (with deniability: "not that I was listening").
##
## Locality: plain JSON in the app's user folder. No network code exists in Vic at all; forget(id) and
## forget_all() are there for the transparency page.
##
## Lesson from Fey (D-066/D-068): its profile was REPLACED wholesale at every consolidation and could
## silently drop facts; only `pinned` was safe. Here every remark is its own record, merges are
## explicit, and eviction is by a score you can inspect, never by an LLM rewrite.

const MAX_ITEMS := 150
const MAX_TEXT := 120
const DEDUPE_JACCARD := 0.6
const CHARS_PER_TOKEN := 3.6   # rough English estimate for Gemma's tokenizer; see docs/eigenleben.md
const DAY := 86400

## kind -> half-life in days (how long a remark stays vivid without being touched)
const HALF_LIFE_D := {"preference": 120.0, "person": 180.0, "fact": 120.0, "plan": 10.0, "event": 21.0, "feeling": 5.0}
const STOP := ["the", "and", "for", "with", "that", "this", "has", "have", "had", "they", "them", "their", "are",
	"was", "were", "his", "her", "him", "she", "you", "your", "about", "from", "into", "will", "would", "been",
	"just", "really", "very", "some", "on", "in", "at", "to", "of", "a", "an", "is", "it", "be", "not", "but"]

var items: Array = []  # [{id, text, kind, tags, salience, created, seen, used, uses, due, pinned}]
var _next_id := 1


## Store (or merge) a remark. Returns the record id, or -1 if rejected.
func note(text: String, kind: String, salience: float, now: int, due: int = 0, pinned: bool = false) -> int:
	var t := _clean(text)
	if t.length() < 4:
		return -1
	if not HALF_LIFE_D.has(kind):
		kind = "fact"
	var tags := keywords(t)
	if tags.is_empty():
		return -1
	for e in items:
		if e["kind"] == kind and _jaccard(tags, e["tags"]) >= DEDUPE_JACCARD:
			# The same thing said again: keep the newer wording, it is the more current fact.
			e["text"] = t
			e["tags"] = tags
			e["salience"] = maxf(float(e["salience"]), clampf(salience, 0.0, 1.0)) + 0.05
			e["salience"] = minf(float(e["salience"]), 1.0)
			e["seen"] = now
			if due > 0:
				e["due"] = due
			e["pinned"] = bool(e["pinned"]) or pinned
			return int(e["id"])
	var rec := {"id": _next_id, "text": t, "kind": kind, "tags": tags, "salience": clampf(salience, 0.0, 1.0),
		"created": now, "seen": now, "used": 0, "uses": 0, "due": due, "pinned": pinned}
	_next_id += 1
	items.append(rec)
	_evict(now)
	return int(rec["id"])


## How alive a remark still is (0..~1.3). Pinned ones never fade.
func retention(e: Dictionary, now: int) -> float:
	if bool(e["pinned"]):
		return 1.0 + float(e["salience"]) * 0.3
	var age_d := float(now - int(e["seen"])) / DAY
	var hl: float = HALF_LIFE_D.get(String(e["kind"]), 30.0)
	var due := int(e["due"])
	if due > 0:
		# A plan stays vivid until it happens, then fades fast once it is a few days past.
		var past_d := float(now - due) / DAY
		age_d = 0.0 if past_d < 0.0 else past_d
		hl = 3.0
	return float(e["salience"]) * pow(0.5, age_d / hl)


## The recall block for the prompt: the most useful remarks that fit `budget_tokens`.
## `context` = words of the moment (the user's last message, the active app); they raise relevance.
func recall_block(now: int, context: String, budget_tokens: int = 160) -> String:
	if items.is_empty():
		return ""
	var ctx := keywords(context)
	var scored: Array = []
	for e in items:
		var rel := _jaccard(ctx, e["tags"]) if not ctx.is_empty() else 0.0
		var fresh_use := 1.0
		if int(e["used"]) > 0:
			fresh_use = clampf(float(now - int(e["used"])) / (2.0 * DAY), 0.3, 1.0)
		scored.append([retention(e, now) * (1.0 + 3.0 * rel) * fresh_use, e])
	scored.sort_custom(func(a, b): return a[0] > b[0])
	var header := "[Things they mentioned in passing]"
	var used_chars := header.length() + 1
	var lines := PackedStringArray()
	var cap_chars := int(budget_tokens * CHARS_PER_TOKEN)
	for s in scored:
		if float(s[0]) < 0.05:
			break
		var line := "- " + _render(s[1], now)
		if used_chars + line.length() + 1 > cap_chars:
			continue  # a shorter one further down may still fit
		lines.append(line)
		used_chars += line.length() + 1
	if lines.is_empty():
		return ""
	return header + "\n" + "\n".join(lines)


## One remark she may bring up on her own right now, or {} if none fits. `traits` from Trust.
## Follow-ups (a plan whose day has come) win over plain callbacks.
func pick_callback(now: int, traits: Dictionary) -> Dictionary:
	var best := {}
	var best_score := 0.0
	for e in items:
		var due := int(e["due"])
		var score := 0.0
		if due > 0 and bool(traits.get("follow_ups", false)):
			var since_due := now - due
			if since_due >= 0 and since_due < 2 * DAY and int(e["used"]) < due:
				score = 2.0 + float(e["salience"])
		elif bool(traits.get("callbacks", false)) and due == 0:
			var age := now - int(e["seen"])
			var unused_for := now - int(e["used"])
			if age >= DAY and unused_for >= 4 * DAY and int(e["uses"]) < 3 and float(e["salience"]) >= 0.5:
				score = retention(e, now)
		if score > best_score:
			best_score = score
			best = e
	return best


func mark_used(id: int, now: int) -> void:
	for e in items:
		if int(e["id"]) == id:
			e["used"] = now
			e["uses"] = int(e["uses"]) + 1
			return


func forget(id: int) -> bool:
	for i in items.size():
		if int(items[i]["id"]) == id:
			items.remove_at(i)
			return true
	return false


func forget_all() -> void:
	items.clear()


func estimate_tokens(s: String) -> int:
	return int(ceil(float(s.length()) / CHARS_PER_TOKEN))


func save_to(d: Dictionary) -> void:
	d["remarks"] = {"items": items, "next_id": _next_id}


func load_from(d: Dictionary) -> void:
	var r: Dictionary = d.get("remarks", {})
	items = []
	for e in (r.get("items", []) as Array):
		if e is Dictionary and e.has("text"):
			var rec: Dictionary = e.duplicate(true)
			for k in ["id", "created", "seen", "used", "uses", "due"]:
				rec[k] = int(rec.get(k, 0))  # JSON numbers come back as floats
			rec["tags"] = PackedStringArray(rec.get("tags", []))
			items.append(rec)
	_next_id = int(r.get("next_id", items.size() + 1))


## Lowercase content words, deduped, at most 8. Public so the brain and tests use the same notion.
static func keywords(s: String) -> PackedStringArray:
	var out := PackedStringArray()
	var clean := ""
	for ch in s.to_lower():
		clean += ch if (ch >= "a" and ch <= "z") or (ch >= "0" and ch <= "9") or ch == "'" else " "
	for w in clean.split(" ", false):
		var word := w.trim_suffix("'s").trim_suffix("s") if w.length() > 4 else w
		if word.length() >= 3 and not STOP.has(word) and not out.has(word):
			out.append(word)
		if out.size() >= 8:
			break
	return out


func _render(e: Dictionary, now: int) -> String:
	var age_d := int(float(now - int(e["seen"])) / DAY)
	var when := "today" if age_d < 1 else ("yesterday" if age_d < 2 else "%d days ago" % age_d)
	var s := "%s (%s)" % [String(e["text"]), when]
	var due := int(e["due"])
	if due > 0:
		var dd := int(floor(float(due - now) / DAY))
		s += " [due today]" if dd == 0 else (" [due in %d days]" % dd if dd > 0 else " [was %d days ago]" % -dd)
	return s


func _evict(now: int) -> void:
	while items.size() > MAX_ITEMS:
		var worst := -1
		var worst_r := 1e9
		for i in items.size():
			if bool(items[i]["pinned"]):
				continue
			var r := retention(items[i], now)
			if r < worst_r:
				worst_r = r
				worst = i
		if worst < 0:
			return
		items.remove_at(worst)


static func _clean(s: String) -> String:
	var t := s.strip_edges().replace("\n", " ")
	for d in ["\u2014", "\u2013", "\u2015"]:
		t = t.replace(" " + d + " ", ", ").replace(d, ", ")  # no dashes, anywhere (Feym's rule)
	while t.find("  ") >= 0:
		t = t.replace("  ", " ")
	if t.length() > MAX_TEXT:
		t = t.substr(0, MAX_TEXT).strip_edges()
	return t


static func _jaccard(a: PackedStringArray, b: PackedStringArray) -> float:
	if a.is_empty() or b.is_empty():
		return 0.0
	var inter := 0
	for w in a:
		if b.has(w):
			inter += 1
	return float(inter) / float(a.size() + b.size() - inter)
