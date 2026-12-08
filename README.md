Feature               | Windows | MacOS | Wayland | Web | X11 
----------------------|---------|-------|---------|-----|--------
create_window()       | ☑️      | ☑️    | ☑️      | ☑️ | ❌
close_window()        | ☑️      | ❌    | ❌      | ❌ | ❌
opengl context        | ☑️      | ☑️    | ☑️      | ☑️ | ❌
refresh rate sync     | ☑️      | ☑️    | ❌      | ☑️ | ❌
smooth move/resize    | ☑️      | ☑️    | ❌      | ☑️ | ❌
scale (DPI)           | ☑️      | ☑️    | ❌      | ☑️ | ❌
os theme              | ☑️      | ☑️    | ❌      | ❌ | ❌
transparent windows   | ❌      | ❌    | ☑️      | ❌ | ❌
mouse input           | ☑️      | ☑️    | ❌      | ☑️ | ❌
keyboard buttons      | ☑️      | ☑️    | ❌      | ☑️ | ❌
keyboard languages    | ❌      | ❌    | ❌      | ❌ | ❌
touch input           | ☑️      | ❌    | ❌      | ❌ | ❌
pen input             | ☑️      | ❌    | ❌      | ❌ | ❌
gamepad input         | ❌      | ❌    | ❌      | ❌ | ❌
window position       | ☑️      | ☑️    | 💀      | ❌ | ❌
set_title()           | ☑️      | ☑️    | ❌      | ❌ | ❌
set_icon()            | ❌      | ❌    | ❌      | ❌ | ❌
cursor, pointer_locked | ☑️      | ☑️    | ❌      | ☑️ | ❌
set_min_size()        | ❌      | ❌    | ❌      | ❌ | ❌
set_size()            | ☑️      | ❌    | ❌      | ❌ | ❌
set_posisition()      | ☑️      | ❌    | 💀      | ❌ | ❌
event list (w.events)  | ☑️      | ☑️    | ❌      | ☑️ | ❌
text input, dead keys  | ☑️      | ☑️    | ❌      | ☑️ | ❌
input method commits   | ☑️      | ☑️    | ❌      | ❌ | ❌
OS double click timing | ☑️      | ☑️    | ❌      | ❌ | ❌
focus tracking         | ☑️      | ☑️    | ❌      | ☑️ | ❌
clipboard              | ☑️      | ☑️    | ❌      | in page | ❌
frames only on demand  | ☑️      | ☑️    | ❌      | ☑️ | ❌
hit_test (drag regions)| ☑️      | ☑️    | ❌      | ❌ | ❌
unified titlebar       | ❌      | ☑️    | ❌      | ❌ | ❌
popup_menu()           | ☑️      | ☑️    | ❌      | ❌ | ❌
headless (offscreen)   | ❌      | ☑️    | ❌      | ❌ | ❌

☑️  - works!  
❌ - not yet implemented  
💀 - cannot be implemented (not allowed)

The whole public API is `glass/common.odin`; each `os_*.odin` implements the
private procs it calls, so a backend that is missing one does not compile.

Only the macOS backend has been run since the API was reworked (events,
`Window_Options`, `request_frame`, `hit_test`, `cursor`). Windows, Wayland and
the web type-check against it but are untested, and Wayland still has no
input. An input method's composition in progress is not shown yet, only the
text it commits.

The macOS backend needs macOS 14 or later, for the view's display link.

## Headless

For tests and CI, a window can run with nothing on screen. There is no
NSApplication, no window and no Dock icon, and it never takes focus. The app
draws into an offscreen framebuffer on its own CGL context, so `glReadPixels`
still sees every frame. Turn it on with `Window_Options.headless`, or for any
glass app without changing its code:

```bash
GLASS_HEADLESS=1 ./app            # offscreen
GLASS_HEADLESS_SCALE=2 ...        # pixels per point (default 1)
GLASS_HEADLESS_FPS=0 ...          # frames back to back (default: paced at 60)
```

No input arrives from the OS, so the app has to drive itself (frost's
`FROST_SCRIPT` does). `set_size` resizes the framebuffer. The clipboard is
private to the process, and cursors and menus do nothing. macOS only for now
(`glass/headless_darwin.odin`).
