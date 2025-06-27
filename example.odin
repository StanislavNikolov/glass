package example

import "joui"
import "core:fmt"

render :: proc() {
	fmt.println("my render is called")
	joui.draw_rect(10, 10, 20, 20, joui.BLACK)
}

main :: proc() {
	window_A := joui.create_window("Hello A!")
	window_B := joui.create_window("Hello B!")
	window_A.on_render = render
	joui.run()
}
