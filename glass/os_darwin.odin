package glass

import "base:intrinsics"
import "base:runtime"
import "core:math"
import "core:strings"
import "core:dynlib"
import "core:sys/posix"
import NS "vendor:darwin/AppKit"
import ObjC "core:sys/darwin/ObjectiveC"
import gl "vendor:OpenGL"

foreign import CG "system:CoreGraphics.framework"
@(link_prefix="CG")
foreign CG {
	WarpMouseCursorPosition :: proc(new_position: NS.Point) -> i32 ---
	AssociateMouseAndMouseCursorPosition :: proc(connected: b32) -> i32 ---
}

@(objc_class="NSOpenGLPixelFormat")
NSOpenGLPixelFormat :: struct {using _: NS.Object }

@(objc_class="CustomOpenGLView")
CustomOpenGLView :: struct {using _: NS.Object }

_Window :: struct {
	os_window: ^NS.Window,
	glView: ^CustomOpenGLView,
	glContext: ^NS.Object,
	link: ^NS.Object,    // CADisplayLink from the view: ticks on the main thread at the refresh rate of the window's screen
	link_running: bool,
	prepared: bool,      // prepareOpenGL has run, and the app's setup with it
	menu: ^NS.Menu, // Built by popup_menu, waiting for macos_cb_show_menu
	menu_at: NS.Point,
	cursor_hidden: bool, // NSCursor hide/unhide must be balanced
	marked_text: bool,   // an input method is composing
	using headless_window: _Headless_Window, // see headless_darwin.odin
}

// Global state
app: ^NS.Application
delegate: ^NS.WindowDelegate
GlViewClass: NS.Class
view2window: map[^intrinsics.objc_object]^Window

macos_cb_drawrect :: proc "c" (self: ^intrinsics.objc_object, cmd: intrinsics.objc_selector, rect: NS.Rect) {
	draw_now(view2window[self])
}

draw_now :: proc "contextless" (w: ^Window) {
	// The app's frame can resize the window, and AppKit reshapes the view
	// right then: that frame is not over yet, the next tick draws.
	@(static) drawing: bool
	if drawing { return }
	drawing = true
	defer drawing = false
	curr_window = w
	intrinsics.objc_send(nil, w.glContext, "makeCurrentContext")
	if (render()) {
		intrinsics.objc_send(nil, w.glContext, "flushBuffer")
	}
}

/*
Each window has a display link that only runs while the window wants frames.
An event after an idle period draws right away rather than at the next
refresh, and starts the link; the link then draws once per refresh for as
long as a frame is still wanted, and pauses itself when one is not.
*/
@(private)
_wake :: proc "contextless" (w: ^Window) {
	if headless { return } // the loop sees frame_wanted
	if w.link_running || w.link == nil { return }
	intrinsics.objc_send(nil, w.glView, "setNeedsDisplay:", cast(bool)true)
	intrinsics.objc_send(nil, w.link, "setPaused:", cast(bool)false)
	w.link_running = true
}

// The display link's tick, on the main thread. The frame is drawn here and
// now, not left to AppKit's display pass (setNeedsDisplay:): that pass comes
// when it comes, a little after the tick or a little later, and a frame that
// misses a refresh waits a whole one, so frames came unevenly. drawRect: is
// still for what AppKit asks for itself, and for the first frame after idle.
// Until the view is prepared it is AppKit's too: the link can tick before
// prepareOpenGL, and the app's setup has not run then.
macos_cb_tick :: proc "c" (self: ^intrinsics.objc_object, _cmd: ^intrinsics.objc_selector, link: ^NS.Object) {
	w := view2window[self]
	if w == nil { return }
	w.refresh = f32(intrinsics.objc_send(f64, link, "targetTimestamp") - intrinsics.objc_send(f64, link, "timestamp"))
	if w.frame_wanted && !w.prepared {
		intrinsics.objc_send(nil, cast(^NS.Object)self, "setNeedsDisplay:", cast(bool)true)
	} else if w.frame_wanted {
		draw_now(w)
	} else {
		intrinsics.objc_send(nil, link, "setPaused:", cast(bool)true)
		w.link_running = false
	}
}

@(private)
_wake_at :: proc(w: ^Window, after_seconds: f32) {
	if headless { return } // the loop sees wake_at
	// One pending timer per window: the earlier request replaces the later.
	intrinsics.objc_send(nil, ns_class("NSObject"), "cancelPreviousPerformRequestsWithTarget:selector:object:",
		cast(^NS.Object)w.glView, intrinsics.objc_find_selector("glassWake"), cast(^NS.Object)nil)
	intrinsics.objc_send(nil, w.glView, "performSelector:withObject:afterDelay:",
		intrinsics.objc_find_selector("glassWake"), cast(^NS.Object)nil, cast(NS.TimeInterval)after_seconds)
}

