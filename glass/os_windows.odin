package glass

import win "core:sys/windows"
import "base:runtime"
import "core:fmt"
import gl "vendor:OpenGL"

_Window :: struct {
	os_handle: win.HWND,
	gl_context: win.HGLRC,
	device_context: win.HDC,
}

handle2win: map[win.HWND]^Window

_create_window :: proc ($title: string, w: ^Window) {
	win.SetProcessDpiAwarenessContext(win.DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2)

	instance := win.HINSTANCE(win.GetModuleHandleW(nil))
	assert(instance != nil, "Failed to fetch current instance")
	class_name := win.L("window")

	cls := win.WNDCLASSW {
		lpfnWndProc = win_proc,
		lpszClassName = class_name,
		hInstance = instance,
		hCursor = win.LoadCursorA(nil, win.IDC_ARROW),
	}

	class := win.RegisterClassW(&cls)

	assert(class != 0, "Class creation failed")

	curr_window = w
	w.os_handle = win.CreateWindowW(class_name,
		win.L(title),
		win.WS_OVERLAPPEDWINDOW | win.WS_VISIBLE | win.CS_OWNDC,
		win.CW_USEDEFAULT, win.CW_USEDEFAULT, win.CW_USEDEFAULT, win.CW_USEDEFAULT,
		nil, nil, instance, nil
	)
	handle2win[w.os_handle] = w

	dpi := win.GetDpiForWindow(w.os_handle)
	w.scale = f32(dpi)/96

	assert(w.os_handle != nil, "Window creation Failed")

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
	w.device_context = win.GetDC(w.os_handle)
	pixel_format := win.ChoosePixelFormat(w.device_context, &pfd)
	assert(pixel_format != 0, "Failed to find a suitable pixel format")
	assert(win.SetPixelFormat(w.device_context, pixel_format, &pfd) == true, "Failed to set the pixel format")

	w.gl_context = win.wglCreateContext(w.device_context)
	win.wglMakeCurrent(w.device_context, w.gl_context)
	gl.load_up_to(4, 1, win.gl_set_proc_address)
	w.setup()
}

@private
win_proc :: proc "stdcall" (hwnd: win.HWND, msg: win.UINT, wparam: win.WPARAM, lparam: win.LPARAM) -> win.LRESULT {
	context = runtime.default_context()
	switch(msg) {
	// case win.WM_GETMINMAXINFO:
	// 	// Called once initially. Maybe add support for min window size?
	// 	return 0
	// case win.WM_DESTROY:
	// 	fmt.println("destroy?")
	// 	win.PostQuitMessage(0)
	// case win.WM_CREATE:
	// 	return 0 // -1 = cancel creation
	// case win.WM_ACTIVATE: // focused?
	// 	fmt.println("focused or unfocused", wparam)
	// 	return 0
	case win.WM_PAINT:
		w := handle2win[hwnd]
		if w == nil { return 0 }
		curr_window = w
		gl.Viewport(0, 0, i32(w.size.x), i32(w.size.y))
		w.on_render()
		win.SwapBuffers(w.device_context)
		return 0
	case win.WM_SIZE:
		// TODO set size
		w := handle2win[hwnd]
		if w == nil {
			// HACK: WM_SIZE is sent before window creation is finished
			// That's why curr_window is set before calling win.CreateWindow
			w = curr_window
		}
		w.size = [2]f32{f32(win.LOWORD(lparam)), f32(win.HIWORD(lparam))}
		return 0
	case win.WM_MOVE:
		w := handle2win[hwnd]
		if w == nil { return 0 }
		w.position = [2]f32{f32(win.LOWORD(lparam)), f32(win.HIWORD(lparam))}
		return 0
	case win.WM_MOUSEMOVE:
		w := handle2win[hwnd]
		if w == nil { return 0 }
		// w.mouse = [2]f32{f32(lparam & 0xffff), f32(lparam>>16)}
		w.mouse = [2]f32{f32(win.GET_X_LPARAM(lparam)), f32(win.GET_Y_LPARAM(lparam))}
		return 0
	case win.WM_DPICHANGED:
		w := handle2win[hwnd]
		if w == nil { return 0 }
		w.scale = f32(win.LOWORD(wparam))/96
		return 0
	// case win.WM_KEYUP:
	// 	fmt.println("mousemove")
	// 	return 0
	// case win.WM_KEYDOWN:
	// 	fmt.println("mousemove")
	// 	return 0
	// case win.WM_NCHITTEST, win.WM_SETCURSOR: // useless
	// 	return 0
	case:
		// fmt.printfln("unhandled message 0x%x %d %d", msg, wparam, lparam)
		return win.DefWindowProcW(hwnd, msg, wparam, lparam)
	}
}

run :: proc() {
	// asdf.on_render()
	//win.wglSwapLayerBuffers(asdf.device_context, win.WGL_SWAP_MAIN_PLANE)

	// win.GetMessage()

	for {
		msg: win.MSG
		ret := win.GetMessageW(&msg, nil, 0, 0)
		win.DispatchMessageW(&msg)
	}
}

set_title :: proc(w: ^Window, title: string) {

}
