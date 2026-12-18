extends SceneTree
## Unit tests for Vic's inner life (core/life). OS-free, no scene, no model.
## Run: godot --headless --path . --script res://tests/life_test.gd   (exit 0 = pass)

const LifeClock := preload("res://core/life/life_clock.gd")
const Temper := preload("res://core/life/temper.gd")
const Activities := preload("res://core/life/activities.gd")
const Trust := preload("res://core/life/trust.gd")
const SpeechPolicy := preload("res://core/life/speech_policy.gd")
const RemarkMemory := preload("res://core/life/remark_memory.gd")
const VicLife := preload("res://core/life/vic_life.gd")

const DAY := 86400
var _fails := 0
var _passes := 0


func _init() -> void:
	_test_clock()
	_test_temper()
	_test_activities()
	_test_trust()
	_test_speech()
	_test_remarks()
	_test_life()
	print("--- life_test: %d passed, %d failed ---" % [_passes, _fails])
	quit(1 if _fails > 0 else 0)


func _check(ok: bool, what: String) -> void:
	if ok:
		_passes += 1
	else:
		_fails += 1
		print("FAIL: ", what)


static func hm(h: int, m: int = 0) -> int:
	return h * 60 + m


func _test_clock() -> void:
	var c = LifeClock.new()
	_check(c.phase_at(hm(20, 45), true) == "snooze", "alarm at 20:45 -> snooze")
	_check(c.phase_at(hm(20, 49), true) == "snooze", "still snoozing at 20:49")
	_check(c.phase_at(hm(20, 50), true) == "groggy", "up five minutes later, groggy")
	_check(c.phase_at(hm(22, 0), true) == "prime", "22:00 prime")
	_check(c.phase_at(hm(3, 0), true) == "awake", "03:00 awake")
	_check(c.phase_at(hm(6, 0), false) == "winding", "06:00 winding")
	_check(c.phase_at(hm(10, 0), true) == "groggy", "protest: 10:00 with user -> groggy")
	_check(c.phase_at(hm(10, 0), false, 3600.0) == "dozing", "protest: 10:00 user gone an hour -> dozing")
	_check(c.phase_at(hm(10, 0), false, 300.0) == "groggy", "protest: user away 5 min -> she waits, groggy")
	_check(c.phase_at(hm(14, 30), true) == "dozing", "protest: the afternoon nap holds even with user")
	c.stay_up_min = 120
	_check(c.phase_at(hm(6, 0), true) == "awake", "trust: stays awake at dawn while you are up")
	_check(c.phase_at(hm(7, 30), true) == "winding", "trust: past 07:00 she is still winding, not asleep")
	c.stay_up_min = 0
	c.profile = LifeClock.PROFILE_LITERAL
	_check(c.phase_at(hm(10, 0), true) == "asleep", "literal: 10:00 asleep even with user")
	_check(c.phase_at(hm(8, 0), true) == "dozing", "literal: 08:00 dozing")
	_check(c.phase_at(hm(23, 0), true) == "prime", "literal: night identical")
	c.profile = LifeClock.PROFILE_ANCHORED
	c.learn_anchor([hm(8, 0), hm(8, 10), hm(7, 50), hm(9, 30)])
	_check(c.alarm_minute() == hm(7, 55), "anchored: alarm 15 min before median arrival (got %d)" % c.alarm_minute())
	_check(c.phase_at(hm(8, 15), true) == "prime" or c.phase_at(hm(8, 15), true) == "groggy", "anchored: up in the morning")
	_check(c.phase_at(hm(23, 0), true) == "asleep", "anchored: asleep at night")


