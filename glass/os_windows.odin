package glass
next_input_event_is_fake := false

import "base:runtime"
import "core:unicode/utf16"
import "core:thread"
import "core:time"

import win "core:sys/windows"
import gl "vendor:OpenGL"

foreign import user32 "system:User32.lib"
@(default_calling_convention="system")
foreign user32 {
	GetDoubleClickTime :: proc() -> u32 ---
}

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

	high_surrogate: u16, // first half of a WM_CHAR pair
}

// Virtual key codes to Keys, .none where glass has no name for the key. The
// side-agnostic codes count as the left key.
@(private="file")
vk_to_key := [256]Key{
	8 = .backspace, 9 = .tab, 13 = .enter, 20 = .capslock, 27 = .escape, 32 = .space,
	16 = .left_shift, 17 = .left_control, 18 = .left_alt, 91 = .left_super, 92 = .right_super,
	160 = .left_shift, 161 = .right_shift, 162 = .left_control, 163 = .right_control,
	164 = .left_alt, 165 = .right_alt,
	33 = .page_up, 34 = .page_down, 35 = .end, 36 = .home,
	37 = .arrow_left, 38 = .arrow_up, 39 = .arrow_right, 40 = .arrow_down, 45 = .insert, 46 = .delete,
	48 = .num0, 49 = .num1, 50 = .num2, 51 = .num3, 52 = .num4,
	53 = .num5, 54 = .num6, 55 = .num7, 56 = .num8, 57 = .num9,
	65 = .A, 66 = .B, 67 = .C, 68 = .D, 69 = .E, 70 = .F, 71 = .G, 72 = .H, 73 = .I,
	74 = .J, 75 = .K, 76 = .L, 77 = .M, 78 = .N, 79 = .O, 80 = .P, 81 = .Q, 82 = .R,
	83 = .S, 84 = .T, 85 = .U, 86 = .V, 87 = .W, 88 = .X, 89 = .Y, 90 = .Z,
	112 = .f1, 113 = .f2, 114 = .f3, 115 = .f4, 116 = .f5, 117 = .f6,
	118 = .f7, 119 = .f8, 120 = .f9, 121 = .f10, 122 = .f11, 123 = .f12,
	186 = .semicolon, 187 = .equals, 188 = .comma, 189 = .minus, 190 = .dot,
	191 = .forward_slash, 192 = .apostrophe, 219 = .left_bracket, 220 = .back_slash,
	221 = .right_bracket, 222 = .quote,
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

@private _create_window :: proc (w: ^Window) {
	title, width, height := w.options.title, w.options.size.x, w.options.size.y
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
		nWidth = i32(width) if width > 0 else win.CW_USEDEFAULT,
		nHeight = i32(height) if height > 0 else win.CW_USEDEFAULT,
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
		win.WGL_DEPTH_BITS_ARB,     w.options.depth_bits,
		win.WGL_STENCIL_BITS_ARB,   w.options.stencil_bits,
		win.WGL_FRAMEBUFFER_SRGB_CAPABLE_ARB, 1,

		win.WGL_SAMPLES_ARB,        w.options.msaa_samples,
		win.WGL_SAMPLE_BUFFERS_ARB, 1 if w.options.msaa_samples > 0 else 0,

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
		// Parts of the client area can stand in for the title bar. Saying
		// so here gets all of its behaviour: dragging, snapping, double
		// click to maximize.
		if w.hittest == win.HTCLIENT && w.hit_test != nil {
			pt := win.POINT{win.GET_X_LPARAM(lparam), win.GET_Y_LPARAM(lparam)}
			win.ScreenToClient(hwnd, &pt)
			curr_window = w
			context = w.odin_context
			if w.hit_test({f32(pt.x), f32(pt.y)}) == .Caption { w.hittest = win.HTCAPTION }
		}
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
		w.frame_wanted = true
		return 0

	case win.WM_PAINT:
		// Something uncovered the window; DefWindowProc validates it.
		if w := handle2win[hwnd]; w != nil { w.frame_wanted = true }
		return win.DefWindowProcW(hwnd, msg, wparam, lparam)

	case win.WM_DPICHANGED:
		w := handle2win[hwnd] or_else curr_window
		w.scale = f32(win.LOWORD(wparam))/96
		w.frame_wanted = true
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
		// GetKeyState already counts the key this message is about.
		push_event(w, {kind = .Key_Down if down else .Key_Up, key = vk_to_key[u8(vk)], repeat = down && (lparam >> 30) & 1 == 1, modifiers = current_modifiers()})
		// Alt combinations still have to reach DefWindowProc for Alt+F4 and the system menu.
		if msg == win.WM_SYSKEYDOWN || msg == win.WM_SYSKEYUP { return win.DefWindowProcW(hwnd, msg, wparam, lparam) }
		return 0

	case win.WM_CHAR:
		// What the keys typed, from TranslateMessage: the layout, dead keys
		// and input methods have all been applied. UTF-16, one unit at a time.
		w := handle2win[hwnd] or_else curr_window
		unit := u16(wparam)
		ch := rune(unit)
		switch {
		case unit >= 0xD800 && unit < 0xDC00:
			w.high_surrogate = unit
			return 0
		case unit >= 0xDC00 && unit < 0xE000:
			ch = utf16.decode_surrogate_pair(rune(w.high_surrogate), rune(unit))
		}
		w.high_surrogate = 0
		// Control characters (Ctrl+A is 1, Enter is 13) are keys, not text.
		if ch >= 32 && ch != 0x7f { push_event(w, {kind = .Text, char = ch, modifiers = current_modifiers()}) }
		return 0

	case win.WM_SETCURSOR:
		// Without this, Windows puts the class cursor (the arrow) back on
		// every mouse move.
		w := handle2win[hwnd] or_else curr_window
		if win.LOWORD(lparam) == win.HTCLIENT {
			_apply_cursor(w)
			return 1
		}
		return win.DefWindowProcW(hwnd, msg, wparam, lparam)

	case win.WM_SETFOCUS:
		w := handle2win[hwnd]
		if w != nil { w.focused = true; w.frame_wanted = true }
		return 0
	case win.WM_KILLFOCUS:
		w := handle2win[hwnd] or_else curr_window
		w.focused = false
		// Keys let go while another window has focus never send their key up here.
		w.key_down = {}
		w.modifiers = {}
		w.frame_wanted = true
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
			w.frame_wanted = true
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

		pos := [2]f32{
			f32(win.GET_X_LPARAM(lparam)) - w.position.x,
			f32(win.GET_Y_LPARAM(lparam)) - w.position.y - w.titlebar.y,
		}
		now_down := [3]bool{
			((wparam >> 16) & 0x10) != 0,
			((wparam >> 16) & 0x20) != 0,
			((wparam >> 16) & 0x40) != 0,
		}
		mods := current_modifiers()
		if next_input_event_is_fake {
			// Our own recentering of a locked pointer: where it is now, but not movement.
			next_input_event_is_fake = false
			p.pos = pos
		} else {
			if pos != p.pos { push_event(w, {kind = .Pointer_Move, pos = pos, modifiers = mods, delta = pos - p.pos}, p) }
			if w.pointer_locked {
				next_input_event_is_fake = true
				_set_pointer_position(w, w.size / 2)
			}
		}
		for b in 0..<3 {
			if now_down[b] == p.buttons[b] { continue }
			if now_down[b] {
				clicks := 1
				if b == 0 && p == w.pointer {
					// The user's double click speed and tolerance, from Mouse settings.
					clicks = count_click(w, pos, time.Duration(GetDoubleClickTime()) * time.Millisecond, f32(win.GetSystemMetrics(win.SM_CXDOUBLECLK)))
				}
				push_event(w, {kind = .Pointer_Down, pos = pos, modifiers = mods, button = b, clicks = clicks}, p)
			} else {
				push_event(w, {kind = .Pointer_Up, pos = pos, modifiers = mods, button = b}, p)
			}
		}
		w.frame_wanted = true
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
		lines: [2]f32
		lines[1 if vertical else 0] = delta * f32(units)
		push_event(w, {kind = .Scroll, pos = p.pos, modifiers = current_modifiers(), scroll_lines = lines}, p)
		return 0

	case win.WM_CLOSE: // User requested to close window
		w := handle2win[hwnd] or_else curr_window
		if w.on_close != nil {
			curr_window = w
			context = w.odin_context
			if !w.on_close() { return 0 }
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

// GetKeyState is the state as of the message being handled, not of right now.
@(private)
current_modifiers :: proc "contextless" () -> (mods: Modifiers) {
	if win.GetKeyState(win.VK_SHIFT) < 0   { mods += {.Shift} }
	if win.GetKeyState(win.VK_CONTROL) < 0 { mods += {.Control} }
	if win.GetKeyState(win.VK_MENU) < 0    { mods += {.Alt} }
	if win.GetKeyState(win.VK_LWIN) < 0 || win.GetKeyState(win.VK_RWIN) < 0 { mods += {.Super} }
	return
}

@(private)
_run :: proc() {
	for {
		msg: win.MSG
		for win.PeekMessageW(&msg, nil, 0, 0, win.PM_REMOVE) {
			if msg.message == win.WM_QUIT { return }
			win.TranslateMessage(&msg) // turns key presses into WM_CHAR
			win.DispatchMessageW(&msg)
		}
		if len(handle2win) == 0 { break }

		// Render the windows that have something new: input (the messages
		// above set frame_wanted), a request_frame, or a timer that came due.
		presented := false
		now := time.now()
		for _, w in handle2win {
			if w.wake_at != {} && time.diff(now, w.wake_at) <= 0 {
				w.wake_at = {}
				w.frame_wanted = true
			}
			if !w.frame_wanted { continue }
			curr_window = w
			win.wglMakeCurrent(w.device_context, w.gl_context)
			gl.Viewport(0, 0, i32(w.size.x), i32(w.size.y))
			if render() {
				win.SwapBuffers(w.device_context) // waits for the display: this is what paces animation
				presented = true
			}
		}

		// Then sleep until there is a reason to go around again.
		timeout: win.DWORD = win.INFINITE
		now = time.now()
		for _, w in handle2win {
			if w.frame_wanted {
				// Asked for during the render. If nothing was presented,
				// nothing waited for the display either, so do not spin.
				timeout = 0 if presented else 1
				break
			}
			if w.wake_at != {} {
				ms := time.duration_milliseconds(time.diff(now, w.wake_at))
				timeout = min(timeout, win.DWORD(max(ms, 0) + 1))
			}
		}
		if timeout > 0 {
			win.MsgWaitForMultipleObjects(0, nil, false, timeout, win.QS_ALLINPUT)
		}
	}
}

// The loop looks at frame_wanted and wake_at itself; there is nothing to poke.
@(private) _wake    :: proc "contextless" (w: ^Window) {}
@(private) _wake_at :: proc(w: ^Window, after_seconds: f32) {}

@(private)
_set_position :: proc(w: ^Window, pos: [2]f32) {
	win.SetWindowPos(w.os_handle, nil, i32(pos.x), i32(pos.y), 0, 0, win.SWP_NOSIZE | win.SWP_NOZORDER)
}

@(private)
_set_size :: proc(w: ^Window, size: [2]f32) {
	off := w.outer_size - w.size
	win.SetWindowPos(w.os_handle, nil, 0, 0, i32(size.x + off.x), i32(size.y + off.y), win.SWP_NOMOVE | win.SWP_NOZORDER)
}

@(private)
_set_title :: proc(w: ^Window, title: string) {
	buf: [1024]u16
	wtitle := win.utf8_to_wstring_buf(buf[:], title)
	win.SetWindowTextW(w.os_handle, wtitle)
}

@(private)
_close_window :: proc(w: ^Window) { win.DestroyWindow(w.os_handle) }

@(private)
_set_pointer_position :: proc(w: ^Window, pos: [2]f32) {
	pt := win.POINT{i32(pos.x), i32(pos.y)}
	win.ClientToScreen(w.os_handle, &pt)
	win.SetCursorPos(pt.x, pt.y)
}

// TrackPopupMenu runs its own message loop and comes back with the choice.
@(private)
_popup_menu :: proc(w: ^Window, items: []string, pos: [2]f32) {
	menu := win.CreatePopupMenu()
	if menu == nil { return }
	defer win.DestroyMenu(menu)
	for title, i in items {
		if title == "" {
			win.AppendMenuW(menu, win.MF_SEPARATOR, 0, nil)
			continue
		}
		win.AppendMenuW(menu, win.MF_STRING, uintptr(i + 1), win.utf8_to_wstring(title, context.temp_allocator))
	}
	pt := win.POINT{i32(pos.x), i32(pos.y)}
	win.ClientToScreen(w.os_handle, &pt)
	// The menu swallows the button release that would have cleared these.
	w.pointer.buttons = {}
	choice := win.TrackPopupMenu(menu, win.TPM_RETURNCMD | win.TPM_RIGHTBUTTON, pt.x, pt.y, 0, w.os_handle, nil)
	if choice != 0 {
		w.menu_choice = int(choice) - 1
		w.frame_wanted = true
	}
}

@(private)
_apply_cursor :: proc(w: ^Window) {
	name: cstring
	switch w.cursor {
	case .Arrow:             name = win.IDC_ARROW
	case .IBeam:             name = win.IDC_IBEAM
	case .Pointing_Hand:     name = win.IDC_HAND
	case .Crosshair:         name = win.IDC_CROSS
	case .Grab, .Grabbing:   name = win.IDC_SIZEALL // Windows has no stock hand for dragging
	case .Not_Allowed:       name = win.IDC_NO
	case .Resize_Horizontal: name = win.IDC_SIZEWE
	case .Resize_Vertical:   name = win.IDC_SIZENS
	case .Resize_NWSE:       name = win.IDC_SIZENWSE
	case .Resize_NESW:       name = win.IDC_SIZENESW
	case .Hidden:
	}
	if w.cursor == .Hidden || w.pointer_locked {
		win.SetCursor(nil)
	} else {
		win.SetCursor(win.LoadCursorA(nil, name))
	}
}

@(private)
_clipboard_set :: proc(text: string) {
	if !win.OpenClipboard(nil) { return }
	defer win.CloseClipboard()
	win.EmptyClipboard()
	wide := win.utf8_to_utf16(text, context.temp_allocator)
	mem := win.GlobalAlloc(win.GMEM_MOVEABLE, uint((len(wide) + 1) * 2))
	if mem == nil { return }
	dst := cast([^]u16)win.GlobalLock(win.HGLOBAL(mem))
	copy(dst[:len(wide)], wide)
	dst[len(wide)] = 0
	win.GlobalUnlock(win.HGLOBAL(mem))
	win.SetClipboardData(win.CF_UNICODETEXT, win.HANDLE(mem))
}

@(private)
_clipboard_get :: proc(allocator: runtime.Allocator) -> string {
	if !win.OpenClipboard(nil) { return "" }
	defer win.CloseClipboard()
	h := win.GetClipboardData(win.CF_UNICODETEXT)
	if h == nil { return "" }
	src := cast(win.wstring)win.GlobalLock(win.HGLOBAL(h))
	if src == nil { return "" }
	defer win.GlobalUnlock(win.HGLOBAL(h))
	text, _ := win.wstring_to_utf8(src, -1, allocator)
	return text
}
