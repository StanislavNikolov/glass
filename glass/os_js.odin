package glass

import "core:strings"
import "core:time"
import "core:sys/wasm/js"
import "core:math/linalg"
import "base:runtime"
import webgl "vendor:wasm/WebGL"
import gl "vendor:OpenGL"

foreign import wg "webgl"

_Window :: struct {
}


windows: [dynamic]^Window
inited, running := false, false

@(private)
_create_window :: proc(w: ^Window) {
	append(&windows, w)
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
	codes := [?]string{
		// "#version 300 es\n",
		// "precision highp float;\n",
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

bridge_GenTextures :: proc "c" (cnt: i32, textures: [^]u32) {
	context = runtime.default_context()
	assert(cnt == 1)
	textures[0] = u32(webgl.CreateTexture())
}

bridge_GenFramebuffers :: proc "c" (cnt: i32, framebuffers: [^]u32) {
	context = runtime.default_context()
	assert(cnt == 1)
	framebuffers[0] = u32(webgl.CreateFramebuffer())
}

bridge_DrawBuffer :: proc "c" (buf: u32) {
    bufs := [1]webgl.Enum{webgl.Enum(buf)}
    webgl.DrawBuffers(bufs[:])
}

bridge_UniformMatrix2fv :: proc "c" (loc: i32, cnt: i32, transpose: bool, value: [^]f32) {
	// context = runtime.default_context(); assert(cnt == 1)
	mat: ^matrix[2,2]f32 = auto_cast value
	webgl.UniformMatrix2fv(loc, linalg.transpose(mat^) if transpose else mat^)
}
bridge_UniformMatrix3fv :: proc "c" (loc: i32, cnt: i32, transpose: bool, value: [^]f32) {
	// context = runtime.default_context(); assert(cnt == 1)
	mat: ^matrix[3,3]f32 = auto_cast value
	webgl.UniformMatrix3fv(loc, linalg.transpose(mat^) if transpose else mat^)
}
bridge_UniformMatrix4fv :: proc "c" (loc: i32, cnt: i32, transpose: bool, value: [^]f32) {
	// context = runtime.default_context(); assert(cnt == 1)
	mat: ^matrix[4,4]f32 = auto_cast value
	webgl.UniformMatrix4fv(loc, linalg.transpose(mat^) if transpose else mat^)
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
	gl.impl_GenTextures        = auto_cast bridge_GenTextures
	gl.impl_GenFramebuffers    = auto_cast bridge_GenFramebuffers
	gl.impl_DrawBuffer         = auto_cast bridge_DrawBuffer

	gl.impl_BindVertexArray = auto_cast webgl.BindVertexArray
	gl.impl_Clear           = auto_cast webgl.Clear
	gl.impl_ClearColor      = auto_cast webgl.ClearColor
	gl.impl_GetError        = auto_cast webgl.GetError
	gl.impl_ReadBuffer      = auto_cast webgl.ReadBuffer

	// gl.impl_CheckFramebufferStatus = auto_cast webgl.CheckFramebufferStatus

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
	gl.impl_UniformMatrix2fv = auto_cast bridge_UniformMatrix2fv
	gl.impl_UniformMatrix3fv = auto_cast bridge_UniformMatrix3fv
	gl.impl_UniformMatrix4fv = auto_cast bridge_UniformMatrix4fv
	gl.impl_UseProgram = auto_cast webgl.UseProgram
	gl.impl_ValidateProgram = auto_cast webgl.ValidateProgram
	gl.impl_VertexAttrib1f = auto_cast webgl.VertexAttrib1f
	gl.impl_VertexAttrib2f = auto_cast webgl.VertexAttrib2f
	gl.impl_VertexAttrib3f = auto_cast webgl.VertexAttrib3f
	gl.impl_VertexAttrib4f = auto_cast webgl.VertexAttrib4f
	gl.impl_VertexAttribPointer = auto_cast webgl.VertexAttribPointer
	gl.impl_VertexAttribDivisor = auto_cast webgl.VertexAttribDivisor
	gl.impl_DrawElementsInstanced = auto_cast webgl.DrawElementsInstanced
	gl.impl_Viewport = auto_cast webgl.Viewport
}


// WIP implementation for multiple windows/webgl contexts
/*
@export step :: proc "contextless" () -> bool {
	if !running { return true }

	context = runtime.default_context()

	if !inited {
		js.evaluate("S=new CSSStyleSheet()")
		js.evaluate("S.insertRule(\"body{margin:0;min-height:100vh}\")")
		js.evaluate("S.insertRule(\"canvas{width:100%;height:100%}\")")
		js.evaluate("document.adoptedStyleSheets=[S]")
		js.evaluate("R=()=>{for(c of document.querySelectorAll('canvas')){r=c.getBoundingClientRect();c.width=r.width;c.height=r.height}}")

		map_opengl_to_webgl_functions()
		for w, i in windows {
			js.evaluate("_c=document.createElement('canvas')")

			set_id_cmd: [16]u8
			copy(set_id_cmd[:], "_c.id=")
			id := strconv.write_int(set_id_cmd[6:], i64(i), 10)
			js.evaluate(string(set_id_cmd[:6+len(id)]))

			js.evaluate("document.body.appendChild(_c)")
			result := webgl.CreateCurrentContextById(id, nil)
			w.setup()
		}
		inited = true
	}

	js.evaluate("R()")
	for w, i in windows {
		buf: [16]u8
		id := strconv.write_int(buf[:], i64(i), 10)
		webgl.SetCurrentContextById(id)
		rect := js.get_bounding_client_rect(id)
		w.size.x = f32(rect.width)
		w.size.y = f32(rect.height)
		webgl.Viewport(0, 0, i32(w.size.x), i32(w.size.y))
		w.on_render()
	}

	// fmt.println("Running")
	return true
}
*/

@(private)
js_modifiers :: proc(ctrl, shift, alt, meta: bool) -> (mods: Modifiers) {
	if shift { mods += {.Shift} }
	if ctrl  { mods += {.Control} }
	if alt   { mods += {.Alt} }
	if meta  { mods += {.Super} }
	return
}

js_cb_key :: proc (e: js.Event) {
	w := cast(^Window)e.user_data
	down := e.kind == .Key_Down

	gk: Key
	code := e.key.code
	switch {
	case len(code) == 4 && code[:3] == "Key":   gk = Key(u8(Key.A) + code[3] - 'A')
	case len(code) == 6 && code[:5] == "Digit": gk = Key(u8(Key.num0) + code[5] - '0')
	case:
		switch code {
			case "IntlBackslash": { gk = .apostrophe }
			case "Backquote": { gk = .apostrophe }
			case "Minus": { gk = .minus }
			case "Equal": { gk = .equals }
			case "BracketLeft": { gk = .left_bracket }
			case "BracketRight": { gk = .right_bracket }
			case "Semicolon": { gk = .semicolon }
			case "Quote": { gk = .quote }
			case "Backspace": { gk = .backspace }
			case "Delete": { gk = .delete }
			case "Backslash": { gk = .back_slash }
			case "Comma": { gk = .comma }
			case "Period": { gk = .dot }
			case "Slash": { gk = .forward_slash }
			case "Space": { gk = .space }
			case "Tab": { gk = .tab }
			case "Enter": { gk = .enter }
			case "Escape": { gk = .escape }
			case "AltLeft": { gk = .left_alt }
			case "AltRight": { gk = .right_alt }
			case "ControlLeft": { gk = .left_control }
			case "ControlRight": { gk = .right_control }
			case "MetaLeft": { gk = .left_super }
			case "MetaRight": { gk = .right_super }
			case "ShiftLeft": { gk = .left_shift }
			case "ShiftRight": { gk = .right_shift }
			case "ArrowUp": { gk = .arrow_up }
			case "ArrowDown": { gk = .arrow_down }
			case "ArrowLeft": { gk = .arrow_left }
			case "ArrowRight": { gk = .arrow_right }
			case "Home": { gk = .home }
			case "End": { gk = .end }
			case "PageUp": { gk = .page_up }
			case "PageDown": { gk = .page_down }
		}
	}

	mods := js_modifiers(e.key.ctrl, e.key.shift, e.key.alt, e.key.meta)
	push_event(w, {kind = .Key_Down if down else .Key_Up, key = gk, repeat = down && e.key.repeat, modifiers = mods})

	// KeyboardEvent.key is the text for keys that type something ("a", "é")
	// and a name for those that do not ("Enter", "ArrowLeft"); the names are
	// all longer than one character. Composed text from an input method does
	// not come this way and is not handled yet.
	if down && !e.key.ctrl && !e.key.meta {
		n := 0
		for r in e.key.key { n += 1 }
		if n == 1 {
			for r in e.key.key { if r >= 32 && r != 0x7f { push_event(w, {kind = .Text, char = r, modifiers = mods}) } }
		}
	}
}

js_cb_pointer :: proc (e: js.Event) {
	w := cast(^Window)e.user_data
	D := e.data.mouse
	p := w.pointer
	pos := [2]f32{f32(D.page.x), f32(D.page.y)} * w.scale
	mods := js_modifiers(D.ctrl, D.shift, D.alt, D.meta)
	if pos != p.pos { push_event(w, {kind = .Pointer_Move, pos = pos, modifiers = mods, delta = pos - p.pos}) }
	// MouseEvent.buttons has the right button second and the middle third, like glass.
	for b in 0..<3 {
		down := b in D.buttons
		if down == p.buttons[b] { continue }
		if down {
			// The browser does not say what the OS's double click time is; this is the usual default.
			clicks := count_click(w, pos, 500 * time.Millisecond, 5 * w.scale) if b == 0 else 1
			push_event(w, {kind = .Pointer_Down, pos = pos, modifiers = mods, button = b, clicks = clicks})
		} else {
			push_event(w, {kind = .Pointer_Up, pos = pos, modifiers = mods, button = b})
		}
	}
}

js_cb_wheel :: proc (e: js.Event) {
	w := cast(^Window)e.user_data
	delta := [2]f32{-f32(e.data.wheel.delta.x), -f32(e.data.wheel.delta.y)}
	if e.data.wheel.delta_mode == .Pixel {
		push_event(w, {kind = .Scroll, pos = w.pointer.pos, modifiers = w.modifiers, scroll_pixels = delta * w.scale})
	} else {
		push_event(w, {kind = .Scroll, pos = w.pointer.pos, modifiers = w.modifiers, scroll_lines = delta})
	}
}

js_cb_focus :: proc (e: js.Event) {
	w := cast(^Window)e.user_data
	w.focused = e.kind == .Focus
	if !w.focused {
		w.key_down = {}
		w.modifiers = {}
	}
	w.frame_wanted = true
}

// The browser calls this every animation frame.
@export step :: proc "contextless" () -> bool {
	if !running { return true }

	context = runtime.default_context()
	assert(len(windows) == 1)
	w := windows[0]

	if !inited {
		js.evaluate("S=new CSSStyleSheet()")
		js.evaluate("S.insertRule(\"body{margin:0}\")")
		js.evaluate("S.insertRule(\"canvas{width:100vw;height:100vh;display:block}\")")
		js.evaluate("document.adoptedStyleSheets=[S]")
		js.evaluate("R=()=>{s=window.devicePixelRatio;c.width=s*innerWidth;c.height=s*innerHeight}")

		js.evaluate("c=document.createElement('canvas')")
		js.evaluate("c.id=0;c.setAttribute('tabindex', 1)")
		js.evaluate("document.body.appendChild(c);c.focus()")

		map_opengl_to_webgl_functions()
		webgl.CreateCurrentContextById("0", nil)
		curr_window = w

		js.add_event_listener("0", .Key_Up, w, js_cb_key)
		js.add_event_listener("0", .Key_Down, w, js_cb_key)
		js.add_event_listener("0", .Pointer_Enter, w, js_cb_pointer)
		js.add_event_listener("0", .Pointer_Down,  w, js_cb_pointer)
		js.add_event_listener("0", .Pointer_Move,  w, js_cb_pointer)
		js.add_event_listener("0", .Pointer_Up,    w, js_cb_pointer)
		js.add_event_listener("0", .Pointer_Leave, w, js_cb_pointer)
		js.add_event_listener("0", .Wheel, w, js_cb_wheel)
		js.add_event_listener("0", .Focus, w, js_cb_focus)
		js.add_event_listener("0", .Blur,  w, js_cb_focus)

		w.focused = true
		if w.setup != nil { w.setup() }
		inited = true
	}

	// The canvas follows the page; a new size is a reason to draw.
	js.evaluate("R()")
	rect := js.get_bounding_client_rect("0")
	scale := f32(js.device_pixel_ratio())
	size := [2]f32{f32(rect.width), f32(rect.height)} * scale
	if size != w.size || scale != w.scale {
		w.size, w.scale = size, scale
		w.frame_wanted = true
	}
	if w.wake_at != {} && time.diff(time.now(), w.wake_at) <= 0 {
		w.wake_at = {}
		w.frame_wanted = true
	}
	if !w.frame_wanted { return true }

	curr_window = w
	webgl.Viewport(0, 0, i32(w.size.x), i32(w.size.y))
	render()
	return true
}

@(private)
_run :: proc() {
	running = true
}

// step looks at frame_wanted and wake_at every animation frame.
@(private) _wake    :: proc "contextless" (w: ^Window) {}
@(private) _wake_at :: proc(w: ^Window, after_seconds: f32) {}

@(private)
_apply_cursor :: proc(w: ^Window) {
	switch w.cursor {
	case .Arrow:             js.evaluate("c.style.cursor='default'")
	case .IBeam:             js.evaluate("c.style.cursor='text'")
	case .Pointing_Hand:     js.evaluate("c.style.cursor='pointer'")
	case .Crosshair:         js.evaluate("c.style.cursor='crosshair'")
	case .Grab:              js.evaluate("c.style.cursor='grab'")
	case .Grabbing:          js.evaluate("c.style.cursor='grabbing'")
	case .Not_Allowed:       js.evaluate("c.style.cursor='not-allowed'")
	case .Resize_Horizontal: js.evaluate("c.style.cursor='ew-resize'")
	case .Resize_Vertical:   js.evaluate("c.style.cursor='ns-resize'")
	case .Resize_NWSE:       js.evaluate("c.style.cursor='nwse-resize'")
	case .Resize_NESW:       js.evaluate("c.style.cursor='nesw-resize'")
	case .Hidden:            js.evaluate("c.style.cursor='none'")
	}
	if w.pointer_locked != w.applied_lock {
		js.evaluate("c.requestPointerLock()" if w.pointer_locked else "document.exitPointerLock()")
	}
}

// The browser clipboard is asynchronous and permission gated; until that is
// wired up, copy and paste work within the page.
@(private) page_clipboard: [dynamic]u8
@(private)
_clipboard_set :: proc(text: string) {
	clear(&page_clipboard)
	append(&page_clipboard, ..transmute([]u8)text)
}
@(private)
_clipboard_get :: proc(allocator: runtime.Allocator) -> string {
	return strings.clone(string(page_clipboard[:]), allocator)
}

// A page has one window, which is the page: there is nothing to move, size
// or close, and no native menus.
@(private) _set_title :: proc(w: ^Window, title: string) {}
@(private) _set_size :: proc(w: ^Window, size: [2]f32) {}
@(private) _set_position :: proc(w: ^Window, pos: [2]f32) {}
@(private) _set_pointer_position :: proc(w: ^Window, pos: [2]f32) {}
@(private) _popup_menu :: proc(w: ^Window, items: []string, pos: [2]f32) {}
@(private) _close_window :: proc(w: ^Window) {}
