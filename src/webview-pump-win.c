// SPDX-License-Identifier: MIT
// =============================================================================
// Rebol/WebView extension - Windows (WebView2) pump backend
// =============================================================================
//
// The window is created on the interpreter thread, which therefore has to
// pump its message queue - that is what delivers input, painting AND the
// asynchronous WebView2 callbacks (they arrive as window messages). The
// auto-polled device calls WebView_Pump_Poll() from inside WAIT.
//
// COM: webview initializes COM (STA) on the creating thread by itself and
// balances it when the webview is destroyed, so nothing is done here. If
// `create` fails because the host thread already joined an MTA, that is why.
//
// Only the headers the old webview-commands.c used are included: the Rebol
// headers already pull in <windows.h> and its settings.

#ifdef _WIN32

#include "gen-webview.h"
#include "webview-ext.h"
#include "webview-pump.h"

// Windows opened by this backend, so the pump can notice the ones the user
// closed (there is no close callback to hook, and webview's own handler
// only destroys the window).
static reb_webview_context **Wins     = NULL;
static int                   Wins_len = 0;
static int                   Wins_cap = 0;

static int Wins_Add(reb_webview_context *wc) {
    if (Wins_len == Wins_cap) {
        int cap = Wins_cap ? Wins_cap * 2 : 8;
        reb_webview_context **p = (reb_webview_context**)realloc(Wins, cap * sizeof(*p));
        if (!p) return 0;
        Wins = p;
        Wins_cap = cap;
    }
    Wins[Wins_len++] = wc;
    return 1;
}

static void Wins_Remove(reb_webview_context *wc) {
    int i;
    for (i = 0; i < Wins_len; i++) {
        if (Wins[i] == wc) {
            Wins[i] = Wins[--Wins_len];
            return;
        }
    }
}

// The window icon comes from the application resources (the exe).
static void Set_Icon(HWND hwnd) {
    HMODULE hExe = GetModuleHandle(NULL);
    HICON hIcon  = LoadIcon(hExe, MAKEINTRESOURCE(101)); // icon ID
    if (hIcon) {
        SendMessage(hwnd, WM_SETICON, ICON_SMALL, (LPARAM)hIcon);
        SendMessage(hwnd, WM_SETICON, ICON_BIG, (LPARAM)hIcon);
    }
}

int WebView_Pump_Poll(void) {
    MSG msg;
    int n = 0, i;

    // Capped so a busy page cannot starve the interpreter.
    while (n < 1000 && PeekMessage(&msg, NULL, 0, 0, PM_REMOVE)) {
        // webview ends a window with PostQuitMessage(). That is meant for
        // the loop webview_run() would have been running, not for the
        // interpreter, which has to stay alive. Swallow it.
        if (msg.message == WM_QUIT) continue;
        TranslateMessage(&msg);
        DispatchMessage(&msg);
        n++;
    }

    // Windows the user has closed: the native window is gone.
    for (i = 0; i < Wins_len; i++) {
        reb_webview_context *wc = Wins[i];
        if (!wc->closed) {
            HWND hwnd = wc->w ? (HWND)webview_get_window(wc->w) : NULL;
            if (!hwnd || !IsWindow(hwnd)) WebView_User_Closed(wc);
        }
    }
    return n;
}

int WebView_Pump_Create(reb_webview_context *wc) {
    HWND hwnd;

    wc->closed = 0;
    wc->w = webview_create(wc->debug, NULL);   // on the interpreter thread
    if (!wc->w) return 0;

    hwnd = (HWND)webview_get_window(wc->w);
    if (!hwnd || !Wins_Add(wc)) {
        webview_destroy(wc->w);
        wc->w = NULL;
        return 0;
    }
    Set_Icon(hwnd);
    ShowWindow(hwnd, SW_SHOW);                 // harmless if already visible
    UpdateWindow(hwnd);
    // SW_SHOW does not activate a window of a process which is not in the
    // foreground (e.g. started from a console), so the user had to click it
    // first. Activating it makes webview move the focus into the page
    // (its WM_ACTIVATE handler calls the controller's MoveFocus).
    SetForegroundWindow(hwnd);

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
    Wins_Remove(wc);
    webview_destroy(wc->w);
    wc->w = NULL;
    WebView_Pump_Poll();                       // process the teardown messages
}

void WebView_Pump_Focus(reb_webview_context *wc) {
    HWND hwnd = (HWND)webview_get_window(wc->w);
    if (!hwnd) return;
    SetForegroundWindow(hwnd);
    // webview's own WM_ACTIVATE handler moves the focus into the browser
    // (the controller's MoveFocus). Sent directly, because a window which is
    // active already gets no WM_ACTIVATE from SetForegroundWindow.
    SendMessage(hwnd, WM_ACTIVATE, MAKEWPARAM(WA_ACTIVE, 0), 0);
}

#endif // _WIN32
