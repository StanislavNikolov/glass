package glass

import "core:fmt"
import "core:dynlib"
import "base:runtime"
import "vendor:egl"
import gl "vendor:OpenGL"

_Window :: struct {
	surface: rawptr,
	xdg_surface: rawptr,
	xdg_toplevel: rawptr,

	// I know, I know. joui.Window has w of type _Window that has egl_window....
	// This is the whole goddamn reason this library is needed
	egl_window: egl.NativeWindowType,
	egl_surface: egl.Surface,
	egl_context: egl.Context,
}

message :: struct {
   name: cstring,
   signature: cstring,
   types: [^]^wl_interface
}

// Interface symbols loaded from libwayland
wl_registry_interface, wl_compositor_interface, wl_surface_interface: ^wl_interface

wl_interface :: struct {
   name: cstring,
   version: i32,
   method_count: i32,
   methods: [^]message,
   event_count: i32,
   events: [^]message,
}

array :: struct {
   size: i64,
   alloc: i64,
   data: rawptr
}

xdg_wm_base_interface, xdg_surface_interface, xdg_toplevel_interface, xdg_positioner_interface: wl_interface

display_connect:           #type proc "c" (name: cstring) -> rawptr
display_dispatch:          #type proc "c" (display: rawptr) -> i32
proxy_marshal_constructor: #type proc "c" (proxy: rawptr, opcode: u32, interface: ^wl_interface, #c_vararg other: ..any) -> rawptr
proxy_marshal_flags:       #type proc "c" (proxy: rawptr, opcode: u32, interface: ^wl_interface, version: u32, flags: u32, #c_vararg args: ..any) -> rawptr
proxy_get_version:         #type proc "c" (proxy: rawptr) -> u32
proxy_add_listener:        #type proc "c" (proxy: rawptr, implementation: rawptr, data: rawptr) -> i32
display_roundtrip:         #type proc "c" (display: rawptr) -> i32
egl_window_create:         #type proc "c" (surface: rawptr, width, height: i32) -> rawptr
egl_window_resize:         #type proc "c" (surface: rawptr, width, height, dx, dy: i32) -> rawptr

Registry_Listener :: struct {
    global: proc "c" (data: rawptr, registry: rawptr, name: u32, interface: cstring, version: u32),
    global_remove: proc "c" (data: rawptr, registry: rawptr, name: u32),
}

WM_base_listener :: struct {
	ping : proc "c" (data: rawptr, wm_base: rawptr, serial_: uint),
}

Surface_listener :: struct {
	configure : proc "c" (data: rawptr, surface: rawptr, serial_: uint),
}

Toplevel_listener :: struct {
	configure : proc "c" (data: rawptr, toplevel: rawptr, width_: int, height_: int, states: array),
	close : proc "c" (data: rawptr, toplevel: rawptr),
	configure_bounds : proc "c" (data: rawptr, toplevel: rawptr, width_: int, height: int),
	wm_capabilities : proc "c" (data: rawptr, toplevel: rawptr, capabilities: array),
}


// Registry global handler
cb_registry_global_add :: proc "c" (data: rawptr, registry: rawptr, name: u32, interface: cstring, version: u32) {
    context = runtime.default_context()
	// fmt.println("Handle_global called", registry, name, interface, version)
    
    if interface == "wl_compositor" {
        compositor = proxy_marshal_constructor(registry, 0, wl_compositor_interface, name, wl_compositor_interface.name, version)
        fmt.println("Got compositor")
	} else if interface == "xdg_wm_base" {
        xdg_wm_base = proxy_marshal_constructor(registry, 0, &xdg_wm_base_interface, name, xdg_wm_base_interface.name, version)
        fmt.println("Got xdg_wm_base")
    }
}

cb_registry_global_remove :: proc "c" (data: rawptr, registry: rawptr, name: u32) {
    // Handle global removal if needed
}

cb_wm_base_ping :: proc "c" (data: rawptr, wm_base: rawptr, serial: uint) {
	proxy_marshal_flags(wm_base, 3/*WM_BASE_PONG*/, nil, proxy_get_version(wm_base), 0, serial)
}

cb_surface_configure :: proc "c" (data: rawptr, surface: rawptr, serial: uint) {
	context = runtime.default_context()
	fmt.println("surface_configure:", serial)
	proxy_marshal_flags(surface, 4/*SURFACE_ACK_CONFIGURE*/, nil, proxy_get_version(surface), 0, serial)
}

