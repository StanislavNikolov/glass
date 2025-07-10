package glass

import win "core:sys/windows"
import "base:runtime"
import gl "vendor:OpenGL"

_Window :: struct {
	os_handle: win.HWND,
	gl_context: win.HGLRC,
	device_context: win.HDC,
}

handle2win: map[win.HWND]^Window

_create_window :: proc ($title: string, w: ^Window) {
	win.SetProcessDpiAwarenessContext(win.DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2)
	win.EnableMouseInPointer(true)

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

	w.theme = get_current_theme()
	set_titlebar_theme(w, w.theme)
	w.setup()
}

@private
render :: proc(w: ^Window) {
	curr_window = w
	win.wglMakeCurrent(w.device_context, w.gl_context)
	// fmt.println("render", w.size)
	gl.Viewport(0, 0, i32(w.size.x), i32(w.size.y))
	if w.on_render != nil {
		w.on_render()
	}
}

@private
win_proc :: proc "stdcall" (hwnd: win.HWND, msg: win.UINT, wparam: win.WPARAM, lparam: win.LPARAM) -> win.LRESULT {
	// HACK: Some events like WM_SIZE and WM_MOVE are sent before window
	// creation is finished That's why curr_window is set before calling
	// win.CreateWindow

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
	// case win.WM_PAINT: // TODO this is useless?
	// 	fmt.println("wm paint")
	// 	w := handle2win[hwnd]
	// 	if w == nil { return 0 }
	// 	ps: win.PAINTSTRUCT
	// 	hdc := win.BeginPaint(w.os_handle, &ps)
	// 	render(w)
	// 	win.EndPaint(w.os_handle, &ps)
	// 	return 0
	// case win.WM_ERASEBKGND:
	// 	fmt.println("erase?")
	// 	return 0

	/* Here's how resizing windows in windows is supposed to work:
	   1) The OS? adds a WM_SYSCOMMAND message with SC_SIZE parameter to the queue.
	   2) Our event loop dispatches it to this win_proc.
	   3) This win_proc calls DefWindowProc.
	   4) DefWindowProc begins a blocking loop
	   5) This blocking loop waits for WM_MOUSEMOVE or whatever and calls
	   SetWindowPos, then it calls this win_proc with WM_PAINT (if the window
	   got bigger), WM_WINDOWPOSCHANGED, etc.


	   This means we don't get to render at the compositor's refresh rate -
	   only when the mouse moves. This sucks! SDL gets around this by making a
	   timer. Alternatively we could implement our own moving/resizing code. I
	   was very surprised to learn this is not the window manager's job. Every
	   application takes care of itself!
	   */
	case win.WM_SYSCOMMAND:
		fmt.printfln("syscommand {:x}", wparam&0xFFF0)
		if wparam&0xFFF0 == win.SC_SIZE {
			return 0
		}
		return win.DefWindowProcW(hwnd, msg, wparam, lparam)

	// case win.WM_ENTERSIZEMOVE:
	// 	w := handle2win[hwnd]
	// 	if w == nil { w = curr_window }
	// 	win.SetTimer(w.os_handle, 0x0B00B135/*random number*/, 0, nil)
	// 	fmt.println("enter size move")
	// 	return 0
	// case win.WM_TIMER:
	// 	if wparam == 0x0B00B135 { // the random number from WM_ENTERSIZEMOVE
	// 		w := handle2win[hwnd]
	// 		render(w)
	// 		for &p in w.pointers { p.wheel = 0 }
	// 		win.DwmFlush()
	// 		win.SwapBuffers(w.device_context)
	// 		return 0
	// 	}
	// 	fmt.println("timer", wparam)
	// 	return win.DefWindowProcW(hwnd, msg, wparam, lparam)
	case win.WM_WINDOWPOSCHANGED:
		fmt.println("poschanged")
		w := handle2win[hwnd]
		if w == nil { w = curr_window }
		/* +--wrect---------+
		   |                |
		   |  +-vrect----+  |
		   |  | titlebar |  |
		   |  +-crect----+  |
		   |  |          |  |
		   |  |  opengl  |  |
		   |  |          |  |
		   |  +----------+  |
		   |                |
		   +----------------+
		*/
		wrect, vrect, crect: win.RECT
		win.DwmGetWindowAttribute(
			w.os_handle,
			u32(win.DWMWINDOWATTRIBUTE.DWMWA_EXTENDED_FRAME_BOUNDS),
			&vrect,
			size_of(win.RECT)
		)
		win.GetWindowRect(w.os_handle, &wrect)
		win.GetClientRect(w.os_handle, &crect)
		w.size = [2]f32{f32(crect.right), f32(crect.bottom)} // crect's left and top are 0
		w.titlebar = [2]f32{f32(vrect.right-vrect.left), f32(vrect.bottom-vrect.top)-w.size.y}
		w.position = [2]f32{f32(vrect.left), f32(vrect.top)}
		w.outer_position = [2]f32{f32(wrect.left), f32(wrect.top)}
		w.outer_size = [2]f32{f32(wrect.right-wrect.left), f32(wrect.bottom-wrect.top)}
		return 0

	case win.WM_DPICHANGED:
		w := handle2win[hwnd]
		if w == nil { return 0 }
		w.scale = f32(win.LOWORD(wparam))/96
		return 0
	case win.WM_KEYDOWN, win.WM_KEYUP, win.WM_SYSKEYDOWN, win.WM_SYSKEYUP:
		// Although we receive a DOWN event when the windows key is pressed, we
		// don't get the matching UP event. To fix that we have to register
		// hooks, hotkeys or other shenanigans. 
		// if wparam == win.VK_LWIN { return 0 }

		w := handle2win[hwnd]
		if w == nil { return 0 }

		down := msg == win.WM_KEYDOWN || msg == win.WM_SYSKEYDOWN
		w.keys[Key(wparam)] = down
		if wparam == win.VK_SHIFT {
			// Use MapVirutalKey to detect if left or right shift
			mapped := win.MapVirtualKeyW(u32((lparam & 0x00ff0000) >> 16), win.MAPVK_VSC_TO_VK_EX)
			w.keys[Key(auto_cast mapped)] = down
		}

		return 0
	case win.WM_SETFOCUS:
		w := handle2win[hwnd]
		if w != nil { w.focused = true }
		return 0
	case win.WM_KILLFOCUS:
		w := handle2win[hwnd]
		if w == nil { return 0 }
		w.focused = false
		for &k in w.keys { k = false }
		return 0
	case win.WM_SETTINGCHANGE:
		if lparam == 0 { return 0 }
		w := handle2win[hwnd]
		if w == nil { return 0 }

		TargetString := "ImmersiveColorSet"

		ptr := cast([^]u16)cast(uintptr)lparam
		match := true
		for i := 0;i < len(TargetString);i += 1 {
			if ptr[i] == 0 || ptr[i] != u16(TargetString[i]) {
				match = false
				break
			}
		}
		if match {
			w.theme = get_current_theme()
			set_titlebar_theme(w, w.theme)
		}

		return 0
	case win.WM_POINTERUPDATE, win.WM_POINTERDOWN, win.WM_POINTERUP:
		w := handle2win[hwnd]
		if w == nil { return 0 }
		pointerid := u32(wparam & 0xffff)

		if len(w.pointers) == 1 && w.pointers[0].id == 0 {
			// This is the fake pointer glass creates. Now that we have info
			// about a real pointer, we can delete this.
			clear(&w.pointers)
		}

		p: ^Pointer
		for &pointer in w.pointers {
			if pointer.id == pointerid {
				p = &pointer
			}
		}
		if p == nil {
			info: win.POINTER_INFO
			win.GetPointerInfo(pointerid, &info)
			append(&w.pointers, Pointer{})
			p = &w.pointers[len(w.pointers)-1]
			p.id = info.pointerId
			switch info.pointerType {
				case .PT_MOUSE:      p.type = .Mouse
				case .PT_TOUCH:      p.type = .Touchscreen
				case .PT_PEN:        p.type = .Pen
				case .PT_TOUCHPAD:   p.type = .Touchpad /* Never gets reported? */
				case .PT_POINTER:    p.type = .Touchscreen /* What is this non-touch non-mouse pointer?! */
			}
			if .primary in info.pointerFlags { w.pointer = p }
		}

		if p.type == .Pen {
			info: win.POINTER_PEN_INFO
			win.GetPointerPenInfo(pointerid, &info)
			p.pressure = f32(info.pressure) / 1024
			p.tilt.x = f32(info.tiltX)
			p.tilt.y = f32(info.tiltY)
		}

		p.buttons[0] = ((wparam >> 16) & 0x10) != 0
		p.buttons[1] = ((wparam >> 16) & 0x20) != 0
		p.buttons[2] = ((wparam >> 16) & 0x40) != 0
		p.pos = [2]f32{
			f32(win.GET_X_LPARAM(lparam)) - w.position.x,
			f32(win.GET_Y_LPARAM(lparam)) - w.position.y - w.titlebar.y,
		}
		return 0
	case win.WM_POINTERLEAVE:
		w := handle2win[hwnd]
		if w == nil { return 0 }
		pointerid := u32(wparam & 0xffff)
		for i in 0..<len(w.pointers) {
			if w.pointers[i].id == pointerid && w.pointers[i].type != .Mouse {
				unordered_remove(&w.pointers, i)
				w.pointer = &w.pointers[0] // TODO [0] is not sure to be the primary poitner
				break
			}
		}
		assert(len(w.pointers) >= 1)
		return 0
	case win.WM_POINTERWHEEL, win.WM_POINTERHWHEEL:
		w := handle2win[hwnd]
		if w == nil { return 0 }
		pointerid := u32(wparam & 0xffff)
		delta := i16(wparam>>16)
		for &pointer in w.pointers {
			if pointer.id == pointerid {
				pointer.wheel[0 if msg == win.WM_POINTERWHEEL else 1] += f32(delta)
			}
		}
	 	return 0
	case:
		// fmt.printfln("unhandled message 0x%x %d %d", msg, wparam, lparam)
		return win.DefWindowProcW(hwnd, msg, wparam, lparam)
	}
}

