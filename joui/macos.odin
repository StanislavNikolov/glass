package joui

import "core:os"
import "core:fmt"

import "base:intrinsics"
import "base:runtime"
import "core:strings"
import NS "core:sys/darwin/Foundation"

foreign import CV "system:CoreVideo.framework"

@(default_calling_convention="c")
@(link_prefix="CV")
foreign CV {
    DisplayLinkCreateWithActiveCGDisplays :: proc (displayLinkOut: ^rawptr) -> i32 ---
    DisplayLinkSetOutputCallback :: proc (displayLink: rawptr, callback: rawptr, userInfo: rawptr) -> i32 ---
    DisplayLinkStart :: proc (displayLink: rawptr) -> i32 ---
}


foreign import gl "system:OpenGL.framework"

@(default_calling_convention="c")
@(link_prefix="gl")
foreign gl {
	ClearColor :: proc (red, green, blue, alpha: f32) ---
	Clear :: proc(mask: u32) ---
    Flush :: proc() ---

	GenBuffers :: proc(n: u32, buffers: [^]u32) ---
	BindBuffer :: proc(target: BufferTarget, buffer: u32) ---
	BufferData :: proc(target: BufferTarget, size: i64, data: rawptr, usage: BufferUsage) ---

	GenVertexArrays :: proc(n: u32, arrays: [^]u32) ---
	BindVertexArray :: proc(array: u32) ---
	VertexAttribPointer :: proc(index: u32, size: i32, type: Type, normalize: bool, stride: u32, offset: u64) ---
	EnableVertexAttribArray :: proc(index: u32) ---

	CreateShader :: proc(shader_type: ShaderType) -> u32 ---
	ShaderSource :: proc(shader, count: u32, strings: [^][^]byte, length: [^]i32) ---
	CompileShader :: proc(shader: u32) ---
	DeleteShader :: proc(shader: u32) ---
	GetShaderiv :: proc(shader: u32, pname: ShaderParams, params: rawptr) ---
	GetProgramiv :: proc(program: u32, pname: ProgramParams, params: rawptr) ---
	GetShaderInfoLog :: proc(shader, max_length: u32, length: ^u32, infoLog: [^]byte) ---
	GetProgramInfoLog :: proc(program, max_length: u32, length: ^u32, infoLog: [^]byte) ---
	CreateProgram :: proc() -> u32 ---
	AttachShader :: proc(program, shader: u32) ---
	LinkProgram :: proc(program: u32) ---
	UseProgram :: proc(program: u32) ---

	GetUniformLocation :: proc(program: u32, name: cstring) -> i32 ---
	Uniform1f  :: proc(loc: i32, v0: f32) ---
	Uniform1i  :: proc(loc: i32, v0: i32) ---
	Uniform1ui :: proc(loc: i32, v0: u32) ---
	Uniform2f  :: proc(loc: i32, v0, v1: f32) ---
	Uniform2i  :: proc(loc: i32, v0, v1: i32) ---
	Uniform2ui :: proc(loc: i32, v0, v1: u32) ---
	Uniform3f  :: proc(loc: i32, v0, v1, v2: f32) ---
	Uniform3i  :: proc(loc: i32, v0, v1, v2: i32) ---
	Uniform3ui :: proc(loc: i32, v0, v1, v2: u32) ---
	Uniform4f  :: proc(loc: i32, v0, v1, v2, v3: f32) ---
	Uniform4i  :: proc(loc: i32, v0, v1, v2, v3: i32) ---
	Uniform4ui :: proc(loc: i32, v0, v1, v2, v3: u32) ---

	DrawArrays :: proc(mode: DrawMode, first: i32, count: u32) ---

	GetError :: proc() -> u32 ---
}

@(objc_class="NSOpenGLPixelFormat")
NSOpenGLPixelFormat :: struct {using _: NS.Object }

@(objc_class="CustomOpenGLView")
CustomOpenGLView :: struct {using _: NS.Object }


GL_COLOR_BUFFER_BIT :: 0x00004000

BufferTarget :: enum u32 {
	ARRAY_BUFFER = 0x8892,
	ELEMENT_ARRAY_BUFFER = 0x8893,
}

BufferUsage :: enum u32 {
	STREAM_DRAW = 0x88E0,
	STATIC_DRAW = 0x88E4,
	DYNAMIC_DRAW = 0x88E8,
}

