package glass

import "base:intrinsics"
import "base:runtime"
import "core:strings"
import "core:dynlib"
import "core:unicode/utf8"
import NS "vendor:darwin/AppKit"
import ObjC "core:sys/darwin/ObjectiveC"
import CV "vendor:darwin/CoreVideo"
import gl "vendor:OpenGL"

foreign import CG "system:CoreGraphics.framework"
@(link_prefix="CG")
foreign CG {
	DisplayHideCursor :: proc(display: u32) -> i32 ---
	DisplayShowCursor :: proc(display: u32) -> i32 ---
	WarpMouseCursorPosition :: proc(new_position: NS.Point) -> i32 ---
	AssociateMouseAndMouseCursorPosition :: proc(connected: b32) -> i32 ---
	MainDisplayID :: proc() -> u32 ---
	DisplayBounds :: proc(display: u32) -> NS.Rect ---
}

@(objc_class="NSOpenGLPixelFormat")
NSOpenGLPixelFormat :: struct {using _: NS.Object }

@(objc_class="CustomOpenGLView")
CustomOpenGLView :: struct {using _: NS.Object }

_Window :: struct {
	os_window: ^NS.Window,
	glView: ^CustomOpenGLView,
	glContext: ^NS.Object,
	menu: ^NS.Menu, // Built by popup_menu, waiting for macos_cb_show_menu
	menu_at: NS.Point,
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
	w.position.y = f32(sframe.size.height - winframe.origin.y - viewframe.size.height) * w.scale
	w.size.x = f32(viewframe.size.width) * w.scale
	w.size.y = f32(viewframe.size.height) * w.scale
	w.outer_size.x = f32(winframe.size.width) * w.scale
	w.outer_size.y = f32(winframe.size.height) * w.scale
	w.titlebar.x = w.outer_size.x
	w.titlebar.y = w.outer_size.y - w.size.y
}

macos_cb_resize_or_move :: proc (notif: ^NS.Notification) {
	notif_window := notif->object()
	for _, &window in view2window {
		if window.os_window != notif_window { continue }
		update_window_size_and_position(window)
		break
	}
}