cb_toplevel_configure :: proc "c" (data: rawptr, toplevel: rawptr, width, height: int, states: array) {
	context = runtime.default_context()
	w := cast(^Window)data
	fmt.println("toplevel_configure:", width, height, states)
	proxy_marshal_flags(w.surface, 6/*SURFACE_COMMIT*/, nil, proxy_get_version(w.surface), 0)
	egl_window_resize(w.egl_window, i32(width), i32(height), 0, 0)
	w.size = [2]f32{f32(width), f32(height)}
}

cb_toplevel_close :: proc "c" (data: rawptr, toplevel: rawptr) {
	context = runtime.default_context()
	fmt.println("toplevel_close")
}

cb_toplevel_configure_bounds :: proc "c" (data: rawptr, toplevel: rawptr, width, height: int) {
	context = runtime.default_context()
	fmt.println("toplevel_configure:", width, height)
}


egl_set_proc_address :: proc(ptr: ^rawptr, name: cstring) {
	ptr^ = egl.GetProcAddress(name)
}

// types := [?]^wl_interface{&xdg_toplevel_interface, &xdg_positioner_interface}

xdg_shell_types := []^wl_interface {
	nil,
	nil,
	nil,
	nil,
	nil, // &positioner_interface,
	&xdg_surface_interface,
	wl_surface_interface,
	&xdg_toplevel_interface,
	nil, // &popup_interface,
	&xdg_surface_interface,
	nil, // &positioner_interface,
	&xdg_toplevel_interface,
	nil, //wl_seat_interface,
	nil,
	nil,
	nil,
	nil, //&wl.seat_interface,
	nil,
	nil, //&wl.seat_interface,
	nil,
	nil,
	nil, //&wl.output_interface,
	nil, //&wl.seat_interface,
	nil,
	nil, //&positioner_interface,
	nil,
}

xdg_surface_requests := []message {
	{"destroy", "", raw_data(xdg_shell_types)[0:]},
	{"get_toplevel", "n", raw_data(xdg_shell_types)[7:]},
	{"get_popup", "n?oo", raw_data(xdg_shell_types)[8:]},
	{"set_window_geometry", "iiii", raw_data(xdg_shell_types)[0:]},
	{"ack_configure", "u", raw_data(xdg_shell_types)[0:]},
}

xdg_surface_events := []message {
	{"configure", "u", raw_data(xdg_shell_types)[0:]},
}

xdg_wm_base_requests := []message {
	{"destroy", "", raw_data(xdg_shell_types)[0:]},
	{"create_positioner", "n", raw_data(xdg_shell_types)[4:]},
	{"get_xdg_surface", "no", raw_data(xdg_shell_types)[5:]},
	{"pong", "u", raw_data(xdg_shell_types)[0:]},
}

xdg_wm_base_events := []message {
	{"ping", "u", raw_data(xdg_shell_types)[0:]},
}

xdg_toplevel_requests := []message {
	{"destroy", "", raw_data(xdg_shell_types)[0:]},
	{"set_parent", "?o", raw_data(xdg_shell_types)[11:]},
	{"set_title", "s", raw_data(xdg_shell_types)[0:]},
	{"set_app_id", "s", raw_data(xdg_shell_types)[0:]},
	{"show_window_menu", "ouii", raw_data(xdg_shell_types)[12:]},
	{"move", "ou", raw_data(xdg_shell_types)[16:]},
	{"resize", "ouu", raw_data(xdg_shell_types)[18:]},
	{"set_max_size", "ii", raw_data(xdg_shell_types)[0:]},
	{"set_min_size", "ii", raw_data(xdg_shell_types)[0:]},
	{"set_maximized", "", raw_data(xdg_shell_types)[0:]},
	{"unset_maximized", "", raw_data(xdg_shell_types)[0:]},
	{"set_fullscreen", "?o", raw_data(xdg_shell_types)[21:]},
	{"unset_fullscreen", "", raw_data(xdg_shell_types)[0:]},
	{"set_minimized", "", raw_data(xdg_shell_types)[0:]},
}

