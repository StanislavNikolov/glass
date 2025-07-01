package joui

when ODIN_OS == .Darwin {
	foreign import gl "system:OpenGL.framework"
}
when ODIN_OS == .Windows {
	@(extra_linker_flags="/NODEFAULTLIB:msvcrt")
	foreign import gl "system:opengl32.lib"
}

@(default_calling_convention="c")
@(link_prefix="gl")
foreign gl {
	ClearColor :: proc (red, green, blue, alpha: f32) ---
	Clear :: proc(mask: u32) ---
    Flush :: proc() ---

	GenBuffers :: proc(n: u32, buffers: [^]u32) ---
	BindBuffer :: proc(target: BufferTarget, buffer: u32) ---
	BufferData :: proc(target: BufferTarget, size: i64, data: rawptr, usage: BufferUsage) ---

	GenVertexArrays :: proc(n: u32, arrays: [^]u32) ---
	BindVertexArray :: proc(array: u32) ---
	VertexAttribPointer :: proc(index: u32, size: i32, type: Type, normalize: bool, stride: u32, offset: u64) ---
	EnableVertexAttribArray :: proc(index: u32) ---

	CreateShader :: proc(shader_type: ShaderType) -> u32 ---
	ShaderSource :: proc(shader, count: u32, strings: [^][^]byte, length: [^]i32) ---
	CompileShader :: proc(shader: u32) ---
	DeleteShader :: proc(shader: u32) ---
	GetShaderiv :: proc(shader: u32, pname: ShaderParams, params: rawptr) ---
	GetProgramiv :: proc(program: u32, pname: ProgramParams, params: rawptr) ---
	GetShaderInfoLog :: proc(shader, max_length: u32, length: ^u32, infoLog: [^]byte) ---
	GetProgramInfoLog :: proc(program, max_length: u32, length: ^u32, infoLog: [^]byte) ---
	CreateProgram :: proc() -> u32 ---
	AttachShader :: proc(program, shader: u32) ---
	LinkProgram :: proc(program: u32) ---
	UseProgram :: proc(program: u32) ---

	GenTextures :: proc(n: u32, textures: [^]u32) ---
	BindTexture :: proc(target: TextureTarget, texture: u32) ---
	BindTextures :: proc(first: u32, count: u32, textures: [^]u32) ---

	GetUniformLocation :: proc(program: u32, name: cstring) -> i32 ---
	Uniform1f  :: proc(loc: i32, v0: f32) ---
	Uniform1i  :: proc(loc: i32, v0: i32) ---
	Uniform1ui :: proc(loc: i32, v0: u32) ---
	Uniform2f  :: proc(loc: i32, v0, v1: f32) ---
	Uniform2i  :: proc(loc: i32, v0, v1: i32) ---
	Uniform2ui :: proc(loc: i32, v0, v1: u32) ---
	Uniform3f  :: proc(loc: i32, v0, v1, v2: f32) ---
	Uniform3i  :: proc(loc: i32, v0, v1, v2: i32) ---
	Uniform3ui :: proc(loc: i32, v0, v1, v2: u32) ---
	Uniform4f  :: proc(loc: i32, v0, v1, v2, v3: f32) ---
	Uniform4i  :: proc(loc: i32, v0, v1, v2, v3: i32) ---
	Uniform4ui :: proc(loc: i32, v0, v1, v2, v3: u32) ---

	DrawArrays :: proc(mode: DrawMode, first: i32, count: u32) ---

	GetError :: proc() -> u32 ---
}

BufferTarget :: enum u32 {
	ARRAY_BUFFER = 0x8892,
	ELEMENT_ARRAY_BUFFER = 0x8893,
}

BufferUsage :: enum u32 {
	STREAM_DRAW = 0x88E0,
	STATIC_DRAW = 0x88E4,
	DYNAMIC_DRAW = 0x88E8,
}

