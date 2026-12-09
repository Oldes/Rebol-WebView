//
// Project: Rebol/WebView extension
// SPDX-License-Identifier: MIT
// ===========================================================================
// Private declarations shared by webview.c and webview-commands.c.
// Include after the generated gen-webview.h.
//

#ifndef WEBVIEW_EXT_H
#define WEBVIEW_EXT_H

#define WEBVIEW_HEADER
#include "webview/webview.h"
#ifdef _WIN32
#include <windows.h>
#endif
#include <stddef.h>

// Allocated by the extension, NOT the handle's own data: the handle holds only
// a pointer to it (see WebViewHandle_free). It must outlive the handle, because
// the native callbacks keep it until the window is destroyed - which happens
// later, outside of the GC (see WebView_Bury).
struct reb_webview_context;

// A name bound with `bind` (window.<name>(...) in the page). Owned by the
// window's context and freed with it, because the native callback keeps it.
typedef struct wv_binding {
    struct wv_binding          *next;
    struct reb_webview_context *wc;
    char                       *name;
    int                         escape;  // calling it interrupts the evaluation (bind/escape)
} WVBIND;

typedef struct reb_webview_context {
    struct reb_webview_context *next_dead; // link in the list of windows to destroy
    WVBIND           *bindings;  // names bound with `bind`
    webview_t         w;
    REBHOB           *hob;       // the handle events about this window name (NULL once freed)
    int               debug;
    int               closed;    // the window is closed (by the user or by `close`)
    void             *close_obs; // macOS: NSNotificationCenter observer (else unused)
    int               width, height;
    webview_hint_t    hint;
} reb_webview_context;

// Handle callbacks (named after the handle type)
int WebViewHandle_free(void* hndl);
int WebViewHandle_get_path(REBHOB *hob, REBCNT word, REBCNT *type, RXIARG *arg);
int WebViewHandle_set_path(REBHOB *hob, REBCNT word, REBCNT *type, RXIARG *arg);
int WebViewHandle_mold(REBHOB *hob, REBSER *str);

#endif // WEBVIEW_EXT_H
