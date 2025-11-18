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
hide/show/set_cursor()| ☑️      | ☑️    | ❌      | ❌ | ❌
set_min_size()        | ❌      | ❌    | ❌      | ❌ | ❌
set_size()            | ☑️      | ❌    | ❌      | ❌ | ❌
set_posisition()      | ☑️      | ❌    | 💀      | ❌ | ❌

☑️  - works!  
❌ - not yet implemented  
💀 - cannot be implemented (not allowed)
