REBOL [
	Title:   "Rebol WebView Extension"
	Name:    webview
	Version: 0.1.0
	Needs:   3.22.21
	Author:  @Oldes
	License: MIT
	Url:     https://github.com/Oldes/Rebol-WebView
	Purpose: {
		Native WebView windows (WebView2 / WebKitGTK / WKWebView) driven
		from Rebol. The windows live on the interpreter's thread and are
		pumped while the script is in WAIT.
	}
]

;; ---------------------------------------------------------------------------
;; C-side configuration
;; (the WebView library itself is included from the private webview-ext.h,
;; which must not be called webview.h - that is the library's own header)

;; Extra declarations the generated header must carry.
c-header: {
extern REBCNT Handle_WebView;
}

;; ---------------------------------------------------------------------------
;; Path-accessor words are collected from `handles:` below.
words: [
	arg: []
]

;; ---------------------------------------------------------------------------
;; Handle types and their path accessors.
handles: [
	webview-handle: [
		"WebView handle"
		;NAME        GET      SET    DESCRIPTION
		closed       logic!   none   "True once the window is closed - by the user or the script"
		calls        block!   none   "JavaScript calls waiting for a reply: [name id args ...]; args is a JSON array"
	]
]

;; ---------------------------------------------------------------------------
;; Commands. Order is significant - it fixes the command indices.
commands: [
	version: [
		"Get the library's version information"
	]
	create: [
		"Create a new WebView handle"
		/debug "Enable developer tools if supported by the backend"
	]
	eval: [
		"Evaluates arbitrary JavaScript code"
		webview [handle!] "webview instance"
		code    [string!] "JS code to evaluate"
	]
	set-title: [
		"Updates the title of the native window"
		webview [handle!] "webview instance"
		title   [string!] "new title"
	]
	set-size: [
		"Updates the size of the native window"
		webview [handle!] "webview instance"
		size    [pair!]   "new size"
		hint    [integer!] "NONE=0, MIN=1, MAX=2, FIXED=3"
	]
	set-html: [
		"Load HTML content into the webview"
		webview [handle!] "webview instance"
		html    [string!] "HTML content"
	]
	navigate: [
		"Navigates webview to the given URL"
		webview [handle!] "webview instance"
		url     [url! string!] "URL or properly encoded data URI"
	]
	init: [
		"Injects JavaScript code to be executed immediately upon loading a page"
		webview [handle!] "webview instance"
		code    [string!] "JS code to be executed before window.onload"
	]
	bind: [
		"Makes window.<name>(...) in the page call Rebol (as `custom` events, read from the handle's `calls`)"
		webview [handle!] "webview instance"
		name    [string!] "JS function name"
		/escape "Calling it interrupts the running evaluation instead (like CTRL+C in the console)"
	]
	reply: [
		"Settles the promise of a JavaScript call"
		webview [handle!] "webview instance"
		id      [string!] "id of the call (from `calls`)"
		result  [string!] "result as JSON"
		/error  "reject the promise instead"
	]
	close: [
		"Destroys a webview instance and closes the native window"
		webview [handle!] "webview instance"
	]
	focus: [
		"Brings the window to the front and moves the keyboard focus into its page"
		webview [handle!] "webview instance"
	]
	doorbell-open:  ["Attaches a port to the WebView device" port [port!]]
	doorbell-close: ["Detaches it again" port [port!]]
	doorbell-read:  ["Returns how many events are waiting" port [port!]]
	poll-events: [
		"Pumps the native event loop and returns a block of event! values"
		return: [block!]
	]
]

;; ---------------------------------------------------------------------------
;; Module body.
mezzanine: [
	sys/make-scheme [
		title: "Rebol/WebView event doorbell"
		name:  'webview
		actor: object [
			open:  func [port] [doorbell-open  port]
			close: func [port] [doorbell-close port]
			read:  func [port] [doorbell-read  port]
		]
	]

	;; Without a registered device `open` errors - the windows still work,
	;; `do-events` then just sleeps for the given delay.
	event-port: attempt [open [scheme: 'webview]]
	;; TRUE is what wakes WAIT; without it the doorbell rings into an empty hall.
	if port? event-port [event-port/awake: func [event] [true]]

	do-events: function [
		"Pumps WebView events until the given window is closed (by the user or the script)"
		window  [handle!]
		handler [any-function!] "Called with one event! for each event"
		/rate delay [number!] {Longest it may sleep with nothing to do (default: 0.05)}
	][
		delay: any [delay 0.05]
		wake:  either port? event-port [reduce [event-port delay]][delay]
		forever [
			foreach evt poll-events [handler evt]
			;; Checked after the events, so the handler still gets the
			;; `close` of a window the user closed. A script's own close
			;; queues no event, and a released handle has no fields at all.
			unless attempt [not window/closed] [exit]
			wait wake
		]
	]
]