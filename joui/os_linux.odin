package joui

import "core:dynlib"
import "base:runtime"
import "vendor:egl"

_Window :: struct {
}

/* Wayland
We are dynamically loading libwayland-client when we detect wayland running.
It should come preinstalled by the OS, besides reimplementing the wire protocol
would be thousands of lines of code.

EGL?
Short term todo - remove dependecies to wl_registry_interface, wl_compositor_interface, wl_surface_interface
Long term todo - implement the wayland protocol
*/

message :: struct {
   name: cstring,
   signature: cstring,
   types: [^]^wl_interface
}

// Interface symbols loaded from libwayland
wl_registry_interface, wl_compositor_interface, wl_surface_interface: ^wl_interface

xdg_shell_types := []^wl_interface {
	/* 0 */ nil,
//	/* 1 */ nil,
//	/* 2 */ nil,
//	/* 3 */ nil,
//	/* 4 */ &positioner_interface,
//	/* 5 */ &surface_interface,
//	/* 6 */ &wl.surface_interface,
//	/* 7 */ &toplevel_interface,
//	/* 8 */ &popup_interface,
//	/* 9 */ &surface_interface,
//	/*10 */ &positioner_interface,
//	/*11 */ &toplevel_interface,
//	/*12 */ &wl.seat_interface,
//	/*13 */ nil,
//	/*14 */ nil,
//	/*15 */ nil,
//	/*16 */ &wl.seat_interface,
//	/*17 */ nil,
//	/*18 */ &wl.seat_interface,
//	/*19 */ nil,
//	/*20 */ nil,
//	/*21 */ &wl.output_interface,
//	/*22 */ &wl.seat_interface,
//	/*23 */ nil,
//	/*24 */ &positioner_interface,
//	/*25 */ nil,
}

wl_interface :: struct {
   name: cstring,
   version: i32,
   method_count: i32,
   methods: [^]message,
   event_count: i32,
   events: [^]message,
}

display, registry, compositor, xdg_wm_base: rawptr

xdg_wm_base_interface, xdg_toplevel_interface: wl_interface

display_connect:           #type proc "c" (name: cstring) -> rawptr
display_dispatch:          #type proc "c" (display: rawptr) -> i32
proxy_marshal_constructor: #type proc "c" (proxy: rawptr, opcode: u32, interface: ^wl_interface, #c_vararg other: ..any) -> rawptr
proxy_marshal_flags:       #type proc "c" (proxy: rawptr, opcode: u32, interface: ^wl_interface, version: u32, flags: u32, #c_vararg args: ..any) -> rawptr
proxy_get_version:         #type proc "c" (proxy: rawptr) -> u32
proxy_add_listener:        #type proc "c" (proxy: rawptr, implementation: rawptr, data: rawptr) -> i32
display_roundtrip:         #type proc "c" (display: rawptr) -> i32

Registry_Listener :: struct {
    global: proc "c" (data: rawptr, registry: rawptr, name: u32, interface: cstring, version: u32),
    global_remove: proc "c" (data: rawptr, registry: rawptr, name: u32),
}

// Registry global handler
handle_global :: proc "c" (data: rawptr, registry: rawptr, name: u32, interface: cstring, version: u32) {
    context = runtime.default_context()
	// fmt.println("Handle_global called", registry, name, interface, version)
    
    if interface == "wl_compositor" {
        compositor = proxy_marshal_constructor(registry, 0, wl_compositor_interface, name, wl_compositor_interface.name, version)
        fmt.println("Got compositor")
	} else if interface == "xdg_wm_base" {
		// TODO add wm_base_listener
        xdg_wm_base = proxy_marshal_constructor(registry, 0, &xdg_wm_base_interface, name, xdg_wm_base_interface.name, version)
        fmt.println("Got xdg_wm_base")
    }
}

handle_global_remove :: proc "c" (data: rawptr, registry: rawptr, name: u32) {
    // Handle global removal if needed
}

display_get_registry :: proc(display: rawptr) -> rawptr {
    return proxy_marshal_constructor(display, 1/*WL_DISPLAY_GET_REGISTRY*/, wl_registry_interface, nil)
}

@(link_prefix="egl")
foreign egl {
    GetDisplay :: proc(display: rawptr) -> rawptr ---
    Initialize :: proc(dpy: rawptr, major, minor: ^i32) -> u32 ---
	ChooseConfig :: proc(dpy: rawptr, attribs: [^]i32, configs: [^]rawptr, config_cnt: i32, num_configs: ^i32) -> i32 ---
    CreateWindowSurface :: proc(dpy: rawptr, config: rawptr, win: rawptr, attrib_list: [^]i32) -> rawptr ---
    CreateContext :: proc(dpy: rawptr, config: rawptr, share: rawptr, attrib_list: [^]i32) -> rawptr ---
    MakeCurrent :: proc(dpy: rawptr, draw, read: rawptr, ctx: rawptr) -> u32 ---
    SwapBuffers :: proc(dpy: rawptr, surface: rawptr) -> u32 ---
}
foreign egl {
	eglGetError :: proc() -> i32 ---
}