func _test_temper() -> void:
	var t = Temper.new()
	t.seed_rng(7)
	for i in 120:
		t.step(30.0, 0.05, {})
	_check(t.mood == "sleepy", "low energy target -> sleepy (got %s)" % t.mood)
	t = Temper.new()
	t.seed_rng(7)
	t.energy = 0.7
	t.nudge(0.0, 0.0, 0.8, 0.0)
	t.allow_change_now()
	t.step(1.0, 0.7, {})
	_check(t.mood == "sulking", "high pique -> sulking (got %s)" % t.mood)
	var p0: float = t.pique
	t.step(Temper.PIQUE_HALF_LIFE_S, 0.7, {})
	_check(absf(t.pique - p0 * 0.5) < 0.02, "pique halves in one half-life")
	t = Temper.new()
	t.seed_rng(3)
	t.energy = 0.8
	t.valence = 0.8
	t.interest = 0.8
	t.allow_change_now()
	t.step(1.0, 0.8, {"stimulation": 1.0})
	var first: String = t.mood
	t.nudge(0.0, -0.6, 0.0, -0.6)
	t.step(10.0, 0.8, {})
	_check(t.mood == first, "dwell: no flip within 90 s")


func _test_activities() -> void:
	var a = Activities.new()
	a.seed_rng(11)
	var base := {"phase": "prime", "mood": "playful", "tier": 0, "music": false, "user_present": true, "night": true}
	_check(a.weight("dancing", base) == 0.0, "no dancing without music")
	var with_music := base.duplicate()
	with_music["music"] = true
	_check(a.weight("dancing", with_music) > 0.0, "dancing with music")
	_check(a.weight("keep_company", base) == 0.0, "keep_company locked below tier 3")
	var t3 := base.duplicate()
	t3["tier"] = 3
	t3["mood"] = "aloof"
	_check(a.weight("keep_company", t3) > 0.0, "keep_company at tier 3")
	_check(a.pick({"phase": "dozing"})["id"] == "nap", "asleep -> nap")
	var day := base.duplicate()
	day["night"] = false
	_check(a.weight("stargazing", day) == 0.0, "no stargazing by day")
	var w0: float = a.weight("nail_inspect", {"phase": "awake", "mood": "bored"})
	a.force("nail_inspect")
	_check(a.weight("nail_inspect", {"phase": "awake", "mood": "bored"}) < w0 * 0.5, "novelty: repeat penalised")
	var counts := {}
	for i in 400:
		var id: String = a.pick({"phase": "prime", "mood": "bored", "tier": 0, "user_present": true, "night": true})["id"]
		counts[id] = int(counts.get(id, 0)) + 1
	_check(counts.size() >= 6, "variety: >= 6 different activities in 400 picks (got %d)" % counts.size())


func _test_trust() -> void:
	var t = Trust.new()
	_check(t.tier() == 0, "start at stranger")
	for i in 20:
		t.grant("touch", "2026-12-18")
	_check(t.points == 4.0, "touch capped at 4 per day (got %s)" % t.points)
	t = Trust.new()
	for src in ["user_message", "answered_her", "engaged_minute", "new_day_return", "touch", "remembered"]:
		for i in 60:
			t.grant(src, "2026-12-18")
	# Raw caps sum to 71; past the 40 soft cap everything counts a quarter -> 40 + 31 * 0.25 = 47.75
	_check(absf(t.points - 47.75) < 0.01, "daily soft cap (got %s)" % t.points)
	var before: float = t.points
	t.grant("touch", "2026-12-19")
	_check(t.points > before, "new day resets caps")
	t.points = 799.0
	var fired := [false]
	t.tier_changed.connect(func(_x): fired[0] = true)
	t.grant("answered_her", "2026-12-20")
	_check(t.tier() == 3 and fired[0], "tier 3 reached and signalled")
	_check(Trust.trait_table(3)["company"] and not Trust.trait_table(2)["company"], "company unlocks at tier 3")
	_check(Trust.trait_table(0)["address"] == "peasant" and Trust.trait_table(5)["address"] == "darling", "address terms")


