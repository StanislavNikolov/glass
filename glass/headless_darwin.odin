package glass

/*
Headless windows, for tests and CI: no NSApplication, no NSWindow, no Dock
icon, nothing on screen and no focus taken. The app draws into an offscreen
framebuffer on its own CGL context, so screenshots (glReadPixels) still see
every pixel, and glass runs frames from a plain loop instead of AppKit's.

Turned on by Window_Options.headless or the GLASS_HEADLESS=1 environment
variable, so any glass app can be run headless without changing its code.

	GLASS_HEADLESS=1         on
	GLASS_HEADLESS_SCALE=2   pixels per point (default 1; 2 matches a Retina screen)
	GLASS_HEADLESS_FPS=60    the refresh rate frames are paced to (default 60;
	                         0 runs them back to back, as fast as they go)

Nothing reports input: the app drives itself (frost's FROST_SCRIPT does).
The loop runs the main run loop between frames, as AppKit's would, so work
put on the main queue (a dispatch source reading a pipe, say) still happens.
The clipboard is private to the process, so a test never touches the user's.
*/

import "core:dynlib"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:sys/posix"
import "core:time"
import cf "core:sys/darwin/CoreFoundation"
import "base:runtime"
import gl "vendor:OpenGL"

@(private) headless: bool
@(private) headless_windows: [dynamic]^Window
@(private) headless_clipboard: string
@(private) headless_cgl: struct {
	ChoosePixelFormat:  proc "c" (attribs: [^]i32, pix: ^rawptr, npix: ^i32) -> i32,
	CreateContext:      proc "c" (pix: rawptr, share: rawptr, ctx: ^rawptr) -> i32,
	DestroyPixelFormat: proc "c" (pix: rawptr) -> i32,
	SetCurrentContext:  proc "c" (ctx: rawptr) -> i32,
}

_Headless_Window :: struct {
	cgl_context: rawptr,
	fbo, color:  u32,
	fbo_size:    [2]i32,
	closed:      bool,
	set_up:      bool,
}

@(private)
headless_env_f32 :: proc(name: string, default: f32) -> f32 {
	s := os.get_env(name, context.temp_allocator)
	if s == "" { return default }
	v, ok := strconv.parse_f32(s)
	return v if ok else default
}

// Decides once, at the first window, whether this process is headless.
@(private)
headless_wanted :: proc(options: Window_Options) -> bool {
	if options.headless { return true }
	s := os.get_env("GLASS_HEADLESS", context.temp_allocator)
	return s != "" && s != "0"
}

@(private)
headless_create_window :: proc(w: ^Window) {
	if len(headless_windows) == 0 {
		// The same lookup the windowed path does, plus the four CGL calls.
		RTLD_FIRST :: posix.RTLD_Flag_Bits(8)
		lib := dynlib.Library(posix.dlopen("/System/Library/Frameworks/OpenGL.framework/Versions/A/OpenGL", posix.RTLD_LOCAL + {.NOW, RTLD_FIRST}))
		assert(lib != nil, "glass headless: can't open OpenGL.framework")
		opengl_lib = lib
		gl.load_up_to(4, 1, auto_cast set_proc_addr)
		headless_cgl.ChoosePixelFormat  = auto_cast dynlib.symbol_address(lib, "CGLChoosePixelFormat")
		headless_cgl.CreateContext      = auto_cast dynlib.symbol_address(lib, "CGLCreateContext")
		headless_cgl.DestroyPixelFormat = auto_cast dynlib.symbol_address(lib, "CGLDestroyPixelFormat")
		headless_cgl.SetCurrentContext  = auto_cast dynlib.symbol_address(lib, "CGLSetCurrentContext")
		assert(headless_cgl.ChoosePixelFormat != nil && headless_cgl.CreateContext != nil, "glass headless: no CGL")
	}

	scale := max(headless_env_f32("GLASS_HEADLESS_SCALE", 1), 0.25)
	size := w.options.size
	if size.x <= 0 { size.x = 1280 }
	if size.y <= 0 { size.y = 720 }
	w.scale = scale
	w.size = size * scale // options.size is in points here, as in the windowed path
	w.outer_size = w.size
	w.focused = true
	fps := headless_env_f32("GLASS_HEADLESS_FPS", 60)
	w.refresh = 1 / fps if fps > 0 else 0

	attribs := [?]i32{
		73 /* kCGLPFAAccelerated */,
		99 /* kCGLPFAOpenGLProfile */, 0x4100 /* 4.1 core */,
		 8 /* kCGLPFAColorSize */, 24,
		11 /* kCGLPFAAlphaSize */, 8,
		12 /* kCGLPFADepthSize */, w.options.depth_bits,
		13 /* kCGLPFAStencilSize */, w.options.stencil_bits,
		0,
	}
	pix: rawptr
	npix: i32
	err := headless_cgl.ChoosePixelFormat(&attribs[0], &pix, &npix)
	assert(err == 0 && pix != nil, "glass headless: CGLChoosePixelFormat failed")
	err = headless_cgl.CreateContext(pix, nil, &w.cgl_context)
	headless_cgl.DestroyPixelFormat(pix)
	assert(err == 0 && w.cgl_context != nil, "glass headless: CGLCreateContext failed")
	headless_make_current(w)
	headless_resize_fbo(w)
	append(&headless_windows, w)
}