macos_cb_close :: proc(notif: ^NS.Notification) {
	context = runtime.default_context()
	notif_window := notif->object()
	for _, &window in view2window {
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

// macOS virtual key codes are positional: they name a physical key on an ANSI
// board, not the character it produces, so this table is layout-independent in
// the same way MapVirtualKey(VSC_TO_VK_EX) is on Windows. Codes left at 0 have
// no Key for them: the keypad, the ISO section key, fn, F13-F20, and
// home/end/page up/page down, which the Key enum does not have at all.
@(private="file")
keycode_to_key := [128]Key{
	 0 = .A,   1 = .S,   2 = .D,   3 = .F,   4 = .H,   5 = .G,   6 = .Z,   7 = .X,
	 8 = .C,   9 = .V,  11 = .B,  12 = .Q,  13 = .W,  14 = .E,  15 = .R,  16 = .Y,
	17 = .T,  31 = .O,  32 = .U,  34 = .I,  35 = .P,  37 = .L,  38 = .J,  40 = .K,
	45 = .N,  46 = .M,

	18 = .num1, 19 = .num2, 20 = .num3, 21 = .num4, 22 = .num6,
	23 = .num5, 25 = .num9, 26 = .num7, 28 = .num8, 29 = .num0,

	24 = .equals,        27 = .minus,      30 = .right_bracket, 33 = .left_bracket,
	39 = .quote,         41 = .semicolon,  42 = .back_slash,    43 = .comma,
	44 = .forward_slash, 47 = .dot,        50 = .apostrophe, // 50 is grave, like VK_OEM_3

	36 = .enter, 48 = .tab,       49 = .space, 51 = .backspace,
	53 = .escape, 76 = .enter, // 76 is the keypad enter
	114 = .insert,   // Help, which sits where Insert does on a PC board
	117 = .delete,   // forward delete

	123 = .arrow_left, 124 = .arrow_right, 125 = .arrow_down, 126 = .arrow_up,

	// flagsChanged: carries the real up/down state for these; the codes only
	// say which physical key moved.
	54 = .right_windows_key, 55 = .left_windows_key, 56 = .left_shift,
	57 = .capslock,          58 = .left_alt,         59 = .left_control,
	60 = .right_shift,       61 = .right_alt,        62 = .right_control,

	122 = .f1,  120 = .f2,  99 = .f3, 118 = .f4,  96 = .f5,  97 = .f6,
	 98 = .f7,  100 = .f8, 101 = .f9, 109 = .f10, 103 = .f11, 111 = .f12,
}

// Registered for keyDown:, keyUp: and flagsChanged:, all of which are "v@:@":
// self, _cmd, the event. Note _cmd is ^objc_selector, not objc_selector --
// the latter is an empty struct, so by value it is zero-sized and takes no
// register at all, which silently shifts every argument after it.
macos_cb_key :: proc "c" (self: ^intrinsics.objc_object, _cmd: ^intrinsics.objc_selector, event: ^NS.Event) {
	context = runtime.default_context()
	for view, &window in view2window {
		if view != self { continue }
		curr_window = window
	}
	w := curr_window

	type := event->type()

	if type == .FlagsChanged {
		// Bits 0-6 and 13 are the device-dependent masks, the only ones that
		// tell the two sides apart. The documented NSEventModifierFlag values
		// start at bit 16 and are side-agnostic.
		flags := transmute(uint)event->modifierFlags()
		w.key_down[Key.left_control]      = (flags >>  0) & 1 != 0
		w.key_down[Key.left_shift]        = (flags >>  1) & 1 != 0
		w.key_down[Key.right_shift]       = (flags >>  2) & 1 != 0
		w.key_down[Key.left_windows_key]  = (flags >>  3) & 1 != 0
		w.key_down[Key.right_windows_key] = (flags >>  4) & 1 != 0
		w.key_down[Key.left_alt]          = (flags >>  5) & 1 != 0
		w.key_down[Key.right_alt]         = (flags >>  6) & 1 != 0
		w.key_down[Key.right_control]     = (flags >> 13) & 1 != 0
		w.key_down[Key.capslock]          = (flags >> 16) & 1 != 0

		w.key_down[Key.control]     = w.key_down[Key.left_control]     || w.key_down[Key.right_control]
		w.key_down[Key.shift]       = w.key_down[Key.left_shift]       || w.key_down[Key.right_shift]
		w.key_down[Key.windows_key] = w.key_down[Key.left_windows_key] || w.key_down[Key.right_windows_key]
		w.key_down[Key.alt]         = w.key_down[Key.left_alt]         || w.key_down[Key.right_alt]
		return
	}

	down := type == .KeyDown
	key := keycode_to_key[event->keyCode() & 0x7f]
	w.key_down[key] = down

	if w.on_text_event == nil { return }

	ch: rune
	if down {
		// characters() is what this key types under the user's layout, with
		// Control already folded into a control character (^A -> 1, ^S -> 19),
		// which is what ToUnicode hands us on Windows. Arrows, F-keys and the
		// rest come back as private-use code points instead of "no character",
		// so those fold back to 0 to match Windows' n == 0.
		if s := event->characters(); s != nil {
			if str := s->odinString(); len(str) > 0 {
				r, _ := utf8.decode_rune_in_string(str)
				switch {
				// Arrows, F-keys, home/end, forward delete.
				case r >= 0xF700 && r <= 0xF8FF: ch = 0
				// Cocoa sends DEL for the backspace key, ToUnicode sends BS.
				case r == 0x7f: ch = '\b'
				// The keypad's enter, which Windows reports as a plain Return.
				case r == 0x03: ch = '\r'
				case: ch = r
				}
			}
		}
	}

	w.on_text_event(Text_Event{
		language_rune = ch,
		simple_key    = key,
		is_repeat     = bool(event->isARepeat()),
		down          = down,
	})
}

macos_cb_mouse :: proc "c" (self: ^intrinsics.objc_object, _cmd: ^intrinsics.objc_selector, event: ^NS.Event) {
	for view, &window in view2window {
		if view != self { continue }
		curr_window = window
	}

	#partial switch event->type() {
		case .LeftMouseDown, .RightMouseDown, .OtherMouseDown:
			curr_window.pointer.buttons[event->buttonNumber()] = true
		case .LeftMouseUp, .RightMouseUp, .OtherMouseUp:
			curr_window.pointer.buttons[event->buttonNumber()] = false
		case .MouseMoved, .LeftMouseDragged, .RightMouseDragged:
			pos := event->locationInWindow()
			curr_window.pointer.pos = [2]f32{f32(pos.x)*curr_window.scale, f32(curr_window.size.y)-f32(pos.y)*curr_window.scale}
			curr_window.pointer.dpos = {f32(event->deltaX()), f32(event->deltaY())}*curr_window.scale
		case .ScrollWheel:
			delta := [2]f32{f32(event->scrollingDeltaX()), f32(event->scrollingDeltaY())}
			if event->hasPreciseScrollingDeltas() {
				curr_window.pointer.scroll_pixels += delta * curr_window.scale
			} else {
				curr_window.pointer.scroll_lines += delta
			}
	}

}

// Showing a menu runs AppKit's own event loop until it closes. popup_menu is
// called from on_render, i.e. from inside drawRect:, so it only builds the
// menu and leaves this to run it on the next run loop pass, once drawing is done.
macos_cb_show_menu :: proc "c" (self: ^intrinsics.objc_object, _cmd: ^intrinsics.objc_selector) {
	w := view2window[self]
	menu := w.menu
	if menu == nil { return } // popup_menu was called more than once in a frame
	w.menu = nil
	// The menu's event loop is about to swallow the mouse-up that would clear
	// these, which would leave the button that opened it stuck down. Clearing
	// after popUp returns is too late: we keep rendering while the menu is open,
	// and the chosen item's action can reach on_render before popUp returns.
	w.pointer.buttons = {}
	menu->popUpMenuPositioningItem(nil, w.menu_at, auto_cast w.glView)
	menu->release()
}

macos_cb_menu_item :: proc "c" (self: ^intrinsics.objc_object, _cmd: ^intrinsics.objc_selector, item: ^NS.MenuItem) {
	w := view2window[self]
	w.menu_choice = int(item->tag())
	intrinsics.objc_send(nil, cast(^NS.Object)self, "setNeedsDisplay:", cast(bool)true)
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
		GlViewClass = ObjC.objc_allocateClassPair(intrinsics.objc_find_class("NSOpenGLView"), "CustomOpenGLView", 0)
		ObjC.class_addMethod(GlViewClass, ObjC.sel_registerName("drawRect:"), auto_cast macos_cb_drawrect, "v@:{CGRect={CGPoint=dd}{CGSize=dd}}")
		ObjC.class_addMethod(GlViewClass, ObjC.sel_registerName("prepareOpenGL"), auto_cast prepare_opengl, "v@:")
		ObjC.class_addMethod(GlViewClass, ObjC.sel_registerName("markNeedsDisplay"), auto_cast mark_needs_display, "v@:")
		ObjC.class_addMethod(GlViewClass, ObjC.sel_registerName("acceptsFirstResponder"), auto_cast macos_return_true_lol, "B@:")
		ObjC.class_addMethod(GlViewClass, ObjC.sel_registerName("keyDown:"), auto_cast macos_cb_key, "v@:@")
		ObjC.class_addMethod(GlViewClass, ObjC.sel_registerName("flagsChanged:"), auto_cast macos_cb_key, "v@:@")
		ObjC.class_addMethod(GlViewClass, ObjC.sel_registerName("keyUp:"), auto_cast macos_cb_key, "v@:@")
		ObjC.class_addMethod(GlViewClass, ObjC.sel_registerName("mouseDown:"), auto_cast macos_cb_mouse, "v@:@")
		ObjC.class_addMethod(GlViewClass, ObjC.sel_registerName("rightMouseDown:"), auto_cast macos_cb_mouse, "v@:@")
		ObjC.class_addMethod(GlViewClass, ObjC.sel_registerName("otherMouseDown:"), auto_cast macos_cb_mouse, "v@:@")
		ObjC.class_addMethod(GlViewClass, ObjC.sel_registerName("mouseUp:"), auto_cast macos_cb_mouse, "v@:@")
		ObjC.class_addMethod(GlViewClass, ObjC.sel_registerName("rightMouseUp:"), auto_cast macos_cb_mouse, "v@:@")
		ObjC.class_addMethod(GlViewClass, ObjC.sel_registerName("otherMouseUp:"), auto_cast macos_cb_mouse, "v@:@")
		ObjC.class_addMethod(GlViewClass, ObjC.sel_registerName("mouseMoved:"), auto_cast macos_cb_mouse, "v@:@")
		ObjC.class_addMethod(GlViewClass, ObjC.sel_registerName("mouseDragged:"), auto_cast macos_cb_mouse, "v@:@")
		ObjC.class_addMethod(GlViewClass, ObjC.sel_registerName("scrollWheel:"), auto_cast macos_cb_mouse, "v@:@")
		ObjC.class_addMethod(GlViewClass, ObjC.sel_registerName("viewDidChangeEffectiveAppearance"), auto_cast macos_cb_theme, "v@:")
		ObjC.class_addMethod(GlViewClass, ObjC.sel_registerName("showMenu"), auto_cast macos_cb_show_menu, "v@:")
		ObjC.class_addMethod(GlViewClass, ObjC.sel_registerName("menuItemSelected:"), auto_cast macos_cb_menu_item, "v@:@")
		ObjC.objc_registerClassPair(GlViewClass)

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
		// ObjC.class_addMethod(delegate_class, ObjC.sel_registerName("timerFired:"), auto_cast macos_timer_cb, "v@:@")
		// timer := intrinsics.objc_send(^NS.Object,
		// 	cast(^NS.Object)cast(uintptr)intrinsics.objc_find_class("NSTimer"),
		// 	"timerWithTimeInterval:target:selector:userInfo:repeats:",
		// 	cast(f64)(0.001),
		// 	cast(^NS.Object)delegate,
		// 	ObjC.sel_registerName("timerFired:"),
		// 	cast(^NS.Object)nil,
		// 	cast(bool)true,
		// )
		// run_loop := intrinsics.objc_send(^NS.Object,
		// 	cast(^NS.Object)cast(uintptr)intrinsics.objc_find_class("NSRunLoop"),
		// 	"currentRunLoop",
		// )
		// mode := NS.String.alloc()->initWithOdinString("kCFRunLoopCommonModes")
		// intrinsics.objc_send(nil, run_loop, "addTimer:forMode:", timer, mode)

		opengl_lib, _ = dynlib.load_library("/System/Library/Frameworks/OpenGL.framework/Versions/A/OpenGL")
		gl.load_up_to(4, 1, auto_cast set_proc_addr)
		dynlib.unload_library(opengl_lib)
	}

	w.os_window = NS.Window.alloc()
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

		59 /* Multisample */,
		55 /* SampleBuffers */, 1,
		56 /* Samples */, 4,

		// 55 /* SampleBuffers */, 0,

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
	// A window's first responder defaults to the window itself, which drops
	// keyDown: on the floor (and beeps). acceptsFirstResponder only says the
	// view is willing; someone still has to hand it over.
	w.os_window->makeFirstResponder(auto_cast w.glView)

	w.os_window->setOpaque(true)
	// w.os_window->setOpaque(false)
	// w.os_window->setBackgroundColor(intrinsics.objc_send(^NS.Color, cast(^NS.Object)cast(uintptr)intrinsics.objc_find_class("NSColor"), "clearColor"))
	// w.os_window->setTitlebarAppearsTransparent(true)

	// Needed for multiple windows
	w.glContext = intrinsics.objc_send(^NS.Object, w.glView, "openGLContext")
	swap_interval: i32 = 0
	intrinsics.objc_send(^NS.Object, w.glContext, "setValues:forParameter:",
		&swap_interval,
		cast(i32)222 /*NSOpenGLCPSwapInterval*/
	)
}

