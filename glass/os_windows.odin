package glass
next_input_event_is_fake := false

import "base:runtime"
import "core:unicode/utf16"
import "core:thread"

import win "core:sys/windows"
import gl "vendor:OpenGL"

@private _Window :: struct {
	os_handle: win.HWND,
	gl_context: win.HGLRC,
	device_context: win.HDC,

	resize_mode: bool,
	hittest: int, // result of the last WM_NCHITTEST

	move_mode: bool,
	// used during move_mode; difference between the pointer and the window's
	// top-left corner when the move started
	move_delta: [2]i32,
}

@private handle2win: map[win.HWND]^Window

@private window_class: win.ATOM

@private wgl_bootstrap :: proc() {
	instance := win.HINSTANCE(win.GetModuleHandleW(nil))
	assert(instance != nil, "Failed to fetch current instance")
	icon := win.LoadIconW(instance, transmute(cstring16)uintptr(1))

	cls := win.WNDCLASSEXW {
		cbSize        = size_of(win.WNDCLASSEXW),
		hInstance     = instance,
		lpfnWndProc   = win_proc,
		lpszClassName = "window",
		hCursor       = win.LoadCursorA(nil, win.IDC_ARROW),
		hIcon         = icon,
		hIconSm       = icon,
	}
	window_class = win.RegisterClassExW(&cls)
	assert(window_class != 0, "Class creation failed")

	fake_window := win.CreateWindowW("window", win.L("fake"), 0, 0, 0, 1, 1, nil, nil, instance, nil)
	defer {
		ok := win.DestroyWindow(fake_window)
		assert(ok == true)
	}

	fake_dc := win.GetDC(fake_window)
	defer win.ReleaseDC(fake_window, fake_dc)

	pfd := win.PIXELFORMATDESCRIPTOR{
		nSize = size_of(win.PIXELFORMATDESCRIPTOR),
		nVersion = 1,
		dwFlags = win.PFD_DRAW_TO_WINDOW | win.PFD_SUPPORT_OPENGL | win.PFD_DOUBLEBUFFER,
		iPixelType = win.PFD_TYPE_RGBA,
		cColorBits = 32,
		cAlphaBits = 8,
		cDepthBits = 24
	}

	pixel_format := win.ChoosePixelFormat(fake_dc, &pfd)
	ok := win.SetPixelFormat(fake_dc, pixel_format, &pfd)
	assert(ok == true, "Failed to set the pixel format")

	fake_gl := win.wglCreateContext(fake_dc)
	defer {
		ok := win.wglDeleteContext(fake_gl)
		assert(ok == true)
	}

	ok = win.wglMakeCurrent(fake_dc, fake_gl)
	assert(ok == true)
	defer {
		ok := win.wglMakeCurrent(fake_dc, nil)
		assert(ok == true)
	}

	win.gl_set_proc_address(&win.wglChoosePixelFormatARB, "wglChoosePixelFormatARB")
	win.gl_set_proc_address(&win.wglCreateContextAttribsARB, "wglCreateContextAttribsARB")
	win.gl_set_proc_address(&win.wglSwapIntervalEXT, "wglSwapIntervalEXT")
}

@private bootstrap_worker: ^thread.Thread

@init
start_bootstrap_worker :: proc "contextless" () {
	context = runtime.default_context()
	bootstrap_worker = thread.create_and_start(wgl_bootstrap)
	thread.join(bootstrap_worker)
	bootstrap_worker = nil
}