macos_cb_wake :: proc "c" (self: ^intrinsics.objc_object, _cmd: ^intrinsics.objc_selector) {
	w := view2window[self]
	if w == nil { return }
	w.wake_at = {}
	want_frame(w)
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
	w.window_controls = 0
	if w.options.unified_titlebar {
		place_window_controls(w)
		// The title bar is still there, drawn over the top of the view.
		layout := intrinsics.objc_send(NS.Rect, w.os_window, "contentLayoutRect")
		w.titlebar.y = f32(winframe.size.height - layout.size.height) * w.scale
		close := intrinsics.objc_send(^NS.Object, w.os_window, "standardWindowButton:", NS.UInteger(0))
		zoom  := intrinsics.objc_send(^NS.Object, w.os_window, "standardWindowButton:", NS.UInteger(2))
		if close != nil && zoom != nil {
			in_window :: proc "contextless" (v: ^NS.Object) -> NS.Rect {
				return intrinsics.objc_send(NS.Rect, v, "convertRect:toView:", intrinsics.objc_send(NS.Rect, v, "bounds"), cast(^NS.Object)nil)
			}
			c, z := in_window(close), in_window(zoom)
			w.window_controls = [4]f32{
				f32(c.origin.x),
				f32(winframe.size.height - c.origin.y - c.size.height),
				f32(z.origin.x + z.size.width - c.origin.x),
				f32(c.size.height),
			} * w.scale
		}
	}
}

// Moves the window buttons to the middle of a top bar options.titlebar_height
// tall. AppKit puts them back whenever it lays the title bar out again (on
// resize, a new title, the end of full screen), so this runs after each. The
// view holding them grows to the bar's height: a button moved outside it would
// draw but not take clicks.
@(private)
place_window_controls :: proc "contextless" (w: ^Window) {
	h := NS.Float(w.options.titlebar_height)
	if h <= 0 { return }
	FULL_SCREEN :: NS.UInteger(1 << 14) // its buttons are in a bar of their own
	if intrinsics.objc_send(NS.UInteger, w.os_window, "styleMask") & FULL_SCREEN != 0 { return }
	buttons: [3]^NS.Object // close, minimize, zoom
	for &b, i in buttons {
		b = intrinsics.objc_send(^NS.Object, w.os_window, "standardWindowButton:", NS.UInteger(i))
		if b == nil { return }
	}
	frame :: proc "contextless" (v: ^NS.Object) -> NS.Rect { return intrinsics.objc_send(NS.Rect, v, "frame") }
	container := intrinsics.objc_send(^NS.Object, intrinsics.objc_send(^NS.Object, buttons[0], "superview"), "superview")
	if container == nil { return }
	// A layout still pending would put them back after this.
	intrinsics.objc_send(nil, container, "layoutSubtreeIfNeeded")
	first := frame(buttons[0])
	step := frame(buttons[1]).origin.x - first.origin.x
	margin := math.round((h - first.size.height) / 2)
	c := frame(container)
	c.size.height = h
	c.origin.y = frame(w.os_window).size.height - h // AppKit's y goes up
	intrinsics.objc_send(nil, container, "setFrame:", c)
	for b, i in buttons {
		intrinsics.objc_send(nil, b, "setFrameOrigin:", NS.Point{margin + NS.Float(i) * step, margin})
	}
}

// The Window of an NSWindow, through its content view.
@(private)
window_of :: proc "contextless" (os_window: rawptr) -> ^Window {
	return view2window[intrinsics.objc_send(^intrinsics.objc_object, cast(^NS.Object)os_window, "contentView")]
}

macos_cb_resize_or_move :: proc (notif: ^NS.Notification) {
	w := window_of(notif->object())
	if w == nil { return }
	update_window_size_and_position(w)
	want_frame(w)
}

macos_cb_focus :: proc (notif: ^NS.Notification) {
	w := window_of(notif->object())
	if w == nil { return }
	w.focused = intrinsics.objc_send(bool, w.os_window, "isKeyWindow")
	// Keys released while another window had focus never send keyUp: here.
	if !w.focused {
		w.key_down = {}
		w.modifiers = {}
		w.pointer.buttons = {}
	}
	want_frame(w)
}

macos_cb_should_close :: proc (sender: ^NS.Window) -> bool {
	w := window_of(sender)
	if w == nil || w.on_close == nil { return true }
	curr_window = w
	context = w.odin_context
	return w.on_close()
}

macos_cb_close :: proc(notif: ^NS.Notification) {
	w := window_of(notif->object())
	if w == nil { return }
	intrinsics.objc_send(nil, w.link, "invalidate")
	intrinsics.objc_send(nil, w.link, "release")
	w.link = nil
	delete_key(&view2window, cast(^intrinsics.objc_object)w.glView)
	// run() returns once the event that closed the last window is done.
	if len(view2window) == 0 { app->stop(nil) }
}

prepare_opengl :: proc "c" (self: ^intrinsics.objc_object, _cmd: rawptr) {
	curr_window = view2window[self]
	context = curr_window.odin_context

	update_window_size_and_position(curr_window)
	if curr_window.setup != nil {
		curr_window.setup()
	}
	curr_window.prepared = true
}

// NSOpenGLView's surface has just changed size. Until something is drawn into
// it the window shows it empty, so a frame is drawn now rather than at the
// next tick.
macos_cb_reshape :: proc "c" (self: ^intrinsics.objc_object, _cmd: rawptr) {
	w := view2window[self]
	if w == nil || !w.prepared { return }
	intrinsics.objc_send(nil, w.glContext, "update")
	update_window_size_and_position(w)
	w.frame_wanted = true
	draw_now(w)
}