run :: proc() {
	assert(app != nil, "call glass.create_window() first")
	app->run()
}

set_position :: proc(w: ^Window, pos: [2]f32) {
	origin := NS.Point{
		x = NS.Float(pos.x),
		y = NS.Float(pos.y),
	}
	w.os_window->setFrameOrigin(origin)
}

set_size :: proc(w: ^Window, size: [2]f32) {
	update_window_size_and_position(w)
	frame := NS.Rect{
		origin = {
			x = NS.Float(w.position.x),
			y = NS.Float(w.position.y),
		},
		size = {
			width = NS.Float(size.x / w.scale),
			height = NS.Float((size.y + w.titlebar.y) / w.scale),
		},
	}
	w.os_window->setFrame(frame, false)
}

set_title :: proc(w: ^Window, title: string) {
	s := NS.String.alloc()
	s = s->initWithOdinString(title)
	w.os_window->setTitle(s)
	s->release()
}

// Shows a native context menu with its top-left corner at pos, in the same
// pixels as pointer.pos. An empty string is a separator. If the user picks an
// item, its index into items shows up in w.menu_choice on a later render.
popup_menu :: proc(w: ^Window, items: []string, pos: [2]f32) {
	if w.menu != nil { w.menu->release() }
	w.menu = NS.Menu.alloc()->init()
	for title, i in items {
		if title == "" {
			w.menu->addItem(NS.MenuItem_separatorItem())
			continue
		}
		s := NS.String.alloc()->initWithOdinString(title)
		item := NS.MenuItem.alloc()->initWithTitle(s, intrinsics.objc_find_selector("menuItemSelected:"), NS.AT(""))
		s->release()
		// autoenablesItems greys out any item whose target can't answer its action.
		item->setTarget(auto_cast w.glView)
		item->setTag(NS.Integer(i))
		w.menu->addItem(item)
		item->release()
	}
	// NSOpenGLView isn't flipped: points, measured up from the bottom.
	w.menu_at = {NS.Float(pos.x / w.scale), NS.Float((w.size.y - pos.y) / w.scale)}
	intrinsics.objc_send(nil, w.glView, "performSelector:withObject:afterDelay:",
		intrinsics.objc_find_selector("showMenu"), cast(^NS.Object)nil, cast(NS.TimeInterval)0)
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
	WarpMouseCursorPosition(NS.Point{NS.Float(pos.x), NS.Float(pos.y)})
}