@private _create_window :: proc (w: ^Window, title: string, width, height: f32) {
	win.SetProcessDpiAwarenessContext(win.DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2)
	win.EnableMouseInPointer(true)

	if bootstrap_worker != nil do thread.join(bootstrap_worker)
	assert(window_class != 0)

	// HACK: Some events are sent before window creation is finished. That's
	// why curr_window is set before calling win.CreateWindow
	curr_window = w

	tmp: [1024]u16
	w_title := win.utf8_to_wstring_buf(tmp[:], title)
	w.os_handle = win.CreateWindowW(
		lpClassName = "window",
		lpWindowName = w_title,
		dwStyle = win.WS_OVERLAPPEDWINDOW | win.WS_VISIBLE | win.CS_OWNDC,
		X = win.CW_USEDEFAULT,
		Y = win.CW_USEDEFAULT, 
		nWidth = i32(width),
		nHeight = i32(height),
		hWndParent = nil,
		hMenu = nil,
		hInstance = win.HINSTANCE(win.GetModuleHandleW(nil)),
		lpParam = nil,
	)
	assert(w.os_handle != nil, "Window creation Failed")
	w.device_context = win.GetDC(w.os_handle)
	handle2win[w.os_handle] = w

	// HACK: during creation WM_WINDOWNPROCCHANGED is called, but GetWindowRect
	// does not return proper values. So we call it manually once after window
	// creation.
	update_window_size(w)
	dpi := win.GetDpiForWindow(w.os_handle)
	w.scale = f32(dpi)/96
	w.theme = get_current_theme()
	set_titlebar_theme(w, w.theme)

	attribs := [?]i32{
		win.WGL_DRAW_TO_WINDOW_ARB, 1,
		win.WGL_SUPPORT_OPENGL_ARB, 1,
		// win.WGL_ACCELERATION_ARB,   win.WGL_FULL_ACCELERATION_ARB,

		win.WGL_DOUBLE_BUFFER_ARB,  1,
		win.WGL_PIXEL_TYPE_ARB,     win.WGL_TYPE_RGBA_ARB,
		win.WGL_COLOR_BITS_ARB,     24,
		win.WGL_ALPHA_BITS_ARB,     8,
		win.WGL_DEPTH_BITS_ARB,     depth_bits,
		win.WGL_STENCIL_BITS_ARB,   stencil_bits,
		win.WGL_FRAMEBUFFER_SRGB_CAPABLE_ARB, 1,

		// win.WGL_SAMPLES_ARB,        4,
		// win.WGL_SAMPLE_BUFFERS_ARB, 1,

		win.WGL_SAMPLES_ARB,        0,
		win.WGL_SAMPLE_BUFFERS_ARB, 0,

		0, // End
	}

	pixel_format: i32
	num_formats: win.DWORD

	ok := win.wglChoosePixelFormatARB(w.device_context, &attribs[0], nil, 1, &pixel_format, &num_formats)

	assert(pixel_format != 0, "Failed to find a suitable pixel format")
	pfd: win.PIXELFORMATDESCRIPTOR

	ok = win.SetPixelFormat(w.device_context, pixel_format, &pfd)
	assert(ok == true, "Failed to set the pixel format")

	context_attribs : []i32 = {
        win.WGL_CONTEXT_MAJOR_VERSION_ARB, 4,
        win.WGL_CONTEXT_MINOR_VERSION_ARB, 1,
        win.WGL_CONTEXT_PROFILE_MASK_ARB, win.WGL_CONTEXT_CORE_PROFILE_BIT_ARB,
        // win.WGL_CONTEXT_FLAGS_ARB, win.WGL_CONTEXT_DEBUG_BIT_ARB,
        0
    }
	w.gl_context = win.wglCreateContextAttribsARB(w.device_context, nil, &context_attribs[0])
	win.wglMakeCurrent(w.device_context, w.gl_context)
	gl.load_up_to(4, 1, win.gl_set_proc_address)
	win.wglSwapIntervalEXT(1) // TODO this or DWMFlus?!
	// win.wglSwapIntervalEXT(0)

	if w.setup != nil {
		w.setup()
	}
}

