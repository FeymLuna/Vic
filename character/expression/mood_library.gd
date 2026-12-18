extends RefCounted
## MoodLibrary: Vic's expressive vocabulary as DATA. The character bible's "Verhalten und
## Körpersprache" section is the spec; every entry below names the line it implements.
##
## MOODS are sustained states (the base layer). Each has:
##   pose   channel -> value | [value, delay_s, rise_s]. Face channels are VRM expression names or raw
##          blend shape names (resolved by name; missing ones are skipped). Body channels are the
##          BodyRig channels (head_yaw, gaze_x, arms_cross, ...). delay/rise give the onset its
##          choreography: the one-sided grin comes first, the fang a beat later.
##   ears   what her ears do in this mood. Ears follow what she FEELS, not what she shows: when the
##          brain sets a mask (`felt`), the ears take the felt mood's entry and give her away.
##          ear_up / ear_back like BodyRig, `twitch` = how restless they are (0 calm .. 1 excited).
##   blink  blink-rate factor. `beats`: small acts she repeats while in the mood, so a mood is a way
##          of behaving, not a frozen face. `rise`: default onset time. `flags`: hints for other
##          systems (stay_near: does not drift off; seek_near: drifts closer, "by accident").
##
## Arm gestures (arms_cross, nails, hand_hip, akimbo, chin, steeple, clasp_front, clasp_back,
## clasp_chin) and posture (slouch, shoulders_up) are body channels too: at her real desktop size
## (~320 px) the face is ~40 px wide, so the silhouette has to carry the mood.
##
## REACTIONS are short keyframed overlays added on top: [time_s, pose] keys, eased, ending at zero.
##
## Signs: head_yaw/body_yaw/gaze_x + = viewer's right; head_pitch + = chin up; gaze_y + = up.
## "Away" in this file is the viewer's LEFT (negative): one consistent side reads as intent.

const DEFAULT_MOOD := "composed"

