package glass

import "base:intrinsics"
import "base:runtime"
import "core:strings"
import "core:dynlib"
import NS "core:sys/darwin/Foundation"
import CV "vendor:darwin/CoreVideo"
import gl "vendor:OpenGL"

foreign import CG "system:CoreGraphics.framework"
@(link_prefix="CG")
foreign CG {
	DisplayHideCursor :: proc(unused: u32) ---
	DisplayShowCursor :: proc(unused: u32) ---
	WarpMouseCursorPosition :: proc(point: [2]f64) ---
	AssociateMouseAndMouseCursorPosition :: proc(connected: bool) ---
}

@(objc_class="NSOpenGLPixelFormat")
NSOpenGLPixelFormat :: struct {using _: NS.Object }

@(objc_class="CustomOpenGLView")
CustomOpenGLView :: struct {using _: NS.Object }

_Window :: struct {
	os_window: ^NS.Window,
	glView: ^CustomOpenGLView,
	glContext: ^NS.Object,
}

// Global state
app: ^NS.Application
delegate: ^NS.WindowDelegate
GlViewClass: NS.Class
view2window: map[^intrinsics.objc_object]^Window

macos_cb_drawrect :: proc "c" (self: ^intrinsics.objc_object, cmd: intrinsics.objc_selector, rect: NS.Rect) {
	curr_window = view2window[self]
	intrinsics.objc_send(nil, curr_window.glContext, "makeCurrentContext")
	if (render()) {
		intrinsics.objc_send(nil, curr_window.glContext, "flushBuffer")
		// CGLFlushDrawable(cgl_ctx)
	}
}

update_window_size_and_position :: proc "contextless" (w: ^Window) {
	context = runtime.default_context()
	screen := intrinsics.objc_send(^NS.Screen, w.os_window, "screen")
	sframe := screen->frame()

	w.scale = f32(screen->backingScaleFactor())

	/*
	* There are multiple ways to ask the OS about sizes, returning different values:
	* 1) NSWindow's frame
	* 2) OpenGL's viewport (set automatically by Apple's OpenGLView)
	* 3) CGDisplayCopyAllDisplayModes and friends
	*
	* NSWindow's frame multiplied by its backingScaleFactor equals the number of
	* pixels that you are expected to render (opengl viewport). This image is
	* then scaled once more by the compositor (window server) before being
	* shown on physical pixels. This is done to make developer's life easier,
	* because the backingScaleFactor is an integer (1x, 2x, 3x...), at the cost
	* of imperfect rendering.
	*
	* Contrast with Microsoft's decision to directly expose the user's
	* requested scaling, which can be 1x, 2x, 1.5x, 1.25x, or any other random
	* fraction. This means you have to test your app at more scales, but allows
	* you to be pixel perfect.
	*/

	// The window frame includes the titlebar, the view frame does not.
	winframe := w.os_window->frame()
	viewframe := intrinsics.objc_send(NS.Rect, w.glView, "frame")
	w.position.x = f32(winframe.origin.x) * w.scale
	w.position.y = f32(sframe.height - winframe.origin.y - viewframe.size.height) * w.scale
	w.size.x = f32(viewframe.size.width) * w.scale
	w.size.y = f32(viewframe.size.height) * w.scale
	w.outer_size.x = f32(winframe.size.width) * w.scale
	w.outer_size.y = f32(winframe.size.height) * w.scale
	w.titlebar.x = w.outer_size.x
	w.titlebar.y = w.outer_size.y - w.size.y
}

macos_cb_resize_or_move :: proc (notif: ^NS.Notification) {
	notif_window := notif->object()
	for view, &window in view2window {
		if window.os_window != notif_window { continue }
		update_window_size_and_position(curr_window)
		break
	}
}

macos_cb_close :: proc(notif: ^NS.Notification) {
	context = runtime.default_context()
	notif_window := notif->object()
	for view, &window in view2window {
		if window.os_window != notif_window { continue }
		// TODO call user's on_close
		// Delete window
		// If windows == 0 -> stop the main loop
		break
	}
}

prepare_opengl :: proc "c" (self: ^intrinsics.objc_object, _cmd: rawptr) {
	context = runtime.default_context()

	curr_window = view2window[self]

	update_window_size_and_position(curr_window)
	if curr_window.setup != nil {
		curr_window.setup()
	}
}