macos_cb_theme :: proc "c" (self: ^intrinsics.objc_object, _cmd: rawptr) {
	curr_window = view2window[self]
	appearance := intrinsics.objc_send(^NS.Object, cast(^NS.Object)self, "effectiveAppearance")
	ns_name := intrinsics.objc_send(^NS.String, appearance, "name") // not ours to release
	curr_window.theme = .Dark if strings.index(ns_name->odinString(), "Dark") >= 0 else .Light
	want_frame(curr_window)
}

macos_return_true_lol :: proc "c" (self: ^intrinsics.objc_object, _cmd: ^intrinsics.objc_selector, event: ^NS.Event) -> bool {
    return cast(bool)true
}

// macOS virtual key codes are positional: they name a physical key on an ANSI
// board, not the character it produces, so this table is layout-independent in
// the same way MapVirtualKey(VSC_TO_VK_EX) is on Windows. Codes left at .none
// have no Key for them: the keypad, the ISO section key, fn and F13-F20.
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
	115 = .home, 119 = .end, 116 = .page_up, 121 = .page_down,

	// flagsChanged: carries the real up/down state for these; the codes only
	// say which physical key moved.
	54 = .right_super, 55 = .left_super, 56 = .left_shift,
	57 = .capslock,          58 = .left_alt,         59 = .left_control,
	60 = .right_shift,       61 = .right_alt,        62 = .right_control,

	122 = .f1,  120 = .f2,  99 = .f3, 118 = .f4,  96 = .f5,  97 = .f6,
	 98 = .f7,  100 = .f8, 101 = .f9, 109 = .f10, 103 = .f11, 111 = .f12,
}

@(private="file")
modifiers_of :: proc "contextless" (event: ^NS.Event) -> (mods: Modifiers) {
	flags := transmute(uint)event->modifierFlags() // NSEventModifierFlag*
	if flags & (1 << 17) != 0 { mods += {.Shift} }
	if flags & (1 << 18) != 0 { mods += {.Control} }
	if flags & (1 << 19) != 0 { mods += {.Alt} }
	if flags & (1 << 20) != 0 { mods += {.Super} }
	return
}

// Registered for keyDown:, keyUp: and flagsChanged:, all of which are "v@:@":
// self, _cmd, the event. Note _cmd is ^objc_selector, not objc_selector --
// the latter is an empty struct, so by value it is zero-sized and takes no
// register at all, which silently shifts every argument after it.
macos_cb_key :: proc "c" (self: ^intrinsics.objc_object, _cmd: ^intrinsics.objc_selector, event: ^NS.Event) {
	w := view2window[self]
	if w == nil { return }
	curr_window = w
	type := event->type()

	if type == .FlagsChanged {
		// Bits 0-6 and 13 are the device-dependent masks, the only ones that
		// tell the two sides apart. The documented NSEventModifierFlag values
		// start at bit 16 and are side-agnostic.
		flags := transmute(uint)event->modifierFlags()
		bits := [?]struct{key: Key, bit: uint}{
			{.left_control, 0}, {.left_shift, 1}, {.right_shift, 2}, {.left_super, 3}, {.right_super, 4},
			{.left_alt, 5}, {.right_alt, 6}, {.right_control, 13}, {.capslock, 16},
		}
		mods := modifiers_of(event)
		had_super := .Super in w.modifiers
		for b in bits {
			down := (flags >> b.bit) & 1 != 0
			if down != (b.key in w.key_down) { push_event(w, {kind = .Key_Down if down else .Key_Up, key = b.key, modifiers = mods}) }
		}
		if had_super && .Super not_in mods {
			// AppKit sends no keyUp: for a key let go while Command is held,
			// so anything still down by now would stay down forever.
			stuck := w.key_down - {.capslock, .left_shift, .right_shift, .left_control, .right_control, .left_alt, .right_alt}
			for k in stuck { push_event(w, {kind = .Key_Up, key = k, modifiers = mods}) }
		}
		return
	}

	down := type == .KeyDown
	key := keycode_to_key[event->keyCode() & 0x7f]
	mods := modifiers_of(event)
	push_event(w, {kind = .Key_Down if down else .Key_Up, key = key, repeat = down && bool(event->isARepeat()), modifiers = mods})

	// The text this key types is not ours to work out: the layout, dead keys
	// (option-e, e) and input methods all have a say. AppKit's text input
	// system does that and calls insertText: below with the result. Command
	// shortcuts never type anything.
	if down && .Super not_in mods {
		events := intrinsics.objc_send(^NS.Object, ns_class("NSArray"), "arrayWithObject:", cast(^NS.Object)event)
		intrinsics.objc_send(nil, cast(^NS.Object)self, "interpretKeyEvents:", events)
	}
}

/*
NSTextInputClient, the least of it that makes AppKit treat the view as
something that takes text. Composed text arrives whole through insertText:;
the composition in progress is not shown yet (there is nowhere in the API to
put it), only tracked so the input method knows it has one.
*/
NSRange :: struct { location, length: uint }
@(private="file") NOT_FOUND :: uint(max(int))

