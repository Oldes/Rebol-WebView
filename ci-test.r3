Rebol [
    title: "Rebol/WebView extension CI test"
]

print ["Running test on Rebol build:" mold to-block system/build]
system/options/quiet: false
system/options/log/rebol: 4

;; make sure that we load a fresh extension - the module directory may hold a
;; previously installed copy, which would import cleanly and quietly make
;; every test below meaningless.
try [system/modules/webview: none]

if CI?: any [
  "true" = get-env "CI"
  "true" = get-env "GITHUB_ACTIONS"
  "true" = get-env "TRAVIS"
  "true" = get-env "CIRCLECI"
  "true" = get-env "GITLAB_CI"
][
  ;; configure modules location for the CI test
  system/options/modules: dirize to-rebol-file any [
    get-env 'REBOL_MODULES_DIR
    system/options/modules
  ]
]

;; Honour an explicit directory outside CI as well, so a local run can be
;; pointed at the build output without pretending to be a CI runner.
if all [not CI?  modules-dir: get-env 'REBOL_MODULES_DIR][
  system/options/modules: dirize to-rebol-file modules-dir
]

webview: import 'webview
         import 'httpd

print ["Native WebView version:" webview/version]

errors: 0

;-----------------------------------------------------------------------
print-hline
print as-yellow "The device is registered and the doorbell port is usable."
unless all [
    port? webview/event-port
    integer? webview/doorbell-read webview/event-port
][
    print as-red "WebView device is not registered or its port is unusable!"
    ++ errors
]
print-hline

;-----------------------------------------------------------------------
print as-yellow "More windows than the initial capacity of the window list (8)."
wins: copy []
unless all [
    loop 9 [append wins webview/create]
    parse wins [9 handle!]
    9 = length? collect [foreach w wins [if webview/close w [keep w]]]
][
    print as-red "Failed to open and close 9 windows!"
    ++ errors
]
print-hline

;-----------------------------------------------------------------------
print as-yellow "Windows freed by the GC are destroyed later, outside of it."
unless all [
    handle? webview/create      ;; referenced from nowhere...
    handle? webview/create
    (recycle true)              ;; ...so both are freed here
    (wait 0.1 true)             ;; and destroyed by the device poll
    handle? w0: webview/create  ;; still usable afterwards
    (release w0 true)           ;; an explicit release is deferred as well
    not webview/set-title w0 "released"
    block? webview/poll-events  ;; which destroys it
][
    print as-red "Failed to free windows through the GC!"
    ++ errors
]
print-hline

;-----------------------------------------------------------------------
print as-yellow "A window reports whether it is closed, also when the script closed it."
unless all [
    handle? w0: webview/create
    not w0/closed
    webview/close w0
    w0/closed
    ;; must return although a script's close queues no event
    (webview/do-events/rate w0 func [evt][] 0.01  true)
][
    print as-red "The `closed` field or `do-events` failed!"
    ++ errors
]
print-hline

w: webview/create
webview/set-html w "<h1 style='color:red'>hello</h1>"

;; Create two WebView windows (running in its own threads)
w1: webview/create
w2: webview/create

webview/set-title w1 "Rebol function dictionary."
webview/set-title w2 next "Hello from Rebol!"

;; Navigate to a web page in the first window
webview/navigate w1 https://rebol.tech/docs/functions.html

;; Set HTML content in the second window
webview/set-html w2 {<font color=red>Hello from Rebol!</font>}

;; Set size of the window
webview/set-size w2 600x200 3 ;; 3 = fixed size

;; Work in Rebol as needed...
wait 1

;; Evaluate JavaScript code
webview/eval w2 "alert('hello');"

wait 30

;; Close the window using close command
webview/close w1

;; Or close releasing the window handle
release w2

;-----------------------------------------------------------------------
print-hline
prin as-yellow "TEST RESULT: "
print either errors == 0 [as-green "OK"][as-red "FAILED!"]
quit/return errors
window: webview/create
;webview/set-title window "Hello from Rebol!"

serve-http/no-wait 8888
webview/navigate window http://localhost:8888
wait 1000












quit
webview/set-html w {
<div style="color:#ff000">
  <button id="increment">+</button>
  <button id="decrement">−</button>
  <span>Counter: <span id="counterResult">0</span></span>
</div>
}
;webview/navigate w https://gasiulis.name/parallel-rasterization-on-cpu/demo/
wait 2
;webview/close w
probe w2: webview/create/debug
;webview/eval w "alert('hello');"
webview/eval w2 "window.hello();"
wait 500
webview/close w
print "done"

