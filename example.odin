package example

import "core:fmt"
import "core:time"

import "glass"
import gl "vendor:OpenGL"

fps: int
last: time.Time
window: ^glass.Window
loc_window_size: i32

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

/* Called when there is something new: input, a resize, or because the last
 * frame asked for another one. The window's size, keyboard and mouse state
 * are up to date, and window.events lists what happened since the last call.
*/
on_render :: proc() -> bool {
	for e in window.events {
		#partial switch e.kind {
		case .Text:         fmt.println("typed", e.char)
		case .Pointer_Down: fmt.println("button", e.button, "down at", e.pos, "clicks:", e.clicks, e.modifiers)
		}
	}

	// fmt.println(window.size)
	if window.theme == .Light {
		gl.ClearColor(0.95, 0.95, 0.95, 1.0)
	} else {
		gl.ClearColor(0.05, 0.05, 0.05, 1.0)
	}
	gl.Clear(gl.COLOR_BUFFER_BIT)
	gl.Uniform2f(loc_window_size, window.size.x, window.size.y)

	color := [4]u8{0,0,0,255}
	if window.pointer.buttons[0] { color.r = 255 }
	if window.pointer.buttons[1] { color.g = 255 }
	if window.pointer.buttons[2] { color.b = 255 }
	draw_rect(window.pointer.pos.x-11, window.pointer.pos.y-11, 22, 22, [4]u8{255,255,255,255})
	draw_rect(window.pointer.pos.x-10, window.pointer.pos.y-10, 20, 20, color)

	@static ballx, balldx: f32 = 0, 1
	if ballx+20 >= window.size.x && balldx == 1 { balldx = -1 }
	if ballx < 0 && balldx == -1 { balldx = 1 }
	ballx += balldx * 10
	draw_rect(ballx-10, window.size.y/2-10, 20, 20, [4]u8{128,50,170,255})

	for i in 0..<64 {
		draw_rect(10, f32(i)*12, 20, 10, [4]u8{u8(i*4),0,0,255})
	}
	for i in 0..<64 {
		draw_rect(40, f32(i)*12, 20, 10, [4]u8{0,u8(i*4),0,255})
	}
	for i in 0..<64 {
		draw_rect(70, f32(i)*12, 20, 10, [4]u8{0,0,u8(i*4),255})
	}

	fps += 1
	if time.since(last) > time.Second {
		fmt.println("FPS:", fps)
		fps = 0
		last = time.now()
	}

	// The ball is always moving, so always ask for the next frame. Without
	// this glass would only call on_render again when there is input.
	glass.request_frame(window)
	return true
}

/* Called once when the opengl context is aquired. Compile your shaders */
setup :: proc() {
	//fmt.println("setup called")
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

	//fmt.println(gl.GetString(gl.VENDOR), gl.GetString(gl.VERSION), gl.GetString(gl.RENDERER))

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
	window = glass.create_window(setup, on_render, {title = "Glass", size = {1200, 800}})

	// glass.set_position(window, 0)

	/* OS-specific event loop.  */
	glass.run()
}
