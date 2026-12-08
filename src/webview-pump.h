// SPDX-License-Identifier: MIT
// =============================================================================
// Rebol/WebView extension - interpreter-thread pump backend (all platforms)
// =============================================================================
//
// Cocoa and GTK/WebKitGTK want every window of a process on ONE thread, and
// WebView2 wants each window's thread to pump its messages. So on every
// platform the WebViews live on the interpreter thread and the native event
// loop is pumped by the auto-polled device (webview-device.c) while the
// script is in WAIT. No extra thread, no cross-thread dispatch.
//
// Implemented in:
//   webview-pump-win.c ... Windows (message queue of the interpreter thread)
//   webview-pump-gtk.c ... Linux / other POSIX (GLib main context)
//   webview-pump-mac.m ... macOS (NSApp events + CFRunLoop)

#ifndef WEBVIEW_PUMP_H
#define WEBVIEW_PUMP_H

#include "webview-ext.h"

// Creates the window on the calling thread. Sets wc->w and wc->closed = 0.
// Returns 1 on success, 0 on failure (wc->w is NULL then).
int  WebView_Pump_Create(reb_webview_context *wc);

// Processes pending events without blocking. Returns the number handled.
int  WebView_Pump_Poll(void);

// Destroys the window (if any) and sets wc->w = NULL. Safe to call twice.
void WebView_Pump_Destroy(reb_webview_context *wc);

// Brings the window to the front and gives the browser the keyboard focus.
void WebView_Pump_Focus(reb_webview_context *wc);

// Open-window bookkeeping (webview-device.c). The device only pumps while
// at least one window is open.
void WebView_Mark_Opened(reb_webview_context *wc);   // sets wc->closed = 0
void WebView_Mark_Closed(reb_webview_context *wc);   // idempotent, no event
void WebView_User_Closed(reb_webview_context *wc);   // + queues a `close` event

// A call of a bound JS function, copied out of the pump (C strings, malloc'd).
// Owned by the queue until `poll-events` takes it and frees it.
typedef struct {
    char *name;   // the bound name
    char *id;     // webview's id of the call, for `reply`
    char *req;    // the arguments as a JSON array
} WVCALL;

// Event queue (webview-device.c): written by the pump, drained by `poll-events`.
void   WebView_Queue_Event(REBHOB *source, REBCNT type);
int    WebView_Queue_Call(REBHOB *source, const char *name, const char *id, const char *req);
void   WebView_Free_Call(WVCALL *call);
REBCNT WebView_Queue_Count(void);
void   WebView_Queue_Get(REBCNT n, REBHOB **source, REBCNT *type, WVCALL **call);
void   WebView_Queue_Drain(REBCNT count);
REBCNT WebView_Queue_Dropped(void);
void   WebView_Purge_Events(REBHOB *source);

// Deferred destruction (webview-device.c). WebView_Bury runs inside the GC and
// only queues the window; WebView_Destroy_Dead destroys and frees the queued
// ones, from the device poll and from `poll-events` - never from the GC.
void WebView_Bury(reb_webview_context *wc);
void WebView_Destroy_Dead(void);

// Registers the auto-polled device. Called once from Webview_Init().
int  WebView_Register_Device(void);
extern int Webview_Dev_Id;           // 0 = not registered

#endif