macos_cb_insert_text :: proc "c" (self: ^intrinsics.objc_object, _cmd: ^intrinsics.objc_selector, text: ^NS.Object, replacement: NSRange) {
	w := view2window[self]
	if w == nil { return }
	context = w.odin_context
	w.marked_text = false
	// An NSString, or an NSAttributedString from some input methods.
	str := cast(^NS.String)text
	if intrinsics.objc_send(bool, text, "isKindOfClass:", ns_class("NSAttributedString")) {
		str = intrinsics.objc_send(^NS.String, text, "string")
	}
	for r in str->odinString() {
		switch {
		case r < 32, r == 0x7f:           // control characters are keys, not text
		case r >= 0xF700 && r <= 0xF8FF:  // arrows, F-keys: AppKit's private use codes
		// insertText: comes with no event; the modifiers are those of the key that led here.
		case: push_event(w, {kind = .Text, char = r, modifiers = w.modifiers})
		}
	}
}

macos_cb_set_marked_text :: proc "c" (self: ^intrinsics.objc_object, _cmd: ^intrinsics.objc_selector, text: ^NS.Object, selected, replacement: NSRange) {
	w := view2window[self]
	if w == nil { return }
	w.marked_text = intrinsics.objc_send(uint, text, "length") > 0
}
macos_cb_unmark_text :: proc "c" (self: ^intrinsics.objc_object, _cmd: ^intrinsics.objc_selector) {
	if w := view2window[self]; w != nil { w.marked_text = false }
}
macos_cb_has_marked_text :: proc "c" (self: ^intrinsics.objc_object, _cmd: ^intrinsics.objc_selector) -> bool {
	w := view2window[self]
	return w != nil && w.marked_text
}
macos_cb_marked_range :: proc "c" (self: ^intrinsics.objc_object, _cmd: ^intrinsics.objc_selector) -> NSRange {
	w := view2window[self]
	return {0, 1} if w != nil && w.marked_text else {NOT_FOUND, 0}
}
macos_cb_selected_range :: proc "c" (self: ^intrinsics.objc_object, _cmd: ^intrinsics.objc_selector) -> NSRange {
	return {0, 0}
}
macos_cb_valid_attributes :: proc "c" (self: ^intrinsics.objc_object, _cmd: ^intrinsics.objc_selector) -> ^NS.Object {
	return intrinsics.objc_send(^NS.Object, ns_class("NSArray"), "array")
}
macos_cb_attributed_substring :: proc "c" (self: ^intrinsics.objc_object, _cmd: ^intrinsics.objc_selector, range: NSRange, actual: ^NSRange) -> ^NS.Object {
	return nil
}
macos_cb_character_index :: proc "c" (self: ^intrinsics.objc_object, _cmd: ^intrinsics.objc_selector, point: NS.Point) -> uint {
	return 0
}
// Where the input method should put its candidate window: by the pointer,
// for want of knowing where the app's caret is.
macos_cb_first_rect :: proc "c" (self: ^intrinsics.objc_object, _cmd: ^intrinsics.objc_selector, range: NSRange, actual: ^NSRange) -> NS.Rect {
	w := view2window[self]
	if w == nil { return {} }
	frame := w.os_window->frame()
	return {{frame.origin.x + NS.Float(w.pointer.pos.x / w.scale), frame.origin.y + NS.Float((w.size.y - w.pointer.pos.y) / w.scale)}, {1, 16}}
}
// Keys that are editing commands to AppKit (arrows, return, ^A). The app
// already has them as Key_Down; saying nothing here also stops the beep.
macos_cb_do_command :: proc "c" (self: ^intrinsics.objc_object, _cmd: ^intrinsics.objc_selector, selector: rawptr) {}

macos_cb_mouse :: proc "c" (self: ^intrinsics.objc_object, _cmd: ^intrinsics.objc_selector, event: ^NS.Event) {
	w := view2window[self]
	if w == nil { return }
	curr_window = w
	p := w.pointer
	type := event->type()
	mods := modifiers_of(event)
	// A press does not have to follow a move (pens, touch, synthetic events),
	// so every event carries its own position.
	loc := event->locationInWindow()
	pos := [2]f32{f32(loc.x)*w.scale, f32(w.size.y)-f32(loc.y)*w.scale}

	#partial switch type {
		case .LeftMouseDown, .RightMouseDown, .OtherMouseDown:
			b := int(event->buttonNumber())
			if b >= len(p.buttons) { return }
			if b == 0 && w.hit_test != nil {
				context = w.odin_context
				if w.hit_test(pos) == .Caption {
					caption_press(w, event)
					return
				}
			}
			// The OS's click count follows the user's double click settings.
			push_event(w, {kind = .Pointer_Down, pos = pos, modifiers = mods, button = b, clicks = int(event->clickCount())})
		case .LeftMouseUp, .RightMouseUp, .OtherMouseUp:
			b := int(event->buttonNumber())
			if b >= len(p.buttons) || !p.buttons[b] { return } // the press went to the window manager
			push_event(w, {kind = .Pointer_Up, pos = pos, modifiers = mods, button = b})
		case .MouseMoved, .LeftMouseDragged, .RightMouseDragged, .OtherMouseDragged:
			// The deltas are the device's movement, not the change in position:
			// they keep coming while the pointer is locked in place.
			delta := [2]f32{f32(event->deltaX()), f32(event->deltaY())}*w.scale
			push_event(w, {kind = .Pointer_Move, pos = pos, modifiers = mods, delta = delta})
		case .ScrollWheel:
			delta := [2]f32{f32(event->scrollingDeltaX()), f32(event->scrollingDeltaY())}
			momentum := intrinsics.objc_send(NS.UInteger, event, "momentumPhase") != 0
			if event->hasPreciseScrollingDeltas() {
				push_event(w, {kind = .Scroll, pos = pos, modifiers = mods, scroll_pixels = delta * w.scale, momentum = momentum})
			} else {
				push_event(w, {kind = .Scroll, pos = pos, modifiers = mods, scroll_lines = delta})
			}
	}
}

