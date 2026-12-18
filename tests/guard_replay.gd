extends SceneTree
## Replays recorded Gemma replies (brain-test JSONL: one {"scenario","sample","turn","reply"} per
## line) through the repetition guard and reports what it would have stopped. Detection only: it
## cannot show what Gemma would have said instead; that needs tools/brain-eval on the real model.
## The recordings are Feym's and stay out of the repo.
##
## Run: godot --headless --path . -s res://tests/guard_replay.gd -- <file.jsonl> [more.jsonl ...]

const Guard := preload("res://core/brain/repetition_guard.gd")
const ReplyStream := preload("res://core/brain/reply_stream.gd")


func _init() -> void:
	var files := OS.get_cmdline_user_args()
	if files.is_empty():
		print("usage: -- <file.jsonl> ...")
		quit(2)
		return
	var lines = JSON.parse_string(FileAccess.get_file_as_string("res://character/persona/voice_lines.json"))
	for path in files:
		_replay(path, lines)
	quit(0)


func _replay(path: String, lines: Dictionary) -> void:
	var g := Guard.new()
	g.setup(lines["known_lines"], lines["crutch_words"])
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		print("cannot read ", path)
		return
	var n := 0
	var hit_replies := 0
	var kinds := {}
	var examples := []
	var crutch_total := {}
	var crutch_flagged := 0
	while not f.eof_reached():
		var line := f.get_line().strip_edges()
		if line == "":
			continue
		var rec = JSON.parse_string(line)
		if not rec is Dictionary:
			continue
		n += 1
		var rs := ReplyStream.new()
		var r: Dictionary = rs.feed(str(rec["reply"]) + " ")
		var sents: PackedStringArray = r["sentences"]
		sents.append_array(rs.finish()["sentences"])
		# Would the crutch bias have been active for this reply? (words from her last few replies)
		var active: Dictionary = g.crutch_counts()
		var w := " " + " ".join(Guard.words(str(rec["reply"]))) + " "
		for c in lines["crutch_words"]:
			var cn := " ".join(Guard.words(c))
			var k := w.count(" " + cn + " ")
			if k > 0:
				crutch_total[cn] = crutch_total.get(cn, 0) + k
				if active.has(cn):
					crutch_flagged += k
		var accepted := ""
		var hit := {}
		for s in sents:
			hit = g.check_sentence(s, accepted)
			if not hit.is_empty():
				break
			accepted = s if accepted == "" else accepted + " " + s
		if not hit.is_empty():
			hit_replies += 1
			kinds[hit["kind"]] = kinds.get(hit["kind"], 0) + 1
			if examples.size() < 14:
				examples.append("%s t%s [%s] \"%s\"  <- %s" % [rec.get("scenario", "?"), rec.get("turn", "?"), hit["kind"], hit["match"], str(rec["reply"]).left(110)])
		g.remember_reply(" ".join(sents))
	print("== %s: %d replies, %d would be stopped (%s)" % [path.get_file(), n, hit_replies, kinds])
	for e in examples:
		print("   ", e)
	print("   crutch words in the recording: %s" % [crutch_total])
	print("   of those, used while the bias for that word would already have been active: %d" % crutch_flagged)