ShaderParams :: enum u32 {
	SHADER_TYPE = 0x8B4F,
	DELETE_STATUS = 0x8B80,
	COMPILE_STATUS = 0x8B81,
	INFO_LOG_LENGTH = 0x8B84,
	SHADER_SOURCE_LENGTH = 0x8B88,
}

ProgramParams :: enum u32 {
	DELETE_STATUS = 0x8B80,
	LINK_STATUS = 0x8B82,
	VALIDATE_STATUS = 0x8B83,
	INFO_LOG_LENGTH = 0x8B84,
	PROGRAM_BINARY_LENGTH = 0x8741,
}

ShaderType :: enum u32 {
	FRAGMENT_SHADER = 0x8B30,
	VERTEX_SHADER = 0x8B31,
	COMPUTE_SHADER = 0x91B9,
}

Type :: enum u32 {
	BYTE = 5120,
	UNSIGNED_BYTE = 5121,
	SHORT = 5122,
	UNSIGNED_SHORT = 5123,
	INT = 5124,
	UNSIGNED_INT = 5125,
	FLOAT = 5126,
	HALF_FLOAT = 5131,
	DOUBLE = 5130,
}

DrawMode :: enum u32 {
	POINTS = 0x0000,
	LINES = 0x0001,
	LINE_LOOP = 0x0002,
	LINE_STRIP = 0x0003,
	TRIANGLES = 0x0004,
	TRIANGLE_STRIP = 0x0005,
	TRIANGLE_FAN = 0x0006,
	LINES_ADJACENCY = 0x000A,
	LINE_STRIP_ADJACENCY = 0x000B,
	TRIANGLES_ADJACENCY = 0x000C,
	TRIANGLE_STRIP_ADJACENCY = 0x000D,
	PATCHES = 0x000E,
}

TextureTarget :: enum u32 {
	TEXTURE_1D = 0x0DE0,
	TEXTURE_2D = 0x0DE1,
	TEXTURE_3D = 0x806F,
	TEXTURE_1D_ARRAY = 0x8C18,
	TEXTURE_2D_ARRAY = 0x8C1A,
	TEXTURE_RECTANGLE = 0x84F5,
	TEXTURE_CUBE_MAP = 0x8513,
	TEXTURE_CUBE_MAP_ARRAY = 0x9009,
	TEXTURE_BUFFER = 0x8C2A,
	TEXTURE_2D_MULTISAMPLE = 0x9100,
	TEXTURE_2D_MULTISAMPLE_ARRAY = 0x9102,
}

Texture :: struct {
	glid: u32,
	width, height: u32,
}

callback :: #type proc()

Window :: struct {
	using w: _Window, // OS-specific window stuff

	// Needed for 2D drawing functions to operate
	d2_program: u32, // Opengl program for drawing in 2d
	d2_vao: u32,
	d2_vbo: u32,
	d2_loc_uni_window_size: i32,
	d2_color: i32,

	on_render: callback,
	position: [2]f32,
	size: [2]f32,
	mouse: [2]f32,
	buttons: [3]bool,
}

// When the OS calls our drawRect function, we detect which window is it
// about and set this variable accrodingly. This way the user does not need
// to pass more parameters that needed to the simple draw_* functions
curr_window: ^Window


compile_shader :: proc (type: ShaderType, code: cstring) -> u32 {
	shader := CreateShader(type)
	assert(GetError() == 0)

	src := []cstring{code}
	ShaderSource(shader, 1, auto_cast raw_data(src), nil)
	assert(GetError() == 0)

	CompileShader(shader)
	assert(GetError() == 0)

	compile_ok: bool
	GetShaderiv(shader, .COMPILE_STATUS, &compile_ok)
	if !compile_ok {
		compilation_message: [1024]u8
		GetShaderInfoLog(shader, len(compilation_message), nil, &compilation_message[0])
		assert(false, transmute(string)compilation_message[:])
	}

	return shader
}

