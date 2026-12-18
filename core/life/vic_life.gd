extends RefCounted
## VicLife: Vic's inner life in one place. Owns her clock, temper, occupations, trust, speech policy
## and her memory for remarks, and turns time + perception into EVENTS for the rest of the app.
##
## Split of responsibilities (the main design decision, docs/eigenleben.md):
##   VicLife decides WHAT she is doing, HOW she feels, WHETHER she speaks up and ABOUT WHAT.
##   The brain (Gemma) decides only the WORDS and the nuance, from the context block built here.
##   The body/expression layer decides HOW it looks, from the tags in the events.
## So her life stays coherent even when the LLM is slow, offline or repetitive, and a 12B model only
## has to do what it is good at.
##
## Pure logic, wall-clock driven: tick() takes the time and a perception dict. Headless-testable and
## fast-forwardable (tests/life_sim.gd lives through weeks in seconds).
##
## Events (Array of Dictionaries returned by tick() and the on_* handlers):
##   {type:"phase", phase, prev}
##   {type:"mood", mood, energy, valence, pique, interest}
##   {type:"activity", id, body, place, minutes, busy}
##   {type:"ritual", id}                          "alarm", "rise", "bedtime"
##   {type:"initiate", reason, topic:{kind, ...}} she wants to say something; the brain words it
##   {type:"silence", reason}                     why she is quiet now (changes only)
##   {type:"tier", tier, name}

const LifeClock := preload("res://core/life/life_clock.gd")
const Temper := preload("res://core/life/temper.gd")
const Activities := preload("res://core/life/activities.gd")
const Trust := preload("res://core/life/trust.gd")
const SpeechPolicy := preload("res://core/life/speech_policy.gd")
const RemarkMemory := preload("res://core/life/remark_memory.gd")

const RETURN_GAP_S := 2.0 * 3600.0   # away this long, then active again = a return (she notices)
const PRESENT_IDLE_S := 120.0        # idle below this = you are at the desk
const ENGAGED_WINDOW_S := 90.0       # an interaction with her keeps you "engaged" this long
const INITIATE_CHECK_S := 20.0       # how often she considers saying something
const INITIATE_CHANCE := 0.22        # base chance per check when everything allows it
const CALLBACK_CHANCE := 0.45        # when she speaks up and a callback fits, chance she uses it
const WOKEN_GROGGY_S := 12.0 * 60.0  # woken from sleep, she stays up (groggy) this long
const DAY_DOZE_SLOT_MIN := 30        # protest profile: every slot she may nod off for a while
const MAX_ARRIVALS := 14
const FIRST_ARRIVAL_GAP_S := 6.0 * 3600.0

var clock = LifeClock.new()
var temper = Temper.new()
var activities = Activities.new()
var trust = Trust.new()
var speech = SpeechPolicy.new()
var remarks = RemarkMemory.new()

var phase := ""
var activity := {}            # {id, minutes, until}
var silence_reason := ""
var user_name := ""           # learned via the brain; empty = she does not know it yet

var _rng := RandomNumberGenerator.new()
var _now := 0.0
var _last_user_active := 0.0  # unix of the last moment you were active at the desk
var _last_with_her := -1e9    # unix of your last interaction WITH HER (chat, touch)
var _last_engaged_min := -1
var _last_check := -1e9
var _woken_until := 0.0
var _day_doze_until := 0.0
var _day_slot := -1
var _last_active_day := ""
var _arrivals: Array = []     # minute-of-day of recent arrivals (anchored profile learns from them)
var _was_away := false
var _pending_return := 0.0
var _events: Array = []
var _last_tier := -1


func _init(seed_value: int = 0) -> void:
	if seed_value != 0:
		_rng.seed = seed_value
		temper.seed_rng(seed_value + 1)
		activities.seed_rng(seed_value + 2)
	# Tier changes are polled in _flush (a signal lambda here would make a RefCounted cycle and leak).


