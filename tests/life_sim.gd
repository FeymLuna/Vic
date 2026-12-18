extends SceneTree
## Fast-forward simulation: Vic lives N days next to a SYNTHETIC user (an assumption, not anyone's real
## schedule) in one-minute steps. Prints what she did, how often she spoke up and why she kept quiet,
## when trust tiers were reached, and how much of the user's desk time she was awake per rhythm profile.
## Run: godot --headless --path . --script res://tests/life_sim.gd [-- days=120 profile=protest]
## Deterministic (seeded). Exit 0 unless an invariant breaks.

const VicLife := preload("res://core/life/vic_life.gd")
const LifeClock := preload("res://core/life/life_clock.gd")

const T0 := 1_798_761_600.0  # 2027-01-01 00:00 UTC; minute-of-day is passed explicitly (local time)
const REMARKS := [
	["hates cilantro", "preference", 0.6, 0], ["is learning Japanese", "fact", 0.6, 0],
	["has a dentist appointment", "plan", 0.8, 2], ["has a big deadline at work", "plan", 0.8, 3],
	["their sister visits soon", "person", 0.7, 5], ["loves rain on the window", "preference", 0.5, 0],
	["slept badly last night", "feeling", 0.4, 0], ["is building a new PC", "fact", 0.6, 0],
	["went climbing on the weekend", "event", 0.5, 0], ["drinks too much coffee", "fact", 0.4, 0],
]

var rng := RandomNumberGenerator.new()


func _init() -> void:
	var days := 120
	var only := ""
	for a in OS.get_cmdline_user_args():
		if a.begins_with("days="):
			days = int(a.substr(5))
		elif a.begins_with("profile="):
			only = a.substr(8)
	var fails := 0
	for prof in [LifeClock.PROFILE_PROTEST, LifeClock.PROFILE_LITERAL, LifeClock.PROFILE_ANCHORED]:
		if only.is_empty() or only == prof:
			fails += _run(prof, days, prof == LifeClock.PROFILE_PROTEST and only.is_empty() or prof == only)
	quit(1 if fails > 0 else 0)


## The synthetic user. Returns {present, idle_s, fg, fullscreen} for a weekday/weekend minute.
func user_at(day: int, m: int) -> Dictionary:
	var weekend := (day % 7) >= 5
	var blocks: Array
	if weekend:
		blocks = [[10 * 60, 14 * 60, "BROWSER"], [15 * 60, 20 * 60, "MEDIA"], [20 * 60, 22 * 60, "GAME"], [22 * 60, 24 * 60 + 60, "BROWSER"]]
	else:
		blocks = [[7 * 60 + 30, 12 * 60, "WORK"], [13 * 60, 17 * 60, "WORK"], [19 * 60, 23 * 60 + 30, "BROWSER"]]
	for b in blocks:
		var mm := m if m >= int(b[0]) or int(b[1]) <= 1440 else m + 1440
		if mm >= int(b[0]) and mm < int(b[1]):
			var fg := String(b[2])
			var idle := rng.randf_range(0.0, 12.0) if fg == "WORK" else rng.randf_range(0.0, 60.0)
			return {"present": true, "idle_s": idle, "fg": fg, "fullscreen": fg == "GAME"}
	return {"present": false, "fg": "", "fullscreen": false}


