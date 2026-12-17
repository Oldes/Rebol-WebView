Rebol [
	purpose: "Specification for the Rebol-WebView CI workflow"
]

name: "Rebol-WebView CI"
nest: %Rebol-WebView.nest
on: [
	push pull_request [branches: [main]]
]
jobs: [
	windows [arch: [x64      ] runs-on: windows-2022]
	linux   [arch: [x64      ]]
	macos   [arch: [x64 arm64] if-rule: manual]
]
steps: [
	install "GTK and WebkitGTK" [libgtk-4-dev libwebkitgtk-6.0-dev] only linux
	cache  @WebView
	run    "Fix clang-format" "clang-format.exe -i ./webview/core/include/webview/detail/platform/linux/webkitgtk/dmabuf.hh" only windows
	lib    "Static WebView library @ARCH@" %cmake-webview-@ARCH@
	build  "Rebol/WebView extension @ARCH@" %webview-@ARCH@.rebx %webview-@OS@-@ARCH@.rebx
	test   %ci-test.r3 skip [windows-x86 windows-arm64 linux-x86]
	upload %*.rebx*
]
