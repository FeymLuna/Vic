extends RefCounted
## SpeechPolicy: when Vic starts talking on her own, and when she chooses not to.
##
## Silence is part of her repertoire ("pauses, sighs and demonstrative silence"), so this does not
## only answer yes/no: every "no" carries a REASON the body and the brain can show. Sleeping is
## different from sulking, which is different from not disturbing you while you focus.
##
## Rules, in order:
##   1. Replies are always allowed. If you talk to her, she answers (maybe groggy, maybe short).
##   2. Hard holds: asleep; you are in a fullscreen app or a game; you are away; she is absorbed.
##   3. Pride: two volunteered lines in a row went unanswered -> she will NOT start a third. She waits
##      until you talk to her first (she never begs). After a long while the lock fades on its own.
##   4. Sulking: pointed silence.
##   5. Focus: while you are heads-down (typing in a work app) she holds back unless she has been
##      quiet for a long time.
##   6. Budget: a token bucket. Her rate comes from trust and phase; one token per volunteered line.
##      Openers (your return after hours, the alarm ritual) do not spend from it.
##
## Lesson from Fey (D-083): a fixed silence timer nags. Fey fixed it with a growing threshold; Vic
## uses a budget, a pride lock and explicit silence reasons instead.

const BUCKET_MAX := 3.0
const MIN_GAP_S := 360.0          # never two volunteered lines closer than this
const ANSWER_WINDOW_S := 180.0    # you have this long to respond before it counts as unanswered
const PRIDE_LOCK_AFTER := 2       # unanswered volunteered lines before she stops initiating
const PRIDE_FADE_S := 3.0 * 3600.0  # the lock fades after this long anyway (she gets bored of sulking)
const FOCUS_IDLE_S := 20.0        # you typed in the last N seconds in a work app = heads-down
const FOCUS_OVERRIDE_S := 120.0 * 60.0  # ...unless she has been quiet this long
const AWAY_IDLE_S := 150.0        # nobody at the desk: talking to an empty room is not her style
const PHASE_RATE := {"groggy": 0.35, "awake": 1.0, "prime": 1.3, "winding": 0.7}

var bucket := 1.0
var unanswered := 0
var _last_spoke_s := -1e9
var _open_overture_s := -1.0
var _pride_since_s := -1.0


## Refill the bucket. `rate_per_h` = Trust speak_rate; `phase` scales it.
func step(now_s: float, dt: float, rate_per_h: float, phase: String) -> void:
	var r := rate_per_h * float(PHASE_RATE.get(phase, 0.0))
	bucket = minf(BUCKET_MAX, bucket + r * dt / 3600.0)
	# An overture nobody answered in time counts against her pride.
	if _open_overture_s >= 0.0 and now_s - _open_overture_s > ANSWER_WINDOW_S:
		_open_overture_s = -1.0
		unanswered += 1
		if unanswered >= PRIDE_LOCK_AFTER and _pride_since_s < 0.0:
			_pride_since_s = now_s
	if _pride_since_s >= 0.0 and now_s - _pride_since_s > PRIDE_FADE_S:
		_pride_since_s = -1.0
		unanswered = 0


## May she volunteer something right now? Returns {ok: bool, reason: String}.
## `s` (situation): phase, mood, busy (0..1), user_idle_s, fullscreen, fg_class, opener (bool).
func may_initiate(now_s: float, s: Dictionary) -> Dictionary:
	var phase := String(s.get("phase", "awake"))
	if phase == "asleep" or phase == "dozing" or phase == "snooze":
		return _no("asleep")
	if bool(s.get("fullscreen", false)) or String(s.get("fg_class", "")) == "GAME":
		return _no("you_are_immersed")
	if float(s.get("user_idle_s", 0.0)) > AWAY_IDLE_S:
		return _no("nobody_here")
	var opener := bool(s.get("opener", false))
	if opener:
		return {"ok": true, "reason": "opener"}
	if _pride_since_s >= 0.0:
		return _no("pride")
	if String(s.get("mood", "")) == "sulking":
		return _no("pointed_silence")
	if float(s.get("busy", 0.0)) >= 0.8:
		return _no("absorbed")
	var quiet_for := now_s - _last_spoke_s
	if quiet_for < MIN_GAP_S:
		return _no("just_spoke")
	if String(s.get("fg_class", "")) == "WORK" and float(s.get("user_idle_s", 0.0)) < FOCUS_IDLE_S \
			and quiet_for < FOCUS_OVERRIDE_S:
		return _no("you_are_focused")
	if bucket < 1.0:
		return _no("nothing_worth_saying")
	return {"ok": true, "reason": "volunteer"}


## She said something on her own. `opener` lines (return greeting, alarm) do not spend budget and do
## not open an overture (they are not a bid for attention, they are manners).
func did_volunteer(now_s: float, opener: bool = false) -> void:
	_last_spoke_s = now_s
	if opener:
		return
	bucket = maxf(0.0, bucket - 1.0)
	_open_overture_s = now_s


## She answered you (a reply resets nothing about her pride; only YOU starting does).
func did_reply(now_s: float) -> void:
	_last_spoke_s = now_s


## You spoke to her. Returns true if this answered an open overture of hers.
func user_spoke(now_s: float) -> bool:
	var answered := _open_overture_s >= 0.0 and now_s - _open_overture_s <= ANSWER_WINDOW_S
	_open_overture_s = -1.0
	unanswered = 0
	_pride_since_s = -1.0
	return answered


func pride_locked() -> bool:
	return _pride_since_s >= 0.0


func _no(reason: String) -> Dictionary:
	return {"ok": false, "reason": reason}
