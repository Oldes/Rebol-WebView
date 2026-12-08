// SPDX-License-Identifier: MIT
// =============================================================================
// Rebol/WebView extension - Linux (GTK4/WebKitGTK) pump backend
// =============================================================================

#if !defined(_WIN32) && !defined(__APPLE__)

#include "gen-webview.h"
#include "webview-ext.h"
#include "webview-pump.h"

#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

// Only a few GLib/GTK functions are needed, so they are declared here instead
// of pulling the GTK include paths into the extension build. All of them are
// resolved from libglib-2.0 / libgobject-2.0 / libgtk-4 (listed in NEEDED).
#ifdef __cplusplus
extern "C" {
#endif
extern int           g_main_context_iteration(void *context, int may_block);
extern unsigned long g_signal_connect_data(void *instance, const char *signal,
                                           void (*handler)(void), void *data,
                                           void (*destroy)(void*, void*), int flags);
extern void          gtk_window_present(void *window);
extern int           gtk_widget_grab_focus(void *widget);
#ifdef __cplusplus
}
#endif

// "close-request" handler: remember that the user closed the window.
// Returning FALSE lets the other handlers (webview's own) run as well.
static int on_close_request(void *window, void *data) {
    (void)window;
    WebView_User_Closed((reb_webview_context*)data);
    return 0;
}

// WebKitGTK's web process wants a D-Bus session bus. Without one the window
// opens but stays EMPTY and nothing is reported (seen under WSL, where a plain
// terminal has no session). Hint once per process; never a failure, because
// the bus may be provided in a way this does not see.
static void Check_Session_Bus(void) {
    static int checked = 0;
    const char *addr, *run;
    char path[512];

    if (checked) return;
    checked = 1;

    addr = getenv("DBUS_SESSION_BUS_ADDRESS");
    if (addr && addr[0]) return;

    // The default location GLib falls back to: $XDG_RUNTIME_DIR/bus
    run = getenv("XDG_RUNTIME_DIR");
    if (run && run[0]) {
        snprintf(path, sizeof(path), "%s/bus", run);
        if (access(path, F_OK) == 0) return;
    }
    fprintf(stderr,
        "WebView: no D-Bus session bus found ($DBUS_SESSION_BUS_ADDRESS is not set).\n"
        "         WebKitGTK may show an empty window. Run under `dbus-run-session`,\n"
        "         or on WSL enable systemd (/etc/wsl.conf: [boot] systemd=true).\n");
}

int WebView_Pump_Poll(void) {
    int n = 0;
    // Non-blocking; capped so a busy page cannot starve the interpreter.
    while (n < 1000 && g_main_context_iteration(NULL, 0)) n++;
    return n;
}

int WebView_Pump_Create(reb_webview_context *wc) {
    void *win;

    wc->closed = 0;
    Check_Session_Bus();
    wc->w = webview_create(wc->debug, NULL);   // on the interpreter thread
    if (!wc->w) return 0;

    win = webview_get_window(wc->w);
    if (!win) {
        webview_destroy(wc->w);
        wc->w = NULL;
        return 0;
    }
    g_signal_connect_data(win, "close-request",
                          (void (*)(void))on_close_request, wc, NULL, 0);
    gtk_window_present(win);                   // harmless if already visible
    WebView_Mark_Opened(wc);
    WebView_Pump_Poll();
    return 1;
}

void WebView_Pump_Destroy(reb_webview_context *wc) {
    if (!wc->w) return;
    WebView_Mark_Closed(wc);
    // Run what is still queued for this window first - e.g. the JS which
    // resolves a `reply` (webview_return only dispatches it). webview_destroy
    // would run it after releasing the browser, which crashes. Marked closed
    // before, so calls from the page arriving meanwhile are not accepted.
    WebView_Pump_Poll();
    webview_destroy(wc->w);
    wc->w = NULL;
    WebView_Pump_Poll();                       // let GTK process the teardown
}

void WebView_Pump_Focus(reb_webview_context *wc) {
    void *win  = webview_get_window(wc->w);
    void *view = webview_get_native_handle(wc->w, WEBVIEW_NATIVE_HANDLE_KIND_BROWSER_CONTROLLER);
    if (win)  gtk_window_present(win);
    if (view) gtk_widget_grab_focus(view);    // the WebKitWebView itself
}

#endif // !_WIN32 && !__APPLE__
