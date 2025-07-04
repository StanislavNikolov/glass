package glass

Window :: struct {
	using w: _Window, // OS-specific window stuff

	on_render: #type proc(),
	position: [2]f32,
	size: [2]f32,
	mouse: [2]f32,
	buttons: [3]bool,
}