// A press where hit_test said Caption: what the real title bar would do.
@(private="file")
caption_press :: proc(w: ^Window, event: ^NS.Event) {
	if event->clickCount() < 2 {
		intrinsics.objc_send(nil, w.os_window, "performWindowDragWithEvent:", event)
		return
	}
	// System Settings > Desktop & Dock > "Double-click a window's title bar to".
	action := "Maximize"
	defaults := intrinsics.objc_send(^NS.Object, ns_class("NSUserDefaults"), "standardUserDefaults")
	if s := intrinsics.objc_send(^NS.String, defaults, "stringForKey:", NS.AT("AppleActionOnDoubleClick")); s != nil {
		action = s->odinString()
	}
	switch action {
	case "None":
	case "Minimize": intrinsics.objc_send(nil, w.os_window, "performMiniaturize:", cast(^NS.Object)nil)
	case:            intrinsics.objc_send(nil, w.os_window, "performZoom:", cast(^NS.Object)nil)
	}
}

macos_cb_reset_cursor_rects :: proc "c" (self: ^intrinsics.objc_object, _cmd: ^intrinsics.objc_selector) {
	w := view2window[self]
	if w == nil { return }
	bounds := intrinsics.objc_send(NS.Rect, cast(^NS.Object)self, "bounds")
	intrinsics.objc_send(nil, cast(^NS.Object)self, "addCursorRect:cursor:", bounds, ns_cursor(w.cursor))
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
	want_frame(w)
}

opengl_lib: dynlib.Library
set_proc_addr :: proc (ptr: ^rawptr, name: cstring) {
	ptr^ = dynlib.symbol_address(opengl_lib, string(name))
}

