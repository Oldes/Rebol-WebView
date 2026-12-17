[![rebol-webview](https://github.com/user-attachments/assets/011dd7a4-7aea-4cf4-9212-77038144b7d5)](https://github.com/Oldes/Rebol-WebView)
[![Rebol-WebView CI](https://github.com/Oldes/Rebol-WebView/actions/workflows/main.yml/badge.svg)](https://github.com/Oldes/Rebol-WebView/actions/workflows/main.yml)
[![Gitter](https://badges.gitter.im/rebol3/community.svg)](https://app.gitter.im/#/room/#Rebol3:gitter.im)
[![Zulip](https://img.shields.io/badge/zulip-join_chat-brightgreen.svg)](https://rebol.zulipchat.com/)


# Rebol/WebView

[WebView](https://github.com/webview/webview) extension for [Rebol3](https://github.com/Oldes/Rebol3) (version 3.22.21+). Embeds native WebView windows (Windows WebView2, macOS WKWebView, Linux WebKitGTK) into Rebol, enabling HTML/JS/CSS rendering and interaction with Rebol. Supports window creation, navigation, HTML/JS evaluation, title and size setting, and window events.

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
pumped while the script is in `wait` (or calls `poll-events`), and - with a
Rebol version which polls devices during evaluation (`RDO_POLL_EVAL`) - also
every 50ms while code is evaluated. So the windows keep repainting and resizing
during a long computation; calls and events from them are only queued then,
and handled once the script asks for them.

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
* `focus` brings a window to the front and moves the keyboard focus into its
  page. The focus a new window gets may be lost when its page loads, so call it
  once the page is ready (for example from the page's first call to Rebol).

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

### Interrupting an evaluation

A function bound with `bind/escape` is not a call: it interrupts the running
evaluation instead, the same way as CTRL+C in the console. It works while Rebol
is busy, because the windows are pumped also during evaluation. Its promise
resolves to `null` at once and nothing is queued in `calls`.

```rebol
webview/bind/escape w "interrupt"
;; in the page: window.interrupt() stops a long running evaluation
```

The REPL reports an interrupted evaluation as `(interrupted)`; a script can
catch it with `catch/quit`, which returns it as an error with `id: 'halt`.

## Demo: the Rebol console in a window

[`demo/xterm-demo.r3`](demo/xterm-demo.r3) runs the Rebol REPL in a terminal
([xterm.js](https://xtermjs.org), bundled in `demo/xterm/`) in a WebView window.
The terminal is a port which is both `system/ports/input` and
`system/ports/output`: the REPL's line editor takes its keys from it
(`read-key`) and writes to it, `print` output goes to it, and `ask`/`input`
read from it. So everything works as in a real console - multi-line input, TAB
completion, history, `ask-password` (shown as `*`) - and:

* `show image` displays an image inline (an `image!`, or PNG/JPEG/GIF data or
  file), e.g. one drawn with the Blend2D or AGG extension:
  `show draw 200x200 [fill red circle 100x100 80]`
* CTRL+C interrupts a running evaluation (through a `bind/escape` function),
  CTRL+V pastes (pasted text is processed at once), CTRL+C with a selection copies.
* The menu in the top right corner (or CTRL +/-/0) changes the font size.

It needs a Rebol version with output redirection through `system/ports/output`,
`read-key` from `system/ports/input` and device polling during evaluation.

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
