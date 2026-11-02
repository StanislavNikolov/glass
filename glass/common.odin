package glass

import "base:runtime"
import "core:time"

Theme :: enum { Light, Dark }

CursorMode :: enum { Default, Hidden, Captured }

Window :: struct {
	setup: #type proc(),             // Called once after opengl is loaded.
	on_render: #type proc() -> bool, // Called by the OS when you are requested to render. Return false to signal nothing was rendered.
	on_close: #type proc() -> bool,  // Called when user requested window to be closed. Return false to deny.
	odin_context: runtime.Context,   // The context used for the callback procs

	size: [2]f32,  // client/drawable area only, ignores the titlebar
	scale: f32,    // Render at this scale. 1.25 means "draw everything 1.25 times bigger"
	theme: Theme,  // OS theme - light or dark.
	focused: bool, // false if window is in the backgrond.

	/* Simple inputs */
	key_down: [256]bool,        // keys[.A] to get if 'A' is currently down
	last_key_down: [256]bool,   // Copy of last frame's key_down.
	key_press: [256]bool,       // keys[.A] is true only for a single frame.
	pointer: ^Pointer,          // Primary pointer. Always valid. Use this if you just care about the basics.

	/* Advanced inputs */
	pointers: [dynamic]Pointer, // All pointers - mice, fingers, pens.
	gamepads: [dynamic]Gamepad,
	cursor_mode: CursorMode,
	on_text_event: #type proc(Text_Event), // Called with more detailed kb events
	menu_choice: Maybe(int), // Index into popup_menu's items, set for the one render after the user picks one

	position: [2]f32,
	outer_position: [2]f32,
	outer_size: [2]f32,
	titlebar: [2]f32, // The size of the titlebar
	last_render: time.Time,
	dt: f32, // Time (in seconds) since last render() call

	using w: _Window, // OS-specific stuff
}

Gamepad :: struct {
	leftstick: [2]f32,
	rightstick: [2]f32,
	dpad: [4]bool,
	buttons: [4]bool,
	triggers: [4]f32, // sholders, paddles, whatever you call them
}

Text_Event :: struct {
	language_rune: rune, // Translated through the user's keyboard layout by the OS
	simple_key:    Key,
	is_repeat:     bool,
	down:          bool,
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
	tilt: [2]f32,
	pressure: f32,
	down: bool, // if false, then the pointer is hovering.
}

// Whenever on_render is called, this variable is set to the window you are
// rendering on (current opengl context). This is useful if multiple windows
// share the same render proc.
Key :: enum u8 {
	backspace = 8,
	tab = 9,
	enter = 13,
	shift = 16, // true if left_shift or right_shift
	control = 17, // true if left_control or right_control
	capslock = 20,
	alt = 18, // true if left_alt or right_alt. option on macos
	escape = 27,
	space = 32,
	arrow_left = 37,
	arrow_up = 38,
	arrow_right = 39,
	arrow_down = 40,
	insert = 45,
	delete = 46,
	num0 = 48,
	num1 = 49,
	num2 = 50,
	num3 = 51,
	num4 = 52,
	num5 = 53,
	num6 = 54,
	num7 = 55,
	num8 = 56,
	num9 = 57,
	A = 65,
	B = 66,
	C = 67,
	D = 68,
	E = 69,
	F = 70,
	G = 71,
	H = 72,
	I = 73,
	J = 74,
	K = 75,
	L = 76,
	M = 77,
	N = 78,
	O = 79,
	P = 80,
	Q = 81,
	R = 82,
	S = 83,
	T = 84,
	U = 85,
	V = 86,
	W = 87,
	X = 88,
	Y = 89,
	Z = 90,
	windows_key = 91, // command on macos
	f1 = 112, // zoom zoom
	f2 = 113,
	f3 = 114,
	f4 = 115,
	f5 = 116,
	f6 = 117,
	f7 = 118,
	f8 = 119,
	f9 = 120,
	f10 = 121,
	f11 = 122,
	f12 = 123,
	left_shift = 160,
	right_shift = 161,
	left_control = 162,
	right_control = 163,
	left_alt = 164,
	right_alt = 165,
	left_windows_key = 166,
	right_windows_key = 167,
	semicolon = 186,
	equals = 187,
	comma = 188,
	minus = 189,
	dot = 190,
	forward_slash = 191,
	apostrophe = 192,
	left_bracket = 219,
	right_bracket = 221,
	back_slash = 220,
	quote = 222,
}

// Whenever on_render is called, this variable is set to the window you are
// rendering on (current opengl context). This is useful if multiple windows
// share the same render proc.
curr_window: ^Window

/*
A depth24+stencil8 buffer is another 4 bytes per pixel of swapchain on top of
the colour buffers, which a 2D-only program never reads. Set them to 0 before
create_window to save on memory.
*/
depth_bits:   i32 = 24
stencil_bits: i32 = 8

create_window :: proc(
	setup: #type proc(),
	on_render: #type proc() -> bool,
	title: string = "glass",
	width: f32 = 0, // pixels, 0=auto
	height: f32 = 0, // pixels, 0=auto
) -> ^Window {
	w := new(Window)
	w.odin_context = context
	w.setup = setup
	w.on_render = on_render
	w.size = [2]f32{width, height}
	w.scale = 1
	append(&w.pointers, Pointer{})
	w.pointer = &w.pointers[0]
	_create_window(w, title, width, height)
	w.last_render = time.now()
	return w
}

set_cursor_mode :: proc (w: ^Window, mode: CursorMode) {
	if w.cursor_mode == mode { return }
	if w.cursor_mode == .Default {
		hide_cursor()
	}
	if w.cursor_mode == .Hidden || w.cursor_mode == .Captured {
		show_cursor()
	}
	w.cursor_mode = mode
}

@private render :: proc "c" () -> (rendered: bool) {
	for _, i in curr_window.key_press {
		curr_window.key_press[i] = curr_window.key_down[i] && !curr_window.last_key_down[i]
	}

	call_time := time.now()
	curr_window.dt = f32(time.diff(curr_window.last_render, call_time)) / f32(time.Second)
	if curr_window.on_render != nil {
		context = curr_window.odin_context
		rendered = curr_window.on_render()
	}
	curr_window.last_key_down = curr_window.key_down
	curr_window.last_render = call_time
	curr_window.menu_choice = nil
	for &p in curr_window.pointers {
		p.dpos = 0
		p.scroll_pixels = 0
		p.scroll_lines = 0
	}
	return rendered
}