_create_window :: proc(w: ^Window) {
	if headless || app == nil && headless_wanted(w.options) {
		headless = true
		headless_create_window(w)
		return
	}
	if app == nil {
		app = NS.Application_sharedApplication() // Slow! 50+ ms
		app->setActivationPolicy(.Regular)
		// NS.Application_setActivationPolicy(app, .Regular)

		// Create a new class derived from NSOpenGLView.
		GlViewClass = ObjC.objc_allocateClassPair(intrinsics.objc_find_class("NSOpenGLView"), "CustomOpenGLView", 0)
		ObjC.class_addMethod(GlViewClass, ObjC.sel_registerName("drawRect:"), auto_cast macos_cb_drawrect, "v@:{CGRect={CGPoint=dd}{CGSize=dd}}")
		ObjC.class_addMethod(GlViewClass, ObjC.sel_registerName("prepareOpenGL"), auto_cast prepare_opengl, "v@:")
		ObjC.class_addMethod(GlViewClass, ObjC.sel_registerName("reshape"), auto_cast macos_cb_reshape, "v@:")
		ObjC.class_addMethod(GlViewClass, ObjC.sel_registerName("glassTick:"), auto_cast macos_cb_tick, "v@:@")
		ObjC.class_addMethod(GlViewClass, ObjC.sel_registerName("acceptsFirstResponder"), auto_cast macos_return_true_lol, "B@:")
		// A click on an inactive window should do what it was aimed at, not just bring the window forward.
		ObjC.class_addMethod(GlViewClass, ObjC.sel_registerName("acceptsFirstMouse:"), auto_cast macos_return_true_lol, "B@:@")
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
		ObjC.class_addMethod(GlViewClass, ObjC.sel_registerName("rightMouseDragged:"), auto_cast macos_cb_mouse, "v@:@")
		ObjC.class_addMethod(GlViewClass, ObjC.sel_registerName("otherMouseDragged:"), auto_cast macos_cb_mouse, "v@:@")
		ObjC.class_addMethod(GlViewClass, ObjC.sel_registerName("scrollWheel:"), auto_cast macos_cb_mouse, "v@:@")
		ObjC.class_addMethod(GlViewClass, ObjC.sel_registerName("viewDidChangeEffectiveAppearance"), auto_cast macos_cb_theme, "v@:")
		ObjC.class_addMethod(GlViewClass, ObjC.sel_registerName("showMenu"), auto_cast macos_cb_show_menu, "v@:")
		ObjC.class_addMethod(GlViewClass, ObjC.sel_registerName("menuItemSelected:"), auto_cast macos_cb_menu_item, "v@:@")
		ObjC.class_addMethod(GlViewClass, ObjC.sel_registerName("glassWake"), auto_cast macos_cb_wake, "v@:")
		ObjC.class_addMethod(GlViewClass, ObjC.sel_registerName("resetCursorRects"), auto_cast macos_cb_reset_cursor_rects, "v@:")

		RANGE :: "{_NSRange=QQ}"
		ObjC.class_addProtocol(GlViewClass, ObjC.objc_getProtocol("NSTextInputClient"))
		ObjC.class_addMethod(GlViewClass, ObjC.sel_registerName("insertText:replacementRange:"), auto_cast macos_cb_insert_text, "v@:@" + RANGE)
		ObjC.class_addMethod(GlViewClass, ObjC.sel_registerName("setMarkedText:selectedRange:replacementRange:"), auto_cast macos_cb_set_marked_text, "v@:@" + RANGE + RANGE)
		ObjC.class_addMethod(GlViewClass, ObjC.sel_registerName("unmarkText"), auto_cast macos_cb_unmark_text, "v@:")
		ObjC.class_addMethod(GlViewClass, ObjC.sel_registerName("hasMarkedText"), auto_cast macos_cb_has_marked_text, "B@:")
		ObjC.class_addMethod(GlViewClass, ObjC.sel_registerName("markedRange"), auto_cast macos_cb_marked_range, RANGE + "@:")
		ObjC.class_addMethod(GlViewClass, ObjC.sel_registerName("selectedRange"), auto_cast macos_cb_selected_range, RANGE + "@:")
		ObjC.class_addMethod(GlViewClass, ObjC.sel_registerName("validAttributesForMarkedText"), auto_cast macos_cb_valid_attributes, "@@:")
		ObjC.class_addMethod(GlViewClass, ObjC.sel_registerName("attributedSubstringForProposedRange:actualRange:"), auto_cast macos_cb_attributed_substring, "@@:" + RANGE + "^" + RANGE)
		ObjC.class_addMethod(GlViewClass, ObjC.sel_registerName("characterIndexForPoint:"), auto_cast macos_cb_character_index, "Q@:{CGPoint=dd}")
		ObjC.class_addMethod(GlViewClass, ObjC.sel_registerName("firstRectForCharacterRange:actualRange:"), auto_cast macos_cb_first_rect, "{CGRect={CGPoint=dd}{CGSize=dd}}@:" + RANGE + "^" + RANGE)
		ObjC.class_addMethod(GlViewClass, ObjC.sel_registerName("doCommandBySelector:"), auto_cast macos_cb_do_command, "v@::")
		ObjC.objc_registerClassPair(GlViewClass)

		delegate = NS.window_delegate_register_and_alloc(
			NS.WindowDelegateTemplate {
				windowDidResize = macos_cb_resize_or_move,
				windowDidMove = macos_cb_resize_or_move,
				windowDidExitFullScreen = macos_cb_resize_or_move,
				windowDidBecomeKey = macos_cb_focus,
				windowDidResignKey = macos_cb_focus,
				windowShouldClose = macos_cb_should_close,
				windowWillClose = macos_cb_close,
			},
			"glassdelegate",
			context
		)

		// A view that takes text gets the press-and-hold accent picker, which
		// replaces key repeat for letters. Editors and games want the repeat.
		defaults := intrinsics.objc_send(^NS.Object, ns_class("NSUserDefaults"), "standardUserDefaults")
		no := intrinsics.objc_send(^NS.Object, ns_class("NSNumber"), "numberWithBool:", cast(bool)false)
		dict := intrinsics.objc_send(^NS.Object, ns_class("NSDictionary"), "dictionaryWithObject:forKey:", no, cast(^NS.Object)NS.AT("ApplePressAndHoldEnabled"))
		intrinsics.objc_send(nil, defaults, "registerDefaults:", dict)

		// RTLD_FIRST: look symbols up in OpenGL itself, not also in everything it
		// links, which makes the ~500 lookups 0.8 ms instead of 22 ms.
		RTLD_FIRST :: posix.RTLD_Flag_Bits(8) // 0x100 on darwin
		opengl_lib = dynlib.Library(posix.dlopen("/System/Library/Frameworks/OpenGL.framework/Versions/A/OpenGL", posix.RTLD_LOCAL + {.NOW, RTLD_FIRST}))
		gl.load_up_to(4, 1, auto_cast set_proc_addr)
		dynlib.unload_library(opengl_lib)
	}

	w.os_window = NS.Window.alloc()
	// TODO options.size is in pixels, but the scale is not known before the window is on a screen.
	width, height := w.options.size.x, w.options.size.y
	if width == 0 { width = 1280 }
	if height == 0 { height = 720 }
	style := NS.WindowStyleMask{.Titled, .Closable, .Miniaturizable, .Resizable}
	if w.options.unified_titlebar { style += {.FullSizeContentView} }
	w.os_window->initWithContentRect({{0,0},{NS.Float(width),NS.Float(height)}}, style, .Buffered, false)
	w.size = [2]f32{width, height}
	if w.options.unified_titlebar {
		intrinsics.objc_send(nil, w.os_window, "setTitlebarAppearsTransparent:", cast(bool)true)
		intrinsics.objc_send(nil, w.os_window, "setTitleVisibility:", NS.Integer(1) /* hidden */)
	}

	w.os_window->setDelegate(delegate)
	w.os_window->setAcceptsMouseMovedEvents(true)
	w.os_window->center()
	_set_title(w, w.options.title)

	// Remember where the window was. AppKit saves the frame (position and size)
	// in the user defaults under the title on every move/resize, and
	// setFrameUsingName: puts it back, kept on a screen that still exists.
	// Centered at options.size until there is a saved frame. The delegate
	// callbacks this triggers see no content view yet and do nothing; the size
	// is read again in prepareOpenGL.
	if w.options.title != "" {
		name := NS.String.alloc()->initWithOdinString(w.options.title)
		intrinsics.objc_send(bool, w.os_window, "setFrameUsingName:", name)
		intrinsics.objc_send(bool, w.os_window, "setFrameAutosaveName:", name)
		name->release()
	}

	// https://leopard-adc.pepas.com/documentation/Cocoa/Reference/ApplicationKit/Classes/NSOpenGLPixelFormat_Class/Reference/Reference.html
	attributes := make([dynamic]i32, 0, 24, context.temp_allocator)
	append(&attributes,
		 5 /* DoubleBuffer */,
		99 /* OpenGLProfile */, 0x4100, /* 4.1 */
		 8 /* ColorSize   */, 24,
		11 /* AlphaSize   */, 8,
	)
	if w.options.depth_bits > 0   { append(&attributes, 12 /* DepthSize */, w.options.depth_bits) }
	if w.options.stencil_bits > 0 { append(&attributes, 13 /* StencilSize */, w.options.stencil_bits) }
	if w.options.msaa_samples > 0 {
		append(&attributes, 59 /* Multisample */, 55 /* SampleBuffers */, 1, 56 /* Samples */, w.options.msaa_samples)
	}
	append(&attributes, 0 /* End */)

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
	// While the window is resized, the last frame stays where it was, pinned
	// to the top left, until one of the new size is drawn. The default
	// stretches it to the new size, which moves and blurs everything.
	intrinsics.objc_send(nil, w.glView, "setWantsLayer:", cast(bool)true)
	intrinsics.objc_send(nil, w.glView, "setLayerContentsPlacement:", NS.Integer(11) /* NSViewLayerContentsPlacementTopLeft */)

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

	// Paced by the screen the window is on, and delivered on the main thread
	// in every run loop mode, so frames keep coming during a resize or a menu.
	assert(intrinsics.objc_send(bool, w.glView, "respondsToSelector:", intrinsics.objc_find_selector("displayLinkWithTarget:selector:")), "glass needs macOS 14 or later")

	// Paced by the screen the window is on, and delivered on the main thread.
	// Common modes, so frames keep coming during a resize or while a menu is
	// open. It has to be the system's own constant: an equal string is not it.
	assert(intrinsics.objc_send(bool, w.glView, "respondsToSelector:", intrinsics.objc_find_selector("displayLinkWithTarget:selector:")), "glass needs macOS 14 or later")
	w.link = intrinsics.objc_send(^NS.Object, w.glView, "displayLinkWithTarget:selector:", cast(^NS.Object)w.glView, intrinsics.objc_find_selector("glassTick:"))
	intrinsics.objc_send(^NS.Object, w.link, "retain")
	intrinsics.objc_send(nil, w.link, "addToRunLoop:forMode:", intrinsics.objc_send(^NS.Object, ns_class("NSRunLoop"), "mainRunLoop"), NS.RunLoopCommonModes)
	w.link_running = true

	// Needed for multiple windows
	w.glContext = intrinsics.objc_send(^NS.Object, w.glView, "openGLContext")
	swap_interval: i32 = 0
	intrinsics.objc_send(^NS.Object, w.glContext, "setValues:forParameter:",
		&swap_interval,
		cast(i32)222 /*NSOpenGLCPSwapInterval*/
	)
}