func _run(profile: String, days: int, verbose: bool) -> int:
	rng.seed = 1234
	var L = VicLife.new(77)
	L.clock.profile = profile
	var idle_since := 0.0
	var pending_reply := -1.0
	var stats := {"initiate": 0, "reply_to_her": 0, "user_msgs": 0, "topics": {}, "silence": {}, "acts": {},
		"init_by_phase": {}, "present_min": 0, "present_awake_min": 0, "present_by_phase": {}}
	var tier_day := {}
	var max_ctx := 0
	var log_day := 30
	var timeline := PackedStringArray()
	var fails := 0
	for day in days:
		var date := "2027-%02d-%02d" % [1 + day / 28, 1 + day % 28]  # fake calendar: only "new day" matters
		for m in 1440:
			var now := T0 + day * 86400.0 + m * 60.0
			var u := user_at(day, m)
			var idle_s: float
			if u["present"]:
				idle_s = float(u["idle_s"])
				idle_since = now - idle_s
			else:
				idle_s = now - idle_since
			var p := {"minute": m, "date": date, "idle_s": idle_s, "fullscreen": u["fullscreen"], "fg_class": u["fg"], "music": false}
			var events: Array = L.tick(now, p)
			# The user: talks sometimes, answers her sometimes.
			if u["present"] and not u["fullscreen"]:
				var talk_p := 0.004 if u["fg"] != "WORK" else 0.0008
				if pending_reply >= 0.0 and now >= pending_reply:
					pending_reply = -1.0
					events.append_array(L.on_user_message(now, "sure", date))
					L.on_she_replied(now + 5.0)
					stats["reply_to_her"] += 1
				elif rng.randf() < talk_p:
					events.append_array(L.on_user_message(now, "hey", date))
					L.on_she_replied(now + 5.0)
					stats["user_msgs"] += 1
					if rng.randf() < 0.25:
						var r: Array = REMARKS[rng.randi_range(0, REMARKS.size() - 1)]
						L.note_remark(r[0], r[1], r[2], int(now) + int(r[3]) * 86400 if int(r[3]) > 0 else 0)
				if rng.randf() < 0.002:
					events.append_array(L.on_touched(now, "pet", date))
			for e in events:
				match String(e["type"]):
					"initiate":
						stats["initiate"] += 1
						var k := String(e["topic"]["kind"])
						stats["topics"][k] = int(stats["topics"].get(k, 0)) + 1
						stats["init_by_phase"][L.phase] = int(stats["init_by_phase"].get(L.phase, 0)) + 1
						L.on_she_volunteered(now, e["topic"], e["reason"] != "volunteer")
						if u["present"] and rng.randf() < 0.55 and e["reason"] == "volunteer":
							pending_reply = now + rng.randf_range(30.0, 120.0)
						if day == log_day:
							timeline.append("%02d:%02d  speaks up (%s, %s)" % [m / 60, m % 60, e["reason"], k])
					"silence":
						var r2 := String(e["reason"])
						stats["silence"][r2] = int(stats["silence"].get(r2, 0)) + 1
					"activity":
						var a := String(e["id"])
						stats["acts"][a] = int(stats["acts"].get(a, 0)) + 1
						if day == log_day:
							timeline.append("%02d:%02d  activity %s (%.0f min)" % [m / 60, m % 60, a, float(e["minutes"])])
					"phase", "ritual":
						if day == log_day:
							timeline.append("%02d:%02d  %s %s" % [m / 60, m % 60, e["type"], e.get("phase", e.get("id", ""))])
					"tier":
						tier_day[int(e["tier"])] = day + 1
			if u["present"]:
				stats["present_min"] += 1
				stats["present_by_phase"][L.phase] = int(stats["present_by_phase"].get(L.phase, 0)) + 1
				if not LifeClock.is_sleeping(L.phase):
					stats["present_awake_min"] += 1
			if m % 30 == 0:
				max_ctx = maxi(max_ctx, L.remarks.estimate_tokens(L.brain_context("hey what are you doing")))
	print("\n===== profile: %s, %d days (synthetic user, assumption) =====" % [profile, days])
	print("user desk time with her awake: %.0f %% (%d of %d min)" % [100.0 * stats["present_awake_min"] / maxf(1, stats["present_min"]), stats["present_awake_min"], stats["present_min"]])
	print("her phase while the user is at the desk: ", _pct(stats["present_by_phase"]))
	print("she spoke up %d times (%.1f per day); user started %d, answered her %d" % [stats["initiate"], float(stats["initiate"]) / days, stats["user_msgs"], stats["reply_to_her"]])
	print("topics: ", stats["topics"])
	print("spoke up by phase: ", stats["init_by_phase"])
	print("silence reasons (changes): ", stats["silence"])
	print("activities: ", stats["acts"])
	print("trust: %.0f points, tier %d (%s); tiers reached on day: %s" % [L.trust.points, L.trust.tier(), L.trust.tier_name(), tier_day])
	print("remarks stored: %d; largest brain context: ~%d tokens" % [L.remarks.items.size(), max_ctx])
	if verbose:
		print("\n--- day %d (a %s) ---" % [log_day + 1, "weekend day" if (log_day % 7) >= 5 else "weekday"])
		print("\n".join(timeline))
	if max_ctx > 400:
		print("FAIL: brain context grew past 400 tokens")
		fails += 1
	if float(stats["initiate"]) / days > 40.0:
		print("FAIL: she talks too much")
		fails += 1
	return fails


func _pct(d: Dictionary) -> String:
	var tot := 0
	for k in d:
		tot += int(d[k])
	var parts := PackedStringArray()
	for k in d:
		parts.append("%s %.0f%%" % [k, 100.0 * int(d[k]) / maxf(1, tot)])
	return ", ".join(parts)
