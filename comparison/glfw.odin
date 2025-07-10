package test

import "core:time"
import "core:fmt"
import gl "vendor:OpenGL"
import glfw "vendor:glfw"

main :: proc() {
	glfw.WindowHint(glfw.RESIZABLE, 1)
	assert(glfw.Init() == true)
	window := glfw.CreateWindow(1024, 1024, "GLFW", nil, nil)
	defer glfw.DestroyWindow(window)

	glfw.MakeContextCurrent(window)
	glfw.SwapInterval(1)

	// Load OpenGL function pointers.
    gl.load_up_to(4, 1, glfw.gl_set_proc_address)
	setup()

	fps, last := 0, time.now()
	ballx, balldx: f32 = 0, 1

	for !glfw.WindowShouldClose(window) {
		glfw.PollEvents()

		w, h := glfw.GetFramebufferSize(window)
		gl.Viewport(0,0,w,h)
		gl.Uniform2f(loc_window_size, f32(w), f32(h))

		gl.ClearColor(255, 255, 255, 255)
		gl.Clear(gl.COLOR_BUFFER_BIT)
		mx, my := glfw.GetCursorPos(window)
		draw_rect(f32(mx)-10, f32(my)-10, 20, 20, [4]u8{255,0,0,255})

		if ballx+20 >= f32(w) && balldx == 1 { balldx = -1 }
		if ballx < 0 && balldx == -1 { balldx = 1 }
		ballx += balldx * 10
		draw_rect(ballx-10, f32(h)/2-10, 20, 20, [4]u8{128,50,170,255})

		fps += 1
		if time.since(last) > time.Second {
			fmt.println("FPS:", fps)
			fps = 0
			last = time.now()
		}
		glfw.SwapBuffers(window)
	}

}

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

