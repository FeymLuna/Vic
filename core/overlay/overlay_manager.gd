extends Node
## OverlayManager: one invisible overlay window per monitor.
##
## Coordinate convention: the 3D world is in METERS so physics (VRM spring bones: gravity,
## inertia, colliders) behaves like the model was authored. PX_PER_M desktop pixels (Godot's
## logical screen coordinates) make one meter; world = (px.x, -px.y) / PX_PER_M. Each overlay has
## an orthographic camera that looks down -Z at exactly its monitor's rect, so a figure placed at
## desktop pixel (x, y) shows up there on whichever monitor holds that point, and straddles two
## monitors seamlessly. (v0.1 used 1 unit == 1 px and scaled the model ~194x, which made gravity
## and inertia ~194x too weak: the springs never moved. V-010.)
##
## Hard-won rules carried over from Fey (see docs/decisions.md V-003):
## - Window flags are set once at creation, never toggled at runtime (Godot #91588).
## - Overlays are 1 px smaller than the monitor (Fey D-011): an exactly monitor-sized borderless
##   window that gets focus triggers DWM Independent Flip and silently loses per-pixel alpha.
## - The clear colour must be alpha 0 (BG_COLOR), never BG_CLEAR_COLOR.
## - Click-through is WS_EX_TRANSPARENT|LAYERED via VicOS, toggled off only on the overlay that
##   holds Vic while the cursor is over her hull. All hit-testing in Godot coordinates.
## - Mixed refresh rates: Engine.max_fps follows the refresh rate of Vic's current monitor
##   (capped at FPS_CAP); while she straddles two monitors the faster one wins.

signal topology_changed
signal figure_right_clicked(screen_pos: Vector2i)  # right-click on Vic -> the app shows its menu

const CLICK_POLL_HZ := 25.0
const TOPOLOGY_POLL_S := 2.0
## Render cap. Vic hovers slowly and all motion is delta-time based, so 60 fps looks the same as
## 240 while costing a quarter of the GPU time next to the local LLM later. Raise to test.
const FPS_CAP := 60
const MSAA := Viewport.MSAA_2X
## Desktop pixels per world meter. Vic's on-screen size comes from vic.gd TARGET_HEIGHT_PX; this
## only fixes the unit, so keep it near her real scale (her model is ~1.65 m for ~320 px).
const PX_PER_M := 200.0

## One entry per monitor: {screen, window, window_id, hwnd, rect, camera}
var overlays: Array[Dictionary] = []
## The figure that must stay clickable. Duck-typed: hull() -> Rect2, current_screen() -> int,
## screens_touched() -> PackedInt32Array, is_grabbed() -> bool, grab(), release().
var figure: Node = null

var _topology := ""
var _fps_key := ""


func _ready() -> void:
	_build_environment()
	_build_overlays()
	_apply_native_styles()
	_topology = _topology_signature()
	_add_timer(1.0 / CLICK_POLL_HZ, _click_poll)
	_add_timer(TOPOLOGY_POLL_S, _check_topology)


func _add_timer(wait: float, cb: Callable) -> void:
	var t := Timer.new()
	t.wait_time = wait
	t.timeout.connect(cb)
	add_child(t)
	t.start()


## Light rig. MToon adds the shade colour for EVERY directional light, even from behind, so each extra
## light flattens the toon look and a back light lifts the silhouette edge. Hence one key light plus an
## ambient fill. A material fresnel rim was tried (V-015) and dropped: it milks out the satin and draws
## exactly the bright edge we want to avoid. Values judged in gl_compatibility; Forward+ may need a nudge.
const LIGHT_RIG := {
	"ambient_color": Color(0.80, 0.72, 0.90),
	"ambient_energy": 0.5,
	"lights": [
		{"from": Vector3(-1.2, 1.6, 2.2), "color": Color("fbf1f6"), "energy": 1.45},
	],
}

var _env: Environment
var _lights: Array[DirectionalLight3D] = []


func _build_environment() -> void:
	_env = Environment.new()
	_env.background_mode = Environment.BG_COLOR
	_env.background_color = Color(0, 0, 0, 0)  # alpha 0 is what makes the overlay see-through
	_env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	var we := WorldEnvironment.new()
	we.environment = _env
	add_child(we)
	apply_light_rig(LIGHT_RIG)


## Replaces the lights and ambient. Public so captures can compare rigs.
func apply_light_rig(rig: Dictionary) -> void:
	_env.ambient_light_color = rig["ambient_color"]
	_env.ambient_light_energy = rig["ambient_energy"]
	for l in _lights:
		l.queue_free()
	_lights.clear()
	for spec in rig["lights"]:
		var l := DirectionalLight3D.new()
		add_child(l)
		l.look_at_from_position(spec["from"], Vector3.ZERO)
		l.light_color = spec["color"]
		l.light_energy = spec["energy"]
		_lights.append(l)


