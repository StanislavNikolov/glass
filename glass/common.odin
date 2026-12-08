package glass

/*
glass opens a window with an OpenGL context and tells you what the user did.

	main :: proc() {
		glass.create_window(setup, frame, {title = "Hello", size = {1200, 800}})
		glass.run()
	}

	frame :: proc() -> bool {
		w := glass.curr_window
		for e in w.events { ... }          // everything that happened, in order
		if .space in w.key_down { ... }       // or just the current state
		draw()
		return true                         // true: show what was drawn
	}

on_render runs when there is something new: input, a resize, a theme or
focus change, or because you asked with request_frame. An app that never asks
uses no CPU while nothing happens; a game calls request_frame(w) every frame.

Everything in this file is the whole public API. Each os_*.odin implements
the private _procs it calls, so a backend that lacks one does not compile.
*/

import "base:runtime"
import "core:time"

Theme :: enum { Light, Dark }

Cursor :: enum {
	Arrow, IBeam, Pointing_Hand, Crosshair, Grab, Grabbing, Not_Allowed,
	Resize_Horizontal, Resize_Vertical, Resize_NWSE, Resize_NESW,
	Hidden,
}

Window_Options :: struct {
	title:        string,
	size:         [2]f32, // client area in pixels, 0 = let glass pick
	depth_bits:   i32,    // 0 is right for 2D; 3D wants 24
	stencil_bits: i32,
	msaa_samples: i32,    // 0 = off. Antialiased 2D (SDF shapes, text) does not need it.
	// The client area extends under a transparent title bar that keeps only
	// the system's window buttons (see Window.window_controls). Use hit_test
	// to say which parts of your own top bar drag the window.
	unified_titlebar: bool,
	// macOS, with unified_titlebar: the height in points of your own top bar.
	// The window buttons sit in its middle, as far from the left edge as from
	// the top. 0 leaves them where the system puts them.
	titlebar_height: f32,
	// No window on screen: draw offscreen, take no focus, take no input.
	// For tests. GLASS_HEADLESS=1 turns it on without changing the app.
	// macOS only for now.
	headless: bool,
}

// What a point in the client area is, to the window manager.
Hit :: enum {
	Client,  // yours: presses arrive as events
	Caption, // acts like the title bar: drags the window, double click zooms. No events.
}

Window :: struct {
	setup: #type proc(),             // Called once after opengl is loaded.
	on_render: #type proc() -> bool, // Called when there is something new (see above). Return false if you drew nothing.
	on_close: #type proc() -> bool,  // Called when user requested window to be closed. Return false to deny.
	hit_test: #type proc(pos: [2]f32) -> Hit, // Optional, asked on presses. pos is in pixels like pointer.pos.
	odin_context: runtime.Context,   // The context used for the callback procs

	size: [2]f32,  // client/drawable area only, ignores the titlebar
	scale: f32,    // Render at this scale. 1.25 means "draw everything 1.25 times bigger"
	theme: Theme,  // OS theme - light or dark.
	focused: bool, // false if window is in the backgrond.

	/* What happened since the last render, in the order it happened. */
	events: [dynamic]Event,

	/* The state right now, for when the order does not matter */
	key_down: Keys,        // `.A in key_down` while 'A' is held
	key_press: Keys,       // `.A in key_press` for the one render after it went down, even if it is up again already
	modifiers: Modifiers,  // `.Shift in modifiers` while either shift key is held
	pointer: ^Pointer,     // Primary pointer. Always valid. Use this if you just care about the basics.

	/* Advanced inputs */
	pointers: [dynamic]Pointer, // All pointers - mice, fingers, pens.
	gamepads: [dynamic]Gamepad,
	menu_choice: Maybe(int), // Index into popup_menu's items, set for the one render after the user picks one

	/* Set these whenever; glass applies them after the render. */
	cursor: Cursor,
	pointer_locked: bool, // The cursor is hidden and stays put while pointer.dpos keeps reporting motion. For mouse look.

	position: [2]f32,
	outer_position: [2]f32,
	outer_size: [2]f32,
	titlebar: [2]f32, // The size of the titlebar
	// x, y, width, height of the system's window buttons where they sit on
	// top of the client area (unified_titlebar). Zero when there are none.
	window_controls: [4]f32,
	last_render: time.Time,
	dt: f32, // Time (in seconds) since last render() call
	refresh: f32, // Seconds between the screen's refreshes; 0 where it is not known

	options: Window_Options, // as given to create_window

	using private: Window_Private,
	using w: _Window, // OS-specific stuff
}

@(private) Window_Private :: struct {
	frame_wanted:   bool,      // on_render should run at the next opportunity
	wake_at:        time.Time, // a request_frame(w, delay) is due then; zero if none
	applied_cursor: Cursor,
	applied_lock:   bool,
	click_time:     time.Time,
	click_pos:      [2]f32,
	click_count:    int,
}

