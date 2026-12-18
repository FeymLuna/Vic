extends RefCounted
## LifeClock: Vic's own day. Maps wall-clock time (plus whether the user is around) to her phase.
##
## She is nocturnal by canon: the alarm rings at 20:45, she gets up five minutes later. How that
## coexists with a user who is at the desk by day is a design choice (docs/eigenleben.md, "Wecker"),
## so the rhythm is data: three PROFILES, one active. Pure logic, no nodes, no OS: headless-testable.
##
## Phases (strings on purpose: they go into the brain prompt and the dev log unchanged):
##   asleep    deep sleep, mask down. Not wakeable by ambient things, only by direct touch/address.
##   dozing    light sleep, mask down, present on the desktop. Wakes groggy when addressed.
##   snooze    20:45 to 20:50: the alarm rang, she refuses to acknowledge it.
##   groggy    awake against her nature (daylight, just woken). Low energy, short temper, dry.
##   awake     ordinary awake time.
##   prime     her best hours: sharp, playful, curious.
##   winding   dawn is coming; she gets slow and soft.

const PROFILE_PROTEST := "protest"    # recommended: nocturnal, but awake by day under protest while you are here
const PROFILE_LITERAL := "literal"    # canon to the letter: she sleeps through the day
const PROFILE_ANCHORED := "anchored"  # her alarm moves to when the user usually shows up

const ALARM_MIN := 20 * 60 + 45  # canon: the alarm rings at 20:45
const SNOOZE_MIN := 5            # canon: she gets up five minutes later

## Her night, minute-of-day segments [start, phase, base energy]. Shared by every profile; the
## profiles differ in what happens in the "day" block (dawn to alarm) and where the alarm sits.
const NIGHT := [
	[0, "prime", 0.85],          # 00:00 her best hours run on past midnight
	[2 * 60, "awake", 0.7],      # 02:00 still up, quieter, stargazing hours
	[5 * 60, "winding", 0.4],    # 05:00 dawn is coming
	[7 * 60, "DAY", 0.15],       # 07:00 her "night": resolved per profile
	[ALARM_MIN, "snooze", 0.2],  # 20:45 the alarm
	[ALARM_MIN + SNOOZE_MIN, "groggy", 0.45],  # 20:50 up, not yet a person
	[21 * 60 + 20, "prime", 0.8],  # 21:20 after breakfast she is fully herself
]

## Protest profile: inside the DAY block she naps after lunch no matter what (she has limits).
const PROTEST_NAP := [14 * 60, 15 * 60 + 30]
## How long the user must be gone before she gives up and goes back to sleep (day block only).
const PROTEST_GIVE_UP_IDLE_S := 20 * 60

var profile := PROFILE_PROTEST
## Anchored profile only: minutes the whole schedule is shifted (learned from the user's arrivals).
var anchor_shift_min := 0
## Trust-driven extension (from Trust.traits().stay_up_min): she stays awake past dawn while you are up.
var stay_up_min := 0


## Her phase at minute-of-day `m` (local time). `user_present` = the user is actively at the desk.
## `user_idle_s` = seconds since the user was last active (for the give-up rule in the day block).
func phase_at(m: int, user_present: bool, user_idle_s: float = 0.0) -> String:
	var mm := _wrap(m - _shift())
	var seg := _segment(mm)
	var ph: String = seg[1]
	if ph == "winding" and user_present and stay_up_min > 0:
		return "awake"  # trust: she does not go to bed while you are still here
	if ph != "DAY":
		return ph
	# The day block. Dawn plus her stay-up extension first.
	if stay_up_min > 0 and user_present and mm < 7 * 60 + stay_up_min:
		return "winding"
	match profile:
		PROFILE_LITERAL:
			# Deep sleep in the middle of her night, light sleep at its edges (where a poke can reach her).
			return "asleep" if mm >= 9 * 60 and mm < 16 * 60 else "dozing"
		PROFILE_ANCHORED:
			return "asleep"  # the shifted schedule puts her sleep where the user usually is not
		_:  # protest
			if mm >= PROTEST_NAP[0] and mm < PROTEST_NAP[1]:
				return "dozing"
			if user_present or user_idle_s < PROTEST_GIVE_UP_IDLE_S:
				return "groggy"
			return "dozing"


## Base energy for the phase at minute `m` (before mood, noise and events).
func base_energy(m: int, phase: String) -> float:
	match phase:
		"asleep": return 0.05
		"dozing": return 0.12
		"snooze": return 0.2
		"groggy": return 0.4
		"winding": return 0.38
	var seg := _segment(_wrap(m - _shift()))
	return float(seg[2])


## True for phases in which she is asleep and should not start anything on her own.
static func is_sleeping(phase: String) -> bool:
	return phase == "asleep" or phase == "dozing" or phase == "snooze"


## Minute-of-day of her alarm in local time (moves only in the anchored profile).
func alarm_minute() -> int:
	return _wrap(ALARM_MIN + _shift())


## Anchored profile: learn the shift from the user's recent arrival times (minute-of-day of the first
## activity after a long absence). Her alarm moves to 15 minutes before the median arrival, so she is
## just up and still grumpy when they come. Median, not mean: one odd night must not move her day.
func learn_anchor(arrivals: Array) -> void:
	if arrivals.size() < 3:
		return
	var s := arrivals.duplicate()
	s.sort()
	var med := int(s[s.size() / 2])
	anchor_shift_min = _wrap(med - 15 - ALARM_MIN)
	if anchor_shift_min > 720:
		anchor_shift_min -= 1440


func _shift() -> int:
	return anchor_shift_min if profile == PROFILE_ANCHORED else 0


func _segment(mm: int) -> Array:
	var cur: Array = NIGHT[0]
	for s in NIGHT:
		if mm >= int(s[0]):
			cur = s
	return cur


static func _wrap(m: int) -> int:
	return ((m % 1440) + 1440) % 1440