macos_cb_theme :: proc "c" (self: ^intrinsics.objc_object, _cmd: rawptr) {
	curr_window = view2window[self]
	appearance := intrinsics.objc_send(^NS.Object, cast(^NS.Object)self, "effectiveAppearance")
	ns_name := intrinsics.objc_send(^NS.String, appearance, "name")
	defer ns_name->release()
	curr_window.theme = .Dark if strings.index(ns_name->odinString(), "Dark") >= 0 else .Light
}

mark_needs_display :: proc "c" (self: ^intrinsics.objc_object, _cmd: rawptr) {
    intrinsics.objc_send(nil, cast(^NS.Object)self, "setNeedsDisplay:", cast(bool)true)
}

display_link_cb :: proc "c" (displayLink: rawptr, inNow: rawptr, inOutputTime: rawptr, flagsIn: u64, flagsOut: ^u64, displayLinkContext: rawptr) -> i32 {
	// This is running in a seperate thread created by the display link functions.
	// This means we have to use performSelectorOnMainThread. Sadly it can pass
	// only objects, and I don't want to allocate a "true" object just to send
	// to setNeedsUpdate. That's why I have a markNeedsDisplay, which takes no
	// arguments.
	for _, w in view2window {
		intrinsics.objc_send(nil, w.glView,
            "performSelectorOnMainThread:withObject:waitUntilDone:",
            intrinsics.objc_find_selector("markNeedsDisplay"),
            cast(^NS.Object)nil,
            cast(bool)false
        )
	}
    return 0
}

// macos_timer_cb :: proc "c" (self: ^intrinsics.objc_object, _cmd: rawptr, timer: ^NS.Object) {
// 	for _, w in view2window {
// 		intrinsics.objc_send(nil, w.glView, "setNeedsDisplay:", cast(bool)true)
// 	}
// }

macos_return_true_lol :: proc "c" (self: ^intrinsics.objc_object, _cmd: intrinsics.objc_selector) -> bool {
    return cast(bool)true
}

macos_cb_key :: proc "c" (self: ^intrinsics.objc_object, cmd: intrinsics.objc_selector, whatisthat: rawptr, event: ^NS.Event) {
    context = runtime.default_context()

	for view, &window in view2window {
		if view != self { continue }
		curr_window = window
	}

	keycode := event->keyCode()
	glass_key: Key
	switch keycode { // ??!
		case  0: glass_key = .A
		case  1: glass_key = .S
		case  2: glass_key = .D
		case  3: glass_key = .F
		case  4: glass_key = .H
		case  5: glass_key = .G
		case  6: glass_key = .Z
		case  7: glass_key = .X
		case  8: glass_key = .C
		case  9: glass_key = .V
		case 11: glass_key = .B
		case 12: glass_key = .Q
		case 13: glass_key = .W
		case 14: glass_key = .E
		case 15: glass_key = .R
		case 16: glass_key = .Y
		case 17: glass_key = .T
		case 18: glass_key = .num1
		case 19: glass_key = .num2
		case 20: glass_key = .num3
		case 21: glass_key = .num4
		case 22: glass_key = .num6
		case 23: glass_key = .num5
		case 25: glass_key = .num9
		case 26: glass_key = .num7
		case 27: glass_key = .minus
		case 24: glass_key = .equals
		case 28: glass_key = .num8
		case 29: glass_key = .num0
		case 30: glass_key = .right_bracket
		case 31: glass_key = .O
		case 32: glass_key = .U
		case 33: glass_key = .left_bracket
		case 34: glass_key = .I
		case 35: glass_key = .P
		case 36: glass_key = .enter
		case 37: glass_key = .L
		case 38: glass_key = .J
		case 39: glass_key = .quote
		case 40: glass_key = .K
		case 41: glass_key = .semicolon
		case 42: glass_key = .back_slash
		case 43: glass_key = .comma
		case 47: glass_key = .dot
		case 44: glass_key = .forward_slash
		case 45: glass_key = .N
		case 46: glass_key = .M
		case 48: glass_key = .tab
		case 49: glass_key = .space
		case 50: glass_key = .apostrophe
		case 51: glass_key = .backspace
		case 53: glass_key = .escape
		case 123: glass_key = .arrow_left
		case 124: glass_key = .arrow_right
		case 125: glass_key = .arrow_down
		case 126: glass_key = .arrow_up
	}

	type := event->type()

	if type == .KeyDown { curr_window.key_down[glass_key] = true }
	if type == .KeyUp   { curr_window.key_down[glass_key] = false }
	if type == .FlagsChanged {
		flags := transmute(uint)event->modifierFlags()
		curr_window.key_down[Key.left_control]      = (flags >> 0) & 1 != 0 || (flags >> 13) & 1 != 0 // ??!
		curr_window.key_down[Key.left_shift]        = (flags >> 1) & 1 != 0
		curr_window.key_down[Key.right_shift]       = (flags >> 2) & 1 != 0
		curr_window.key_down[Key.left_windows_key]  = (flags >> 3) & 1 != 0
		curr_window.key_down[Key.right_windows_key] = (flags >> 4) & 1 != 0
		curr_window.key_down[Key.left_alt]          = (flags >> 5) & 1 != 0
		curr_window.key_down[Key.right_alt]         = (flags >> 6) & 1 != 0

		curr_window.key_down[Key.control]     = curr_window.key_down[Key.left_control]     || curr_window.key_down[Key.right_control]
		curr_window.key_down[Key.shift]       = curr_window.key_down[Key.left_shift]       || curr_window.key_down[Key.right_shift]
		curr_window.key_down[Key.windows_key] = curr_window.key_down[Key.left_windows_key] || curr_window.key_down[Key.right_windows_key]
		curr_window.key_down[Key.alt]         = curr_window.key_down[Key.left_alt]         || curr_window.key_down[Key.right_alt]
	}
}