Gamepad :: struct {
	leftstick: [2]f32,
	rightstick: [2]f32,
	dpad: [4]bool,
	buttons: [4]bool,
	triggers: [4]f32, // sholders, paddles, whatever you call them
}

Modifier  :: enum u8 { Shift, Control, Alt, Super } // Super: Command on macOS, the Windows key on Windows
Modifiers :: bit_set[Modifier; u8]

// The modifier for shortcuts like copy and save on this OS.
PRIMARY :: Modifier.Super when ODIN_OS == .Darwin else Modifier.Control

Event_Kind :: enum u8 {
	Key_Down,     // key, repeat. A physical key, whatever it types.
	Key_Up,       // key
	Text,         // char. What the user typed, after the keyboard layout, dead keys and input methods.
	Pointer_Down, // button, clicks
	Pointer_Up,   // button
	Pointer_Move, // delta
	Scroll,       // scroll_pixels or scroll_lines
}

Event :: struct {
	kind:      Event_Kind,
	modifiers: Modifiers, // held when it happened, which may not be what is held now
	pos:       [2]f32,    // where the pointer was when it happened
	pointer:   u32,       // Pointer.id of that pointer: w.pointer.id unless it is a second finger or a pen
	key:       Key,
	repeat:    bool,      // the key is being held down
	char:      rune,
	button:    int,       // 0 left, 1 right, 2 middle
	clicks:    int,       // 1, 2, 3... for single, double, triple clicks
	delta:     [2]f32,    // Pointer_Move: how far it moved. Keeps coming while pointer_locked, when pos stands still.
	// Positive scrolls toward left/up. A touchpad (or Magic Mouse) scrolls by
	// pixels, a mouse wheel by lines: an event has one or the other. A
	// touchpad's scrolling goes on after the fingers lift, as momentum the
	// system adds, still in pixels: momentum marks those events.
	scroll_pixels: [2]f32, // Precise deltas in the same pixels as pos and size.
	scroll_lines:  [2]f32, // Horizontal columns / vertical rows; may be fractional.
	momentum:      bool,
}

Pointer :: struct {
	type: enum { Mouse, Touchpad, Touchscreen, Pen, /* Eyegaze, NeuralInterface, Injectoplactor */ },
	id: u32, // os-specific unique identifier
	pos: [2]f32,
	dpos: [2]f32, // position change since last render
	buttons: [5]bool,
	// Accumulated since the last render; positive scrolls toward left/up.
	scroll_pixels: [2]f32, // Precise deltas in the same pixels as pos and size.
	scroll_lines:  [2]f32, // Horizontal columns / vertical rows; may be fractional.
	momentum: bool,        // every scroll since the last render was momentum, after the fingers lifted
	tilt: [2]f32,
	pressure: f32,
	down: bool, // if false, then the pointer is hovering.
}

// Physical keys, named for what they are on a US board. The values are just
// an index: A-Z, num0-num9 and f1-f12 are each consecutive, nothing else is
// promised.
Key :: enum u8 {
	none, // a key glass has no name for
	backspace,
	tab,
	enter,
	capslock,
	escape,
	space,
	page_up,
	page_down,
	end,
	home,
	arrow_left,
	arrow_up,
	arrow_right,
	arrow_down,
	insert,
	delete,
	num0,
	num1,
	num2,
	num3,
	num4,
	num5,
	num6,
	num7,
	num8,
	num9,
	A,
	B,
	C,
	D,
	E,
	F,
	G,
	H,
	I,
	J,
	K,
	L,
	M,
	N,
	O,
	P,
	Q,
	R,
	S,
	T,
	U,
	V,
	W,
	X,
	Y,
	Z,
	f1, // zoom zoom
	f2,
	f3,
	f4,
	f5,
	f6,
	f7,
	f8,
	f9,
	f10,
	f11,
	f12,
	left_shift,
	right_shift,
	left_control,
	right_control,
	left_alt, // option on macOS
	right_alt,
	left_super, // command on macOS, the Windows key on Windows
	right_super,
	semicolon,
	equals,
	comma,
	minus,
	dot,
	forward_slash,
	apostrophe,
	left_bracket,
	right_bracket,
	back_slash,
	quote,
}

// A set of keys. `.A in w.key_down`, `w.key_down >= {.left_control, .K}`.
Keys :: bit_set[Key; u128]

// Whenever a callback of yours is called (setup, on_render, on_close,
// hit_test), this is the window it is for and its opengl context is current.
curr_window: ^Window

create_window :: proc(setup: #type proc(), on_render: #type proc() -> bool, options := Window_Options{}) -> ^Window {
	w := new(Window)
	w.odin_context = context
	w.setup = setup
	w.on_render = on_render
	w.options = options
	w.size = options.size
	w.scale = 1
	w.frame_wanted = true
	append(&w.pointers, Pointer{})
	w.pointer = &w.pointers[0]
	_create_window(w)
	w.last_render = time.now()
	return w
}

// Hands control to the OS. Returns when the last window is closed.
run :: proc() { _run() }