func _test_speech() -> void:
	var s = SpeechPolicy.new()
	var awake := {"phase": "prime", "mood": "aloof", "busy": 0.0, "user_idle_s": 3.0, "fg_class": "BROWSER"}
	s.bucket = 3.0
	_check(s.may_initiate(1000.0, awake)["ok"], "may speak when awake, budget, user present")
	var asleep := awake.duplicate()
	asleep["phase"] = "dozing"
	_check(s.may_initiate(1000.0, asleep)["reason"] == "asleep", "asleep -> silent with reason")
	var gaming := awake.duplicate()
	gaming["fg_class"] = "GAME"
	_check(s.may_initiate(1000.0, gaming)["reason"] == "you_are_immersed", "game -> silent")
	var focused := awake.duplicate()
	focused["fg_class"] = "WORK"
	_check(s.may_initiate(1000.0, focused)["ok"], "heads-down, but quiet for ages -> she may")
	s.did_reply(600.0)
	_check(s.may_initiate(1000.0, focused)["reason"] == "you_are_focused", "heads-down work -> silent")
	# Two unanswered overtures -> pride lock.
	s.did_volunteer(1000.0)
	s.step(1000.0 + 200.0, 1.0, 1.0, "prime")
	_check(s.unanswered == 1, "first overture unanswered")
	s.did_volunteer(1500.0)
	s.step(1500.0 + 200.0, 1.0, 1.0, "prime")
	_check(s.pride_locked(), "two unanswered -> pride lock")
	s.bucket = 3.0
	_check(s.may_initiate(3000.0, awake)["reason"] == "pride", "pride: she will not start a third")
	var opener := awake.duplicate()
	opener["opener"] = true
	_check(s.may_initiate(3000.0, opener)["ok"], "openers still allowed under pride")
	_check(not s.user_spoke(3100.0), "late user line does not count as an answer")
	_check(not s.pride_locked(), "you speaking first lifts the lock")
	s.did_volunteer(4000.0)
	_check(s.user_spoke(4060.0), "a reply within the window answers her")
	var sulk := awake.duplicate()
	sulk["mood"] = "sulking"
	s.bucket = 3.0
	_check(s.may_initiate(9000.0, sulk)["reason"] == "pointed_silence", "sulking -> pointed silence")
	var b: float = s.bucket
	s.did_volunteer(9500.0, true)
	_check(s.bucket == b, "openers do not spend budget")


func _test_remarks() -> void:
	var r = RemarkMemory.new()
	var now := 1_800_000_000
	var a: int = r.note("has a dentist appointment on Friday", "plan", 0.8, now, now + 2 * DAY)
	var b: int = r.note("Has a dentist appointment on friday afternoon", "plan", 0.6, now + 60, now + 2 * DAY)
	_check(a == b and r.items.size() == 1, "near-duplicate merges")
	r.note("hates cilantro", "preference", 0.6, now)
	r.note("their sister Mia visits next month", "person", 0.7, now)
	r.note("loves the sound of rain on the window", "preference", 0.5, now)
	r.note("is learning Japanese", "fact", 0.6, now)
	r.note("felt tired after a long shift", "feeling", 0.4, now)
	var blk: String = r.recall_block(now, "", 160)
	_check(r.estimate_tokens(blk) <= 160, "recall fits the token budget (%d)" % r.estimate_tokens(blk))
	_check(blk.find("dentist") >= 0, "an upcoming plan is recalled")
	var rel: String = r.recall_block(now, "what should we cook, no cilantro please", 40)
	_check(rel.find("cilantro") >= 0, "relevance wins under a tight budget: " + rel)
	var t0 := Trust.trait_table(0)
	var t2 := Trust.trait_table(2)
	var t3 := Trust.trait_table(3)
	_check(r.pick_callback(now + 5 * DAY, t0).is_empty(), "stranger: no callbacks")
	var cb: Dictionary = r.pick_callback(now + 5 * DAY, t2)
	_check(not cb.is_empty() and int(cb["due"]) == 0, "tier 2: a plain callback")
	var fu: Dictionary = r.pick_callback(now + 2 * DAY + 3600, t3)
	_check(fu.get("text", "").find("dentist") >= 0, "tier 3: follow-up after the plan's day")
	r.mark_used(int(fu["id"]), now + 2 * DAY + 3600)
	var fu2: Dictionary = r.pick_callback(now + 2 * DAY + 7200, t3)
	_check(fu2.get("text", "").find("dentist") < 0, "a follow-up is asked once")
	_check(r.note("x", "fact", 0.5, now) == -1, "too short rejected")
	_check(r.note("a long day \u2014 really long", "feeling", 0.3, now) > 0 and r.items.back()["text"].find("\u2014") < 0, "no dashes stored")
	# Bounded: flood it, pinned survives.
	var r2 = RemarkMemory.new()
	r2.note("name is Sam", "person", 1.0, now, 0, true)
	for i in 400:
		r2.note("random thing number %d about topic%d word%d" % [i, i, i * 7], "event", 0.2, now - i * 3600)
	_check(r2.items.size() == RemarkMemory.MAX_ITEMS, "capped at %d" % RemarkMemory.MAX_ITEMS)
	_check(r2.items.any(func(e): return e["pinned"]), "pinned survives eviction")
	var full_blk: String = r2.recall_block(now, "", 160)
	_check(r2.estimate_tokens(full_blk) <= 160, "a full store still fits the budget")
	# JSON round trip (the save file path).
	var d := {}
	r.save_to(d)
	var back = RemarkMemory.new()
	back.load_from(JSON.parse_string(JSON.stringify(d)))
	_check(back.items.size() == r.items.size() and back.recall_block(now, "", 160) == r.recall_block(now, "", 160), "save/load round trip")