macos_cb_mouse :: proc "c" (self: ^intrinsics.objc_object, cmd: intrinsics.objc_selector, whatisthis: rawptr, event: ^NS.Event) {
	for view, &window in view2window {
		if view != self { continue }
		curr_window = window
	}
	pos := event->locationInWindow()
	last := curr_window.pointer.pos
	curr_window.pointer.pos = [2]f32{f32(pos.x)*curr_window.scale, f32(curr_window.size.y)-f32(pos.y)*curr_window.scale}
	curr_window.pointer.dpos = {f32(event->deltaX()), f32(event->deltaY())}*curr_window.scale

	#partial switch event->type() {
		case .LeftMouseDown, .RightMouseDown, .OtherMouseDown:
			curr_window.pointer.buttons[event->buttonNumber()] = true
		case .LeftMouseUp, .RightMouseUp, .OtherMouseUp:
			curr_window.pointer.buttons[event->buttonNumber()] = false
		case .ScrollWheel:
			curr_window.pointer.wheel = {f32(event->scrollingDeltaX()), f32(event->scrollingDeltaY())}
	}

}

opengl_lib: dynlib.Library
set_proc_addr :: proc (ptr: ^rawptr, name: cstring) {
	ptr^ = dynlib.symbol_address(opengl_lib, string(name))
}