func _build_overlays() -> void:
	var main := get_window()
	main.unfocusable = true
	for s in maxi(1, DisplayServer.get_screen_count()):
		var rect := DisplayServer.screen_get_usable_rect(s)  # usable rect avoids Godot #76551
		if not rect.has_area():
			rect = Rect2i(0, 0, 1920, 1080)  # headless / no display info: a sane virtual monitor
		var win: Window
		if s == 0:
			win = main
		else:
			win = Window.new()
			win.borderless = true
			win.transparent = true
			win.always_on_top = true
			win.unfocusable = true
			add_child(win)
			# A Window gets its own empty World3D otherwise -> no alpha-0 environment -> black.
			win.world_3d = main.world_3d
			win.window_input.connect(_on_window_input)
		win.transparent_bg = true
		win.position = rect.position
		win.size = rect.size - Vector2i(1, 1)  # D-011: never exactly monitor-sized
		win.msaa_3d = MSAA
		if s != 0:
			win.show()
		var wid := win.get_window_id()
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED, wid)

		var cam := Camera3D.new()
		cam.projection = Camera3D.PROJECTION_ORTHOGONAL
		cam.size = maxf(1.0, rect.size.y) / PX_PER_M  # ortho height == window height in meters
		cam.near = 0.05
		cam.far = 40.0
		var c := Vector2(rect.position) + Vector2(rect.size) * 0.5
		cam.position = Vector3(c.x / PX_PER_M, -c.y / PX_PER_M, 20.0)
		if s == 0:
			add_child(cam)
		else:
			win.add_child(cam)
		cam.current = true
		overlays.append({"screen": s, "window": win, "window_id": wid, "hwnd": 0, "rect": rect, "camera": cam})


func _apply_native_styles() -> void:
	for o in overlays:
		o["hwnd"] = OSBridge.native_handle(o["window_id"])
		OSBridge.set_toolwindow_style(o["hwnd"])
		OSBridge.set_clickthrough(o["hwnd"], true)


# ------------------------------------------------------------------ hotplug

func _topology_signature() -> String:
	var parts := PackedStringArray([str(DisplayServer.get_screen_count())])
	for s in DisplayServer.get_screen_count():
		var r := DisplayServer.screen_get_usable_rect(s)
		parts.append("%d,%d,%d,%d@%d" % [r.position.x, r.position.y, r.size.x, r.size.y,
				int(DisplayServer.screen_get_refresh_rate(s))])
	return "|".join(parts)


func _check_topology() -> void:
	if DisplayServer.get_screen_count() < 1:
		return  # transient during display sleep; retry next tick
	var sig := _topology_signature()
	if sig == _topology:
		return
	_topology = sig
	for o in overlays:
		if is_instance_valid(o["camera"]):
			o["camera"].queue_free()
		if o["window"] != get_window() and is_instance_valid(o["window"]):
			o["window"].queue_free()
	overlays.clear()
	_build_overlays()
	_apply_native_styles()
	_fps_key = ""
	topology_changed.emit()


# ------------------------------------------------------------------ input + click-through

func _input(event: InputEvent) -> void:
	_on_window_input(event)  # main window (overlay 0); sub-windows arrive via window_input


func _on_window_input(event: InputEvent) -> void:
	if figure == null or not (event is InputEventMouseButton):
		return
	var mb := event as InputEventMouseButton
	if mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
		var at := DisplayServer.mouse_get_position()
		if figure.hull().has_point(Vector2(at)):
			figure_right_clicked.emit(at)
		return
	if mb.button_index != MOUSE_BUTTON_LEFT:
		return
	if mb.pressed and figure.hull().has_point(Vector2(DisplayServer.mouse_get_position())):
		figure.grab()
	elif not mb.pressed and figure.is_grabbed():
		figure.release()


## Keep clicks passing through everywhere except over Vic (or while she is held).
func _click_poll() -> void:
	if figure == null:
		return
	var cursor := Vector2(DisplayServer.mouse_get_position())
	var catch: bool = figure.is_grabbed() or figure.hull().has_point(cursor)
	var cursor_screen := screen_at(cursor)
	for o in overlays:
		OSBridge.set_clickthrough(o["hwnd"], not (catch and o["screen"] == cursor_screen))
	_update_fps()


# ------------------------------------------------------------------ mixed refresh rates

## Pace the render loop to the monitor(s) Vic is actually on. Godot drives all overlays from one
## loop, so the loop's rate must suit the monitor she is visible on, not the slowest or fastest
## one in the system. Straddling two monitors: the faster one wins, so neither side stutters.
func _update_fps() -> void:
	var screens: PackedInt32Array = figure.screens_touched()
	var key := str(screens)
	if key == _fps_key:
		return
	_fps_key = key
	var hz := 0.0
	for s in screens:
		hz = maxf(hz, DisplayServer.screen_get_refresh_rate(s))
	if hz <= 0.0:
		hz = 60.0  # refresh rate unknown (headless, some drivers)
	Engine.max_fps = mini(FPS_CAP, int(round(hz)))


# ------------------------------------------------------------------ geometry services

static func px_to_world(px: Vector2) -> Vector3:
	return Vector3(px.x / PX_PER_M, -px.y / PX_PER_M, 0.0)


static func world_to_px(w: Vector3) -> Vector2:
	return Vector2(w.x * PX_PER_M, -w.y * PX_PER_M)


func screen_at(px: Vector2) -> int:
	for o in overlays:
		if Rect2(o["rect"]).has_point(px):
			return o["screen"]
	return -1


func screen_rect(screen: int) -> Rect2:
	for o in overlays:
		if o["screen"] == screen:
			return Rect2(o["rect"])
	return Rect2(overlays[0]["rect"]) if not overlays.is_empty() else Rect2(0, 0, 1920, 1080)


func screens_overlapping(r: Rect2) -> PackedInt32Array:
	var out := PackedInt32Array()
	for o in overlays:
		if Rect2(o["rect"]).intersects(r):
			out.append(o["screen"])
	return out