xdg_toplevel_events := []message {
	{"configure", "iia", raw_data(xdg_shell_types)[0:]},
	{"close", "", raw_data(xdg_shell_types)[0:]},
	{"configure_bounds", "4ii", raw_data(xdg_shell_types)[0:]},
	{"wm_capabilities", "5a", raw_data(xdg_shell_types)[0:]},
}

wm_base_listener := WM_base_listener{cb_wm_base_ping}
surface_listener := Surface_listener{cb_surface_configure}
toplevel_listener := Toplevel_listener{
	cb_toplevel_configure,
	cb_toplevel_close,
	cb_toplevel_configure_bounds,
	nil
}

init_wayland_bullshit :: proc() {
	// waylib, ok := dynlib.load_library("/home/stjo/joui/wayland/build/src/libwayland-client.so")
	waylib, ok := dynlib.load_library("libwayland-client.so")
	assert(ok, dynlib.last_error())
	display_connect = auto_cast dynlib.symbol_address(waylib, "wl_display_connect")
	display_dispatch = auto_cast dynlib.symbol_address(waylib, "wl_display_dispatch")
	//display_dispatch_pending = auto_cast dynlib.symbol_address(waylib, "wl_display_dispatch_pending")
	proxy_marshal_constructor = auto_cast dynlib.symbol_address(waylib, "wl_proxy_marshal_constructor")
	proxy_marshal_flags = auto_cast dynlib.symbol_address(waylib, "wl_proxy_marshal_flags")
	proxy_add_listener = auto_cast dynlib.symbol_address(waylib, "wl_proxy_add_listener")
	proxy_get_version = auto_cast dynlib.symbol_address(waylib, "wl_proxy_get_version")
	display_roundtrip = auto_cast dynlib.symbol_address(waylib, "wl_display_roundtrip")
    wl_registry_interface = auto_cast dynlib.symbol_address(waylib, "wl_registry_interface")
    wl_compositor_interface = auto_cast dynlib.symbol_address(waylib, "wl_compositor_interface")
    wl_surface_interface = auto_cast dynlib.symbol_address(waylib, "wl_surface_interface")

	wayegl, ok2 := dynlib.load_library("libwayland-egl.so")
	assert(ok2, dynlib.last_error())
	egl_window_create = auto_cast dynlib.symbol_address(wayegl, "wl_egl_window_create")
	egl_window_resize = auto_cast dynlib.symbol_address(wayegl, "wl_egl_window_resize")

	xdg_positioner_interface = wl_interface{
		name = "xdg_positioner",
		version = 7,
		method_count = 10,
		event_count = 0,
		methods = nil//raw_data(positioner_requests),
	}

    xdg_surface_interface = wl_interface{
        name = "xdg_surface",
        version = 7,
		method_count = 5,
		event_count = 1,
		methods = raw_data(xdg_surface_requests),
		events = raw_data(xdg_surface_events),
    }

	xdg_wm_base_interface = wl_interface{
		name = "xdg_wm_base",
		version = 7,
		method_count = 4,
		event_count = 1,
		methods = raw_data(xdg_wm_base_requests),
		events = raw_data(xdg_wm_base_events),
	}

	xdg_toplevel_interface = wl_interface{
		name = "xdg_toplevel",
		version = 7,
		method_count = 14,
		event_count = 4,
		methods = raw_data(xdg_toplevel_requests),
		events = raw_data(xdg_toplevel_events),
	}
}

display, registry, compositor, xdg_wm_base: rawptr
egl_display: egl.Display
windows: [dynamic]^Window