const MOODS := {
	# Her resting state: poised, faintly amused by the world, never fully switched off.
	"composed": {
		"rise": 0.9,
		"pose": {"relaxed": 0.15, "VicSmirkL": 0.1, "Fcl_EYE_Close": 0.06, "head_tilt": 0.04, "head_pitch": 0.02},
		"ears": {"ear_up": 0.1, "ear_back": 0.0, "twitch": 0.35},
		"blink": 1.0,
		"beats": [{"every": [5.0, 11.0], "react": "glance"}, {"every": [9.0, 20.0], "react": "ear_flick"}],
	},
	# "betrachtet demonstrativ ihre Fingernägel, wenn sie gelangweilt ist"
	"bored": {
		"rise": 1.4,
		"pose": {"slouch": 0.35, "Fcl_EYE_Close": 0.38, "Fcl_BRW_Sorrow": 0.15, "Fcl_MTH_Down": 0.18, "head_tilt": 0.12,
				"head_yaw": -0.1, "head_pitch": -0.03, "gaze_x": -0.3, "gaze_y": -0.2},
		"ears": {"ear_up": -0.45, "ear_back": 0.15, "twitch": 0.1},
		"blink": 0.6,
		"beats": [{"every": [4.0, 9.0], "react": "inspect_nails"}, {"every": [11.0, 22.0], "react": "sigh"},
				{"every": [25.0, 50.0], "react": "yawn"}, {"every": [18.0, 35.0], "react": "bored_shift"},
				{"every": [30.0, 60.0], "react": "neck_stretch"}],
	},
	# "hebt eine Augenbraue, wenn sie jemanden für besonders einfältig hält"
	"skeptical": {
		"rise": 0.5,
		# The brow hides under her bangs, so the head carries it: pulled back, tilted, turned a little
		# away while the eyes stay on you, one eye narrowed.
		"pose": {"chin": [1.0, 0.2, 0.7], "Fcl_EYE_Close": [0.12, 0.0, 0.25], "Fcl_EYE_Close_R": [0.5, 0.0, 0.3], "VicBrowUpL": [1.0, 0.25, 0.35],
				"Fcl_BRW_Angry": [0.25, 0.0, 0.3], "Fcl_MTH_Neutral": 0.4, "head_pitch": [0.08, 0.15, 0.6],
				"head_tilt": [-0.2, 0.15, 0.6], "head_yaw": [-0.16, 0.1, 0.6], "gaze_x": [0.6, 0.1, 0.4], "body_lean": [-0.07, 0.1, 0.8]},
		"ears": {"ear_up": 0.05, "ear_back": 0.2, "twitch": 0.2},
		"blink": 0.7,
		"beats": [{"every": [6.0, 12.0], "react": "brow_twitch"}, {"every": [14.0, 28.0], "react": "head_shake"},
				{"every": [18.0, 34.0], "react": "sarcastic_nod"}],
	},
	# "legt den Kopf leicht schief und richtet ihre Öhrchen auf"
	"curious": {
		"rise": 0.45,
		"pose": {"body_lean": 0.14, "clasp_back": [0.6, 0.1, 0.7], "head_tilt": [0.24, 0.1, 0.5], "VicBrowUpL": 0.45, "VicBrowUpR": 0.45, "Fcl_EYE_Spread": 0.35,
				"Fcl_MTH_Small": 0.25, "head_pitch": 0.02},
		"ears": {"ear_up": 1.0, "ear_back": -0.7, "twitch": 0.7},
		"blink": 0.8,
		"beats": [{"every": [3.0, 7.0], "react": "ear_flick"}, {"every": [5.0, 10.0], "react": "tilt_switch"}],
	},
	# "zuerst ein einseitiges Grinsen, kurz darauf ein kleiner Fangzahn"
	"scheming": {
		"rise": 0.5,
		# Leans in, chin down, looking up from under her bangs: conspiratorial, not superior.
		"pose": {"steeple": [1.0, 0.1, 0.6], "slouch": [0.25, 0.0, 0.8], "shoulders_up": [0.35, 0.0, 0.6], "VicSmirkL": [1.0, 0.0, 0.45], "VicFang": [1.0, 0.9, 0.22], "Fcl_EYE_Close": [0.34, 0.0, 0.4],
				"Fcl_BRW_Angry": [0.4, 0.3, 0.5], "head_pitch": [-0.17, 0.0, 0.6], "gaze_y": [0.65, 0.0, 0.4],
				"head_tilt": [-0.12, 0.2, 0.7], "head_yaw": [0.1, 0.2, 0.7], "body_lean": [0.1, 0.0, 0.8]},
		"ears": {"ear_up": 0.3, "ear_back": 0.6, "twitch": 0.8},
		"blink": 0.5,
		"beats": [{"every": [6.0, 12.0], "react": "fang_flash"}],
	},
	# "weicht dem Blick aus und überspielt die Situation"
	"embarrassed": {
		"rise": 0.35,
		"pose": {"clasp_front": [1.0, 0.1, 0.5], "shoulders_up": [0.6, 0.0, 0.35], "gaze_x": [-0.9, 0.0, 0.15], "gaze_y": [-0.45, 0.0, 0.2], "head_yaw": [-0.32, 0.05, 0.45],
				"head_pitch": [-0.08, 0.05, 0.45], "VicBlush": [0.85, 0.35, 1.6], "Fcl_BRW_Sorrow": 0.3,
				"Fcl_MTH_Small": 0.3, "Fcl_EYE_Close": 0.12},
		"ears": {"ear_up": -0.55, "ear_back": 0.55, "twitch": 0.6},
		"blink": 1.6,
		"beats": [{"every": [2.5, 5.0], "react": "peek_back"}, {"every": [12.0, 24.0], "react": "bashful"}],
	},
	# "verschränkt die Arme und dreht sich demonstrativ weg, bleibt aber in unmittelbarer Nähe"
	"offended": {
		"rise": 0.6,
		"pose": {"arms_cross": [1.0, 0.0, 0.55], "body_yaw": [-0.55, 0.15, 0.7], "head_yaw": [-0.35, 0.3, 0.5],
				"head_pitch": [0.14, 0.3, 0.5], "Fcl_EYE_Close": [0.42, 0.35, 0.3], "Fcl_BRW_Angry": 0.4,
				"Fcl_MTH_Angry": 0.3, "gaze_x": -0.4},
		# The honest part: the face says haughty, the drooping ears say hurt.
		"ears": {"ear_up": -0.75, "ear_back": 0.35, "twitch": 0.15},
		"blink": 0.6,
		"beats": [{"every": [4.0, 9.0], "react": "peek_back"}],
		"flags": ["stay_near"],
	},
	# "sucht unauffällig körperliche Nähe und tut so, als wäre das reiner Zufall"
	"fond": {
		"rise": 1.2,
		"pose": {"clasp_back": [1.0, 0.2, 1.0], "relaxed": 0.45, "happy": 0.12, "VicBlush": [0.3, 0.6, 2.0], "head_tilt": 0.14,
				"gaze_x": -0.35, "gaze_y": -0.1, "body_lean": 0.05, "Fcl_EYE_Close": 0.1},
		"ears": {"ear_up": 0.75, "ear_back": -0.3, "twitch": 0.45},
		"blink": 1.1,
		"beats": [{"every": [3.0, 7.0], "react": "glance_and_away"}, {"every": [6.0, 12.0], "react": "ear_wiggle"}],
		"flags": ["seek_near"],
	},
	# demonstrative superiority: "That's adorable. Wrong, obviously. But adorable."
	"smug": {
		"rise": 0.6,
		# Leans back, chin high, looks down her nose at you, three-quarter turn.
		"pose": {"hand_hip": [1.0, 0.0, 0.6], "slouch": -0.45, "VicSmirkL": 1.0, "VicSmirkR": 0.45, "relaxed": 0.3, "Fcl_EYE_Close": 0.38, "head_pitch": 0.26,
				"head_tilt": -0.15, "head_yaw": 0.1, "body_yaw": 0.14, "body_lean": -0.08, "gaze_y": -0.35},
		"ears": {"ear_up": 0.65, "ear_back": 0.0, "twitch": 0.4},
		"blink": 0.7,
		"beats": [{"every": [5.0, 10.0], "react": "fang_flash"}, {"every": [7.0, 14.0], "react": "glance"},
				{"every": [16.0, 32.0], "react": "cocky"}],
	},
	# rare, genuine: she forgets to perform
	"delighted": {
		"rise": 0.35,
		"pose": {"clasp_chin": [1.0, 0.0, 0.4], "shoulders_up": 0.4, "happy": [0.85, 0.0, 0.3], "VicFang": [0.35, 0.25, 0.3], "VicBlush": [0.2, 0.4, 1.0],
				"head_tilt": 0.16, "head_pitch": 0.05, "body_lean": 0.04},
		"ears": {"ear_up": 1.1, "ear_back": -0.4, "twitch": 0.9},
		"blink": 1.0,
		"beats": [{"every": [2.0, 4.0], "react": "ear_wiggle"}, {"every": [6.0, 14.0], "react": "laugh"}],
	},
	# the quiet castle moment; she never holds it long ("...whatever. I'm starving.")
	"wistful": {
		"rise": 2.2,
		"pose": {"slouch": 0.3, "sad": 0.25, "Fcl_EYE_Close": 0.3, "gaze_x": -0.5, "gaze_y": -0.55, "head_pitch": -0.1,
				"head_yaw": -0.12, "head_tilt": 0.06},
		"ears": {"ear_up": -1.0, "ear_back": 0.2, "twitch": 0.05},
		"blink": 0.5,
		"beats": [],
	},
	"annoyed": {
		"rise": 0.3,
		"pose": {"akimbo": [1.0, 0.0, 0.5], "slouch": -0.2, "angry": 0.3, "Fcl_BRW_Angry": 0.35, "Fcl_EYE_Close": 0.2, "Fcl_MTH_Angry": 0.3, "head_pitch": 0.05,
				"head_yaw": -0.08},
		"ears": {"ear_up": -0.2, "ear_back": 1.0, "twitch": 0.9},
		"blink": 1.2,
		"beats": [{"every": [3.0, 6.0], "react": "ear_flick"}, {"every": [14.0, 28.0], "react": "shrug"}],
	},
	"sleepy": {
		"rise": 2.0,
		"pose": {"slouch": 0.45, "relaxed": 0.3, "Fcl_EYE_Close": 0.62, "head_pitch": -0.12, "head_tilt": 0.18, "gaze_y": -0.3},
		"ears": {"ear_up": -0.85, "ear_back": 0.1, "twitch": 0.05},
		"blink": 0.4,
		"beats": [{"every": [6.0, 12.0], "react": "nod_off"}],
	},
}

