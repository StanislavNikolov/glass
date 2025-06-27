package example

import "joui"

render :: proc() {
	joui.clear(joui.BLUE)
	joui.draw_rect(10, 10, 20, 20, joui.BLACK)
}

main :: proc() {
	window_A := joui.create_window("Hello A!")
	// window_B := joui.create_window("Hello B!")
	window_A.on_render = render
	joui.run()
}
