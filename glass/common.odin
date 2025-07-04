package glass

Window :: struct {
	using w: _Window, // OS-specific window stuff

	on_render: #type proc(),
	setup: #type proc(),

	position: [2]f32,
	size: [2]f32,
	mouse: [2]f32,
	buttons: [3]bool,
}

// Whenever on_render is called, this variable is set to the window that should
// be renderered. This makes it easier to integrate UI libraries like joui
curr_window: ^Window
