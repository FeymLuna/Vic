extends Node
## OSBridge: the single facade for everything Win32 (autoload "OSBridge").
##
## Uses the native VicOS GDExtension when it is built and loaded; otherwise a mock that does
## nothing, so the full app still boots without it (headless tests, Linux CI, a fresh clone
## before os_bridge/vicos/build.cmd ran). Never call DisplayServer native handles elsewhere.

var _vicos: RefCounted = null


func _ready() -> void:
	if ClassDB.class_exists("VicOS"):
		_vicos = ClassDB.instantiate("VicOS")
		print("[OSBridge] VicOS loaded")
	else:
		print("[OSBridge] VicOS not built, running on the mock (no click-through, no toolwindow)")


func is_native() -> bool:
	return _vicos != null


## Native HWND of a Godot window, or 0 on the mock.
func native_handle(window_id: int) -> int:
	if _vicos == null:
		return 0
	return DisplayServer.window_get_native_handle(DisplayServer.WINDOW_HANDLE, window_id)


func set_toolwindow_style(hwnd: int) -> void:
	if _vicos and hwnd != 0:
		_vicos.set_toolwindow_style(hwnd)


## enabled = clicks pass through the whole overlay; disabled = the overlay catches clicks.
func set_clickthrough(hwnd: int, enabled: bool) -> void:
	if _vicos and hwnd != 0:
		_vicos.set_clickthrough(hwnd, enabled)


## true = we are the only Vic running. The mock always says true.
func acquire_single_instance() -> bool:
	return _vicos.acquire_single_instance() if _vicos else true


func selftest_clickthrough(hwnd: int) -> Dictionary:
	if _vicos and hwnd != 0:
		return _vicos.selftest_clickthrough(hwnd)
	return {}
