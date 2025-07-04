package glass

import "core:os"

import "base:intrinsics"
import "base:runtime"
import "core:strings"
import "core:dynlib"
import NS "core:sys/darwin/Foundation"
import CV "vendor:darwin/CoreVideo"
import gl "vendor:OpenGL"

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
view2window: map[^intrinsics.objc_object]Window // TODO this will invalidate pointers if many windows are created.

// TODO
NSOpenGLPixelFormatAttribute :: enum i32 {
	End = 0,
    DoubleBuffer = 5,
    DepthSize = 12,
    OpenGLProfile = 99,
    ProfileVersionLegacy = 0x1000,
	ProfileVersion3_2Core = 0x3200,  // Add this
    ProfileVersion4_1Core = 0x4100   // Add this
}

macos_cb_drawrect :: proc "c" (self: ^intrinsics.objc_object, cmd: intrinsics.objc_selector, rect: NS.Rect) {
	curr_window = &view2window[self]
    intrinsics.objc_send(nil, curr_window.glContext, "makeCurrentContext")
	if curr_window.on_render != nil {
		context = runtime.default_context()
		curr_window.on_render()
	}
	intrinsics.objc_send(nil, curr_window.glContext, "flushBuffer")
}

update_window_size_and_position :: proc "contextless" (w: ^Window) {
	// The window frame includes the titlebar, the view frame does not.
	winframe := w.os_window->frame()
	viewframe := intrinsics.objc_send(NS.Rect, w.glView, "frame")
	w.position.x = f32(winframe.origin.x)
	w.position.y = f32(winframe.origin.y)
	w.size.x = f32(viewframe.size.width)
	w.size.y = f32(viewframe.size.height)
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
}