_create_window :: proc(w: ^Window, title: string, width, height: f32) {
	if app == nil {
		app = NS.Application_sharedApplication() // Slow! 50+ ms
		app->setActivationPolicy(.Regular)
		// NS.Application_setActivationPolicy(app, .Regular)

		// Create a new class derived from NSOpenGLView.
		GlViewClass = NS.objc_allocateClassPair(intrinsics.objc_find_class("NSOpenGLView"), "CustomOpenGLView", 0)
		NS.class_addMethod(GlViewClass, NS.sel_registerName("drawRect:"), auto_cast macos_cb_drawrect, "v@:{CGRect={CGPoint=dd}{CGSize=dd}}")
		NS.class_addMethod(GlViewClass, NS.sel_registerName("prepareOpenGL"), auto_cast prepare_opengl, "v@:")
		NS.class_addMethod(GlViewClass, NS.sel_registerName("markNeedsDisplay"), auto_cast mark_needs_display, "v@:")
		NS.class_addMethod(GlViewClass, NS.sel_registerName("acceptsFirstResponder"), auto_cast macos_return_true_lol, "B@:")
		NS.class_addMethod(GlViewClass, NS.sel_registerName("keyDown:"), auto_cast macos_cb_key, "v@:@")
		NS.class_addMethod(GlViewClass, NS.sel_registerName("flagsChanged:"), auto_cast macos_cb_key, "v@:@")
		NS.class_addMethod(GlViewClass, NS.sel_registerName("keyUp:"), auto_cast macos_cb_key, "v@:@")
		NS.class_addMethod(GlViewClass, NS.sel_registerName("mouseDown:"), auto_cast macos_cb_mouse, "v@:@")
		NS.class_addMethod(GlViewClass, NS.sel_registerName("rightMouseDown:"), auto_cast macos_cb_mouse, "v@:@")
		NS.class_addMethod(GlViewClass, NS.sel_registerName("otherMouseDown:"), auto_cast macos_cb_mouse, "v@:@")
		NS.class_addMethod(GlViewClass, NS.sel_registerName("mouseUp:"), auto_cast macos_cb_mouse, "v@:@")
		NS.class_addMethod(GlViewClass, NS.sel_registerName("rightMouseUp:"), auto_cast macos_cb_mouse, "v@:@")
		NS.class_addMethod(GlViewClass, NS.sel_registerName("otherMouseUp:"), auto_cast macos_cb_mouse, "v@:@")
		NS.class_addMethod(GlViewClass, NS.sel_registerName("mouseMoved:"), auto_cast macos_cb_mouse, "v@:@")
		NS.class_addMethod(GlViewClass, NS.sel_registerName("mouseDragged:"), auto_cast macos_cb_mouse, "v@:@")
		NS.class_addMethod(GlViewClass, NS.sel_registerName("scrollWheel:"), auto_cast macos_cb_mouse, "v@:@")
		NS.class_addMethod(GlViewClass, NS.sel_registerName("viewDidChangeEffectiveAppearance"), auto_cast macos_cb_theme, "v@:")
		// NS.class_addMethod(GlViewClass, NS.sel_registerName("themeChanged:"), auto_cast macos_cb_theme, "v@:@")
		// NS.class_addMethod(GlViewClass, NS.sel_registerName("isOpaque"), auto_cast macos_return_true_lol, "B@:")
		NS.objc_registerClassPair(GlViewClass)

		delegate = NS.window_delegate_register_and_alloc(
			NS.WindowDelegateTemplate {
				windowDidResize = macos_cb_resize_or_move,
				windowDidMove = macos_cb_resize_or_move,
				windowWillClose = macos_cb_close,
			},
			"glassdelegate",
			context
		)

		// TODO what happens with multiple displays? When displays change?
		display_link: CV.DisplayLinkRef
		CV.DisplayLinkCreateWithActiveCGDisplays(&display_link)
		CV.DisplayLinkSetOutputCallback(display_link, auto_cast display_link_cb, nil)
		// CV.DisplayLinkSetCurrentCGDisplayFromOpenGLContext(display_link, )
		CV.DisplayLinkStart(display_link)

		// delegate_class := NS.objc_lookUpClass("glassdelegate")
		// NS.class_addMethod(delegate_class, NS.sel_registerName("timerFired:"), auto_cast macos_timer_cb, "v@:@")
		// timer := intrinsics.objc_send(^NS.Object,
		// 	cast(^NS.Object)cast(uintptr)intrinsics.objc_find_class("NSTimer"),
		// 	"timerWithTimeInterval:target:selector:userInfo:repeats:",
		// 	cast(f64)(0.001),
		// 	cast(^NS.Object)delegate,
		// 	NS.sel_registerName("timerFired:"),
		// 	cast(^NS.Object)nil,
		// 	cast(bool)true,
		// )
		// run_loop := intrinsics.objc_send(^NS.Object,
		// 	cast(^NS.Object)cast(uintptr)intrinsics.objc_find_class("NSRunLoop"),
		// 	"currentRunLoop",
		// )
		// // NSRunLoopCommonModes = @"kCFRunLoopCommonModes"
		// mode := NS.String_alloc()->initWithOdinString("kCFRunLoopCommonModes")
		// intrinsics.objc_send(nil, run_loop, "addTimer:forMode:", timer, mode)

		opengl_lib, _ = dynlib.load_library("/System/Library/Frameworks/OpenGL.framework/Versions/A/OpenGL")
		gl.load_up_to(4, 1, auto_cast set_proc_addr)
		dynlib.unload_library(opengl_lib)
	}

	w.os_window = NS.Window_alloc()
	width, height := width, height
	if width == 0 { width = 1280 }
	if height == 0 { height = 720 }
	w.os_window->initWithContentRect({{0,0},{NS.Float(width),NS.Float(height)}}, {.Titled, .Closable, .Resizable}, .Buffered, false)
	w.size = [2]f32{width, height}

	w.os_window->setDelegate(delegate)
	w.os_window->setAcceptsMouseMovedEvents(true)
	w.os_window->center()
	set_title(w, title)

	// https://leopard-adc.pepas.com/documentation/Cocoa/Reference/ApplicationKit/Classes/NSOpenGLPixelFormat_Class/Reference/Reference.html
	attributes := [?]i32{
		 5 /* DoubleBuffer */,
		99 /* OpenGLProfile */, 0x4100, /* 4.1 */

		 8 /* ColorSize   */, 24,
		11 /* AlphaSize   */, 8,
		12 /* DepthSize   */, 24,
		13 /* StencilSize */, 8,

		// 59 /* Multisample */,
		// 55 /* SampleBuffers */, 1,
		// 56 /* Samples */, 4,

		55 /* SampleBuffers */, 0,

		0 /* End */
    }

	pixFmt := intrinsics.objc_send(^NSOpenGLPixelFormat, NSOpenGLPixelFormat, "alloc")
	pixFmt = intrinsics.objc_send(^NSOpenGLPixelFormat, pixFmt, "initWithAttributes:", &attributes[0])
	assert(pixFmt != nil, "Failed to init NSOpenGLPixelFormat")

	// Then init it
	w.glView = intrinsics.objc_send(
		^CustomOpenGLView,
		intrinsics.objc_send(^CustomOpenGLView, cast(^NS.Object)cast(uintptr)GlViewClass, "alloc"),
		"initWithFrame:pixelFormat:",
		NS.Rect{{0,0},{NS.Float(width),NS.Float(height)}},
		pixFmt,
	)
	pixFmt->release()
	assert(w.glView != nil, "Failed to init OpenGLView")

	// The default, no need to call it
	// intrinsics.objc_send(nil, w.glView, "setWantsBestResolutionOpenGLSurface:", cast(bool)true)
	view2window[w.glView] = w

	w.os_window->setContentView(auto_cast w.glView)
	w.os_window->makeKeyAndOrderFront(nil)

	w.os_window->setOpaque(true)
	// w.os_window->setOpaque(false)
	// w.os_window->setBackgroundColor(intrinsics.objc_send(^NS.Color, cast(^NS.Object)cast(uintptr)intrinsics.objc_find_class("NSColor"), "clearColor"))
	// w.os_window->setTitlebarAppearsTransparent(true)

	w.glContext = intrinsics.objc_send(^NS.Object, w.glView, "openGLContext")
	// swap_interval: i32 = 0
	// intrinsics.objc_send(^NS.Object, w.glContext, "setValues:forParameter:",
	// 	&swap_interval,
	// 	cast(i32)222 /*NSOpenGLCPSwapInterval*/
	// )
}

run :: proc() {
	assert(app != nil, "call glass.create_window() first")
	app->run()
}

set_position :: proc(w: ^Window, pos: [2]f32) {
	origin := NS.Rect{
		x = NS.Float(pos.x),
		y = NS.Float(pos.y),
	}
	w.os_window->setFrameOrigin(origin)
}

set_size :: proc(w: ^Window, size: [2]f32) {
	frame := NS.Rect{
		x = NS.Float(w.position.x),
		y = NS.Float(w.position.y),
		width = NS.Float(size.x / w.scale),
		height = NS.Float((size.y + w.titlebar.y) / w.scale),
	}
	w.os_window->setFrame(frame, false)
}

set_title :: proc(w: ^Window, title: string) {
	s := NS.String_alloc()
	s = s->initWithOdinString(title)
	w.os_window->setTitle(s)
	s->release()
}

hide_cursor :: proc() {
	DisplayHideCursor(0)
	AssociateMouseAndMouseCursorPosition(false)
}
show_cursor :: proc() {
	DisplayShowCursor(0)
	AssociateMouseAndMouseCursorPosition(true)
}
set_cursor :: proc "contextless" (pos: [2]f32) {
	WarpMouseCursorPosition([2]f64{f64(pos.x), f64(pos.y)})
}
