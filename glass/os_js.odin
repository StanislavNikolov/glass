package glass

import "core:fmt"
import "core:strings"
import "core:sys/wasm/js"
import "base:runtime"
import webgl "vendor:wasm/WebGL"
import gl "vendor:OpenGL"

foreign import wg "webgl"

_Window :: struct {
}


windows: [dynamic]^Window
inited, running := false, false

_create_window :: proc(w: ^Window, title: string, width, height: f32) {
	// assert(window == nil, "create_window can be called only once in JS")
	append(&windows, w)
	// fmt.println("Called _create_window")
}

hide_cursor :: proc() {
}

show_cursor :: proc() {
}

/*
Tiny opengl in webgl implementation. Since both API are closely related, this
mostly means implementing a few stub functions or translating signature
differences.
*/

bridge_ShaderSource :: proc "c" (shader: u32, count: i32, str: [^]cstring, length: [^]i32) {
	context = runtime.default_context()
	assert(count == 1)
	code := strings.string_from_ptr(auto_cast str[0], int(length[0]))
	codes := [3]string{
		"#version 300 es\n",
		"precision highp float;\n",
		code
	}
	webgl.ShaderSource(auto_cast shader, codes[:])
}
foreign wg {
	@(link_name="GetShaderiv")
	_GetShaderiv :: proc "contextless" (shader: u32, pname: u32, p: ^i32) ---
	@(link_name="GetShaderInfoLog")
	_GetShaderInfoLog :: proc "contextless" (shader: u32, buf: []byte, length: ^int) ---
}

// Implemented with a good signature in JS by GB, but then signature FUCKED UP in odin?!
bridge_GetShaderiv :: proc "c" (shader: u32, pname: u32, params: [^]i32) {
	context = runtime.default_context()
	assert(params != nil)
	_GetShaderiv(shader, pname, params)
}

bridge_GetShaderInfoLog :: proc "c" (shader: u32, bufSize: i32, length: ^i32, infoLog: [^]u8) {
	context = runtime.default_context()
	l: int
	_GetShaderInfoLog(shader, infoLog[:bufSize], &l)
	if length != nil {
		length^ = i32(l)
	}
}

bridge_GetProgramiv :: proc "c" (program: u32, pname: u32, params: [^]i32) {
	context = runtime.default_context()
	assert(params != nil)

	// https://registry.khronos.org/webgl/specs/1.0.1/
	// In the WebGL API, the enumerants INFO_LOG_LENGTH [...] have been removed.
	// In the OpenGL ES 2.0 API, these enumerants are needed to determine the
	// size of buffers passed to calls like glGetActiveAttrib. In the WebGL API,
	// the analogous calls, ([...], getProgramInfoLog) all return DOMString.
	if pname == gl.INFO_LOG_LENGTH {
		info: [1024]u8
		log := webgl.GetProgramInfoLog(webgl.Program(program), info[:])
		params[0] = i32(len(log))
	} else {
		params[0] = webgl.GetProgramParameter(webgl.Program(program), webgl.Enum(pname))
	}
}

bridge_GetUniformLocation :: proc "c" (program: u32, name: cstring) -> i32 {
	return webgl.GetUniformLocation(webgl.Program(program), string(name))
}

bridge_GenVertexArrays :: proc "c" (cnt: i32, arrays: [^]u32) {
	for i in 0..<cnt { arrays[i] = u32(webgl.CreateVertexArray()) }
}
bridge_GenBuffers :: proc "c" (cnt: i32, buffers: [^]u32) {
	for i in 0..<cnt { buffers[i] = u32(webgl.CreateBuffer()) }
}

bridge_GetIntegerv :: proc "c" (pname: u32, data: [^]i32) {
	// TODO only tested with gl.VIEWPORT
	webgl.GetParameter4i(webgl.Enum(pname), &data[0], &data[1], &data[2], &data[3])
}