prepare_opengl :: proc "c" (self: ^intrinsics.objc_object, _cmd: rawptr) {
	context = runtime.default_context()
	curr_window = &view2window[self]
	update_window_size_and_position(curr_window)
	if curr_window.setup != nil {
		curr_window.setup()
	}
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

macos_return_true_lol :: proc "c" (self: ^intrinsics.objc_object, _cmd: intrinsics.objc_selector) -> bool {
    return cast(bool)true
}

macos_cb_key :: proc "c" (self: ^intrinsics.objc_object, cmd: intrinsics.objc_selector, whatisthat: rawptr, event: ^NS.Event) {
    context = runtime.default_context()
	// for view, &window in view2window {
	// 	if view != self { continue }
	// 	e := intrinsics.objc_send(^NS.Event, window.os_window, "currentEvent")
	// 	fmt.println(rawptr(e))
	// 	fmt.println("Found", e->type(), e->characters()->odinString())
	// }
	// fmt.println("type", event->type(), event->characters()->odinString(), event->modifierFlags())
	// keycode := event->keyCode()
	// fmt.println("code", keycode)
}

macos_cb_mouse :: proc "c" (self: ^intrinsics.objc_object, cmd: intrinsics.objc_selector, whatisthat: rawptr, event: ^NS.Event) {
	for view, &window in view2window {
		if view != self { continue }
		curr_window = &window
	}
	pos := event->locationInWindow()
	curr_window.mouse = [2]f32{f32(pos.x), f32(curr_window.size.y)-f32(pos.y)}

	type := event->type()
	if type == .LeftMouseDown  { curr_window.buttons[0] = true }
	if type == .LeftMouseUp    { curr_window.buttons[0] = false }
	if type == .OtherMouseDown { curr_window.buttons[1] = true }
	if type == .OtherMouseUp   { curr_window.buttons[1] = false }
	if type == .RightMouseDown { curr_window.buttons[2] = true }
	if type == .RightMouseUp   { curr_window.buttons[2] = false }
}

opengl_lib: dynlib.Library
set_proc_addr :: proc (ptr: ^rawptr, name: cstring) {
	ptr^ = dynlib.symbol_address(opengl_lib, string(name))
}

create_window :: proc(title: string, width, height: f32) -> ^Window {
	if app == nil {
		app = NS.Application_sharedApplication() // Slow! 50+ ms
		NS.Application_setActivationPolicy(app, .Regular)

		// Create a new class derived from NSOpenGLView.
		GlViewClass = NS.objc_allocateClassPair(intrinsics.objc_find_class("NSOpenGLView"), "CustomOpenGLView", 0)
		NS.class_addMethod(GlViewClass, NS.sel_registerName("drawRect:"), auto_cast macos_cb_drawrect, "v@:{CGRect={CGPoint=dd}{CGSize=dd}}")
		NS.class_addMethod(GlViewClass, NS.sel_registerName("prepareOpenGL"), auto_cast prepare_opengl, "v@:")
		NS.class_addMethod(GlViewClass, NS.sel_registerName("markNeedsDisplay"), auto_cast mark_needs_display, "v@:")
		NS.class_addMethod(GlViewClass, NS.sel_registerName("acceptsFirstResponder"), auto_cast macos_return_true_lol, "B@:")
		NS.class_addMethod(GlViewClass, NS.sel_registerName("keyDown:"), auto_cast macos_cb_key, "v@:@")
		NS.class_addMethod(GlViewClass, NS.sel_registerName("keyUp:"), auto_cast macos_cb_key, "v@:@")
		NS.class_addMethod(GlViewClass, NS.sel_registerName("mouseDown:"), auto_cast macos_cb_mouse, "v@:@")
		NS.class_addMethod(GlViewClass, NS.sel_registerName("rightMouseDown:"), auto_cast macos_cb_mouse, "v@:@")
		NS.class_addMethod(GlViewClass, NS.sel_registerName("otherMouseDown:"), auto_cast macos_cb_mouse, "v@:@")
		NS.class_addMethod(GlViewClass, NS.sel_registerName("mouseUp:"), auto_cast macos_cb_mouse, "v@:@")
		NS.class_addMethod(GlViewClass, NS.sel_registerName("rightMouseUp:"), auto_cast macos_cb_mouse, "v@:@")
		NS.class_addMethod(GlViewClass, NS.sel_registerName("otherMouseUp:"), auto_cast macos_cb_mouse, "v@:@")
		NS.class_addMethod(GlViewClass, NS.sel_registerName("mouseMoved:"), auto_cast macos_cb_mouse, "v@:@")
		NS.class_addMethod(GlViewClass, NS.sel_registerName("mouseDragged:"), auto_cast macos_cb_mouse, "v@:@")
		NS.objc_registerClassPair(GlViewClass)

		delegate = NS.window_delegate_register_and_alloc(
			NS.WindowDelegateTemplate {
				windowDidResize = macos_cb_resize_or_move,
				windowDidMove = macos_cb_resize_or_move,
				windowWillClose = macos_cb_close,
			},
			"jouidelegeate",
			context
		)

		// TODO what happens with multiple displays? When displays change?

		display_link: CV.DisplayLinkRef
		CV.DisplayLinkCreateWithActiveCGDisplays(&display_link)
		CV.DisplayLinkSetOutputCallback(display_link, auto_cast display_link_cb, nil)
		CV.DisplayLinkStart(display_link)

		opengl_lib, _ = dynlib.load_library("/System/Library/Frameworks/OpenGL.framework/Versions/A/OpenGL")
		gl.load_up_to(4, 1, auto_cast set_proc_addr)
		dynlib.unload_library(opengl_lib)
	}

	os_window := NS.Window_alloc()
	os_window->initWithContentRect({{0,0},{NS.Float(width),NS.Float(height)}}, {.Titled, .Closable, .Resizable}, .Buffered, false)

	screen := intrinsics.objc_send(^NS.Screen, os_window, "screen")
	screen_size := screen->visibleFrame().size
	center := NS.Point{
		(screen_size.width - NS.Float(width))/2,
		(screen_size.height - NS.Float(height))/2
	}
	intrinsics.objc_send(nil, os_window, "setFrameOrigin:", center)
	os_window->setDelegate(delegate)
	intrinsics.objc_send(nil, os_window, "setAcceptsMouseMovedEvents:", cast(bool)true)

	s := NS.String_alloc()
	s = s->initWithOdinString(title)
	os_window->setTitle(s)
	s->release()

	attributes := [?]NSOpenGLPixelFormatAttribute{
        .DoubleBuffer,
        .DepthSize, cast(NSOpenGLPixelFormatAttribute)24,
        .OpenGLProfile, .ProfileVersion4_1Core,
        // .OpenGLProfile, .ProfileVersionLegacy,
		// cast(NSOpenGLPixelFormatAttribute)55, // NSOpenGLPFAAlphaSize
		// cast(NSOpenGLPixelFormatAttribute)8,   // 8 bits for alpha
        .End
    }

	pixFmt := intrinsics.objc_send(^NSOpenGLPixelFormat, NSOpenGLPixelFormat, "alloc")
	pixFmt = intrinsics.objc_send(^NSOpenGLPixelFormat, pixFmt, "initWithAttributes:", &attributes[0])
	assert(pixFmt != nil, "Failed to init NSOpenGLPixelFormat")

	// Then init it
	glView := intrinsics.objc_send(
		^CustomOpenGLView,
		intrinsics.objc_send(^CustomOpenGLView, cast(^NS.Object)cast(uintptr)GlViewClass, "alloc"),
		"initWithFrame:pixelFormat:",
		NS.Rect{{0,0},{0,0}},
		pixFmt,
	)
	assert(glView != nil, "Failed to init OpenGLView")

	// intrinsics.objc_send(nil, glView, "setNeedsDisplay:", cast(bool)true)
	os_window->setContentView(auto_cast glView)
	os_window->setOpaque(false)
	// os_window->setBackgroundColor(intrinsics.objc_send(^NS.Color, cast(^NS.Object)cast(uintptr)intrinsics.objc_find_class("NSColor"), "clearColor"))
	// os_window->setTitlebarAppearsTransparent(true)

	os_window->makeKeyAndOrderFront(nil)

	glContext := intrinsics.objc_send(^NS.Object, glView, "openGLContext")

	view2window[glView] = Window{
		os_window=os_window,
		glView=glView,
		glContext=glContext,
		size=[2]f32{width, height}
	}

	return &view2window[glView]
}

run :: proc() {
	assert(app != nil, "call .create_window() first")
	app->run()
}

set_title :: proc (w: ^Window, title: string) {
	s := NS.String_alloc()
	s = s->initWithOdinString(title)
	w.os_window->setTitle(s)
	s->release()
}
