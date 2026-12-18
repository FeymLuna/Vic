extends Window
## ChatBox: the one place the user types to Vic. A small focusable window under her feet.
##
## The overlays never take focus (that is the non-aggression rule), so typing needs its own
## window: opened from the menu ("Mit Vic reden"), closed with Escape or the x. Enter sends and
## keeps the caret in the field. A status line appears only while the brain is not ready, in
## plain German, so a missing server or model never looks like Vic ignoring you.

signal submitted(text: String)

const WIDTH := 380
const ROW_H := 40
const BG := Color("151017")
const FG := Color("f4e8f0")
const MUTED := Color("a58fa0")
const ACCENT := Color("e58bbd")

var figure: Node3D

var _field: LineEdit
var _status: Label
var _box: VBoxContainer


func _ready() -> void:
	title = "Mit Vic reden"
	borderless = true
	always_on_top = true
	unresizable = true
	transient = false
	visible = false
	wrap_controls = true
	close_requested.connect(hide)
	var bg := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = BG
	sb.border_color = ACCENT.darkened(0.35)
	sb.set_border_width_all(1)
	sb.set_content_margin_all(6)
	bg.add_theme_stylebox_override("panel", sb)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	_box = VBoxContainer.new()
	bg.add_child(_box)
	_status = Label.new()
	_status.add_theme_color_override("font_color", MUTED)
	_status.add_theme_font_size_override("font_size", 13)
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.custom_minimum_size = Vector2(WIDTH - 14, 0)
	_status.visible = false
	_box.add_child(_status)
	var row := HBoxContainer.new()
	_box.add_child(row)
	_field = LineEdit.new()
	_field.placeholder_text = "Sag was zu Vic ..."
	_field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_field.max_length = 500
	_field.add_theme_color_override("font_color", FG)
	if "keep_editing_on_text_submit" in _field:
		_field.set("keep_editing_on_text_submit", true)
	_field.text_submitted.connect(_on_submit)
	row.add_child(_field)
	var close := Button.new()
	close.text = "x"
	close.flat = true
	close.tooltip_text = "Schließen (Esc)"
	close.pressed.connect(hide)
	row.add_child(close)
	_fit()


func open() -> void:
	_place()
	show()
	grab_focus()
	_field.grab_focus()


func _input(event: InputEvent) -> void:
	if visible and event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		hide()
		get_viewport().set_input_as_handled()


func _on_submit(text: String) -> void:
	text = text.strip_edges()
	if text == "":
		return
	_field.clear()
	submitted.emit(text)
	_field.grab_focus()


## Shown only for states that need words; "ready" clears it.
func set_status(state: String, detail: String) -> void:
	var msg := ""
	match state:
		"ready", "off":
			msg = ""
		"starting":
			msg = "Vic wacht auf (Gehirn lädt) ..."
		"missing":
			msg = "Gehirn fehlt: " + detail
		"failed":
			msg = "Gehirn ausgefallen: " + detail.left(160)
		"error":
			msg = "Antwort abgebrochen: " + detail.left(160)
		_:
			msg = detail
	_status.text = msg
	_status.visible = msg != ""
	_fit()


func _fit() -> void:
	var h := ROW_H + (int(_status.get_combined_minimum_size().y) + 4 if _status.visible else 0)
	size = Vector2i(WIDTH, h)


## Under her feet, inside her monitor.
func _place() -> void:
	if figure == null:
		return
	var hb: Rect2 = figure.hull()
	var r: Rect2 = figure.overlays.screen_rect(figure.current_screen())
	var x := clampf(hb.get_center().x - WIDTH * 0.5, r.position.x + 8.0, r.end.x - WIDTH - 8.0)
	var y := clampf(hb.end.y + 12.0, r.position.y + 8.0, r.end.y - size.y - 8.0)
	position = Vector2i(int(x), int(y))