## Advance her life to `now` (unix seconds). Perception `p`:
##   minute     local minute-of-day (0..1439)
##   date       local "YYYY-MM-DD"
##   idle_s     seconds since the user's last input (GetLastInputInfo on Windows)
##   fullscreen bool, fg_class "WORK"/"GAME"/"MEDIA"/"BROWSER"/"", music bool
func tick(now: float, p: Dictionary) -> Array:
	var dt := clampf(now - _now, 0.0, 600.0) if _now > 0.0 else 1.0
	_now = now
	var minute := int(p.get("minute", 0))
	var idle := float(p.get("idle_s", 0.0))
	var present := idle < PRESENT_IDLE_S
	var traits: Dictionary = trust.traits()
	clock.stay_up_min = int(traits["stay_up_min"])

	_track_presence(now, idle, minute, String(p.get("date", "")))

	# Phase: the clock, then her own overrides (woken, nodding off by day).
	var ph: String = clock.phase_at(minute, present, idle)
	ph = _day_wakefulness(ph, minute, present, traits)
	if now < _woken_until and LifeClock.is_sleeping(ph):
		ph = "groggy"
	if ph != phase:
		_on_phase(ph, phase)
	if _pending_return > 0.0:
		_on_return(now, _pending_return, minute)
		_pending_return = 0.0

	# Temper follows her phase and what is happening around her.
	var stim := 0.0
	if bool(p.get("music", false)):
		stim += 0.5
	if now - _last_with_her < ENGAGED_WINDOW_S:
		stim += 0.6
	var still := now - maxf(_last_with_her, 0.0) if _last_with_her > 0.0 else 3600.0
	var act_def: Dictionary = Activities.get_def(String(activity.get("id", "hover_idle")))
	var night_quiet := minute >= 60 and minute < 270 and idle > 300.0
	if temper.step(dt, clock.base_energy(minute, phase), {"stimulation": clampf(stim, 0.0, 1.0),
			"stillness_s": still, "activity_valence": float(act_def["val"]), "night_quiet": night_quiet}):
		_emit_mood()

	# Activity: keep going until it runs out, then choose again.
	if activity.is_empty() or now >= float(activity["until"]):
		_choose_activity(minute, present, bool(p.get("music", false)))

	# Trust: a minute of real engagement with her.
	var m_abs := int(now / 60.0)
	if now - _last_with_her < ENGAGED_WINDOW_S and m_abs != _last_engaged_min:
		_last_engaged_min = m_abs
		trust.grant("engaged_minute", String(p.get("date", "")))

	# Speech: refill, then maybe speak up.
	speech.step(now, dt, float(traits["speak_rate"]), phase)
	if now - _last_check >= INITIATE_CHECK_S:
		_last_check = now
		_consider_speaking(now, p, traits)
	return _flush()


# ----------------------------------------------------------------------------- user events

## You said something to her (typed or push-to-talk). `text` feeds remark relevance only; the brain
## does the actual noting via note_remark(). Returns events (e.g. she was woken).
func on_user_message(now: float, text: String, date: String) -> Array:
	_now = maxf(_now, now)
	if LifeClock.is_sleeping(phase):
		_woken_until = now + WOKEN_GROGGY_S
		_day_doze_until = 0.0
		temper.nudge(0.25, -0.05, 0.12, 0.2)  # woken: up, a little put out, but awake
		temper.allow_change_now()
		_on_phase("groggy", phase)
		_emit_mood()
	var answered: bool = speech.user_spoke(now)
	trust.grant("answered_her" if answered else "user_message", date)
	if answered:
		temper.nudge(0.0, 0.08, -0.1, 0.1)  # she will never say it, but it pleases her
	else:
		temper.nudge(0.0, 0.03, -0.05, 0.12)
	_last_with_her = now
	return _flush()


## She answered you (the brain produced a reply). Keeps the speech clock honest.
func on_she_replied(now: float) -> void:
	speech.did_reply(now)


