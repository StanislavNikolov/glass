package example

import "joui"
import "core:fmt"
import "core:math/linalg"

window: ^joui.Window

enemy: [2]f32

render :: proc() {
	// fmt.println("user's render:", window.position, x)
	joui.clear(joui.BLACK)
	joui.draw_rect(enemy.x, enemy.y, 20, 20, joui.BLUE)

	color := [4]f32{1,0,0,1} if window.buttons[0] else [4]f32{0,0,1,1}
	joui.draw_rect(window.mouse.x-10, window.mouse.y-10, 20, 20, color)

	vec := linalg.normalize0(window.mouse - enemy)
	enemy += vec
	
	// fmt.println(window.mousepos, window.size)
}

main :: proc() {
	window = joui.create_window("Joui", 1200, 800)
	window.on_render = render
	joui.run()
}
