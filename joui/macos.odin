package joui

import "base:intrinsics"
import "base:runtime"
import "core:strings"
import "core:fmt"
import NS "core:sys/darwin/Foundation"

foreign import gl "system:OpenGL.framework"
@(default_calling_convention="c")
foreign gl {
	glClearColor :: proc (red, green, blue, alpha: f32) ---
	glClear :: proc(mask: u32) ---
    glFlush :: proc() ---
}

@(objc_class="NSOpenGLPixelFormat")
NSOpenGLPixelFormat :: struct {using _: NS.Object }

@(objc_class="NSTimer")
NSTimer :: struct {using _: NS.Object }

@(objc_class="CustomOpenGLView")
CustomOpenGLView :: struct {using _: NS.Object }


GL_COLOR_BUFFER_BIT :: 0x00004000

callback :: #type proc()

Window :: struct {
	os_window: ^NS.Window,
	glView: ^CustomOpenGLView,
	glContext: ^NS.Object,
	timer: ^NSTimer,

	on_render: callback,
}


// Global state
app: ^NS.Application
delegate: ^NS.WindowDelegate
GlViewClass: NS.Class
view2window: map[^intrinsics.objc_object]Window

// When the OS calls our drawRect function, we detect which window is it
// about and set this variable accrodingly. This way the user does not need
// to pass more parameters that needed to the simple draw_* functions
curr_window: ^Window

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
	context = runtime.default_context()
	curr_window = &view2window[self]

    intrinsics.objc_send(nil, curr_window.glContext, "makeCurrentContext")
	fmt.println("HERE", curr_window.on_render)
	if curr_window.on_render != nil { curr_window.on_render() }

	glClearColor(0.2, 0.3, 0.8, 1.0)
	glClear(GL_COLOR_BUFFER_BIT)
	intrinsics.objc_send(nil, curr_window.glContext, "flushBuffer")
	// curr_window.window->setTitle(NS.MakeConstantString("drawRect called!"))
}

timerFired :: proc "c" (self: ^intrinsics.objc_object, cmd: intrinsics.objc_selector, timer: ^intrinsics.objc_object) {
	context = runtime.default_context()
	fmt.println("timerFired called")
}

resize :: proc (notif: ^NS.Notification) {
	// valid := intrinsics.objc_send(NS.BOOL, timer, "isValid")
	// fmt.println("Resize called", notif, asd, valid)
	// frame := window->frame()
	//fmt.println(frame)
}

close :: proc(notif: ^NS.Notification) {
	context = runtime.default_context()
	fmt.println("close called")
}

prepare_opengl :: proc "c" (self: rawptr, _cmd: rawptr) {
	context = runtime.default_context()
    fmt.println("OpenGL context prepared")
	// Get and make context current
    glContext := intrinsics.objc_send(^NS.Object, cast(^NS.Object)cast(uintptr)self, "openGLContext")
    fmt.println("glContext", glContext)
    // intrinsics.objc_send(nil, glContext, "makeCurrentContext")
	// glClearColor(0.2, 0.3, 0.8, 0.2)
	// glClear(GL_COLOR_BUFFER_BIT)
	// intrinsics.objc_send(nil, glContext, "flushBuffer")
}

create_window :: proc(title: string) -> ^Window {
	if app == nil {
		app = NS.Application_sharedApplication()
		NS.Application_setActivationPolicy(app, .Regular)

		// Create a new class derived from NSOpenGLView with 2 methods
		GlViewClass = NS.objc_allocateClassPair(intrinsics.objc_find_class("NSOpenGLView"), "CustomOpenGLView", 0)
		NS.class_addMethod(GlViewClass, NS.sel_registerName("drawRect:"), auto_cast macos_cb_drawrect, "v@:{CGRect={CGPoint=dd}{CGSize=dd}}")
		NS.class_addMethod(GlViewClass, NS.sel_registerName("timerFired:"), auto_cast timerFired, "v@:@")
		NS.class_addMethod(GlViewClass, NS.sel_registerName("prepareOpenGL"), auto_cast prepare_opengl, "v@:")
		NS.objc_registerClassPair(GlViewClass)

		delegate = NS.window_delegate_register_and_alloc(
			NS.WindowDelegateTemplate {
				windowDidResize = resize,
				windowWillClose = close,
			},
			"jouidelegeate",
			context
		)
	}

	os_window := NS.Window_alloc()
	os_window->initWithContentRect({{0,0},{600,500}}, {.Titled, .Closable, .Resizable}, .Buffered, false)
	os_window->setDelegate(delegate)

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
		NS.Rect{{200,0},{600,500}},
		pixFmt,
	)
	assert(glView != nil, "Failed to init OpenGLView")

	// intrinsics.objc_send(nil, glView, "setNeedsDisplay:", cast(bool)true)
	os_window->setContentView(auto_cast glView)
	// w.window->setOpaque(false)
	// w.window->setBackgroundColor(intrinsics.objc_send(^NS.Color, cast(^NS.Object)cast(uintptr)intrinsics.objc_find_class("NSColor"), "clearColor"))
	// w.window->setTitlebarAppearsTransparent(true)
	s := NS.String_alloc()
	s = s->initWithOdinString(title)
	os_window->setTitle(s) // TODO memory leak
	os_window->makeKeyAndOrderFront(nil)

	glContext := intrinsics.objc_send(^NS.Object, glView, "openGLContext")

	view2window[glView] = Window{
		os_window=os_window,
		glView=glView,
		glContext=glContext,
	}

	return &view2window[glView]
}

run :: proc() {
	assert(app != nil, "call .create_window() first")
	app->run()
}

on_close :: proc() {
}

BLACK :: [3]f32{0, 0, 0}
draw_rect :: proc(x, y, w, h: int, c: [3]f32) {
}
