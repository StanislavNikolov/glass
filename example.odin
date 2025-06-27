package example

import "joui"
import "core:fmt"
import "core:os"

window: ^joui.Window

x: i32 = 0

render :: proc() {
	// fmt.println("user's render:", window.position, x)
	joui.clear(joui.BLACK)
	joui.draw_rect(x, 50, 20, 20, joui.BLACK)
	joui.draw_rect(00, 00, 20, 20, joui.BLACK)
	x += 1
}

main :: proc() {
	window = joui.create_window("Joui")
	window.on_render = render
	joui.run()
}