import "core:fmt"
w: Window
create_window :: proc (title: string, width, height: f32) -> ^Window {
	waylib, ok := dynlib.load_library("libwayland-client.so")
	assert(ok, dynlib.last_error())
	display_connect = auto_cast dynlib.symbol_address(waylib, "wl_display_connect")
	display_dispatch = auto_cast dynlib.symbol_address(waylib, "wl_display_dispatch")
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

	asdf := [?]^wl_interface{&xdg_toplevel_interface}

	xdg_surface_requests := []message {
		{"destroy", "", raw_data(xdg_shell_types)[0:]},
		{"get_toplevel", "n", &asdf[0]},
		{"get_popup", "n?oo", raw_data(xdg_shell_types)[8:]}, // broken
		{"set_window_geometry", "iiii", raw_data(xdg_shell_types)[0:]},
		{"ack_configure", "u", raw_data(xdg_shell_types)[0:]},
	}

	xdg_surface_events := []message {
		{"configure", "u", raw_data(xdg_shell_types)[0:]},
	}

    xdg_surface_interface := wl_interface{
        name = "xdg_surface",
        version = 7,
		method_count = 5,
		event_count = 1,
		methods = raw_data(xdg_surface_requests),
		events = raw_data(xdg_surface_events),
    }

	xdg_wm_base_types := [?]^wl_interface{&xdg_surface_interface, wl_surface_interface}

	xdg_wm_base_requests := []message {
		{"destroy", "", raw_data(xdg_shell_types)[0:]},
		{"create_positioner", "n", raw_data(xdg_shell_types)[4:]}, // broken
		{"get_xdg_surface", "no", &xdg_wm_base_types[0]},
		{"pong", "u", raw_data(xdg_shell_types)[0:]},
	}

	xdg_wm_base_events := []message {
		{"ping", "u", raw_data(xdg_shell_types)[0:]},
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
		methods = raw_data(xdg_wm_base_requests), // TODO broken
		events = raw_data(xdg_wm_base_events), // TODO broken
	}

	display = display_connect(nil)
	assert(display != nil, "wl_display_connect failed")

	registry = display_get_registry(display)
	assert(registry != nil, "wl_display_get_registry failed")

    registry_listener := Registry_Listener{
        global = handle_global,
        global_remove = handle_global_remove,
    }
    proxy_add_listener(registry, &registry_listener, nil)
	display_roundtrip(display)
	assert(compositor != nil && xdg_wm_base != nil)

    surface := proxy_marshal_constructor(compositor, 0/*WL_COMPOSITOR_CREATE_SURFACE*/, wl_surface_interface, nil)
    assert(surface != nil, "Failed to create surface")

	// xdg_surface := proxy_marshal_constructor(xdg_wm_base, 2, &xdg_surface_interface, nil, surface)
	xdg_surface := proxy_marshal_flags(xdg_wm_base, 2, &xdg_surface_interface, proxy_get_version(xdg_wm_base), 0, nil, surface)
    assert(xdg_surface != nil, "Failed to create xdg_surface")

	xdg_toplevel := proxy_marshal_flags(xdg_surface, 1/*SURFACE_GET_TOP_LEVEL*/, &xdg_toplevel_interface, proxy_get_version(xdg_surface), 0, nil)
    assert(xdg_toplevel != nil, "Failed to create xdg_toplevel")

	proxy_marshal_flags(surface, 6/*SURFACE_COMMIT*/, nil, proxy_get_version(surface), 0)

	// TODO add surface listener
	// TODO add toplevel listener

	egl_display := GetDisplay(display)
	assert(Initialize(egl_display, nil, nil) == 1, "EGL Initialize failed")

	attribs := [?]i32{
		0x3040 /*EGL_RENDERABLE_TYPE*/, 0x0008 /*EGL_OPENGL_BIT*/,
		0x3038 /*EGL_NONE*/
	};

	egl_config: rawptr
	returned: i32
	assert(ChooseConfig(egl_display, &attribs[0], &egl_config, 1, &returned) == 1, "EGL ChooseConfig failed")

	//CreateWindowSurface(egl_display, egl_config, egl_

	fmt.println("looping")
	for display_dispatch(display) != -1 {}

	return &w
}

run :: proc() {
	fmt.println("Event loop TODO")
}
