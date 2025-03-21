package joui

import "core:fmt"
import mac "core:sys/darwin/Foundation"
foreign import "system:Cocoa.framework"
import "base:intrinsics"

//macstring :: proc (s: string) -> ^mac.String {
//	macstring := mac.String_alloc()
//	mac.String_initWithOdinString(macstring, s)
//	return macstring
//}

main :: proc () {
	app := mac.Application_sharedApplication()
	fmt.println(app)

	//mac.Application_setActivationPolicy(app, .Regular)
	window := mac.Window_alloc()
	fmt.println(window)

	mac.Window_initWithContentRect(
		window,
		{{0,0},{600,500}},
		mac.WindowStyleMask{.Titled, .Closable, .Resizable},
		.Buffered,
		false
	)

	mac.Window_setTitle(window, mac.MakeConstantString("Window title here"))
	mac.Window_makeKeyAndOrderFront(window, nil)
	run := intrinsics.objc_find_selector("run")
	fmt.println("run selector?", run)
	intrinsics.objc_send(nil, app, "run")
}
