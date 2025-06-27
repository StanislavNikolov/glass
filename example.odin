package example

import "joui"
import "core:fmt"

window: ^joui.Window

render :: proc() {
	fmt.println("user's render:", window.position)
	joui.clear(joui.BLACK)
	joui.draw_rect(10, 50, 20, 20, joui.BLACK)
	joui.draw_rect(00, 00, 20, 20, joui.BLACK)
}

main :: proc() {
	window = joui.create_window("Joui")
	window.on_render = render
	joui.run()
}
