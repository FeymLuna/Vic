// VicOS: the ONLY Win32 gateway of Vic. Deliberately tiny.
//
// Ban list (code-review criterion, inherited from Fey's pact): no SetWindowsHookEx, no
// SendInput/keybd_event/mouse_event, no ReadProcessMemory, no audio capture, no network API.
// Everything here only touches Vic's OWN overlay windows.
#ifndef VICOS_H
#define VICOS_H

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/dictionary.hpp>

namespace godot {

class VicOS : public RefCounted {
	GDCLASS(VicOS, RefCounted)

protected:
	static void _bind_methods();

public:
	// WS_EX_TOOLWINDOW: no taskbar button, no Alt-Tab entry.
	void set_toolwindow_style(int64_t hwnd);
	// Click-through: WS_EX_TRANSPARENT only works for hit-testing together with WS_EX_LAYERED
	// (measured in Fey, D-007). SetWindowRgn / mouse_passthrough_polygon clip drawing but NOT
	// hit-testing under D3D12/DWM, so they are not used.
	void set_clickthrough(int64_t hwnd, bool enabled);
	// Named mutex. false = another Vic is already running.
	bool acquire_single_instance();
	// Diagnostic A/B test in physical pixels: does the window catch a click at its own centre
	// with click-through on vs. off? Expect {with_clickthrough:false, when_opaque:true}.
	Dictionary selftest_clickthrough(int64_t hwnd);
};

} // namespace godot

#endif // VICOS_H