get_current_theme :: proc() -> Theme {
    value, size: u32 = 0, size_of(u32)
    result := win.RegGetValueW(
        win.HKEY_CURRENT_USER,
        win.L("SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize"),
        win.L("AppsUseLightTheme"),
        win.RRF_RT_REG_DWORD,
        nil,
        &value,
        &size
    )
    
    if u32(result) != win.ERROR_SUCCESS {
        return .Light
    }
    
    return .Dark if value == 0 else .Light
}

@private set_titlebar_theme :: proc(w: ^Window, theme: Theme) {
	val: win.BOOL = true if w.theme == .Dark else false
	win.DwmSetWindowAttribute(
		w.os_handle,
		u32(win.DWMWINDOWATTRIBUTE.DWMWA_USE_IMMERSIVE_DARK_MODE),
		&val,
		size_of(win.BOOL)
	)
}

import "core:fmt"
run :: proc() {
	for {
		msg: win.MSG
		// ret := win.GetMessageW(&msg, nil, 0, 0)
		// win.DispatchMessageW(&msg)
		for win.PeekMessageW(&msg, nil, 0, 0, win.PM_REMOVE) {
            if msg.message == win.WM_QUIT { return }
            win.DispatchMessageW(&msg)
        }

		for _, w in handle2win {
		 	render(w)
			for &p in w.pointers { p.wheel = 0 }
		}
		win.DwmFlush()
		for _, w in handle2win {
			win.SwapBuffers(w.device_context)
		}
	}
}

set_position :: proc(w: ^Window, pos: [2]f32) {
	win.SetWindowPos(w.os_handle, nil, i32(pos.x), i32(pos.y), 0, 0, win.SWP_NOSIZE | win.SWP_NOZORDER)
}

set_size :: proc(w: ^Window, size: [2]f32) {
	win.SetWindowPos(w.os_handle, nil, 0, 0, i32(size.x), i32(size.y), win.SWP_NOMOVE | win.SWP_NOZORDER)
}

set_title :: proc(w: ^Window, title: string) {
	utf16title := win.utf8_to_utf16(title, context.allocator)
	defer delete(utf16title)
	win.SetWindowTextW(w.os_handle, raw_data(utf16title))
}
