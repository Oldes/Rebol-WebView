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

;; The window tests need a display. A Linux runner may have none: creating
;; a window then fails (or WebKitGTK hangs), which says nothing about us.
no-display?: all [
    system/platform = 'Linux
    none? get-env "DISPLAY"
    none? get-env "WAYLAND_DISPLAY"
]
either no-display? [
    print as-yellow "No display - skipping the window tests."
][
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

;-----------------------------------------------------------------------
print as-yellow "Window commands accept their arguments and refuse a closed window."
unless all [
    handle? w: webview/create
    unset? webview/set-title w "Rebol/WebView test"
    unset? webview/set-title w next "xHello from Rebol!"  ;; not at the head
    unset? webview/set-html  w "<h1 style='color:red'>hello</h1>"
    unset? webview/set-size  w 600x200 3                  ;; 3 = fixed size
    unset? webview/init      w "window.rebol = true;"
    unset? webview/eval      w "document.title = 'evaluated';"
    unset? webview/navigate  w "data:text/html,<p>navigated</p>"
    (wait 0.1 true)
    webview/focus w
    webview/close w
    not webview/set-title w "closed"
    not webview/focus w
][
    print as-red "A window command failed!"
    ++ errors
]
print-hline

;-----------------------------------------------------------------------
print as-yellow "JavaScript calls a bound function and gets Rebol's reply."
got: copy []
unless all [
    handle? w: webview/create
    webview/bind w "rebol"
    not webview/bind w "rebol"                 ;; already bound
    block? w/calls
    unset? webview/set-html w {<script>
        window.rebol(1, 2).then(r => window.rebol("got", r));
    </script>}
    (
        ;; answer the first call with the sum; the page then reports it back
        loop 100 [
            foreach evt webview/poll-events [
                if evt/type = 'custom [
                    foreach [name id args] take/all w/calls [
                        repend got [name args]
                        if args = "[1,2]" [webview/reply w id "3"]
                    ]
                ]
            ]
            if 4 = length? got [break]
            wait 0.05
        ]
        true
    )
    got = ["rebol" "[1,2]" "rebol" {["got",3]}]
    webview/close w
][
    print as-red ["JS -> Rebol calls failed! Got:" mold got]
    ++ errors
]
print-hline

;-----------------------------------------------------------------------
print as-yellow "A window closed with a reply still queued does not crash."
;; webview_return only queues the JS which resolves the promise; it must run
;; before webview_destroy releases the browser.
calls: none
unless all [
    handle? w: webview/create
    webview/bind w "ping"
    unset? webview/set-html w {<script>window.ping(1);</script>}
    (
        loop 100 [
            webview/poll-events
            unless empty? w/calls [calls: take/all w/calls  break]
            wait 0.05
        ]
        true
    )
    block? calls
    webview/reply w calls/2 "null"     ;; queued, not run yet...
    webview/close w                    ;; ...when the window is destroyed
    w/closed
][
    print as-red "Failed to close a window with a pending reply!"
    ++ errors
]
print-hline

;-----------------------------------------------------------------------
print as-yellow "Windows are pumped also during a long evaluation (no WAIT)."
;; The page calls `ping` every 10ms. Its calls reach the queue only when the
;; native event loop runs - here only the evaluator's device poll runs it.
pinged: none
unless all [
    handle? w: webview/create
    webview/bind w "ping"
    unset? webview/set-html w {<script>setInterval(() => window.ping(1), 10);</script>}
    (   ;; wait until the page runs, then empty the queue
        loop 100 [
            webview/poll-events
            unless empty? w/calls [pinged: true  break]
            wait 0.05
        ]
        webview/poll-events
        clear w/calls
        true
    )
    pinged
    (   ;; half a second of evaluation without any WAIT
        t: now/precise
        until [0:0:0.5 < difference now/precise t]
        true
    )
    0 < webview/doorbell-read webview/event-port   ;; calls queued meanwhile
    webview/close w
][
    print as-red "Windows were not pumped during evaluation!"
    ++ errors
]
print-hline

;-----------------------------------------------------------------------
print as-yellow "A function bound with /escape interrupts a running evaluation."
;; The page calls it after 0.2s; the loop would run 5s. It reaches Rebol only
;; because the windows are pumped also during evaluation.
started: halted: none
unless all [
    handle? w: webview/create
    webview/bind/escape w "interrupt"
    unset? webview/set-html w {<script>setTimeout(() => window.interrupt(), 200);</script>}
    (
        started: now/precise
        ;; TRY does not catch a HALT (it would end this script); CATCH/QUIT
        ;; does and returns it as an error with id `halt`
        halted: catch/quit [until [0:0:5 < difference now/precise started]]
        true
    )
    0:0:4 > difference now/precise started
    error? :halted
    halted/id = 'halt
    empty? w/calls                     ;; not queued as a call
    webview/close w
][
    print as-red "The /escape binding did not interrupt the evaluation!"
    ++ errors
]
print-hline
] ;; either no-display?

prin as-yellow "TEST RESULT: "
print either errors == 0 [as-green "OK"][as-red "FAILED!"]
quit/return errors