make_program :: proc (vshader: cstring, fshader: cstring) -> u32 {
	vshader := compile_shader(.VERTEX_SHADER, vshader)
	defer DeleteShader(vshader)
	fshader := compile_shader(.FRAGMENT_SHADER, fshader)
	defer DeleteShader(fshader)

	program := CreateProgram(); assert(GetError() == 0)
	AttachShader(program, vshader); assert(GetError() == 0)
	AttachShader(program, fshader); assert(GetError() == 0)
	LinkProgram(program); assert(GetError() == 0)

	link_ok: bool
	GetProgramiv(program, .LINK_STATUS, &link_ok)
	if !link_ok {
		compilation_message: [1024]u8
		GetProgramInfoLog(program, len(compilation_message), nil, &compilation_message[0])
		assert(false, transmute(string)compilation_message[:])
	}

	return program
}

d2_vertex_shader_code :: `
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

d2_fragment_shader_code :: `
#version 410 core
in vec4 fcolor;
out vec4 FragColor;

void main() {
	FragColor = fcolor;
}
`

prepare_2d_drawing :: proc (w: ^Window) {
	GenVertexArrays(1, &curr_window.d2_vao); assert(GetError() == 0)
	BindVertexArray(curr_window.d2_vao); assert(GetError() == 0)
	GenBuffers(1, &curr_window.d2_vbo); assert(GetError() == 0)
	BindBuffer(.ARRAY_BUFFER, curr_window.d2_vbo); assert(GetError() == 0)
	VertexAttribPointer(0, 2, .FLOAT, false, size_of(ShapePoint), 0); assert(GetError() == 0)
	VertexAttribPointer(1, 4, .UNSIGNED_BYTE, false, size_of(ShapePoint), 2*size_of(f32)); assert(GetError() == 0)
	EnableVertexAttribArray(0)
	EnableVertexAttribArray(1)

	curr_window.d2_program = make_program(d2_vertex_shader_code, d2_fragment_shader_code)
	curr_window.d2_loc_uni_window_size = GetUniformLocation(curr_window.d2_program, "window_size")
	curr_window.d2_color = GetUniformLocation(curr_window.d2_program, "color")
}

clear_background :: proc(color: [4]u8) {
	ClearColor(f32(color.r), f32(color.g), f32(color.b), f32(color.a))
	GL_COLOR_BUFFER_BIT :: 0x00004000
	Clear(GL_COLOR_BUFFER_BIT)
}

ShapePoint :: struct {
	x, y: f32,
	r, g, b, a: u8,
}

points: [1000]ShapePoint
free_points := points[:]

BLACK :: [4]u8{  0,   0,   0, 255}
  RED :: [4]u8{255,   0,   0, 255}
GREEN :: [4]u8{  0, 255,   0, 255}
 BLUE :: [4]u8{  0,   0, 255, 255}


draw_rect :: proc(x, y, w, h: f32, c: [4]u8) {
	if len(free_points) < 6 { flush() }
	free_points[0] = {x, y, c.r, c.g, c.b, c.a}
	free_points[1] = {x, y+h, c.r, c.g, c.b, c.a}
	free_points[2] = {x+w, y+h, c.r, c.g, c.b, c.a}
	free_points[3] = {x, y, c.r, c.g, c.b, c.a}
	free_points[4] = {x+w, y+h, c.r, c.g, c.b, c.a}
	free_points[5] = {x+w, y, c.r, c.g, c.b, c.a}
	free_points = free_points[6:]
}

flush :: proc() {
	BindVertexArray(curr_window.d2_vao)
	BufferData(.ARRAY_BUFFER, i64(len(points)-len(free_points)) * size_of(ShapePoint), &points, .DYNAMIC_DRAW); assert(GetError() == 0)
	UseProgram(curr_window.d2_program)
	Uniform2f(curr_window.d2_loc_uni_window_size, curr_window.size.x, curr_window.size.y)
	DrawArrays(.TRIANGLES, 0, u32(len(points)-len(free_points)))
	free_points = points[:]
}
