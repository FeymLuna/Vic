extends RefCounted
## Temper: Vic's moods. Four slow axes with inertia, eased toward targets that come from HER state
## (phase, activity, what is going on around her), plus inner noise. Events nudge the axes; nothing
## sets a mood directly. The discrete mood is derived from the axes with a dwell time, so it never
## flickers. Pure logic: headless-testable with a seeded RNG.
##
## Lesson from Fey (D-046): a companion whose mood only reacts to the user is a mirror. Vic's axes
## are driven first by her own clock and occupation; the user is one input among several.
##
## Axes, all 0..1:
##   energy    awake and quick vs. drowsy (follows her phase)
##   valence   pleased vs. put out
##   pique     offended. Rises on ignored overtures, rude handling, being woken. Decays on its own.
##   interest  engaged vs. bored. Rises with novelty and attention, falls in long stillness.

const DWELL_S := 90.0          # a discrete mood holds at least this long
const TAU_ENERGY_S := 600.0    # how fast energy follows its target (time constant)
const TAU_VALENCE_S := 900.0
const TAU_INTEREST_S := 420.0
const PIQUE_HALF_LIFE_S := 1200.0  # she stays offended about 20 minutes, then lets it go
const NOISE := 0.035           # inner weather, per minute

## Mood names (go into the brain prompt and to the expression/body layer unchanged).
const MOODS := ["sleepy", "grumpy", "sulking", "bored", "aloof", "curious", "playful", "pleased", "pensive"]

var energy := 0.5
var valence := 0.55
var pique := 0.0
var interest := 0.5
var mood := "aloof"

var _since_change := 0.0
var _rng := RandomNumberGenerator.new()


func seed_rng(s: int) -> void:
	_rng.seed = s


## Advance `dt` seconds. `energy_target` comes from the clock; `ctx` carries what moves her:
##   stimulation 0..1 (music, something new, attention), stillness_s (seconds nothing happened),
##   activity_valence -0.2..0.2 (how much she enjoys what she is doing), night_quiet (bool, small hours).
func step(dt: float, energy_target: float, ctx: Dictionary) -> bool:
	var stim := float(ctx.get("stimulation", 0.0))
	var still := float(ctx.get("stillness_s", 0.0))
	energy = _ease(energy, clampf(energy_target + 0.15 * stim, 0.0, 1.0), dt, TAU_ENERGY_S)
	var v_target := 0.55 + float(ctx.get("activity_valence", 0.0)) - 0.35 * pique + 0.1 * stim
	valence = _ease(valence, clampf(v_target, 0.0, 1.0), dt, TAU_VALENCE_S)
	var i_target := clampf(0.45 + 0.5 * stim - minf(still / 3600.0, 0.4), 0.0, 1.0)
	interest = _ease(interest, i_target, dt, TAU_INTEREST_S)
	pique *= pow(0.5, dt / PIQUE_HALF_LIFE_S)
	# Inner weather: a small random walk, scaled to the step so it is frame-rate independent.
	var n := NOISE * sqrt(dt / 60.0)
	valence = clampf(valence + _rng.randfn(0.0, n), 0.0, 1.0)
	interest = clampf(interest + _rng.randfn(0.0, n), 0.0, 1.0)
	_since_change += dt
	var want := classify(bool(ctx.get("night_quiet", false)))
	if want != mood and _since_change >= DWELL_S:
		mood = want
		_since_change = 0.0
		return true
	return false


## Events push the axes. Amounts are deltas; the axes stay clamped.
func nudge(energy_d: float = 0.0, valence_d: float = 0.0, pique_d: float = 0.0, interest_d: float = 0.0) -> void:
	energy = clampf(energy + energy_d, 0.0, 1.0)
	valence = clampf(valence + valence_d, 0.0, 1.0)
	pique = clampf(pique + pique_d, 0.0, 1.0)
	interest = clampf(interest + interest_d, 0.0, 1.0)


## The discrete mood the axes describe right now (ignores dwell).
func classify(night_quiet: bool = false) -> String:
	if energy < 0.2:
		return "sleepy"
	if pique > 0.55:
		return "sulking"
	if energy < 0.45 and valence < 0.5:
		return "grumpy"
	# The rare quiet one: small hours, nothing happening, spirits middling. She does not stay there long
	# (the stillness that brings it on also lowers interest, which flips her to bored soon after).
	if night_quiet and interest < 0.35 and valence < 0.55 and valence > 0.3:
		return "pensive"
	if interest < 0.25:
		return "bored"
	if energy > 0.62 and valence > 0.6 and interest > 0.55:
		return "playful"
	if valence > 0.74:
		return "pleased"
	if interest > 0.68:
		return "curious"
	return "aloof"


## Force the dwell timer (tests, or a big event like being woken).
func allow_change_now() -> void:
	_since_change = DWELL_S


func save_to(d: Dictionary) -> void:
	d["temper"] = {"energy": energy, "valence": valence, "pique": pique, "interest": interest, "mood": mood}


func load_from(d: Dictionary) -> void:
	var t: Dictionary = d.get("temper", {})
	# Only pique survives a restart in full: a grudge is hers. The rest re-derives from the clock.
	pique = float(t.get("pique", 0.0))
	valence = float(t.get("valence", valence))


static func _ease(cur: float, target: float, dt: float, tau: float) -> float:
	return target + (cur - target) * exp(-dt / tau)
