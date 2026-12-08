[![Rebol-WebView CI](https://github.com/Oldes/Rebol-WebView/actions/workflows/main.yml/badge.svg)](https://github.com/Oldes/Rebol-WebView/actions/workflows/main.yml)

# Rebol/WebView

[WebView](https://github.com/webview/webview) extension for [Rebol3](https://github.com/Oldes/Rebol3) (version 3.20.0+). Embeds native WebView controls (Windows WebView2, macOS WKWebView, Linux WebKitGTK) into Rebol, enabling HTML/JS/CSS rendering and bi-directional interaction in separate threads. Supports window creation, navigation, HTML/JS evaluation, title and size setting, and handle management.

Currently a work in progress on Linux/macOS support.


## Usage
```rebol
webview: import webview

;; Create two WebView windows (each running in its own thread)
w1: webview/create
w2: webview/create

;; Set window titles
webview/set-title w1 "Rebol Function Dictionary"
webview/set-title w2 "Hello from Rebol!"

;; Navigate to a web page in the first window
webview/navigate w1 https://rebol.tech/docs/functions.html

;; Set HTML content in the second window
webview/set-html w2 {<font color="red">Hello from Rebol!</font>}

;; Set size of the window
webview/set-size w2 600x200 3 ;; 3 = fixed size

;; Work in Rebol as needed...
wait 1

;; Evaluate JavaScript code
webview/eval w2 "alert('Hello from JavaScript!');"
wait 10

;; Close the first window
webview/close w1

;; Or close by releasing the window handle
release w2
```

## Extension commands:


#### `version`
Get the library's version information

#### `create`
Create a new WebView handle
* `/debug` Enable developer tools if supported by the backend

#### `eval` `:webview` `:code`
Evaluates arbitrary JavaScript code
* `webview` `[handle!]` webview instance
* `code` `[string!]` JS code to evaluate

#### `set-title` `:webview` `:title`
Updates the title of the native window
* `webview` `[handle!]` webview instance
* `title` `[string!]` new title

#### `set-size` `:webview` `:size` `:hint`
Updates the size of the native window
* `webview` `[handle!]` webview instance
* `size` `[pair!]` new size
* `hint` `[integer!]` NONE=0, MIN=1, MAX=2, FIXED=3

#### `set-html` `:webview` `:html`
Load HTML content into the webview
* `webview` `[handle!]` webview instance
* `html` `[string!]` HTML content

#### `navigate` `:webview` `:url`
Navigates webview to the given URL
* `webview` `[handle!]` webview instance
* `url` `[url! string!]` URL or properly encoded data URI

#### `init` `:webview` `:code`
Injects JavaScript code to be executed immediately upon loading a page
* `webview` `[handle!]` webview instance
* `code` `[string!]` JS code to be executed before window.onload

#### `close` `:webview`
Destroys a webview instance and closes the native window
* `webview` `[handle!]` webview instance

#### `doorbell-open` `:port`
Attaches a port to the WebView device
* `port` `[port!]`

#### `doorbell-close` `:port`
Detaches it again
* `port` `[port!]`

#### `doorbell-read` `:port`
Returns how many events are waiting
* `port` `[port!]`

#### `poll-events`
Pumps the native event loop and returns a block of event! values


## Used handles and its getters / setters

#### __WEBVIEW-HANDLE__ - WebView handle

```rebol
;Refinement       Gets                Sets                          Description
/resources        block!              none                          "example.."
/closed           logic!              none                          "True once the window is closed - by the user or the script"
```


## Other extension values:
```rebol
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
```
