extends RefCounted
## Activities: what Vic is busy with when nobody needs her. Her own occupations, from the character
## bible (astronomy, diary, nails, plush bats, rearranging furniture, dancing, breakfast, people
## watching), as DATA. The picker weighs phase, mood, trust and novelty, then rolls: she is not a
## state machine you can predict to the minute.
##
## Each entry:
##   phases   phases it can start in
##   moods    mood -> weight multiplier (missing mood = 1.0, 0 = never in that mood)
##   dur      [min, max] minutes
##   busy     0..1, how absorbed she is: she minds interruptions and does not start conversations
##   talk     multiplier on her urge to speak while doing it
##   place    where she wants to be: "any", "high" (top of the screen), "edge", "near_user", "own_spot"
##   body     a tag for the body/expression layer (it owns how this looks; this only names it)
##   trust    minimum trust tier
##   needs    optional condition: "music", "user_present", "user_absent"
##   val      how much she enjoys it (feeds Temper valence, -0.2..0.2)

const TABLE := {
	"hover_idle":   {"phases": ["groggy", "awake", "prime", "winding"], "moods": {}, "dur": [2, 6],
		"busy": 0.0, "talk": 1.0, "place": "any", "body": "idle", "trust": 0, "val": 0.0, "base": 0.6},
	"nail_inspect": {"phases": ["groggy", "awake", "prime"], "moods": {"bored": 2.0, "aloof": 1.6, "sulking": 1.8, "playful": 0.3},
		"dur": [3, 7], "busy": 0.2, "talk": 0.7, "place": "any", "body": "inspect_nails", "trust": 0, "val": 0.05, "base": 0.7},
	"vanity":       {"phases": ["groggy", "awake", "prime"], "moods": {"pleased": 1.8, "aloof": 1.3, "sleepy": 0.2},
		"dur": [3, 8], "busy": 0.4, "talk": 0.6, "place": "any", "body": "fix_buns", "trust": 0, "val": 0.1, "base": 0.7},
	"stargazing":   {"phases": ["awake", "prime", "winding"], "moods": {"curious": 2.2, "pensive": 2.5, "playful": 0.6},
		"dur": [10, 30], "busy": 0.6, "talk": 0.8, "place": "high", "body": "look_up", "trust": 0, "val": 0.15, "base": 1.0,
		"night_only": true},
	"almanac":      {"phases": ["awake", "prime"], "moods": {"curious": 2.5, "bored": 0.5},
		"dur": [8, 20], "busy": 0.7, "talk": 0.5, "place": "own_spot", "body": "read_book", "trust": 0, "val": 0.1, "base": 0.6},
	"diary":        {"phases": ["awake", "prime", "winding"], "moods": {"pensive": 3.0, "sulking": 2.0, "pleased": 1.4},
		"dur": [8, 18], "busy": 0.9, "talk": 0.0, "place": "edge", "body": "write_diary", "trust": 0, "val": 0.05, "base": 0.5},
	"rearranging":  {"phases": ["awake", "prime"], "moods": {"bored": 2.5, "playful": 1.8, "sleepy": 0.0},
		"dur": [4, 10], "busy": 0.5, "talk": 0.8, "place": "own_spot", "body": "rearrange", "trust": 0, "val": 0.05, "base": 0.5},
	"plush_cuddle": {"phases": ["groggy", "winding", "awake"], "moods": {"sleepy": 2.5, "pensive": 2.0, "sulking": 1.5, "playful": 0.3},
		"dur": [5, 15], "busy": 0.3, "talk": 0.5, "place": "own_spot", "body": "hug_plush", "trust": 0, "val": 0.1, "base": 0.6},
	"people_watch": {"phases": ["groggy", "awake", "prime"], "moods": {"curious": 2.5, "bored": 1.5, "aloof": 1.3},
		"dur": [3, 10], "busy": 0.1, "talk": 1.6, "place": "edge", "body": "watch_user", "trust": 0, "val": 0.05, "base": 0.8,
		"needs": "user_present"},
	"dancing":      {"phases": ["awake", "prime"], "moods": {"playful": 3.0, "pleased": 2.0, "sulking": 0.2, "grumpy": 0.3},
		"dur": [2, 6], "busy": 0.3, "talk": 0.6, "place": "any", "body": "dance", "trust": 0, "val": 0.2, "base": 0.4,
		"needs": "music"},
	"breakfast":    {"phases": ["groggy"], "moods": {}, "dur": [15, 25], "busy": 0.5, "talk": 0.8, "place": "own_spot",
		"body": "teacup", "trust": 0, "val": 0.15, "base": 0.0},  # only via the alarm ritual
	"hide_and_seek": {"phases": ["awake", "prime"], "moods": {"playful": 3.0, "bored": 1.2, "sleepy": 0.0, "grumpy": 0.0},
		"dur": [2, 5], "busy": 0.2, "talk": 1.3, "place": "edge", "body": "peek_fingers", "trust": 2, "val": 0.2, "base": 0.4,
		"needs": "user_present"},
	"keep_company": {"phases": ["groggy", "awake", "prime", "winding"], "moods": {"aloof": 1.4, "pleased": 2.0, "pensive": 1.6, "sulking": 0.0},
		"dur": [15, 45], "busy": 0.2, "talk": 0.5, "place": "near_user", "body": "settle_near", "trust": 3, "val": 0.15, "base": 0.9,
		"needs": "user_present"},
	"castle_errand": {"phases": ["awake", "prime"], "moods": {"pleased": 1.8, "curious": 1.3, "sulking": 0.0},
		"dur": [3, 6], "busy": 0.6, "talk": 0.0, "place": "edge", "body": "portal_out", "trust": 4, "val": 0.1, "base": 0.25,
		"needs": "user_present"},  # she pops home and comes back with a small thing (a gift moment)
	"nap":          {"phases": ["dozing", "asleep", "snooze"], "moods": {}, "dur": [20, 60], "busy": 1.0, "talk": 0.0,
		"place": "own_spot", "body": "sleep_mask", "trust": 0, "val": 0.0, "base": 1.0},
}