## A touch: "pet" (gentle stroke), "pickup" (careful drag), "toss" (rough/fast drag), "poke" (click).
func on_touched(now: float, kind: String, date: String) -> Array:
	_now = maxf(_now, now)
	_last_with_her = now
	match kind:
		"pet":
			trust.grant("touch", date)
			temper.nudge(0.0, 0.06 if temper.mood != "sulking" else -0.02, 0.0, 0.08)
		"pickup":
			temper.nudge(0.05, 0.0, 0.03 if temper.mood in ["grumpy", "sleepy"] else 0.0, 0.1)
		"toss":
			temper.nudge(0.1, -0.08, 0.2, 0.1)  # undignified. She will remember this for twenty minutes.
		_:
			temper.nudge(0.0, 0.0, 0.0, 0.06)
	if LifeClock.is_sleeping(phase) and kind != "pet":
		_woken_until = now + WOKEN_GROGGY_S * 0.5
		temper.nudge(0.2, -0.05, 0.1, 0.0)
		_on_phase("groggy", phase)
	return _flush()


## The brain says you referred back to something she said earlier (a strong "you listened" signal).
func on_user_remembered(date: String) -> void:
	trust.grant("remembered", date)


## The brain noted a remark of yours. See RemarkMemory.note().
func note_remark(text: String, kind: String, salience: float, due: int = 0) -> int:
	return remarks.note(text, kind, salience, int(_now), due)


## She actually said the line an "initiate" event asked for (call after the voice played).
func on_she_volunteered(now: float, topic: Dictionary, opener: bool) -> void:
	speech.did_volunteer(now, opener)
	if String(topic.get("kind", "")) in ["callback", "follow_up"]:
		remarks.mark_used(int(topic.get("remark_id", -1)), int(now))


# ----------------------------------------------------------------------------- the brain's view

## Her state as a compact prompt block. Everything the brain needs to word a line in character, and
## nothing it would copy verbatim (no example lines: Gemma copies examples, brain test 2026-12-18).
func brain_context(context_words: String = "", remark_budget_tokens: int = 160) -> String:
	var tr: Dictionary = trust.traits()
	var lines := PackedStringArray()
	var act_id := String(activity.get("id", "hover_idle"))
	lines.append("[You, right now] %s; mood: %s (%s); you are busy with: %s." % [
		_phase_words(phase), temper.mood, _axes_words(), Activities.get_def(act_id)["body"].replace("_", " ")])
	lines.append("[Them and you] closeness: %s (you call them \"%s\" by default)%s." % [
		trust.tier_name(), tr["address"], ("; you know their name: " + user_name) if not user_name.is_empty() else ""])
	if speech.pride_locked():
		lines.append("[Between you] Your last overtures went unanswered. You will not chase them; if they speak, you may let them feel it, once.")
	elif temper.pique > 0.4:
		lines.append("[Between you] You are still a little offended (%s)." % ("very" if temper.pique > 0.7 else "somewhat"))
	var rb: String = remarks.recall_block(int(_now), context_words, remark_budget_tokens)
	if not rb.is_empty():
		lines.append(rb)
	return "\n".join(lines)


# ----------------------------------------------------------------------------- internals

func _track_presence(now: float, idle: float, minute: int, date: String) -> void:
	var active_now := idle < PRESENT_IDLE_S
	if idle > RETURN_GAP_S:
		_was_away = true
	if active_now:
		if _was_away and _last_user_active > 0.0 and now - _last_user_active >= RETURN_GAP_S:
			_pending_return = now - _last_user_active  # handled after the phase update of this tick
			# Protest profile: she was half waiting for you. Your arrival wins over a daytime nod.
			_day_doze_until = 0.0
			_day_slot = int(minute / DAY_DOZE_SLOT_MIN)
		_was_away = false
		_last_user_active = now - idle
		if date != _last_active_day and not date.is_empty():
			_last_active_day = date
			trust.grant("new_day_return", date)