@private
win_proc :: proc "stdcall" (hwnd: win.HWND, msg: win.UINT, wparam: win.WPARAM, lparam: win.LPARAM) -> win.LRESULT {
	context = runtime.default_context()

	// begin := time.now()
	// fmt.printfln("CALLED {} %d %d", win.msg(msg), wparam, lparam)
	// defer if time.since(begin) > 200 * time.Microsecond { fmt.println(win.msg(msg), "took", time.since(asd)) }

	switch(msg) {
	/* Here's how resizing windows in windows is supposed to work:
	   1) The OS? sends NC_POINTERDOWN message.
	   2) DefWindowProc consumes it and turns it into WM_SYSCOMMAND message
	      with SC_SIZE parameter to the queue.
	   3) DefWindowProc consumes it and begins a blocking loop.
	   4) This blocking loop waits for WM_MOUSEMOVE or whatever and calls
	      SetWindowPos, then it calls this win_proc with WM_PAINT (if the window
	      got bigger), WM_WINDOWPOSCHANGED, etc.

	   This means we don't get to render at the compositor's refresh rate -
	   only when the mouse moves. This sucks! SDL gets around this by making a
	   timer, but windows timers have a min interval of 10ms. Instead we
	   implement our own moving/resizing code. I was very surprised to learn
	   this is not the window manager's job. Every application takes care of
	   itself!
	   */

	case win.WM_SYSCOMMAND:
		w := handle2win[hwnd] or_else curr_window
		if wparam&0xFFF0 == win.SC_SIZE {
			w.resize_mode = true
			win.SetCapture(w.os_handle)
			return 0
		}
		if wparam&0xFFF0 == win.SC_MOVE {
			w.move_mode = true
			win.SetCapture(w.os_handle)
			return 0
		}
		return win.DefWindowProcW(hwnd, msg, wparam, lparam)

	case win.WM_NCPOINTERDOWN:
		w := handle2win[hwnd] or_else curr_window
		x, y := win.GET_X_LPARAM(lparam), win.GET_Y_LPARAM(lparam)
		r: win.RECT
		win.GetWindowRect(w.os_handle, &r)
		w.move_delta = [2]i32{r.left-x, r.top-y}
		return win.DefWindowProcW(hwnd, msg, wparam, lparam)

	case win.WM_NCHITTEST:
		w := handle2win[hwnd] or_else curr_window
		w.hittest = win.DefWindowProcW(hwnd, msg, wparam, lparam)
		return w.hittest

	case win.WM_NCPOINTERUP:
		w := handle2win[hwnd] or_else curr_window
		if w.resize_mode || w.move_mode {
			win.ReleaseCapture()
			w.resize_mode = false
			w.move_mode = false
			return 0
		}
		return win.DefWindowProcW(hwnd, msg, wparam, lparam)

	case win.WM_NCPOINTERUPDATE:
		w := handle2win[hwnd] or_else curr_window
		x, y := win.GET_X_LPARAM(lparam), win.GET_Y_LPARAM(lparam)
		if w.resize_mode {
			r: win.RECT
			win.GetWindowRect(w.os_handle, &r)
			flags: u32 = win.SWP_NOZORDER | win.SWP_NOACTIVATE | win.SWP_NOOWNERZORDER | win.SWP_NOSENDCHANGING | win.SWP_NOREDRAW
			if w.hittest == win.HTBOTTOM {
				win.SetWindowPos(w.os_handle, nil, r.left, r.top, r.right-r.left, y-r.top, flags)
			}
			if w.hittest == win.HTRIGHT {
				win.SetWindowPos(w.os_handle, nil, r.left, r.top, x-r.left, r.bottom-r.top, flags)
			}
			if w.hittest == win.HTBOTTOMRIGHT {
				win.SetWindowPos(w.os_handle, nil, r.left, r.top, x-r.left, y-r.top, flags)
			}
			if w.hittest == win.HTBOTTOMLEFT {
				win.SetWindowPos(w.os_handle, nil, x, r.top, r.right-x, y-r.top, flags)
			}
			if w.hittest == win.HTLEFT {
				win.SetWindowPos(w.os_handle, nil, x, r.top, r.right-x, r.bottom-r.top, flags)
			}
			if w.hittest == win.HTTOP {
				win.SetWindowPos(w.os_handle, nil, r.left, y, r.right-r.left, r.bottom-y, flags)
			}
			if w.hittest == win.HTTOPLEFT {
				win.SetWindowPos(w.os_handle, nil, x, y, r.right-x, r.bottom-y, flags)
			}
			if w.hittest == win.HTTOPRIGHT {
				win.SetWindowPos(w.os_handle, nil, r.left, y, x-r.left, r.bottom-y, flags)
			}
		} else if w.move_mode {
			flags: u32 = win.SWP_NOSIZE | win.SWP_NOZORDER | win.SWP_NOACTIVATE | win.SWP_NOOWNERZORDER | win.SWP_NOSENDCHANGING | win.SWP_NOREDRAW
			win.SetWindowPos(w.os_handle, nil, x+w.move_delta.x, y+w.move_delta.y, 0, 0, flags)
		}

		return 0

	case win.WM_WINDOWPOSCHANGED:
		w := handle2win[hwnd] or_else curr_window
		update_window_size(w)
		return 0

	case win.WM_DPICHANGED:
		w := handle2win[hwnd] or_else curr_window
		w.scale = f32(win.LOWORD(wparam))/96
		return 0
	case win.WM_KEYDOWN, win.WM_KEYUP, win.WM_SYSKEYDOWN, win.WM_SYSKEYUP:
		// Although we receive a DOWN event when the windows key is pressed, we
		// don't get the matching UP event. To fix that we have to register
		// hooks, hotkeys or other shenanigans.
		// if wparam == win.VK_LWIN { return 0 }
		w := handle2win[hwnd] or_else curr_window

		down := msg == win.WM_KEYDOWN || msg == win.WM_SYSKEYDOWN
		scancode := u32((lparam >> 16) & 0xff)
		vk := win.MapVirtualKeyW(scancode, win.MAPVK_VSC_TO_VK_EX)
		w.key_down[Key(auto_cast vk)] = down

		if w.on_text_event == nil { return 0 }

		ch: rune
		if down {
			state: [256]win.BYTE
			win.GetKeyboardState(&state[0])
			buf: [4]u16
			// 1<<2 = "don't change keyboard state" (Win10 1607+)
			n := win.ToUnicode(u32(wparam), scancode, &state[0], &buf[0], len(buf), 1<<2)
			switch {
			case n == 1: ch = rune(buf[0])
			case n == 2: ch = utf16.decode_surrogate_pair(rune(buf[0]), rune(buf[1]))
				// n == 0: no character (F-keys, arrows, Shift…); n == -1: dead key
			}
		}

		w.on_text_event(Text_Event{
			language_rune = ch,
			simple_key    = Key(auto_cast vk),
			is_repeat     = (lparam >> 30) & 1 == 1,
			down          = down,
		})

		return 0

	case win.WM_SETFOCUS:
		w := handle2win[hwnd]
		if w != nil { w.focused = true }
		return 0
	case win.WM_KILLFOCUS:
		w := handle2win[hwnd] or_else curr_window
		w.focused = false
		for &k in w.key_down { k = false }
		return 0
	case win.WM_SETTINGCHANGE:
		if lparam == 0 { return 0 }
		w := handle2win[hwnd] or_else curr_window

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
		w := handle2win[hwnd] or_else curr_window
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
		old_pos := p.pos
		p.pos = [2]f32{
			f32(win.GET_X_LPARAM(lparam)) - w.position.x,
			f32(win.GET_Y_LPARAM(lparam)) - w.position.y - w.titlebar.y,
		}
		if next_input_event_is_fake {
			next_input_event_is_fake = false
		} else {
			p.dpos = p.pos - old_pos
			if w.cursor_mode == .Captured {
				next_input_event_is_fake = true
				set_cursor(w.position + w.size / 2)
			}
		}
		return 0
	case win.WM_POINTERLEAVE:
		w := handle2win[hwnd] or_else curr_window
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
		w := handle2win[hwnd] or_else curr_window
		pointerid := u32(wparam & 0xffff)
		vertical := msg == win.WM_POINTERWHEEL
		action: win.UINT = win.SPI_GETWHEELSCROLLLINES if vertical else win.SPI_GETWHEELSCROLLCHARS
		units: win.UINT = 3
		if !win.SystemParametersInfoW(action, 0, &units, 0) do units = 3
		// Glass exposes pixels and lines only; use three lines for page scrolling.
		if units == win.WHEEL_PAGESCROLL do units = 3
		// Keep fractional wheel ticks, including high-resolution touchpad input.
		delta := f32(win.GET_WHEEL_DELTA_WPARAM(wparam)) / f32(win.WHEEL_DELTA)
		// Windows horizontal wheel deltas are positive toward the right.
		if !vertical do delta = -delta
		p := w.pointer // A wheel event can arrive before the first pointer update.
		for &pointer in w.pointers {
			if pointer.id == pointerid {
				p = &pointer
				break
			}
		}
		p.scroll_lines[1 if vertical else 0] += delta * f32(units)
		return 0

	case win.WM_CLOSE: // User requested to close window
		w := handle2win[hwnd] or_else curr_window
		if w.on_close != nil {
			curr_window = w
			w.on_close()
			return 0
		}
		return win.DefWindowProcW(hwnd, msg, wparam, lparam)
	case win.WM_DESTROY:
		w := handle2win[hwnd] or_else curr_window
		free(w)
		delete_key(&handle2win, hwnd)
		return win.DefWindowProcW(hwnd, msg, wparam, lparam)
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

@private update_window_size :: proc(w: ^Window) {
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
	//win.ClipCursor(&wrect)
	//win.ShowCursor(false)
}

run :: proc() {
	for {
		msg: win.MSG
		for win.PeekMessageW(&msg, nil, 0, 0, win.PM_REMOVE) {
			if msg.message == win.WM_QUIT { return }
			win.DispatchMessageW(&msg)
		}
		if len(handle2win) == 0 { break }

		any_rendered := false
		for _, w in handle2win {
			curr_window = w
			win.wglMakeCurrent(w.device_context, w.gl_context)
			gl.Viewport(0, 0, i32(w.size.x), i32(w.size.y))
			if render() {
				win.SwapBuffers(w.device_context)
				any_rendered = true
			}
		}

		// No window drew anything, so nothing is pacing this loop. Sleep until a message
		// arrives or a short tick passes instead of spinning. The tick is what lets a window
		// redraw on its own schedule (a blinking cursor, an animation) without a timer API.
		if !any_rendered {
			win.MsgWaitForMultipleObjects(0, nil, false, 50, win.QS_ALLINPUT)
		}

		// win.DwmFlush()
		// for _, w in handle2win { win.SwapBuffers(w.device_context) }
	}
}

set_position :: proc(w: ^Window, pos: [2]f32) {
	win.SetWindowPos(w.os_handle, nil, i32(pos.x), i32(pos.y), 0, 0, win.SWP_NOSIZE | win.SWP_NOZORDER)
}

set_size :: proc(w: ^Window, size: [2]f32) {
	off := w.outer_size - w.size
	win.SetWindowPos(w.os_handle, nil, 0, 0, i32(size.x + off.x), i32(size.y + off.y), win.SWP_NOMOVE | win.SWP_NOZORDER)
}

set_title :: proc(w: ^Window, title: string) {
	buf: [1024]u16
	wtitle := win.utf8_to_wstring_buf(buf[:], title)
	win.SetWindowTextW(w.os_handle, wtitle)
}

hide_cursor :: proc() { win.ShowCursor(false) }
show_cursor :: proc() { win.ShowCursor(true) }
set_cursor :: proc(pos: [2]f32) { win.SetCursorPos(i32(pos.x), i32(pos.y)) }
close_window :: proc(w: ^Window) { win.DestroyWindow(w.os_handle) }