const NOVELTY_MEMORY := 5  # the last N activities get a repeat penalty

var _recent: Array = []
var _rng := RandomNumberGenerator.new()


func seed_rng(s: int) -> void:
	_rng.seed = s


static func get_def(id: String) -> Dictionary:
	return TABLE.get(id, TABLE["hover_idle"])


## Weighted pick. `ctx`: phase, mood, tier, music (bool), user_present (bool), night (bool).
## Returns {id, minutes}.
func pick(ctx: Dictionary) -> Dictionary:
	var phase := String(ctx.get("phase", "awake"))
	if phase == "dozing" or phase == "asleep" or phase == "snooze":
		return _commit("nap")
	var weights := {}
	var total := 0.0
	for id in TABLE:
		var w := weight(id, ctx)
		if w > 0.0:
			weights[id] = w
			total += w
	if total <= 0.0:
		return _commit("hover_idle")
	var r := _rng.randf() * total
	for id in weights:
		r -= float(weights[id])
		if r <= 0.0:
			return _commit(id)
	return _commit("hover_idle")


## The weight of one activity in this context (0 = not possible). Public for tests and the dev panel.
func weight(id: String, ctx: Dictionary) -> float:
	var d: Dictionary = TABLE[id]
	if not (d["phases"] as Array).has(String(ctx.get("phase", "awake"))):
		return 0.0
	if int(ctx.get("tier", 0)) < int(d["trust"]):
		return 0.0
	if d.get("night_only", false) and not bool(ctx.get("night", false)):
		return 0.0
	match String(d.get("needs", "")):
		"music":
			if not bool(ctx.get("music", false)):
				return 0.0
		"user_present":
			if not bool(ctx.get("user_present", false)):
				return 0.0
		"user_absent":
			if bool(ctx.get("user_present", false)):
				return 0.0
	var w := float(d["base"]) * float((d["moods"] as Dictionary).get(String(ctx.get("mood", "aloof")), 1.0))
	var idx := _recent.rfind(id)
	if idx >= 0:
		w *= 0.25 + 0.15 * float(_recent.size() - 1 - idx)  # the more recent, the stronger the penalty
	return w


## Start a specific activity (rituals, scripted moments). Returns {id, minutes}.
func force(id: String) -> Dictionary:
	return _commit(id)


func _commit(id: String) -> Dictionary:
	var d: Dictionary = TABLE[id]
	_recent.append(id)
	while _recent.size() > NOVELTY_MEMORY:
		_recent.pop_front()
	var dur: Array = d["dur"]
	return {"id": id, "minutes": _rng.randf_range(float(dur[0]), float(dur[1]))}
