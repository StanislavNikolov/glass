package example

import "core:fmt"
import "core:math/rand"
import "core:time"
import "core:log"

import "glass"
import gl "vendor:OpenGL"

times: [dynamic]time.Time
window: ^glass.Window

N :: 100
loc_window_size: i32
box_positions: [N][2]f32
box_colors: [N][4]u8

ShapePoint :: struct {
	x, y: f32,
	r, g, b, a: u8,
}

draw_rect :: proc(x, y, w, h: f32, c: [4]u8) {
	buffer: [6]ShapePoint
	buffer[0] = {x, y, c.r, c.g, c.b, c.a}
	buffer[1] = {x, y+h, c.r, c.g, c.b, c.a}
	buffer[2] = {x+w, y+h, c.r, c.g, c.b, c.a}
	buffer[3] = {x, y, c.r, c.g, c.b, c.a}
	buffer[4] = {x+w, y+h, c.r, c.g, c.b, c.a}
	buffer[5] = {x+w, y, c.r, c.g, c.b, c.a}
	gl.BufferData(gl.ARRAY_BUFFER, 6 * size_of(ShapePoint), &buffer, gl.DYNAMIC_DRAW)
	gl.DrawArrays(gl.TRIANGLES, 0, 6)
}

/* This will be called with at the display's refresh rate. It might
 * change if the user moves the window to a different display. Window's
 * size, keyboard and mouse state will be updated before calling your
 * render.
*/
render :: proc() {
	// fmt.println(window.mouse)
	if window.theme == .Light {
		gl.ClearColor(0.95, 0.95, 0.95, 1.0)
	} else {
		gl.ClearColor(0.05, 0.05, 0.05, 1.0)
	}
	gl.Clear(gl.COLOR_BUFFER_BIT)
	gl.Uniform2f(loc_window_size, window.size.x, window.size.y)

	//for i in 0..<len(box_positions) {
		//draw_rect(box_positions[i].x, box_positions[i].y, 20, 20, box_colors[i])
	//}
	// draw_rect(box_positions[i].x, box_positions[i].y, 20, 20, 
	color := [4]u8{0,0,0,255}
	if window.buttons[0] { color.r = 255 }
	if window.buttons[1] { color.g = 255 }
	if window.buttons[2] { color.b = 255 }
	draw_rect(window.mouse.x, window.mouse.y, 20, 20, color)

	for i in 0..<64 {
		draw_rect(10, f32(i)*12, 20, 10, [4]u8{u8(i*4),0,0,255})
	}
	for i in 0..<64 {
		draw_rect(40, f32(i)*12, 20, 10, [4]u8{0,u8(i*4),0,255})
	}
	for i in 0..<64 {
		draw_rect(70, f32(i)*12, 20, 10, [4]u8{0,0,u8(i*4),255})
	}

	now := time.now()
	append(&times, now)
	for time.diff(times[0], now)  > time.Second {
		pop_front(&times)
	}
	// fmt.println("Renders last second", len(times))

	for i in 0..=255 {
		if window.keys[i] {
			fmt.println(glass.Key(i))
		}
	}
}

/* Called once when the opengl context is aquired. Compile your shaders */
setup :: proc() {
	fmt.println("setup called")
	vertex_shader_code :: `
	#version 410 core
	uniform vec2 window_size;
	layout (location = 0) in vec2 position; // in window pixel space
	layout (location = 1) in vec4 color;

	out vec4 fcolor;

	void main() {
		float x = mix(-1.0, 1.0, position.x/window_size.x);
		float y = mix(1.0, -1.0, position.y/window_size.y);
		gl_Position = vec4(x, y, 0, 1.0);
		fcolor = color;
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

	fmt.println(gl.GetString(gl.VENDOR), gl.GetString(gl.VERSION), gl.GetString(gl.RENDERER))

	program, ok := gl.load_shaders_source(vertex_shader_code, fragment_shader_code)
	gl.UseProgram(program)
	loc_window_size = gl.GetUniformLocation(program, "window_size")
	vao, vbo: u32
	gl.GenVertexArrays(1, &vao)
	gl.BindVertexArray(vao)
	gl.GenBuffers(1, &vbo)
	gl.BindBuffer(gl.ARRAY_BUFFER, vbo)
	gl.VertexAttribPointer(0, 2, gl.FLOAT, false, size_of(ShapePoint), 0)
	gl.VertexAttribPointer(1, 4, gl.UNSIGNED_BYTE, true, size_of(ShapePoint), 2*size_of(f32))
	gl.EnableVertexAttribArray(0)
	gl.EnableVertexAttribArray(1)
}

main :: proc() {
	/* Glass will do all the OS-specific stuff needed to create a window */
	window = glass.create_window("Glass", 1200, 800, setup, render)

	for &p in box_positions {
		p.x = rand.float32_range(0, window.size.x)
		p.y = rand.float32_range(0, window.size.y)
	}
	for &c in box_colors {
		_ = rand.read(c[:])
		c[3] = 255
	}

	/* OS-specific event loop.  */
	glass.run()
}
