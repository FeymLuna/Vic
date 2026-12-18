#include "vicos.h"

#include <godot_cpp/core/class_db.hpp>

#define WIN32_LEAN_AND_MEAN
#include <windows.h>

using namespace godot;

static HWND to_hwnd(int64_t h) {
	return reinterpret_cast<HWND>(static_cast<intptr_t>(h));
}

void VicOS::_bind_methods() {
	ClassDB::bind_method(D_METHOD("set_toolwindow_style", "hwnd"), &VicOS::set_toolwindow_style);
	ClassDB::bind_method(D_METHOD("set_clickthrough", "hwnd", "enabled"), &VicOS::set_clickthrough);
	ClassDB::bind_method(D_METHOD("acquire_single_instance"), &VicOS::acquire_single_instance);
	ClassDB::bind_method(D_METHOD("selftest_clickthrough", "hwnd"), &VicOS::selftest_clickthrough);
}

void VicOS::set_toolwindow_style(int64_t hwnd_i) {
	HWND hwnd = to_hwnd(hwnd_i);
	LONG_PTR ex = GetWindowLongPtrW(hwnd, GWL_EXSTYLE);
	SetWindowLongPtrW(hwnd, GWL_EXSTYLE, (ex | WS_EX_TOOLWINDOW) & ~WS_EX_APPWINDOW);
}

void VicOS::set_clickthrough(int64_t hwnd_i, bool enabled) {
	HWND hwnd = to_hwnd(hwnd_i);
	LONG_PTR ex = GetWindowLongPtrW(hwnd, GWL_EXSTYLE);
	const bool currently = (ex & WS_EX_TRANSPARENT) != 0;
	if (enabled == currently) {
		return; // called at poll rate; skip redundant style writes
	}
	if (enabled) {
		ex |= (WS_EX_TRANSPARENT | WS_EX_LAYERED);
	} else {
		ex &= ~WS_EX_TRANSPARENT; // LAYERED stays: keeps the DWM transparency setup stable
	}
	SetWindowLongPtrW(hwnd, GWL_EXSTYLE, ex);
}

bool VicOS::acquire_single_instance() {
	// Handle intentionally held for the process lifetime; Windows frees it on exit.
	CreateMutexW(nullptr, TRUE, L"Local\\VictoriaVaneDesktopMateSingleton");
	return GetLastError() != ERROR_ALREADY_EXISTS;
}

Dictionary VicOS::selftest_clickthrough(int64_t hwnd_i) {
	HWND hwnd = to_hwnd(hwnd_i);
	RECT wr = {};
	GetWindowRect(hwnd, &wr);
	POINT c = { (wr.left + wr.right) / 2, (wr.top + wr.bottom) / 2 };
	const LONG_PTR ex0 = GetWindowLongPtrW(hwnd, GWL_EXSTYLE);
	SetWindowLongPtrW(hwnd, GWL_EXSTYLE, ex0 | WS_EX_TRANSPARENT | WS_EX_LAYERED);
	const bool with_ct = (WindowFromPoint(c) == hwnd);
	SetWindowLongPtrW(hwnd, GWL_EXSTYLE, (ex0 | WS_EX_LAYERED) & ~WS_EX_TRANSPARENT);
	const bool opaque = (WindowFromPoint(c) == hwnd);
	SetWindowLongPtrW(hwnd, GWL_EXSTYLE, ex0); // restore the caller's state
	Dictionary d;
	d["with_clickthrough"] = with_ct;
	d["when_opaque"] = opaque;
	return d;
}