@(private)
_run :: proc() {
	if headless { headless_run(); return }
	assert(app != nil, "call glass.create_window() first")
	// Started from a terminal, a new app would open behind it.
	intrinsics.objc_send(nil, app, "activateIgnoringOtherApps:", cast(bool)true)
	app->run()
}

@(private)
_close_window :: proc(w: ^Window) {
	if headless { headless_close_window(w); return }
	intrinsics.objc_send(nil, w.os_window, "close")
}

@(private)
_set_position :: proc(w: ^Window, pos: [2]f32) {
	if headless { w.position = pos; return }
	screen := intrinsics.objc_send(^NS.Screen, w.os_window, "screen")
	top_left := NS.Point{NS.Float(pos.x / w.scale), screen->frame().size.height - NS.Float(pos.y / w.scale)}
	intrinsics.objc_send(nil, w.os_window, "setFrameTopLeftPoint:", top_left)
}

@(private)
_set_size :: proc(w: ^Window, size: [2]f32) {
	if headless { headless_set_size(w, size); return }
	intrinsics.objc_send(nil, w.os_window, "setContentSize:", NS.Size{NS.Float(size.x / w.scale), NS.Float(size.y / w.scale)})
}

@(private)
_set_title :: proc(w: ^Window, title: string) {
	if headless { return }
	s := NS.String.alloc()
	s = s->initWithOdinString(title)
	w.os_window->setTitle(s)
	s->release()
	place_window_controls(w)
}

