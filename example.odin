package example

import "joui"
import "core:fmt"
import "core:math/linalg"
import "core:math/rand"
import "core:time"

window: ^joui.Window

times: [dynamic]time.Time

N :: 100
box_positions: [N][2]f32
box_colors: [N][4]u8

render :: proc() {
	// fmt.println("user's render:", window.position, x)
	joui.clear_background(joui.BLACK)

	for i in 0..<len(box_positions) {
		joui.draw_rect(box_positions[i].x, box_positions[i].y, 20, 20, box_colors[i])
	}
	color := joui.RED if window.buttons[0] else joui.BLUE
	joui.draw_rect(window.mouse.x-10, window.mouse.y-10, 20, 20, color)
	now := time.now()
	append(&times, now)
	for time.diff(times[0], now)  > time.Second {
		pop_front(&times)
	}
	fmt.println("Renders last second", len(times))
}

main :: proc() {
	window = joui.create_window("Joui", 1200, 800)
	window.on_render = render

	for &p in box_positions {
		p.x = rand.float32_range(0, window.size.x)
		p.y = rand.float32_range(0, window.size.y)
	}
	for &c in box_colors {
		_ = rand.read(c[:])
	}

	joui.run()
}
