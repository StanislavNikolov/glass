package glass

Theme :: enum { Light, Dark }

Window :: struct {
	using w: _Window, // OS-specific window stuff

	on_render: #type proc(), // feel free to change this pointer to another proc at any time
	setup: #type proc(), // only called once

	position: [2]f32, // not supported on wayland
	scale: f32, // you should render at this scale
	size: [2]f32, // window size in pixels
	mouse: [2]f32, // position of the mouse relative to the window
	buttons: [3]bool, // 0=left, 1=right, 2=middle
	keys: [256]bool,
	theme: Theme,
	focused: bool,
}

import "core:fmt"
create_window :: proc($title: string, width, height: f32, setup, on_render: #type proc()) -> ^Window {
	w := new(Window)
	w.setup = setup
	w.on_render = on_render
	w.size = [2]f32{width, height}
	w.scale = 1
	_create_window(title, w)
	return w
}

close_window :: proc(w: ^Window) {
	// _close_window(w)
}

// Whenever on_render is called, this variable is set to the window you are
// rendering on (current opengl context). This is useful if multiple windows
// share the same render proc.
curr_window: ^Window

Key :: enum u8 {
	backspace = 8,
	tab = 9,
	enter = 13,
	shift = 16, // true if left_shift or right_shift
	control = 17, // true if left_control or right_control
	capslock = 20,
	alt = 18, // true if left_alt or right_alt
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
	windows_key = 91,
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
