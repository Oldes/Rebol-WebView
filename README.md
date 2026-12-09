[![Rebol-WebView CI](https://github.com/Oldes/Rebol-WebView/actions/workflows/main.yml/badge.svg)](https://github.com/Oldes/Rebol-WebView/actions/workflows/main.yml)

# Rebol/WebView

[WebView](https://github.com/webview/webview) extension for [Rebol3](https://github.com/Oldes/Rebol3) (version 3.22.5+). Embeds native WebView windows (Windows WebView2, macOS WKWebView, Linux WebKitGTK) into Rebol, enabling HTML/JS/CSS rendering and interaction with Rebol. Supports window creation, navigation, HTML/JS evaluation, title and size setting, and window events.

Currently a work in progress on Linux/macOS support.


## Usage
```rebol
webview: import webview

;; Create two WebView windows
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

;; Evaluate JavaScript code
webview/eval w2 "alert('Hello from JavaScript!');"

;; Handle events until the second window is closed
webview/do-events w2 func [event][
    print ["event:" event/type]
]

;; Close the first window
webview/close w1
```

## Windows and events

All windows live on the interpreter's own thread. Their native event loop is
pumped while the script is in `wait` (or calls `poll-events`), so a script which
never waits will not see its windows respond.

* When the user closes a window, a `close` event is queued. Its `source` is the
  window's handle. Events are collected with `poll-events`, which returns a
  block of `event!` values; `do-events` loops over them for one window.
* `webview/event-port` wakes a `wait` as soon as an event is queued, so a loop
  of your own can sleep until something happens:
  ```rebol
  forever [
      foreach evt webview/poll-events [print [evt/type mold evt/source]]
      if w1/closed [break]
      wait [webview/event-port 1]
  ]
  ```
* `w/closed` is `true` once the window is closed - by the user, by `close`, or
  when its handle was released. Closing a window from the script queues no event.
* Releasing a handle (or losing the last reference to it) closes its window;
  the native window is destroyed at the next `wait`.

## Calling Rebol from JavaScript

`bind` makes a JS function in the page which calls Rebol. Each call returns a
promise and arrives as a `custom` event; the call itself waits in the window's
`calls` block as `name id args`, where `args` is a JSON array of the arguments.
`reply` settles the promise with a JSON result (`/error` rejects it):

```rebol
webview/bind w "add"
webview/set-html w {<script>add(1, 2).then(r => document.body.innerText = r)</script>}
webview/do-events w func [event][
    if event/type = 'custom [
        foreach [name id args] take/all w/calls [
            args: load-json args
            webview/reply w id to-json args/1 + args/2
        ]
    ]
]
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

#### `bind` `:webview` `:name`
Makes window.<name>(...) in the page call Rebol (as `custom` events, read from the handle's `calls`)
* `webview` `[handle!]` webview instance
* `name` `[string!]` JS function name
* `/escape` Calling it interrupts the running evaluation instead (like CTRL+C in the console)

#### `reply` `:webview` `:id` `:result`
Settles the promise of a JavaScript call
* `webview` `[handle!]` webview instance
* `id` `[string!]` id of the call (from `calls`)
* `result` `[string!]` result as JSON
* `/error` reject the promise instead

#### `close` `:webview`
Destroys a webview instance and closes the native window
* `webview` `[handle!]` webview instance

#### `focus` `:webview`
Brings the window to the front and moves the keyboard focus into its page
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
/closed           logic!              none                          "True once the window is closed - by the user or the script"
/calls            block!              none                          "JavaScript calls waiting for a reply: [name id args ...]; args is a JSON array"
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
