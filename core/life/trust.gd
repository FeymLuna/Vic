extends RefCounted
## Trust: how close Vic has let you get. A slow, monotonic value with six visible tiers.
##
## The core rule of the character: she wants to feel that you spend time with her VOLUNTARILY. So
## only voluntary attention counts: you start a conversation, you answer her, you come back on a new
## day, you spend minutes actually engaged with her. Running the PC next to her does not count, and
## neither does grinding clicks (daily caps, diminishing returns past a daily soft cap).
##
## It never goes down. Being away is not punished (she remarks on it, she does not hold it against the
## bond: "loyalty hard to win, but lasting"). Short-term annoyance lives in Temper.pique instead.
##
## Lesson from Fey (familiarity.gd): Fey's XP came from app start + clicks. That measured presence,
## not choice, and capped out in about 25 days. Vic's arc is longer and earned differently.

## Cumulative points for tiers 0..5. With an engaged user (~30 points a day in the simulation): T1 on day 2,
## T2 after about a week, T3 after three to four weeks, T4 after about two months, T5 after four to five
## months (tests/life_sim.gd). A less engaged user takes proportionally longer; that is intended.
const TIER_POINTS := [0, 40, 250, 800, 2000, 4400]
const TIER_NAMES := ["stranger", "tolerated", "regular", "favourite", "confidant", "darling"]

## Sources: [points, daily cap in points]
const SRC := {
	"user_message":    [3.0, 24.0],  # you started talking to her (or kept a conversation going)
	"answered_her":    [4.0, 16.0],  # you replied to something she volunteered: the strongest signal
	"new_day_return":  [6.0, 6.0],   # you came back on a new day
	"engaged_minute":  [0.5, 15.0],  # a minute in which you were actually engaged with her
	"touch":           [1.0, 4.0],   # petting, a careful pick-up: capped hard, it is cheap
	"remembered":      [3.0, 6.0],   # you referred back to something she said earlier (brain decides)
}
const DAILY_SOFT_CAP := 40.0   # past this, everything counts a quarter
const PAST_CAP_FACTOR := 0.25

var points := 0.0
var _day := ""
var _today_total := 0.0
var _today_by_src := {}

signal tier_changed(tier: int)


func tier() -> int:
	var t := 0
	for i in TIER_POINTS.size():
		if points >= float(TIER_POINTS[i]):
			t = i
	return t


func tier_name() -> String:
	return TIER_NAMES[tier()]


## Progress inside the current tier, 0..1 (dev panel).
func tier_progress() -> float:
	var t := tier()
	if t >= TIER_POINTS.size() - 1:
		return 1.0
	var lo := float(TIER_POINTS[t])
	return (points - lo) / (float(TIER_POINTS[t + 1]) - lo)


## Grant points from a source. `today` = "YYYY-MM-DD". Returns the points actually granted.
func grant(source: String, today: String) -> float:
	if not SRC.has(source):
		push_warning("[Trust] unknown source " + source)
		return 0.0
	if today != _day:
		_day = today
		_today_total = 0.0
		_today_by_src = {}
	var spec: Array = SRC[source]
	var used := float(_today_by_src.get(source, 0.0))
	var amount := minf(float(spec[0]), float(spec[1]) - used)
	if amount <= 0.0:
		return 0.0
	_today_by_src[source] = used + amount
	if _today_total >= DAILY_SOFT_CAP:
		amount *= PAST_CAP_FACTOR
	_today_total += amount
	var before := tier()
	points += amount
	if tier() != before:
		tier_changed.emit(tier())
	return amount


## What each tier lets her show. Consumers read these flags; nothing else knows the tier numbers.
##   address        how she addresses you by default (the brain may vary it with mood)
##   distance       0 = far corner, 1 = right beside your work. Where she prefers to hover.
##   callbacks      she may bring up something you mentioned in passing (with deniability)
##   follow_ups     she asks how a thing you mentioned went (the dentist, the deadline)
##   company        the keep_company activity is unlocked (she settles near you "by accident")
##   gifts          castle errands: she brings you a small thing from home
##   stay_up_min    minutes she stays awake past dawn while you are still at the desk
##   day_wakefulness  protest profile: how willing she is to stay up in daylight for you (0..1)
##   honesty        chance (per pensive moment) that she lets one unguarded line slip before "...whatever"
##   waiting        on your return after a long absence she is already watching for you ("You're late.")
##   speak_rate     her base budget of volunteered lines per hour
func traits() -> Dictionary:
	return trait_table(tier())


static func trait_table(t: int) -> Dictionary:
	const T := [
		{"address": "peasant", "distance": 0.1, "callbacks": false, "follow_ups": false, "company": false, "gifts": false,
			"stay_up_min": 0, "day_wakefulness": 0.35, "honesty": 0.0, "waiting": false, "speak_rate": 0.8},
		{"address": "peasant", "distance": 0.25, "callbacks": false, "follow_ups": false, "company": false, "gifts": false,
			"stay_up_min": 0, "day_wakefulness": 0.5, "honesty": 0.0, "waiting": false, "speak_rate": 1.2},
		{"address": "sweetheart", "distance": 0.4, "callbacks": true, "follow_ups": false, "company": false, "gifts": false,
			"stay_up_min": 0, "day_wakefulness": 0.6, "honesty": 0.05, "waiting": false, "speak_rate": 1.6},
		{"address": "sweetheart", "distance": 0.6, "callbacks": true, "follow_ups": true, "company": true, "gifts": false,
			"stay_up_min": 45, "day_wakefulness": 0.75, "honesty": 0.15, "waiting": false, "speak_rate": 2.0},
		{"address": "darling", "distance": 0.75, "callbacks": true, "follow_ups": true, "company": true, "gifts": true,
			"stay_up_min": 120, "day_wakefulness": 0.85, "honesty": 0.3, "waiting": true, "speak_rate": 2.4},
		{"address": "darling", "distance": 0.85, "callbacks": true, "follow_ups": true, "company": true, "gifts": true,
			"stay_up_min": 180, "day_wakefulness": 0.95, "honesty": 0.45, "waiting": true, "speak_rate": 2.8},
	]
	return T[clampi(t, 0, T.size() - 1)]


func save_to(d: Dictionary) -> void:
	d["trust"] = {"points": points, "day": _day, "today_total": _today_total, "today_by_src": _today_by_src}


func load_from(d: Dictionary) -> void:
	var t: Dictionary = d.get("trust", {})
	points = float(t.get("points", 0.0))
	_day = String(t.get("day", ""))
	_today_total = float(t.get("today_total", 0.0))
	_today_by_src = (t.get("today_by_src", {}) as Dictionary).duplicate()