func _on_return(now: float, gap_s: float, minute: int) -> void:
	if gap_s >= FIRST_ARRIVAL_GAP_S:  # only the first arrival of a day anchors her alarm
		_arrivals.append(minute)
		while _arrivals.size() > MAX_ARRIVALS:
			_arrivals.pop_front()
		if clock.profile == LifeClock.PROFILE_ANCHORED:
			clock.learn_anchor(_arrivals)
	var tr: Dictionary = trust.traits()
	# Her return line is an opener: manners, not a bid for attention. Whether she says it at all is
	# the speech policy's call (asleep = no).
	var topic := {"kind": "return", "gap_h": snappedf(gap_s / 3600.0, 0.1), "waiting": bool(tr["waiting"])}
	var s := _situation()
	s["opener"] = true
	if speech.may_initiate(now, s)["ok"]:
		_emit({"type": "initiate", "reason": "return", "topic": topic})
		_last_check = now  # one line per moment: no volunteered line on top of the greeting


func _day_wakefulness(ph: String, minute: int, present: bool, tr: Dictionary) -> String:
	# Protest profile: by day she is "groggy" while you are here, but she nods off now and then.
	# The higher the trust, the more she fights it (day_wakefulness).
	if clock.profile != LifeClock.PROFILE_PROTEST or ph != "groggy":
		return ph
	if minute < 7 * 60 or minute >= LifeClock.ALARM_MIN:
		return ph  # the post-alarm groggy is real, not a daytime nod
	if _now < _day_doze_until:
		return "dozing"
	var slot := int(minute / DAY_DOZE_SLOT_MIN)
	if slot != _day_slot:
		_day_slot = slot
		if _rng.randf() > float(tr["day_wakefulness"]) and _now - _last_with_her > ENGAGED_WINDOW_S:
			_day_doze_until = _now + _rng.randf_range(8.0, 20.0) * 60.0
			return "dozing"
	return ph


func _on_phase(ph: String, prev: String) -> void:
	phase = ph
	_emit({"type": "phase", "phase": ph, "prev": prev})
	if ph == "snooze":
		_emit({"type": "ritual", "id": "alarm"})
	elif prev == "snooze" and ph == "groggy":
		_emit({"type": "ritual", "id": "rise"})
		_set_activity(activities.force("breakfast"))
		return
	elif ph == "winding" and prev in ["awake", "prime"]:
		_emit({"type": "ritual", "id": "bedtime"})
	# Falling asleep or waking interrupts whatever she was doing.
	if LifeClock.is_sleeping(ph) != LifeClock.is_sleeping(prev):
		activity = {}


func _choose_activity(minute: int, present: bool, music: bool) -> void:
	var night := minute >= 21 * 60 or minute < 6 * 60
	_set_activity(activities.pick({"phase": phase, "mood": temper.mood, "tier": trust.tier(),
		"music": music, "user_present": present, "night": night}))


func _set_activity(a: Dictionary) -> void:
	var d: Dictionary = Activities.get_def(String(a["id"]))
	activity = {"id": a["id"], "minutes": a["minutes"], "until": _now + float(a["minutes"]) * 60.0}
	var place := String(d["place"])
	_emit({"type": "activity", "id": a["id"], "body": d["body"], "place": place,
		"distance": float(trust.traits()["distance"]) if place == "near_user" else -1.0,
		"minutes": snappedf(float(a["minutes"]), 0.1), "busy": d["busy"]})


func _situation() -> Dictionary:
	var d: Dictionary = Activities.get_def(String(activity.get("id", "hover_idle")))
	return {"phase": phase, "mood": temper.mood, "busy": float(d["busy"]),
		"user_idle_s": _now - _last_user_active if _last_user_active > 0.0 else 1e9,
		"fullscreen": _fullscreen, "fg_class": _fg_class}


var _fullscreen := false
var _fg_class := ""