map_opengl_to_webgl_functions :: proc() {
	// The "proper" way to do it  with set_proc_addr will add a ton of
	// strings in the output binary, which we don't want for a web build.
	/*
	set_proc_addr :: proc(ptr: ^rawptr, name: cstring) {
		if name == "glClear" { ptr^ = auto_cast webgl.Clear }
		// ...
	}
	gl.load_up_to(4, 1, auto_cast set_proc_addr)
	*/

	// Instead we go one by one and point each opengl function to its webgl
	// counterpart. If signatures are not the same, we implement a "bridge"
	// between them.

	/* Tested */
	gl.impl_GenBuffers         = auto_cast bridge_GenBuffers
	gl.impl_GenVertexArrays    = auto_cast bridge_GenVertexArrays
	gl.impl_GetProgramiv       = auto_cast bridge_GetProgramiv
	gl.impl_GetShaderInfoLog   = auto_cast bridge_GetShaderInfoLog
	gl.impl_GetShaderiv        = auto_cast bridge_GetShaderiv
	gl.impl_GetUniformLocation = auto_cast bridge_GetUniformLocation
	gl.impl_ShaderSource       = auto_cast bridge_ShaderSource
	gl.impl_GetIntegerv        = auto_cast bridge_GetIntegerv

	gl.impl_BindVertexArray = auto_cast webgl.BindVertexArray
	gl.impl_Clear           = auto_cast webgl.Clear
	gl.impl_ClearColor      = auto_cast webgl.ClearColor
	gl.impl_GetError        = auto_cast webgl.GetError

	/* Untested */
	gl.impl_ActiveTexture = auto_cast webgl.ActiveTexture
	gl.impl_AttachShader = auto_cast webgl.AttachShader
	gl.impl_BindAttribLocation = auto_cast webgl.BindAttribLocation
	gl.impl_BindBuffer = auto_cast webgl.BindBuffer
	gl.impl_BindFramebuffer = auto_cast webgl.BindFramebuffer
	gl.impl_BindTexture = auto_cast webgl.BindTexture
	gl.impl_BindRenderbuffer = auto_cast webgl.BindRenderbuffer
	gl.impl_BlendColor = auto_cast webgl.BlendColor
	gl.impl_BlendEquation = auto_cast webgl.BlendEquation
	gl.impl_BlendEquationSeparate = auto_cast webgl.BlendEquationSeparate
	gl.impl_BlendFunc = auto_cast webgl.BlendFunc
	gl.impl_BlendFuncSeparate = auto_cast webgl.BlendFuncSeparate
	gl.impl_BufferData = auto_cast webgl.BufferData
	gl.impl_BufferSubData = auto_cast webgl.BufferSubData
	gl.impl_ClearDepth = auto_cast webgl.ClearDepth
	gl.impl_ClearStencil = auto_cast webgl.ClearStencil
	gl.impl_ColorMask = auto_cast webgl.ColorMask
	gl.impl_CompileShader = auto_cast webgl.CompileShader
	gl.impl_CompressedTexImage2D = auto_cast webgl.CompressedTexImage2D
	gl.impl_CompressedTexSubImage2D = auto_cast webgl.CompressedTexSubImage2D
	gl.impl_CopyTexImage2D = auto_cast webgl.CopyTexImage2D
	gl.impl_CopyTexSubImage2D = auto_cast webgl.CopyTexSubImage2D
	// TODO
	// gl.impl_CreateBuffer = auto_cast webgl.CreateBuffer
	// gl.impl_CreateFramebuffer = auto_cast webgl.CreateFramebuffer

	gl.impl_CreateProgram = auto_cast webgl.CreateProgram

	// gl.impl_CreateRenderbuffer = auto_cast webgl.CreateRenderbuffer

	gl.impl_CreateShader = auto_cast webgl.CreateShader // Why does this add 100K?!
	// gl.impl_CreateTexture = auto_cast webgl.CreateTexture
	gl.impl_CullFace = auto_cast webgl.CullFace
	// gl.impl_DeleteBuffer = auto_cast webgl.DeleteBuffer
	// gl.impl_DeleteFramebuffer = auto_cast webgl.DeleteFramebuffer
	gl.impl_DeleteProgram = auto_cast webgl.DeleteProgram
	// gl.impl_DeleteRenderbuffer = auto_cast webgl.DeleteRenderbuffer
	gl.impl_DeleteShader = auto_cast webgl.DeleteShader
	// gl.impl_DeleteTexture = auto_cast webgl.DeleteTexture
	gl.impl_DepthFunc = auto_cast webgl.DepthFunc
	gl.impl_DepthMask = auto_cast webgl.DepthMask
	gl.impl_DepthRange = auto_cast webgl.DepthRange
	gl.impl_DetachShader = auto_cast webgl.DetachShader
	gl.impl_Disable = auto_cast webgl.Disable
	gl.impl_DisableVertexAttribArray = auto_cast webgl.DisableVertexAttribArray
	gl.impl_DrawArrays = auto_cast webgl.DrawArrays
	gl.impl_DrawElements = auto_cast webgl.DrawElements
	gl.impl_Enable = auto_cast webgl.Enable
	gl.impl_EnableVertexAttribArray = auto_cast webgl.EnableVertexAttribArray
	gl.impl_Finish = auto_cast webgl.Finish
	gl.impl_Flush = auto_cast webgl.Flush
	gl.impl_FramebufferRenderbuffer = auto_cast webgl.FramebufferRenderbuffer
	gl.impl_FramebufferTexture2D = auto_cast webgl.FramebufferTexture2D
	gl.impl_FrontFace = auto_cast webgl.FrontFace
	gl.impl_GenerateMipmap = auto_cast webgl.GenerateMipmap
	gl.impl_GetAttribLocation = auto_cast webgl.GetAttribLocation
	// gl.impl_GetVertexAttribOffset = auto_cast webgl.GetVertexAttribOffset
	// gl.impl_GetProgramParameter = auto_cast webgl.GetProgramParameter
	// gl.impl_GetParameter = auto_cast webgl.GetParameter
	// gl.impl_GetParameter4i = auto_cast webgl.GetParameter4i
	gl.impl_Hint = auto_cast webgl.Hint
	gl.impl_IsBuffer = auto_cast webgl.IsBuffer
	gl.impl_IsEnabled = auto_cast webgl.IsEnabled
	gl.impl_IsFramebuffer = auto_cast webgl.IsFramebuffer
	gl.impl_IsProgram = auto_cast webgl.IsProgram
	gl.impl_IsRenderbuffer = auto_cast webgl.IsRenderbuffer
	gl.impl_IsShader = auto_cast webgl.IsShader
	gl.impl_IsTexture = auto_cast webgl.IsTexture
	gl.impl_LineWidth = auto_cast webgl.LineWidth
	gl.impl_LinkProgram = auto_cast webgl.LinkProgram
	gl.impl_PixelStorei = auto_cast webgl.PixelStorei
	gl.impl_PolygonOffset = auto_cast webgl.PolygonOffset
	gl.impl_ReadnPixels = auto_cast webgl.ReadnPixels
	gl.impl_RenderbufferStorage = auto_cast webgl.RenderbufferStorage
	gl.impl_SampleCoverage = auto_cast webgl.SampleCoverage
	gl.impl_Scissor = auto_cast webgl.Scissor
	gl.impl_StencilFunc = auto_cast webgl.StencilFunc
	gl.impl_StencilFuncSeparate = auto_cast webgl.StencilFuncSeparate
	gl.impl_StencilMask = auto_cast webgl.StencilMask
	gl.impl_StencilMaskSeparate = auto_cast webgl.StencilMaskSeparate
	gl.impl_StencilOp = auto_cast webgl.StencilOp
	gl.impl_StencilOpSeparate = auto_cast webgl.StencilOpSeparate
	gl.impl_TexImage2D = auto_cast webgl.TexImage2D
	gl.impl_TexSubImage2D = auto_cast webgl.TexSubImage2D
	gl.impl_TexParameterf = auto_cast webgl.TexParameterf
	gl.impl_TexParameteri = auto_cast webgl.TexParameteri
	gl.impl_Uniform1f = auto_cast webgl.Uniform1f
	gl.impl_Uniform2f = auto_cast webgl.Uniform2f
	gl.impl_Uniform3f = auto_cast webgl.Uniform3f
	gl.impl_Uniform4f = auto_cast webgl.Uniform4f
	gl.impl_Uniform1i = auto_cast webgl.Uniform1i
	gl.impl_Uniform2i = auto_cast webgl.Uniform2i
	gl.impl_Uniform3i = auto_cast webgl.Uniform3i
	gl.impl_Uniform4i = auto_cast webgl.Uniform4i
	gl.impl_UseProgram = auto_cast webgl.UseProgram
	gl.impl_ValidateProgram = auto_cast webgl.ValidateProgram
	gl.impl_VertexAttrib1f = auto_cast webgl.VertexAttrib1f
	gl.impl_VertexAttrib2f = auto_cast webgl.VertexAttrib2f
	gl.impl_VertexAttrib3f = auto_cast webgl.VertexAttrib3f
	gl.impl_VertexAttrib4f = auto_cast webgl.VertexAttrib4f
	gl.impl_VertexAttribPointer = auto_cast webgl.VertexAttribPointer
	gl.impl_Viewport = auto_cast webgl.Viewport
}


@export step :: proc "contextless" () -> bool {
	if !running { return true }

	context = runtime.default_context()

	if !inited {
		result := webgl.CreateCurrentContextById("canvas", nil)
		map_opengl_to_webgl_functions()

		for w in windows {
			w.setup()
		}
		inited = true
	}

	for w in windows {
		w.on_render()
	}

	// fmt.println("Running")
	return true
}


run :: proc() {
	// fmt.println("Called run")
	running = true
	// _run(_setup, _on_render)
}
