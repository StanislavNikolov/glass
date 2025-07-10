package test

import "core:fmt"
import "core:time"
import rl "vendor:raylib"

main :: proc() {
	rl.InitWindow(1024, 1024, "raylib")
	rl.SetTargetFPS(rl.GetMonitorRefreshRate(rl.GetCurrentMonitor()))

	fps, last := 0, time.now()

	for !rl.WindowShouldClose() {
		rl.BeginDrawing()
		rl.ClearBackground(rl.BLACK)
		rl.DrawRectangle(rl.GetMouseX()-10, rl.GetMouseY()-10, 20, 20, rl.RED)

		fps += 1
		if time.since(last) > time.Second {
			fmt.println("FPS:", fps)
			fps = 0
			last = time.now()
		}
		rl.EndDrawing()
	}
}
