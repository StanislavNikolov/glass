package glass

import win "core:sys/windows"
import "core:fmt"
import "base:runtime"

_Window :: struct {
	os_handle: win.HWND,
	device_context: win.HDC,
}

asdf: Window

create_window :: proc ($title: string, width, height: f32) -> ^Window {
	instance := win.HINSTANCE(win.GetModuleHandleW(nil))
	assert(instance != nil, "Failed to fetch current instance")
	class_name := win.L("Windows Window") // ?

	cls := win.WNDCLASSW {
		lpfnWndProc = win_proc,
		lpszClassName = class_name,
		hInstance = instance,
		hCursor = win.LoadCursorA(nil, win.IDC_ARROW),
	}

	class := win.RegisterClassW(&cls)
	assert(class != 0, "Class creation failed")

	hwnd := win.CreateWindowW(class_name,
		win.L(title),
		win.WS_OVERLAPPEDWINDOW | win.WS_VISIBLE | win.CS_OWNDC,
		win.CW_USEDEFAULT, win.CW_USEDEFAULT, win.CW_USEDEFAULT, win.CW_USEDEFAULT,
		nil, nil, instance, nil)

	assert(hwnd != nil, "Window creation Failed")

	device_context := win.GetDC(hwnd)
	fmt.println("device context", device_context)

	pfd := win.PIXELFORMATDESCRIPTOR {
		nSize = size_of(win.PIXELFORMATDESCRIPTOR),
		nVersion = 1,
		iPixelType = win.PFD_TYPE_RGBA,
		dwFlags = win.PFD_DRAW_TO_WINDOW | win.PFD_SUPPORT_OPENGL | win.PFD_DOUBLEBUFFER,
		cColorBits = 32,
		cAlphaBits = 8,
		iLayerType = win.PFD_MAIN_PLANE,
		cDepthBits = 24,
		cStencilBits = 8,
	}

	pixel_format := win.ChoosePixelFormat(device_context, &pfd)
	assert(pixel_format != 0, "Failed to find a suitable pixel format")

	assert(win.SetPixelFormat(device_context, pixel_format, &pfd) == true, "Failed to set the pixel format")

	gl_context := win.wglCreateContext(device_context)
	fmt.println("gl context", device_context)

	ok := win.wglMakeCurrent(device_context, gl_context)
	fmt.println("ok", ok)
	fmt.println("address of glGenBuffers:", win.wglGetProcAddress("glDepthRangeArrayv"))

	asdf.os_handle = hwnd
	asdf.device_context = device_context
	return &asdf
}

@private
win_proc :: proc "stdcall" (hwnd: win.HWND, msg: win.UINT, wparam: win.WPARAM, lparam: win.LPARAM) -> win.LRESULT {
	context = runtime.default_context()
	fmt.println("win_proc called")
	switch(msg) {
	case win.WM_DESTROY:
		win.PostQuitMessage(0)
	}

	return win.DefWindowProcW(hwnd, msg, wparam, lparam)
}

run :: proc() {
}

set_title :: proc(w: ^Window, title: string) {

}