func _test_life() -> void:
	var L = VicLife.new(42)
	var t0 := 1_800_000_000.0  # any epoch; minute-of-day is passed explicitly
	var ev: Array = []
	for m in range(hm(20, 40), hm(21, 0)):
		ev.append_array(L.tick(t0 + (m - hm(20, 40)) * 60.0, {"minute": m, "date": "2027-01-04", "idle_s": 2.0}))
	var rituals := ev.filter(func(e): return e["type"] == "ritual").map(func(e): return e["id"])
	_check(rituals == ["alarm", "rise"], "alarm then rise (got %s)" % [rituals])
	_check(L.activity["id"] == "breakfast", "breakfast after rising")
	# Daytime with the user away for hours: she dozes; your message wakes her groggy.
	var L2 = VicLife.new(5)
	var t := t0
	for i in 90:
		L2.tick(t, {"minute": hm(11, 0) + i, "date": "2027-01-04", "idle_s": 4000.0 + i * 60})
		t += 60.0
	_check(LifeClock.is_sleeping(L2.phase), "day, user long gone -> she sleeps (got %s)" % L2.phase)
	var wake: Array = L2.on_user_message(t, "hey, you awake?", "2027-01-04")
	_check(L2.phase == "groggy" and wake.any(func(e): return e["type"] == "phase"), "your message wakes her, groggy")
	# Return after hours -> a return opener (when she is awake).
	var L3 = VicLife.new(9)
	t = t0
	L3.tick(t, {"minute": hm(22, 0), "date": "2027-01-04", "idle_s": 0.0})
	t += 3.0 * 3600.0
	L3.tick(t, {"minute": hm(1, 0), "date": "2027-01-05", "idle_s": 3.0 * 3600.0 - 10})
	var ret: Array = L3.tick(t + 15.0, {"minute": hm(1, 0), "date": "2027-01-05", "idle_s": 1.0})
	_check(ret.any(func(e): return e["type"] == "initiate" and e["reason"] == "return"), "return after 3 h -> opener")
	var ctx: String = L3.brain_context("")
	_check(ctx.find("[You, right now]") == 0 and ctx.length() < 1200, "brain context present and compact (%d chars)" % ctx.length())
	# Save/load round trip of the whole life.
	L3.note_remark("is training for a half marathon", "fact", 0.7)
	var d := {}
	L3.save_to(d)
	var L4 = VicLife.new(1)
	L4.load_from(JSON.parse_string(JSON.stringify(d)))
	_check(L4.remarks.items.size() == 1 and absf(L4.trust.points - L3.trust.points) < 0.001, "life save/load round trip")