@(private)
_create_window :: proc (w: ^Window) {
	width, height := w.options.size.x, w.options.size.y
	if width == 0 { width, height = 1280, 720 }
	if display_connect == nil {
		init_wayland_bullshit()
	}

	if display == nil {
		display = display_connect(nil)
		assert(display != nil, "wl_display_connect failed")

		registry = proxy_marshal_constructor(display, 1/*GET_REGISTRY*/, wl_registry_interface, nil)
		assert(registry != nil, "wl_display_get_registry failed")

		registry_listener := Registry_Listener{ cb_registry_global_add, cb_registry_global_remove }
		proxy_add_listener(registry, &registry_listener, nil)
		display_roundtrip(display)
		assert(compositor != nil && xdg_wm_base != nil)

		proxy_add_listener(xdg_wm_base, &wm_base_listener, nil)

		egl_display = egl.GetDisplay(cast(egl.NativeDisplayType)display)
	}

	append(&windows, w)

    w.surface = proxy_marshal_constructor(compositor, 0/*CREATE_SURFACE*/, wl_surface_interface, nil)
    assert(w.surface != nil, "Failed to create surface")

	// xdg_surface := proxy_marshal_constructor(xdg_wm_base, 2, &xdg_surface_interface, nil, surface)
	w.xdg_surface = proxy_marshal_flags(xdg_wm_base, 2, &xdg_surface_interface, proxy_get_version(xdg_wm_base), 0, nil, w.surface)
    assert(w.xdg_surface != nil, "Failed to create xdg_surface")
	proxy_add_listener(w.xdg_surface, &surface_listener, w)

	w.xdg_toplevel = proxy_marshal_flags(w.xdg_surface, 1/*GET_TOP_LEVEL*/, &xdg_toplevel_interface, proxy_get_version(w.xdg_surface), 0, nil)
    assert(w.xdg_toplevel != nil, "Failed to create xdg_toplevel")
	proxy_add_listener(w.xdg_toplevel, &toplevel_listener, w)

	proxy_marshal_flags(w.surface, 6/*COMMIT*/, nil, proxy_get_version(w.surface), 0)

	w.egl_window = auto_cast egl_window_create(w.surface, i32(width), i32(height))
	w.size = [2]f32{width, height}
	assert(egl.Initialize(egl_display, nil, nil) == true, "EGL Initialize failed")

	egl.BindAPI(egl.OPENGL_API)

	attribs := [?]i32{
		egl.RENDERABLE_TYPE, egl.OPENGL_BIT,
		egl.RED_SIZE, 8,
		egl.GREEN_SIZE, 8,
		egl.BLUE_SIZE, 8,
		egl.ALPHA_SIZE, 8,
		egl.STENCIL_SIZE, w.options.stencil_bits,
		egl.DEPTH_SIZE, w.options.depth_bits,
		egl.COLOR_BUFFER_TYPE, egl.RGB_BUFFER,
		egl.NONE
	};
	egl_config: egl.Config
	returned: i32
	assert(egl.ChooseConfig(egl_display, &attribs[0], &egl_config, 1, &returned) == true, "EGL ChooseConfig failed")

	w.egl_surface = egl.CreateWindowSurface(egl_display, egl_config, w.egl_window, nil)

	w.egl_context = egl.CreateContext(egl_display, egl_config, egl.NO_CONTEXT, nil)

	assert(egl.MakeCurrent(egl_display, w.egl_surface, w.egl_surface, w.egl_context) == true, "EGL MakeCurrent failed")

	gl.load_up_to(4, 1, auto_cast egl_set_proc_address)

}

/*
The Wayland backend opens a window and draws; it has no input yet, so it
renders every time the compositor has something to say. Everything below
the loop is still to be written.
*/
@(private)
_run :: proc() {
	for w in windows {
		curr_window = w
		if w.setup != nil { w.setup() }
	}

	for display_dispatch(display) != -1 {
		for w in windows {
			curr_window = w
			gl.Viewport(0, 0, i32(w.size.x), i32(w.size.y))
			if render() { egl.SwapBuffers(egl_display, w.egl_surface) }
		}
	}
}

@(private) _wake    :: proc "contextless" (w: ^Window) {}
@(private) _wake_at :: proc(w: ^Window, after_seconds: f32) {}
@(private) _apply_cursor :: proc(w: ^Window) {}
@(private) _set_title :: proc(w: ^Window, title: string) {}
@(private) _set_size :: proc(w: ^Window, size: [2]f32) {}
@(private) _set_position :: proc(w: ^Window, pos: [2]f32) {}
@(private) _set_pointer_position :: proc(w: ^Window, pos: [2]f32) {}
@(private) _popup_menu :: proc(w: ^Window, items: []string, pos: [2]f32) {}
@(private) _close_window :: proc(w: ^Window) {}

// Until the data device protocol is wired up, copy and paste work within the process.
@(private) process_clipboard: [dynamic]u8
@(private)
_clipboard_set :: proc(text: string) {
	clear(&process_clipboard)
	append(&process_clipboard, ..transmute([]u8)text)
}
@(private)
_clipboard_get :: proc(allocator: runtime.Allocator) -> string {
	b := make([]u8, len(process_clipboard), allocator)
	copy(b, process_clipboard[:])
	return string(b)
}