## Keys: [time_s, pose]. Interpolated with smoothstep; the last key should be zero (back to the mood).
const REACTIONS := {
	"glance": [[0.0, {}], [0.18, {"gaze_x": 0.55, "gaze_y": 0.1}], [0.9, {"gaze_x": 0.5, "gaze_y": 0.1}], [1.15, {}]],
	"glance_and_away": [[0.0, {}], [0.2, {"gaze_x": 0.6, "head_yaw": 0.1}], [0.75, {"gaze_x": 0.6, "head_yaw": 0.1}],
			[0.9, {"gaze_x": -0.25, "head_yaw": -0.05, "ear_up": 0.15}], [1.6, {}]],
	"ear_flick": [[0.0, {}], [0.06, {"ear_l": 0.55, "ear_back": -0.1}], [0.16, {"ear_l": -0.05}], [0.3, {}]],
	"ear_flick_r": [[0.0, {}], [0.06, {"ear_r": 0.55, "ear_back": -0.1}], [0.16, {"ear_r": -0.05}], [0.3, {}]],
	"ear_wiggle": [[0.0, {}], [0.1, {"ear_l": 0.3}], [0.22, {"ear_r": 0.3}], [0.34, {"ear_l": 0.25}], [0.48, {}]],
	"brow_raise": [[0.0, {}], [0.12, {"VicBrowUpL": 1.0, "head_pitch": 0.04}], [1.0, {"VicBrowUpL": 1.0, "head_pitch": 0.04}], [1.5, {}]],
	"brow_twitch": [[0.0, {}], [0.1, {"VicBrowUpL": 0.3}], [0.35, {}]],
	"fang_flash": [[0.0, {}], [0.25, {"VicSmirkL": 0.4}], [0.45, {"VicSmirkL": 0.45, "VicFang": 0.8}],
			[1.0, {"VicSmirkL": 0.4, "VicFang": 0.7}], [1.5, {}]],
	"startle": [[0.0, {}], [0.07, {"surprised": 0.85, "ear_up": 1.2, "ear_back": -0.6, "head_pitch": 0.08, "body_lean": -0.05}],
			[0.4, {"surprised": 0.7, "ear_up": 1.0, "head_pitch": 0.05}], [1.1, {}]],
	"scoff": [[0.0, {}], [0.15, {"head_pitch": 0.12, "head_yaw": -0.15, "Fcl_EYE_Close": 0.35, "VicSmirkL": 0.3}],
			[0.7, {"head_pitch": 0.1, "head_yaw": -0.12, "Fcl_EYE_Close": 0.3, "VicSmirkL": 0.3}], [1.2, {}]],
	"pout": [[0.0, {}], [0.2, {"Fcl_MTH_Angry": 0.45, "Fcl_BRW_Sorrow": 0.25, "Fcl_MTH_Small": 0.3}],
			[1.5, {"Fcl_MTH_Angry": 0.4, "Fcl_BRW_Sorrow": 0.2, "Fcl_MTH_Small": 0.3}], [2.0, {}]],
	"sigh": [[0.0, {}], [0.6, {"Fcl_EYE_Close": 0.5, "head_pitch": -0.06, "head_tilt": 0.05, "ear_up": -0.2}],
			[1.3, {"Fcl_EYE_Close": 0.55, "head_pitch": -0.08, "ear_up": -0.25}], [2.2, {}]],
	"eye_roll": [[0.0, {}], [0.15, {"gaze_y": 0.9, "gaze_x": -0.5, "Fcl_EYE_Close": 0.1}], [0.45, {"gaze_y": 1.0, "gaze_x": 0.4}],
			[0.7, {"gaze_y": 0.6, "gaze_x": 0.7, "head_tilt": -0.06}], [1.1, {}]],
	"peek_back": [[0.0, {}], [0.22, {"head_yaw": 0.3, "gaze_x": 1.2, "body_yaw": 0.1}], [0.8, {"head_yaw": 0.3, "gaze_x": 1.2, "body_yaw": 0.1}],
			[1.0, {"head_yaw": -0.05, "gaze_x": -0.3}], [1.5, {}]],
	"tilt_switch": [[0.0, {}], [0.5, {"head_tilt": -0.4}], [2.5, {"head_tilt": -0.4}], [3.1, {}]],
	"inspect_nails": [[0.0, {}], [0.7, {"nails": 1.0, "gaze_x": -0.5, "gaze_y": -0.55, "head_tilt": 0.06, "head_yaw": -0.18, "head_pitch": -0.12}],
			[3.2, {"nails": 1.0, "gaze_x": -0.45, "gaze_y": -0.6, "head_tilt": 0.09, "head_yaw": -0.2, "head_pitch": -0.13}],
			[4.2, {}]],
	# body-clip reactions (REACTION_CLIPS): small face keys, the clip carries the body
	"head_shake": [[0.0, {}], [0.2, {"Fcl_EYE_Close": 0.25, "VicSmirkL": 0.2}], [1.2, {"Fcl_EYE_Close": 0.2}], [1.6, {}]],
	"nod": [[0.0, {}], [0.2, {"relaxed": 0.3}], [1.0, {"relaxed": 0.25}], [1.4, {}]],
	"laugh": [[0.0, {}], [0.15, {"happy": 0.9, "VicFang": 0.5, "ear_up": 0.8}], [1.8, {"happy": 0.8, "VicFang": 0.4, "ear_up": 0.6}], [2.4, {}]],
	"yawn": [[0.0, {}], [0.4, {"Fcl_MTH_O": 0.9, "Fcl_EYE_Close": 0.8, "VicFang": 0.6, "ear_up": -0.4}], [2.0, {"Fcl_MTH_O": 0.8, "Fcl_EYE_Close": 0.85, "VicFang": 0.5}], [2.6, {}]],
	"bored_shift": [[0.0, {}], [0.5, {"Fcl_EYE_Close": 0.45, "ear_up": -0.2}], [2.5, {"Fcl_EYE_Close": 0.4}], [3.0, {}]],
	"clap": [[0.0, {}], [0.15, {"happy": 0.8, "ear_up": 0.8}], [1.5, {"happy": 0.7}], [2.0, {}]],
	"blow_kiss": [[0.0, {}], [0.3, {"Fcl_MTH_U": 0.7, "blinkLeft": 1.0, "VicBlush": 0.25}], [1.2, {"Fcl_MTH_U": 0.5, "VicBlush": 0.25}], [1.8, {}]],
	"wave": [[0.0, {}], [0.2, {"relaxed": 0.4, "VicSmirkL": 0.3}], [1.5, {"relaxed": 0.35}], [2.0, {}]],
	"nod_off": [[0.0, {}], [1.2, {"Fcl_EYE_Close": 0.4, "head_pitch": -0.14, "ear_up": -0.2}], [1.5, {"Fcl_EYE_Close": 0.1, "head_pitch": 0.02, "ear_up": 0.3}], [2.2, {}]],
	# Keys for the clip-backed reactions added with Vic's own Mixamo set (c7ca8ab): the face/ears
	# carry the attitude, the clip carries the body.
	"shrug": [[0.0, {}], [0.2, {"Fcl_EYE_Close": 0.25, "VicSmirkL": 0.35, "head_tilt": 0.1}], [1.2, {"Fcl_EYE_Close": 0.2, "VicSmirkL": 0.3}], [1.7, {}]],
	"sarcastic_nod": [[0.0, {}], [0.2, {"Fcl_EYE_Close": 0.4, "VicSmirkL": 0.6, "ear_up": -0.1}], [1.3, {"Fcl_EYE_Close": 0.35, "VicSmirkL": 0.5}], [1.8, {}]],
	"cocky": [[0.0, {}], [0.25, {"VicSmirkL": 0.9, "VicSmirkR": 0.3, "ear_up": 0.5, "head_pitch": 0.1}], [1.6, {"VicSmirkL": 0.8, "ear_up": 0.4}], [2.2, {}]],
	"bashful": [[0.0, {}], [0.2, {"VicBlush": 0.6, "gaze_x": -0.8, "gaze_y": -0.4, "ear_up": -0.5, "Fcl_MTH_Small": 0.4}],
			[1.8, {"VicBlush": 0.55, "gaze_x": -0.6, "ear_up": -0.4}], [2.5, {}]],
	"disappointed": [[0.0, {}], [0.3, {"Fcl_BRW_Sorrow": 0.4, "Fcl_EYE_Close": 0.3, "ear_up": -0.6}], [1.6, {"Fcl_BRW_Sorrow": 0.35, "ear_up": -0.5}], [2.2, {}]],
	"bow": [[0.0, {}], [0.3, {"relaxed": 0.4, "Fcl_EYE_Close": 0.5, "VicSmirkL": 0.25}], [1.8, {"relaxed": 0.35}], [2.4, {}]],
	"neck_stretch": [[0.0, {}], [0.4, {"Fcl_EYE_Close": 0.7, "ear_up": -0.2}], [2.0, {"Fcl_EYE_Close": 0.6}], [2.6, {}]],
}


static func mood_names() -> Array:
	return MOODS.keys()


static func reaction_names() -> Array:
	return REACTIONS.keys()