@(private)
headless_make_current :: proc(w: ^Window) {
	headless_cgl.SetCurrentContext(w.cgl_context)
	curr_window = w
	// Frost and most 2D apps never bind a framebuffer of their own, so this
	// one, bound once, takes all of their drawing.
	if w.fbo != 0 { gl.BindFramebuffer(gl.FRAMEBUFFER, w.fbo) }
}

// The offscreen "window": one RGBA8 color buffer (plus depth/stencil if
// asked for) the size of w.size in pixels.
@(private)
headless_resize_fbo :: proc(w: ^Window) {
	px := [2]i32{max(i32(w.size.x), 1), max(i32(w.size.y), 1)}
	if px == w.fbo_size && w.fbo != 0 { return }
	if w.fbo == 0 {
		gl.GenFramebuffers(1, &w.fbo)
		gl.GenRenderbuffers(1, &w.color)
	}
	gl.BindFramebuffer(gl.FRAMEBUFFER, w.fbo)
	gl.BindRenderbuffer(gl.RENDERBUFFER, w.color)
	gl.RenderbufferStorage(gl.RENDERBUFFER, gl.RGBA8, px.x, px.y)
	gl.FramebufferRenderbuffer(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.RENDERBUFFER, w.color)
	if w.options.depth_bits > 0 || w.options.stencil_bits > 0 {
		@(static) depth: u32
		if depth == 0 { gl.GenRenderbuffers(1, &depth) }
		gl.BindRenderbuffer(gl.RENDERBUFFER, depth)
		gl.RenderbufferStorage(gl.RENDERBUFFER, gl.DEPTH24_STENCIL8, px.x, px.y)
		gl.FramebufferRenderbuffer(gl.FRAMEBUFFER, gl.DEPTH_STENCIL_ATTACHMENT, gl.RENDERBUFFER, depth)
	}
	assert(gl.CheckFramebufferStatus(gl.FRAMEBUFFER) == gl.FRAMEBUFFER_COMPLETE, "glass headless: framebuffer incomplete")
	gl.ReadBuffer(gl.COLOR_ATTACHMENT0)
	w.fbo_size = px
}

// Frames run when one is wanted or a request_frame delay is due, no more
// often than GLASS_HEADLESS_FPS. Returns when every window is closed.
@(private)
headless_run :: proc() {
	for {
		// Work queued for the main thread: one item each pass, so a busy app
		// still gets it while frames keep coming.
		cf.RunLoopRunInMode(cf.kRunLoopDefaultMode, 0, true)
		open := 0
		next_tick := time.Time{}
		now := time.now()
		for w in headless_windows {
			if w.closed { continue }
			open += 1
			if !w.set_up {
				w.set_up = true
				headless_make_current(w)
				if w.setup != nil {
					context = w.odin_context
					w.setup()
				}
			}
			due := w.frame_wanted
			if w.wake_at != {} && time.diff(w.wake_at, now) >= 0 {
				w.wake_at = {}
				due = true
			}
			if due {
				// Paced like a display: a frame no sooner than one refresh after the last.
				if w.refresh > 0 {
					since := f32(time.diff(w.last_render, now)) / f32(time.Second)
					if since < w.refresh {
						time.sleep(time.Duration(f64(w.refresh - since) * 1e9))
					}
				}
				headless_make_current(w)
				if render() { gl.Flush() }
				now = time.now()
			}
			if w.frame_wanted {
				next_tick = now
			} else if w.wake_at != {} && (next_tick == {} || time.diff(w.wake_at, next_tick) > 0) {
				next_tick = w.wake_at
			}
		}
		if open == 0 { return }
		// Idle: sleep until the earliest timer, waking now and then for
		// frames wanted from another thread.
		if next_tick == {} || time.diff(now, next_tick) > 0 {
			nap := 10 * time.Millisecond
			if next_tick != {} { nap = min(nap, time.diff(now, next_tick)) }
			// Waiting in the run loop wakes for main-queue work at once. With
			// nothing in it to wait on, it returns right away: sleep instead.
			if cf.RunLoopRunInMode(cf.kRunLoopDefaultMode, f64(nap) / 1e9, true) == .Finished {
				time.sleep(nap)
			}
		}
	}
}

@(private)
headless_set_size :: proc(w: ^Window, size: [2]f32) {
	w.size = {max(size.x, 1), max(size.y, 1)}
	w.outer_size = w.size
	prev := curr_window
	headless_make_current(w)
	headless_resize_fbo(w)
	if prev != nil && prev != w { headless_make_current(prev) }
	w.frame_wanted = true
}

@(private)
headless_close_window :: proc(w: ^Window) {
	if w.on_close != nil {
		context = w.odin_context
		if !w.on_close() { return }
	}
	w.closed = true
}

@(private)
headless_clipboard_set :: proc(text: string) {
	delete(headless_clipboard, runtime.default_allocator())
	headless_clipboard = strings.clone(text, runtime.default_allocator())
}
