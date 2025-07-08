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
	theme: Theme,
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
