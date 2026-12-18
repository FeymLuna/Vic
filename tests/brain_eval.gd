extends SceneTree
## A/B evaluation of the repetition guard on the REAL model: the brain-test scenarios once with the
## guard off (raw Gemma, sampling as in the test) and once on. Headless, no overlay, no Vic on the
## desktop: only the brain (in this headless Godot) + this script. Uses brain.cfg (paths, gpu_layers) like the app.
##
## Run (Windows, GPU free): tools\brain-eval.cmd <scenarios.json> <out-dir> [samples]
## Writes <out-dir>/eval-guard-off.jsonl, eval-guard-on.jsonl and prints a comparison.

const BrainScript := preload("res://core/brain/brain.gd")
const BrainConfig := preload("res://core/brain/brain_config.gd")
const Guard := preload("res://core/brain/repetition_guard.gd")

var _brain: Node


func _init() -> void:
	var a := OS.get_cmdline_user_args()
	if a.size() < 2:
		print("usage: -- <scenarios.json> <out-dir> [samples=3]")
		quit(2)
		return
	_run.call_deferred(a[0], a[1], int(a[2]) if a.size() > 2 else 3)


func _run(scen_path: String, out_dir: String, samples: int) -> void:
	var sc = JSON.parse_string(FileAccess.get_file_as_string(scen_path))
	if not sc is Dictionary:
		print("cannot read ", scen_path)
		quit(2)
		return
	DirAccess.make_dir_recursive_absolute(out_dir)
	var jobs: Array = []
	for s in sc["scenarios"]:
		jobs.append([s["id"], s["turns"], samples])
	if sc.has("drift"):
		jobs.append([sc["drift"]["id"], sc["drift"]["turns"], 2])
	var summary := {}
	for mode in ["off", "on"]:
		summary[mode] = await _run_mode(mode == "on", jobs, out_dir.path_join("eval-guard-%s.jsonl" % mode))
	_print_summary(summary)
	quit(0)


func _run_mode(guard_on: bool, jobs: Array, out_path: String) -> Dictionary:
	var cfg: RefCounted = BrainConfig.load_or_default()
	cfg.guard_mode = "block" if guard_on else "off"
	cfg.log_text = true
	_brain = BrainScript.new()
	_brain.config = cfg
	_brain.fingerprints_path = OS.get_temp_dir().path_join("vic-eval-fingerprints-%s.bin" % ("on" if guard_on else "off"))
	DirAccess.remove_absolute(_brain.fingerprints_path)
	_brain.log_path = ""
	root.add_child(_brain)
	_brain.start()
	while _brain.state() == "starting":
		await process_frame
	if _brain.state() != "ready":
		print("brain not ready: ", _brain.server.detail)
		quit(1)
		return {}
	var out := FileAccess.open(out_path, FileAccess.WRITE)
	var recs: Array = []
	for job in jobs:
		for sample in job[2]:
			_brain.history.clear()
			_brain._session_started = false
			var turn := 0
			for u in job[1]:
				turn += 1
				var done := []
				var cb := func(m, t, st): done.append([m, t, st])
				_brain.reply_finished.connect(cb)
				_brain.ask(u)
				while done.is_empty():
					await process_frame
				_brain.reply_finished.disconnect(cb)
				var rec := {"guard": guard_on, "scenario": job[0], "sample": sample + 1, "turn": turn,
						"user": u, "reply": "[%s] %s" % [done[0][0], done[0][1]], "stats": done[0][2]}
				out.store_line(JSON.stringify(rec))
				recs.append(rec)
				print("[%s %s s%d t%d] %s" % ["on " if guard_on else "off", job[0], sample + 1, turn, rec["reply"].left(100)])
	out.close()
	_brain.stop()
	_brain.queue_free()
	await process_frame
	return _measure(recs)


## Measured the same way for both runs, with a fresh guard as the referee.
func _measure(recs: Array) -> Dictionary:
	var lines = JSON.parse_string(FileAccess.get_file_as_string("res://character/persona/voice_lines.json"))
	var ref := Guard.new()
	ref.setup(lines["known_lines"], [])
	var copies := 0
	var crutch := 0
	var ttft: Array = []
	var retries := 0
	var silent := 0
	var by_turn := {}
	for r in recs:
		var text: String = r["reply"].substr(r["reply"].find("]") + 1)
		if not ref.check_sentence(text).is_empty():
			copies += 1
		var w := " " + " ".join(Guard.words(text)) + " "
		for c in lines["crutch_words"]:
			crutch += w.count(" " + " ".join(Guard.words(c)) + " ")
		ttft.append(r["stats"]["ttft_ms"])
		retries += int(r["stats"]["retries"])
		if text.strip_edges() == "...":
			silent += 1
		var key := "%s/%d" % [r["scenario"], r["turn"]]
		by_turn[key] = by_turn.get(key, []) + [Guard.words(text)]
	# Diversity: mean pairwise word-set overlap of the samples of the same scenario turn (lower = more varied).
	var sims: Array = []
	for k in by_turn:
		var v: Array = by_turn[k]
		for i in v.size():
			for j in range(i + 1, v.size()):
				sims.append(_jaccard(v[i], v[j]))
	ttft.sort()
	return {"replies": recs.size(), "copies": copies, "crutch_words": crutch, "retries": retries,
			"silent": silent, "ttft_median_ms": ttft[ttft.size() / 2] if ttft else -1,
			"same_turn_overlap": (sims.reduce(func(a, b): return a + b, 0.0) / sims.size()) if sims else 0.0}


static func _jaccard(a: PackedStringArray, b: PackedStringArray) -> float:
	var sa := {}
	for x in a:
		sa[x] = true
	var inter := 0
	var sb := {}
	for x in b:
		if not sb.has(x):
			sb[x] = true
			if sa.has(x):
				inter += 1
	var union := sa.size() + sb.size() - inter
	return float(inter) / union if union > 0 else 0.0


func _print_summary(s: Dictionary) -> void:
	print("\n== guard A/B ==")
	for k in ["replies", "copies", "crutch_words", "same_turn_overlap", "retries", "silent", "ttft_median_ms"]:
		print("%-18s off: %-10s on: %s" % [k, str(s["off"].get(k)), str(s["on"].get(k))])
