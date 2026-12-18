extends Node3D
## SpeechBubble: what Vic says, above her head, sentence by sentence as the brain streams.
##
## Drawn as a Control (rounded panel + label) inside a transparent SubViewport, shown on a Sprite3D
## in the shared 3D world, so it appears on whichever overlay she is on and crosses monitor edges
## with her. One sprite pixel = one desktop pixel (pixel_size = 1 / PX_PER_M, ortho cameras).
## Processes only while visible; follows the top of her click hull.

const Overlay := preload("res://core/overlay/overlay_manager.gd")

const MAX_WIDTH_PX := 300
const FONT_SIZE := 17
const GAP_PX := 10.0
const MAX_SENTENCES := 4           # older sentences of a long reply scroll out
const READ_S_BASE := 2.2           # how long the bubble stays after the reply ends
const READ_S_PER_CHAR := 0.055
const FADE_S := 0.45
const BG := Color("fff4f9f2")
const BORDER := Color("e58bbd")
const TEXT := Color("3a1d36")

var figure: Node3D                 # character/vic.gd (hull() in desktop px)

var _vp: SubViewport
var _panel: PanelContainer
var _label: Label
var _sprite: Sprite3D
var _sentences := PackedStringArray()
var _hide_at := -1.0
var _alpha := 0.0
var _t := 0.0


func _ready() -> void:
	top_level = true
	_vp = SubViewport.new()
	_vp.transparent_bg = true
	_vp.disable_3d = true
	_vp.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	add_child(_vp)
	_panel = PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = BG
	sb.border_color = BORDER
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(14)
	sb.content_margin_left = 14
	sb.content_margin_right = 14
	sb.content_margin_top = 9
	sb.content_margin_bottom = 10
	sb.anti_aliasing = true
	_panel.add_theme_stylebox_override("panel", sb)
	_vp.add_child(_panel)
	_label = Label.new()
	_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_label.add_theme_font_size_override("font_size", FONT_SIZE)
	_label.add_theme_color_override("font_color", TEXT)
	_panel.add_child(_label)
	_sprite = Sprite3D.new()
	_sprite.texture = _vp.get_texture()
	_sprite.pixel_size = 1.0 / Overlay.PX_PER_M
	_sprite.no_depth_test = true
	_sprite.render_priority = 10
	_sprite.shaded = false
	_sprite.alpha_cut = SpriteBase3D.ALPHA_CUT_DISABLED
	_sprite.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR
	add_child(_sprite)
	visible = false
	set_process(false)


## A new reply begins: an ellipsis until the first sentence arrives.
func begin() -> void:
	_sentences.clear()
	_set_text("...")
	_hide_at = -1.0
	_show()


func add_sentence(s: String) -> void:
	if _sentences.size() == 0 and _label.text == "...":
		_label.text = ""
	_sentences.append(s)
	while _sentences.size() > MAX_SENTENCES:
		_sentences.remove_at(0)
	_set_text(" ".join(_sentences))
	_hide_at = -1.0
	_show()


func finish() -> void:
	var text := _label.text
	_hide_at = _t + READ_S_BASE + READ_S_PER_CHAR * text.length()


func current_text() -> String:
	return _label.text if visible else ""


func _set_text(s: String) -> void:
	_label.text = s
	# Measure: a single line if it fits, else wrap at MAX_WIDTH_PX.
	var font := _label.get_theme_font("font")
	var one_line := font.get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE).x
	var inner := mini(int(ceil(one_line)) + 2, MAX_WIDTH_PX - 28)
	_label.custom_minimum_size = Vector2(inner, 0)
	_panel.size = Vector2.ZERO
	_panel.reset_size()
	_vp.size = Vector2i(_panel.get_combined_minimum_size().ceil()) + Vector2i(2, 2)


func _show() -> void:
	visible = true
	set_process(true)
	_place()


func _process(dt: float) -> void:
	_t += dt
	var target := 0.0 if (_hide_at >= 0.0 and _t >= _hide_at) else 1.0
	_alpha = move_toward(_alpha, target, dt / FADE_S)
	_sprite.modulate.a = _alpha
	if _alpha <= 0.0 and target == 0.0:
		visible = false
		set_process(false)
		return
	_place()


## Centered above her hull, pulled back inside her monitor.
func _place() -> void:
	if figure == null:
		return
	var h: Rect2 = figure.hull()
	var size := Vector2(_vp.size)
	var center := Vector2(h.get_center().x, h.position.y - GAP_PX - size.y * 0.5)
	var ov: Node = figure.overlays
	if ov:
		var r: Rect2 = ov.screen_rect(figure.current_screen())
		center.x = clampf(center.x, r.position.x + size.x * 0.5 + 4.0, r.end.x - size.x * 0.5 - 4.0)
		center.y = maxf(center.y, r.position.y + size.y * 0.5 + 4.0)
	var w := Overlay.px_to_world(center)
	global_position = Vector3(w.x, w.y, 5.0)  # in front of her (cameras at z=20)
