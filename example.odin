package example

import "core:fmt"
import "core:math/rand"
import "core:time"

import "glass"
import gl "vendor:OpenGL"

times: [dynamic]time.Time

N :: 100
box_positions: [N][2]f32
box_colors: [N][4]u8

ShapePoint :: struct {
	x, y: f32,
	r, g, b, a: u8,
}

render :: proc() {
	gl.ClearColor(0.2, 0.8, 0.3, 1.0)
	gl.Clear(gl.COLOR_BUFFER_BIT)
	// fmt.println("user's render:", window.position, x)
	// joui.clear_background(joui.BLUE)

	// for i in 0..<len(box_positions) {
	// 	joui.draw_rect(box_positions[i].x, box_positions[i].y, 20, 20, box_colors[i])
	// }
	// color := joui.RED if window.buttons[0] else joui.BLUE
	// joui.draw_rect(window.mouse.x-10, window.mouse.y-10, 20, 20, color)
	now := time.now()
	append(&times, now)
	for time.diff(times[0], now)  > time.Second {
		pop_front(&times)
	}
	// fmt.println("Renders last second", len(times))
}

prep_box_drawing :: proc() {
	vao, vbo: u32
	gl.GenVertexArrays(1, &vao)
	gl.BindVertexArray(vao)
	gl.GenBuffers(1, &vbo)
	gl.BindBuffer(gl.ARRAY_BUFFER, vbo)
	gl.VertexAttribPointer(0, 2, gl.FLOAT, false, size_of(ShapePoint), 0)
	gl.VertexAttribPointer(1, 4, gl.UNSIGNED_BYTE, false, size_of(ShapePoint), 2*size_of(f32))
	gl.EnableVertexAttribArray(0)
	gl.EnableVertexAttribArray(1)

	vertex_shader_code :: `
	#version 410 core
	uniform vec2 window_size;
	layout (location = 0) in vec2 position; // in window pixel space
	layout (location = 1) in uvec4 color;

	out vec4 fcolor;

	void main() {
		float x = mix(-1.0, 1.0, position.x/window_size.x);
		float y = mix(1.0, -1.0, position.y/window_size.y);
		gl_Position = vec4(x, y, 0, 1.0);
		fcolor = vec4(color) / 255.0;
	}
	`

	fragment_shader_code :: `
	#version 410 core
	in vec4 fcolor;
	out vec4 FragColor;

	void main() {
		FragColor = fcolor;
	}
	`
	fmt.println("ASD")

	program, ok := gl.load_shaders_source(vertex_shader_code, fragment_shader_code)
	gl.UseProgram(program)

}

main :: proc() {
	/* Glass will do all the OS-specific stuff needed to create a window */
	window := glass.create_window("Glass", 1200, 800)

	/* This will be called with at the display's refresh rate. It might
	 * change if the user moves the window to a different display */
	window.on_render = render

	for &p in box_positions {
		p.x = rand.float32_range(0, window.size.x)
		p.y = rand.float32_range(0, window.size.y)
	}
	for &c in box_colors {
		_ = rand.read(c[:])
	}

	prep_box_drawing()

	/* OS-specific event loop. Window's size, keyboard and mouse state will be
	 * update before calling your render. */
	glass.run()
}