@(private)
_popup_menu :: proc(w: ^Window, items: []string, pos: [2]f32) {
	if headless { return } // no menu to show; nothing is ever picked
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
	// Showing a menu runs its own event loop; not from inside drawRect:.
	intrinsics.objc_send(nil, w.glView, "performSelector:withObject:afterDelay:",
		intrinsics.objc_find_selector("showMenu"), cast(^NS.Object)nil, cast(NS.TimeInterval)0)
}

@(private)
_set_pointer_position :: proc(w: ^Window, pos: [2]f32) {
	if headless { w.pointer.pos = pos; return }
	// Global display points, measured down from the top of the main display.
	p := (w.position + pos) / w.scale
	WarpMouseCursorPosition(NS.Point{NS.Float(p.x), NS.Float(p.y)})
}

@(private)
ns_class :: proc "contextless" (name: cstring) -> ^NS.Object {
	return cast(^NS.Object)cast(uintptr)ObjC.objc_lookUpClass(name)
}

@(private="file")
ns_cursor :: proc "contextless" (cursor: Cursor) -> ^NS.Object {
	c := ns_class("NSCursor")
	// AppKit has had the diagonal resize cursors forever but only made them
	// public in macOS 15; ask before using the old private names.
	diagonal :: proc "contextless" (c: ^NS.Object, nwse: bool) -> ^NS.Object {
		sel := ObjC.sel_registerName("_windowResizeNorthWestSouthEastCursor" if nwse else "_windowResizeNorthEastSouthWestCursor")
		if !intrinsics.objc_send(bool, c, "respondsToSelector:", sel) { return intrinsics.objc_send(^NS.Object, c, "arrowCursor") }
		if nwse { return intrinsics.objc_send(^NS.Object, c, "_windowResizeNorthWestSouthEastCursor") }
		return intrinsics.objc_send(^NS.Object, c, "_windowResizeNorthEastSouthWestCursor")
	}
	switch cursor {
	case .Arrow, .Hidden:     return intrinsics.objc_send(^NS.Object, c, "arrowCursor")
	case .IBeam:              return intrinsics.objc_send(^NS.Object, c, "IBeamCursor")
	case .Pointing_Hand:      return intrinsics.objc_send(^NS.Object, c, "pointingHandCursor")
	case .Crosshair:          return intrinsics.objc_send(^NS.Object, c, "crosshairCursor")
	case .Grab:               return intrinsics.objc_send(^NS.Object, c, "openHandCursor")
	case .Grabbing:           return intrinsics.objc_send(^NS.Object, c, "closedHandCursor")
	case .Not_Allowed:        return intrinsics.objc_send(^NS.Object, c, "operationNotAllowedCursor")
	case .Resize_Horizontal:  return intrinsics.objc_send(^NS.Object, c, "resizeLeftRightCursor")
	case .Resize_Vertical:    return intrinsics.objc_send(^NS.Object, c, "resizeUpDownCursor")
	case .Resize_NWSE:        return diagonal(c, true)
	case .Resize_NESW:        return diagonal(c, false)
	}
	return nil
}

@(private)
_apply_cursor :: proc(w: ^Window) {
	if headless { return }
	hide := w.cursor == .Hidden || w.pointer_locked
	if hide != w.cursor_hidden {
		if hide { intrinsics.objc_send(nil, ns_class("NSCursor"), "hide") }
		else    { intrinsics.objc_send(nil, ns_class("NSCursor"), "unhide") }
		w.cursor_hidden = hide
	}
	if w.pointer_locked != w.applied_lock {
		AssociateMouseAndMouseCursorPosition(b32(!w.pointer_locked))
	}
	// The cursor rect keeps the shape as the pointer comes and goes; setting
	// it as well changes it now, without waiting for the pointer to move.
	intrinsics.objc_send(nil, w.os_window, "invalidateCursorRectsForView:", cast(^NS.Object)w.glView)
	intrinsics.objc_send(nil, ns_cursor(w.cursor), "set")
}

@(private)
_clipboard_set :: proc(text: string) {
	if headless { headless_clipboard_set(text); return }
	pb := intrinsics.objc_send(^NS.Object, ns_class("NSPasteboard"), "generalPasteboard")
	intrinsics.objc_send(NS.Integer, pb, "clearContents")
	str := NS.String.alloc()->initWithOdinString(text)
	intrinsics.objc_send(bool, pb, "setString:forType:", str, NS.AT("public.utf8-plain-text"))
	str->release()
}

@(private)
_clipboard_get :: proc(allocator: runtime.Allocator) -> string {
	if headless { return strings.clone(headless_clipboard, allocator) }
	pb := intrinsics.objc_send(^NS.Object, ns_class("NSPasteboard"), "generalPasteboard")
	str := intrinsics.objc_send(^NS.String, pb, "stringForType:", NS.AT("public.utf8-plain-text"))
	if str == nil { return "" }
	return strings.clone(str->odinString(), allocator)
}