ShaderParams :: enum u32 {
	SHADER_TYPE = 0x8B4F,
	DELETE_STATUS = 0x8B80,
	COMPILE_STATUS = 0x8B81,
	INFO_LOG_LENGTH = 0x8B84,
	SHADER_SOURCE_LENGTH = 0x8B88,
}

ProgramParams :: enum u32 {
	DELETE_STATUS = 0x8B80,
	LINK_STATUS = 0x8B82,
	VALIDATE_STATUS = 0x8B83,
	INFO_LOG_LENGTH = 0x8B84,
	PROGRAM_BINARY_LENGTH = 0x8741,
}

ShaderType :: enum u32 {
	FRAGMENT_SHADER = 0x8B30,
	VERTEX_SHADER = 0x8B31,
	COMPUTE_SHADER = 0x91B9,
}

Type :: enum u32 {
	BYTE = 5120,
	UNSIGNED_BYTE = 5121,
	SHORT = 5122,
	UNSIGNED_SHORT = 5123,
	INT = 5124,
	UNSIGNED_INT = 5125,
	FLOAT = 5126,
	HALF_FLOAT = 5131,
	DOUBLE = 5130,
}

DrawMode :: enum u32 {
	POINTS = 0x0000,
	LINES = 0x0001,
	LINE_LOOP = 0x0002,
	LINE_STRIP = 0x0003,
	TRIANGLES = 0x0004,
	TRIANGLE_STRIP = 0x0005,
	TRIANGLE_FAN = 0x0006,
	LINES_ADJACENCY = 0x000A,
	LINE_STRIP_ADJACENCY = 0x000B,
	TRIANGLES_ADJACENCY = 0x000C,
	TRIANGLE_STRIP_ADJACENCY = 0x000D,
	PATCHES = 0x000E,
}

callback :: #type proc()

Window :: struct {
	os_window: ^NS.Window,
	glView: ^CustomOpenGLView,
	glContext: ^NS.Object,

	// Needed for 2D drawing functions to operate
	d2_program: u32, // Opengl program for drawing in 2d
	d2_vao: u32,
	d2_vbo: u32,
	d2_loc_uni_window_size: i32,
	d2_color: i32,

	on_render: callback,
	position: [2]f32,
	size: [2]f32,
	mouse: [2]f32,
	buttons: [3]bool,
}