func _consider_speaking(now: float, p: Dictionary, tr: Dictionary) -> void:
	_fullscreen = bool(p.get("fullscreen", false))
	_fg_class = String(p.get("fg_class", ""))
	var s := _situation()
	s["user_idle_s"] = float(p.get("idle_s", 0.0))
	var verdict: Dictionary = speech.may_initiate(now, s)
	if not verdict["ok"]:
		if verdict["reason"] != silence_reason:
			silence_reason = verdict["reason"]
			_emit({"type": "silence", "reason": silence_reason})
		return
	# Allowed is not the same as wanting to. She speaks up by chance, more when engaged, less when
	# bored of you, more when the activity invites it.
	var d: Dictionary = Activities.get_def(String(activity.get("id", "hover_idle")))
	var urge: float = INITIATE_CHANCE * float(d["talk"]) * (0.6 + 0.8 * temper.interest)
	if _rng.randf() >= urge:
		if silence_reason != "own_business":
			silence_reason = "own_business"
			_emit({"type": "silence", "reason": silence_reason})
		return
	silence_reason = ""
	_emit({"type": "initiate", "reason": "volunteer", "topic": _pick_topic(now, tr)})


func _pick_topic(now: float, tr: Dictionary) -> Dictionary:
	var cb: Dictionary = remarks.pick_callback(int(now), tr)
	if not cb.is_empty():
		var follow := int(cb["due"]) > 0
		if follow or _rng.randf() < CALLBACK_CHANCE:
			return {"kind": "follow_up" if follow else "callback", "remark_id": cb["id"], "text": cb["text"]}
	if temper.mood == "pensive" and _rng.randf() < float(tr["honesty"]):
		return {"kind": "unguarded"}  # one honest line, then "...whatever"
	return {"kind": "activity", "activity": String(activity.get("id", "hover_idle"))}


func _emit_mood() -> void:
	_emit({"type": "mood", "mood": temper.mood, "energy": snappedf(temper.energy, 0.01),
		"valence": snappedf(temper.valence, 0.01), "pique": snappedf(temper.pique, 0.01),
		"interest": snappedf(temper.interest, 0.01)})


func _emit(e: Dictionary) -> void:
	_events.append(e)


func _flush() -> Array:
	var t: int = trust.tier()
	if _last_tier >= 0 and t != _last_tier:
		_events.append({"type": "tier", "tier": t, "name": trust.tier_name()})
	_last_tier = t
	var out := _events
	_events = []
	return out


static func _phase_words(ph: String) -> String:
	match ph:
		"asleep": return "fast asleep"
		"dozing": return "dozing, sleep mask down"
		"snooze": return "the alarm just rang and you are pretending it did not"
		"groggy": return "awake against your will, the day is too bright"
		"prime": return "your best hours, sharp and restless"
		"winding": return "dawn is near, you are going soft and slow"
	return "awake"


func _axes_words() -> String:
	var e := "drowsy" if temper.energy < 0.35 else ("alert" if temper.energy > 0.65 else "steady")
	var i := "bored" if temper.interest < 0.3 else ("intrigued" if temper.interest > 0.65 else "half interested")
	return "%s, %s" % [e, i]


func save_to(d: Dictionary) -> void:
	temper.save_to(d)
	trust.save_to(d)
	remarks.save_to(d)
	d["life"] = {"anchor_shift_min": clock.anchor_shift_min, "arrivals": _arrivals,
		"user_name": user_name, "last_user_active": _last_user_active, "last_active_day": _last_active_day}


func load_from(d: Dictionary) -> void:
	temper.load_from(d)
	trust.load_from(d)
	remarks.load_from(d)
	var l: Dictionary = d.get("life", {})
	# The rhythm profile is a design setting (LifeClock.profile default), not saved state.
	clock.anchor_shift_min = int(l.get("anchor_shift_min", 0))
	_arrivals = (l.get("arrivals", []) as Array).duplicate()
	user_name = String(l.get("user_name", ""))
	_last_user_active = float(l.get("last_user_active", 0.0))
	_last_active_day = String(l.get("last_active_day", ""))
	# After a restart, the time since she last saw you counts as being away (a return can follow).
	_was_away = _last_user_active > 0.0