close_window :: proc(w: ^Window) { _close_window(w) }

// Asks for on_render to run again: at the next display refresh, or after a
// delay for things like a blinking caret. Asking twice keeps the earlier one.
request_frame :: proc(w: ^Window, after_seconds: f32 = 0) {
	if after_seconds <= 0 {
		want_frame(w)
		return
	}
	at := time.time_add(time.now(), time.Duration(f64(after_seconds) * 1e9))
	if w.wake_at != {} && time.diff(w.wake_at, at) >= 0 { return }
	w.wake_at = at
	_wake_at(w, after_seconds)
}

set_title    :: proc(w: ^Window, title: string) { _set_title(w, title) }
set_size     :: proc(w: ^Window, size: [2]f32)  { _set_size(w, size) }     // client area, pixels
set_position :: proc(w: ^Window, pos: [2]f32)   { _set_position(w, pos) }  // on the screen, pixels

// Moves the pointer to pos, in the same window pixels as pointer.pos.
set_pointer_position :: proc(w: ^Window, pos: [2]f32) { _set_pointer_position(w, pos) }

// Shows a native context menu with its top-left corner at pos, in the same
// pixels as pointer.pos. An empty string is a separator. If the user picks an
// item, its index into items shows up in w.menu_choice on a later render.
popup_menu :: proc(w: ^Window, items: []string, pos: [2]f32) { _popup_menu(w, items, pos) }

clipboard_set :: proc(text: string) { _clipboard_set(text) }
clipboard_get :: proc(allocator := context.allocator) -> string { return _clipboard_get(allocator) }

// ---------------------------------------------------------------------------
// For the backends

/*
The one way input gets in. A backend describes what the OS reported, in full
(modifiers, position, movement), and everything in Window and Pointer that
tracks input follows from the event here: key_down, key_press, modifiers,
and a pointer's pos, dpos, buttons and scroll totals. Backends only write
those to reset them, when the window loses focus.

`from` is the pointer a pointer event came from, the primary one if left out.
Keys and text have no position of their own and get that pointer's. Keys
glass has no name for are dropped.
*/
@(private)
push_event :: proc "contextless" (w: ^Window, e: Event, from: ^Pointer = nil) {
	context = w.odin_context // for append; the callers are OS callbacks
	e := e
	p := from if from != nil else w.pointer
	e.pointer = p.id
	w.modifiers = e.modifiers

	switch e.kind {
	case .Key_Down, .Key_Up:
		if e.key == .none { return }
		if e.kind == .Key_Up {
			w.key_down -= {e.key}
		} else {
			w.key_down += {e.key}
			if !e.repeat { w.key_press += {e.key} }
		}
		e.pos = p.pos
	case .Text:
		e.pos = p.pos
	case .Pointer_Down, .Pointer_Up:
		p.pos = e.pos
		if e.button >= 0 && e.button < len(p.buttons) { p.buttons[e.button] = e.kind == .Pointer_Down }
	case .Pointer_Move:
		p.pos = e.pos
		p.dpos += e.delta
	case .Scroll:
		p.momentum = e.momentum && (p.momentum || p.scroll_pixels == 0 && p.scroll_lines == 0)
		p.scroll_pixels += e.scroll_pixels
		p.scroll_lines += e.scroll_lines
	}

	append(&w.events, e)
	want_frame(w)
}

// on_render should run at the next opportunity.
@(private)
want_frame :: proc "contextless" (w: ^Window) {
	w.frame_wanted = true
	_wake(w)
}

// For platforms whose press events carry no click count: presses of the left
// button that come within the OS's double click time and distance count up.
@(private)
count_click :: proc "contextless" (w: ^Window, pos: [2]f32, max_time: time.Duration, max_dist: f32) -> int {
	now := time.now()
	d := pos - w.click_pos
	if time.diff(w.click_time, now) <= max_time && abs(d.x) <= max_dist && abs(d.y) <= max_dist {
		w.click_count += 1
	} else {
		w.click_count = 1
	}
	w.click_time, w.click_pos = now, pos
	return w.click_count
}

// Runs one on_render for curr_window, whose opengl context is current.
@(private)
render :: proc "contextless" () -> (rendered: bool) {
	w := curr_window
	call_time := time.now()
	w.dt = f32(time.diff(w.last_render, call_time)) / f32(time.Second)
	w.frame_wanted = false
	if w.on_render != nil {
		context = w.odin_context
		rendered = w.on_render()
	}
	w.key_press = {}
	w.last_render = call_time
	w.menu_choice = nil
	clear(&w.events)
	for &p in w.pointers {
		p.dpos = 0
		p.scroll_pixels = 0
		p.scroll_lines = 0
		p.momentum = false
	}
	if w.cursor != w.applied_cursor || w.pointer_locked != w.applied_lock {
		context = w.odin_context
		_apply_cursor(w)
		w.applied_cursor, w.applied_lock = w.cursor, w.pointer_locked
	}
	return rendered
}