// Global state
app: ^NS.Application
delegate: ^NS.WindowDelegate
GlViewClass: NS.Class
view2window: map[^intrinsics.objc_object]Window // TODO this will invalidate pointers if many windows are created.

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
	curr_window = &view2window[self]
    intrinsics.objc_send(nil, curr_window.glContext, "makeCurrentContext")
	if curr_window.on_render != nil {
		context = runtime.default_context()
		curr_window.on_render()
		flush()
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

compile_shader :: proc (type: ShaderType, code: cstring) -> u32 {
	shader := CreateShader(type)
	assert(GetError() == 0)

	src := []cstring{code}
	ShaderSource(shader, 1, auto_cast raw_data(src), nil)
	assert(GetError() == 0)

	CompileShader(shader)
	assert(GetError() == 0)

	compile_ok: bool
	GetShaderiv(shader, .COMPILE_STATUS, &compile_ok)
	if !compile_ok {
		compilation_message: [1024]u8
		GetShaderInfoLog(shader, len(compilation_message), nil, &compilation_message[0])
		fmt.println("Shader compilation error:")
		fmt.println(transmute(string)compilation_message[:])
	}

	return shader
}

make_program :: proc (vshader: cstring, fshader: cstring) -> u32 {
	vshader := compile_shader(.VERTEX_SHADER, vshadercode)
	defer DeleteShader(vshader)
	fshader := compile_shader(.FRAGMENT_SHADER, fshadercode)
	defer DeleteShader(fshader)

	program := CreateProgram(); assert(GetError() == 0)
	AttachShader(program, vshader); assert(GetError() == 0)
	AttachShader(program, fshader); assert(GetError() == 0)
	LinkProgram(program); assert(GetError() == 0)

	link_ok: bool
	GetProgramiv(program, .LINK_STATUS, &link_ok)
	if !link_ok {
		compilation_message: [1024]u8
		GetProgramInfoLog(program, len(compilation_message), nil, &compilation_message[0])
		fmt.println("Program link error:")
		fmt.println(transmute(string)compilation_message[:])
	}

	return program
}

vao, vbo: u32

vshadercode :: `
#version 410 core
uniform vec2 window_size;
layout (location = 0) in vec2 position; // in window pixel space
layout (location = 1) in uvec4 color;

out vec4 fcolor;

void main()
{
	float x = mix(-1.0, 1.0, position.x/window_size.x);
	float y = mix(1.0, -1.0, position.y/window_size.y);
    gl_Position = vec4(x, y, 0, 1.0);
	fcolor = vec4(color) / 255.0;
}
`

fshadercode :: `
#version 410 core
in vec4 fcolor;
out vec4 FragColor;

void main()
{
    FragColor = fcolor;
}
`


prepare_opengl :: proc "c" (self: ^intrinsics.objc_object, _cmd: rawptr) {
	context = runtime.default_context()
    glContext := intrinsics.objc_send(^NS.Object, cast(^NS.Object)cast(uintptr)self, "openGLContext")
	curr_window = &view2window[self]
	update_window_size_and_position(curr_window)

	curr_window.d2_program = make_program(vshadercode, fshadercode)
	GenVertexArrays(1, &curr_window.d2_vao); assert(GetError() == 0)
	BindVertexArray(curr_window.d2_vao); assert(GetError() == 0)
	GenBuffers(1, &curr_window.d2_vbo); assert(GetError() == 0)
	BindBuffer(.ARRAY_BUFFER, curr_window.d2_vbo); assert(GetError() == 0)
	VertexAttribPointer(0, 2, .FLOAT, false, size_of(ShapePoint), 0); assert(GetError() == 0)
	VertexAttribPointer(1, 4, .UNSIGNED_BYTE, false, size_of(ShapePoint), 2*size_of(f32)); assert(GetError() == 0)
	EnableVertexAttribArray(0)
	EnableVertexAttribArray(1)

	curr_window.d2_loc_uni_window_size = GetUniformLocation(curr_window.d2_program, "window_size")
	curr_window.d2_color = GetUniformLocation(curr_window.d2_program, "color")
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
	fmt.println("type", event->type(), event->characters()->odinString(), event->modifierFlags())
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
		display_link: rawptr
		DisplayLinkCreateWithActiveCGDisplays(&display_link)
		DisplayLinkSetOutputCallback(display_link, auto_cast display_link_cb, nil)
		DisplayLinkStart(display_link)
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

on_close :: proc() {
}

set_title :: proc (w: ^Window, title: string) {
	s := NS.String_alloc()
	s = s->initWithOdinString(title)
	w.os_window->setTitle(s)
	s->release()
}

clear_background :: proc(color: [4]u8) {
	ClearColor(f32(color.r), f32(color.g), f32(color.b), f32(color.a))
	Clear(GL_COLOR_BUFFER_BIT)
}

Shape:: struct {
	num_points: u32,
}

ShapePoint :: struct {
	x, y: f32,
	r, g, b, a: u8,
}

todo_shapes: [dynamic]f32
points: [1000]ShapePoint
free_points := points[:]

BLACK :: [4]u8{  0,   0,   0, 255}
  RED :: [4]u8{255,   0,   0, 255}
GREEN :: [4]u8{  0, 255,   0, 255}
 BLUE :: [4]u8{  0,   0, 255, 255}


draw_rect :: proc(x, y, w, h: f32, c: [4]u8) {
	if len(free_points) < 6 { flush() }
	free_points[0] = {x, y, c.r, c.g, c.b, c.a}
	free_points[1] = {x, y+h, c.r, c.g, c.b, c.a}
	free_points[2] = {x+w, y+h, c.r, c.g, c.b, c.a}
	free_points[3] = {x, y, c.r, c.g, c.b, c.a}
	free_points[4] = {x+w, y+h, c.r, c.g, c.b, c.a}
	free_points[5] = {x+w, y, c.r, c.g, c.b, c.a}
	free_points = free_points[6:]
}

flush :: proc() {
	BindVertexArray(curr_window.d2_vao)
	BufferData(.ARRAY_BUFFER, i64(len(points)-len(free_points)) * size_of(ShapePoint), &points, .DYNAMIC_DRAW); assert(GetError() == 0)
	UseProgram(curr_window.d2_program)
	Uniform2f(curr_window.d2_loc_uni_window_size, curr_window.size.x, curr_window.size.y)
	DrawArrays(.TRIANGLES, 0, u32(len(points)-len(free_points)))
	free_points = points[:]
}
